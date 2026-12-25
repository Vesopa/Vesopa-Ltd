// Open bills (owner's design, 2026-12-25): the list and the bill beside it on
// an iPad, its own page on a phone; finding, sorting, those left from earlier
// days, one held on another till, and closing one nobody will pay.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/counter/ui/sales_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/demo_venue.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/pages/bill.dart';
import 'package:vesopa_go/ui/pages/open_bills.dart';
import 'package:vesopa_go/ui/theme.dart';

final _now = DateTime.now();
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
const _sam = Clerk(id: 1, name: 'Sam', pin: '1111', permissions: demoManagerKeys);
const _alex = Clerk(id: 2, name: 'Alex', pin: '2222', group: 'Floor', permissions: demoStaffKeys);

BillLine _l(String name, int minor, {int n = 1, bool sent = false, int seat = 0, List<Choice> choices = const [], String note = ''}) =>
    BillLine(id: 'l-$name', product: Product(id: name, name: name, priceMinor: minor, category: 'c'), quantity: n, sent: sent, seat: seat, choices: choices, note: note);

Bill _b(String id, String name, int minor,
        {int? table, DateTime? opened, String clerk = 'Sam', int? staff = 1, String? held, int covers = 0, List<BillLine>? lines, List<Tender> tenders = const []}) =>
    Bill(
      id: id,
      name: name,
      tableId: table == null ? null : 'table-$table',
      tableNumber: table,
      covers: covers,
      clerk: clerk,
      staffId: staff,
      heldBy: held,
      openedAt: opened,
      lines: lines ?? [_l('Lager', minor)],
      tenders: tenders,
    );

/// A row's second line, whose words are held together with hard spaces.
Finder _row(String words) =>
    find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().replaceAll('\u00A0', ' ') == words);

Tender _paid(int minor) => Tender(id: 'p$minor', amountMinor: minor, kind: 'cash', at: _now);

class _Api extends TapApi {
  Map<String, dynamic> feed = const {'rev': 1, 'bills': <dynamic>[], 'removed': <dynamic>[]};
  int asked = 0;
  final done = <String>[];
  final posts = <(String, Map<String, Object?>)>[];

  @override
  Future<Map<String, dynamic>> openBills({int since = 0}) async {
    asked++;
    return feed;
  }

  @override
  Future<Map<String, dynamic>> claimBill(String id, String terminal) async {
    done.add('claim $id');
    return const {};
  }

  @override
  Future<void> retireBill(String id, {String reason = 'settled'}) async {
    done.add('retire $id $reason');
    feed = {'rev': 2, 'bills': const <dynamic>[], 'removed': [{'id': id}]};
  }

