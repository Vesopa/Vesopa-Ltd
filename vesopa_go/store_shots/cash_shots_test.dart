// ignore_for_file: invalid_use_of_visible_for_testing_member
// Cash & stock at the size of an iPad and a phone, for a look:
//   FLUTTER_ROOT=<sdk> flutter test store_shots/cash_shots_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/cash_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/theme.dart';

import 'shots.dart';

const _manager = Clerk(id: 1, name: 'Meirion', pin: '1111');
const _clerk = Clerk(id: 2, name: 'Sian', pin: '2222', permissions: '{"is_manager":false,"can_no_sale":true,"can_expense":true,"can_wastage":true}');

String _at(int h, int m) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, h, m).toUtc().toIso8601String();
}

Map<String, Object?> _e(int n, String kind, int minor, String reason, String who, int h, int m, {String terminal = 'Main till', String? what}) =>
    {'id': '$n', 'kind': kind, 'amount_minor': minor, 'reason': reason, 'staff_name': who, 'terminal': terminal, 'at': _at(h, m), 'what': what};

class _Api extends TapApi {
  _Api({this.down = false});
  final bool down;

  @override
  Future<Map<String, dynamic>> drawer({String? terminal, required int clerkId, required String pin}) async {
    if (down) throw const TapApiError(0, 'No connection');
    return {
      'since': _at(0, 0), 'figures': clerkId == 1, 'can_float': true, //
      if (clerkId == 1) ...{'float_minor': 15000, 'cash_sales_minor': 118640, 'paid_in_minor': 5000, 'paid_out_minor': 4370, 'cash_refunds_minor': 1250, 'expected_minor': 133020},
      'events': [
        _e(1, 'expense', 420, 'Milk', 'Sian', 16, 42),
        _e(2, 'no_sale', 0, '', 'Meirion', 16, 5),
        _e(3, 'wastage', 0, 'Spilled', 'Aisha', 15, 31, what: '2 × Pint of Bitter'),
        _e(4, 'refund', 1250, 'Wrong item: 1× Fish and chips', 'Meirion', 14, 58),
        _e(5, 'expense', 2500, 'Window cleaner', 'Meirion', 13, 20),
        _e(6, 'paid_in', 5000, 'Change from the bank', 'Meirion', 12, 15),
        _e(7, 'wastage', 0, 'Sent back', 'Sian', 12, 2, what: '1 × Halloumi salad'),
        _e(8, 'expense', 1450, 'Taxi', 'Sian', 11, 40),
        _e(9, 'float', 15000, '', 'Meirion', 9, 2),
        _e(10, 'no_sale', 0, '', 'Meirion', 8, 58),
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => {
        'open': [
          {'staff_id': 1, 'clocked_in_at': _at(8, 55)}
        ]
      };
}

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    Journal.persist = false;
  });

  Future<void> open(WidgetTester tester, Size size, {Brightness b = Brightness.dark, Clerk clerk = _manager, bool down = false}) async {
    shotSize(tester, size);
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_Api(down: down))]);
    addTearDown(box.dispose);
    Map<String, Object?> p(int plu, String name, String dept) => {'pluid': plu, 'product_name': name, 'price': '5.20', 'department_name': dept};
    box.read(tapProvider.notifier).debugLoad({
      'config': const {},
      'products': [
        p(1, 'Pint of Bitter', 'Draught'), p(2, 'Pint of Lager', 'Draught'), p(3, 'House red, large', 'Wine'), p(4, 'Halloumi salad', 'Food'), //
        p(5, 'Fish and chips', 'Food'), p(6, 'Sticky toffee pudding', 'Desserts'), p(7, 'Flat white', 'Hot drinks'), p(8, 'Toastie', 'Food'),
      ],
    }, venue: const Venue(name: 'The Vesopa Kitchen', office: 'k@venue.test', mode: VenueMode.connected), clerk: clerk);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      // Round the whole app, so a box over the page is in the picture too.
      child: RepaintBoundary(
        child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: Tp.theme(b),
        home: Scaffold(appBar: AppBar(titleSpacing: 0, leading: const Icon(Icons.menu), title: const Text('Cash & stock')), body: const CashPage()),
      )),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  for (final (name, size, b) in const [('ipad', ipad, Brightness.dark), ('ipad-light', ipad, Brightness.light), ('up', ipadUp, Brightness.dark), ('phone', phone, Brightness.dark), ('phone-light', phone, Brightness.light)]) {
    testWidgets('cash $name', (tester) async {
      await open(tester, size, b: b);
      await shot(tester, 'cash-$name');
      await press(tester, 'cash-paid-out');
      for (final k in ['4', '2', '0']) {
        await press(tester, 'pad-$k');
      }
      await press(tester, 'reason-Milk');
      await shot(tester, 'cash-$name-paid-out');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await press(tester, 'cash-wastage');
      if (size == phone) await shot(tester, 'cash-$name-wastage-list');
      await press(tester, 'waste-plu1');
      await press(tester, 'waste-more');
      await press(tester, 'reason-Spilled');
      await shot(tester, 'cash-$name-wastage');
    });
  }

  testWidgets('cash blind, float and no connection', (tester) async {
    await open(tester, ipad, clerk: _clerk);
    await shot(tester, 'cash-ipad-blind');
    await press(tester, 'cash-float');
    await press(tester, 'quick-150');
    await shot(tester, 'cash-ipad-float');
  });
  testWidgets('cash with no connection', (tester) async {
    await open(tester, phone, down: true);
    await shot(tester, 'cash-phone-offline');
  });
}
