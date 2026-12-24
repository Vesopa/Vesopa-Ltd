// What the Vesopa Play page shows besides the player: the accounts, the covers
// of each service, the Echos and their screens. Kept in memory for as long as
// Go is open, so the page is there at once and what has changed comes in
// quietly (owner, 2026-12-23). Nothing of it is written to the device.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/api.dart';
import '../data/session.dart';
import 'apple_music.dart';
import 'play_state.dart';
import 'play_trouble.dart';
import 'spotify_home.dart';

List<Map<String, dynamic>> _maps(Object? v) => [for (final x in v is List ? v : const []) if (x is Map) Map<String, dynamic>.from(x)];

/// The venue's Apple Music: what Apple has a list of. Its songs, albums and
/// playlists come through the back office; what was played last, and the songs
/// in its own playlist Favourite Songs, from MusicKit on this iPhone or iPad.
class AppleHome {
  const AppleHome({this.recent = const [], this.playlists = const [], this.favourites = const [], this.favouritesList});
  final List<Map<String, dynamic>> recent, playlists, favourites;

  /// The playlist the favourites are in: one is played from its place there.
  final Map<String, dynamic>? favouritesList;
}

class PlayHome {
  const PlayHome({this.service = 'spotify', this.status, this.error, this.alexa, this.alexaAsked = false, this.spotify, this.apple});

  /// 'spotify' or 'apple', remembered.
  final String service;

  /// GET /till/play/status; null until it has answered once.
  final Map<String, dynamic>? status;
  final String? error;

  /// GET /till/play/alexa: the Echos and what each screen shows; an older back
  /// office has none.
  final Map<String, dynamic>? alexa;
  final bool alexaAsked;

  /// Null until read; the part for a service that is not connected stays null.
  final SpotifyHome? spotify;
  final AppleHome? apple;

  bool has(String who, String what) => (status?[who] as Map?)?[what] == true;
  Map<String, dynamic> get spotifyAccount => Map<String, dynamic>.from((status?['spotify'] as Map?) ?? const {});

  /// Apple Music with a library to choose from: only inside Go (MusicKit).
  bool get appleOn => AppleMusicOnDevice.native && has('configured', 'apple') && has('apple', 'connected');

  PlayHome copyWith({String? service, Map<String, dynamic>? status, ValueGetter<String?>? error, Map<String, dynamic>? alexa, bool? alexaAsked, ValueGetter<SpotifyHome?>? spotify, ValueGetter<AppleHome?>? apple}) => PlayHome(
        service: service ?? this.service,
        status: status ?? this.status,
        error: error == null ? this.error : error(),
        alexa: alexa ?? this.alexa,
        alexaAsked: alexaAsked ?? this.alexaAsked,
        spotify: spotify == null ? this.spotify : spotify(),
        apple: apple == null ? this.apple : apple(),
      );
}

class PlayHomeNotifier extends Notifier<PlayHome> {
  TapApi get _api => ref.read(apiProvider);
  PlayNowNotifier get _now => ref.read(playNowProvider.notifier);

  @override
  PlayHome build() {
    // Another venue: nothing of the last one stays.
    ref.watch(tapProvider.select((s) => s.venue?.office));
    unawaited(_remembered());
    return const PlayHome();
  }

  Future<void> _remembered() async {
    final p = await SharedPreferences.getInstance();
    var service = p.getString('play.service') ?? 'spotify';
    // Before the one page, a device came back to the part it was left on.
    final part = p.getString('play.section');
    if (part != null) {
      if (part == 'apple' || part == 'spotify') {
        service = part;
        await p.setString('play.service', part);
      }
      await p.remove('play.section');
    }
    if (!ref.mounted || service == state.service) return;
    state = state.copyWith(service: service);
    unawaited(_covers());
  }

  void pick(String service) {
    if (service == state.service) return;
    state = state.copyWith(service: service);
    SharedPreferences.getInstance().then((p) => p.setString('play.service', service));
    unawaited(_covers());
  }

  /// Spotify said no to the account: told by the back office's status, or by
  /// the player's own answer from one that does not say.
  bool get refused => spotifyRefused(state.status) || state.has('spotify', 'connected') && ref.read(playNowProvider).refused;
  bool get spotifyOn => state.has('spotify', 'connected') && !refused;

