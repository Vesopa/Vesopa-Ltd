// Vesopa Play: Apple Music inside Go on iPhone and iPad (owner, 2026-12-19),
// through Apple's MusicKit (GoAppleMusic in ios/Runner/AppDelegate.swift).
// Apple's sign-in sheet shows Vesopa Go's icon; music plays in Go itself with
// iOS's own lock screen, Control Centre and AirPlay controls.
//
// The server signs the developer token; the Music User Token Apple gives back
// is stored for the venue (POST /till/play/apple/token), so search uses the
// venue's account (GET /till/play/apple/search).
//
// A row of the venue's library has two ids: [id], Apple's catalogue id when
// Apple has one, and library_id, its own in that library. A playlist somebody
// made (or Favorite Songs) has only the second, which the catalogue does not
// know, so both go to MusicKit's side (owner, 2026-12-23).
//
// Android has no working Apple SDK: it opens Apple's web player instead.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppleMusicState {
  const AppleMusicState({this.playing = false, this.title, this.subtitle, this.image, this.link, this.time = 0, this.duration = 0, this.shuffle = false, this.repeat = 'off'});
  final bool playing;
  final String? title;
  final String? subtitle;
  final String? image;
  final String? link;
  final double time;
  final double duration;
  final bool shuffle;

  /// 'off', 'context' (all of it) or 'track', as Spotify names them.
  final String repeat;

  factory AppleMusicState.from(Map<Object?, Object?> m) => AppleMusicState(
        playing: m['playing'] == true,
        title: m['title'] as String?,
        subtitle: m['subtitle'] as String?,
        image: m['image'] as String?,
        link: (m['link'] as String?)?.isEmpty == true ? null : m['link'] as String?,
        time: (m['time'] as num?)?.toDouble() ?? 0,
        duration: (m['duration'] as num?)?.toDouble() ?? 0,
        shuffle: m['shuffle'] == true,
        repeat: '${m['repeat'] ?? 'off'}',
      );

  AppleMusicState copyWith({bool? shuffle, String? repeat}) =>
      AppleMusicState(playing: playing, title: title, subtitle: subtitle, image: image, link: link, time: time, duration: duration, shuffle: shuffle ?? this.shuffle, repeat: repeat ?? this.repeat);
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

  static String _type(Map<String, dynamic> t) => '${t['type'] ?? 'songs'}'.replaceFirst('library-', '');

  /// The two ids of a row, as the iPhone and iPad side takes them.
  @visibleForTesting
  static Map<String, Object?> idsOf(Map<String, dynamic> t) => {'id': '${t['id']}', if (t['library_id'] != null) 'libraryId': '${t['library_id']}'};

  /// Plays a row: a song, an album or a playlist, from [startAt] on. [songs] is
  /// the list a song was tapped in, so the next ones follow it.
  static Future<void> play(Map<String, dynamic> t, {int startAt = 0, List<Map<String, dynamic>> songs = const []}) => _ch.invokeMethod('play', {
        'type': _type(t),
        ...idsOf(t),
        if (startAt > 0) 'startAt': startAt,
        if (songs.isNotEmpty) 'songs': [for (final s in songs) idsOf(s)],
      });

  /// The songs of a playlist or album in the library: name, artist, image.
  static Future<List<Map<String, dynamic>>> tracks(Map<String, dynamic> t) async {
    final r = await _ch.invokeListMethod<Object?>('tracks', {'type': _type(t), 'libraryId': '${t['library_id'] ?? t['id']}'});
    return [for (final x in r ?? const []) if (x is Map) Map<String, dynamic>.from(x)];
  }

  static Future<List<Map<String, dynamic>>> _list(String method) async {
    if (!native) return const [];
    try {
      final r = await _ch.invokeListMethod<Object?>(method);
      return [for (final x in r ?? const []) if (x is Map) Map<String, dynamic>.from(x)];
    } catch (_) {
      return const []; // Apple gives no such list: that part is left out
    }
  }

  /// The albums and playlists played last on this account, wherever.
  static Future<List<Map<String, dynamic>>> recent() => _list('recent');

  /// The songs that come after the one playing: name and artist.
  static Future<List<Map<String, dynamic>>> queue() => _list('queue');

  /// What plays, as last read by whichever part of the page asked.
  static final now = ValueNotifier<AppleMusicState>(const AppleMusicState());

  /// It can be opened to see its songs.
  static bool hasTracks(Map<String, dynamic> t) => t['library_id'] != null && _type(t) != 'songs';

  static Future<void> pause() => _ch.invokeMethod('pause');
  static Future<void> resume() => _ch.invokeMethod('resume');
  static Future<void> next() => _ch.invokeMethod('next');
  static Future<void> previous() => _ch.invokeMethod('previous');
  static Future<void> seek(double seconds) => _ch.invokeMethod('seek', {'seconds': seconds});
  static Future<void> shuffle(bool on) => _ch.invokeMethod('shuffle', {'on': on});
  static Future<void> repeat(String mode) => _ch.invokeMethod('repeat', {'mode': mode});

  /// Stops and empties what was queued: the account has been disconnected.
  static Future<void> stop() async {
    pending.value = null;
    now.value = const AppleMusicState();
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }

  /// What was just chosen, while Apple Music fetches and starts it (owner,
  /// 2026-12-20: "Apple Music loading time taking not showing any loading").
  static final pending = ValueNotifier<Map<String, dynamic>?>(null);

  /// The artwork of what was chosen, by title: used whenever MusicKit gives
  /// the playing song no web address for its poster.
  static final _art = <String, String>{};
  static String? artFor(String? title) => title == null ? null : _art[title.toLowerCase()];

  static const _lastKey = 'play.last.apple';

  /// What this device last played from Apple Music, for Play with nothing on.
  static Future<Map<String, dynamic>?> last() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(_lastKey);
      return v == null ? null : Map<String, dynamic>.from(jsonDecode(v) as Map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> forget() async => (await SharedPreferences.getInstance()).remove(_lastKey);

  /// Plays a search or library row ({type, id, library_id, name, image}),
  /// showing it as loading until Apple Music has started it.
  static Future<void> playItem(Map<String, dynamic> t, {int startAt = 0, List<Map<String, dynamic>> songs = const []}) async {
    for (final x in [t, ...songs]) {
      final name = x['name'] as String?;
      final image = x['image'] as String?;
      if (name != null && image != null && image.isNotEmpty) _art[name.toLowerCase()] = image;
    }
    pending.value = t;
    try {
      await play(t, startAt: startAt, songs: songs);
    } catch (_) {
      if (identical(pending.value, t)) pending.value = null;
      rethrow;
    }
    unawaited(SharedPreferences.getInstance().then((p) => p.setString(_lastKey, jsonEncode({for (final k in const ['type', 'id', 'library_id', 'name', 'image']) if (t[k] != null) k: '${t[k]}'}))));
    // Cleared by the player card once the state shows it playing; a fallback
    // in case it never does.
    Future<void>.delayed(const Duration(seconds: 20), () { if (identical(pending.value, t)) pending.value = null; });
  }

  static Future<AppleMusicState> state() async {
    try {
      final m = await _ch.invokeMapMethod<Object?, Object?>('state');
      return now.value = m == null ? const AppleMusicState() : AppleMusicState.from(m);
    } catch (_) {
      return const AppleMusicState();
    }
  }
}
