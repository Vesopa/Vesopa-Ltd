// The till's Cancel and New bill keys on the sale screen (2026-12-26): a sale
// the kitchen has, or one part paid, is never said to have come off while it
// stays open, and never in the void log for nothing.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/counter/ui/sell_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/demo_venue.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/pages/give_back_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';

const _burger = Product(id: 'p1', name: 'Burger', priceMinor: 1000, category: 'food', plu: 7, stations: ['kp1']);

class _Api extends TapApi {
  final posts = <(String, Map<String, Object?>)>[];

  @override
  Future<Map<String, dynamic>> openBills({int since = 0}) async => const {'rev': 1, 'bills': <dynamic>[], 'removed': <dynamic>[]};
  @override
  Future<Map<String, dynamic>> saveBill(Map<String, Object?> bill) async => const {};
  @override
  Future<void> retireBill(String id, {String reason = 'settled'}) async {}
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    return const {};
  }

  List<Map<String, Object?>> get voids => [for (final p in posts) if (p.$1 == '/till/voids') p.$2];
}

void main() {
  Future<(_Api, ProviderContainer, String)> open(WidgetTester tester, {bool sent = false, int paid = 0, VenueMode mode = VenueMode.connected}) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _Api();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    final tap = box.read(tapProvider.notifier)
      ..debugLoad({
        'config': {
          'till': {'home_screen_id': 1, 'bottom_bar_screen_id': 2},
        },
        'screens': [
          {'id': 1, 'name': 'Food', 'surface': 'sale', 'rows': 1, 'cols': 1, 'buttons': [{'row': 0, 'col': 0, 'kind': 'function', 'functionKey': 'covers'}]},
          {
            'id': 2, 'name': 'Bar', 'surface': 'bottombar', 'rows': 1, 'cols': 2,
            'buttons': [for (final (i, f) in ['cancel', 'new_bill'].indexed) {'row': 0, 'col': i, 'kind': 'function', 'functionKey': f}],
          },
        ],
      }, venue: Venue(name: 'The Arms', office: 'arms@venue.test', mode: mode), clerk: const Clerk(id: 1, name: 'Sam', pin: '1111', permissions: demoManagerKeys));
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    tap.state = box.read(tapProvider).copyWith(products: const [_burger]);
    final sale = box.read(currentSaleProvider.notifier);
    final id = sale.add(_burger);
    if (sent) tap.send(id);
    if (paid > 0) tap.addTender(id, Tender(id: 'c', amountMinor: paid, kind: 'cash', at: DateTime(2026, 12, 26)));
    await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp(theme: Tp.theme(Brightness.dark), home: const Scaffold(body: SellPage()))));
    await tester.pumpAndSettle();
    api.posts.clear();
    return (api, box, id);
  }

  Future<void> key(WidgetTester tester, String name) async {
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  testWidgets('Cancel, nothing sent or paid: the sale comes off, one void', (tester) async {
    final (api, box, id) = await open(tester);
    await key(tester, 'Cancel');
    await tester.tap(find.byType(ListTile).last);
    await tester.pumpAndSettle();
    expect(box.read(tapProvider).bills.containsKey(id), isFalse);
    expect(api.voids.single['amount_minor'], 1000);
  });

  testWidgets('Cancel on one the kitchen has: closed, one void, and the kitchen is told', (tester) async {
    final (api, box, id) = await open(tester, sent: true);
    await key(tester, 'Cancel');
    await tester.tap(find.byType(ListTile).last);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(box.read(tapProvider).bills.containsKey(id), isFalse, reason: 'said to be off, so it is off');
    expect([for (final v in api.voids) (v['scope'], v['amount_minor'])], [('sale', 1000)]);
    expect([for (final p in api.posts) if (p.$1 == '/till/kitchen/tickets') p.$2['kind']], ['void']);
  });

  testWidgets('Cancel on one part paid: told so, and no void', (tester) async {
    final (api, box, id) = await open(tester, paid: 400);
    await key(tester, 'Cancel');
    expect(find.text('Part of this sale is paid. Take the rest, or press Paid so far to give it back.'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(box.read(tapProvider).bills.containsKey(id), isTrue);
    expect(api.voids, isEmpty);
    expect(box.read(currentSaleProvider), id);
  });

  testWidgets('New bill on one the kitchen has: it waits in Bills, and nothing is said to come off', (tester) async {
    final (api, box, id) = await open(tester, sent: true);
    await key(tester, 'New bill');
    expect(find.byType(AlertDialog), findsNothing);
    expect(box.read(currentSaleProvider), isNull);
    expect(box.read(tapProvider).bills.containsKey(id), isTrue);
    expect(api.voids, isEmpty);
  });

  testWidgets('New bill on one part paid, with no Bills page to find it on: it stays on the screen', (tester) async {
    final (_, box, id) = await open(tester, paid: 400, mode: VenueMode.standalone);
    await key(tester, 'New bill');
    expect(find.text('Part of this sale is paid. Take the rest, or press Paid so far to give it back.'), findsOneWidget);
    expect(box.read(currentSaleProvider), id);
  });

  testWidgets('Paid so far, pressed on the sale screen, is the way to give it back', (tester) async {
    final (_, box, id) = await open(tester, paid: 400);
    await tester.tap(find.byKey(const ValueKey('panel-paid')));
    await tester.pumpAndSettle();
    expect(find.byType(GiveBackSheet), findsOneWidget, reason: 'one payment: straight to it');
    Navigator.of(tester.element(find.byType(GiveBackSheet))).pop();
    await tester.pumpAndSettle();

    box.read(tapProvider.notifier).addTender(id, Tender(id: 'd', amountMinor: 100, kind: 'cash', at: DateTime(2026, 12, 26)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('panel-paid')));
    await tester.pumpAndSettle();
    expect(find.byType(PaymentRow), findsNWidgets(2), reason: 'two: a list to choose from');
    await tester.tap(find.byKey(const ValueKey('payment-d')));
    await tester.pumpAndSettle();
    expect(find.byType(GiveBackSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
