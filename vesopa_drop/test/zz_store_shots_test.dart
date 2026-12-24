// Store screenshots, not one of the app's tests: skipped unless SHOT_DEVICE is
// set. The real app drawn by Flutter with the live pontardawe-rfc menu
// (test/fixtures) and its photos; the order, names and addresses are made-up
// examples, not customers.
//
//   for d in iphone-6.9 ipad-13 play-phone; do
//     SHOT_DEVICE=$d flutter test test/zz_store_shots_test.dart --update-goldens
//   done
//   python3 tool/store_shots.py store/screenshots
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/main.dart';

import 'account_test.dart' as a;
import 'checkout_test.dart' as c;
import 'ordering_test.dart' as o;
import 'support.dart';

// Apple iPhone 6.9" (1320x2868), iPad 13" (2064x2752), Google Play phone (1080x1920).
const devices = {
  'iphone-6.9': (name: 'iphone-6.9', w: 1320.0, h: 2868.0, dpr: 3.0),
  'ipad-13': (name: 'ipad-13', w: 2064.0, h: 2752.0, dpr: 2.0),
  'play-phone': (name: 'play-phone', w: 1080.0, h: 1920.0, dpr: 2.5),
};
final device = devices[Platform.environment['SHOT_DEVICE'] ?? 'iphone-6.9']!;
final skip = Platform.environment['SHOT_DEVICE'] == null;
final scratch = Platform.environment['SHOT_DIR'] ?? 'build/store-shots';

Future<void> family(String name, List<String> files) async {
  final l = FontLoader(name);
  for (final f in files) {
    l.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
  }
  await l.load();
}

Future<void> fonts() async {
  const m = '/opt/fl/flutter/bin/cache/artifacts/material_fonts';
  await family('Roboto', [
    for (final f in ['Regular', 'Medium', 'Bold']) '$m/Roboto-$f.ttf',
  ]);
  await family('MaterialIcons', ['$m/MaterialIcons-Regular.otf']);
  await family('Inter', [
    for (final f in ['Regular', 'SemiBold', 'Bold', 'ExtraBold']) 'assets/fonts/Inter-$f.otf',
  ]);
  await family('SpaceGrotesk', ['assets/fonts/SpaceGrotesk.ttf']);
}

void size(WidgetTester tester) {
  tester.view.physicalSize = Size(device.w, device.h);
  tester.view.devicePixelRatio = device.dpr;
  addTearDown(tester.view.reset);
}

Future<void> start(WidgetTester tester, http.Client client) async {
  size(tester);
  await tester.pumpWidget(c.appWith(client));
  await tester.runAsync(() async {
    final ctx = tester.element(find.byType(Navigator).first);
    await precacheImage(const AssetImage('assets/brand/scooter.png'), ctx);
    for (final f in Directory('assets/pilot/pontardawe-rfc').listSync().whereType<File>()) {
      await precacheImage(AssetImage(f.path), ctx);
    }
  });
  await tester.pumpAndSettle();
}

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
  await expectLater(find.byType(VesopaDropApp), matchesGoldenFile('$scratch/${device.name}/$name.png'));
}

/// Collection only, as Pontardawe RFC is today (delivery is off there).
Map<String, dynamic> get noDelivery => {'available': false, 'reason': 'Delivery is not available just now.'};

void main() {
  if (!skip) setUpAll(fonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('home, menu, dish, basket', skip: skip, (tester) async {
    await start(tester, fakeServer(seen: Seen(), delivery: noDelivery));
    await shot(tester, '01-home');
    await tester.tap(find.text('Scrum V Café & Bistro').first);
    await tester.pumpAndSettle();
    await shot(tester, '02-menu');
    await o.openDish(tester, 'Lunch', 'DBL Bacon Cheese Burger');
    await shot(tester, '03-dish');
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('basket-bar')));
    await tester.pumpAndSettle();
    await shot(tester, '04-basket');
  });

  testWidgets('tracking', skip: skip, (tester) async {
    final client = fakeServer(
      seen: Seen(),
      delivery: noDelivery,
      tracked: {
        'public_id': 'abc123',
        'number': 1042,
        'status': 'accepted',
        'total_minor': 995,
        'eta_minutes': 15,
        'placed_at': DateTime.now().toUtc().toIso8601String(),
        'fulfilment': 'collection',
        'lines': [
          {'name': 'DBL Bacon Cheese Burger', 'qty': 1, 'unit_price_minor': 995},
        ],
        'venue': {'slug': 'pontardawe-rfc', 'name': 'Scrum V Café & Bistro'},
      },
    );
    SharedPreferences.setMockInitialValues({});
    await start(tester, client);
    await tester.tap(find.text('Scrum V Café & Bistro').first);
    await tester.pumpAndSettle();
    await o.openDish(tester, 'Lunch', 'DBL Bacon Cheese Burger');
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('basket-bar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkout')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('name')), 'Rhys Evans');
    await tester.enterText(find.byKey(const Key('phone')), '07700 900123');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pay when you collect'));
    await tester.pumpAndSettle();
    await c.place(tester);
    await shot(tester, '05-tracking');
  });

  testWidgets('account', skip: skip, (tester) async {
    final f = a.FakeAccounts(Seen())
      ..name = 'Rhys Evans'
      ..phone = '07700 900123'
      ..addresses.addAll([
        {'id': 7, 'label': 'Home', 'line1': '12 Herbert Street', 'town': 'Pontardawe', 'postcode': 'SA8 4EG'},
        {'id': 8, 'label': 'Work', 'line1': 'Unit 3, Alloy Industrial Estate', 'postcode': 'SA8 4EN'},
      ]);
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    await start(tester, f.client());
    await tester.tap(find.bySemanticsLabel('Account'));
    await shot(tester, '06-account');
  });
}
