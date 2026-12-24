// What plays, and its controls: the black bar at the foot of Vesopa Play and
// the full player it opens (owner chose "Covers first", 2026-12-23). Spotify or
// Apple Music, both through one [PlayerView].
//
// The back office keeps the Spotify sign-in (vesopa_server src/play.js) and
// this steers it through /till/play/... with the live state in
// play/play_state.dart. On iPhone and iPad Apple Music plays inside Go with
// Apple's MusicKit; elsewhere Apple's web player opens.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../../play/apple_music.dart';
import '../../play/play_home.dart';
import '../../play/play_state.dart';
import '../../play/play_trouble.dart';
import '../theme.dart';
import 'play_bits.dart';
import 'play_controls.dart';
import 'play_library.dart';
import 'play_screens.dart' show speakerIcon;
import 'play_speakers.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// What plays now (or would), and what each control does. A control that cannot
/// work just now has its reason.
class PlayerView {
  const PlayerView({
    required this.apple,
    this.image,
    this.title,
    this.about = '',
    this.last = false,
    this.link,
    this.likeId,
    this.loading = false,
    this.playing = false,
    this.at = 0,
    this.of = 0,
    this.shuffle = false,
    this.repeat = 'off',
    this.playWhy,
    this.skipWhy,
    this.modeWhy,
    required this.onSeek,
    required this.onSeekEnd,
    required this.onPlay,
    required this.onBack,
    required this.onNext,
    required this.onShuffle,
    required this.onRepeat,
    this.speaker,
    this.speakerIcon = Icons.speaker_rounded,
  });

  final bool apple;
  final String? image, title;
  final String about;

  /// Nothing plays: this is what played last, and Play starts it again.
  final bool last;

  /// The song at its own service, and its id for the heart (Spotify).
  final String? link, likeId;
  final bool loading, playing;

  /// In milliseconds.
  final int at, of;
  final bool shuffle;
  final String repeat;
  final String? playWhy, skipWhy, modeWhy;
  final ValueChanged<double> onSeek, onSeekEnd;
  final VoidCallback onPlay, onBack, onNext;
  final ValueChanged<bool> onShuffle;
  final ValueChanged<String> onRepeat;

  /// Where it plays; null: none chosen.
  final String? speaker;
  final IconData speakerIcon;

  Widget seek() => PlaySeek(at: at, of: of, still: last, onChanged: onSeek, onChangeEnd: onSeekEnd);

  Widget buttons({bool centred = true, bool spread = false, bool low = false}) => PlayButtons(
        playing: playing,
        busy: loading,
        onPlay: onPlay,
        onBack: onBack,
        onNext: onNext,
        shuffle: shuffle,
        onShuffle: onShuffle,
        repeat: repeat,
        onRepeat: onRepeat,
        playWhy: playWhy,
        skipWhy: skipWhy,
        modeWhy: modeWhy,
        centred: centred,
        spread: spread,
        low: low,
      );

  Widget volume({bool thick = false, bool bare = false}) => apple ? DeviceVolume(thick: thick) : PlayVolume(thick: thick, bare: bare);

  void openSpeakers(BuildContext context, {required bool connected}) => showPlaySpeakers(context, service: apple ? 'apple' : 'spotify', connected: connected);
}

/// Reads what plays on the service in use, and draws it with [builder].
class PlayerOf extends ConsumerWidget {
  const PlayerOf({super.key, required this.builder});
  final Widget Function(BuildContext context, PlayerView view) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(playHomeProvider.select((h) => h.service)) == 'apple' ? _AppleOf(key: const ValueKey('apple'), builder: builder) : _SpotifyOf(key: const ValueKey('spotify'), builder: builder);
}

class _SpotifyOf extends ConsumerStatefulWidget {
  const _SpotifyOf({super.key, required this.builder});
  final Widget Function(BuildContext, PlayerView) builder;
  @override
  ConsumerState<_SpotifyOf> createState() => _SpotifyOfState();
}

