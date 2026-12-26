// The tables open on this device come back after Go is closed or updated
// (2026-12-25): with what was paid on them, never one that was paid or closed
// elsewhere, and never over a newer copy.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/give_back.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/own_bills.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/data/terminal_sync.dart';

const _office = 'arms@venue.test';
const _becks = Product(id: 'p', plu: 7, name: 'Becks', priceMinor: 500, category: 'beer');
const _steak = Product(id: 'k', plu: 8, name: 'Steak', priceMinor: 2000, category: 'mains');
const _table = TableInfo(id: 't7', number: 7, name: 'Table 7', area: 'Bar', x: 0, y: 0, seats: 4);

/// The back office's shared plan (GET, POST and DELETE
/// /till/open-bills): every save gets the next number, a closed bill a tombstone.
class _Plan extends TapApi {
  bool down = false;
  int rev = 10;
  final bills = <String, Map<String, dynamic>>{};
  final removed = <String>{};
  final calls = <String>[];
  final paid = <String>{}; // the sales it has
  int? trouble; // what it answers when asked for a receipt

  void _up() {
    if (down) throw const TapApiError(0, 'No connection');
  }

  @override
  Future<Map<String, dynamic>> openBills({int since = 0}) async {
    _up();
    calls.add('read');
    return {
      'rev': rev,
      'bills': [for (final b in bills.values) if ((b['rev'] as int) > since) b],
      'removed': [for (final id in removed) {'id': id}],
    };
  }

  @override
  Future<Map<String, dynamic>> saveBill(Map<String, Object?> bill) async {
    _up();
    final id = '${bill['id']}';
    calls.add('save $id');
    bills[id] = {...jsonDecode(jsonEncode(bill)) as Map<String, dynamic>, 'rev': ++rev};
    return {'ok': true, 'rev': rev};
  }

  @override
  Future<Map<String, dynamic>> claimBill(String id, String terminal) async {
    _up();
    calls.add('claim $id');
    return bills[id] = {...bills[id]!, 'terminal': terminal, 'rev': ++rev};
  }

  @override
  Future<Map<String, dynamic>> receipt(String id) async {
    _up();
    if (trouble != null) throw TapApiError(trouble!, 'Not now');
    if (!paid.contains(id)) throw const TapApiError(404, 'No such receipt');
    return {'order': {'id': id}, 'lines': <Object>[]};
  }

  /// A refund asked for, and what the back office has of its payment.
  bool refunded = false;
  int asked = 0;
  @override
  Future<Map<String, dynamic>> payment(String id) async => {'state': refunded ? 'refunded' : 'paid', 'refunded_minor': refunded ? 1000 : 0};
  @override
  Future<Map<String, dynamic>> giveBack(String id, {required int amountMinor, required String approvedBy, required String reason}) {
    asked++;
    return Completer<Map<String, dynamic>>().future;
  }

  final posts = <String>[];
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) {
    posts.add(path);
    return super.post(path, body);
  }

  @override
  Future<void> retireBill(String id, {String reason = 'settled'}) async {
    _up();
    calls.add('close $id $reason');
    bills.remove(id);
    removed.add(id);
  }
}

