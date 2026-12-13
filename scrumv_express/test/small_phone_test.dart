import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrumv_express/app/app.dart';
import 'package:scrumv_express/app/config.dart';
import 'package:scrumv_express/app/providers.dart';
import 'package:scrumv_express/core/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'customer_flow_test.dart' as customer;
import 'restaurant_flow_test.dart' as restaurant;
import 'support/fake_server.dart';

/// Every screen on a small phone (320 x 640) and with large text: drawn and
/// scrolled to the end with nothing cut off.
void main() {
  Future<FakeServer> pump(WidgetTester tester, String mode, void Function(FakeServer) setup, {double text = 1}) async {
    tester.view.physicalSize = const Size(960, 1920);
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({'scrumv_mode': mode});
    final server = FakeServer();
    setup(server);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        configProvider.overrideWithValue(const AppConfig(apiBase: 'https://test.invalid', slug: 'test-venue')),
        apiProvider.overrideWithValue(server.api()),
        secretStoreProvider.overrideWithValue(MemorySecretStore()..values['scrumv_staff_token'] = 'jwt'),
      ],
      child: const ScrumVExpressApp(),
    ));
    await tester.pumpAndSettle();
    return server;
  }

  Future<void> scrollAll(WidgetTester tester) async {
    final lists = find.byType(Scrollable);
    if (lists.evaluate().isEmpty) return;
    for (var i = 0; i < 8; i++) {
      await tester.drag(lists.first, const Offset(0, -600), warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  }

  for (final text in [1.0, 1.6]) {
    testWidgets('customer screens at text size $text', (tester) async {
      await pump(tester, 'customer', (s) {
        s.on('GET ${customer.venuePath}', customer.menuJson());
        s.on('GET ${customer.venuePath}/delivery', {
          'available': true, 'radius_miles': 5, 'fee_minor': 250, 'free_over_minor': 3000, 'min_order_minor': 1000, 'minutes': 40,
          'pay': {'card': true, 'cash': true},
        });
        s.on('GET /api/public/dinein/order/pub123', customer.trackerJson('served', 'out'));
      }, text: text);
      // Home, top to bottom, then the menu.
      await scrollAll(tester);
      await customer.openMenuTab(tester);
      await tester.scrollUntilVisible(find.text('Full breakfast'), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Full breakfast'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.textContaining('Add'));
      await tester.pumpAndSettle();
      await scrollAll(tester);
      await tester.tap(find.text('View basket'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go to checkout'));
      await tester.pumpAndSettle();
      await scrollAll(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await scrollAll(tester);
    });

    testWidgets('restaurant screens at text size $text', (tester) async {
      await pump(tester, 'restaurant', (s) {
        s.on('GET /api/delivery/staff/me', restaurant.me());
        s.on('GET /api/delivery/staff/orders', {'orders': [
          restaurant.order(),
          restaurant.order(id: 78, status: 'ready', state: 'assigned', driver: 5),
          restaurant.order(id: 79, status: 'served', state: 'out', driver: 5),
        ]});
        s.on('GET /api/delivery/staff/menu', {'sections': [
          {'id': 1, 'name': 'Breakfast', 'items': [{'id': 11, 'plu': 101, 'name': 'A very long breakfast name with extras', 'price_minor': 450, 'available': false}]},
        ]});
        s.on('GET /api/delivery/staff/settings', {
          'venue': {'name': 'Scrum V Café', 'published': false, 'postcode': null, 'located': false},
          'ordering_open': true, 'collection_open': true, 'delivery_open': true, 'radius_miles': 3,
          'fee_product': null, 'free_over_minor': 2500, 'min_order_minor': 1000, 'minutes': 45, 'pay_card': true, 'pay_cash': true, 'card_ready': false,
        });
        s.on('POST /api/delivery/staff/session', {'token': 'bo'});
        s.on('GET /api/analytics/overview', {
          'totals': {'sales': 3, 'gross_minor': 123456789, 'average_minor': 1331}, 'previous': {'gross_minor': 1},
          'tenders': [{'method': 'card', 'count': 2, 'total_minor': 100}], 'top_products': [{'name': 'Something with a long name indeed', 'qty': 1, 'gross_minor': 100}],
        });
      }, text: text);
      await tester.tap(find.text('#77 · Deliver Sam'));
      await tester.pumpAndSettle();
      await scrollAll(tester);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await scrollAll(tester);
      for (final tab in [Icons.delivery_dining_rounded, Icons.inventory_2_outlined, Icons.bar_chart_rounded, Icons.tune_rounded]) {
        await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(tab)));
        await tester.pumpAndSettle();
        await scrollAll(tester);
      }
    });
  }
}