class _SpotifyOfState extends ConsumerState<_SpotifyOf> {
  double? _drag;
  bool _starting = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // The song moves on between the back office's answers.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(playNowProvider).playing) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } on TapApiError catch (e) {
      if (mounted) playSay(context, playWords(e));
    }
  }

  /// Play with nothing on: what was started here last, else the song that
  /// played last, else the first playlist, else whatever Spotify still has,
  /// else the library to choose from.
  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    final n = ref.read(playNowProvider.notifier);
    final home = ref.read(playHomeProvider).spotify;
    await _guard(() async {
      final songs = [for (final s in home?.recent ?? const <Map<String, dynamic>>[]) if ('${s['uri'] ?? ''}'.isNotEmpty) '${s['uri']}'];
      if (songs.isNotEmpty) return n.playSongs(songs, 0);
      final uri = n.last ?? home?.playlists.map((p) => '${p['uri'] ?? ''}').where((u) => u.isNotEmpty).firstOrNull;
      if (uri != null) return n.play(uri);
      await n.toggle();
      if (mounted && !ref.read(playNowProvider).playing) unawaited(showPlayLibrary(_page(context)));
    });
    if (mounted) setState(() => _starting = false);
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(playNowProvider);
    final home = ref.watch(playHomeProvider);
    final n = ref.read(playNowProvider.notifier);
    final h = ref.read(playHomeProvider.notifier);
    final item = now.item;
    final last = item == null && h.spotifyOn ? home.spotify?.recent.firstOrNull : null;
    final song = item ?? last;
    final device = now.device;
    final shut = home.status == null
        ? null
        : h.refused
            ? tr('Spotify has not accepted this account yet.')
            : !home.has('spotify', 'connected')
                ? tr('Connect Spotify first.')
                : home.spotifyAccount['premium'] == false
                    ? tr('Spotify lets only Premium accounts be controlled.')
                    : null;
    final of = shut != null ? 0 : (song?['duration_ms'] as num?)?.toInt() ?? 0;
    return widget.builder(
      context,
      PlayerView(
        apple: false,
        image: song?['image'] as String?,
        title: song == null ? null : '${song['name']}',
        about: ((song?['artists'] as List?) ?? const []).join(', '),
        last: last != null,
        link: song?['link'] as String?,
        likeId: song?['id'] == null ? null : '${song!['id']}',
        loading: _starting,
        playing: now.playing,
        at: _drag?.round() ?? now.positionAt(DateTime.now()),
        of: of,
        onSeek: (v) => setState(() => _drag = v),
        onSeekEnd: (v) {
          setState(() => _drag = null);
          _guard(() => n.seek(v.round()));
        },
        playWhy: shut,
        skipWhy: shut ?? (item == null ? tr('Play something first.') : null),
        modeWhy: shut ?? (device == null ? tr('Choose a speaker first.') : null),
        onPlay: item == null ? _start : () => _guard(n.toggle),
        onBack: () => _guard(n.previous),
        onNext: () => _guard(n.next),
        shuffle: now.shuffle,
        onShuffle: (on) => _guard(() => n.setShuffle(on)),
        repeat: now.repeat,
        onRepeat: (to) => _guard(() => n.setRepeat(to)),
        speaker: device == null ? null : '${device['name']}',
        speakerIcon: speakerIcon('${device?['type'] ?? ''}'),
      ),
    );
  }
}

/// Apple Music played inside Go on iPhone and iPad with Apple's MusicKit; iOS
/// adds the lock screen controls and AirPlay.
class _AppleOf extends ConsumerStatefulWidget {
  const _AppleOf({super.key, required this.builder});
  final Widget Function(BuildContext, PlayerView) builder;
  @override
  ConsumerState<_AppleOf> createState() => _AppleOfState();
}

class _AppleOfState extends ConsumerState<_AppleOf> {
  AppleMusicState _s = AppleMusicOnDevice.now.value;
  Timer? _poll;
  double? _drag;
  // The place the person dropped the slider: held until Apple Music reports
  // it, so the slider never jumps back (owner, 2026-12-20).
  double? _seekTo;
  DateTime? _seekAt;

  @override
  void initState() {
    super.initState();
    AppleMusicOnDevice.pending.addListener(_changed);
    if (AppleMusicOnDevice.native) _poll = Timer.periodic(const Duration(seconds: 1), (_) => _read());
  }

  Future<void> _read() async {
    final s = await AppleMusicOnDevice.state();
    if (!mounted) return;
    if (_seekTo != null && (DateTime.now().difference(_seekAt!) > const Duration(seconds: 4) || (s.time - _seekTo!).abs() < 2.5)) _seekTo = null;
    if (AppleMusicOnDevice.pending.value != null && s.playing && s.title != null) AppleMusicOnDevice.pending.value = null;
    setState(() => _s = s);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _poll?.cancel();
    AppleMusicOnDevice.pending.removeListener(_changed);
    super.dispose();
  }

