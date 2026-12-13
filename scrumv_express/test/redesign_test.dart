import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:scrumv_express/app/mode.dart';
import 'package:scrumv_express/customer/data/dish_photos.dart';
import 'package:scrumv_express/customer/data/models.dart';
import 'package:scrumv_express/customer/state/extras.dart';
import 'package:scrumv_express/customer/ui/checkout_page.dart';
import 'package:scrumv_express/customer/ui/menu_page.dart';
import 'package:scrumv_express/customer/ui/rewards_page.dart';
import 'package:scrumv_express/restaurant/ui/menu_stock_page.dart';
import 'package:scrumv_express/restaurant/ui/team_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'customer_flow_test.dart' as customer;
import 'more_flows_test.dart' show pumpPage;
import 'restaurant_flow_test.dart' as restaurant;

MenuItem dish(int id, String name, int price, {bool available = true, String? description}) => MenuItem(
    id: id, name: name, priceMinor: price, available: available, outOfStock: false, description: description);

Menu sampleMenu() => Menu(
      venue: Venue.fromJson({'slug': 'v', 'name': 'Scrum V', 'ordering_open': 1, 'collection_open': 1}),
      sections: [
        MenuSection(id: 1, name: 'Breakfast', items: [dish(93, 'The Front Row', 1795), dish(80, 'Scrum Half', 995), dish(92, 'Toast (2 Slices)', 250)]),
        MenuSection(id: 2, name: 'Lunch', items: [dish(112, 'Halloumi Burger', 1150), dish(113, 'DBL Cheese Burger', 1250), dish(121, 'Chips', 395)]),
        MenuSection(id: 3, name: 'Soft drinks', items: [dish(247, 'Coca-Cola Can', 150)]),
      ],
    );

