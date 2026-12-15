/// One venue, one set of open bills, however many terminals.
///
/// The design is a *mirror*: every other terminal's open bills are written into
/// this one's own `orders` table, marked with `heldBy`. Nothing downstream had
/// to be taught about a second source of bills — the table plan, the picker and
/// the open-bills strip all read the stream they always read, and the room they
/// draw is now the whole room.
///
/// `heldBy` is what keeps that honest, and every check here is about one of the
/// two things it prevents: a bill bouncing between two tills for ever, and two
/// clerks taking payment for one table.
library;

import 'package:drift/drift.dart' show Value, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_epos/data/bill_sync.dart';
import 'package:vesopa_epos/data/local/database.dart';
import 'package:vesopa_epos/data/order_repository.dart';
import 'package:vesopa_epos/data/table_repository.dart';
import 'package:vesopa_epos/data/terminal_service.dart';

/// A TerminalService that never reaches a network.
///
/// Subclassed rather than mocked with a package: what these tests need to see
/// is exactly what went out and exactly what came back, and a two-field record
/// of each is clearer than a matcher DSL.
class _FakeTerminals extends TerminalService {
  _FakeTerminals({super.terminalName = 'Bar'})
    : super(apiBase: 'http://example.invalid', terminalToken: 'tok');

  final pushed = <Map<String, dynamic>>[];
  final retired = <String>[];
  BillFeed feed = const BillFeed(rev: 0);
  RemoteBill? claimAnswer;
  bool reachable = true;

  /// What the server answers a push with: its claim rev, or stale.
  int? claimRev;
  bool stale = false;

  /// Run as each push goes out, to change things while it is in flight.
  Future<void> Function(String id)? onPush;

  @override
  Future<BillFeed?> pullBills({int since = 0}) async =>
      reachable ? feed : null;

  @override
  Future<BillPush> pushBill({
    required String id,
    required Map<String, dynamic> payload,
    required int totalMinor,
    required int lineCount,
    String status = 'open',
    int? tableNumber,
    int? roomId,
    int? covers,
    int? staffId,
    String? clerkName,
    int? changedAt,
    int? baseClaimRev,
  }) async {
    if (!reachable) return BillPush.failed;
    await onPush?.call(id);
    pushed.add({
      'id': id,
      'status': status,
      'total_minor': totalMinor,
      'line_count': lineCount,
      'table_number': tableNumber,
      'payload': payload,
      'base_claim_rev': baseClaimRev,
    });
    return BillPush(ok: true, stale: stale, claimRev: claimRev);
  }

  @override
  Future<bool> retireBill(String id, {String reason = 'settled'}) async {
    if (!reachable) return false;
    retired.add(id);
    return true;
  }

  @override
  Future<RemoteBill> claimBill(String id) async {
    final answer = claimAnswer;
    if (answer == null) throw TerminalUnavailable('gone');
    return answer;
  }
}

RemoteBill _remote({
  String id = 'other-1',
  String terminal = 'Door',
  int table = 6,
  int total = 1250,
  List<Map<String, dynamic>>? lines,
  int? changedAt,
  int? claimRev,
}) => RemoteBill(
  id: id,
  status: 'parked',
  rev: 1,
  changedAt: changedAt,
  claimRev: claimRev,
  terminal: terminal,
  tableNumber: table,
  totalMinor: total,
  lineCount: (lines ?? const []).length,
  clerkName: 'Sam',
  payload: {
    'id': id,
    'table_number': table,
    'total_minor': total,
    'lines': lines ??
        [
          {
            'id': '$id-l1',
            'plu_id': 1,
            'name': 'IPA',
            'quantity': 2,
            'unit_price_minor': 500,
          },
        ],
  },
);

