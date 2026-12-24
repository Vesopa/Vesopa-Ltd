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
import 'play_trouble.dart';
import 'spotify_device.dart';
import 'package:vesopa_go/l10n/tr.dart';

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
    this.shuffle = false,
    this.repeat = 'off',
    this.refused = false,
    this.context,
  });

  final bool connected;
  final bool enabled;
  final bool playing;
  final Map<String, dynamic>? item;
  final Map<String, dynamic>? device;
  final int progressMs;
  final DateTime? at; // when progressMs was true
  final int? volume;
  final bool shuffle;

  /// 'off', 'context' (all of it) or 'track'.
  final String repeat;

  /// Spotify refused the account: nothing can be shown or steered.
  final bool refused;

  /// The playlist or album the song comes from, as Spotify names it.
  final String? context;

  int get durationMs => (item?['duration_ms'] as num?)?.toInt() ?? 0;

  /// Where the song is now: the last answer plus the time since, while playing.
  int positionAt(DateTime now) {
    if (!playing || at == null) return progressMs;
    final p = progressMs + now.difference(at!).inMilliseconds;
    return durationMs > 0 ? p.clamp(0, durationMs) : p;
  }

  PlayNow copyWith({bool? playing, int? progressMs, DateTime? at, int? volume, bool? shuffle, String? repeat}) => PlayNow(
        connected: connected,
        enabled: enabled,
        playing: playing ?? this.playing,
        item: item,
        device: device,
        progressMs: progressMs ?? this.progressMs,
        at: at ?? this.at,
        volume: volume ?? this.volume,
        shuffle: shuffle ?? this.shuffle,
        repeat: repeat ?? this.repeat,
        refused: refused,
        context: context,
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
  final _deaf = <String>{}; // speakers whose volume Spotify would not change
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
  bool get pageOpen => _pageOpen;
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
      if (!ref.mounted) return;
      _misses = 0;
      final device = p['device'] is Map ? Map<String, dynamic>.from(p['device'] as Map) : null;
      if (device != null && _deaf.contains('${device['id']}')) device['supports_volume'] = false;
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
        shuffle: p['shuffle'] == true,
        context: p['context'] is Map ? '${(p['context'] as Map)['uri'] ?? ''}' : null,
        repeat: const {'context', 'track'}.contains(p['repeat']) ? '${p['repeat']}' : 'off',
      );
      _schedule(Duration(seconds: _pageOpen ? 3 : (state.playing ? 6 : 15)));
    } on TapApiError catch (e) {
      if (!ref.mounted) return;
      // 409: no account connected; 403: switched off; 404: an older back office.
      _misses++;
      final refused = troubleOf(e) == PlayTrouble.refused;
      state = PlayNow(refused: refused, connected: !refused && e.status != 409 && e.status != 404 && e.status != 403 && state.connected, enabled: refused || e.status != 403);
      _schedule(Duration(seconds: (_misses * 20).clamp(20, 120)));
    } catch (_) {
      if (!ref.mounted) return;
      _schedule(const Duration(seconds: 30));
    }
  }

  Future<void> _put(String action, [Map<String, Object?> body = const {}]) async {
    try {
      await _api.put('/till/play/spotify/$action', body);
    } on TapApiError catch (e) {
      throw _told(e);
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await refresh();
  }

  /// A back office from before there were codes calls every 403 a refused
  /// account, also when a speaker only would not do one thing (the song before
  /// the first). While the player can be read, the account is fine.
  TapApiError _told(TapApiError e) {
    if (e.body['code'] == null && troubleOf(e) == PlayTrouble.refused && !state.refused && state.connected) {
      return TapApiError(e.status, tr('Spotify would not do that on this speaker.'), e.body);
    }
    return e;
  }

  /// Shown at once; put back when Spotify would not do it, so the page never
  /// says "playing" while nothing plays.
  Future<void> _show(PlayNow next, Future<void> Function() act) async {
    final before = state;
    state = next;
    try {
      await act();
    } catch (_) {
      state = before;
      unawaited(refresh());
      rethrow;
    }
  }

  Map<String, Object?> get _here => {if (state.device != null) 'device_id': state.device!['id']};

  Future<void> toggle() {
    final playing = state.playing;
    final body = _here;
    return _show(
      state.copyWith(playing: !playing, progressMs: state.positionAt(DateTime.now()), at: DateTime.now()),
      () => playing ? _put('pause', body) : _withSpeaker(() => _put('play', body)),
    );
  }

  Future<void> setShuffle(bool on) => _show(state.copyWith(shuffle: on), () => _put('shuffle', {'state': on, ..._here}));

  /// 'off', 'context' or 'track'.
  Future<void> setRepeat(String to) => _show(state.copyWith(repeat: to), () => _put('repeat', {'state': to, ..._here}));

  /// Play needs a Spotify speaker that is on (owner, 2026-12-20: "why is it
  /// failing to play on my iPad"). With none active: the venue's favourite (or
  /// the first one on) takes over; with none on at all, Spotify's SDK wakes
  /// the Spotify app on this device and it plays here.
  Future<void> _withSpeaker(Future<void> Function() act, {String uri = '', Map<String, Object?>? start}) async {
    try {
      await act();
      return;
    } on TapApiError catch (e) {
      if (e.status != 404 && troubleOf(e) != PlayTrouble.noSpeaker) rethrow;
    }
    final d = await _api.getJson('/till/play/spotify/devices');
    final list = [for (final x in (d['devices'] as List?) ?? const []) if (x is Map && x['restricted'] != true && x['asleep'] != true) Map<String, dynamic>.from(x)];
    if (list.isNotEmpty) {
      final pick = list.firstWhere((x) => x['favourite'] == true, orElse: () => list.first);
      await _api.put('/till/play/spotify/transfer', {'device_id': pick['id'], 'play': uri.isEmpty});
      if (uri.isNotEmpty) await _api.put('/till/play/spotify/play', {...start ?? {'uri': uri}, 'device_id': pick['id']});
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
      final id = state.device?['id'];
      try {
        await _api.put('/till/play/spotify/volume', {'volume': v});
      } on TapApiError catch (e) {
        // Spotify says this speaker keeps its volume to itself: the line rests
        // and says so, instead of moving and doing nothing.
        if (e.status == 403 && id != null && troubleOf(_told(e)) == PlayTrouble.other) _deaf.add('$id');
        unawaited(refresh());
      } catch (_) {}
    });
  }

  Future<void> transfer(String deviceId) => _put('transfer', {'device_id': deviceId});
  /// The playlist, album or song last started here while Go has been open.
  /// Nothing of Spotify's is written to the device.
  String? last;

  Future<void> play(String uri) async {
    await _withSpeaker(() => _put('play', {'uri': uri, ..._here}), uri: uri);
    last = uri;
  }

  /// A song from a list, and the rest of the list after it.
  Future<void> playSongs(List<String> uris, int at) async {
    final start = {'uris': uris, 'offset': at};
    await _withSpeaker(() => _put('play', {...start, ..._here}), uri: uris[at], start: start);
    last = null;
  }

  /// Another account, or none: nothing of the last one stays on the page.
  void forget() {
    last = null;
    _seekTo = null;
    _seekAt = null;
    state = PlayNow(enabled: state.enabled);
  }

  /// Spotify's SDK: this device's Spotify app plays (and shows as a speaker).
  /// Null once something is really playing, else why not (owner, 2026-12-23: it
  /// said "Playing on this device" when Spotify had only opened).
  Future<String?> playHere({String uri = ''}) async {
    final why = await SpotifyOnDevice.connect(uri: uri);
    if (why != null) return why;
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      await refresh();
      if (state.playing) return null;
      if (state.refused) return tr('Spotify has not accepted this account yet.');
    }
    return await SpotifyOnDevice.playing()
        ? tr('The Spotify app here plays from another account, so Vesopa Play cannot steer it.')
        : tr('Spotify is open but nothing is playing. Choose a playlist.');
  }
}

final playNowProvider = NotifierProvider<PlayNowNotifier, PlayNow>(PlayNowNotifier.new);
