import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrumv_express/app/app.dart';
import 'package:scrumv_express/app/config.dart';
import 'package:scrumv_express/app/providers.dart';
import 'package:scrumv_express/core/store.dart';
import 'package:scrumv_express/restaurant/state/staff_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

const s = '/api/delivery/staff';

Map<String, dynamic> me({bool manage = true, bool drive = true, int id = 5}) => {
      'id': id, 'name': manage ? 'Rhian Manager' : 'Gareth Driver', 'email': 'staff@example.test',
      'venue': {'id': 9, 'name': 'Scrum V Café'}, 'can': {'manage': manage, 'drive': drive},
    };

Map<String, dynamic> order({String status = 'placed', String state = 'waiting', int? driver, int cash = 2150, int id = 77}) => {
      'id': id, 'public_id': 'p$id', 'number': id, 'label': 'Deliver Sam', 'kind': 'delivery', 'status': status,
      'name': 'Sam', 'phone': '07700 900123', 'total_minor': 2150, 'paid_minor': 0,
      'placed_at': DateTime.now().subtract(const Duration(minutes: 3)).toUtc().toIso8601String(), 'on_till_bill': status != 'placed',
      'delivery': {
        'state': state, 'address': '1 Parc Ynysderw, Pontardawe', 'postcode': 'SA8 4EG', 'lat': 51.72, 'lng': -3.85,
        'distance_m': 800, 'fee_minor': 250, 'driver_id': driver, 'driver_name': driver == null ? null : 'Gareth Driver',
        'cash_due_minor': cash, 'cash_collected': false,
      },
      'lines': [
        {'name': 'Full breakfast', 'qty': 2, 'unit_price_minor': 950, 'allergens': ['egg']},
        {'name': 'Delivery', 'qty': 1, 'unit_price_minor': 250},
      ],
    };

Future<(FakeServer, MemorySecretStore)> pumpRestaurant(WidgetTester tester, {String? savedToken}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'scrumv_mode': 'restaurant'});
  final server = FakeServer();
  final store = MemorySecretStore();
  if (savedToken != null) store.values['scrumv_staff_token'] = savedToken;
  server.on('GET /api/delivery/vesopa/enabled', {'enabled': true, 'issuer': 'https://auth.test', 'clientId': 'client-x'});
  await tester.pumpWidget(ProviderScope(
    overrides: [
      configProvider.overrideWithValue(const AppConfig(apiBase: 'https://test.invalid', slug: 'test-venue')),
      apiProvider.overrideWithValue(server.api()),
      secretStoreProvider.overrideWithValue(store),
      idTokenSourceProvider.overrideWithValue((issuer, clientId, {selectAccount = false}) async {
        expect(issuer, 'https://auth.test');
        expect(clientId, 'client-x');
        return 'id-token-from-vesopa';
      }),
    ],
    child: const ScrumVExpressApp(),
  ));
  return (server, store);
}

