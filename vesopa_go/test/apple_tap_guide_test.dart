// Tap to Pay on iPhone is explained by Apple's own screens where iOS has them, and nothing of it is offered on an iPad (owner,
// 2026-12-24).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/ui/apple_tap_guide.dart';
import 'package:vesopa_go/ui/tap_to_pay_intro.dart';
import 'package:vesopa_go/ui/theme.dart';

class _Stripe extends StripeTapToPay {
  _Stripe(this.did, {this.setUp = false}) : super(TapApi());
  final List<String> did;
  final bool setUp;
  @override
  Future<bool> isSetUp() async => setUp;
  @override
  Future<String?> prepare({void Function(PayStep step)? onStep, bool manager = false}) async { did.add('terms'); return null; }
  @override
  Future<String?> reset({void Function(PayStep step)? onStep, bool manager = false}) async { did.add('reset'); return null; }
}

class _Slow extends _Stripe {
  _Slow(this.held) : super([], setUp: true);
  final Completer<String?> held;
  @override
  Future<String?> prepare({void Function(PayStep step)? onStep, bool manager = false}) => held.future;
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
      addTearDown(() => debugTapGranted = null);
      debugTapGranted = true;
      expect(tapToPayHere(context), here);
      // Apple's permission is Apple's alone: Android needs none.
      debugTapGranted = false;
      expect(tapToPayHere(context), here && platform == TargetPlatform.android);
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
        await tester.ensureVisible(find.byKey(const ValueKey('ttp-guide-on')));
        await tester.tap(find.byKey(const ValueKey('ttp-guide-on')));
        await tester.pumpAndSettle();
        expect(done, isTrue);
      }
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  const manager = Clerk(id: 1, name: 'Manager', pin: '1234');
  const waiter = Clerk(id: 2, name: 'Waiter', pin: '5678', permissions: '{}');

  Widget intro(List<String> did, {required Clerk clerk, bool reset = false, bool setUp = false, bool start = false}) {
    final box = ProviderContainer(overrides: [paymentsProvider.overrideWithValue(_Stripe(did, setUp: setUp))]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad({
      'staff': [
        {'id': 1, 'name': 'Manager', 'pin': '1234'},
        {'id': 2, 'name': 'Waiter', 'pin': '5678', 'permissions': '{}'},
      ],
      'products': [],
      'config': {'tap_provider': 'stripe'},
    }, venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected), clerk: clerk);
    return UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(Brightness.dark), home: TapToPayIntroPage(reset: reset, setUp: start)),
    );
  }

  // Apple's small print and the keys took the whole screen, over its edge.
  testWidgets('large letters on a small iPhone: the page fits and the keys show', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(intro([], clerk: manager));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getBottomLeft(find.byKey(const ValueKey('ttp-setup'))).dy, lessThan(640));
    expect(find.text(ttpLegal), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  // Apple 3.8, 3.8.1: any clerk could accept Apple's terms for the venue.
  testWidgets('an iPhone nobody has set up: a clerk needs a manager\'s PIN, a set-up one does not', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    expect(waiter.can(TillPermission.isManager), isFalse);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async => 'shown');
    final did = <String>[];
    await tester.pumpWidget(intro(did, clerk: waiter, start: true));
    await tester.pumpAndSettle();
    expect(did, isEmpty, reason: 'nothing starts by itself for a clerk');
    expect(find.text(tapNeedsManager), findsOneWidget);
    expect(find.byKey(const ValueKey('ttp-setup')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ttp-manager')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(did, ['terms']);
    expect(find.byKey(const ValueKey('ttp-try')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    did.clear();
    await tester.pumpWidget(intro(did, clerk: waiter, setUp: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ttp-setup')), findsOneWidget);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('while the iPhone gets ready, how far it has got is shown (Apple 3.9.1)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => StripeTapToPay.setUpProgress.value = null);
    final held = Completer<String?>();
    final box = ProviderContainer(overrides: [paymentsProvider.overrideWithValue(_Slow(held))]);
    addTearDown(box.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(Brightness.dark), home: const TapToPayIntroPage(setUp: true)),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    StripeTapToPay.setUpProgress.value = 0.42;
    await tester.pump();
    expect(find.text('42%'), findsOneWidget);
    held.complete('Stopped for the test.');
    await tester.pump();
    await tester.pump();
    expect(find.text('Stopped for the test.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final (reset, order) in const [(true, ['Apple', 'reset']), (false, ['terms', 'Apple'])]) {
    testWidgets(reset ? 'a reset: the introduction, Apple\'s screens, then the reset' : 'the first time: Apple\'s terms, then its screens', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      SharedPreferences.setMockInitialValues({});
      final did = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async { did.add('Apple'); return 'shown'; });
      await tester.pumpWidget(intro(did, clerk: manager, reset: reset));
      await tester.pump();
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