  Future<void> _do(Future<void> Function() f) async {
    try {
      await f();
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.message ?? tr('Apple Music could not do that.'));
    }
  }

  /// Play with nothing queued: what this device played last, else the account's
  /// last, else the first playlist, else the library to choose from.
  Future<void> _start() async {
    if (AppleMusicOnDevice.pending.value != null) return;
    final home = ref.read(playHomeProvider).apple;
    final t = await AppleMusicOnDevice.last() ?? home?.recent.firstOrNull ?? home?.playlists.firstOrNull;
    if (!mounted) return;
    if (t == null) return unawaited(showAppleLibrary(_page(context)));
    await _do(() => AppleMusicOnDevice.playItem(t));
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(playHomeProvider);
    final s = _s;
    final pending = AppleMusicOnDevice.pending.value;
    final starting = pending != null && s.title == null;
    final pos = (_drag ?? _seekTo ?? s.time).clamp(0, s.duration > 0 ? s.duration : 1).toDouble();
    final shut = home.status == null || home.appleOn
        ? null
        : !AppleMusicOnDevice.native
            ? tr('Apple Music plays in its own player on this device.')
            : tr('Connect Apple Music first.');
    return widget.builder(
      context,
      PlayerView(
        apple: true,
        image: pending?['image'] as String? ?? s.image ?? AppleMusicOnDevice.artFor(s.title),
        title: starting ? '${pending['name'] ?? ''}' : s.title,
        about: starting ? tr('Starting on Apple Music…') : s.subtitle ?? '',
        link: s.link,
        loading: pending != null,
        playing: s.playing,
        at: (pos * 1000).round(),
        of: s.title == null ? 0 : (s.duration * 1000).round(),
        onSeek: (v) => setState(() => _drag = v / 1000),
        onSeekEnd: (v) {
          setState(() { _drag = null; _seekTo = v / 1000; _seekAt = DateTime.now(); });
          _do(() => AppleMusicOnDevice.seek(v / 1000));
        },
        playWhy: shut,
        skipWhy: shut ?? (s.title == null ? tr('Play something first.') : null),
        modeWhy: shut,
        onPlay: s.title == null ? _start : () => _do(s.playing ? AppleMusicOnDevice.pause : AppleMusicOnDevice.resume),
        onBack: () => _do(AppleMusicOnDevice.previous),
        onNext: () => _do(AppleMusicOnDevice.next),
        shuffle: s.shuffle,
        onShuffle: (on) {
          setState(() => _s = s.copyWith(shuffle: on));
          _do(() => AppleMusicOnDevice.shuffle(on));
        },
        repeat: s.repeat,
        onRepeat: (to) {
          setState(() => _s = s.copyWith(repeat: to));
          _do(() => AppleMusicOnDevice.repeat(to));
        },
        speaker: thisDevice(context),
        speakerIcon: Icons.speaker_rounded,
      ),
    );
  }
}

/// The player is black by day too, as in the design: Go's Night colours, in the
/// lettering of the page around it.
class PlayBlack extends StatelessWidget {
  const PlayBlack({super.key, required this.child});
  final Widget child;
  static final _made = <(String?, Color), ThemeData>{};

  static ThemeData of(BuildContext context) {
    final t = Theme.of(context);
    if (t.brightness == Brightness.dark) return t;
    final font = t.textTheme.bodyMedium?.fontFamily;
    final dark = _made[(font, Tp.lime)] ??= Tp.theme(Brightness.dark, font: font);
    return dark.copyWith(platform: t.platform, focusColor: t.focusColor);
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: of(context),
        child: Builder(builder: (context) => DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: child)),
      );
}

const _ground = Color(0xFF10120F);

/// A sheet opened from the black bar wears the page's own colours.
BuildContext _page(BuildContext context) => Navigator.of(context).context;

/// The black bar at the foot of the page, for the room there is:
///   * wide and tall (iPad across): song | controls and the seek line | volume;
///   * an upright iPad: the same in two rows;
///   * a phone: song, controls, volume and the speaker;
///   * a TV or a phone turned: one slim row, the place in the song along its top.
class PlayBar extends StatelessWidget {
  const PlayBar({super.key, required this.connected, this.low = false});

