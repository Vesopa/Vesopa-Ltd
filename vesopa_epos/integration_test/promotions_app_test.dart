// The real till app, signed in through its own sign-in form, ringing items on
// its own sale screen, with the venue's live offers. Screenshots go to
// EPOS_SHOTS (default C:/w/shots).
//
//     flutter test integration_test/promotions_app_test.dart -d windows \
//       --dart-define=EPOS_TEST_EMAIL=... --dart-define=EPOS_TEST_PASSWORD=...
//
// A successful run takes a till seat at that venue, as any sign-in does.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vesopa_epos/main.dart' as app;
import 'package:vesopa_epos/ui/shell.dart';
import 'package:vesopa_epos/ui/sign_in_page.dart';

const _email = String.fromEnvironment('EPOS_TEST_EMAIL');
const _password = String.fromEnvironment('EPOS_TEST_PASSWORD');
const _shots = String.fromEnvironment('EPOS_SHOTS', defaultValue: 'C:/w/shots');
const _pin = String.fromEnvironment('EPOS_TEST_PIN');

String onScreen() => find
    .byType(Text)
    .evaluate()
    .map((e) =>
        (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText())
    .whereType<String>()
    .where((s) => s.trim().isNotEmpty)
    .join(' | ');

/// Lets REAL time pass (the till's database works on another thread), and
/// draws frames as it does.
Future<void> settle(WidgetTester t, [int ms = 1500]) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> pumpUntil(WidgetTester t, Finder f, {int seconds = 60}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 250));
    if (f.evaluate().isNotEmpty) return;
  }
  throw TestFailure('timed out waiting for $f\nOn screen: ${onScreen()}');
}

Future<void> shot(WidgetTester t, String name) async {
  await t.runAsync(() async {
    final view = t.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(view.paintBounds);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
  // ignore: avoid_print
  print('SHOT $name: ${onScreen()}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sign in and ring the Kitchen offers on the real sale screen',
      (tester) async {
    expect(_email, isNotEmpty, reason: 'pass --dart-define=EPOS_TEST_EMAIL');
    expect(_password, isNotEmpty, reason: 'pass --dart-define=EPOS_TEST_PASSWORD');
    Directory(_shots).createSync(recursive: true);

    (await SharedPreferences.getInstance()).remove('session');

    await app.main();
    await pumpUntil(
        tester,
        find.byWidgetPredicate(
            (w) => w is SignInPage || w is PosShell || (w is Text && w.data == 'Sign On')),
        seconds: 90);
    if (find.byType(SignInPage).evaluate().isNotEmpty) {
      await shot(tester, '01-sign-in');
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), _email);
      await tester.enterText(fields.at(1), _password);
      await tester.tap(find.text('Sign in'));
    } else {
      // ignore: avoid_print
      print('ALREADY COMMISSIONED: no sign-in form shown');
    }
    await settle(tester, 8000);
    await shot(tester, '02-signed-in');
    if (find.text('Sign On').evaluate().isNotEmpty) {
      await tester.tap(find.text('Sign On').first);
      await settle(tester, 2500);
      await shot(tester, '02b-sign-on');
    }

    // A staff PIN screen, if the venue uses one.
    if (_pin.isNotEmpty) {
      for (final d in _pin.split('')) {
        final key = find.text(d);
        if (key.evaluate().isNotEmpty) await tester.tap(key.last);
        await tester.pump(const Duration(milliseconds: 200));
      }
      await settle(tester, 3000);
      await shot(tester, '03-after-pin');
    }

    Future<bool> tapText(String text) async {
      // The key on the grid, not a bill line or a dialog title with the same
      // words: the grid is drawn after the bill.
      final f = find.text(text);
      if (f.evaluate().isEmpty) return false;
      await tester.tap(f.last, warnIfMissed: false);
      await settle(tester, 1500);
      return true;
    }

    // Ring the basket the live data test used, on the real keys.
    final basket = [
      'Coca-Cola', 'Coca-Cola', 'Mojito', 'Espresso Martini',
      'Chips', 'Chips', 'Chips',
    ];
    for (final item in basket) {
      final ok = await tapText(item);
      // ignore: avoid_print
      print('RANG $item: $ok');
    }
    await settle(tester, 4000);
    await shot(tester, '05-basket');

    // Leave nothing behind on the venue: cancel the bill.
    await tapText('Clear');
    if (await tapText('Cancel')) {
      await settle(tester, 2000);
      await shot(tester, '06-cancel-asked');
      for (final yes in const ['Cancel bill', 'Yes', 'Confirm', 'Void', 'OK']) {
        if (await tapText(yes)) break;
      }
      await settle(tester, 3000);
      await shot(tester, '07-after-cancel');
    }
  });
}