void main() {
  testWidgets('a manager signs in with Vesopa, accepts an order and sends a driver', (tester) async {
    late (FakeServer, MemorySecretStore) env;
    env = await pumpRestaurant(tester);
    final (server, store) = env;
    var live = [order()];
    server.handle('GET $s/orders', (_) => FakeServerResponse.json({'orders': live}));
    server.on('POST $s/signin', {'token': 'staff-jwt', 'me': me()});
    server.handle('POST $s/orders/77/accepted', (_) {
      live = [order(status: 'accepted')];
      return FakeServerResponse.json({'ok': true});
    });
    server.on('GET $s/drivers', {'drivers': [{'id': 8, 'name': 'Gareth Driver', 'role': 'Driver', 'active': 0}]});
    server.handle('POST $s/orders/77/assign', (_) {
      live = [order(status: 'accepted', state: 'assigned', driver: 8)];
      return FakeServerResponse.json({'ok': true, 'delivery_state': 'assigned'});
    });
    await tester.pumpAndSettle();

    expect(find.text('Continue with Vesopa'), findsOneWidget);
    await tester.tap(find.text('Continue with Vesopa'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST $s/signin'), {'id_token': 'id-token-from-vesopa'});
    expect(store.values['scrumv_staff_token'], 'staff-jwt');
    expect(server.sent('GET $s/orders').first.headers['Authorization'], 'Bearer staff-jwt');

    // Manager tabs.
    for (final t in ['Orders', 'My deliveries', 'Menu & stock', 'Sales', 'Settings']) {
      expect(find.text(t), findsWidgets);
    }
    expect(find.text('NEW'), findsOneWidget);
    await tester.tap(find.text('#77 · Deliver Sam'));
    await tester.pumpAndSettle();
    expect(find.text('Contains: egg'), findsOneWidget);
    expect(find.text('Cash on delivery: £21.50'), findsOneWidget);
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(server.sent('POST $s/orders/77/accepted'), hasLength(1));
    expect(find.text('Making'), findsOneWidget);

    await tester.tap(find.text('#77 · Deliver Sam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign a driver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gareth Driver'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST $s/orders/77/assign'), {'driver_id': 8});
    expect(find.text('Making · Gareth Driver to take'), findsOneWidget);
  });

  testWidgets('a driver picks up, and cannot finish a cash job without saying the cash is in hand', (tester) async {
    final (server, _) = await pumpRestaurant(tester, savedToken: 'driver-jwt');
    server.on('GET $s/me', me(manage: false, drive: true, id: 8));
    var live = [order(status: 'ready', state: 'assigned', driver: 8), order(id: 78, status: 'ready', state: 'assigned', driver: 99)];
    server.handle('GET $s/orders', (_) => FakeServerResponse.json({'orders': live}));
    server.handle('POST $s/orders/77/pickup', (_) {
      live = [order(status: 'ready', state: 'out', driver: 8)];
      return FakeServerResponse.json({'ok': true});
    });
    server.handle('POST $s/orders/77/delivered', (_) {
      live = [];
      return FakeServerResponse.json({'ok': true});
    });
    await tester.pumpAndSettle();

    expect(find.text('My deliveries'), findsOneWidget);
    expect(find.text('Orders'), findsNothing, reason: 'a driver has no manager tabs');
    expect(find.text('#78 · Sam'), findsNothing, reason: "another driver's job is not shown");
    expect(find.text('COLLECT CASH: £21.50'), findsOneWidget);
    await tester.tap(find.text('Picked up: on my way'));
    await tester.pumpAndSettle();
    expect(server.sent('POST $s/orders/77/pickup'), hasLength(1));

    await tester.tap(find.text('Delivered'));
    await tester.pumpAndSettle();
    expect(find.text('Collect £21.50 in cash'), findsOneWidget);
    await tester.tap(find.text('Not yet'));
    await tester.pumpAndSettle();
    expect(server.sent('POST $s/orders/77/delivered'), isEmpty);

    await tester.tap(find.text('Delivered'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collected £21.50'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST $s/orders/77/delivered'), {'cash_collected': true});
    expect(find.textContaining('Nothing to deliver'), findsOneWidget);
  });

  testWidgets('a driver reports a failed delivery with a reason', (tester) async {
    final (server, _) = await pumpRestaurant(tester, savedToken: 'driver-jwt');
    server.on('GET $s/me', me(manage: false, drive: true, id: 8));
    server.on('GET $s/orders', {'orders': [order(status: 'served', state: 'out', driver: 8)]});
    server.on('POST $s/orders/77/failed', {'ok': true});
    await tester.pumpAndSettle();
    await tester.tap(find.text('Could not deliver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tell the café'));
    await tester.pumpAndSettle();
    expect(server.sent('POST $s/orders/77/failed'), isEmpty, reason: 'a reason is required');
    await tester.tap(find.text('Could not deliver'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Nobody home');
    await tester.tap(find.text('Tell the café'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST $s/orders/77/failed'), {'reason': 'Nobody home'});
  });

  testWidgets('a role taken away signs the phone out', (tester) async {
    final (server, store) = await pumpRestaurant(tester, savedToken: 'old-jwt');
    server.on('GET $s/me', me());
    server.on('GET $s/orders', {'error': 'This account can no longer use deliveries here.', 'signed_out': true}, status: 403);
    await tester.pumpAndSettle();
    expect(find.text('Continue with Vesopa'), findsOneWidget);
    expect(store.values.containsKey('scrumv_staff_token'), isFalse);
  });

  testWidgets('somebody with more than one venue chooses one', (tester) async {
    final (server, _) = await pumpRestaurant(tester);
    server.on('POST $s/signin', {'choose_site': true, 'pick_token': 'pick', 'sites': [{'id': 9, 'name': 'Scrum V Café'}, {'id': 10, 'name': 'Clubhouse Bar'}]});
    server.on('POST $s/signin/site', {'token': 'staff-jwt', 'me': me(manage: false)});
    server.on('GET $s/orders', {'orders': []});
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue with Vesopa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scrum V Café'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST $s/signin/site'), {'pick_token': 'pick', 'office_id': 9});
    expect(find.text('My deliveries'), findsOneWidget);
  });

  testWidgets('settings: switching delivery off saves at once; bad values are refused on the phone', (tester) async {
    final (server, _) = await pumpRestaurant(tester, savedToken: 'jwt');
    server.on('GET $s/me', me());
    server.on('GET $s/orders', {'orders': []});
    Map<String, dynamic> settings({bool open = true, double miles = 3}) => {
          'venue': {'name': 'Scrum V Café', 'slug': 'test-venue', 'published': true, 'postcode': 'SA8 4EG', 'located': true},
          'ordering_open': true, 'collection_open': true, 'delivery_open': open, 'radius_miles': miles,
          'fee_product': {'plu': 900, 'name': 'Delivery', 'price_minor': 250}, 'free_over_minor': null, 'min_order_minor': 1000,
          'minutes': 45, 'pay_card': false, 'pay_cash': true, 'card_ready': false,
        };
    server.on('GET $s/settings', settings());
    server.handle('PUT $s/settings', (r) => FakeServerResponse.json(settings(open: false)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('£2.50 (Delivery, PLU 900)'), findsOneWidget);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Delivery'));
    await tester.pumpAndSettle();
    expect(server.lastBody('PUT $s/settings'), {'delivery_open': false});

    await tester.tap(find.text('Deliver up to'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '50');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Between 0.5 and 30 miles.'), findsOneWidget);
    expect(server.sent('PUT $s/settings'), hasLength(1));
  });
}
