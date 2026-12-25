// Store screenshots, not one of the app's tests: skipped unless SHOT_DEVICE is
// set. The real app drawn by Flutter with the live pontardawe-rfc menu
// (test/fixtures) and its photos. The person, the orders and the addresses are
// made up, and cannot be anybody's: a phone number kept for television, a
// street and a postcode that do not exist.
//
//   export TZ=Etc/GMT+12   # or any that makes it a time people order at
//   for d in iphone-6.9 ipad-13 play-phone; do
//     SHOT_DEVICE=$d flutter test --no-pub test/zz_store_shots_test.dart --update-goldens
//     for f in build/store-shots/$d/*.png; do
//       convert "$f" -alpha off -sampling-factor 4:4:4 -quality 88 store/screenshots/$d/$(basename "$f" .png).jpg
//     done
//   done
//
// The sizes are ones App Store Connect takes for those screens (checked on
// Apple's list, 2026-12-25). The iPad's are upright like the phones': wide
// enough there for the basket beside the menu, and an order beside the list.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/data/orders.dart';
import 'package:vesopa_drop/main.dart';
import 'package:vesopa_drop/ui/adaptive.dart';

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
  // As on a phone or iPad that has not been asked about notifications yet.
  const channel = MethodChannel('vesopa_drop/push');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'status' ? {'permission': 'ask', 'live': true} : null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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

Future<void> shot(WidgetTester tester, String name) => draw(tester, '$scratch/${device.name}/$name.png');

Future<void> draw(WidgetTester tester, String file) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
  // Tests paint a shadow as a hard edge; a picture wants the soft one.
  await shadows(tester, true);
  await expectLater(find.byType(VesopaDropApp), matchesGoldenFile(file));
  await shadows(tester, false);
}

Future<void> shadows(WidgetTester tester, bool soft) async {
  debugDisableShadows = !soft;
  void again(RenderObject o) {
    o.markNeedsPaint();
    o.visitChildren(again);
  }

  again(tester.renderObject(find.byType(VesopaDropApp)));
  await tester.pump();
}

/// Wide enough for the basket to stand beside the menu, with no bar to open it.
final basketBeside = Fit.forWidth(device.w / device.dpr) == WindowSize.expanded;

/// The basket's own page, where it is one.
Future<void> toBasket(WidgetTester tester) async {
  if (basketBeside) return;
  await tester.tap(find.byKey(const Key('basket-bar')));
  await tester.pumpAndSettle();
}

/// Collection only, as Pontardawe RFC is today (delivery is off there).
Map<String, dynamic> get noDelivery => {'available': false, 'reason': 'Delivery is not available just now.'};

/// The order it shows, on its way through the kitchen.
Map<String, dynamic> get tracked => {
  'public_id': 'abc123',
  'number': 1042,
  'status': 'accepted',
  'total_minor': 2395, // what the pretend server answers when it is placed
  'eta_minutes': 15,
  'placed_at': DateTime.now().toUtc().toIso8601String(),
  'fulfilment': 'collection',
  'lines': [
    {'name': 'The Front Row', 'qty': 1, 'unit_price_minor': 1795},
    {'name': 'Sweet Potato Fries', 'qty': 2, 'unit_price_minor': 300},
  ],
  'venue': {'slug': 'pontardawe-rfc', 'name': 'Scrum V Café & Bistro'},
};

/// Made-up orders from before, for the iPad's list.
String earlier({bool today = false}) => jsonEncode([
  for (final (id, days, total) in [if (today) ('abc123', 0, 2395), ('earlier-1', 6, 1390), ('earlier-2', 13, 1195)])
    MyOrder(
      publicId: id,
      slug: 'pontardawe-rfc',
      restaurant: 'Scrum V Café & Bistro',
      placedAt: DateTime.now().subtract(Duration(days: days, minutes: days * 9)),
      totalPence: total,
      delivery: false,
    ).toJson(),
]);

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
    // Beside the menu there is room for more than one.
    if (basketBeside) {
      for (final dish in const ['Sweet Potato Fries', 'Halloumi Sticks']) {
        await tester.enterText(find.byKey(const Key('menu-search')), dish);
        await tester.pumpAndSettle();
        await tester.tap(find.text(dish).last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('add')));
        await tester.pumpAndSettle();
      }
    }
    if (basketBeside) {
      await tester.enterText(find.byKey(const Key('menu-search')), '');
      await tester.pumpAndSettle();
      primaryFocus?.unfocus();
      await tester.tap(find.text('Lunch').first);
    }
    await toBasket(tester);
    await shot(tester, '04-basket');
  });

  testWidgets('tracking', skip: skip, (tester) async {
    final client = fakeServer(seen: Seen(), delivery: noDelivery, tracked: tracked);
    if (basketBeside) SharedPreferences.setMockInitialValues({'drop_orders': earlier()});
    await start(tester, client);
    await tester.tap(find.text('Scrum V Café & Bistro').first);
    await tester.pumpAndSettle();
    await o.openDish(tester, 'Lunch', 'DBL Bacon Cheese Burger');
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await toBasket(tester);
    await tester.tap(find.byKey(const Key('checkout')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('name')), 'Rhys Evans');
    await tester.enterText(find.byKey(const Key('phone')), '07700 900123');
    await tester.pumpAndSettle();
    await c.place(tester);
    // On an iPad the order also stands beside the list of them.
    if (basketBeside) {
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Orders'));
    }
    await shot(tester, '05-tracking');
  });

  testWidgets('account', skip: skip, (tester) async {
    final f = a.FakeAccounts(Seen())
      ..email = 'rhys@example.com'
      ..name = 'Rhys Evans'
      ..phone = '07700 900123'
      ..addresses.addAll([
        {'id': 7, 'label': 'Home', 'line1': '1 Example Street', 'town': 'Exampletown', 'postcode': 'ZZ99 9ZZ'},
        {'id': 8, 'label': 'Work', 'line1': 'Unit 3, Example Business Park', 'postcode': 'ZZ99 9ZY'},
      ]);
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    await start(tester, f.client());
    await tester.tap(find.bySemanticsLabel('Account'));
    await shot(tester, '06-account');
  });
}
