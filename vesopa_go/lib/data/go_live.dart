/// The live boxes on the iPhone and iPad's Lock Screen: the venue's orders, and
/// a TV that is on (owner, 2026-12-24: "a live notification box proper and
/// big"). ios/VesopaLive draws them; the server starts, changes and ends them,
/// because they are looked at while Vesopa Go is closed.
///
/// Here only the tokens it needs for that: iOS gives this phone one to start
/// each kind of box, and one more for each box that runs. The phone's side of
/// it is ios/Runner/LiveBridge.swift, which also sends them by itself when iOS
/// wakes the app with no Flutter in it, from what `listen` leaves there.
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

  static final GoLive instance = GoLive();

  final MethodChannel _channel;
  final bool _ios;

  /// How long before each further try when Vesopa did not answer. A box whose
  /// token is lost would stand still on the Lock Screen.
  final List<Duration> waits;

  TapApi? _api;
  String? _fcm;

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
      if (now == null) return; // before iOS 17.2
      await _start(now['start']);
      for (final box in (now['running'] as List?) ?? const []) {
        if (box is Map) await _activity('${box['kind']}', box['update'] as String?);
      }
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
    if (call.method == 'activity') await _activity('${args['kind']}', args['update'] as String?);
  }

  Future<void> _start(Object? tokens) async {
    if (tokens is! Map || tokens.isEmpty) return;
    final start = {
      for (final kind in const ['orders', 'cast'])
        if (tokens[kind] case final String token) kind: token,
    };
    if (start.isEmpty) return;
    await _send('start', '$start', (api, fcm) => api.pushLive(fcm, 'ios', start: start));
  }

  /// The running box's own token, or null: the person swiped it away.
  Future<void> _activity(String kind, String? update) =>
      _send(kind, '$update', (api, fcm) => api.pushLiveActivity(fcm, kind, update));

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
