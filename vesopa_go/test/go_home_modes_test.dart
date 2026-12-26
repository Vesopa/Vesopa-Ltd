// The owner's four Go changes of 2026-12-12:
//   1. Home for a venue with no products: today's takings, Quick sale, Show
//      pay QR, the last five payments and Add products;
//   2. the idle screen's own line art when the venue has no picture, and the
//      venue mark's corner radius (4 to 9, default 6);
//   3. Kitchen and Customer display shown but locked for a venue registered
//      through Go (plan 'tap');
//   4. the Card terminal (this device as the reader) disabled without NFC.
//
// Also renders the new screens to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/go_home_modes_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/brand.dart';
import 'package:vesopa_go/counter/ui/no_menu_home.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/modes/device_mode.dart';
import 'package:vesopa_go/nfc/nfc_state.dart';
import 'package:vesopa_go/ui/device_prefs.dart';
import 'package:vesopa_go/ui/go_frame.dart';
import 'package:vesopa_go/ui/idle_sketch.dart';
import 'package:vesopa_go/ui/pages/device_use.dart';
import 'package:vesopa_go/ui/theme.dart';

class _FakeApi extends TapApi {
  _FakeApi(this.todayAnswer);
  final Map<String, dynamic> todayAnswer;
  @override
  Future<Map<String, dynamic>> today() async => todayAnswer;
  @override
  Future<void> reportGoMode(String running) async {}
  @override
  Future<Map<String, dynamic>> goMode() async => throw const TapApiError(0, 'offline');
}

const _clerk = Clerk(id: 1, name: 'Rony', pin: '1234');
const _venue = Venue(name: 'Jony Rony Store', office: 'jony@venue.test', mode: VenueMode.standalone);

/// A Bangladesh venue registered through Go, with no products.
Map<String, dynamic> _raw({Map<String, dynamic> go = const {}}) => {
      'staff': const [],
      'products': const [],
      'config': {
        'region': {'country': 'BD', 'currency': 'BDT'},
        'plan': 'tap',
        'locked_modes': ['kitchen', 'display'],
        'qr_pay': {'available': true, 'environment': 'live'},
        'go': go,
      },
    };

final _today = <String, dynamic>{
  'sales': 4,
  'net_minor': 1855000,
  'payments': [
    {'method': 'qr', 'count': 3, 'total_minor': 1555000},
    {'method': 'cash', 'count': 1, 'total_minor': 300000},
  ],
  'recent': [
    {'method': 'qr', 'amount_minor': 450000, 'at': '2026-12-12T09:42:00Z', 'clerk': 'Rony'},
    {'method': 'cash', 'amount_minor': 300000, 'at': '2026-12-12T09:15:00Z', 'clerk': 'Jony'},
    {'method': 'qr', 'amount_minor': 905000, 'at': '2026-12-12T08:51:00Z', 'clerk': 'Rony'},
    {'method': 'qr', 'amount_minor': 200000, 'at': '2026-12-12T08:20:00Z', 'clerk': null},
  ],
};

Future<void> _fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/Users/Pontardawe/develop/flutter';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File(f.contains(':') ? f : '$root/bin/cache/artifacts/material_fonts/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  // The taka sign (U+09F3) is not in Roboto: Windows' Nirmala UI has it.
  await load('Taka', ['C:/Windows/Fonts/Nirmala.ttc']);
}

