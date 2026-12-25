// The notification switches in Settings (lib/ui/notification_settings.dart): the
// ones of what this device runs as, a kitchen's question asked by its switch,
// what is said when the phone blocks them, and Welsh for every word.
//
// Also renders them to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/notification_settings_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:firebase_messaging/firebase_messaging.dart' show AuthorizationStatus;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/go_live.dart';
import 'package:vesopa_go/data/go_notify.dart';
import 'package:vesopa_go/data/go_push.dart';
import 'package:vesopa_go/data/session.dart' show Phase;
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/modes/device_mode.dart';
import 'package:vesopa_go/modes/mode_settings.dart';
import 'package:vesopa_go/play/cast.dart';
import 'package:vesopa_go/ui/go_frame.dart' show goNavigator;
import 'package:vesopa_go/ui/notification_settings.dart';
import 'package:vesopa_go/ui/push_notices.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/tv.dart';

import 'fake_push.dart';

const _tv = CastTv(id: 'ab', name: 'Counter TV', host: '192.168.1.40', port: 8009);
const _eposNames = ['Sales', 'Refunds and voids', 'New orders', 'Till or Vesopa Reader offline', 'Day\'s takings'];

Future<void> _fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  for (final (family, files) in [('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']), ('MaterialIcons', ['MaterialIcons-Regular.otf'])]) {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File('$root/bin/cache/artifacts/material_fonts/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await loader.load();
  }
}

