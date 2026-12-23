// Vesopa Play's live state for the whole app (owner, 2026-12-19): what is
// playing on the venue's Spotify, for the Play page and the now-playing
// pop-up shown over every page while music plays.
//
// The back office answers /till/play/...; this asks every few seconds while
// Spotify is connected, slows down when it is not, and moves the song
// position along between answers so the slider runs smoothly.
//
// Volume changes show at once and are sent a moment after the last tap, so
// quick taps on - and + feel instant instead of waiting for Spotify.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/session.dart';
import 'spotify_device.dart';

/// True while the Play page is open: the pop-up hides then.
final playPageOpen = ValueNotifier<bool>(false);

class PlayNow {
  const PlayNow({
    this.connected = false,
    this.enabled = true,
    this.playing = false,
    this.item,
    this.device,
    this.progressMs = 0,
    this.at,
    this.volume,
  });

  final bool connected;
  final bool enabled;
  final bool playing;
  final Map<String, dynamic>? item;
  final Map<String, dynamic>? device;
  final int progressMs;
  final DateTime? at; // when progressMs was true
  final int? volume;

  int get durationMs => (item?['duration_ms'] as num?)?.toInt() ?? 0;

  /// Where the song is now: the last answer plus the time since, while playing.
  int positionAt(DateTime now) {
    if (!playing || at == null) return progressMs;
    final p = progressMs + now.difference(at!).inMilliseconds;
    return durationMs > 0 ? p.clamp(0, durationMs) : p;
  }

  PlayNow copyWith({bool? playing, int? progressMs, DateTime? at, int? volume}) => PlayNow(
        connected: connected,
        enabled: enabled,
        playing: playing ?? this.playing,
        item: item,
        device: device,
        progressMs: progressMs ?? this.progressMs,
        at: at ?? this.at,
        volume: volume ?? this.volume,
      );
}

class PlayNowNotifier extends Notifier<PlayNow> {
  Timer? _timer;
  Timer? _volumeSend;
  bool _pageOpen = false;
  int _misses = 0;
  // A seek the person just made (owner, 2026-12-20: "scrollbar of Spotify
  // should settle as loaded, not showing the old location after the scrollbar
  // changed by user"): Spotify keeps reporting the old place for a moment, so
  // its answers are not believed until they reach the new place or 5 s pass.
  int? _seekTo;
  DateTime? _seekAt;

  TapApi get _api => ref.read(apiProvider);

  @override
  PlayNow build() {
    ref.onDispose(() {
      _timer?.cancel();
      _volumeSend?.cancel();
      playNudge.removeListener(_nudged);
    });
    // Another device, an Echo or the back office changed the music.
    playNudge.removeListener(_nudged);
    playNudge.addListener(_nudged);
    // Only once the device is signed in to a venue.
    final ready = ref.watch(tapProvider.select((s) => s.phase == Phase.ready && !s.demo));
    _timer?.cancel();
    if (ready) _schedule(const Duration(seconds: 2));
    return const PlayNow();
  }

  void _nudged() {
    if (playNudge.value.what == 'player' && state.connected) _schedule(const Duration(milliseconds: 400));
  }

  /// The Play page asks more often while it is open.
  set pageOpen(bool open) {
    _pageOpen = open;
    playPageOpen.value = open;
    if (open) refresh();
  }