void main() {
  late AppDatabase db;
  late OrderRepository orders;
  late TableRepository tables;
  late _FakeTerminals terminals;
  late BillSync sync;
  late MemoryBillSyncStore store;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    orders = OrderRepository(db);
    tables = TableRepository(db, orders);
    terminals = _FakeTerminals();
    store = MemoryBillSyncStore();
    sync = BillSync(db, terminals, store: store);
  });

  tearDown(() async {
    await sync.dispose();
    await db.close();
  });

  const beer = Product(
    pluId: 1,
    name: 'IPA',
    priceMinor: 500,
    taxPercentage: 20,
    stockQuantity: 0,
    printToReceipt: true,
    renewsMembership: false,
    isModifier: false,
    departmentName: 'Drink',
  );

  Future<String> billWithBeer() async {
    final id = await orders.openOrder();
    await orders.addLine(id, beer);
    return id;
  }

  group('what goes out', () {
    test('a bill with something on it is shared', () async {
      final id = await billWithBeer();
      await sync.pushAll();

      expect(terminals.pushed, hasLength(1));
      expect(terminals.pushed.single['id'], id);
      expect(terminals.pushed.single['line_count'], 1);
      expect(terminals.pushed.single['total_minor'], 500);
    });

    // A stream over a joined query fires on every line insert, and a busy
    // counter is a great many inserts. Without a signature the terminal would
    // post every open bill in the venue on every keystroke.
    test('and is not sent again until it changes', () async {
      final id = await billWithBeer();
      await sync.pushAll();
      await sync.pushAll();
      expect(terminals.pushed, hasLength(1));

      await orders.addLine(id, beer);
      await sync.pushAll();
      expect(terminals.pushed, hasLength(2));
      expect(terminals.pushed.last['line_count'], 1, reason: 'merged onto one');
      expect(terminals.pushed.last['total_minor'], 1000);
    });

    // The whole loop guard. A mirrored bill is somebody else's, and sending it
    // back as though this terminal had written it is how two tills bounce one
    // bill between them for ever.
    test('but a bill another terminal is holding is never sent back', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();
      await sync.pushAll();
      expect(terminals.pushed, isEmpty);
    });

    test('a bill that has gone is retired explicitly', () async {
      final id = await billWithBeer();
      await sync.pushAll();

      // Settled: the order leaves open/parked, so it leaves the venue's plan.
      await (db.update(db.orders)..where((o) => o.id.equals(id))).write(
        const OrdersCompanion(status: Value('closed')),
      );
      await sync.pushAll();
      expect(terminals.retired, [id]);
    });

    // A retire that failed must be retried, or a settled table sits on the
    // other terminal's plan for ever.
    test('and a retire that did not get through is tried again', () async {
      final id = await billWithBeer();
      await sync.pushAll();
      await (db.update(db.orders)..where((o) => o.id.equals(id))).write(
        const OrdersCompanion(status: Value('closed')),
      );

      terminals.reachable = false;
      await sync.pushAll();
      expect(terminals.retired, isEmpty);

      terminals.reachable = true;
      await sync.pushAll();
      expect(terminals.retired, [id]);
    });
  });

  group('what comes in', () {
    test('another terminal’s table lands on this one’s plan', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();

      final parked = await tables.watchParked().first;
      expect(parked, hasLength(1));
      expect(parked.single.tableNumber, 6);
      expect(parked.single.totalMinor, 1250);
      expect(
        parked.single.heldBy,
        'Door',
        reason: 'and it is visibly somebody else’s',
      );
    });

    test('with its items, so the check can be read here', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();

      final lines = await orders.linesOnce('other-1');
      expect(lines, hasLength(1));
      expect(lines.single.name, 'IPA');
      expect(lines.single.quantity, 2);
    });

    // Lines are replaced wholesale rather than merged: a merge would have to
    // work out what had been voided on the other terminal, and "the bill is
    // what the terminal holding it says it is" is both simpler and correct.
    test('and a round added there replaces what was here', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();

      terminals.feed = BillFeed(
        rev: 5,
        changed: [
          _remote(
            total: 1750,
            lines: [
              {
                'id': 'other-1-l1',
                'plu_id': 1,
                'name': 'IPA',
                'quantity': 2,
                'unit_price_minor': 500,
              },
              {
                'id': 'other-1-l2',
                'plu_id': 2,
                'name': 'Pie',
                'quantity': 1,
                'unit_price_minor': 750,
              },
            ],
          ),
        ],
      );
      await sync.pull();

      final lines = await orders.linesOnce('other-1');
      expect(lines.map((l) => l.name), containsAll(['IPA', 'Pie']));
      expect(lines, hasLength(2), reason: 'replaced, not appended');
    });

    // Pontardawe RFC, 2026-11-24: the two tills' tables "weren't matching ...
    // a while later they were back in sync". The cloud's copy of a table can be
    // a change behind the one already here.
    test('an older copy of a table never replaces a newer one', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote(total: 1750, changedAt: 2000)]);
      await sync.pull();
      terminals.feed = BillFeed(rev: 5, changed: [_remote(total: 1250, changedAt: 1000)]);
      await sync.pull();
      expect((await orders.orderOnce('other-1'))!.totalMinor, 1750);

      terminals.feed = BillFeed(rev: 6, changed: [_remote(total: 2250, changedAt: 3000)]);
      await sync.pull();
      expect((await orders.orderOnce('other-1'))!.totalMinor, 2250, reason: 'a newer one does');
    });

    // The Vesopa Kitchen, 2026-12-14: the feed hands back every open bill on
    // each poll, and an unchanged one was rewritten every 3 seconds (500-odd
    // lines deleted and re-inserted), so keys on the sale screen did nothing.
    test('the same change arriving again is not written again', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote(total: 1750, changedAt: 2000)]);
      await sync.pull();
      // Same change time: the same change. Its copy must be left as it is (a
      // different total here only proves no write happened).
      terminals.feed = BillFeed(rev: 5, changed: [_remote(total: 9999, changedAt: 2000)]);
      await sync.pull();
      expect((await orders.orderOnce('other-1'))!.totalMinor, 1750);
    });

    // The owner, 2026-12-14: "only write whatever changed". A changed bill
    // touches only its changed lines; the others keep their rows.
    test('a new round writes the new line and leaves the old one alone', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote(changedAt: 1000)]);
      await sync.pull();
      Future<int> rowOf(String id) async => (await db
              .customSelect('SELECT rowid AS r FROM order_lines WHERE id = ?', variables: [Variable(id)])
              .getSingle())
          .read<int>('r');
      final before = await rowOf('other-1-l1');

      // The same copy again writes nothing at all.
      await sync.pull();
      expect(await rowOf('other-1-l1'), before);

      terminals.feed = BillFeed(rev: 5, changed: [
        _remote(total: 2000, changedAt: 2000, lines: [
          {'id': 'other-1-l1', 'plu_id': 1, 'name': 'IPA', 'quantity': 2, 'unit_price_minor': 500},
          {'id': 'other-1-l2', 'plu_id': 2, 'name': 'Pie', 'quantity': 1, 'unit_price_minor': 1000},
        ]),
      ]);
      await sync.pull();
      expect(await rowOf('other-1-l1'), before, reason: 'unchanged line not rewritten');
      expect((await orders.linesOnce('other-1')).map((l) => l.name), ['IPA', 'Pie']);

      // A line taken off there goes here, and only that one.
      terminals.feed = BillFeed(rev: 6, changed: [_remote(total: 1000, changedAt: 3000)]);
      await sync.pull();
      expect((await orders.linesOnce('other-1')).map((l) => l.id), ['other-1-l1']);
      expect(await rowOf('other-1-l1'), before);
    });

    test('a table that moved to another till is not judged by the old till\'s clock', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote(terminal: 'Door', total: 1750, changedAt: 9000)]);
      await sync.pull();
      terminals.feed = BillFeed(rev: 5, changed: [_remote(terminal: 'Lounge', total: 2000, changedAt: 100)]);
      await sync.pull();
      expect((await orders.orderOnce('other-1'))!.totalMinor, 2000);
      expect((await orders.orderOnce('other-1'))!.heldBy, 'Lounge');
    });

    test('a settled table is taken off the plan', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();
      expect(await tables.watchParked().first, hasLength(1));

      terminals.feed = const BillFeed(rev: 5, removed: ['other-1']);
      await sync.pull();
      expect(await tables.watchParked().first, isEmpty);
    });

    // The one deletion that must not happen. A bill this terminal is holding is
    // never removed by the feed: the race that could produce it is between our
    // own retire and our own push, and losing a live bill to it is
    // unrecoverable at a counter.
    test('but a bill this terminal is holding is never deleted by the feed',
        () async {
      final id = await billWithBeer();
      terminals.feed = BillFeed(rev: 5, removed: [id]);
      await sync.pull();

      final still = await orders.orderOnce(id);
      expect(still, isNotNull);
      expect(await orders.linesOnce(id), hasLength(1));
    });

    test('and the plan says so when it has stopped hearing', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();
      expect(sync.currentStatus.sharing, isTrue);
      expect(sync.currentStatus.stale, isFalse);

      terminals.reachable = false;
      await sync.pull();
      expect(sync.currentStatus.stale, isTrue);
      expect(
        sync.currentStatus.sharing,
        isTrue,
        reason: 'it is still a shared plan, it is just behind',
      );
    });
  });

  // Owner, 2026-11-25: "allow a way to turn off Master and Slave so we can turn
  // the tills to be independent on venues that require no sharing".
  group('a till set to Independent', () {
    late bool alone;
    late BillSync solo;
    setUp(() {
      alone = false;
      solo = BillSync(db, terminals, independent: () => alone, store: MemoryBillSyncStore());
    });
    tearDown(() => solo.dispose());

    test('takes its tables off the others and theirs off this one', () async {
      final mine = await billWithBeer();
      await solo.pushAll();
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await solo.pull();
      expect(await orders.orderOnce('other-1'), isNotNull);

      alone = true;
      await solo.modeChanged();
      expect(terminals.retired, contains(mine), reason: 'off the venue\'s plan');
      expect(await orders.orderOnce('other-1'), isNull, reason: 'their table is not shown here');
      expect(await orders.orderOnce(mine), isNotNull, reason: 'its own table stays');
      expect(solo.currentStatus.independent, isTrue);
    });

    test('shares nothing while it stands alone', () async {
      alone = true;
      await solo.modeChanged();
      await billWithBeer();
      await solo.pushAll();
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await solo.pull();
      expect(terminals.pushed, isEmpty);
      expect(await orders.orderOnce('other-1'), isNull);
    });

    test('and shares everything again when set back', () async {
      alone = true;
      await solo.modeChanged();
      final mine = await billWithBeer();
      alone = false;
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await solo.modeChanged();
      expect(terminals.pushed.map((p) => p['id']), contains(mine));
      expect(await orders.orderOnce('other-1'), isNotNull);
    });
  });

  group('taking a table over', () {
    test('makes it this terminal’s to ring up and settle', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();
      expect((await orders.orderOnce('other-1'))!.heldBy, 'Door');

      terminals.claimAnswer = _remote(terminal: 'Bar');
      await sync.claim('other-1');

      expect(
        (await orders.orderOnce('other-1'))!.heldBy,
        isNull,
        reason: 'ours now',
      );
    });

    test('and it is then shared from here', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();
      terminals.claimAnswer = _remote(terminal: 'Bar');
      await sync.claim('other-1');

      await sync.pushAll();
      expect(terminals.pushed.map((p) => p['id']), contains('other-1'));
    });

    test('a bill settled while the clerk reached for it says so', () async {
      terminals.feed = BillFeed(rev: 4, changed: [_remote()]);
      await sync.pull();
      terminals.claimAnswer = null;

      expect(
        () => sync.claim('other-1'),
        throwsA(isA<TerminalUnavailable>()),
      );
    });
  });

  // Bug hunt 2026-12-10, ids 19, 52-55 and 75 (EPOS 1.16.66).
  group('bills between tills, 1.16.66', () {
    Future<void> settle(String id) =>
        (db.update(db.orders)..where((o) => o.id.equals(id))).write(
          const OrdersCompanion(status: Value('closed')),
        );

    test('a bill settled offline is still retired after a restart (id 19)', () async {
      final id = await billWithBeer();
      await sync.pushAll();
      await settle(id);
      terminals.reachable = false;
      await sync.pushAll();
      await sync.dispose();

      // The till is restarted before the internet comes back.
      terminals.reachable = true;
      sync = BillSync(db, terminals, store: store);
      await sync.pushAll();
      expect(terminals.retired, [id]);

      // And it is not retired again on the next run.
      terminals.retired.clear();
      await sync.dispose();
      sync = BillSync(db, terminals, store: store);
      await sync.pushAll();
      expect(terminals.retired, isEmpty);
    });

    test('the venue still showing a bill of ours that is settled here retires it (id 19)', () async {
      final id = await billWithBeer();
      await settle(id);
      // No memory of having held it (an older till's state, or a hand-over).
      terminals.feed = BillFeed(rev: 9, changed: [_remote(id: id, terminal: 'Bar')]);
      await sync.pull();
      await sync.pushAll();
      expect(terminals.retired, contains(id));
      expect((await orders.orderOnce(id))!.status, 'closed');
    });

    test('a settled bill here is never written over by another till\'s copy (id 19)', () async {
      final id = await billWithBeer();
      await settle(id);
      terminals.feed = BillFeed(rev: 9, changed: [_remote(id: id, terminal: 'Door', claimRev: 50)]);
      await sync.pull();
      final order = (await orders.orderOnce(id))!;
      expect(order.status, 'closed', reason: 'a paid table is not reopened');
      expect(order.heldBy, isNull);
      expect(await orders.linesOnce(id), hasLength(1));
    });

    test('a bill taken over while the push loop runs is not pushed back (id 54)', () async {
      final first = await billWithBeer();
      final second = await billWithBeer();
      terminals.onPush = (id) async {
        if (id == first) {
          // While the first push is on the wire, Door takes the second.
          await (db.update(db.orders)..where((o) => o.id.equals(second))).write(
            const OrdersCompanion(heldBy: Value('Door')),
          );
        }
      };
      await sync.pushAll();
      expect(terminals.pushed.map((p) => p['id']), [first]);
    });

    test('a claim by the server\'s counter is a takeover whatever the clocks say (id 52)', () async {
      final id = await billWithBeer();
      terminals.claimRev = 10;
      await sync.pushAll();
      expect(terminals.pushed.single['base_claim_rev'], isNull);
      // Our own clock is far ahead of the till that took it.
      await orders.addLine(id, beer);
      await sync.pushAll();
      expect(terminals.pushed.last['base_claim_rev'], 10, reason: 'the push says which hold it rests on');

      terminals.feed = BillFeed(rev: 12, changed: [
        _remote(id: id, terminal: 'Door', claimRev: 12, changedAt: 1),
      ]);
      await sync.pull();
      expect((await orders.orderOnce(id))!.heldBy, 'Door');
    });

    test('a venue copy from before our own claim is not a takeover', () async {
      final id = await billWithBeer();
      terminals.claimRev = 10;
      await sync.pushAll();
      terminals.feed = BillFeed(rev: 12, changed: [
        _remote(id: id, terminal: 'Door', claimRev: 10, changedAt: 1 << 50),
      ]);
      await sync.pull();
      expect((await orders.orderOnce(id))!.heldBy, isNull, reason: 'still ours');
    });

    test('a bill handed over the local link is not taken back by an older venue copy (id 55)', () async {
      // Handed to Door over the link before a restart: a mirror here.
      store.state = {
        'handed_over': {'b1': {'rev': 10, 'at': 5000}},
      };
      sync = BillSync(db, terminals, store: store);
      terminals.feed = BillFeed(rev: 4, changed: [_remote(id: 'b1', terminal: 'Door', claimRev: 10)]);
      await sync.pull();
      expect((await orders.orderOnce('b1'))!.heldBy, 'Door');

      // The venue has not heard of the hand-over yet: it still says Bar.
      terminals.feed = BillFeed(rev: 5, changed: [_remote(id: 'b1', terminal: 'Bar', claimRev: 10)]);
      await sync.pull();
      expect((await orders.orderOnce('b1'))!.heldBy, 'Door', reason: 'not taken back');

      // A claim back to Bar on the venue, after the hand-over: ours again.
      terminals.feed = BillFeed(rev: 6, changed: [_remote(id: 'b1', terminal: 'Bar', claimRev: 13)]);
      await sync.pull();
      expect((await orders.orderOnce('b1'))!.heldBy, isNull);
    });

    test('a reset feed drops mirrors that are no longer open anywhere (id 75)', () async {
      terminals.feed = BillFeed(rev: 4, changed: [
        _remote(id: 'gone', table: 2),
        _remote(id: 'kept', table: 3),
      ]);
      await sync.pull();
      final mine = await billWithBeer();
      terminals.feed = BillFeed(rev: 90, reset: true, changed: [_remote(id: 'kept', table: 3)]);
      await sync.pull();
      expect(await orders.orderOnce('gone'), isNull);
      expect(await orders.orderOnce('kept'), isNotNull);
      expect(await orders.orderOnce(mine), isNotNull, reason: 'our own bills are never touched');
    });
  });
}
