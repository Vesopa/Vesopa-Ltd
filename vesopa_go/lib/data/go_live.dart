/// The live boxes on the iPhone and iPad's Lock Screen: the venue's orders, and
/// a TV that is on (owner, 2026-12-24: "a live notification box proper and
/// big"). ios/VesopaLive draws them; the server starts, changes and ends them,
/// because they are looked at while Vesopa Go is closed.
///
/// Here only the tokens it needs for that: iOS gives this phone one to start
/// each kind of box, and one more for each box that runs. With them goes what
/// stands on the Lock Screen now, each time Go is opened: a server that lost
/// sight of a box starts no second one beside it. The phone's side of it is
/// ios/Runner/LiveBridge.swift, which also sends them by itself when iOS wakes
/// the app with no Flutter in it, from what `listen` leaves there.
///
/// Quiet from end to end: a phone before iOS 17.2, a build without the bridge
/// and an older server (404) simply have no boxes.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';

class GoLive {
  GoLive({MethodChannel? channel, bool? ios, this.waits = const [Duration(seconds: 2), Duration(seconds: 8)]})
      : _channel = channel ?? const MethodChannel('com.vesopa.go/live'),
        _ios = ios ?? (!kIsWeb && Platform.isIOS);

  static GoLive instance = GoLive();

  final MethodChannel _channel;
  final bool _ios;

  /// How long before each further try when Vesopa did not answer. A box whose
  /// token is lost would stand still on the Lock Screen.
  final List<Duration> waits;

  TapApi? _api;
  String? _fcm;

  /// This iPhone or iPad is known to have no boxes: it is before iOS 17.2.
  bool none = false;

  /// What the server has, by kind of token, under this venue and phone: the
  /// same thing is not sent twice.
  final _sent = <String, String>{};

  /// Signed in to a venue, and the back office has this phone's FCM token
  /// (go_push.dart): give it the tokens for the boxes too, now and whenever
  /// iOS changes them.
  Future<void> signedIn(TapApi api, String fcm) async {
    if (!_ios || api.token == null) return;
    _api = api;
    _fcm = fcm;
    try {
      _channel.setMethodCallHandler(_fromPhone);
      final now = await _channel.invokeMapMethod<String, Object?>('listen', {'api': api.base, 'venue': api.token, 'fcm': fcm});
      none = now == null;
      if (now == null) return;
      await _all(now);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  /// Signing out of the venue: its boxes go from the Lock Screen at once, and
  /// the phone forgets what it would send by itself. The back office drops the
  /// tokens with the FCM token (GoPush.signedOut).
  Future<void> signedOut() async {
    _api = null;
    _fcm = null;
    _sent.clear();
    if (!_ios) return;
    try {
      await _channel.invokeMethod<void>('stop').timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Future<void> _fromPhone(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map) return;
    if (call.method == 'start') await _start(args);
    if (call.method == 'activity') await _activity('${args['kind']}', args['update'] as String?, was: args['was'] as String?);
    if (call.method == 'boxes') await _all(args);
  }

  static const _kinds = ['orders', 'cast'];

  /// The start tokens and what stands on the Lock Screen: a box's token, null
  /// for none of that kind, and left out when its token has not come yet.
  Future<void> _all(Map<Object?, Object?> now) async {
    final boxes = <String, String?>{
      if (now['boxes'] case final Map<Object?, Object?> said)
        for (final kind in _kinds)
          if (said.containsKey(kind)) kind: said[kind] as String?,
    };
    await _start(now['start'], boxes: boxes);
    // An older server knows a box only by its own message.
    for (final box in boxes.entries) {
      if (box.value != null) await _activity(box.key, box.value);
    }
  }

  Future<void> _start(Object? tokens, {Map<String, String?> boxes = const {}}) async {
    final start = {
      if (tokens is Map)
        for (final kind in _kinds)
          if (tokens[kind] case final String token) kind: token,
    };
    if (start.isEmpty && boxes.isEmpty) return;
    // What stands is said every time: the server may have lost it since.
    if (boxes.isNotEmpty) _sent.remove('start');
    await _send('start', '$start', (api, fcm) => api.pushLive(fcm, 'ios', start: start.isEmpty ? null : start, boxes: boxes.isEmpty ? null : boxes));
  }

  /// The running box's own token, or null: the person swiped away the box that
  /// had the token [was].
  Future<void> _activity(String kind, String? update, {String? was}) =>
      _send(kind, '$update$was', (api, fcm) => api.pushLiveActivity(fcm, kind, update, was: was));

  Future<void> _send(String what, String value, Future<void> Function(TapApi api, String fcm) send) async {
    final api = _api;
    final fcm = _fcm;
    final venue = api?.token;
    if (api == null || fcm == null || venue == null) return;
    final key = '$venue|$fcm|$value';
    if (_sent[what] == key) return;
    _sent[what] = key;
    for (var i = 0;; i++) {
      try {
        await send(api, fcm);
        return;
      } on TapApiError catch (e) {
        // An older server has no live boxes: nothing more to say to it.
        if (e.status == 404) return;
        final again = (e.status == 0 || e.status >= 500) && i < waits.length;
        if (!again) {
          // Not taken: the next sign-on tries again.
          if (_sent[what] == key) _sent.remove(what);
          return;
        }
        await Future<void>.delayed(waits[i]);
        // Signed out, or iOS has given a newer one meanwhile.
        if (_sent[what] != key) return;
      }
    }
  }
}
