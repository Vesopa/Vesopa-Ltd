// A phone with notifications, for the tests: Firebase's side of it, the venue's
// answers, and what the device runs as.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseApp;
import 'package:firebase_core_platform_interface/test.dart' show setupFirebaseCoreMocks;
import 'package:firebase_messaging_platform_interface/firebase_messaging_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/go_push.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/modes/device_mode.dart';

/// The one phone: Firebase keeps the first it is given.
final phone = FakePhone();

class FakePhone extends FirebaseMessagingPlatform {
  /// What its settings say, and what the person answers when asked.
  var status = AuthorizationStatus.authorized;
  var answer = AuthorizationStatus.authorized;
  var asked = 0;
  var deleted = 0;

  /// As it leaves the shop, with Go just installed on [os].
  void fresh({String os = 'android', AuthorizationStatus status = AuthorizationStatus.authorized}) {
    setupFirebaseCoreMocks();
    FirebaseMessagingPlatform.instance = this;
    this.status = status;
    answer = AuthorizationStatus.authorized;
    asked = deleted = 0;
    GoPush.debugPhone = os;
  }

  void hears(String kind, {String title = '£4.05 in', String body = 'Card, Till 2'}) =>
      GoPush.heard(RemoteMessage(notification: RemoteNotification(title: title, body: body), data: {'kind': kind, 'id': 'x'}));

  @override
  FirebaseMessagingPlatform delegateFor({required FirebaseApp app}) => this;
  @override
  FirebaseMessagingPlatform setInitialValues({bool? isAutoInitEnabled}) => this;
  @override
  Future<RemoteMessage?> getInitialMessage() async => null;
  @override
  Stream<String> get onTokenRefresh => const Stream.empty();
  @override
  Future<String?> getAPNSToken() async => 'apns';
  @override
  Future<String?> getToken({String? vapidKey, String? serviceWorkerScriptPath}) async => 'fcm-1';
  @override
  Future<void> deleteToken() async => deleted++;
  @override
  Future<NotificationSettings> getNotificationSettings() async => _said(status);
  @override
  Future<NotificationSettings> requestPermission({
    bool alert = true,
    bool announcement = false,
    bool badge = true,
    bool carPlay = false,
    bool criticalAlert = false,
    bool provisional = false,
    bool sound = true,
    bool providesAppNotificationSettings = false,
  }) async {
    asked++;
    return _said(status = answer);
  }

  static NotificationSettings _said(AuthorizationStatus s) => NotificationSettings(
        authorizationStatus: s,
        alert: AppleNotificationSetting.enabled,
        announcement: AppleNotificationSetting.disabled,
        badge: AppleNotificationSetting.enabled,
        carPlay: AppleNotificationSetting.disabled,
        lockScreen: AppleNotificationSetting.enabled,
        notificationCenter: AppleNotificationSetting.enabled,
        showPreviews: AppleShowPreviewSetting.always,
        timeSensitive: AppleNotificationSetting.disabled,
        criticalAlert: AppleNotificationSetting.disabled,
        sound: AppleNotificationSetting.enabled,
        providesAppNotificationSettings: AppleNotificationSetting.disabled,
      );
}

class FakePushApi extends TapApi {
  FakePushApi() {
    token = 'venue-token';
  }

  /// Every POST /api/push/device, and every token taken off the list.
  final devices = <Map<String, Object?>>[];
  final removed = <String>[];

  /// What the server says instead of yes.
  TapApiError? refuses;

  /// An older server, which does not say what mode it uses.
  var older = false;

  /// The answer is still on its way.
  Completer<void>? slow;

  @override
  Future<Map<String, dynamic>> pushDevice(String fcmToken, String platform, {String? version, String? device, String? mode, Map<String, bool>? prefs}) async {
    if (refuses != null) throw refuses!;
    devices.add({'token': fcmToken, 'platform': platform, 'version': version, 'device': device, 'mode': mode, 'prefs': prefs});
    await slow?.future;
    return {'ok': true, 'ready': true, if (!older) 'mode': mode ?? 'epos'};
  }

  @override
  Future<void> pushDeviceRemove(String fcmToken) async {
    if (refuses != null) throw refuses!;
    removed.add(fcmToken);
  }
}

class FakeTap extends TapSession {
  FakeTap(this.first);
  final TapState first;
  @override
  TapState build() => first;
  @override
  String get deviceId => 'device-1';
  void go(Phase phase) => state = TapState(phase: phase, venue: state.venue);
  void moveTo(String office) => state = TapState(phase: Phase.locked, venue: Venue(name: 'The other one', office: office, mode: VenueMode.connected));
}

class FakeMode extends DeviceModeController {
  FakeMode(this.first);
  final DeviceMode? first;
  @override
  DeviceModeState build() => DeviceModeState(mode: first, loaded: first != null);
  void be(DeviceMode mode) => state = DeviceModeState(mode: mode, loaded: true);
}

/// A device signed in to a venue, running as [mode] (null: not known yet).
ProviderContainer signedInAs(DeviceMode? mode, {required TapApi api, Phase phase = Phase.locked, VenueMode venue = VenueMode.connected, bool demo = false}) => ProviderContainer(overrides: [
      apiProvider.overrideWithValue(api),
      tapProvider.overrideWith(() => FakeTap(TapState(phase: phase, demo: demo, venue: Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: venue)))),
      deviceModeProvider.overrideWith(() => FakeMode(mode)),
    ]);