  @override
  Future<Map<String, dynamic>> saveBill(Map<String, Object?> bill) async => const {};
  @override
  Future<List<String>> reasons(String action) async => const ['Training or test', 'Customer left'];
  @override
  Future<List<dynamic>> receipts({required DateTime from, required DateTime to, int limit = 200}) async => const [];
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    return const {};
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  group('Finding and sorting', () {
    final at = DateTime(2026, 12, 25, 19);
    final all = [
      _b('a', 'Table 7', 2460, table: 7, opened: DateTime(2026, 12, 25, 18), clerk: 'Ann', staff: 3),
      _b('b', 'Rhys', 1200, opened: DateTime(2026, 12, 25, 18, 30)),
      _b('c', 'Table 17', 500, table: 17, opened: DateTime(2026, 12, 25, 17)),
      _b('d', 'Tab', 380, clerk: 'Gwen', staff: 4, held: 'Main till'),
      _b('e', 'Table 2', 990, table: 2, opened: DateTime(2026, 12, 20, 12)),
    ];
    List<String> ids({String q = '', BillFilter f = BillFilter.all, BillSort s = BillSort.longest, Map<String, BillFacts> facts = const {}}) {
      final r = findBills(all, query: q, filter: f, sort: s, me: _sam, facts: facts, at: at);
      return [...r.now.map((b) => b.id), '|', ...r.old.map((b) => b.id)];
    }

    test('by table, name, clerk and amount', () {
      expect(ids(q: 'table 7'), ['a', '|'], reason: 'and not Table 17');
      expect(ids(q: '7'), ['a', '|']);
      expect(ids(q: 'rhys'), ['b', '|']);
      expect(ids(q: 'gwen'), ['d', '|']);
      expect(ids(q: '£24.6'), ['a', '|']);
      expect(ids(q: 'nobody'), ['|']);
    });

    test('tables, tabs and mine', () {
      expect(ids(f: BillFilter.tables), ['c', 'a', '|', 'e']);
      expect(ids(f: BillFilter.tabs), ['b', 'd', '|']);
      expect(ids(f: BillFilter.mine), ['c', 'b', '|', 'e']);
    });

    test('mine are by the number of the clerk, and by name only without one', () {
      final two = [_b('a', 'A', 100, clerk: 'Sam', staff: 9), _b('b', 'B', 100, clerk: 'Sam', staff: null), _b('c', 'C', 100, clerk: 'Samuel', staff: null), _b('d', 'D', 100, clerk: 'S. Jones')];
      expect([for (final b in findBills(two, filter: BillFilter.mine, me: _sam, at: at).now) b.id], ['b', 'd']);
      expect(findBills(two, filter: BillFilter.mine, at: at).now, isEmpty);
    });

    test('in the order asked for, with those from earlier days always last', () {
      expect(ids(), ['c', 'a', 'b', 'd', '|', 'e'], reason: 'one that does not say when it was opened goes after those that do');
      expect(ids(s: BillSort.newest), ['b', 'a', 'c', 'd', '|', 'e']);
      expect(ids(s: BillSort.amount), ['a', 'b', 'c', 'd', '|', 'e']);
      expect(ids(s: BillSort.table), ['a', 'c', 'b', 'd', '|', 'e']);
      expect(ids(facts: {'d': (opened: DateTime(2026, 12, 19), paidMinor: 0)}), ['c', 'a', 'b', '|', 'd', 'e']);
    });

    test('how long it has been open, and what counts as an earlier day', () {
      expect(openFor(DateTime(2026, 12, 25, 18, 18), at), '42 min');
      expect(openFor(DateTime(2026, 12, 25, 17), at), '2 h');
      expect(openFor(DateTime(2026, 12, 25, 16, 55), at), '2 h 5 min');
      expect(openFor(at, at), 'Just now');
      expect(leftOver(DateTime(2026, 12, 24, 23, 50), DateTime(2026, 12, 25, 0, 10)), isFalse, reason: "a bar's evening goes past midnight");
      expect(leftOver(DateTime(2026, 12, 24, 21), DateTime(2026, 12, 25, 9)), isTrue);
      expect(leftOver(null, at), isFalse);
      expect(openFor(DateTime(2026, 12, 25, 21), at), 'Just now', reason: "a till's clock ahead of this one");
      expect(leftOver(DateTime(2026, 12, 26, 2), at), isFalse);
      expect(dayWords(DateTime(2026, 12, 24, 21), at), 'Yesterday');
      expect(dayWords(DateTime(2026, 12, 20), at), '20/12/26');
      expect(shortTerminal('iPhone (Vesopa Go) 3F2A'), 'iPhone 3F2A');
    });

    test("a till's bill says when its first item went on, and what was paid there", () {
      final f = billFacts({
        'bills': [
          {
            'id': 'd',
            'payload': {
              'lines': [
                {'id': '1', 'added_at': '2026-12-20T13:05:00.000'},
                {'id': '2', 'added_at': '2026-12-20T12:40:00.000'},
                {'id': '3'},
              ],
              'payments': [
                {'amount_minor': 200},
                {'amount_minor': 50},
              ],
            },
          },
          {'id': 'x', 'payload': {'lines': const <dynamic>[]}},
          {'id': 'y', 'payload': null},
        ],
      });
      expect(f['d'], (opened: DateTime(2026, 12, 20, 12, 40), paidMinor: 250));
      expect(f['x'], (opened: null, paidMinor: 0));
      expect(f.containsKey('y'), isFalse);
      expect(dueOf(all[3], f), 130);
    });
  });

  Future<(_Api, ProviderContainer)> open(WidgetTester tester, Size size, List<Bill> bills, {double text = 1, Clerk clerk = _sam, Map<String, dynamic>? feed, Widget? page, Brightness b = Brightness.dark}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final api = _Api();
    if (feed != null) api.feed = feed;
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    final session = box.read(tapProvider.notifier)..debugLoad(const {'config': <String, dynamic>{}}, venue: _venue, clerk: clerk);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    session.state = box.read(tapProvider).copyWith(staff: const [_sam, _alex], bills: {for (final x in bills) x.id: x});
    await tester.pumpWidget(UncontrolledProviderScope(
      key: UniqueKey(),
      container: box,
      child: MaterialApp(theme: Tp.theme(b), home: page ?? Scaffold(appBar: AppBar(title: const Text('Bills')), body: const BillsPage())),
    ));
    await tester.pumpAndSettle();
    return (api, box);
  }

