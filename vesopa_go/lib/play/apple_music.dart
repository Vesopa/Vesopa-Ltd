// Vesopa Play: Apple Music inside Go on iPhone and iPad (owner, 2026-12-19),
// through Apple's MusicKit (GoAppleMusic in ios/Runner/AppDelegate.swift).
// Apple's sign-in sheet shows Vesopa Go's icon; music plays in Go itself with
// iOS's own lock screen, Control Centre and AirPlay controls.
//
// The server signs the developer token; the Music User Token Apple gives back
// is stored for the venue (POST /till/play/apple/token), so search uses the
// venue's account (GET /till/play/apple/search).
//
// Android has no working Apple SDK: it opens Apple's web player instead.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AppleMusicState {
  const AppleMusicState({this.playing = false, this.title, this.subtitle, this.image, this.link, this.time = 0, this.duration = 0});
  final bool playing;
  final String? title;
  final String? subtitle;
  final String? image;
  final String? link;
  final double time;
  final double duration;

  factory AppleMusicState.from(Map<Object?, Object?> m) => AppleMusicState(
        playing: m['playing'] == true,
        title: m['title'] as String?,
        subtitle: m['subtitle'] as String?,
        image: m['image'] as String?,
        link: (m['link'] as String?)?.isEmpty == true ? null : m['link'] as String?,
        time: (m['time'] as num?)?.toDouble() ?? 0,
        duration: (m['duration'] as num?)?.toDouble() ?? 0,
      );
}

class AppleMusicOnDevice {
  AppleMusicOnDevice._();
  static const _ch = MethodChannel('com.vesopa.go/applemusic');

  /// Apple's MusicKit runs in the app on iPhone and iPad only.
  static bool get native => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Apple's sign-in; returns status ('authorized', 'denied', …), the Music
  /// User Token when Apple gives one, and whether the account can play.
  static Future<Map<String, Object?>> authorize(String developerToken) async {
    final r = await _ch.invokeMapMethod<String, Object?>('authorize', {'developerToken': developerToken});
    return r ?? const {};
  }

  /// type: songs | albums | playlists (Apple's catalog ids).
  static Future<void> play(String type, String id) => _ch.invokeMethod('play', {'type': type, 'id': id});
  static Future<void> pause() => _ch.invokeMethod('pause');
  static Future<void> resume() => _ch.invokeMethod('resume');
  static Future<void> next() => _ch.invokeMethod('next');
  static Future<void> previous() => _ch.invokeMethod('previous');
  static Future<void> seek(double seconds) => _ch.invokeMethod('seek', {'seconds': seconds});

  static Future<AppleMusicState> state() async {
    try {
      final m = await _ch.invokeMapMethod<Object?, Object?>('state');
      return m == null ? const AppleMusicState() : AppleMusicState.from(m);
    } catch (_) {
      return const AppleMusicState();
    }
  }
}
