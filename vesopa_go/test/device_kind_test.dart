import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/ui/tv.dart';

void main() {
  tearDown(() {
    GoDevice.debugIpad = null;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an iPad is known by its model, even in a window as narrow as an iPhone', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(640, 2048);
    addTearDown(tester.view.reset);
    GoDevice.debugIpad = true;
    expect(GoDevice.isIpad, isTrue);
    GoDevice.debugIpad = null;
    expect(GoDevice.isIpad, isFalse, reason: 'only the width to go by');
    tester.view.physicalSize = const Size(1640, 2360);
    expect(GoDevice.isIpad, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('no Android device is an iPad, however large', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(3200, 2400);
    addTearDown(tester.view.reset);
    expect(GoDevice.isIpad, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
