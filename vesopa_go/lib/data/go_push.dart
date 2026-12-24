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
/// is the one people say no to.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:shared_preferences/shared_preferences.dart';

import '../play/cast.dart' show VesopaCast;
import 'api.dart';
import 'go_live.dart';
import 'live_cast.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Go is closed or behind something else, and the server has news of a TV this
/// phone put a screen on (live_cast.dart). Firebase runs this by itself, in an
/// isolate that has none of the app's state: it reads the language and draws the
/// notification, and nothing more. Every other message is Android's to show.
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
  await cast.tell();
}

/// One notification, as the screens need it: no Firebase types past this file.
@immutable
class GoNotice {
  const GoNotice({required this.title, required this.body, required this.kind, required this.url});

  final String title;
  final String body;

  /// sales, refunds, offline, orders or daily (bo_push.js KINDS).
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

  /// The venue token and FCM token last sent, so a clerk signing on again
  /// does not send the same thing every time.
  static String? _sent;

  static void Function(GoNotice notice)? _onForeground;
  static void Function(GoNotice notice)? _onOpened;
  static GoNotice? _pendingOpen;

  /// Whether this build can have notifications at all.
  static bool get _platformOk => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Firebase, started at most once, quietly. False when this build has no
  /// Firebase settings or Firebase would not start: then Go carries on
  /// exactly as before.
  static Future<bool> start() => _starting ??= _start();

  static Future<bool> _start() async {
    if (!_platformOk) return false;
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
      FirebaseMessaging.onMessage.listen((msg) {
        final cast = LiveCast.from(msg.data, sent: msg.sentTime);
        if (cast == null) return _onForeground?.call(GoNotice.from(msg));
        // The live notification of a TV: changed in the tray, not said on the page.
        unawaited(cast.tell());
        VesopaCast.heard(cast);
      });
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

  /// Signed in to a venue: give the back office this phone's FCM token.
  /// With [ask], and only the first time, asks the person whether Go may
  /// notify them (Android 13 and later, and the iPhone). Safe to call again.
  static Future<void> signedIn(TapApi api, {bool ask = false}) async {
    _api = api;
    if (api.token == null || !await start()) return;
    try {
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

  /// Signing out of the venue: the back office stops sending to this phone.
  /// Best effort, and quick: the sign-out never waits long for it.
  static Future<void> signedOut(TapApi api) async {
    final t = _fcm;
    _sent = null;
    await GoLive.instance.signedOut();
    if (t == null || api.token == null || _starting == null) return;
    try {
      await api.pushDeviceRemove(t).timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  static bool _allowed(AuthorizationStatus s) =>
      s == AuthorizationStatus.authorized || s == AuthorizationStatus.provisional;

  static Future<String?> _token(FirebaseMessaging m) async {
    if (Platform.isIOS) {
      // FCM's token on an iPhone needs Apple's (APNs) first, which comes a
      // moment after the app registers; getToken fails until then.
      for (var i = 0; i < 10 && await m.getAPNSToken() == null; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (await m.getAPNSToken() == null) return null;
    }
    return m.getToken();
  }

  static Future<void> _register(String fcm) async {
    final api = _api;
    final venueToken = api?.token;
    if (api == null || venueToken == null) return;
    final key = '$venueToken|$fcm';
    if (_sent != key) {
      try {
        await api.pushDevice(fcm, Platform.isIOS ? 'ios' : 'android');
        _sent = key;
      } on TapApiError catch (e) {
        // An older server (404), or notifications not set up there yet: Go
        // works the same, and the next sign-on tries again.
        debugPrint(tr('go.push: the back office did not take this phone ({0} {1})', [e.status, e.message]));
        return;
      }
    }
    // The live boxes' tokens go under this FCM token (go_live.dart).
    unawaited(GoLive.instance.signedIn(api, fcm));
  }
}
