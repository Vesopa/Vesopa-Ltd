// Preview pictures of the account screens for the owner, not one of the app's
// tests: skipped unless SHOT_DIR is set.
//
//   SHOT_DIR=/tmp/drop-shots flutter test test/zz_preview_shots_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/main.dart';

import 'account_test.dart' as a;
import 'checkout_test.dart' as c;
import 'support.dart';

final dir = Platform.environment['SHOT_DIR'];
final skip = dir == null;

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

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
  await expectLater(find.byType(VesopaDropApp), matchesGoldenFile('$dir/$name.png'));
}

Future<void> precache(WidgetTester tester) => tester.runAsync(() async {
  final ctx = tester.element(find.byType(Navigator).first);
  await precacheImage(const AssetImage('assets/brand/scooter.png'), ctx);
});

void main() {
  if (!skip) setUpAll(fonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('signed out', skip: skip, (tester) async {
    final f = a.FakeAccounts(Seen());
    phone(tester);
    await tester.pumpWidget(c.appWith(f.client()));
    await precache(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Account'));
    await shot(tester, '1-account');
    await tester.tap(find.byKey(const Key('account-signin')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('signin-email')), 'rhys@example.co.uk');
    await shot(tester, '2-email');
    await tester.tap(find.byKey(const Key('signin-go')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('signin-code')), '1234');
    await shot(tester, '3-code');
  });

  testWidgets('signed in', skip: skip, (tester) async {
    final f = a.FakeAccounts(Seen())
      ..name = 'Rhys Evans'
      ..phone = '07700 900123'
      ..addresses.addAll([
        {'id': 7, 'label': 'Home', 'line1': '1 Example Street', 'town': 'Exampletown', 'postcode': 'ZZ99 9ZZ'},
        {'id': 8, 'label': 'Work', 'line1': 'Unit 3, Example Business Park', 'postcode': 'ZZ99 9ZY'},
      ]);
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    phone(tester);
    await tester.pumpWidget(c.appWith(f.client()));
    await precache(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Account'));
    await shot(tester, '4-signed-in');
    await tester.tap(find.bySemanticsLabel('Orders'));
    await shot(tester, '6-orders');
  });

  testWidgets('checkout', skip: skip, (tester) async {
    final f = a.FakeAccounts(Seen())
      ..name = 'Rhys Evans'
      ..phone = '07700 900123'
      ..addresses.addAll([
        {'id': 7, 'label': 'Home', 'line1': '1 Example Street', 'town': 'Exampletown', 'postcode': 'ZZ99 9ZZ'},
        {'id': 8, 'label': 'Work', 'line1': 'Unit 3, Example Business Park', 'postcode': 'ZZ99 9ZY'},
      ]);
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    await c.toCheckout(tester, f.client());
    phone(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('saved-7')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Your details'));
    await shot(tester, '5-checkout');
  });
}
