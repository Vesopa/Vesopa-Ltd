// Tap to Pay on iPhone is explained by Apple's own screens where iOS has them, and nothing of it is offered on an iPad (owner,
// 2026-12-24).

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/ui/apple_tap_guide.dart';
import 'package:vesopa_go/ui/tap_to_pay_intro.dart';
import 'package:vesopa_go/ui/theme.dart';

class _Stripe extends StripeTapToPay {
  _Stripe(this.did) : super(TapApi());
  final List<String> did;
  @override
  Future<String?> prepare({void Function(PayStep step)? onStep}) async { did.add('terms'); return null; }
  @override
  Future<String?> reset({void Function(PayStep step)? onStep}) async { did.add('reset'); return null; }
}

void main() {
  const channel = MethodChannel('com.vesopa.go/taptopayintro');

  Future<BuildContext> page(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: Tp.theme(Brightness.dark), home: const Scaffold(body: SizedBox())));
    return tester.element(find.byType(SizedBox).first);
  }

  for (final (name, platform, size, here) in const [
    ('iPhone', TargetPlatform.iOS, Size(390, 844), true),
    ('iPad', TargetPlatform.iOS, Size(1080, 810), false),
    ('iPad upright', TargetPlatform.iOS, Size(810, 1080), false),
    ('Android phone', TargetPlatform.android, Size(390, 844), true),
    ('Android tablet', TargetPlatform.android, Size(1280, 800), true),
  ]) {
    testWidgets('$name: Tap to Pay and its reset are ${here ? 'offered' : 'not offered'}', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final context = await page(tester, size);
      expect(tapToPayHere(context, inThisBuild: true), here);
      expect(tapToPayHere(context, inThisBuild: false), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final (name, answer, own) in const [('Apple\'s own', 'shown', false), ('none in this iOS', 'none', true), ('an older build', null, true)]) {
    testWidgets('Apple\'s screens on an iPhone: $name', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      var asked = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async { asked++; return answer ?? (throw MissingPluginException()); });
      final context = await page(tester, const Size(390, 844));
      var done = false;
      showAppleTapGuide(context).then((_) => done = true);
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(find.byType(TapToPayGuide), own ? findsOneWidget : findsNothing);
      expect(done, !own, reason: 'what comes next waits until they are closed');
      if (own) {
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('ttp-guide-on')));
        await tester.pumpAndSettle();
        expect(done, isTrue);
      }
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final (reset, order) in const [(true, ['Apple', 'reset']), (false, ['terms', 'Apple'])]) {
    testWidgets(reset ? 'a reset: the introduction, Apple\'s screens, then the reset' : 'the first time: Apple\'s terms, then its screens', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      SharedPreferences.setMockInitialValues({});
      final did = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async { did.add('Apple'); return 'shown'; });
      await tester.pumpWidget(ProviderScope(
        overrides: [paymentsProvider.overrideWithValue(_Stripe(did))],
        child: MaterialApp(theme: Tp.theme(Brightness.dark), home: TapToPayIntroPage(reset: reset)),
      ));
      expect(find.text(ttpHeadline), findsOneWidget);
      expect(did, isEmpty, reason: 'nothing starts before the person says so');
      await tester.tap(find.byKey(const ValueKey('ttp-setup')));
      await tester.pumpAndSettle();
      expect(did, order);
      expect(find.byKey(const ValueKey('ttp-try')), findsOneWidget);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('on Android there is none: it is Apple\'s', (tester) async {
    final context = await page(tester, const Size(390, 844));
    await showAppleTapGuide(context);
    await tester.pumpAndSettle();
    expect(find.byType(TapToPayGuide), findsNothing);
  });
}