  /// The page has little height to spare (an iPad across, but for the largest).
  final bool low;

  /// Spotify can be asked for its speakers.
  final bool connected;

  @override
  Widget build(BuildContext context) => PlayBlack(
        child: PlayerOf(
          builder: (context, v) {
            final size = MediaQuery.sizeOf(context);
            final safe = MediaQuery.paddingOf(context);
            final width = size.width - safe.horizontal;
            final slim = size.height < 620;
            final wide = !slim && width >= 1000;
            final two = !slim && !wide && width >= 640;
            final edge = width >= 1000 ? 32.0 : width >= 640 ? 24.0 : 16.0;
            final body = slim
                ? _slim(context, v, width)
                : wide
                    ? _wide(context, v)
                    : two
                        ? _two(context, v)
                        : _phone(context, v);
            return Material(
              key: const ValueKey('play-bar'),
              color: _ground,
              shape: Border(top: BorderSide(color: context.playLine, width: Theme.of(context).brightness == Brightness.dark ? 1 : 0)),
              child: MediaQuery.withClampedTextScaling(
                // The bar stays a bar: the page above has the large letters.
                maxScaleFactor: 1.35,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (!wide && !two) _Along(v: v),
                  Padding(
                    padding: EdgeInsets.fromLTRB(edge + safe.left, slim ? 6 : wide && low ? 4 : 12, edge + safe.right, (slim ? 6 : wide && low ? 4 : 12) + safe.bottom),
                    child: FocusTraversalGroup(child: body),
                  ),
                ]),
              ),
            );
          },
        ),
      );

  Widget _wide(BuildContext context, PlayerView v) => Row(children: [
        Expanded(child: _Song(v: v, cover: low ? 76 : 92, size: low ? 22 : 24)),
        const SizedBox(width: 36),
        Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [v.buttons(spread: true, low: low), v.seek()])),
        const SizedBox(width: 36),
        Expanded(
          child: Row(children: [
            Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [v.volume(thick: true, bare: true), _Where(v)])),
            const SizedBox(width: 8),
            const _Open(),
          ]),
        ),
      ]);

  Widget _two(BuildContext context, PlayerView v) => Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(flex: 5, child: _Song(v: v, cover: 64, size: 21)),
          const SizedBox(width: 20),
          Expanded(flex: 4, child: v.seek()),
          const SizedBox(width: 8),
          const _Open(),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          SizedBox(width: 316, child: v.buttons(spread: true)),
          const SizedBox(width: 24),
          Expanded(child: v.volume(thick: true)),
          const SizedBox(width: 20),
          _speaker(context, v),
        ]),
      ]);

  Widget _phone(BuildContext context, PlayerView v) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Song(v: v, cover: 56, size: 20),
        const SizedBox(height: 4),
        v.buttons(spread: true),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: v.volume(thick: true)),
          const SizedBox(width: 14),
          Flexible(child: _speaker(context, v)),
        ]),
      ]);

  Widget _slim(BuildContext context, PlayerView v, double width) => Row(children: [
        Expanded(child: _Song(v: v, cover: 52, size: 18, small: width < 900)),
        const SizedBox(width: 12),
        SizedBox(width: 272, child: v.buttons(spread: true)),
        if (width >= 720) ...[const SizedBox(width: 16), SizedBox(width: math.min(240, width * 0.22), child: v.volume(thick: true))],
        const SizedBox(width: 4),
        const _Open(),
      ]);

  Widget _speaker(BuildContext context, PlayerView v) => Semantics(
        container: true,
        button: true,
        hint: tr('Opens the speakers'),
        child: Material(
          color: Tp.brandLime,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: const ValueKey('play-speaker'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => v.openSpeakers(_page(context), connected: connected),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(v.speakerIcon, size: 24, color: _ground),
                  const SizedBox(width: 8),
                  Flexible(child: Text(v.speaker ?? tr('Choose a speaker'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _ground))),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// How far the song has got, along the top of a bar with no room for the line.
class _Along extends StatelessWidget {
  const _Along({required this.v});
  final PlayerView v;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          height: 5,
          child: ColoredBox(
            color: const Color(0xFF43473D),
            child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: v.of > 0 ? (v.at / v.of).clamp(0.0, 1.0) : 0, child: const ColoredBox(color: Tp.brandLime)),
          ),
        ),
      );
}