void main() {
  group('the café\'s own photos', () {
    test('every photo the app names is in the app', () {
      for (final p in allPhotos) {
        expect(File(p.asset).existsSync(), isTrue, reason: p.asset);
      }
    });

    test('matched by the dish\'s name, never another dish\'s photo', () {
      expect(photoFor(dish(1, 'The Front Row', 0))?.file, 'front-row');
      expect(photoFor(dish(1, '  the front row ', 0))?.file, 'front-row');
      expect(photoFor(dish(1, 'Winger', 0)), isNull, reason: 'no photo of the Winger: a drawn card, not a lookalike');
      expect(photoFor(dish(1, 'Wraps', 0))?.pictured, contains('Pictured'), reason: 'one filling of several says which');
    });

    test('the tills\' own description wins over the website\'s', () {
      expect(descriptionOf(dish(1, 'Hooker', 0)), contains('2 eggs'));
      expect(descriptionOf(dish(1, 'Hooker', 0, description: 'From the tills')), 'From the tills');
    });
  });

  group('smart search', () {
    final menu = sampleMenu();
    List<String> names(String q) => [for (final s in searchMenu(menu, q)) for (final i in s.items) i.name];

    test('words in any order, any case', () {
      expect(names('BURGER cheese'), ['DBL Cheese Burger']);
      expect(names('row front'), ['The Front Row']);
    });
    test('kinds of food by what people call them', () {
      expect(names('veggie'), contains('Halloumi Burger'));
      expect(names('drink'), ['Coca-Cola Can']);
    });
    test('under a price', () {
      expect(names('under £3'), ['Toast (2 Slices)', 'Coca-Cola Can']);
      expect(names('burger under 12'), ['Halloumi Burger']);
    });
    test('nothing matches: nothing shown', () => expect(names('sushi'), isEmpty));
  });

  group('picked for you', () {
    final menu = sampleMenu();
    test('breakfast in the morning, lunch later', () {
      final morning = recommend(menu, now: DateTime(2026, 12, 13, 9), recent: const [], favourites: const {});
      expect(morning.first.item.name, 'The Front Row', reason: 'with a photo, first');
      expect(morning.map((p) => p.reason).toSet(), {'Breakfast is on'});
      final lunch = recommend(menu, now: DateTime(2026, 12, 13, 13), recent: const [], favourites: const {});
      expect(lunch.map((p) => p.item.name), containsAll(['Halloumi Burger', 'DBL Cheese Burger']));
    });
    test('not what you just had; your favourites too', () {
      final picks = recommend(menu, now: DateTime(2026, 12, 13, 9), recent: const [(id: 93, times: 2)], favourites: {247});
      expect(picks.map((p) => p.item.id), isNot(contains(93)));
      expect(picks.where((p) => p.item.id == 247).single.reason, 'One of your favourites');
    });
    test('the club\'s favourites: the pack breakfasts, only dishes that can be ordered', () {
      final m = Menu(venue: menu.venue, sections: [
        MenuSection(id: 1, name: 'Breakfast', items: [dish(93, 'The Front Row', 1795, available: false), dish(81, 'Hooker', 1295)]),
      ]);
      expect(clubFavourites(m).map((i) => i.name), ['Hooker']);
    });
  });

  group('collection times', () {
    Venue venue({String close = '23:00'}) => Venue.fromJson({
          'slug': 'v', 'name': 'V', 'ordering_open': 1, 'collection_open': 1, 'collection_minutes': 20,
          'schedule': {'enforced': true, 'open': true, 'today': {'closed': false, 'open': '09:00', 'close': close}},
        });
    test('quarter hours from when it could be ready until the kitchen closes', () {
      expect(CollectionTimes.slots(venue(), DateTime(2026, 12, 13, 21, 50)), ['22:15', '22:30', '22:45']);
    });
    test('none once it is too late today', () {
      expect(CollectionTimes.slots(venue(), DateTime(2026, 12, 13, 22, 50)), isEmpty);
    });
  });

  testWidgets('Home: the café\'s name, categories, and a favourite kept on the phone', (tester) async {
    final server = await customer.pumpApp(tester, mode: AppMode.customer);
    server.on('GET ${customer.venuePath}', customer.menuJson());
    server.on('GET ${customer.venuePath}/delivery', {'available': false, 'pay': {}});
    await tester.pumpAndSettle();
    expect(find.text('Scrum V'), findsOneWidget);
    expect(find.text('CAFÉ & BISTRO'), findsOneWidget);
    expect(find.text('CATEGORIES'), findsOneWidget);
    expect(find.text('YOUR FAVOURITES'), findsNothing);

    await customer.openMenuTab(tester);
    await tester.tap(find.bySemanticsLabel('Add Bacon roll to favourites'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('scrumv_favourites'), ['11']);

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Home')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('YOUR FAVOURITES'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('YOUR FAVOURITES'), findsOneWidget);
  });

  testWidgets('Menu: a dish with nothing to choose goes straight in the basket', (tester) async {
    final server = await customer.pumpApp(tester, mode: AppMode.customer);
    server.on('GET ${customer.venuePath}', customer.menuJson());
    server.on('GET ${customer.venuePath}/delivery', {'available': false, 'pay': {}});
    await tester.pumpAndSettle();
    await customer.openMenuTab(tester);
    await tester.tap(find.bySemanticsLabel('Add Bacon roll'));
    await tester.pumpAndSettle();
    expect(find.text('View basket'), findsOneWidget);
    expect(find.text('£4.50'), findsWidgets);
  });

  testWidgets('a group order: start, share, add food, host checks out once for everyone', (tester) async {
    final server = await customer.pumpApp(tester, mode: AppMode.customer);
    server.on('GET ${customer.venuePath}', customer.menuJson());
    server.on('GET ${customer.venuePath}/delivery', {'available': false, 'pay': {}});
    Map<String, dynamic> view({String status = 'open', List<Map<String, dynamic>> lines = const []}) => {
          'code': 'ABC234', 'status': status, 'venue': {'slug': 'test-venue', 'name': 'Scrum V Café'},
          'you': {'id': 1, 'name': 'Rhys', 'host': true}, 'total_minor': lines.isEmpty ? 0 : 1400,
          'order_public_id': status == 'ordered' ? 'grp1' : null,
          'members': [
            {'id': 1, 'name': 'Rhys', 'host': true, 'you': true, 'subtotal_minor': lines.isEmpty ? 0 : 450, 'lines': lines, 'items': []},
            {'id': 2, 'name': 'Cerys', 'host': false, 'you': false, 'subtotal_minor': 950, 'lines': [
              {'item_id': 12, 'name': 'Full breakfast', 'qty': 1, 'unit_minor': 950},
            ]},
          ],
        };
    server.on('POST ${customer.venuePath}/group', {'ok': true, 'code': 'ABC234', 'key': 'host-key', 'member_id': 1}, status: 201);
    server.on('GET /api/public/dinein/group/ABC234', view());
    server.on('PUT /api/public/dinein/group/ABC234/lines', view(lines: [{'item_id': 11, 'name': 'Bacon roll', 'qty': 1, 'unit_minor': 450}]));
    server.on('POST ${customer.venuePath}/order', {'ok': true, 'public_id': 'grp1', 'number': 51, 'total_minor': 1400, 'status': 'placed'}, status: 201);
    server.on('GET /api/public/dinein/order/grp1', {'public_id': 'grp1', 'number': 51, 'status': 'placed', 'total_minor': 1400, 'lines': [
      {'name': 'Bacon roll', 'qty': 1, 'unit_price_minor': 450}, {'name': 'Full breakfast', 'qty': 1, 'unit_price_minor': 950},
    ]});
    await tester.pumpAndSettle();

    await tester.tap(find.text('ORDER TOGETHER').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Your first name'), 'Rhys');
    await tester.tap(find.text('Start a group'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST ${customer.venuePath}/group'), {'name': 'Rhys'});
    expect(find.text('ABC234'), findsOneWidget);
    expect(find.text('Cerys'), findsOneWidget);

    await tester.tap(find.text('Add my food from the menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Add Bacon roll'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(server.lastBody('PUT /api/public/dinein/group/ABC234/lines'), {'key': 'host-key', 'lines': [{'item_id': 11, 'qty': 1}]});

    await tester.tap(find.text('Group ABC234 · View basket'));
    await tester.pumpAndSettle();
    expect(find.text('GROUP BASKET'), findsOneWidget);
    expect(find.text('CERYS'), findsOneWidget);
    await tester.tap(find.text('Order for collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Rhys');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone'), '07700 900123');
    await tester.tap(find.textContaining('Place order'));
    await tester.pumpAndSettle();

    final body = server.lastBody('POST ${customer.venuePath}/order');
    expect(body['group_code'], 'ABC234');
    expect(body['group_key'], 'host-key');
    expect(server.sent('POST ${customer.venuePath}/order'), hasLength(1));
    expect(find.text('ORDER 51'), findsOneWidget);
    expect(find.text('THANK YOU! YOUR ORDER IS IN.'), findsOneWidget);
  });

  testWidgets('Rewards: the club\'s loyalty card, signed in with an emailed code', (tester) async {
    final (server, store) = await pumpPage(tester, const RewardsPage(), setup: (s) {
      s.on('POST /loyalty/v1/app/test-venue/code', {'ok': true, 'minutes': 15});
      s.on('POST /loyalty/v1/app/test-venue/verify', {'token': 'loyal-jwt'});
      s.on('GET /loyalty/v1/me', {'name': 'Sam', 'card_number': 'PRFC-0042', 'qr': 'PRFC-0042', 'points': 120, 'points_value_minor': 120, 'visits': 7, 'scheme': {'name': 'Members Discount'}});
      s.on('GET /loyalty/v1/me/history', {'items': [{'kind': 'earn', 'points': 20, 'note': 'Breakfast', 'created_at': '2026-12-12T09:00:00Z'}]});
    });
    await tester.pumpAndSettle();
    expect(find.text('CLUB REWARDS'), findsOneWidget);
    await tester.tap(find.text('Email me a code'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your email address.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'Sam@Example.test ');
    await tester.tap(find.text('Email me a code'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST /loyalty/v1/app/test-venue/code'), {'email': 'sam@example.test'});
    await tester.enterText(find.widgetWithText(TextField, 'Six-digit code'), '123456');
    await tester.tap(find.text('Open my card'));
    await tester.pumpAndSettle();
    expect(server.lastBody('POST /loyalty/v1/app/test-venue/verify')['code'], '123456');
    expect(store.values['scrumv_loyalty_token'], 'loyal-jwt');
    expect(find.text('120'), findsOneWidget);
    expect(find.text('Worth £1.20 at the till'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('PRFC-0042'), findsOneWidget);
  });

  testWidgets('Rewards: someone new to the scheme is asked their name', (tester) async {
    final (server, _) = await pumpPage(tester, const RewardsPage(), setup: (s) {
      s.on('POST /loyalty/v1/app/test-venue/code', {'ok': true});
      s.on('POST /loyalty/v1/app/test-venue/verify', {'needs_name': true}, status: 409);
    });
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'new@example.test');
    await tester.tap(find.text('Email me a code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Six-digit code'), '654321');
    await tester.tap(find.text('Open my card'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Your name'), findsOneWidget);
    expect(server.sent('POST /loyalty/v1/app/test-venue/verify'), hasLength(1));
  });

  testWidgets('Restaurant: a collection order is marked collected', (tester) async {
    final (server, _) = await restaurant.pumpRestaurant(tester, savedToken: 'jwt');
    server.on('GET ${restaurant.s}/me', restaurant.me(drive: false));
    final collect = {...restaurant.order(status: 'ready'), 'kind': 'collection', 'label': 'Collect Sam', 'delivery': null};
    server.on('GET ${restaurant.s}/orders', {'orders': [collect]});
    server.on('POST ${restaurant.s}/orders/77/served', {'ok': true});
    await tester.pumpAndSettle();
    await tester.tap(find.text('#77 · Collect Sam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collected'));
    await tester.pumpAndSettle();
    expect(server.sent('POST ${restaurant.s}/orders/77/served'), hasLength(1));
  });

  testWidgets('Restaurant: a manager changes a price (the tills\' price too)', (tester) async {
    final (server, _) = await pumpPage(tester, const MenuStockPage(), secrets: {'scrumv_staff_token': 'jwt'}, setup: (s) {
      s.on('GET /api/delivery/staff/me', restaurant.me());
      s.on('GET /api/delivery/staff/menu', {'sections': [
        {'id': 1, 'name': 'Breakfast', 'items': [{'id': 11, 'plu': 101, 'name': 'Bacon roll', 'price_minor': 450, 'available': true}]},
      ]});
      s.on('PUT /api/delivery/staff/menu/items/11/price', {'ok': true, 'price_minor': 500});
    });
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Change price'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the tills all charge it'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'five');
    await tester.tap(find.text('Save price'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a price like 9.50'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '5');
    await tester.tap(find.text('Save price'));
    await tester.pumpAndSettle();
    expect(server.lastBody('PUT /api/delivery/staff/menu/items/11/price'), {'price_minor': 500});
    expect(find.textContaining('£5.00'), findsWidgets);
  });

  testWidgets('Restaurant: the team and what each may do', (tester) async {
    await pumpPage(tester, const TeamPage(), secrets: {'scrumv_staff_token': 'jwt'}, setup: (s) {
      s.on('GET /api/delivery/staff/me', restaurant.me());
      s.on('GET /api/delivery/staff/team', {'team': [
        {'id': 5, 'name': 'Rhian Manager', 'role': 'Manager', 'manage': true, 'drive': true, 'you': true},
        {'id': 8, 'name': 'Gareth Driver', 'role': 'Driver', 'manage': false, 'drive': true},
        {'id': 9, 'name': 'Sam Staff', 'role': 'Staff', 'manage': false, 'drive': false},
      ]});
    });
    await tester.pumpAndSettle();
    expect(find.text('Rhian Manager (you)'), findsOneWidget);
    expect(find.text('Drives'), findsNWidgets(2));
    expect(find.text('No access'), findsOneWidget);
  });
}
