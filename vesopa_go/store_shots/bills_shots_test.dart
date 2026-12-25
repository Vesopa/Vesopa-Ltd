// ignore_for_file: invalid_use_of_visible_for_testing_member
// Pictures of Bills (open bills, one bill), for looking at the design.
//   FLUTTER_ROOT=<sdk> flutter test store_shots/bills_shots_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/pages/bill.dart';
import 'package:vesopa_go/ui/theme.dart';

import 'shots.dart';

final _now = DateTime.now();
var _n = 0;
BillLine _l(String name, int minor, {int n = 1, int paid = 0, int seat = 0, List<Choice> choices = const [], String note = ''}) =>
    BillLine(id: 'l${_n++}', product: Product(id: name, name: name, priceMinor: minor, category: 'c'), quantity: n, sent: true, paidQuantity: paid, seat: seat, choices: choices, note: note);

Bill _b(String id, String name, {int? table, Duration? ago, String clerk = 'Ann', int? staff = 1, String? held, int covers = 0, required List<BillLine> lines, List<Tender> tenders = const [], Member? member, double service = 0}) => Bill(
      id: id,
      name: name,
      tableId: table == null ? null : 'table-$table',
      tableNumber: table,
      covers: covers,
      clerk: clerk,
      staffId: staff,
      heldBy: held,
      openedAt: ago == null ? null : _now.subtract(ago),
      lines: lines,
      tenders: tenders,
      member: member,
      serviceChargePercent: service,
    );

List<Bill> _bills() => [
      _b('t7', 'Table 7', table: 7, ago: const Duration(hours: 1, minutes: 12), covers: 4, clerk: 'Meirion', staff: 2, service: 10, member: const Member(id: 'm', name: 'Carys Llewellyn', discountType: 'percent', discountValue: 10), lines: [
        _l('8oz Sirloin', 2450, seat: 1, choices: const [Choice('Medium'), Choice('Chips')], note: 'Sauce on the side'),
        _l('Fish and chips', 1595, n: 2),
        _l('Large red wine', 820, n: 2, seat: 2),
        _l('Sticky toffee pudding', 695),
      ], tenders: [
        Tender(id: 'p', amountMinor: 2000, kind: 'cash', at: _now),
      ]),
      _b('t12', 'Table 12', table: 12, ago: const Duration(minutes: 42), covers: 2, lines: [_l('Vesopa burger', 1495, n: 2), _l('Lager', 550, n: 3), _l('Cola', 320)]),
      _b('rhys', 'Rhys (darts)', ago: const Duration(minutes: 18), lines: [_l('Bitter', 520, n: 4)]),
      _b('g2', 'Garden 2', table: 32, ago: const Duration(minutes: 9), clerk: 'Sian', staff: 3, held: 'Main till', lines: [_l('Americano', 320, n: 2), _l('Welsh cakes', 350)]),
      _b('sale', 'Sale', ago: const Duration(seconds: 20), lines: [_l('Americano', 320)]),
      _b('o1', 'Table 3', table: 3, ago: const Duration(days: 1, hours: 2), clerk: 'Gwen', staff: 4, held: 'Bar till', lines: [_l('Garlic bread', 480)]),
      _b('o2', 'Tab', ago: const Duration(days: 9), clerk: 'Sam', staff: 5, held: 'iPhone (Vesopa Go) 3F2A', lines: [_l('Test product', 100, n: 12)]),
      _b('o3', 'Tab', ago: const Duration(days: 24), clerk: 'Sam', staff: 5, held: 'Main till', lines: [_l('Lager', 550)]),
    ];