  Future<void> press(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  DateTime ago(int minutes) => _now.subtract(Duration(minutes: minutes));
  List<Bill> some() => [
        _b('t4', 'Table 4', 0, table: 4, opened: ago(42), clerk: 'Ann', staff: 3, covers: 2, tenders: [
          _paid(1000)
        ], lines: [
          _l('Sirloin', 2450, sent: true, seat: 1, choices: const [Choice('Medium'), Choice('Chips')], note: 'No sauce'),
          _l('Lager', 550, n: 2, seat: 2),
        ]),
        _b('rhys', 'Rhys', 1200, opened: ago(12)),
        _b('till', 'Table 9', 800, table: 9, clerk: 'Gwen', staff: 4, held: 'Main till'),
        _b('old', 'Tab', 380, opened: _now.subtract(const Duration(days: 9)), clerk: 'Gwen', staff: 4, held: 'Main till'),
      ];

  const ipad = Size(1080, 810);
  const phone = Size(390, 844);

  /// The till, or this device elsewhere, changes the bills.
  void change(ProviderContainer box, Map<String, Bill> Function(Map<String, Bill>) f) {
    final session = box.read(tapProvider.notifier);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    session.state = box.read(tapProvider).copyWith(bills: f(Map.of(box.read(tapProvider).bills)));
  }

  /// The open-bills feed with [id] as a till shares it.
  Map<String, dynamic> shared(String id, {DateTime? opened, int paid = 0}) => {
        'rev': 1,
        'removed': const <dynamic>[],
        'bills': [
          {
            'id': id,
            'payload': {
              'lines': [
                {'added_at': opened?.toIso8601String()},
              ],
              'payments': [
                if (paid > 0) {'amount_minor': paid},
              ],
            },
          },
        ],
      };

  group('On the screen', () {
    testWidgets('an iPad has the bill beside the list, and the receipts one press away', (tester) async {
      await open(tester, ipad, some());
      expect(find.text('Open 4'), findsOneWidget);
      expect(find.text('Paid today'), findsNothing);
      expect(find.text('4 bills', findRichText: true), findsOneWidget);
      expect(_row('42 min · Ann · 3 items'), findsOneWidget);
      expect(_row('12 min · Sam · 1 item'), findsOneWidget);
      expect(_row('Gwen · 1 item'), findsOneWidget, reason: 'nothing is guessed');
      expect(find.text('Left from earlier days'), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const ValueKey('bill-old'))).dy, greaterThan(tester.getTopLeft(find.byKey(const ValueKey('bills-old'))).dy));
      // The longest open is beside it: 35.50 less the 10.00 already paid.
      expect(find.text('Medium, Chips'), findsOneWidget);
      expect(find.text('No sauce'), findsOneWidget);
      expect(find.text('Take payment £25.50'), findsOneWidget);
      expect(find.text('cash £10.00'), findsOneWidget);
      await press(tester, 'bill-rhys');
      expect(find.text('Take payment £12.00'), findsOneWidget);
      expect(find.byType(BillPage), findsNothing);
      await press(tester, 'bills-page-1');
      expect(find.byType(SalesPage), findsOneWidget);
    });

    testWidgets('the service charge, and the splits: by seat only with seats', (tester) async {
      await open(tester, ipad, some());
      await press(tester, 'service-10.0');
      expect(find.text('Take payment £29.05'), findsOneWidget);
      await press(tester, 'bill-split');
      expect(find.byKey(const ValueKey('split-seat')), findsOneWidget);
      await press(tester, 'split-equally');
      expect(find.text('£14.53 each'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await press(tester, 'bill-rhys');
      await press(tester, 'bill-split');
      expect(find.byKey(const ValueKey('split-seat')), findsNothing);
    });

    testWidgets('a phone opens it on a page of its own, and Add items goes to the sale screen', (tester) async {
      final (_, box) = await open(tester, phone, some());
      expect(find.byType(BillView), findsNothing);
      await press(tester, 'bill-t4');
      expect(find.byType(BillPage), findsOneWidget);
      expect(find.text('Take payment £25.50'), findsOneWidget);
      await press(tester, 'bill-add');
      expect(box.read(currentSaleProvider), 't4');
      expect(box.read(shellPageProvider), 0);
      expect(find.byType(BillPage), findsNothing);
    });

    testWidgets('one on another till is taken over before it is changed', (tester) async {
      final (api, box) = await open(tester, ipad, some());
      await press(tester, 'bill-till');
      expect(find.byKey(const ValueKey('bill-pay')), findsNothing);
      expect(find.byKey(const ValueKey('bill-more')), findsNothing, reason: 'somebody there may be serving it');
      await press(tester, 'bill-take-over');
      expect(find.text('Table 9 is open on Main till'), findsOneWidget);
      await press(tester, 'take-over-yes');
      expect(api.done, ['claim till']);
      expect(box.read(tapProvider).bills['till']!.heldBy, isNull);
      expect(find.text('Take payment £8.00'), findsOneWidget);
    });

    testWidgets('one part paid on a till is finished there', (tester) async {
      await open(tester, ipad, some(), feed: {
        'rev': 1,
        'removed': const <dynamic>[],
        'bills': [
          {
            'id': 'till',
            'payload': {
              'lines': [
                {'added_at': ago(30).toUtc().toIso8601String()},
              ],
              'payments': [
                {'amount_minor': 300},
              ],
            },
          },
        ],
      });
      expect(_row('30 min · Gwen · 1 item'), findsOneWidget);
      await press(tester, 'bill-till');
      expect(find.text('Part of this bill is paid on Main till. Take the rest there.'), findsOneWidget);
      expect(find.byKey(const ValueKey('bill-take-over')), findsNothing);
      expect(find.text('£5.00'), findsNWidgets(2), reason: 'in the list and beside it');
    });

    testWidgets('one left from an earlier day is closed, with a reason and the void key', (tester) async {
      final (api, box) = await open(tester, ipad, some());
      await press(tester, 'bill-old');
      await press(tester, 'bill-more');
      await press(tester, 'bill-close');
      await tester.tap(find.text('Training or test'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(api.done, ['claim old', 'retire old cancelled'], reason: 'claimed first, so its till lets go of it');
      expect(box.read(tapProvider).bills.containsKey('old'), isFalse);
      expect(find.text('Open 3'), findsOneWidget);
    });

    testWidgets('closing needs the void key, or a manager', (tester) async {
      final (_, box) = await open(tester, ipad, some(), clerk: _alex);
      await press(tester, 'bill-rhys');
      await press(tester, 'bill-more');
      await press(tester, 'bill-close');
      await tester.enterText(find.byType(TextField).last, '2222');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(box.read(tapProvider).bills.containsKey('rhys'), isTrue);
      ScaffoldMessenger.of(tester.element(find.byType(BillsPage))).clearSnackBars();
      await tester.pumpAndSettle();
      await press(tester, 'bill-more');
      await press(tester, 'bill-close');
      await tester.enterText(find.byType(TextField).last, '1111');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Customer left'));
      await tester.pumpAndSettle();
      expect(box.read(tapProvider).bills.containsKey('rhys'), isFalse);
    });

    testWidgets('closing one the kitchen has is one void in the log, and the kitchen is told', (tester) async {
      const burger = Product(id: 'p1', name: 'Burger', priceMinor: 1000, category: 'food', stations: ['kp1']);
      final (api, box) = await open(tester, ipad, [
        _b('mo', 'Mo', 0, lines: [const BillLine(id: 'l1', product: burger, quantity: 2, sent: true), _l('Lager', 550)]),
      ]);
      await press(tester, 'bill-mo');
      await press(tester, 'bill-more');
      await press(tester, 'bill-close');
      await tester.tap(find.text('Customer left'));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(box.read(tapProvider).bills.containsKey('mo'), isFalse);
      final log = [for (final (path, body) in api.posts) if (path == '/till/voids') body].single;
      expect([log['scope'], log['items'], log['amount_minor'], log['clerk_pin']], ['sale', '2x Burger, 1x Lager (approved by Sam)', 2550, '1111']);
      expect([for (final (path, body) in api.posts) if (path == '/till/kitchen/tickets') body['kind']], ['void']);
    });

    testWidgets('on a phone, a bill paid in full goes back to the list', (tester) async {
      final (_, box) = await open(tester, phone, some());
      await press(tester, 'bill-rhys');
      await press(tester, 'bill-pay');
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      expect(box.read(tapProvider).bills.containsKey('rhys'), isFalse);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(BillPage), findsNothing);
      expect(find.byKey(const ValueKey('open-bills')), findsOneWidget);
    });

    testWidgets('a share paid leaves the bill where it was', (tester) async {
      final (_, box) = await open(tester, phone, some());
      await press(tester, 'bill-t4');
      await press(tester, 'bill-split');
      await press(tester, 'split-equally');
      await tester.tap(find.text('2 people'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(BillPage), findsOneWidget);
      expect(box.read(tapProvider).bills['t4']!.dueMinor, 1275);
      expect(find.text('Take payment £12.75'), findsOneWidget);
    });

    testWidgets('the bill beside the list stays put as others come and go', (tester) async {
      final (_, box) = await open(tester, ipad, some());
      expect(find.text('Take payment £25.50'), findsOneWidget);
      // One open longer than it comes in from another device, to the top.
      change(box, (b) => b..['early'] = _b('early', 'Table 1', 4000, table: 1, opened: ago(200)));
      await tester.pumpAndSettle();
      expect(find.text('Open 5'), findsOneWidget);
      expect(find.text('Take payment £25.50'), findsOneWidget, reason: 'the clerk has not chosen another');
      // Paid on another till: it says so, and no other bill takes its place.
      change(box, (b) => b..remove('t4'));
      await tester.pumpAndSettle();
      expect(find.text('This bill is no longer open'), findsOneWidget);
      expect(find.byKey(const ValueKey('bill-pay')), findsNothing);
      await press(tester, 'bill-rhys');
      expect(find.text('Take payment £12.00'), findsOneWidget);
      // Out of a search, the one found is beside it, and stays when it is cleared.
      await tester.enterText(find.byKey(const ValueKey('bills-search')), 'table 1');
      await tester.pumpAndSettle();
      expect(find.text('Take payment £40.00'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('bills-search')), '');
      await tester.pumpAndSettle();
      expect(find.text('Take payment £40.00'), findsOneWidget);
    });

    testWidgets('paid here, the pane says so', (tester) async {
      await open(tester, ipad, some());
      await press(tester, 'bill-rhys');
      await press(tester, 'bill-pay');
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(BillsPage), findsOneWidget);
      expect(find.text('Paid and closed'), findsOneWidget);
      expect(find.text('Rhys'), findsOneWidget);
    });

    testWidgets('taken by another till while a split is asked, nothing is charged', (tester) async {
      final (_, box) = await open(tester, ipad, some());
      await press(tester, 'bill-split');
      await press(tester, 'split-equally');
      change(box, (b) => b..['t4'] = b['t4']!.copyWith(heldBy: 'Main till'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 people'));
      await tester.pumpAndSettle();
      expect(find.text('Cash'), findsNothing);
      expect(find.text('Table 4 is open on Main till'), findsOneWidget);
    });

    testWidgets('a share is never more than is left to pay', (tester) async {
      // 24.50 and 11.00, with 20.00 already paid: 15.50 left.
      final bill = some().first;
      final part = bill.copyWith(tenders: [_paid(2000)]);
      await open(tester, ipad, [part]);
      await press(tester, 'bill-split');
      await press(tester, 'split-seat');
      expect(find.text('£24.50'), findsOneWidget, reason: "only the line's own price");
      expect(find.text('£15.50'), findsWidgets);
      await tester.tap(find.text('Seat 1').last);
      await tester.pumpAndSettle();
      expect(find.text('Cash'), findsOneWidget);
      expect(itemsShare(part, const {'l-Sirloin': 1}), 1550);
      expect(itemsShare(bill, const {'l-Lager': 1}), 550);
      expect(itemsShare(bill, const {'l-Sirloin': 1, 'l-Lager': 2}), 2550, reason: 'the last items are all of the rest');
      expect(itemsShare(bill, const {}), 0);
    });

    testWidgets('part paid on a till since the page was read: not taken over', (tester) async {
      final (api, box) = await open(tester, ipad, some(), feed: shared('till', opened: ago(30)));
      await press(tester, 'bill-till');
      await press(tester, 'bill-take-over');
      api.feed = shared('till', opened: ago(30), paid: 300);
      await press(tester, 'take-over-yes');
      expect(api.done, isEmpty);
      expect(box.read(tapProvider).bills['till']!.heldBy, 'Main till');
      expect(find.byKey(const ValueKey('bill-take-over')), findsNothing);
      expect(find.text('Part of this bill is paid on Main till. Take the rest there.'), findsWidgets);
    });

    testWidgets("a till's part payment shows as soon as its bill comes in again", (tester) async {
      final (api, box) = await open(tester, ipad, some(), feed: shared('till', opened: ago(30)));
      expect(find.text('£3.00 paid'), findsNothing);
      api.feed = shared('till', opened: ago(30), paid: 300);
      change(box, (b) => b..['till'] = b['till']!.copyWith());
      await tester.pumpAndSettle();
      expect(find.text('£3.00 paid'), findsOneWidget);
    });

    testWidgets('one taken over keeps its age, though it is shared again without it', (tester) async {
      final (api, _) = await open(tester, ipad, some(), feed: shared('till', opened: _now.subtract(const Duration(days: 3))));
      expect(find.descendant(of: find.byKey(const ValueKey('bills-old')), matching: find.text('2')), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('bill-till')), 100, scrollable: find.descendant(of: find.byKey(const ValueKey('open-bills')), matching: find.byType(Scrollable)));
      await press(tester, 'bill-till');
      await press(tester, 'bill-take-over');
      await tester.tap(find.byKey(const ValueKey('take-over-yes')));
      api.feed = shared('till');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bill-pay')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('bills-old')), matching: find.text('2')), findsOneWidget);
    });

    testWidgets('not closed when another till took it while the reason was asked', (tester) async {
      final (api, box) = await open(tester, ipad, some());
      await press(tester, 'bill-rhys');
      await press(tester, 'bill-more');
      await press(tester, 'bill-close');
      change(box, (b) => b..['rhys'] = b['rhys']!.copyWith(heldBy: 'Main till'));
      await tester.tap(find.text('Customer left'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(api.done, isEmpty);
      expect(box.read(tapProvider).bills.containsKey('rhys'), isTrue);
    });

    testWidgets('on a phone, a bill closed on another device goes back to the list', (tester) async {
      await open(tester, phone, some());
      await tester.scrollUntilVisible(find.byKey(const ValueKey('bill-old')), 200, scrollable: find.byType(Scrollable).last);
      await press(tester, 'bill-old');
      await press(tester, 'bill-more');
      await press(tester, 'bill-close');
      await tester.tap(find.text('Training or test'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(BillPage), findsNothing);
      expect(find.byKey(const ValueKey('open-bills')), findsOneWidget);
    });

    testWidgets('a table with nothing on it offers to add to it, and no payment', (tester) async {
      final (_, box) = await open(tester, ipad, [_b('t5', 'Table 5', 0, table: 5, opened: ago(1), covers: 2, lines: const [])]);
      expect(_row('1 min · Sam · Nothing on it'), findsOneWidget);
      expect(find.byKey(const ValueKey('bill-pay')), findsNothing);
      expect(find.text('To pay'), findsNothing);
      await press(tester, 'bill-add');
      expect(box.read(currentSaleProvider), 't5');
    });

    testWidgets('on Receipts, a bill coming in does not turn the page', (tester) async {
      final (_, box) = await open(tester, ipad, some());
      await press(tester, 'bills-page-1');
      change(box, (b) => b..remove('rhys'));
      await tester.pumpAndSettle();
      expect(find.text('Open 3'), findsOneWidget);
      expect(find.byType(SalesPage), findsOneWidget);
    });

    testWidgets('no open bills, and a key to start a sale', (tester) async {
      final (_, box) = await open(tester, ipad, const []);
      box.read(shellPageProvider.notifier).go(2);
      expect(find.text('No open bills'), findsOneWidget);
      await press(tester, 'bills-start');
      expect(box.read(shellPageProvider), 0);
    });

    for (final (name, size, text) in [
      ('a small phone with large letters', const Size(320, 568), 2.0),
      ('a small phone', const Size(320, 568), 1.0),
      ('a phone lying down', const Size(844, 390), 1.0),
      ('an iPad upright', const Size(810, 1080), 1.0),
      ('an iPad with large letters', const Size(1080, 810), 2.0),
    ]) {
      testWidgets('nothing spills over on $name', (tester) async {
        final bills = [...some(), _b('none', 'Table 5', 0, table: 5, covers: 2, lines: const [])];
        await open(tester, size, bills, text: text, b: Brightness.light);
        expect(tester.takeException(), isNull);
        // The receipts under the switch, but for a small phone: their one line
        // for a phone lying down is too wide for it (sales_page.dart, low).
        if (size.width > 320 || text > 1.3) {
          await press(tester, 'bills-page-1');
          expect(tester.takeException(), isNull);
        }
        for (final id in ['t4', 'till', 'none', 'gone']) {
          await open(tester, size, bills, text: text, page: BillPage(billId: id));
          expect(tester.takeException(), isNull);
          if (find.byType(ListView).evaluate().isEmpty) continue;
          await tester.drag(find.byType(ListView).first, const Offset(0, -900));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });
    }
  });
}
