// Notifications while Go is open (lib/ui/push_notices.dart), and signing the
// phone up for them (lib/data/go_push.dart): only what this device is told as it
// runs now, asked of the EPOS's clerk alone, and a changed mode or switch goes
// to the server once.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_messaging/firebase_messaging.dart' show AuthorizationStatus;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/config/constants.dart' show goAppVersion;
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/go_live.dart';
import 'package:vesopa_go/data/go_notify.dart';
import 'package:vesopa_go/data/go_push.dart';
import 'package:vesopa_go/data/models.dart' show VenueMode;
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/modes/device_mode.dart';
import 'package:vesopa_go/ui/go_frame.dart' show goNavigator;
import 'package:vesopa_go/ui/push_notices.dart';

import 'fake_push.dart';

void main() {
  late FakePushApi api;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GoNotify.load();
    api = FakePushApi();
    phone.fresh();
  });
  tearDown(() => GoPush.debugPhone = null);

  Future<ProviderContainer> open(WidgetTester tester, DeviceMode? mode, {Phase phase = Phase.locked, VenueMode venue = VenueMode.connected}) async {
    final box = signedInAs(mode, api: api, phase: phase, venue: venue);
    addTearDown(box.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(
        navigatorKey: goNavigator,
        builder: (_, child) => GoNotices(child: child!),
        home: const Scaffold(body: Text('the screen')),
      ),
    ));
    await tester.pumpAndSettle();
    return box;
  }

  Future<bool> shows(WidgetTester tester, String kind) async {
    phone.hears(kind);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final there = find.textContaining('£4.05 in').evaluate().isNotEmpty;
    ScaffoldMessenger.of(tester.element(find.text('the screen'))).clearSnackBars();
    await tester.pumpAndSettle();
    return there;
  }

  testWidgets('a sale is said on the EPOS, and never in front of a customer or a cook', (tester) async {
    final box = await open(tester, null);
    expect(await shows(tester, 'sales'), isFalse, reason: 'not known yet what this device is');
    final mode = box.read(deviceModeProvider.notifier) as FakeMode;
    for (final (now, said) in [(DeviceMode.epos, true), (DeviceMode.kitchen, false), (DeviceMode.display, false), (DeviceMode.terminal, false)]) {
      mode.be(now);
      await tester.pumpAndSettle();
      for (final kind in ['sales', 'daily', 'a newer kind']) {
        expect(await shows(tester, kind), said, reason: '$kind, ${now.name}');
      }
    }
  });

  testWidgets('a switch that is off, and a kitchen order, say nothing on the page', (tester) async {
    await GoNotify.set('sales', false);
    await GoNotify.set('kitchen', true);
    final box = await open(tester, DeviceMode.epos);
    expect([await shows(tester, 'sales'), await shows(tester, 'refunds'), await shows(tester, 'kitchen')], [false, true, false]);
    (box.read(deviceModeProvider.notifier) as FakeMode).be(DeviceMode.kitchen);
    await tester.pumpAndSettle();
    expect(await shows(tester, 'kitchen'), isFalse, reason: 'the board fills the screen and chimes itself');
  });

  testWidgets('a venue with no tills is an EPOS', (tester) async {
    await open(tester, null, venue: VenueMode.standalone);
    expect(await shows(tester, 'sales'), isTrue);
    expect(api.devices.last['mode'], 'epos');
  });

  testWidgets('the server hears the mode and the switches with the token, and again only when one changes', (tester) async {
    final box = await open(tester, null);
    expect(api.devices.single, {
      'token': 'fcm-1',
      'platform': 'android',
      'version': goAppVersion,
      'device': 'device-1',
      'mode': null, // not known yet: the server keeps what it has
      'prefs': {'sales': true, 'refunds': true, 'orders': true, 'offline': true, 'daily': true, 'kitchen': false, 'tv': true},
    });
    final mode = box.read(deviceModeProvider.notifier) as FakeMode;
    mode.be(DeviceMode.kitchen);
    await tester.pumpAndSettle();
    expect(api.devices.map((d) => d['mode']), [null, 'kitchen']);
    await GoNotify.set('kitchen', true);
    await tester.pumpAndSettle();
    expect(api.devices, hasLength(3));
    expect((api.devices.last['prefs']! as Map)['kitchen'], isTrue);
    // A clerk signs on, and Go comes back to the screen: nothing new.
    (box.read(tapProvider.notifier) as FakeTap).go(Phase.ready);
    await tester.pumpAndSettle();
    await _away(tester);
    expect(api.devices, hasLength(3));
    // The server did not answer: it hears of it when Go comes back.
    api.refuses = const TapApiError(0, 'offline');
    await GoNotify.set('kitchen', false);
    await tester.pumpAndSettle();
    api.refuses = null;
    await _away(tester);
    expect(api.devices, hasLength(4));
    expect((api.devices.last['prefs']! as Map)['kitchen'], isFalse);
  });

  testWidgets('another venue chosen on the PIN pad: the phone signs up there at once', (tester) async {
    final box = await open(tester, DeviceMode.epos);
    expect(api.devices, hasLength(1));
    await GoPush.signedOut(api);
    api.token = 'the-other-venue';
    (box.read(tapProvider.notifier) as FakeTap).moveTo('other@venue.test');
    await tester.pumpAndSettle();
    expect(api.devices, hasLength(2));
  });

  testWidgets('an older server is told again when Go comes back: a newer one may answer by then', (tester) async {
    api.older = true;
    await open(tester, DeviceMode.kitchen);
    await _away(tester);
    expect(api.devices, hasLength(2));
    api.older = false;
    await _away(tester);
    await _away(tester);
    expect(api.devices, hasLength(3));
  });

  testWidgets('signed out while the server was still answering: no box is asked for after it', (tester) async {
    final asked = <String>[];
    const channel = MethodChannel('com.vesopa.go/live');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      asked.add(c.method);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final was = GoLive.instance;
    GoLive.instance = GoLive(ios: true);
    addTearDown(() => GoLive.instance = was);
    phone.fresh(os: 'ios');
    api.slow = Completer();
    await open(tester, DeviceMode.epos);
    expect(api.devices, hasLength(1));
    await GoPush.signedOut(api);
    api.slow!.complete();
    await tester.pumpAndSettle();
    expect(asked, ['stop']);
  });

  testWidgets('of two quick changes, the last is what the server keeps', (tester) async {
    await open(tester, DeviceMode.epos);
    await GoNotify.set('sales', false);
    await GoNotify.set('sales', true);
    await GoNotify.set('sales', false);
    await tester.pumpAndSettle();
    expect((api.devices.last['prefs']! as Map)['sales'], isFalse);
  });

  testWidgets('the question is the EPOS clerk\'s, once', (tester) async {
    phone.fresh(status: AuthorizationStatus.notDetermined);
    phone.answer = AuthorizationStatus.denied;
    final box = await open(tester, DeviceMode.epos);
    final tap = box.read(tapProvider.notifier) as FakeTap;
    expect(phone.asked, 0, reason: 'nobody has signed on');
    tap.go(Phase.ready);
    await tester.pumpAndSettle();
    expect(phone.asked, 1);
    tap.go(Phase.locked);
    await tester.pumpAndSettle();
    tap.go(Phase.ready);
    await tester.pumpAndSettle();
    expect(phone.asked, 1);
    expect(api.devices, isEmpty);
    // Allowed in the phone's own settings, and back in Go.
    phone.status = AuthorizationStatus.authorized;
    await _away(tester);
    expect(api.devices, hasLength(1));
  });

  testWidgets('a screen that faces the customer, and a kitchen, are never asked by themselves', (tester) async {
    for (final mode in [DeviceMode.kitchen, DeviceMode.display, DeviceMode.terminal]) {
      phone.fresh(status: AuthorizationStatus.notDetermined);
      final box = await open(tester, mode);
      (box.read(tapProvider.notifier) as FakeTap).go(Phase.ready);
      await tester.pumpAndSettle();
      expect(phone.asked, 0, reason: mode.name);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('signed out: the server drops the phone, or the phone drops its token', (tester) async {
    await open(tester, DeviceMode.epos);
    await GoPush.signedOut(api);
    expect([api.removed, phone.deleted], [['fcm-1'], 0]);
    expect(GoPush.token, 'fcm-1');

    phone.fresh();
    await GoPush.signedIn(api, mode: DeviceMode.epos);
    // Signed out from the back office first: its seat is gone, and so is its say.
    api.refuses = const TapApiError(401, 'This device was signed out');
    await GoPush.signedOut(api);
    expect([phone.deleted, GoPush.token], [1, null]);
  });
}

/// Away to another app, and back.
Future<void> _away(WidgetTester tester) async {
  for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
  await tester.pumpAndSettle();
}