/// Cover, song and artist (they open the full player), the way to the song at
/// its own service, and the heart.
class _Song extends StatelessWidget {
  const _Song({required this.v, required this.cover, required this.size, this.small = false});
  final PlayerView v;
  final double cover, size;

  /// No room for the marks: they are in the full player.
  final bool small;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Semantics(
            container: true,
            button: true,
            hint: tr('Opens the player'),
            child: InkWell(
              key: const ValueKey('play-song'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => showPlayer(context),
              child: Row(children: [
                playArt(v.image, cover, loading: v.loading, corner: 4),
                const SizedBox(width: 14),
                Expanded(child: PlaySong(v: v, size: size, second: size < 21 ? 16 : 17)),
              ]),
            ),
          ),
        ),
        if (!small && v.link != null) ServiceLink(apple: v.apple, url: v.link!),
        if (!small && v.likeId != null) SizedBox.square(dimension: 48, child: LikeButton(id: v.likeId!, size: 28)),
      ]);
}

class PlaySong extends StatelessWidget {
  const PlaySong({super.key, required this.v, required this.size, required this.second, this.lines = 1});
  final PlayerView v;
  final double size, second;
  final int lines;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (v.last) Text(tr('Last played'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: context.playInk)),
        Text(v.title ?? tr('Nothing playing'), maxLines: lines, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, letterSpacing: -size / 60, height: 1.15)),
        if (v.about.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(v.about, maxLines: lines, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: second, color: context.playQuiet))),
      ]);
}

/// Spotify and Apple Music both ask for a way back to the song at theirs, by
/// their own mark.
class ServiceLink extends StatelessWidget {
  const ServiceLink({super.key, required this.apple, required this.url});
  final bool apple;
  final String url;

  @override
  Widget build(BuildContext context) => IconButton(
        key: const ValueKey('play-link'),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        tooltip: apple ? tr('Listen on Apple Music') : tr('Open in Spotify'),
        onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
        icon: apple ? Image.asset('assets/play/apple-music-icon.png', width: 26, height: 26) : spotifyMark(context.goDark ? 'icon-white' : 'icon-black', height: 26),
      );
}

