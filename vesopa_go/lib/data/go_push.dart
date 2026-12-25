/// Notifications on the phone for the people who run the venue (owner,
/// 2026-12-11): every sale ("£4.05 in"), refunds and voids, tills gone
/// offline, new online and kiosk orders, and the day's takings. The same
/// messages the back office sends to a browser by Web Push
/// (vesopa_server/src/bo_push.js), here through Firebase Cloud Messaging.
///
/// Optional from end to end. Firebase starts only when the build carries its
/// settings: on Android the google-services.json the workflow fetches
/// (android/app/build.gradle.kts applies the Google Services plugin only when
/// the file is there), on iPhone the GO_FIREBASE_* defines go-ios.yml takes
/// from GoogleService-Info.plist. A build without them, a browser, a TV or the
/// demo simply has no notifications; nothing here may stop Go starting.
///
/// The person is asked once, when a clerk first signs on after Go is set up,
/// never on a cold start: a question before anyone knows what the app is for
/// is the one people say no to. A kitchen screen has no clerk signing on: it is
/// asked when its switch is turned on (lib/ui/notification_settings.dart).
///
/// What it is told follows what it runs as and its own switches (go_notify.dart):
/// both go to the server with the token, and again whenever they change.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/constants.dart' show goAppVersion;
import '../modes/device_mode.dart' show DeviceMode;
import '../play/cast.dart' show VesopaCast;
import 'api.dart';
import 'go_live.dart';
import 'go_notify.dart';
import 'live_cast.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Go is closed or behind something else, and the server has news of a TV this
/// phone put a screen on (live_cast.dart). Firebase runs this by itself, in an
/// isolate that has none of the app's state: it reads the language and the
/// switches and draws the notification, and nothing more. Every other message is
/// Android's to show.
@pragma('vm:entry-point')
Future<void> goBackgroundMessage(RemoteMessage message) async {
  final cast = LiveCast.from(message.data, sent: message.sentTime);
  if (cast == null) return;
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    // This isolate may have been here since before the language was changed.
    await (await SharedPreferences.getInstance()).reload();
  } catch (_) {}
  await Lang.load();
  await GoNotify.load();
  await cast.tell();
}

/// One notification, as the screens need it: no Firebase types past this file.
@immutable
class GoNotice {
  const GoNotice({required this.title, required this.body, required this.kind, required this.url});

  final String title;
  final String body;

  /// sales, refunds, offline, orders or daily (bo_push.js KINDS), or kitchen.
  final String kind;

  /// The back office's own page for it, e.g. /v2/bill-report.
  final String url;

  factory GoNotice.from(RemoteMessage m) => GoNotice(
        title: m.notification?.title ?? '${m.data['title'] ?? ''}',
        body: m.notification?.body ?? '${m.data['body'] ?? ''}',
        kind: '${m.data['kind'] ?? ''}',
        url: '${m.data['url'] ?? ''}',
      );
}

/// Whether this phone lets Go notify.
enum NotifyAccess {
  allowed,

  /// It has not been asked yet.
  notAsked,

  /// Switched off in the phone's own settings.
  blocked,

  /// This build or this device has no notifications at all.
  none,
}

class GoPush {
  GoPush._();

  // The iPhone app's Firebase settings, from GoogleService-Info.plist by
  // go-ios.yml. Public ids, not secrets: the same values sit in the plist of
  // any Firebase app. Android reads its own from google-services.json.
  static const _iosApiKey = String.fromEnvironment('GO_FIREBASE_IOS_API_KEY');
  static const _iosAppId = String.fromEnvironment('GO_FIREBASE_IOS_APP_ID');
  static const _senderId = String.fromEnvironment('GO_FIREBASE_SENDER_ID');
  static const _projectId = String.fromEnvironment('GO_FIREBASE_PROJECT_ID');

  static const _askedKey = 'go_push_asked';

  static Future<bool>? _starting;
  static TapApi? _api;
  static String? _fcm;

  /// This device's id at the back office, and what it runs as (null: not known
  /// yet, and the server keeps what it has).
  static String? _device;
  static DeviceMode? _mode;

  /// The venue token, the FCM token, the mode and the switches last sent, so a
  /// clerk signing on again does not send the same thing every time.
  static String? _sent;

  /// One at a time, so that of two quick changes the last is what stays.
  static Future<void>? _line;

  static void Function(GoNotice notice)? _onForeground;
  static void Function(GoNotice notice)? _onOpened;
  static GoNotice? _pendingOpen;