Future<void> _rest() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Plan plan;
  ProviderContainer? box;
  TapSession session() => box!.read(tapProvider.notifier);
  TapState s() => box!.read(tapProvider);

  /// Go is opened, again when it was open. The refresh at the start fails here
  /// (there is no server), so the plan is read when a test says so.
  Future<void> open() async {
    box?.dispose();
    final c = box = ProviderContainer(overrides: [apiProvider.overrideWithValue(plan)]);
    c.listen(tapProvider, (_, _) {});
    await _rest();
  }

  void venue(VenueMode mode) => FlutterSecureStorage.setMockInitialValues({
        'vesopa_go_token': 'token',
        'vesopa_go_device': 'phone-1',
        'vesopa_go_venue': jsonEncode(Venue(name: 'The Arms', office: _office, mode: mode).toJson()),
      });

  /// Table 7 with two beers and a rare steak on it.
  Future<String> serve() async {
    final bill = session().openTable(_table, covers: 2);
    session().addLine(bill.id, _becks);
    session().addLine(bill.id, _becks);
    session().addLine(bill.id, _steak, choices: const [Choice('Rare', 0), Choice('Peppercorn sauce', 250, 9)], note: 'no salad');
    await _rest();
    return bill.id;
  }

  Tender cash(int minor) => Tender(id: 'c$minor', amountMinor: minor, kind: 'cash', at: DateTime(2026, 12, 25, 19), clerk: 'Mo');

  setUp(() async {
    Journal.persist = true;
    SharedPreferences.setMockInitialValues({});
    venue(VenueMode.connected);
    plan = _Plan();
    await open();
    await session().pullBills();
    plan.calls.clear();
  });
  tearDown(() {
    box?.dispose();
    box = null;
    Journal.persist = false;
    stopTerminalSettingsPush();
  });

  test('everything on a bill is kept', () {
    final bill = Bill(
      id: 'b',
      name: 'Table 7',
      tableId: 't7',
      tableNumber: 7,
      roomId: 2,
      covers: 3,
      lines: [
        BillLine(id: 'l', product: _steak, quantity: 2, choices: const [Choice('Rare', 0, 4)], note: 'no salad', seat: 2, sent: true, held: true, paidQuantity: 1, addedBy: 'Mo', addedAt: DateTime(2026, 12, 25)),
      ],
      tenders: [Tender(id: 'c', amountMinor: 700, tipMinor: 50, kind: 'card', at: DateTime(2026, 12, 25, 19), clerk: 'Mo', reference: 'pi_1')],
      voids: const [VoidRecord(name: 'Becks', quantity: 1, amountMinor: 500, reason: 'Spilt', by: 'Mo', approvedBy: 'Jo')],
      tickets: const ['k1'],
      clerk: 'Mo',
      staffId: 1,
      serviceChargePercent: 12.5,
      openedAt: DateTime(2026, 12, 25, 18),
      member: Member(id: 'm', name: 'Ann', number: '00042', cardNumber: '999800042', pointsBalance: 9, discountType: 'percent', discountValue: 10, earns: true, pointsPerPound: 2, multiplier: 1.5, expiry: DateTime(2027, 1, 31), schemeName: 'Gold'),
      voucherCode: 'V1',
      voucherMinor: 100,
      discountFixedMinor: 200,
      discountReason: 'Regular',
    );
    final back = billFromJson(jsonDecode(jsonEncode(billToJson(bill))) as Map<String, dynamic>);
    expect(jsonEncode(billToJson(back)), jsonEncode(billToJson(bill)));
    expect(back.dueMinor, bill.dueMinor);
    expect(back.member!.code, '999800042');
    expect(back.member!.earns, isTrue);
    expect(back.member!.multiplier, 1.5);
  });

  test('Go closed while a payment goes back: it is still paid after the restart, then off the bill once', () async {
    final id = await serve();
    const card = '3f2b8a10-1111-4222-8333-444455556666';
    session().addTender(id, Tender(id: card, amountMinor: 1000, tipMinor: 0, kind: 'tap', at: DateTime.now(), reference: card), items: {s().bills[id]!.lines.first.id: 2});
    await _rest();
    GiveBack giving() => box!.read(giveBackProvider);
    unawaited(giving().give(id, s().bills[id]!.tenders.single, way: BackWay.card, reason: 'Wrong amount', by: 'Jo', onMachine: (_) async => null));
    await _rest();
    expect(plan.asked, 1);
    await open();
    final paid = s().bills[id]!.tenders.single;
    expect((s().bills[id]!.dueMinor, paid.back?.by, paid.back?.reason), (2250, 'Jo', 'Wrong amount'));
    plan.refunded = true;
    expect((await giving().check(id, paid, ask: false)).given, isTrue);
    expect((s().bills[id]!.dueMinor, s().bills[id]!.lines.first.paidQuantity, plan.asked), (3250, 0, 1));
    await _rest();
    // And stays off it, with who did it in the void log.
    await open();
    expect((s().bills[id]!.dueMinor, s().bills[id]!.voids.single.approvedBy), (3250, 'Jo'));
    expect(plan.posts, ['/till/voids']);
  });

  test('an open table is back after a restart, with what was paid on it, and is not sent again', () async {
    final id = await serve();
    session().addTender(id, cash(1000));
    await _rest();
    plan.calls.clear();
    await open();
    final back = s().billsForTable('t7').single;
    expect((back.id, back.heldBy, back.covers), (id, null, 2));
    expect(back.lines.last.choices.map((c) => c.name), ['Rare', 'Peppercorn sauce']);
    expect((back.totalMinor, back.paidMinor, back.dueMinor), (3250, 1000, 2250));
    await session().pullBills();
    expect(s().bills[id]!.dueMinor, 2250);
    expect(plan.calls.where((c) => c != 'read'), isEmpty);
    // It goes on as before.
    session().addTender(id, cash(2250));
    await _rest();
    expect(s().bills, isEmpty);
    expect(plan.calls.last, 'close $id settled');
  });

  test('one only the back office has is ours again, choices and discount included', () async {
    final id = await serve();
    session().setDiscount(id, fixedMinor: 250, reason: 'Regular');
    await _rest();
    // As an older version left it: nothing kept on the device.
    box!.dispose();
    box = null;
    SharedPreferences.setMockInitialValues({});
    await open();
    expect(s().bills, isEmpty);
    await session().pullBills();
    final back = s().bills[id]!;
    expect(back.heldBy, isNull);
    expect(back.lines.last.choices.map((c) => (c.name, c.priceMinor, c.plu)), [('Rare', 0, null), ('Peppercorn sauce', 250, 9)]);
    expect(back.totalMinor, 3000);
  });

  test('one an older version left on the plan though it was paid is closed there, not brought back', () async {
    final id = await serve();
    plan.paid.add(id);
    box!.dispose();
    box = null;
    SharedPreferences.setMockInitialValues({});
    await open();
    plan.calls.clear();
    // The back office is starting again: nobody can say yet, so it waits.
    plan.trouble = 503;
    await session().pullBills();
    expect(s().bills, isEmpty);
    plan.trouble = null;
    await session().pullBills();
    await _rest();
    expect(s().bills, isEmpty);
    expect(plan.calls, ['read', 'read', 'close $id settled']);
  });

  test('paid here while the back office could not be told: not back, and it is told', () async {
    final id = await serve();
    plan.down = true;
    session().addTender(id, cash(3250));
    await _rest();
    expect(s().bills, isEmpty);
    await open();
    plan
      ..down = false
      ..calls.clear();
    await session().pullBills();
    await _rest();
    expect(s().bills, isEmpty);
    expect(plan.calls, ['read', 'close $id settled']);
    await session().pullBills();
    await _rest();
    expect(plan.calls, ['read', 'close $id settled', 'read'], reason: 'once is enough');
  });

  test('paid or closed elsewhere: not back, and part money taken here is said', () async {
    final id = await serve();
    session().addTender(id, cash(1000));
    await _rest();
    plan
      ..bills.clear()
      ..removed.add(id)
      ..calls.clear();
    await open();
    await session().pullBills();
    expect(s().bills, isEmpty);
    expect(s().alerts, ['Table 7 was closed on another device. £10.00 had been paid on it here.']);
    expect(plan.calls, ['read']);

    // The mark of a closed bill is gone after a day: not there is closed too.
    final other = await serve();
    plan
      ..bills.clear()
      ..removed.clear();
    await open();
    await session().pullBills();
    expect(s().bills[other], isNull);
  });

  test('taken over by a till meanwhile: it is the till\'s, and a change here is not sent over it', () async {
    final id = await serve();
    plan.bills[id] = {...plan.bills[id]!, 'terminal': 'Main till', 'rev': ++plan.rev};
    plan.calls.clear();
    await open();
    session().addLine(id, _becks);
    await _rest();
    expect(plan.calls, isEmpty, reason: 'not before the plan was read');
    await session().pullBills();
    await _rest();
    expect(s().bills[id]!.heldBy, 'Main till');
    expect(s().bills[id]!.lines, hasLength(2));
    expect(plan.calls, ['read']);
  });

  test('changed with no connection: sent once the plan is read; an older copy kept gives way', () async {
    final id = await serve();
    final kept = (await SharedPreferences.getInstance()).getString('vesopa_go_bills@$_office')!;
    plan.down = true;
    session().addLine(id, _becks);
    await _rest();
    await open();
    plan
      ..down = false
      ..calls.clear();
    await session().pullBills();
    await _rest();
    expect(plan.calls, ['read', 'save $id']);
    expect((plan.bills[id]!['payload'] as Map)['total_minor'], 3750);
    expect(s().bills[id]!.totalMinor, 3750);

    // What the device kept is from before that last beer.
    box!.dispose();
    box = null;
    await (await SharedPreferences.getInstance()).setString('vesopa_go_bills@$_office', kept);
    await open();
    expect(s().bills[id]!.totalMinor, 3250);
    plan.calls.clear();
    await session().pullBills();
    await _rest();
    expect(s().bills[id]!.totalMinor, 3750);
    expect(plan.calls, ['read']);
  });

  test('a venue with no tills: its bills are on this device alone, and the sale being rung up is on the screen', () async {
    box!.dispose();
    box = null;
    venue(VenueMode.standalone);
    await open();
    final sale = session().openTab('Sale');
    session().addLine(sale.id, _becks);
    await _rest();
    await open();
    expect(s().bills[sale.id]!.totalMinor, 500);
    expect(box!.read(currentSaleProvider), sale.id);
    session().addTender(sale.id, cash(500));
    await _rest();
    await open();
    expect(s().bills, isEmpty);
    expect(box!.read(currentSaleProvider), isNull);
    expect(plan.calls, isEmpty);
  });

  test('a change that did not get through goes when the plan is next read, and only then', () async {
    final id = await serve();
    plan.down = true;
    session().addLine(id, _becks);
    await _rest();
    plan
      ..down = false
      ..calls.clear();
    await session().pullBills();
    await _rest();
    expect(plan.calls, ['read', 'save $id']);
    expect((plan.bills[id]!['payload'] as Map)['total_minor'], 3750);
    await session().pullBills();
    await _rest();
    expect(plan.calls, ['read', 'save $id', 'read'], reason: 'once is enough');
  });

  test('what was paid is on the plan: another device does not ask for it again, and it is back without the kept copy', () async {
    final id = await serve();
    session().addTender(id, cash(1000));
    await _rest();
    final row = plan.bills[id]!;
    expect((row['payload'] as Map)['payments'], [
      containsPair('id', 'c1000'),
    ]);

    // Nothing kept on the device.
    box!.dispose();
    box = null;
    SharedPreferences.setMockInitialValues({});
    await open();
    await session().pullBills();
    expect((s().bills[id]!.dueMinor, s().bills[id]!.tenders.single.kind), (2250, 'cash'));

    // Another Go sees whose it is, and that a part of it is paid there.
    plan.bills[id] = {...row, 'terminal': 'iPhone (Vesopa Go) 9999', 'rev': ++plan.rev};
    await session().pullBills();
    expect(s().bills[id]!.heldBy, 'iPhone (Vesopa Go) 9999');
    expect(await session().claim(id), isFalse);
  });

  test('taken over by a till that was never told of a payment here: it is said', () async {
    final id = await serve();
    plan.down = true;
    session().addTender(id, cash(1000));
    await _rest();
    plan
      ..down = false
      ..bills[id] = {...plan.bills[id]!, 'terminal': 'Main till', 'rev': ++plan.rev}
      ..calls.clear();
    await session().pullBills();
    await _rest();
    expect(s().bills[id]!.heldBy, 'Main till');
    expect(s().alerts, ['Table 7 is on Main till now. £10.00 paid on it here is not on its bill there.']);
    expect(plan.calls, ['read'], reason: 'never over the till\'s');
  });

  test('taken over by a till while a payment on it may have gone back: it is said', () async {
    final id = await serve();
    session().addTender(id, cash(1000));
    final paid = s().bills[id]!.tenders.single;
    await session().givingBack(id, paid.id, GivingBack(id: 'r', reason: 'Wrong amount', by: 'Sam', at: DateTime.now()));
    await _rest();
    plan.bills[id] = {...plan.bills[id]!, 'terminal': 'Main till', 'rev': ++plan.rev};
    await session().pullBills();
    expect(s().bills[id]!.heldBy, 'Main till');
    expect(s().alerts, ['Table 7 is on Main till now. £10.00 of it was to go back, and we do not know yet if it did: check it before more is taken there.']);
  });

  test('taken over by a till while the customer paid a part by card here: it is said', () async {
    final id = await serve();
    plan.bills[id] = {...plan.bills[id]!, 'terminal': 'Main till', 'rev': ++plan.rev};
    await session().pullBills();
    expect(s().alerts, isEmpty);
    session().addTender(id, Tender(id: 'pi_1', amountMinor: 1000, kind: 'machine', at: DateTime.now(), reference: 'pi_1'));
    plan.bills[id] = {...plan.bills[id]!, 'rev': ++plan.rev};
    await session().pullBills();
    expect(s().alerts, ['Table 7 is on Main till now. £10.00 paid on it here is not on its bill there.']);
  });

  test('taking a bill over takes it as it stands there now, with its extras, prices and discount', () async {
    final id = await serve();
    session().setDiscount(id, fixedMinor: 300, reason: 'Regular');
    await _rest();
    plan.bills[id] = {...plan.bills[id]!, 'terminal': 'iPhone (Vesopa Go) 9999', 'rev': ++plan.rev};
    await session().pullBills();
    expect(s().bills[id]!.totalMinor, 2950, reason: 'as the other device has it');

    // One more beer there, not heard of here yet.
    final there = Map<String, dynamic>.from(plan.bills[id]!['payload'] as Map);
    final lines = [...there['lines'] as List];
    lines[0] = {...lines[0] as Map, 'quantity': 3, 'unit_price_minor': 450};
    plan.bills[id] = {...plan.bills[id]!, 'payload': {...there, 'lines': lines, 'total_minor': 3300}, 'total_minor': 3300};
    expect(await session().claim(id), isTrue);
    await _rest();
    final now = s().bills[id]!;
    expect((now.heldBy, now.lines.first.quantity, now.lines.first.product.priceMinor, now.totalMinor), (null, 3, 450, 3300));
    expect((plan.bills[id]!['payload'] as Map)['total_minor'], 3300);
  });
}