  /// Everything, read again. What is there stays until the new one is.
  Future<void> load() async {
    unawaited(loadAlexa());
    try {
      final s = await _api.getJson('/till/play/status');
      if (!ref.mounted) return;
      state = state.copyWith(status: s, error: () => null);
      if (state.has('spotify', 'connected')) await _now.refresh();
      if (ref.mounted) await _covers();
    } on TapApiError catch (e) {
      if (ref.mounted) state = state.copyWith(error: () => e.message);
    }
  }

  /// The Echos and their screens.
  Future<void> loadAlexa() async {
    try {
      final a = await _api.getJson('/till/play/alexa');
      if (ref.mounted) state = state.copyWith(alexa: a);
    } catch (_) {
      // Asked again on the next change, or when the page is pulled down.
    }
    if (ref.mounted && !state.alexaAsked) state = state.copyWith(alexaAsked: true);
  }

  /// The covers of the service in use.
  Future<void> _covers() async {
    if (state.service == 'apple') {
      if (state.appleOn) await _apple();
    } else if (spotifyOn) {
      await _spotify();
    }
  }

  Future<void> covers() => _covers();

  static List<Map<String, dynamic>> _once(List<Map<String, dynamic>> songs) {
    final seen = <Object?>{};
    return [for (final s in songs) if (seen.add(s['uri'])) s];
  }

  Future<void> _spotify() async {
    SpotifyHome? h;
    try {
      h = SpotifyHome.from(await _api.getJson('/till/play/spotify/home'));
    } on TapApiError catch (e) {
      if (e.status == 404) h = await _spotifyInParts(); // an older back office
    }
    if (h == null || !ref.mounted) return;
    // A part Spotify did not answer keeps what it had.
    final had = state.spotify ?? const SpotifyHome();
    final failed = h.failed;
    state = state.copyWith(
      spotify: () => SpotifyHome(
        recent: failed.contains('recent') ? had.recent : _once(h!.recent),
        playlists: failed.contains('playlists') ? had.playlists : h!.playlists,
        liked: failed.contains('liked') ? had.liked : h!.liked,
        likedTotal: failed.contains('liked') ? had.likedTotal : h!.likedTotal,
        failed: failed,
      ),
    );
  }

  Future<SpotifyHome> _spotifyInParts() async {
    final failed = <String>[];
    Future<Map<String, dynamic>> part(String name, String path) async {
      try {
        return await _api.getJson(path);
      } catch (_) {
        failed.add(name);
        return const {};
      }
    }

    final (recent, playlists, liked) = await (part('recent', '/till/play/spotify/recent'), part('playlists', '/till/play/spotify/playlists?limit=12'), part('liked', '/till/play/spotify/liked?limit=12')).wait;
    return SpotifyHome(
      recent: _maps(recent['items']).take(12).toList(),
      playlists: _maps(playlists['items']).take(12).toList(),
      liked: _maps(liked['items']).take(12).toList(),
      likedTotal: (liked['total'] as num?)?.toInt() ?? 0,
      failed: failed,
    );
  }

  Future<void> _apple() async {
    final had = state.apple;
    final (library, recent) = await (_api.getJson('/till/play/apple/library').then<Map<String, dynamic>?>((r) => r, onError: (_) => null), AppleMusicOnDevice.recent()).wait;
    if (!ref.mounted) return;
    final playlists = library == null ? had?.playlists ?? const <Map<String, dynamic>>[] : _maps(library['playlists']);
    // Apple keeps the songs a person marked as favourites in a playlist of its
    // own, by this name; it gives no other list of them.
    final list = playlists.where((p) => p['library_id'] != null && RegExp(r'^favou?rite songs$', caseSensitive: false).hasMatch('${p['name']}'.trim())).firstOrNull;
    state = state.copyWith(apple: () => AppleHome(recent: recent, playlists: playlists, favourites: list == null ? const [] : had?.favourites ?? const [], favouritesList: list));
    if (list == null) return;
    try {
      final songs = await AppleMusicOnDevice.tracks(list);
      if (ref.mounted) state = state.copyWith(apple: () => AppleHome(recent: recent, playlists: playlists, favourites: songs.take(12).toList(), favouritesList: list));
    } catch (_) {
      // Not allowed on this device yet: the playlist is still there to play.
    }
  }

  /// Another account, or none: its covers go at once.
  void forget(String service) {
    if (service == 'apple') {
      state = state.copyWith(apple: () => null);
    } else {
      _now.forget();
      state = state.copyWith(spotify: () => null);
    }
  }
}

final playHomeProvider = NotifierProvider<PlayHomeNotifier, PlayHome>(PlayHomeNotifier.new);
