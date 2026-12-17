// Store screenshots, not one of the app's tests: skipped unless SHOT_DEVICE is
// set. SHOT_DEVICE=iphone-6.7|ipad-13|play-phone SHOT_DIR=/some/dir \
//   flutter test test/zz_store_shots_test.dart --update-goldens
// Then tool/store_shots.py picks 8 per device into store/screenshots/.
// The menu is a snapshot of the live pontardawe-rfc menu (store/menu-snapshot.json).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrumv_express/app/app.dart';
import 'package:scrumv_express/app/config.dart';
import 'package:scrumv_express/app/providers.dart';
import 'package:scrumv_express/core/store.dart';
import 'package:scrumv_express/customer/data/dish_photos.dart';
import 'package:scrumv_express/customer/ui/group_page.dart';
import 'package:scrumv_express/customer/ui/track_page.dart';
import 'package:scrumv_express/restaurant/ui/menu_stock_page.dart';
import 'package:scrumv_express/restaurant/ui/team_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'restaurant_flow_test.dart' as r;
import 'support/fake_server.dart';

final scratch = Platform.environment['SHOT_DIR'] ?? 'build/store-shots';
const venue = '/api/public/dinein/venue/pontardawe-rfc';

Future<void> family(String name, List<String> files) async {
  final l = FontLoader(name);
  for (final f in files) {
    l.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
  }
  await l.load();
}

Future<void> fonts() async {
  const dir = '/opt/fl/flutter/bin/cache/artifacts/material_fonts';
  await family('Roboto', [for (final f in ['Regular', 'Medium', 'Bold', 'Black']) '$dir/Roboto-$f.ttf']);
  await family('MaterialIcons', ['$dir/MaterialIcons-Regular.otf']);
  await family('Oswald', ['assets/fonts/Oswald-Medium.ttf', 'assets/fonts/Oswald-Bold.ttf']);
  await family('Kaushan', ['assets/fonts/KaushanScript-Regular.ttf']);
  await family('Inter', [for (final f in ['Regular', 'SemiBold', 'Bold', 'ExtraBold']) 'assets/fonts/Inter-$f.otf']);
}

Map<String, dynamic> liveMenu() {
  final m = jsonDecode(File('store/menu-snapshot.json').readAsStringSync()) as Map<String, dynamic>;
  (m['venue'] as Map)['name'] = 'Scrum V Café & Bistro';
  for (final s in m['sections'] as List) {
    for (final i in s['items'] as List) {
      i['image_url'] = null;
    }
  }
  return m;
}

Map<String, dynamic> groupView({bool withMine = false}) => {
      'code': 'K7QM3P', 'status': 'open', 'venue': {'slug': 'pontardawe-rfc', 'name': 'Scrum V Café & Bistro'},
      'you': {'id': 1, 'name': 'Rhys', 'host': true}, 'total_minor': withMine ? 4085 : 2290,
      'members': [
        {'id': 1, 'name': 'Rhys', 'host': true, 'you': true, 'subtotal_minor': withMine ? 1795 : 0, 'items': [], 'lines': [
          if (withMine) {'item_id': 93, 'name': 'The Front Row', 'qty': 1, 'unit_minor': 1795},
        ]},
        {'id': 2, 'name': 'Cerys', 'host': false, 'you': false, 'subtotal_minor': 1295, 'lines': [{'item_id': 81, 'name': 'Hooker', 'qty': 1, 'unit_minor': 1295}]},
        {'id': 3, 'name': 'Dai', 'host': false, 'you': false, 'subtotal_minor': 995, 'lines': [{'item_id': 80, 'name': 'Scrum Half', 'qty': 1, 'unit_minor': 995}]},
      ],
    };

