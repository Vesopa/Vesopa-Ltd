import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrumv_express/app/config.dart';
import 'package:scrumv_express/app/providers.dart';
import 'package:scrumv_express/core/store.dart';
import 'package:scrumv_express/customer/ui/account_page.dart';
import 'package:scrumv_express/restaurant/ui/menu_stock_page.dart';
import 'package:scrumv_express/restaurant/ui/sales_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

Future<(FakeServer, MemorySecretStore)> pumpPage(WidgetTester tester, Widget page, {Map<String, String> secrets = const {}, void Function(FakeServer)? setup}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final server = FakeServer();
  setup?.call(server);
  final store = MemorySecretStore()..values.addAll(secrets);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      configProvider.overrideWithValue(const AppConfig(apiBase: 'https://test.invalid', slug: 'test-venue')),
      apiProvider.overrideWithValue(server.api()),
      secretStoreProvider.overrideWithValue(store),
    ],
    child: MaterialApp(home: page),
  ));
  return (server, store);
}

void main() {
  testWidgets('a customer creates an account, sees orders, and can delete it', (tester) async {
    final (server, store) = await pumpPage(tester, const AccountPage());
    server.on('POST /api/public/dinein/account/register', {'ok': true, 'token': 'diner-jwt', 'account': {'email': 'sam@example.test'}});
    server.on('GET /api/public/dinein/account/orders', {'orders': [
      {'number': 42, 'public_id': 'pub42', 'table_label': 'Deliver Sam', 'status': 'served', 'total_minor': 2150},
    ]});
    server.on('GET /api/public/dinein/account/addresses', {'addresses': [
      {'id': 3, 'label': 'Home', 'line1': '1 Parc Ynysderw', 'postcode': 'SA8 4EG'},
    ]});
    server.on('POST /api/public/dinein/account/delete', {'ok': true});
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'sam@example.test');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'short');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    expect(server.sent('POST /api/public/dinein/account/register'), isEmpty);

    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'long enough pass');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST /api/public/dinein/account/register')['slug'], 'test-venue');
    expect(store.values['scrumv_diner_token'], 'diner-jwt');
    expect(find.text('Order 42 · £21.50'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Delete my account'), 200);
    await tester.tap(find.text('Delete my account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'long enough pass');
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST /api/public/dinein/account/delete'), {'password': 'long enough pass'});
    expect(store.values.containsKey('scrumv_diner_token'), isFalse);
    expect(find.text('Sign in'), findsWidgets);
  });

  testWidgets('a manager marks a dish sold out', (tester) async {
    final (server, _) = await pumpPage(tester, const MenuStockPage(), secrets: {'scrumv_staff_token': 'jwt'}, setup: (server) {
      server.on('GET /api/delivery/staff/me', manager);
      server.on('GET /api/delivery/staff/menu', {'sections': [
        {'id': 1, 'name': 'Breakfast', 'items': [{'id': 11, 'plu': 101, 'name': 'Bacon roll', 'price_minor': 450, 'available': true}]},
      ]});
      server.on('POST /api/delivery/staff/menu/items/11/available', {'ok': true, 'available': false});
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST /api/delivery/staff/menu/items/11/available'), {'available': false});
    expect(find.textContaining('£4.50 · SOLD OUT'), findsOneWidget);
  });

  testWidgets("sales come from the back office's own figures, under a short session", (tester) async {
    final (server, _) = await pumpPage(tester, const SalesPage(), secrets: {'scrumv_staff_token': 'jwt'}, setup: (server) {
      server.on('GET /api/delivery/staff/me', manager);
      server.on('POST /api/delivery/staff/session', {'token': 'bo-jwt', 'expires_in': 43200});
      server.on('GET /api/analytics/overview', {
        'totals': {'sales': 31, 'gross_minor': 41250, 'average_minor': 1331},
        'previous': {'sales': 20, 'gross_minor': 33000},
        'tenders': [{'method': 'card', 'count': 25, 'total_minor': 36000}, {'method': 'cash', 'count': 6, 'total_minor': 5250}],
        'top_products': [{'name': 'Full breakfast', 'qty': 12, 'gross_minor': 11400}],
      });
    });
    await tester.pumpAndSettle();
    expect(find.text('£412.50'), findsOneWidget);
    expect(find.text('31 sales · average £13.31'), findsOneWidget);
    expect(find.textContaining('+25%'), findsOneWidget);
    expect(find.text('Full breakfast'), findsOneWidget);
    expect(server.sent('GET /api/analytics/overview').single.headers['Authorization'], 'Bearer bo-jwt');
    expect(server.sent('GET /api/analytics/overview').single.url.queryParameters, {'days': '1'});

    await tester.tap(find.text('Yesterday'));
    await tester.pumpAndSettle();
    expect(server.sent('GET /api/analytics/overview').last.url.queryParameters, {'range': 'yesterday'});
    expect(server.sent('POST /api/delivery/staff/session'), hasLength(1), reason: 'the session is reused');
  });
}

const manager = {'id': 5, 'name': 'Rhian', 'email': 'r@example.test', 'venue': {'id': 9, 'name': 'Scrum V Café'}, 'can': {'manage': true, 'drive': true}};