void main() {
  final dir = Platform.environment['SHOTS'];
  final picture = GlobalKey();
  late FakePushApi api;

  setUpAll(() async {
    if (dir != null) await _fonts();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GoNotify.load();
    api = FakePushApi();
    phone.fresh();
  });
  tearDown(() {
    GoPush.debugPhone = null;
    VesopaCast.debugOn(null, null);
    GoDevice.debugTv = false;
  });

  /// Settings as a phone shows it: a card with the rows, under its summary.
  Future<void> open(WidgetTester tester, DeviceMode? mode, {bool demo = false, double width = 390}) async {
    tester.view.physicalSize = Size(width * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final box = signedInAs(mode, api: api, demo: demo);
    addTearDown(box.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      key: UniqueKey(),
      container: box,
      child: RepaintBoundary(
        key: picture,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tp.theme(Brightness.light, font: dir == null ? null : 'Roboto'),
          navigatorKey: goNavigator,
          builder: (_, child) => GoNotices(child: child!),
          home: Scaffold(
            body: ListView(padding: const EdgeInsets.all(16), children: [
              Consumer(builder: (_, ref, _) => Text('Notifications · ${notificationSummary(ref)}', key: const ValueKey('summary'))),
              const SizedBox(height: 8),
              const Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: NotificationRows()),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> shot(WidgetTester tester, String name) async {
    if (dir == null) return;
    await tester.runAsync(() async {
      final image = await (picture.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(dir).createSync(recursive: true);
      File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  List<String> switches(WidgetTester tester) => [for (final s in tester.widgetList<SwitchListTile>(find.byType(SwitchListTile))) (s.title! as Text).data!];
  SwitchListTile row(WidgetTester tester, String kind) => tester.widget(find.byKey(ValueKey('notify-$kind')));
  String summary(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('summary'))).data!.split(' · ').last;

  testWidgets('EPOS: its five, on, and where kitchen orders come', (tester) async {
    await open(tester, DeviceMode.epos);
    expect(tester.takeException(), isNull);
    expect(switches(tester), _eposNames);
    expect([for (final k in GoNotify.byMode[DeviceMode.epos]!) row(tester, k).value], everyElement(isTrue));
    expect(find.text('Kitchen orders'), findsOneWidget);
    expect(find.textContaining('only to a device running as Vesopa Kitchen'), findsOneWidget);
    expect(summary(tester), 'EPOS: 5 on');
    await shot(tester, 'notify_epos');
    await tester.tap(find.text('Sales'));
    await tester.pumpAndSettle();
    expect([row(tester, 'sales').value, summary(tester), GoNotify.on('sales')], [false, 'EPOS: 4 on', false]);
    expect(phone.asked, 0, reason: 'the phone allows them already');
    expect((api.devices.last['prefs']! as Map)['sales'], isFalse);
    // Each is as big as a thumb.
    for (final k in GoNotify.byMode[DeviceMode.epos]!) {
      expect(tester.getSize(find.byKey(ValueKey('notify-$k'))).height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('the TV\'s switch only while this device has a TV on', (tester) async {
    await open(tester, DeviceMode.epos);
    expect(find.byKey(const ValueKey('notify-tv')), findsNothing);
    VesopaCast.debugOn(_tv, 'customer');
    await tester.pumpAndSettle();
    expect(switches(tester).last, 'On the TV');
    expect(summary(tester), 'EPOS: 5 on', reason: 'the EPOS\'s own five');
    await tester.tap(find.byKey(const ValueKey('notify-tv')));
    await tester.pumpAndSettle();
    expect(row(tester, 'tv').value, isFalse);
    VesopaCast.debugOn(null, null);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notify-tv')), findsNothing);
  });

  testWidgets('Kitchen: off until its switch, which asks the phone once and tells the server', (tester) async {
    phone.fresh(status: AuthorizationStatus.notDetermined);
    await open(tester, DeviceMode.kitchen);
    expect(switches(tester), ['Kitchen orders']);
    expect([row(tester, 'kitchen').value, summary(tester), phone.asked], [false, 'Kitchen orders: off', 0]);
    expect(api.devices, isEmpty, reason: 'nobody was asked, and no clerk signs on here');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect([phone.asked, row(tester, 'kitchen').value, summary(tester)], [1, true, 'Kitchen orders: on']);
    expect(api.devices, hasLength(1));
    expect(api.devices.single['mode'], 'kitchen');
    expect((api.devices.single['prefs']! as Map)['kitchen'], isTrue);
    await shot(tester, 'notify_kitchen');
  });

  testWidgets('Kitchen, and the person says no: it stays off, and the way to the phone\'s settings shows', (tester) async {
    phone.fresh(status: AuthorizationStatus.notDetermined);
    phone.answer = AuthorizationStatus.denied;
    await open(tester, DeviceMode.kitchen);
    expect(find.byKey(const ValueKey('notify-blocked')), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect([phone.asked, GoNotify.on('kitchen'), row(tester, 'kitchen').value, api.devices.length], [1, false, false, 0]);
    expect(find.text('Notifications are off in this device\'s own settings'), findsOneWidget);
    expect(summary(tester), 'Off in this device\'s own settings');
    expect(row(tester, 'kitchen').onChanged, isNull, reason: 'only the phone\'s settings can change it now');
    await shot(tester, 'notify_blocked');
    // The button opens them; allowed there, the switch works when Go is back.
    final asked = <String>[];
    const settings = MethodChannel('flutter.baseflow.com/permissions/methods');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(settings, (c) async {
      asked.add(c.method);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(settings, null));
    await tester.tap(find.widgetWithText(TextButton, 'Settings'));
    await tester.pumpAndSettle();
    expect(asked, ['openAppSettings']);
    phone.status = AuthorizationStatus.authorized;
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notify-blocked')), findsNothing);
    expect(row(tester, 'kitchen').onChanged, isNotNull);
  });

  testWidgets('blocked, on a small phone with big letters: the words keep their width beside the button', (tester) async {
    phone.fresh(status: AuthorizationStatus.denied);
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, DeviceMode.kitchen, width: 320);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('Notifications are off in this device\'s own settings')).width, greaterThan(150));
    await tester.ensureVisible(find.widgetWithText(TextButton, 'Settings'));
    expect(tester.getSize(find.widgetWithText(TextButton, 'Settings')).height, greaterThanOrEqualTo(48));
  });

  testWidgets('a screen that faces the customer has one line, and is never asked', (tester) async {
    for (final (mode, says) in [(DeviceMode.display, 'None on a customer display'), (DeviceMode.terminal, 'None on a card terminal')]) {
      phone.fresh(status: AuthorizationStatus.denied);
      await open(tester, mode);
      expect(switches(tester), isEmpty);
      expect(find.text('No notifications here: this screen faces the customer.'), findsOneWidget);
      expect(find.byKey(const ValueKey('notify-blocked')), findsNothing, reason: 'there is nothing to allow');
      expect(summary(tester), says);
    }
  });

  testWidgets('a TV and the demo get none; a mode not chosen yet says so', (tester) async {
    await open(tester, DeviceMode.epos, demo: true);
    expect([switches(tester), summary(tester)], [isEmpty, 'None in the demo']);
    await open(tester, null);
    expect([switches(tester), summary(tester)], [isEmpty, '']);
    GoDevice.debugTv = true;
    await open(tester, DeviceMode.kitchen);
    expect([switches(tester), summary(tester)], [isEmpty, 'None on a TV']);
  });

  testWidgets('a build or a device with no notifications says so, on the way in too', (tester) async {
    GoPush.debugPhone = null;
    for (final mode in [DeviceMode.epos, DeviceMode.kitchen]) {
      await open(tester, mode);
      expect(find.text('Notifications are not available on this device.'), findsOneWidget);
      expect(summary(tester), 'Not available on this device');
    }
    await open(tester, DeviceMode.display);
    expect(summary(tester), 'None on a customer display');
  });

  testWidgets('an iPad before iOS 17.2 has no box to keep, and is not asked to', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final was = GoLive.instance;
    GoLive.instance = GoLive(ios: true);
    addTearDown(() => GoLive.instance = was);
    const channel = MethodChannel('com.vesopa.go/live');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    phone.fresh(os: 'ios');
    await open(tester, DeviceMode.kitchen);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(row(tester, 'kitchen').value, isTrue);
    expect(find.textContaining('Lock Screen box'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPhone and iPad: leave Go open, where there is a box to keep', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    const advice = 'Leave Vesopa Go open in the background';
    phone.fresh(os: 'ios');
    await open(tester, DeviceMode.kitchen);
    expect(find.textContaining(advice), findsOneWidget);
    await shot(tester, 'notify_kitchen_ios');
    await open(tester, DeviceMode.epos);
    expect(find.textContaining(advice), findsNothing);
    VesopaCast.debugOn(_tv, 'kitchen');
    await tester.pumpAndSettle();
    expect(find.textContaining(advice), findsOneWidget);
    await shot(tester, 'notify_epos_tv_ios');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a remote reaches the switches and turns them', (tester) async {
    await open(tester, DeviceMode.epos);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(GoNotify.on('refunds'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect([GoNotify.on('sales'), GoNotify.on('refunds')], [false, false]);
  });

  testWidgets('in the sheet behind the manager\'s PIN, on a kitchen and not on a TV', (tester) async {
    for (final tv in [false, true]) {
      GoDevice.debugTv = tv;
      final box = signedInAs(DeviceMode.kitchen, api: api, phase: Phase.locked);
      addTearDown(box.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        key: UniqueKey(),
        container: box,
        child: MaterialApp(home: Consumer(builder: (c, ref, _) => Scaffold(body: TextButton(onPressed: () => showModeSettings(c, ref, unlocked: true), child: const Text('open'))))),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notify-kitchen')), tv ? findsNothing : findsOneWidget);
      expect(find.text('Notifications'), tv ? findsNothing : findsOneWidget);
    }
  });

  testWidgets('that sheet says what the device is for in Welsh', (tester) async {
    await tester.runAsync(Lang.load);
    await tester.runAsync(() => Lang.setMine('cy'));
    final box = signedInAs(DeviceMode.display, api: api, phase: Phase.locked);
    addTearDown(box.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(home: Consumer(builder: (c, ref, _) => Scaffold(body: TextButton(onPressed: () => showModeSettings(c, ref, unlocked: true), child: const Text('open'))))),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Yn rhedeg fel Dangosydd cwsmer', skipOffstage: false), findsOneWidget);
    await tester.runAsync(() => Lang.setMine(null));
  });

  test('every word has its Welsh', () {
    final cy = jsonDecode(File('assets/translations/cy.json').readAsStringSync()) as Map;
    final source = File('lib/ui/notification_settings.dart').readAsStringSync();
    final words = {for (final m in RegExp(r"tr\('((?:[^'\\]|\\.)*)'").allMatches(source)) m[1]!.replaceAll(r"\'", "'")};
    expect(words.length, greaterThan(25));
    expect([for (final w in words) if (cy[w] == null) w], isEmpty);
  });
}