  static String? _pretend;

  /// A phone to be in tests, 'android' or 'ios', with nothing started yet.
  @visibleForTesting
  static set debugPhone(String? os) {
    _pretend = os;
    _starting = null;
    _api = null;
    _fcm = _sent = null;
    _line = null;
  }

  /// 'android' or 'ios', or null: this build can have no notifications at all.
  static String? get _phone => _pretend ?? (kIsWeb ? null : Platform.isAndroid ? 'android' : Platform.isIOS ? 'ios' : null);

  /// Firebase, started at most once, quietly. False when this build has no
  /// Firebase settings or Firebase would not start: then Go carries on
  /// exactly as before.
  static Future<bool> start() => _starting ??= _start();

  static Future<bool> _start() async {
    if (_phone == null) return false;
    try {
      if (Platform.isIOS) {
        if (_iosApiKey.isEmpty || _iosAppId.isEmpty || _senderId.isEmpty || _projectId.isEmpty) return false;
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: _iosApiKey,
            appId: _iosAppId,
            messagingSenderId: _senderId,
            projectId: _projectId,
            iosBundleId: 'com.vesopa.go',
          ),
        ).timeout(const Duration(seconds: 10));
      } else {
        // From google-services.json, through the Google Services plugin's
        // resources. Without the file this throws, and that is the answer.
        await Firebase.initializeApp().timeout(const Duration(seconds: 10));
      }
    } catch (e) {
      debugPrint(tr('go.push: no Firebase in this build ({0}); no notifications', [e]));
      return false;
    }
    try {
      final m = FirebaseMessaging.instance;
      // Go shows its own banner while it is open (lib/ui/push_notices.dart);
      // in the background the phone shows the notification itself.
      FirebaseMessaging.onMessage.listen(heard);
      FirebaseMessaging.onMessageOpenedApp.listen((msg) => _open(GoNotice.from(msg)));
      m.onTokenRefresh.listen((t) {
        _fcm = t;
        unawaited(_register(t));
      });
      // Go was closed and the notification opened it.
      final first = await m.getInitialMessage();
      if (first != null) _open(GoNotice.from(first));
    } catch (e) {
      debugPrint(tr('go.push: messaging did not start ({0})', [e]));
      return false;
    }
    return true;
  }

  /// A message while Go is open.
  @visibleForTesting
  static void heard(RemoteMessage msg) {
    final cast = LiveCast.from(msg.data, sent: msg.sentTime);
    if (cast == null) return _onForeground?.call(GoNotice.from(msg));
    // The live notification of a TV: changed in the tray, not said on the page.
    unawaited(cast.tell());
    VesopaCast.heard(cast);
  }

  /// The TV's live notification is kept right with Go closed too. Android
  /// phones and tablets whose Firebase started, and nothing else (main.dart).
  static void listenWhileClosed() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      FirebaseMessaging.onBackgroundMessage(goBackgroundMessage);
    } catch (e) {
      debugPrint(tr('go.push: messaging did not start ({0})', [e]));
    }
  }

  /// This phone's token, once it has signed up: a cast names it, so that the
  /// server knows which phone to tell about the TV.
  static String? get token => _fcm;

  /// What the screens do with a notice: [onForeground] while Go is open,
  /// [onOpened] when a notification was tapped (possibly before this was
  /// called, from a cold start).
  static void attach({required void Function(GoNotice) onForeground, required void Function(GoNotice) onOpened}) {
    _onForeground = onForeground;
    _onOpened = onOpened;
    final pending = _pendingOpen;
    _pendingOpen = null;
    if (pending != null) onOpened(pending);
  }

  static void _open(GoNotice n) {
    final opened = _onOpened;
    if (opened == null) {
      _pendingOpen = n;
    } else {
      opened(n);
    }
  }

  /// Signed in to a venue: give the back office this phone's FCM token, what
  /// the device runs as ([mode]) and its switches. With [ask], and only the
  /// first time, asks the person whether Go may notify them (Android 13 and
  /// later, and the iPhone). Safe to call again.
  static Future<void> signedIn(TapApi api, {bool ask = false, String? device, DeviceMode? mode}) async {
    _api = api;
    _device = device;
    _mode = mode;
    if (api.token == null || !await start()) return;
    try {
      await GoNotify.load();
      final m = FirebaseMessaging.instance;
      var settings = await m.getNotificationSettings();
      if (ask && !_allowed(settings.authorizationStatus)) {
        final prefs = await SharedPreferences.getInstance();
        // Once per install: Android stops showing the question after two
        // refusals anyway, and asking at every sign-on would only nag.
        if (prefs.getBool(_askedKey) != true) {
          await prefs.setBool(_askedKey, true);
          settings = await m.requestPermission();
        }
      }
      if (!_allowed(settings.authorizationStatus)) return;
      final t = await _token(m);
      if (t == null) return;
      _fcm = t;
      await _register(t);
    } catch (e) {
      debugPrint(tr('go.push: could not sign this phone up for notifications ({0})', [e]));
    }
  }

  /// Whether this phone lets Go notify, as its own settings have it now.
  static Future<NotifyAccess> access() async {
    if (!await start()) return NotifyAccess.none;
    try {
      final s = (await FirebaseMessaging.instance.getNotificationSettings()).authorizationStatus;
      if (_allowed(s)) return NotifyAccess.allowed;
      return s == AuthorizationStatus.notDetermined ? NotifyAccess.notAsked : NotifyAccess.blocked;
    } catch (_) {
      return NotifyAccess.none;
    }
  }

  /// A switch is being turned on: asks the person if the phone does not let Go
  /// notify yet, whether it was asked before or not. False when it still does
  /// not: only its own settings can change that.
  static Future<bool> allow() async {
    if (!await start()) return false;
    try {
      final m = FirebaseMessaging.instance;
      if (_allowed((await m.getNotificationSettings()).authorizationStatus)) return true;
      await (await SharedPreferences.getInstance()).setBool(_askedKey, true);
      return _allowed((await m.requestPermission()).authorizationStatus);
    } catch (e) {
      debugPrint(tr('go.push: could not sign this phone up for notifications ({0})', [e]));
      return false;
    }
  }

  /// Signing out of the venue: the back office stops sending to this phone.
  /// Best effort, and quick: the sign-out never waits long for it.
  static Future<void> signedOut(TapApi api) async {
    final t = _fcm;
    _sent = null;
    _api = null;
    await GoLive.instance.signedOut();
    if (t == null || api.token == null || _starting == null) return;
    try {
      await api.pushDeviceRemove(t).timeout(const Duration(seconds: 5));
    } catch (_) {
      // The back office signed this phone out first (401), or did not answer,
      // and would go on writing to it. The phone gives its token up instead.
      _fcm = null;
      try {
        await FirebaseMessaging.instance.deleteToken().timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
  }

  static bool _allowed(AuthorizationStatus s) =>
      s == AuthorizationStatus.authorized || s == AuthorizationStatus.provisional;

  static Future<String?> _token(FirebaseMessaging m) async {
    if (_phone == 'ios') {
      // FCM's token on an iPhone needs Apple's (APNs) first, which comes a
      // moment after the app registers; getToken fails until then.
      for (var i = 0; i < 10 && await m.getAPNSToken() == null; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (await m.getAPNSToken() == null) return null;
    }
    return m.getToken();
  }

  static Future<void> _register(String fcm) => _line = (_line ?? Future.value()).then((_) => _tell(fcm));

  static Future<void> _tell(String fcm) async {
    final api = _api;
    final venueToken = api?.token;
    if (api == null || venueToken == null) return;
    final prefs = GoNotify.choices.value;
    final key = '$venueToken|$fcm|$_device|${_mode?.name}|$prefs';
    if (_sent != key) {
      try {
        final said = await api.pushDevice(fcm, _phone ?? 'android', version: goAppVersion, device: _device, mode: _mode?.name, prefs: prefs);
        // An older server knows no modes and says none: it is told again next
        // time, as a newer one may answer by then.
        if (said['mode'] != null) _sent = key;
      } on TapApiError catch (e) {
        // An older server (404), or notifications not set up there yet: Go
        // works the same, and the next sign-on tries again.
        debugPrint(tr('go.push: the back office did not take this phone ({0} {1})', [e.status, e.message]));
        return;
      } catch (e) {
        debugPrint(tr('go.push: could not sign this phone up for notifications ({0})', [e]));
        return;
      }
    }
    // Signed out while it answered: this phone's boxes are gone, and stay gone.
    if (_api?.token != venueToken) return;
    // The live boxes' tokens go under this FCM token (go_live.dart).
    unawaited(GoLive.instance.signedIn(api, fcm));
  }
}