// Store sizes: Apple iPhone 6.7" (1290x2796), iPad 13" (2048x2732), Google Play phone (1080x1920).
const devices = {
  'iphone-6.7': (name: 'iphone-6.7', w: 1290.0, h: 2796.0, dpr: 3.0),
  'ipad-13': (name: 'ipad-13', w: 2048.0, h: 2732.0, dpr: 2.0),
  'play-phone': (name: 'play-phone', w: 1080.0, h: 1920.0, dpr: 2.5),
  'ipad-landscape': (name: 'ipad-landscape', w: 2732.0, h: 2048.0, dpr: 2.0),
  'iphone-se': (name: 'iphone-se', w: 750.0, h: 1334.0, dpr: 2.0),
};
final device = devices[Platform.environment['SHOT_DEVICE'] ?? 'iphone-6.7']!;
final skip = Platform.environment['SHOT_DEVICE'] == null;

void main() {
  if (!skip) setUpAll(fonts);

  Future<FakeServer> app(WidgetTester tester, String mode, {Map<String, String> secrets = const {}}) async {
    tester.view.physicalSize = Size(device.w, device.h);
    tester.view.devicePixelRatio = device.dpr;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'scrumv_mode': ?(mode.isEmpty ? null : mode),
      'scrumv_favourites': ['112'],
    });
    final s = FakeServer();
    s.on('GET $venue', liveMenu());
    // Launch is collection only (owner, 2026-12-17): the screenshots show
    // what the live server answers while delivery is off.
    s.on('GET $venue/delivery', {'available': false, 'reason': 'Delivery is not available just now. Please call the café.'});
    s.on('GET /api/public/dinein/order/pub123', {
      'public_id': 'pub123', 'number': 142, 'status': 'accepted', 'total_minor': 3590, 'eta_minutes': 20,
      'lines': [{'name': 'The Front Row', 'qty': 2, 'unit_price_minor': 1795}],
    });
    s.on('POST $venue/group', {'ok': true, 'code': 'K7QM3P', 'key': 'k', 'member_id': 1});
    s.on('GET /api/public/dinein/group/K7QM3P', groupView());
    s.on('PUT /api/public/dinein/group/K7QM3P/lines', groupView(withMine: true));
    s.on('GET /loyalty/v1/me', {
      'name': 'Rhys Morgan', 'card_number': 'PRFC-004217', 'qr': 'PRFC-004217', 'points': 340, 'points_value_minor': 340, 'visits': 23,
      'tier': 'Member', 'scheme': {'name': 'Members Discount', 'summary': '10% off food and drink for club members'},
    });
    s.on('GET /loyalty/v1/me/history', {'items': [
      {'kind': 'earn', 'points': 18, 'note': 'Breakfast', 'created_at': '2026-12-12T09:12:00Z', 'spend_minor': 1795},
      {'kind': 'earn', 'points': 12, 'note': 'Match day', 'created_at': '2026-12-06T14:40:00Z', 'spend_minor': 1250},
      {'kind': 'redeem', 'points': -100, 'note': 'At the till', 'created_at': '2026-11-29T12:05:00Z'},
    ]});
    s.on('GET /api/delivery/staff/me', r.me());
    Map<String, dynamic> collect(int id, String status, String name, List<Map<String, dynamic>> lines, int total, {int paid = 0}) => {
          ...r.order(id: id, status: status), 'kind': 'collection', 'delivery': null, 'label': 'Collect $name', 'name': name,
          'paid_minor': paid, 'total_minor': total, 'lines': lines,
        };
    s.on('GET /api/delivery/staff/orders', {'orders': [
      collect(143, 'placed', 'Sam', [{'name': 'The Front Row', 'qty': 2, 'unit_price_minor': 1795}], 3590),
      collect(141, 'accepted', 'Rhys', [{'name': 'Full breakfast', 'qty': 2, 'unit_price_minor': 950}], 1900, paid: 1900),
      collect(140, 'ready', 'Ffion', [{'name': 'Carvery', 'qty': 1, 'unit_price_minor': 1250}], 1250, paid: 1250),
    ]});
    s.on('GET /api/delivery/staff/menu', {'sections': [
      for (final sec in (liveMenu()['sections'] as List).take(3))
        {'id': sec['id'], 'name': sec['name'], 'items': [
          for (final (n, i) in (sec['items'] as List).indexed)
            {'id': i['id'], 'plu': i['plu_id'], 'name': i['name'], 'price_minor': i['price_minor'], 'available': n != 2},
        ]},
    ]});
    s.on('GET /api/delivery/staff/team', {'team': [
      {'id': 5, 'name': 'Rhian Manager', 'role': 'Manager', 'manage': true, 'drive': true, 'you': true},
      {'id': 8, 'name': 'Gareth', 'role': 'Driver', 'manage': false, 'drive': true},
      {'id': 9, 'name': 'Ffion', 'role': 'Front of house', 'manage': false, 'drive': false},
    ]});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        configProvider.overrideWithValue(const AppConfig(apiBase: 'https://test.invalid', slug: 'pontardawe-rfc')),
        apiProvider.overrideWithValue(s.api()),
        secretStoreProvider.overrideWithValue(MemorySecretStore()..values.addAll({if (mode == 'restaurant') 'scrumv_staff_token': 'jwt', ...secrets})),
      ],
      child: const ScrumVExpressApp(),
    ));
    await tester.runAsync(() async {
      final ctx = tester.element(find.byType(Navigator).first);
      await precacheImage(const AssetImage('assets/brand/cup.webp'), ctx);
      for (final p in allPhotos) {
        await precacheImage(AssetImage(p.asset), ctx);
      }
    });
    await tester.pumpAndSettle();
    return s;
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await expectLater(find.byType(ScrumVExpressApp), matchesGoldenFile('$scratch/${device.name}/$name.png'));
  }

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    await tester.pumpAndSettle();
  }

  testWidgets('choose', skip: skip, (tester) async {
    await app(tester, '');
    await shot(tester, '01-choose');
  });

  testWidgets('customer', skip: skip, (tester) async {
    await app(tester, 'customer');
    await shot(tester, '02-home');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, '03-home-more');
    await tab(tester, 'Menu');
    await shot(tester, '04-menu');
    await tester.tap(find.text('The Front Row').first);
    await shot(tester, '05-dish');
    await tester.tap(find.byTooltip('One more'));
    await tester.tap(find.textContaining('Add ·'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View basket'));
    await shot(tester, '06-basket');
  });

  testWidgets('checkout', skip: skip, (tester) async {
    await app(tester, 'customer');
    await tab(tester, 'Menu');
    await tester.tap(find.text('The Front Row').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Add ·'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View basket'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collection').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Order for collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Rhys');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone'), '07700 900123');
    FocusManager.instance.primaryFocus?.unfocus();
    await shot(tester, '07-collect-later');
  });

  testWidgets('tracking', skip: skip, (tester) async {
    await app(tester, 'customer');
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const TrackPage(publicId: 'pub123')));
    await shot(tester, '08-tracking');
  });

  testWidgets('group', skip: skip, (tester) async {
    await app(tester, 'customer');
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const GroupPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Your first name'), 'Rhys');
    await tester.tap(find.text('Start a group'));
    FocusManager.instance.primaryFocus?.unfocus();
    await shot(tester, '09-group');
  });

  testWidgets('rewards', skip: skip, (tester) async {
    await app(tester, 'customer', secrets: {'scrumv_loyalty_token': 'jwt'});
    await tab(tester, 'Rewards');
    await shot(tester, '10-rewards');
  });

  testWidgets('restaurant', skip: skip, (tester) async {
    await app(tester, 'restaurant');
    await shot(tester, '11-orders');
    await tester.tap(find.text('#140 · Collect Ffion'));
    await shot(tester, '12-collected');
  });

  testWidgets('stock and prices', skip: skip, (tester) async {
    await app(tester, 'restaurant');
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const MenuStockPage()));
    await shot(tester, '13-menu-prices');
  });

  testWidgets('team', skip: skip, (tester) async {
    await app(tester, 'restaurant');
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const TeamPage()));
    await shot(tester, '14-team');
  });
}