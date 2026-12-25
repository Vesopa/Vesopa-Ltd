// Settings on an iPad (owner, 2026-12-25: "outside the border there is another
// box, so remove that properly"): every box runs the width of the page, the
// language switch has none round it, and each row is on the page once. And the
// menu lists the receipts once: under Bills, or by themselves without it.
//
// Also renders the page to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/settings_page_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/ui/shell.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../store_shots/shots.dart' show loadShotFonts;

const _clerk = Clerk(id: 1, name: 'Muzahid', pin: '1234');

void main() {
  final dir = Platform.environment['SHOTS'];
  setUpAll(() async {
    await loadShotFonts();
    final binding = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in ['xyz.luan/audioplayers', 'xyz.luan/audioplayers.global']) {
      binding.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  Future<GlobalKey> open(WidgetTester tester, Size size, {Widget? home, VenueMode mode = VenueMode.connected, Brightness b = Brightness.dark, double text = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final box = ProviderContainer();
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}},
        venue: Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: mode), clerk: _clerk);
    final key = GlobalKey();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: Tp.theme(b), home: home ?? Scaffold(appBar: AppBar(title: Text(tr('Settings'))), body: const SettingsPage())),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return key;
  }

  Future<void> shot(WidgetTester tester, GlobalKey key, String name) async {
    if (dir == null) return;
    await tester.runAsync(() async {
      final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('no box round the language switch, and every box as wide as the page', (tester) async {
    final key = await open(tester, const Size(1080, 3600));
    await shot(tester, key, 'settings-ipad');
    final language = find.byKey(const ValueKey('settings-language'));
    expect(find.ancestor(of: language, matching: find.byType(Card)), findsNothing);
    // On the same line as the boxes under it.
    expect(tester.getTopLeft(language).dx, 16);
    final widths = {for (final e in find.byType(Card).evaluate()) (e.renderObject! as RenderBox).size.width};
    expect(widths, {1080.0 - 32});
  });

  testWidgets('each row once', (tester) async {
    await open(tester, const Size(1080, 6000));
    for (final row in ['Connect a screen or TV', 'Control a screen or TV', 'Send card payments to a card terminal']) {
      expect(find.text(row), findsOneWidget, reason: row);
    }
  });

  for (final (mode, bills) in [(VenueMode.connected, true), (VenueMode.standalone, false)]) {
    testWidgets('the menu has the receipts once: ${bills ? 'under Bills' : 'by themselves'}', (tester) async {
      await open(tester, const Size(1080, 1600), home: const Shell(), mode: mode);
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.widgetWithText(NavigationDrawerDestination, 'Bills'), bills ? findsOneWidget : findsNothing);
      expect(find.widgetWithText(NavigationDrawerDestination, 'Receipts'), bills ? findsNothing : findsOneWidget);
      expect(find.widgetWithText(NavigationDrawerDestination, 'Sales'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final text in [1.0, 1.6]) {
    testWidgets('it fits a small phone, letters at $text', (tester) async {
      await open(tester, const Size(320, 6000), text: text);
      expect(tester.takeException(), isNull);
    });
  }
}