  void _schedule(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, refresh);
  }

  Future<void> refresh() async {
    _timer?.cancel();
    try {
      final p = await _api.getJson('/till/play/spotify/player');
      _misses = 0;
      final device = p['device'] is Map ? Map<String, dynamic>.from(p['device'] as Map) : null;
      var progress = (p['progress_ms'] as num?)?.toInt() ?? 0;
      var progressAt = DateTime.now();
      if (_seekTo != null && _seekAt != null) {
        final since = DateTime.now().difference(_seekAt!);
        final expected = _seekTo! + (state.playing ? since.inMilliseconds : 0);
        if (since < const Duration(seconds: 5) && (progress - expected).abs() > 2500) {
          progress = _seekTo!;
          progressAt = _seekAt!;
        } else {
          _seekTo = null;
          _seekAt = null;
        }
      }
      state = PlayNow(
        connected: true,
        playing: p['playing'] == true,
        item: p['item'] is Map ? Map<String, dynamic>.from(p['item'] as Map) : null,
        device: device,
        progressMs: progress,
        at: progressAt,
        // A volume the person just set wins until it has been sent.
        volume: _volumeSend?.isActive == true ? state.volume : (device?['volume'] as num?)?.toInt(),
      );
      _schedule(Duration(seconds: _pageOpen ? 3 : (state.playing ? 6 : 15)));
    } on TapApiError catch (e) {
      // 409: no account connected; 403: switched off; 404: an older back office.
      _misses++;
      state = PlayNow(connected: e.status != 409 && e.status != 404 && e.status != 403 && state.connected, enabled: e.status != 403);
      _schedule(Duration(seconds: (_misses * 20).clamp(20, 120)));
    } catch (_) {
      _schedule(const Duration(seconds: 30));
    }
  }

  Future<void> _put(String action, [Map<String, Object?> body = const {}]) async {
    await _api.put('/till/play/spotify/$action', body);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await refresh();
  }

  Future<void> toggle() {
    final playing = state.playing;
    state = state.copyWith(playing: !playing, progressMs: state.positionAt(DateTime.now()), at: DateTime.now());
    if (playing) return _put('pause', {if (state.device != null) 'device_id': state.device!['id']});
    return _withSpeaker(() => _put('play', {if (state.device != null) 'device_id': state.device!['id']}));
  }

  /// Play needs a Spotify speaker that is on (owner, 2026-12-20: "why is it
  /// failing to play on my iPad"). With none active: the venue's favourite (or
  /// the first one on) takes over; with none on at all, Spotify's SDK wakes
  /// the Spotify app on this device and it plays here.
  Future<void> _withSpeaker(Future<void> Function() act, {String uri = ''}) async {
    try {
      await act();
      return;
    } on TapApiError catch (e) {
      if (e.status != 404) rethrow;
    }
    final d = await _api.getJson('/till/play/spotify/devices');
    final list = [for (final x in (d['devices'] as List?) ?? const []) if (x is Map && x['restricted'] != true) Map<String, dynamic>.from(x)];
    if (list.isNotEmpty) {
      final pick = list.firstWhere((x) => x['favourite'] == true, orElse: () => list.first);
      await _api.put('/till/play/spotify/transfer', {'device_id': pick['id'], 'play': uri.isEmpty});
      if (uri.isNotEmpty) await _api.put('/till/play/spotify/play', {'uri': uri, 'device_id': pick['id']});
    } else {
      final why = await SpotifyOnDevice.connect(uri: uri);
      if (why != null) throw TapApiError(409, why);
    }
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await refresh();
  }

  Future<void> next() => _put('next');
  Future<void> previous() => _put('previous');

  Future<void> seek(int ms) {
    _seekTo = ms;
    _seekAt = DateTime.now();
    state = state.copyWith(progressMs: ms, at: _seekAt);
    return _put('seek', {'position_ms': ms});
  }

  /// - and + on the now-playing card.
  void stepVolume(int by) => setVolume((state.volume ?? 50) + by);

  /// The number changes now, Spotify hears it 300 ms after the last change.
  void setVolume(int to) {
    final v = to.clamp(0, 100);
    state = state.copyWith(volume: v);
    _volumeSend?.cancel();
    _volumeSend = Timer(const Duration(milliseconds: 300), () async {
      try {
        await _api.put('/till/play/spotify/volume', {'volume': v});
      } catch (_) {}
    });
  }

  Future<void> transfer(String deviceId) => _put('transfer', {'device_id': deviceId});
  Future<void> play(String uri) => _withSpeaker(() => _put('play', {'uri': uri, if (state.device != null) 'device_id': state.device!['id']}), uri: uri);

  /// Spotify's SDK: this device's Spotify app plays (and shows as a speaker).
  Future<String?> playHere({String uri = ''}) async {
    final why = await SpotifyOnDevice.connect(uri: uri);
    if (why == null) {
      await Future<void>.delayed(const Duration(seconds: 2));
      await refresh();
    }
    return why;
  }
}

final playNowProvider = NotifierProvider<PlayNowNotifier, PlayNow>(PlayNowNotifier.new);
