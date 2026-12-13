import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrumv_express/app/config.dart';
import 'package:scrumv_express/app/mode.dart';
import 'package:scrumv_express/app/app.dart';
import 'package:scrumv_express/app/providers.dart';
import 'package:scrumv_express/core/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

const venuePath = '/api/public/dinein/venue/test-venue';

Map<String, dynamic> menuJson() => {
      'venue': {'slug': 'test-venue', 'name': 'Scrum V Café', 'ordering_open': 1, 'collection_open': 1, 'phone': '01792 000000'},
      'sections': [
        {
          'id': 1,
          'name': 'Breakfast',
          'items': [
            {'id': 11, 'name': 'Bacon roll', 'price_minor': 450, 'available': 1, 'allergens': ['gluten'], 'allergens_declared': 1},
            {'id': 12, 'name': 'Full breakfast', 'price_minor': 950, 'available': 1},
            {'id': 13, 'name': 'Soup', 'price_minor': 500, 'available': 0},
          ],
        },
      ],
    };

Map<String, dynamic> trackerJson(String status, String state) => {
      'public_id': 'pub123',
      'number': 42,
      'status': status,
      'total_minor': 2150,
      'eta_minutes': 40,
      'lines': [
        {'name': 'Full breakfast', 'qty': 2, 'unit_price_minor': 950},
        {'name': 'Delivery', 'qty': 1, 'unit_price_minor': 250},
      ],
      'delivery': {'state': state, 'postcode': 'SA8 4EG', 'fee_minor': 250, 'driver': state == 'out' ? 'Gareth' : null, 'cash_due_minor': 2150},
    };

/// Customer mode opens on Home; the full menu is its own tab.
Future<void> openMenuTab(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Menu')));
  await tester.pumpAndSettle();
}

Future<FakeServer> pumpApp(WidgetTester tester, {AppMode? mode}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({if (mode != null) 'scrumv_mode': mode.name});
  final server = FakeServer();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      configProvider.overrideWithValue(const AppConfig(apiBase: 'https://test.invalid', slug: 'test-venue')),
      apiProvider.overrideWithValue(server.api()),
      secretStoreProvider.overrideWithValue(MemorySecretStore()),
    ],
    child: const ScrumVExpressApp(),
  ));
  return server;
}

void main() {
  testWidgets('first open asks who you are, and remembers', (tester) async {
    final server = await pumpApp(tester);
    server.on('GET $venuePath', menuJson());
    server.on('GET $venuePath/delivery', {'available': false, 'reason': 'Delivery is closed just now.', 'pay': {}});
    await tester.pumpAndSettle();
    expect(find.text('Order food'), findsOneWidget);
    expect(find.text('Restaurant'), findsOneWidget);
    expect(find.text('Powered by Vesopa EPOS'), findsOneWidget);
    await tester.tap(find.text('Order food'));
    await tester.pumpAndSettle();
    expect(find.text('Scrum V'), findsOneWidget, reason: 'Home, in the café\'s own type');
    await openMenuTab(tester);
    expect(find.text('Bacon roll'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('scrumv_mode'), 'customer');
  });

  testWidgets('a delivery order, cash on the door, then tracked to the door', (tester) async {
    final server = await pumpApp(tester, mode: AppMode.customer);
    server.on('GET $venuePath', menuJson());
    server.on('GET $venuePath/delivery', {
      'available': true, 'open': true, 'radius_miles': 5, 'fee_minor': 250, 'free_over_minor': 3000,
      'min_order_minor': 1000, 'minutes': 40, 'pay': {'card': false, 'cash': true},
    });
    server.on('POST $venuePath/delivery/check', {'postcode': 'SA8 4EG', 'distance_m': 800, 'distance_miles': 0.5, 'within': true, 'radius_m': 8047});
    server.on('POST $venuePath/delivery/order', {
      'public_id': 'pub123', 'number': 42, 'subtotal_minor': 1900, 'discount_minor': 0, 'delivery_fee_minor': 250,
      'total_minor': 2150, 'status': 'placed', 'pay_url': null, 'delivery_minutes': 40,
    }, status: 201);
    var tracked = trackerJson('accepted', 'assigned');
    server.handle('GET /api/public/dinein/order/pub123', (r) => FakeServerResponse.json(tracked));
    await tester.pumpAndSettle();
    await openMenuTab(tester);

    // A sold-out dish cannot be opened.
    expect(find.text('SOLD OUT'), findsOneWidget);

    await tester.tap(find.text('Full breakfast'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('One more'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Add 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View basket'));
    await tester.pumpAndSettle();

    expect(find.text('£2.50'), findsWidgets, reason: 'delivery fee under the free threshold');
    await tester.tap(find.text('Go to checkout'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Sam');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone'), '07700 900123');
    await tester.enterText(find.widgetWithText(TextFormField, 'Postcode'), 'sa84eg');
    await tester.enterText(find.widgetWithText(TextFormField, 'House number and street'), '1 Parc Ynysderw');
    await tester.tap(find.textContaining('Place order'));
    await tester.pumpAndSettle();

    final body = server.lastBody('POST $venuePath/delivery/order');
    expect(body['pay'], 'cash');
    expect(body['name'], 'Sam');
    expect(body['address']['postcode'], 'SA8 4EG');
    expect(body['lines'], [{'item_id': 12, 'qty': 2}]);
    expect(server.sent('POST $venuePath/delivery/order'), hasLength(1));

    // The tracker.
    expect(find.text('ORDER 42'), findsOneWidget);
    expect(find.text('Being made, about 40 min'), findsOneWidget);
    expect(find.text('Pay £21.50 in cash to the driver.'), findsOneWidget);

    tracked = trackerJson('served', 'out');
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Gareth is on the way'), findsOneWidget);

    tracked = trackerJson('served', 'delivered');
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Delivered. Enjoy!'), findsOneWidget);
    final reads = server.sent('GET /api/public/dinein/order/pub123').length;
    await tester.pump(const Duration(seconds: 30));
    expect(server.sent('GET /api/public/dinein/order/pub123').length, reads, reason: 'stops asking once delivered');
  });

  testWidgets('outside the area is refused before ordering', (tester) async {
    final server = await pumpApp(tester, mode: AppMode.customer);
    server.on('GET $venuePath', menuJson());
    server.on('GET $venuePath/delivery', {
      'available': true, 'radius_miles': 3, 'fee_minor': 250, 'min_order_minor': 0, 'minutes': 40, 'pay': {'card': false, 'cash': true},
    });
    server.on('POST $venuePath/delivery/check', {'postcode': 'SA1 3SN', 'distance_m': 13400, 'distance_miles': 8.3, 'within': false, 'radius_m': 4828});
    await tester.pumpAndSettle();
    await openMenuTab(tester);
    await tester.tap(find.text('Bacon roll'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View basket'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go to checkout'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Sam');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone'), '07700 900123');
    await tester.enterText(find.widgetWithText(TextFormField, 'Postcode'), 'SA1 3SN');
    await tester.enterText(find.widgetWithText(TextFormField, 'House number and street'), '2 High St');
    await tester.tap(find.textContaining('Place order'));
    await tester.pumpAndSettle();
    expect(find.textContaining('outside our delivery area'), findsOneWidget);
    expect(server.sent('POST $venuePath/delivery/order'), isEmpty);
  });
}
