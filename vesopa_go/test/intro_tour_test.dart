// The first screen promises only what this device can do (2026-12-25): it
// opened with "Tap to Pay on iPhone" on iPads, TVs and Android phones, and on
// iPhones whose copy of Go could not take it yet.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/counter/ui/intro_tour.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/ui/tap_to_pay_mark.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/tv.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    debugTapGranted = null;
    GoDevice.debugIpad = null;
    GoDevice.debugTv = false;
    GoDevice.debugHardware(nfc: true);
  });

  for (final (name, platform, ipad, granted, tv, nfc, first) in const [
    ('an iPhone with Apple\'s permission', TargetPlatform.iOS, false, true, false, true, 'Tap to Pay on iPhone'),
    ('an iPhone without it', TargetPlatform.iOS, false, false, false, true, 'QR Pay'),
    ('an iPad', TargetPlatform.iOS, true, true, false, true, 'QR Pay'),
    ('an Android phone', TargetPlatform.android, false, false, false, true, 'Tap to Pay'),
    ('an Android with no NFC', TargetPlatform.android, false, false, false, false, 'QR Pay'),
    ('a TV', TargetPlatform.android, false, false, true, false, 'QR Pay'),
  ]) {
    test('$name starts with $first', () {
      debugDefaultTargetPlatformOverride = platform;
      debugTapGranted = granted;
      GoDevice.debugIpad = ipad;
      GoDevice.debugTv = tv;
      GoDevice.debugHardware(nfc: nfc);
      expect(introScenes.first.title, first);
      expect(introScenes.where((s) => s.title.startsWith('Tap to Pay')).length, first.startsWith('Tap to Pay') ? 1 : 0);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('on an iPhone it is Apple\'s symbol, not a drawing of a phone taking money', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    debugTapGranted = true;
    GoDevice.debugIpad = false;
    await tester.pumpWidget(MaterialApp(theme: Tp.theme(Brightness.dark), home: const Scaffold(body: Center(child: IntroTour(sceneSize: 260)))));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Tap to Pay on iPhone'), findsOneWidget);
    expect(find.byType(TapToPayMark), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