class _Api extends TapApi {
  @override
  Future<Map<String, dynamic>> openBills({int since = 0}) async => const {'bills': <dynamic>[]};
  @override
  Future<List<dynamic>> receipts({required DateTime from, required DateTime to, int limit = 200}) async => const [];
}

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  Future<void> open(WidgetTester tester, Size size, {Brightness b = Brightness.dark, List<Bill>? bills, Widget? page}) async {
    shotSize(tester, size, dpr: 1.5);
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_Api())]);
    addTearDown(box.dispose);
    final session = box.read(tapProvider.notifier)
      ..debugLoad(const {'config': <String, dynamic>{}},
          venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Ann', pin: '1'));
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    session.state = box.read(tapProvider).copyWith(bills: {for (final x in bills ?? _bills()) x.id: x});
    await tester.pumpWidget(UncontrolledProviderScope(
      key: UniqueKey(),
      container: box,
      // Outside the app, so its menus and sheets are in the picture too.
      child: RepaintBoundary(child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: Tp.theme(b),
        home: page ??
            Scaffold(
              appBar: AppBar(titleSpacing: 0, leading: const Icon(Icons.menu_rounded), title: const Text('Bills')),
              body: const BillsPage(),
            ),
      )),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('iPad on its side', (tester) async {
    await open(tester, ipad);
    await shot(tester, 'bills_ipad');
    await tester.tap(find.byKey(const ValueKey('bill-split')));
    await tester.pumpAndSettle();
    await shot(tester, 'bills_ipad_split');
    await tester.tapAt(const Offset(900, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bill-g2')));
    await tester.pumpAndSettle();
    await shot(tester, 'bills_ipad_held');
    await tester.tap(find.byKey(const ValueKey('bills-page-1')));
    await tester.pumpAndSettle();
    await shot(tester, 'bills_ipad_receipts');
  });

  testWidgets('iPad in Day', (tester) async {
    await open(tester, ipad, b: Brightness.light);
    await tester.drag(find.byKey(const ValueKey('open-bills')), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bill-o2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bill-more')));
    await tester.pumpAndSettle();
    await shot(tester, 'bills_ipad_day');
  });

  testWidgets('iPad upright', (tester) async {
    await open(tester, ipadUp);
    await shot(tester, 'bills_ipad_up');
  });

  testWidgets('a bill paid while it was shown, long names, one taken over', (tester) async {
    await open(tester, ipad);
    await tester.tap(find.byKey(const ValueKey('bill-rhys')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bill-pay')));
    await tester.pumpAndSettle();
    await shot(tester, 'bills_ipad_pay');
    await tester.tap(find.text('Cash'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await shot(tester, 'bills_ipad_paid');
    final long = [
      _b('l', 'The Pontardawe Rugby Football Club annual dinner, top table by the window', table: 118, ago: const Duration(hours: 5, minutes: 31), clerk: 'Bartholomew Featherstonehaugh', covers: 12, held: 'Function room bar till (Windows)', lines: [
        _l('Slow roasted Welsh lamb shoulder with minted new potatoes and seasonal vegetables', 128950, n: 12, choices: const [Choice('No gravy'), Choice('Extra potatoes'), Choice('Gluten free')]),
      ]),
      _b('e', 'Table 5', table: 5, ago: const Duration(minutes: 1), covers: 1, lines: const []),
    ];
    await open(tester, ipadUp, bills: long, b: Brightness.light);
    await shot(tester, 'bills_ipad_long');
    await open(tester, ipadUp, bills: long.sublist(1));
    await shot(tester, 'bills_ipad_nothing_on_it');
  });

  testWidgets('empty', (tester) async {
    await open(tester, ipad, bills: const []);
    await shot(tester, 'bills_empty');
  });

  testWidgets('phone', (tester) async {
    await open(tester, phone);
    await shot(tester, 'bills_phone');
    await open(tester, phone, page: const BillPage(billId: 't7'));
    await shot(tester, 'bill_phone');
    await open(tester, phone, b: Brightness.light, page: const BillPage(billId: 't12'));
    await shot(tester, 'bill_phone_day');
    await tester.tap(find.byKey(const ValueKey('bill-split')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split-item')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add_circle_outline).first);
    await tester.pumpAndSettle();
    await shot(tester, 'bill_phone_items');
  });

  testWidgets('phone lying down', (tester) async {
    await open(tester, const Size(844, 390));
    await shot(tester, 'bills_phone_side');
    await open(tester, const Size(844, 390), page: const BillPage(billId: 't7'));
    await shot(tester, 'bill_phone_side');
  });
}
