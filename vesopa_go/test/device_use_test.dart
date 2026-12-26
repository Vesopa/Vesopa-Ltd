// Choosing what a device is for (lib/ui/pages/device_use.dart; the owner,
// 2026-12-25, layout C): touching a card only marks it, the button does it,
// the one in use says so and can be kept, and it fits every screen.
//
//   SHOTS=dir flutter test test/device_use_test.dart   renders pictures.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/modes/device_mode.dart';
import 'package:vesopa_go/ui/device_prefs.dart';
import 'package:vesopa_go/ui/pages/device_use.dart';
import 'package:vesopa_go/ui/tv.dart';

final _dir = Platform.environment['SHOTS'];

Future<void> _fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/fl/flutter';
  Future<void> one(String family, String file) async {
    final f = File(file);
    if (f.existsSync()) await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
  }

  await one('Roboto', '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
  await one('MaterialIcons', '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
}

void main() {
  setUpAll(() async {
    if (_dir != null) await _fonts();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Lang.load();
  });
  tearDown(() {
    GoDevice.debugTv = false;
    debugDefaultTargetPlatformOverride = null;
  });

  Future<List<DeviceUse>> open(
    WidgetTester tester,
    Size size, {
    DeviceMode? current,
    bool own = false,
    Set<DeviceMode> locked = const {},
    NfcState? nfc = NfcState.on,
    double text = 1,
    String? answer,
    VoidCallback? onBack,
    String? shot,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final used = <DeviceUse>[];
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: _dir == null ? null : 'Roboto'),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: DeviceUsePicker(
              venue: 'The Vesopa Kitchen',
              current: current,
              withOwn: own,
              locked: locked,
              nfc: nfc,
              onBack: onBack,
              onSignOut: own ? () {} : null,
              onUse: (u) async {
                used.add(u);
                return answer;
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 1500));
    if (shot != null && _dir != null) {
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory(_dir!).createSync(recursive: true);
        File('$_dir/$shot.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
    return used;
  }

  testWidgets('touching one only marks it; the button does it', (tester) async {
    final used = await open(tester, const Size(1024, 768));
    expect(find.text('Use as EPOS'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mode-kitchen')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(used, isEmpty);
    expect(find.byKey(const ValueKey('tick-kitchen-on')), findsOneWidget);
    expect(find.byKey(const ValueKey('tick-epos')), findsOneWidget);
    await tester.tap(find.text('Use as Vesopa Kitchen'));
    await tester.pump();
    expect(used, [DeviceUse.kitchen]);
  });

  testWidgets('changing it: the one in use says so, and keeping it goes back', (tester) async {
    var back = 0;
    final used = await open(tester, const Size(1024, 768), current: DeviceMode.kitchen, onBack: () => back++);
    expect(find.text('In use now'), findsOneWidget);
    await tester.tap(find.text('Keep as Vesopa Kitchen'));
    await tester.pump();
    expect(used, isEmpty);
    expect(back, 1);
    await tester.tap(find.byKey(const ValueKey('use-back')));
    expect(back, 2);
  });

  testWidgets('what went wrong is said, and it can be pressed again', (tester) async {
    final used = await open(tester, const Size(390, 844), answer: 'No connection to Vesopa.');
    await tester.tap(find.byKey(const ValueKey('use-this')));
    await tester.pump();
    await tester.pump();
    expect(find.text('No connection to Vesopa.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('use-this')));
    expect(used, hasLength(2));
  });

  testWidgets('after sign-in a till on its own is offered as well', (tester) async {
    final used = await open(tester, const Size(1024, 768), own: true);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('mode-own')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Use on its own'));
    expect(used, [DeviceUse.own]);
  });

  testWidgets('the device is called what it is', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GoDevice.debugIpad = true;
    await open(tester, const Size(1024, 768));
    expect(find.text('What is this iPad for?'), findsOneWidget);
    GoDevice.debugIpad = false;
    await open(tester, const Size(390, 844));
    expect(find.text('What is this iPhone for?'), findsOneWidget);
    GoDevice.debugIpad = null;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a TV: two uses, chosen with the remote alone', (tester) async {
    GoDevice.debugTv = true;
    final used = await open(tester, const Size(960, 540), shot: 'use_tv');
    expect(find.byKey(const ValueKey('mode-epos')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Use as Customer display'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(used, [DeviceUse.display]);
  });

  testWidgets('a TV with both locked says where to go, with no button', (tester) async {
    GoDevice.debugTv = true;
    await open(tester, const Size(960, 540), locked: {DeviceMode.kitchen, DeviceMode.display});
    expect(find.byKey(const ValueKey('use-this')), findsNothing);
    expect(find.byKey(const ValueKey('needs-till-plan')), findsOneWidget);
  });

  for (final (name, size, text) in const [
    ('ipad', Size(1024, 768), 1.0),
    ('ipad_upright', Size(820, 1180), 1.0),
    ('phone', Size(390, 844), 1.0),
    ('small_phone_large_text', Size(320, 568), 1.8),
    ('phone_on_its_side', Size(844, 390), 1.0),
    ('ipad_large_text', Size(1024, 768), 1.6),
  ]) {
    for (final lang in ['en', 'cy']) {
      testWidgets('fits: $name, $lang', (tester) async {
        await Lang.setMine(lang);
        await open(tester, size, own: true, current: DeviceMode.epos, nfc: NfcState.none, text: text, shot: 'use_${name}_$lang');
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView), const Offset(0, -2000));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        await Lang.setMine(null);
      });
    }
  }
}
