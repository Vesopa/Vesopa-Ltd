// Pictures of the iPad layouts for the owner, not one of the app's tests:
// skipped unless SHOT_DIR is set. The real app with the live pontardawe-rfc
// menu (test/fixtures); the person and the orders are made up.
//
//   SHOT_DIR=/tmp/ipad flutter test --no-pub test/zz_ipad_preview_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'checkout_test.dart' as c;
import 'support.dart';
import 'zz_store_shots_test.dart' as store;

final dir = Platform.environment['SHOT_DIR'];
final skip = dir == null || Platform.environment['SHOT_DEVICE'] != null;

const sideways = Size(1194, 834); // an 11-inch iPad
const upright = Size(834, 1194);

Future<void> start(WidgetTester tester, Size size) async {
  tester.view
    ..physicalSize = size * 2
    ..devicePixelRatio = 2
    ..padding = const FakeViewPadding(top: 48, bottom: 40);
  addTearDown(tester.view.reset);
  const channel = MethodChannel('vesopa_drop/push');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'status' ? {'permission': 'ask', 'live': true} : null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  await tester.pumpWidget(c.appWith(fakeServer(seen: Seen(), delivery: store.noDelivery, tracked: store.tracked)));
  await tester.runAsync(() async {
    final ctx = tester.element(find.byType(Navigator).first);
    await precacheImage(const AssetImage('assets/brand/scooter.png'), ctx);
    for (final f in Directory('assets/pilot/pontardawe-rfc').listSync().whereType<File>()) {
      await precacheImage(AssetImage(f.path), ctx);
    }
  });
  await tester.pumpAndSettle();
}

Future<void> shot(WidgetTester tester, String name) => store.draw(tester, '$dir/$name.png');

Future<void> restaurant(WidgetTester tester) async {
  await tester.tap(find.text('Scrum V Café & Bistro').first);
  await tester.pumpAndSettle();
}

Future<void> add(WidgetTester tester, List<String> dishes) async {
  final search = find.byKey(const Key('menu-search'));
  for (final dish in dishes) {
    await tester.enterText(search, dish);
    await tester.pumpAndSettle();
    await tester.tap(find.text(dish).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
  }
  await tester.enterText(search, '');
  await tester.pumpAndSettle();
  primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

const two = ['DBL Bacon Cheese Burger', 'Sweet Potato Fries'];

void main() {
  if (!skip) setUpAll(store.fonts);
  setUp(() => SharedPreferences.setMockInitialValues({'drop_orders': store.earlier(today: true)}));

  testWidgets('home, upright', skip: skip, (tester) async {
    await start(tester, upright);
    await shot(tester, 'ipad-portrait-home');
  });

  testWidgets('a restaurant with the basket beside it, a dish, the checkout', skip: skip, (tester) async {
    await start(tester, sideways);
    await restaurant(tester);
    await add(tester, two);
    await shot(tester, 'ipad-landscape-restaurant');
    await tester.tap(find.text('Hooker'));
    await shot(tester, 'ipad-dish');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkout')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('name')), 'Rhys Evans');
    await tester.enterText(find.byKey(const Key('phone')), '07700 900123');
    primaryFocus?.unfocus();
    await shot(tester, 'checkout');
  });

  testWidgets('orders', skip: skip, (tester) async {
    await start(tester, sideways);
    await tester.tap(find.bySemanticsLabel('Orders'));
    await shot(tester, 'ipad-orders');
  });

  // Half of a 13-inch iPad on its side, and the narrow window that floats over
  // another app.
  testWidgets('half the screen', skip: skip, (tester) async {
    await start(tester, const Size(683, 1032));
    await restaurant(tester);
    await add(tester, two);
    await shot(tester, 'split-half');
  });

  testWidgets('a narrow window', skip: skip, (tester) async {
    await start(tester, const Size(375, 984));
    await shot(tester, 'slide-over');
  });
}