ThemeData _theme(Brightness b, bool shots) {
  final t = Tp.theme(b);
  if (!shots) return t;
  return t.copyWith(textTheme: t.textTheme.apply(fontFamily: 'Roboto', fontFamilyFallback: const ['Taka']));
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String? dir, String name) async {
  if (dir == null) return;
  // Pictures (the wordmark, the mark) decode outside the fake clock.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pump();
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

void main() {
  final dir = Platform.environment['SHOTS'];
  setUpAll(() async {
    if (dir != null) await _fonts();
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  group('1. Home with no products', () {
    test('the venue\'s day from /api/tap/today', () {
      final h = takingsFromToday(_today);
      expect(h.totalMinor, 1855000);
      expect(h.count, 4);
      expect(h.fromVenue, isTrue);
      expect(h.recent!.length, 4);
      expect(h.recent!.first.clerk, 'Rony');
      expect(h.recent!.last.clerk, isNull);
      // An older back office sends no `recent`: the device's own stand in.
      expect(takingsFromToday({'net_minor': 5, 'payments': const []}).recent, isNull);
    });

    test('this device\'s own day, newest first, five at most', () {
      final now = DateTime(2026, 12, 12, 12);
      SaleRecord sale(int n, DateTime at, String kind, int amount) => SaleRecord(
            id: 'b$n',
            number: n,
            at: at,
            clerk: 'Rony',
            lines: const [],
            subtotalMinor: amount,
            discountMinor: 0,
            totalMinor: amount,
            payments: [Paid(kind: kind, amountMinor: amount)],
          );
      final h = takingsFromJournal([
        for (var i = 0; i < 7; i++) sale(i, DateTime(2026, 12, 12, 8 + i), i.isEven ? 'qr' : 'cash', 1000 * (i + 1)),
        sale(99, DateTime(2026, 12, 11, 20), 'qr', 50000), // yesterday: left out
      ], now);
      expect(h.count, 7);
      expect(h.totalMinor, 28000);
      expect(h.recent!.length, 5);
      expect(h.recent!.first.amountMinor, 7000);

      // A test card brought nothing in: not in the figure, nor in the list.
      final t = SaleRecord.fromJson({
        ...sale(1, DateTime(2026, 12, 12, 9), 'cash', 1000).toJson(),
        'pay': const [{'k': 'cash', 'a': 600}, {'k': 'machine', 'a': 400, 'r': 'test:pi_1', 'x': true}],
      });
      final part = takingsFromJournal([t], now);
      expect([part.totalMinor, part.count, part.recent!.single.method], [600, 1, 'cash']);
    });

    test('payment methods in words', () {
      expect(paymentLabel('qr'), 'QR Pay');
      expect(paymentLabel('cash'), 'Cash');
      expect(paymentLabel('tap'), 'Card');
      expect(paymentLabel('gift_card'), 'Gift card');
    });

    for (final b in Brightness.values) {
      testWidgets('drawn in taka, with both actions (${b.name})', (tester) async {
        _phone(tester);
        final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_FakeApi(_today))]);
        addTearDown(box.dispose);
        box.read(tapProvider.notifier).debugLoad(_raw(), venue: _venue, clerk: _clerk);
        box.read(journalProvider);
        final key = GlobalKey();
        await tester.pumpWidget(UncontrolledProviderScope(
          container: box,
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: _theme(b, dir != null),
              home: Scaffold(appBar: AppBar(title: const GoLockup(size: 22)), body: const NoMenuHome()),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('home-quick-sale')), findsOneWidget);
        expect(find.byKey(const ValueKey('home-pay-qr')), findsOneWidget);
        expect(find.byKey(const ValueKey('home-add-products')), findsOneWidget);
        expect(find.text('4 payments'), findsOneWidget);
        // Four recent rows, in taka.
        expect(find.textContaining('৳'), findsWidgets);
        expect(find.text('৳4500.00'), findsOneWidget);
        expect(find.text('QR Pay'), findsNWidgets(3));
        await _shot(tester, key, dir, 'home_${b.name}');
      });
    }

    testWidgets('a new venue: nothing taken yet, and no QR where QR Pay is off', (tester) async {
      _phone(tester);
      final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_FakeApi({'net_minor': 0, 'payments': const [], 'recent': const []}))]);
      addTearDown(box.dispose);
      final raw = _raw();
      (raw['config'] as Map)['region'] = {'country': 'GB', 'currency': 'GBP'};
      (raw['config'] as Map)['qr_pay'] = {'available': false};
      box.read(tapProvider.notifier).debugLoad(raw, venue: _venue, clerk: _clerk);
      final key = GlobalKey();
      await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(theme: _theme(Brightness.light, dir != null), home: const Scaffold(body: NoMenuHome())),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('home-pay-qr')), findsNothing);
      expect(find.textContaining('No payments yet today'), findsOneWidget);
      expect(find.text('0 payments'), findsOneWidget);
      await _shot(tester, key, dir, 'home_empty_light');
    });
  });

  group('2. Idle screen and the venue mark', () {
    test('the radius is 4 to 9, 6 unless set', () {
      expect(const GoOptions().markRadius, 6);
      expect(GoOptions.fromJson({'mark_radius': 9}).markRadius, 9);
      expect(GoOptions.fromJson({'mark_radius': 2}).markRadius, 4);
      expect(GoOptions.fromJson({'mark_radius': 12}).markRadius, 9);
      expect(GoOptions.fromJson({'mark_radius': 'x'}).markRadius, 6);
    });

    for (final b in Brightness.values) {
      testWidgets('no picture: the line art and the wordmark (${b.name})', (tester) async {
        _phone(tester);
        final box = ProviderContainer();
        addTearDown(box.dispose);
        box.read(tapProvider.notifier).debugLoad(_raw(go: {'mark_radius': 8}), venue: _venue, clerk: _clerk);
        final key = GlobalKey();
        await tester.pumpWidget(UncontrolledProviderScope(
          container: box,
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(theme: _theme(b, dir != null), home: IdleScreen(onWake: () {})),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('idle-sketch')), findsOneWidget);
        // The venue has no logo: Go's mark, with the venue's 8 px corners.
        final mark = tester.widget<GoMark>(find.byKey(const ValueKey('venue-mark-go')));
        expect(mark.radius, 8);
        // The time reads on the ground: ink on Day's cream, white on Night.
        final time = tester.widgetList<Text>(find.byType(Text)).firstWhere((t) => RegExp(r'^\d\d:\d\d$').hasMatch(t.data ?? ''));
        expect(time.style!.color, b == Brightness.light ? SketchPalette.day.text : Colors.white);
        await _shot(tester, key, dir, 'idle_${b.name}');
      });
    }

    testWidgets('a venue picture is still the venue\'s', (tester) async {
      _phone(tester);
      final box = ProviderContainer();
      addTearDown(box.dispose);
      final raw = _raw();
      (raw['config'] as Map)['till'] = {'idle_image_url': 'https://example.test/bridge.png'};
      box.read(tapProvider.notifier).debugLoad(raw, venue: _venue, clerk: _clerk);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: MaterialApp(theme: _theme(Brightness.light, false), home: IdleScreen(onWake: () {})),
      ));
      await tester.pump();
      expect(find.byKey(const ValueKey('idle-sketch')), findsNothing);
      expect(find.byType(IdleWallpaper), findsOneWidget);
    });
  });

  group('3 and 4. Device modes', () {
    test('the plan and its locked modes come with the config', () {
      final c = TapConfig.fromJson(_raw()['config'] as Map<String, dynamic>);
      expect(c.goRegistered, isTrue);
      expect(lockedModesFrom(c.lockedModes.toList()), {DeviceMode.kitchen, DeviceMode.display});
      final till = TapConfig.fromJson(const {});
      expect(till.goRegistered, isFalse);
      expect(till.lockedModes, isEmpty);
    });

    test('NFC: no NFC or switched off, no Card terminal', () {
      expect(terminalAllowed(NfcState.on), isTrue);
      expect(terminalAllowed(NfcState.none), isFalse);
      expect(terminalAllowed(NfcState.off), isTrue, reason: 'NFC off only warns (owner, 2026-12-12)');
      expect(terminalAllowed(null), isTrue, reason: 'while it is being checked');
      expect(NfcState.none.problem, contains('no NFC'));
      expect(NfcState.off.problem, contains('switched off'));
      expect(NfcState.on.problem, isNull);
    });

    for (final nfc in [NfcState.none, NfcState.off]) {
      testWidgets('Go-registered venue, NFC ${nfc.name}: two locked, the terminal ${nfc == NfcState.none ? 'disabled' : 'allowed with a warning'}', (tester) async {
        _phone(tester);
        tester.view.physicalSize = const Size(390 * 2, 1100 * 2);
        final chosen = <DeviceMode>[];
        final key = GlobalKey();
        await tester.pumpWidget(RepaintBoundary(
          key: key,
          child: MaterialApp(
            theme: _theme(Brightness.dark, dir != null),
            home: DeviceUsePicker(
              venue: 'Jony Rony Store',
              locked: const {DeviceMode.kitchen, DeviceMode.display},
              nfc: nfc,
              onOpenNfc: () {},
              onUse: (u) async {
                chosen.add(u.mode!);
                return null;
              },
            ),
          ),
        ));
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeException(), isNull);
        // Shown, with the lock's note, and not chosen when tapped.
        expect(find.text('Needs a till plan'), findsNWidgets(2));
        await tester.tap(find.byKey(const ValueKey('mode-kitchen')), warnIfMissed: false);
        await tester.tap(find.byKey(const ValueKey('mode-display')), warnIfMissed: false);
        await _shot(tester, key, dir, 'modes_tap_plan_top');
        await tester.scrollUntilVisible(find.byKey(const ValueKey('mode-terminal')), 200);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const ValueKey('mode-terminal')), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 300));
        expect(chosen, isEmpty, reason: 'touching one only marks it');
        await tester.tap(find.byKey(const ValueKey('use-this')));
        await tester.pump(const Duration(milliseconds: 300));
        // No NFC: not chosen. NFC off: chosen, with the warning (owner, 2026-12-12).
        expect(chosen, [nfc == NfcState.none ? DeviceMode.epos : DeviceMode.terminal]);
        chosen.clear();
        expect(find.text(nfc.problem!), findsOneWidget);
        // NFC there but off: Android's settings are offered (Android only).
        if (nfc == NfcState.off) {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          expect(nfc.canOpenSettings, isTrue);
          debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
          expect(nfc.canOpenSettings, isFalse, reason: 'an iPhone has no NFC switch');
          debugDefaultTargetPlatformOverride = null;
        }
        await _shot(tester, key, dir, 'modes_tap_plan_nfc_${nfc.name}');
        // EPOS still works.
        await tester.scrollUntilVisible(find.byKey(const ValueKey('mode-epos')), -200);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const ValueKey('mode-epos')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Use as EPOS'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(chosen, [DeviceMode.epos]);
      });
    }

    testWidgets('a till-plan venue with NFC: every mode can be chosen', (tester) async {
      _phone(tester);
      tester.view.physicalSize = const Size(390 * 2, 1100 * 2);
      final chosen = <DeviceMode>[];
      await tester.pumpWidget(MaterialApp(
        home: DeviceUsePicker(
          venue: 'The Bridge',
          nfc: NfcState.on,
          onUse: (u) async {
            chosen.add(u.mode!);
            return null;
          },
        ),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Needs a till plan'), findsNothing);
      for (final m in DeviceMode.values) {
        await tester.ensureVisible(find.byKey(ValueKey('mode-${m.name}')));
        await tester.tap(find.byKey(ValueKey('mode-${m.name}')));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.byKey(const ValueKey('use-this')));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(chosen, DeviceMode.values);
    });

    test('the device will not take a locked mode', () async {
      final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_FakeApi(_today))]);
      addTearDown(box.dispose);
      box.read(tapProvider.notifier).debugLoad(_raw(), venue: _venue, clerk: _clerk);
      expect(box.read(lockedModesProvider), {DeviceMode.kitchen, DeviceMode.display});
      expect(await box.read(deviceModeProvider.notifier).choose(DeviceMode.kitchen), isFalse);
      expect(box.read(deviceModeProvider).mode, isNull);
      expect(await box.read(deviceModeProvider.notifier).switchTo(DeviceMode.display), contains('needs a till plan'));
      expect(await box.read(deviceModeProvider.notifier).choose(DeviceMode.terminal), isTrue);
    });
  });
}