/// Where it plays, under how loud: opens the player, which has every speaker.
class _Where extends StatelessWidget {
  const _Where(this.v);
  final PlayerView v;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        hint: tr('Opens the speakers'),
        child: Material(
          color: context.playWell,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            key: const ValueKey('play-speaker'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => showPlayer(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
              child: SizedBox(
                height: 40,
                child: Row(children: [
                  Icon(v.speakerIcon, size: 22, color: v.speaker == null ? context.playQuiet : context.playInk),
                  const SizedBox(width: 10),
                  Expanded(child: Text(v.speaker ?? tr('Choose a speaker'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                  Icon(Icons.unfold_more_rounded, size: 20, color: context.playQuiet),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _Open extends StatelessWidget {
  const _Open();
  @override
  Widget build(BuildContext context) => IconButton(
        key: const ValueKey('play-open'),
        constraints: const BoxConstraints.tightFor(width: 56, height: 56),
        iconSize: 34,
        tooltip: tr('Open the player'),
        onPressed: () => showPlayer(context),
        icon: const Icon(Icons.expand_less_rounded),
      );
}

/// The full player: the cover large, every control, and what comes next.
Future<void> showPlayer(BuildContext context) => playSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _ground,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 1100),
      builder: (_) => const PlayBlack(child: PlayerSheet()),
    );

class PlayerSheet extends ConsumerStatefulWidget {
  const PlayerSheet({super.key});
  @override
  ConsumerState<PlayerSheet> createState() => _PlayerSheetState();
}

class _PlayerSheetState extends ConsumerState<PlayerSheet> {
  List<Map<String, dynamic>> _next = const [];
  String? _for;

  /// Read again each time the song changes.
  Future<void> _queue(PlayerView v) async {
    final song = '${v.apple} ${v.title} ${v.playing}';
    if (_for == song) return;
    _for = song;
    List<Map<String, dynamic>> next = const [];
    try {
      next = v.apple ? await AppleMusicOnDevice.queue() : playList((await ref.read(apiProvider).getJson('/till/play/spotify/queue'))['queue']);
    } catch (_) {} // no queue: that part is left out
    if (mounted && _for == song) setState(() => _next = next);
  }

  @override
  Widget build(BuildContext context) => PlayerOf(
        builder: (context, v) {
          unawaited(Future.microtask(() => _queue(v)));
          return FractionallySizedBox(
            heightFactor: 0.96,
            child: LayoutBuilder(builder: (context, box) {
              final side = box.maxWidth / context.playText >= 700;
              // A TV or a phone turned: the cover stands beside its controls.
              final low = side && box.maxHeight < 620;
              // Beside the song: every speaker, then what comes next.
              final speakers = side && !low;
              final cover = low
                  ? math.min(box.maxWidth * 0.36, box.maxHeight - 110)
                  : side
                      ? math.min(box.maxWidth * 0.38, box.maxHeight - 450)
                      : math.min(box.maxWidth - 48, box.maxHeight * 0.44);
              final art = playArt(v.image, cover.clamp(120, 460).toDouble(), loading: v.loading, corner: 8, label: v.title == null ? null : tr('Cover of {0}', [v.title!]));
              final connected = ref.read(playHomeProvider.notifier).spotifyOn;
              final song = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (!low) ...[Center(child: art), const SizedBox(height: 18)],
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: PlaySong(v: v, size: 28, second: 19, lines: 2)),
                  if (v.likeId != null) SizedBox.square(dimension: 56, child: LikeButton(id: v.likeId!, size: 32)),
                ]),
                if (v.link != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white, padding: EdgeInsets.zero, minimumSize: const Size(48, 48), textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600, decoration: TextDecoration.underline)),
                      onPressed: () => launchUrl(Uri.parse(v.link!), mode: LaunchMode.externalApplication),
                      icon: v.apple ? Image.asset('assets/play/apple-music-icon.png', width: 24, height: 24) : spotifyMark('icon-white', height: 24),
                      label: Text(v.apple ? tr('Listen on Apple Music') : tr('Open in Spotify')),
                    ),
                  ),
                v.seek(),
                v.buttons(spread: true),
                const SizedBox(height: 12),
                if (speakers)
                  v.volume(thick: true, bare: true)
                else
                  SpeakerAndVolume(
                    speaker: SpeakerButton(icon: v.speakerIcon, name: v.speaker ?? tr('Choose a speaker'), onTap: () => v.openSpeakers(context, connected: connected)),
                    volume: v.volume(),
                  ),
              ]);
              final next = _next.isEmpty
                  ? null
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Semantics(header: true, child: Text(tr('Up next'), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
                      const SizedBox(height: 6),
                      for (final t in _next)
                        MergeSemantics(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 60),
                            child: Row(children: [
                              if (!v.apple) ...[playArt(t['image'] as String?, 48, corner: 4), const SizedBox(width: 12)],
                              Expanded(
                                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('${t['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                                  Text('${t['artist'] ?? ((t['artists'] as List?) ?? const []).join(', ')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: context.playQuiet)),
                                ]),
                              ),
                            ]),
                          ),
                        ),
                    ]);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: IconButton(constraints: const BoxConstraints.tightFor(width: 56, height: 56), iconSize: 34, tooltip: tr('Close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.expand_more_rounded)),
                  ),
                ),
                Expanded(
                  child: low
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            art,
                            const SizedBox(width: 36),
                            Expanded(child: SingleChildScrollView(padding: const EdgeInsets.only(bottom: 24), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [song, if (next != null) ...[const SizedBox(height: 26), next]]))),
                          ]),
                        )
                      : speakers
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(child: SingleChildScrollView(padding: const EdgeInsets.only(bottom: 24), child: song)),
                            const SizedBox(width: 48),
                            Expanded(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.only(bottom: 24),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                  Semantics(header: true, child: Text(tr('Speakers'), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
                                  const SizedBox(height: 10),
                                  SpeakersList(look: SpeakersLook.all, connected: connected, refused: ref.read(playHomeProvider.notifier).refused, service: v.apple ? 'apple' : 'spotify'),
                                  if (next != null) ...[const SizedBox(height: 24), next],
                                ]),
                              ),
                            ),
                          ]),
                        )
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                          child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [song, if (next != null) ...[const SizedBox(height: 26), next]]))),
                        ),
                ),
              ]);
            }),
          );
        },
      );
}
