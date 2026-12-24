// Where the music plays: this device with its Bluetooth and AirPlay speakers,
// the speakers the venue's Spotify can use, Google Cast and the Echos, in one
// list. On the page as a card, and in a sheet from the song's speaker row.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../../play/apple_music.dart';
import '../../play/audio_route.dart';
import '../../play/cast.dart';
import '../../play/play_state.dart';
import '../../play/play_trouble.dart';
import '../../play/spotify_device.dart';
import '../theme.dart';
import '../tv.dart';
import 'play_bits.dart';
import 'play_controls.dart';
import 'play_covers.dart' show PlayingBars;
import 'play_screens.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// "This iPad", and the like.
String thisDevice(BuildContext context) {
  if (GoDevice.isTv) return tr('This TV');
  final big = MediaQuery.sizeOf(context).shortestSide >= 600;
  if (Theme.of(context).platform == TargetPlatform.iOS) return big ? tr('This iPad') : tr('This iPhone');
  return big ? tr('This tablet') : tr('This phone');
}

/// The speakers, in a bottom sheet with their volume. [service] is what plays:
/// 'spotify' or 'apple'.
Future<void> showPlaySpeakers(BuildContext context, {String service = 'spotify', bool connected = true}) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(header: true, child: Text(tr('Speakers'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                const SizedBox(height: 2),
                Text(tr('Tap one to play there. Asleep ones wake when they can.'), style: TextStyle(fontSize: 15, color: ctx.playQuiet)),
                const SizedBox(height: 6),
                service == 'apple' ? const DeviceVolume() : const PlayVolume(),
              ]),
            ),
            SpeakersList(connected: connected, service: service, onDone: () => Navigator.pop(ctx)),
          ]),
        ),
      ),
    );

/// How loud the music is, and always here: the speaker Spotify plays on, or
/// this device while there is none. Still, with the reason, only when Spotify
/// says that speaker's volume cannot be changed. It answers at once, and
/// Spotify hears the last of a drag.
class PlayVolume extends ConsumerWidget {
  const PlayVolume({super.key, this.thick = false});
  final bool thick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playNowProvider);
    final d = now.device;
    if (d == null) return DeviceVolume(named: true, thick: thick);
    return PlayLoudness(
      thick: thick,
      sliderKey: const ValueKey('play-volume'),
      value: now.volume == null ? null : now.volume! / 100,
      why: d['supports_volume'] == false ? tr('Only {0} itself can change its volume.', [d['name']]) : null,
      onChanged: (v) => ref.read(playNowProvider.notifier).setVolume((v * 100).round()),
    );
  }
}

/// Where this device plays, read every two seconds.
class WithAudioRoute extends StatefulWidget {
  const WithAudioRoute({super.key, required this.builder});
  final Widget Function(BuildContext context, AudioRoute? route, Future<void> Function() again) builder;
  @override
  State<WithAudioRoute> createState() => _WithAudioRouteState();
}

class _WithAudioRouteState extends State<WithAudioRoute> {
  AudioRoute? _route;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _read();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _read());
  }

  Future<void> _read() async {
    final r = await AudioRoutes.current();
    if (mounted) setState(() => _route = r);
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _route, _read);
}

/// This device's own volume: the one its side buttons move.
class DeviceVolume extends StatefulWidget {
  const DeviceVolume({super.key, this.named = false, this.thick = false});
  final bool thick;

  /// Says that it is this device's, where a speaker's could be meant.
  final bool named;
  @override
  State<DeviceVolume> createState() => _DeviceVolumeState();
}

class _DeviceVolumeState extends State<DeviceVolume> {
  double? _drag;

  @override
  Widget build(BuildContext context) => WithAudioRoute(
        builder: (context, route, again) => PlayLoudness(
          sliderKey: const ValueKey('device-volume'),
          thick: widget.thick,
          value: _drag ?? route?.volume,
          of: widget.named ? thisDevice(context) : null,
          why: AudioRoutes.supported ? null : tr('Choose a speaker first.'),
          onChanged: (v) => setState(() => _drag = v),
          onChangeEnd: (v) async {
            await AudioRoutes.setVolume(v);
            await again();
            if (mounted) setState(() => _drag = null);
          },
        ),
      );
}

/// Every place the music can come out, each once, and what a tap on it does
/// (owner, 2026-12-23: "Bluetooth devices, Echoes, Chromecast, any casting
/// devices should be shown in the section"):
///   * this device, and the Bluetooth or AirPlay speaker it plays on;
///   * the system's own picker for the others (Apple lets no app list or pair
///     Bluetooth speakers; Android says which are connected);
///   * the speakers the venue's Spotify can play on;
///   * the Google Cast speakers and TVs on this Wi-Fi;
///   * the Echos.
/// It stays full when Spotify is refused or not connected.
enum SpeakersLook {
  /// Everything, in parts, each with all it has to say.
  sheet,

  /// Side by side, on a wide page.
  strip,

  /// The same on a page with little height: two rows of three.
  low,

  /// One under another, on a phone.
  rows,
}

class SpeakersList extends ConsumerStatefulWidget {
  const SpeakersList({super.key, required this.connected, this.refused = false, this.service = 'spotify', this.look = SpeakersLook.sheet, this.echos, this.tills = const [], this.onEchos, this.onDone});

  /// Spotify is connected, and accepts the account.
  final bool connected;
  final bool refused;

  /// 'spotify' or 'apple': what each row can be asked to play.
  final String service;

  /// In the sheet every speaker is listed; on the page the first few.
  final SpeakersLook look;

  /// The Echos, and reading them again. Null: read here.
  final List<Map<String, dynamic>>? echos;
  final List<Map<String, dynamic>> tills;
  final Future<void> Function()? onEchos;

  /// The music has moved: the sheet closes.
  final VoidCallback? onDone;

  @override
  ConsumerState<SpeakersList> createState() => _SpeakersListState();
}

class _SpeakersListState extends ConsumerState<SpeakersList> {
  List<Map<String, dynamic>>? _devices;
  AudioRoute? _route;
  List<AudioRoute> _outputs = const [];
  List<Map<String, dynamic>> _ownEchos = const [];
  String? _error; // the list could not be read
  String? _note; // what came of the last tap; it stays until the next one
  String? _moving;
  bool _refused = false;
  Timer? _live;
  int _turn = 0;

  bool get _apple => widget.service == 'apple';
  bool get _spotify => widget.connected && !_refused && !widget.refused;

  @override
  void initState() {
    super.initState();
    VesopaCast.tvs.addListener(_drawn);
    AppleMusicOnDevice.now.addListener(_drawn);
    if (widget.look == SpeakersLook.sheet && VesopaCast.supported) unawaited(VesopaCast.find());
    _load();
    // Kept up to date while open: no refresh button (owner, 2026-12-20).
    _live = Timer.periodic(const Duration(seconds: 4), (_) => _load());
  }

  @override
  void didUpdateWidget(SpeakersList old) {
    super.didUpdateWidget(old);
    if (widget.connected != old.connected || widget.refused != old.refused) {
      _refused = false;
      if (!widget.connected) _devices = null;
      _load();
    }
  }

  @override
  void dispose() {
    _live?.cancel();
    VesopaCast.tvs.removeListener(_drawn);
    AppleMusicOnDevice.now.removeListener(_drawn);
    super.dispose();
  }

  void _drawn() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    unawaited(AudioRoutes.current().then((r) {
      if (mounted && r != null) setState(() => _route = r);
    }));
    unawaited(AudioRoutes.outputs().then((o) {
      if (mounted) setState(() => _outputs = o);
    }));
    // While Spotify is chosen nothing else asks whether Apple Music still plays.
    if (!_apple && AppleMusicOnDevice.native && AppleMusicOnDevice.now.value.playing) unawaited(AppleMusicOnDevice.state());
    if (widget.echos == null && _turn++ % 4 == 0) unawaited(_readEchos());
    if (!widget.connected || widget.refused) return;
    try {
      final d = await ref.read(apiProvider).getJson('/till/play/spotify/devices');
      if (mounted) setState(() { _devices = playList(d['devices']); _error = null; _refused = false; });
    } on TapApiError catch (e) {
      final trouble = troubleOf(e);
      if (!mounted) return;
      setState(() {
        _refused = trouble == PlayTrouble.refused;
        if (_refused) _devices = null;
        _error = _refused ? null : playWords(e);
      });
    }
  }

  Future<void> _readEchos() async {
    try {
      final a = await ref.read(apiProvider).getJson('/till/play/alexa');
      if (mounted) setState(() => _ownEchos = playEchos(a));
    } catch (_) {} // an older back office has none
  }

  Future<void> _playOn(Map<String, dynamic> d) async {
    setState(() { _moving = '${d['id']}'; _note = null; });
    final why = await playOnSpeaker(context, ref, d);
    if (!mounted) return;
    setState(() { _moving = null; _note = why == null || why.isEmpty ? null : why; });
    if (why == null && widget.onDone != null) {
      widget.onDone!();
    } else {
      unawaited(_load());
    }
  }

  /// Spotify's SDK: this device's Spotify app plays (and shows as a speaker).
  /// Said to be playing only once it is.
  Future<void> _playHere() async {
    setState(() { _moving = 'here'; _note = null; });
    final why = await ref.read(playNowProvider.notifier).playHere();
    if (!mounted) return;
    setState(() { _moving = null; _note = why; });
    if (why != null) return;
    playSay(context, tr('Playing on this device through Spotify.'));
    widget.onDone?.call();
  }

  Future<void> _pick() async {
    if (!await AudioRoutes.pick() && mounted) playSay(context, tr('Choose the speaker in this device\'s Settings, Bluetooth.'));
    Future<void>.delayed(const Duration(seconds: 2), () { if (mounted) _load(); });
  }

  static String _kind(Map<String, dynamic> d) => switch ('${d['type']}'.toLowerCase()) {
        'computer' => tr('Computer'),
        'smartphone' => tr('Phone'),
        'tablet' => tr('Tablet'),
        'tv' || 'castvideo' => tr('TV'),
        'castaudio' => tr('Google Cast'),
        _ => tr('Speaker'),
      };

  Widget _speaker(Map<String, dynamic> d) {
    final active = d['active'] == true;
    final asleep = d['asleep'] == true;
    final shut = d['restricted'] == true;
    final wrong = _apple; // it can play Spotify, not what is chosen
    return PlayRow(
      key: ValueKey('speaker-${d['id']}'),
      icon: speakerIcon('${d['type']}'),
      title: '${d['name']}',
      about: _apple && active && ref.watch(playNowProvider).playing ? tr('Playing Spotify') : wrong ? tr('Plays Spotify, not Apple Music') : asleep ? tr('Asleep') : shut ? tr('Only its own app can change it') : _kind(d),
      star: d['favourite'] == true,
      lit: active && !wrong,
      trailing: _moving == '${d['id']}'
          ? const PlayBusy()
          : active && !wrong
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(tr('Playing'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.playInk)),
                  const SizedBox(width: 8),
                  Icon(Icons.volume_up_rounded, size: 22, color: context.playInk),
                ])
              : wrong
                  ? null
                  : asleep
                      ? WakeButton(onPressed: _moving == null ? () => _playOn(d) : null)
                      : shut
                          ? null
                          : _here(context),
      onTap: active || shut || wrong || _moving != null ? null : () => _playOn(d),
    );
  }

  static Widget _here(BuildContext context) => Text(tr('Play here'), style: TextStyle(fontSize: 16, color: context.playQuiet));

  Widget _thisDevice() {
    final spotify = !_apple && _spotify && SpotifyOnDevice.supported;
    final r = _route;
    return PlayRow(
      key: const ValueKey('speaker-here'),
      icon: routeIcon(r?.kind),
      title: thisDevice(context),
      about: r == null || r.kind == 'device' ? tr('Its own speaker') : r.label(''),
      trailing: _moving == 'here'
          ? const PlayBusy()
          : spotify
              ? _here(context)
              : _apple && AppleMusicOnDevice.native
                  ? Text(tr('Plays here'), style: TextStyle(fontSize: 16, color: context.playQuiet))
                  : null,
      onTap: _moving != null ? null : spotify ? _playHere : AudioRoutes.supported ? () => showDeviceSpeaker(context) : null,
    );
  }

  /// A Google Cast speaker or TV that Spotify does not list: what it can do.
  Widget _cast(CastTv t) {
    final music = _apple
        ? tr('Apple Music cannot play there from Go.')
        : _spotify
            ? tr('For music, play to it once from the Spotify app.')
            : tr('For music, connect Spotify.');
    return PlayRow(
      key: ValueKey('speaker-cast-${t.id}'),
      icon: t.video ? Icons.tv_rounded : t.group ? Icons.speaker_group_rounded : Icons.speaker_rounded,
      title: t.name,
      about: t.video ? '${tr('Tap to choose its screen.')} $music' : music,
      trailing: t.video ? Icon(Icons.chevron_right_rounded, color: context.playQuiet) : null,
      onTap: t.video ? () => chooseForTv(context, ref, t, on: VesopaCast.on == t, tills: widget.tills) : null,
    );
  }

  Widget _echo(Map<String, dynamic> d) {
    final screen = echoHasScreen(d);
    final music = _apple
        ? tr('For Apple Music, ask Alexa on it.')
        : _spotify
            ? tr('For music, say "Alexa, Spotify Connect" to it.')
            : tr('For music, connect Spotify.');
    return PlayRow(
      key: ValueKey('speaker-echo-${echoKey(d)}'),
      icon: screen ? Icons.tablet_rounded : Icons.speaker_rounded,
      title: '${d['name'] ?? 'Echo'}',
      about: screen ? '${tr('Tap to choose its screen.')} $music' : echoDoes(d),
      lit: echoOn(d),
      trailing: Icon(Icons.chevron_right_rounded, color: context.playQuiet),
      onTap: () => chooseForEcho(context, ref, d, widget.tills, widget.onEchos ?? _readEchos),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget words(String text, {Color? colour}) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Text(text, style: TextStyle(fontSize: 16, height: 1.35, color: colour ?? context.playQuiet)),
        );
    final all = _spotify ? _devices ?? const <Map<String, dynamic>>[] : const <Map<String, dynamic>>[];
    final (casts, echos) = apartFrom(all, VesopaCast.tvs.value, widget.echos ?? _ownEchos);
    if (widget.look != SpeakersLook.sheet) return _page(context, all, casts, echos);
    final ios = Theme.of(context).platform == TargetPlatform.iOS;

    final here = [
      if (SpotifyOnDevice.supported || AudioRoutes.supported) _thisDevice(),
      for (final o in _outputs)
        if (speakerName(o.name) != speakerName(_route?.name) || o.kind != _route?.kind)
          PlayRow(icon: routeIcon(o.kind), title: o.label(''), about: tr('Connected to this device'), trailing: Icon(Icons.chevron_right_rounded, color: context.playQuiet), onTap: _pick),
      if (AudioRoutes.supported)
        PlayRow(
          key: const ValueKey('speaker-pick'),
          icon: Icons.bluetooth_audio_rounded,
          title: ios ? tr('Bluetooth and AirPlay') : tr('Bluetooth speakers'),
          about: ios ? tr('Apple shows the list itself: no app may show or pair them.') : tr('Android opens its own list of speakers.'),
          trailing: Icon(Icons.chevron_right_rounded, color: context.playQuiet),
          onTap: _pick,
        ),
    ];
    final spotify = [
      if (_error != null) Semantics(liveRegion: true, child: words(_error!, colour: Theme.of(context).colorScheme.onSurface)),
      if (_refused || widget.refused)
        words(tr('Its speakers show here once Spotify accepts the account.'))
      else if (!widget.connected)
        words(tr('Connect Spotify to choose a speaker.'))
      else if (_devices == null && _error == null)
        const Padding(padding: EdgeInsets.all(20), child: Center(child: PlayBusy()))
      else if (_devices != null && all.isEmpty)
        words(SpotifyOnDevice.supported ? tr('No speakers are on. Play here through this device\'s Spotify app, or switch a speaker on.') : tr('No speakers are on. Open Spotify on one.')),
      for (final d in all) _speaker(d),
    ];
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_note != null) Semantics(liveRegion: true, child: words(_note!, colour: Theme.of(context).colorScheme.onSurface)),
      ...playRows(context, here),
      _Part(tr('Spotify speakers'), first: here.isEmpty),
      ...playRows(context, spotify),
      if (casts.isNotEmpty) ...[_Part(tr('Google Cast')), ...playRows(context, [for (final t in casts) _cast(t)])],
      if (echos.isNotEmpty) ...[_Part(tr('Echos')), ...playRows(context, [for (final d in echos) _echo(d)])],
      const SizedBox(height: 4),
    ]);
  }

  /// The page's few: the one playing first, this device last, and the way to
  /// all of them when there are more.
  Widget _page(BuildContext context, List<Map<String, dynamic>> all, List<CastTv> casts, List<Map<String, dynamic>> echos) {
    final now = ref.watch(playNowProvider);
    final spotify = !_apple && _spotify && SpotifyOnDevice.supported;
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final r = _route;
    final ordered = [...all.where((d) => d['active'] == true), ...all.where((d) => d['active'] != true)];
    final spots = [
      for (final d in ordered)
        _Spot(
          id: '${d['id']}',
          icon: speakerIcon('${d['type']}'),
          name: '${d['name']}',
          about: _apple ? (d['active'] == true && now.playing ? tr('Playing Spotify') : tr('Spotify only')) : d['asleep'] == true ? tr('Asleep, tap to wake') : tr('Spotify speaker'),
          brief: _apple ? null : d['active'] == true ? (now.playing ? tr('Playing') : tr('Ready')) : d['asleep'] == true ? tr('Asleep') : null,
          // Only the chosen service's speaker is lit; another that plays says so.
          on: d['active'] == true && !_apple,
          moving: d['active'] == true && now.playing,
          star: d['favourite'] == true,
          off: _apple || d['restricted'] == true,
          busy: _moving == '${d['id']}',
          onTap: d['active'] == true && !_apple
              ? null
              : () {
                  if (_apple) return playSay(context, tr('Plays Spotify, not Apple Music'));
                  if (d['restricted'] == true) return playSay(context, tr('Only its own app can change it'));
                  if (_moving == null) unawaited(_playOn(d));
                },
        ),
      for (final t in casts)
        _Spot(
          id: 'cast-${t.id}',
          icon: t.video ? Icons.cast_rounded : t.group ? Icons.speaker_group_rounded : Icons.speaker_rounded,
          name: t.name,
          about: tr('Google Cast'),
          brief: _apple ? tr('No Apple Music') : _spotify ? tr('Not on Spotify') : tr('Needs Spotify'),
          // Said here, not after a tap that fails.
          but: _apple ? tr('Not for Apple Music') : _spotify ? tr('Play to it once from Spotify') : tr('Needs Spotify'),
          onTap: () => t.video ? unawaited(chooseForTv(context, ref, t, on: VesopaCast.on == t, tills: widget.tills)) : playSay(context, _apple ? tr('Apple Music cannot play there from Go.') : _spotify ? tr('For music, play to it once from the Spotify app.') : tr('For music, connect Spotify.')),
        ),
      for (final d in echos)
        _Spot(
          id: 'echo-${echoKey(d)}',
          alexa: true,
          icon: Icons.speaker_rounded,
          name: '${d['name'] ?? 'Echo'}',
          about: 'Echo',
          brief: _apple ? tr('Ask Alexa on it') : _spotify ? tr('Not on Spotify') : tr('Needs Spotify'),
          but: _apple ? tr('Ask Alexa on it') : _spotify ? tr('Say "Alexa, Spotify Connect"') : tr('Needs Spotify'),
          onTap: () => unawaited(chooseForEcho(context, ref, d, widget.tills, widget.onEchos ?? _readEchos)),
        ),
    ];
    final apple = AppleMusicOnDevice.now.value;
    final playsHere = _apple && apple.title != null;
    final here = SpotifyOnDevice.supported || AudioRoutes.supported
        ? _Spot(
            id: 'here',
            icon: GoDevice.isTv ? Icons.tv_rounded : MediaQuery.sizeOf(context).shortestSide >= 600 ? Icons.tablet_rounded : Icons.smartphone_rounded,
            name: thisDevice(context),
            about: !_apple && apple.playing ? tr('Playing Apple Music') : r != null && r.kind != 'device' ? r.label('') : ios ? tr('Bluetooth or AirPlay') : tr('Its own speaker or Bluetooth'),
            brief: playsHere ? (apple.playing ? tr('Playing') : tr('Ready')) : apple.playing ? tr('Apple Music') : r != null && r.kind != 'device' ? r.name : tr('Speaker'),
            on: playsHere,
            moving: playsHere && apple.playing,
            busy: _moving == 'here',
            onTap: () {
              if (_moving != null) return;
              if (spotify) {
                unawaited(_playHere());
              } else {
                unawaited(showDeviceSpeaker(context));
              }
            },
            onPick: AudioRoutes.supported ? _pick : null,
          )
        : null;
    final total = spots.length + (here == null ? 0 : 1);
    final hint = _refused || widget.refused
        ? null
        : widget.connected && _devices != null && all.isEmpty && !_apple
            ? (SpotifyOnDevice.supported ? tr('No speakers are on. Play here through this device\'s Spotify app, or switch a speaker on.') : tr('No speakers are on. Open Spotify on one.'))
            : null;
    final said = _note ?? _error;
    void more() => unawaited(showPlaySpeakers(context, service: widget.service, connected: _spotify));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (said != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Semantics(liveRegion: true, child: Text(said, style: const TextStyle(fontSize: 16, height: 1.35, fontWeight: FontWeight.w600)))),
      if (hint != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(hint, style: TextStyle(fontSize: 16, height: 1.35, color: context.playQuiet))),
      LayoutBuilder(builder: (context, box) {
        final strip = widget.look == SpeakersLook.strip;
        final low = widget.look == SpeakersLook.low;
        final room = strip ? (box.maxWidth / (146 * context.playText.clamp(1.0, 1.6))).floor().clamp(3, 9) : 6;
        final cut = total > room;
        final shown = [...cut ? spots.take(room - 1 - (here == null ? 0 : 1)) : spots, ?here];
        final tiles = [
          for (final s in shown) strip ? _Tile(s) : _Line(s, small: low),
          if (cut) strip ? _Tile(_Spot(id: 'more', icon: Icons.more_horiz_rounded, name: tr('All speakers'), about: '$total', onTap: more)) : _Line(small: low, _Spot(id: 'more', icon: Icons.more_horiz_rounded, name: tr('All speakers ({0})', [total]), about: '', onTap: more)),
        ];
        if (low) {
          Widget line(List<Widget> some) => IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < 3; i++) ...[if (i > 0) VerticalDivider(width: 1, thickness: 1, color: context.playLine), Expanded(child: i < some.length ? some[i] : const SizedBox())],
                ]),
              );
          return PlayCard(child: Column(children: playRows(context, [line(tiles.take(3).toList()), if (tiles.length > 3) line(tiles.skip(3).toList())])));
        }
        return PlayCard(
          child: strip
              ? IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final (i, t) in tiles.indexed) ...[if (i > 0) VerticalDivider(width: 1, thickness: 1, color: context.playLine), Expanded(child: t)],
                  ]),
                )
              : Column(children: playRows(context, tiles)),
        );
      }),
    ]);
  }
}

/// One place the music can come out, as the page shows it.
class _Spot {
  const _Spot({required this.id, required this.icon, required this.name, required this.about, this.but, this.brief, this.alexa = false, this.on = false, this.moving = false, this.star = false, this.off = false, this.busy = false, required this.onTap, this.onPick});
  final String id, name, about;
  final IconData icon;

  /// What it cannot do just now, in a few words.
  final String? but;

  /// The same in two or three words, where there is one short line for it.
  final String? brief;
  final bool alexa, on, moving, star, off, busy;
  final VoidCallback? onTap;

  /// The system's own list of Bluetooth and AirPlay speakers.
  final VoidCallback? onPick;

  Widget mark(BuildContext context, double size) {
    if (busy) return SizedBox.square(dimension: size, child: Padding(padding: EdgeInsets.all(size * 0.15), child: const CircularProgressIndicator(strokeWidth: 3)));
    // Amazon's own mark, unaltered, on white.
    if (alexa) return Container(width: size + 14, height: size + 6, alignment: Alignment.center, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)), child: Image.asset('assets/play/alexa-logo.png', width: size + 10, height: size + 4, fit: BoxFit.contain, excludeFromSemantics: true));
    return Icon(icon, size: size, color: on ? _onLime : off ? context.playQuiet.withValues(alpha: 0.6) : context.playQuiet);
  }

  static const _onLime = Color(0xFF10120F);

  /// [brief]: one short line under the name, what it cannot do before what it is.
  Widget words(BuildContext context, {int lines = 2, bool brief = false}) {
    final about = brief ? this.brief ?? this.about : this.about;
    final quiet = TextStyle(fontSize: 15, height: 1.27, color: on ? _onLime : context.playQuiet);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text.rich(
        TextSpan(children: [TextSpan(text: name), if (star) WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: const EdgeInsets.only(left: 5), child: Icon(Icons.star_rounded, size: 18, color: on ? _onLime : context.playInk, semanticLabel: tr('Favourite'))))]),
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: brief ? 17 : 18, height: 1.2, fontWeight: FontWeight.w700, color: on ? _onLime : off ? context.playQuiet : null),
      ),
      if (about.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(about, maxLines: lines, overflow: TextOverflow.ellipsis, style: quiet)),
      if (!brief && but != null) Text(but!, maxLines: 3, overflow: TextOverflow.ellipsis, style: quiet),
    ]);
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.s);
  final _Spot s;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: s.onTap != null,
        selected: s.on,
        child: Material(
          key: ValueKey('speaker-${s.id}'),
          color: s.on ? Tp.brandLime : Colors.transparent,
          child: InkWell(
            onTap: s.onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 176),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 8, 16),
                child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    height: 52,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      s.mark(context, 42),
                      const Spacer(),
                      if (s.on) Padding(padding: const EdgeInsets.only(right: 8), child: PlayingBars(size: 30, colour: _Spot._onLime, moving: s.moving)),
                      if (!s.on && s.onPick != null) IconButton(constraints: const BoxConstraints.tightFor(width: 48, height: 48), tooltip: tr('Choose a Bluetooth or AirPlay speaker'), onPressed: s.onPick, icon: Icon(Icons.bluetooth_audio_rounded, color: context.playInk)),
                    ]),
                  ),
                  const SizedBox(height: 16),
                  s.words(context),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _Line extends StatelessWidget {
  const _Line(this.s, {this.small = false});
  final _Spot s;

  /// A third of a low page's width: one line each for the name and the rest.
  final bool small;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: s.onTap != null,
        selected: s.on,
        child: Material(
          key: ValueKey('speaker-${s.id}'),
          color: s.on ? Tp.brandLime : Colors.transparent,
          child: InkWell(
            onTap: s.onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: small ? 56 : 60),
              child: Padding(
                padding: small ? const EdgeInsets.fromLTRB(12, 4, 4, 4) : const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(children: [
                  SizedBox(width: small ? 36 : 46, child: Align(alignment: Alignment.centerLeft, child: s.mark(context, small ? 26 : 32))),
                  SizedBox(width: small ? 8 : 12),
                  Expanded(child: s.words(context, lines: small ? 1 : 2, brief: small)),
                  if (s.on) Padding(padding: EdgeInsets.symmetric(horizontal: small ? 4 : 8), child: PlayingBars(size: small ? 22 : 28, colour: _Spot._onLime, moving: s.moving)),
                  if (!s.on && s.onPick != null) IconButton(constraints: const BoxConstraints.tightFor(width: 48, height: 48), tooltip: tr('Choose a Bluetooth or AirPlay speaker'), onPressed: s.onPick, icon: Icon(Icons.bluetooth_audio_rounded, color: context.playInk)),
                  if (s.id == 'more') Icon(Icons.chevron_right_rounded, color: context.playQuiet),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// The cast speakers and Echos that Spotify's own list does not have already:
/// one thing in the room is one row. They are known by name, and a lone Echo
/// nobody has named is the lone Echo in Spotify's list.
@visibleForTesting
(List<CastTv>, List<Map<String, dynamic>>) apartFrom(List<Map<String, dynamic>> spotify, List<CastTv> casts, List<Map<String, dynamic>> echos) {
  final names = {for (final d in spotify) speakerName(d['name'])};
  final cast = [for (final t in casts) if (!names.contains(speakerName(t.name))) t];
  var echo = [for (final d in echos) if (!names.contains(speakerName(d['name']))) d];
  final taken = {for (final d in echos) speakerName(d['name'])};
  final theirs = spotify.where((d) => '${d['name']}'.toLowerCase().contains('echo') && !taken.contains(speakerName(d['name'])));
  if (echo.length == 1 && echo.single['named'] == false && theirs.length == 1) echo = [];
  return (cast, echo);
}

class _Part extends StatelessWidget {
  const _Part(this.text, {this.first = false});
  final String text;
  final bool first;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!first) Divider(height: 1, thickness: 1, color: context.playLine),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
          child: Semantics(header: true, child: Text(text, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: context.playQuiet))),
        ),
      ]);
}

class PlayBusy extends StatelessWidget {
  const PlayBusy({super.key});
  @override
  Widget build(BuildContext context) => const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5));
}

IconData routeIcon(String? kind) => switch (kind) {
      'bluetooth' => Icons.bluetooth_audio_rounded,
      'airplay' => Icons.airplay_rounded,
      'wired' => Icons.headphones_rounded,
      'hdmi' => Icons.tv_rounded,
      _ => Icons.speaker_rounded,
    };

/// This device's own speaker, in a sheet: Bluetooth, AirPlay (iPhone, iPad) or
/// the system's output switcher (Android).
Future<void> showDeviceSpeaker(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(thisDevice(ctx), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(tr('Apple Music and videos play here. Choose a Bluetooth or AirPlay speaker for them.'), style: TextStyle(fontSize: 16, color: ctx.playQuiet)),
            const SizedBox(height: 14),
            const DeviceSpeakerRow(),
          ]),
        ),
      ),
    );

/// One speaker, to open the others: the song's own, or this device's.
class SpeakerButton extends StatelessWidget {
  const SpeakerButton({super.key, required this.icon, required this.name, required this.onTap, this.volume});
  final IconData icon;
  final String name;
  final int? volume;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        hint: tr('Opens the speakers'),
        child: Material(
          color: context.playWell,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(children: [
                  Icon(icon, size: 24, color: context.playInk),
                  const SizedBox(width: 12),
                  Expanded(child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.5, child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)))),
                  if (volume != null) ...[
                    const SizedBox(width: 8),
                    Text('$volume', semanticsLabel: '${tr('Volume')} $volume%', style: TextStyle(fontSize: 17, color: context.playQuiet, fontFeatures: Tp.tabular)),
                  ],
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right_rounded, color: context.playQuiet),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// This device's speaker and volume: the speaker in use (Bluetooth, AirPlay,
/// the device itself), which opens the system's speaker picker, and a volume
/// line. The same on iPhone, iPad and Android.
class DeviceSpeakerRow extends StatelessWidget {
  const DeviceSpeakerRow({super.key});

  @override
  Widget build(BuildContext context) => SpeakerAndVolume(
        speaker: WithAudioRoute(
          builder: (context, r, again) => SpeakerButton(
            key: const ValueKey('device-speaker'),
            icon: routeIcon(r?.kind),
            name: r == null || r.kind == 'device' ? thisDevice(context) : r.label(''),
            onTap: () async {
              if (!await AudioRoutes.pick() && context.mounted) playSay(context, tr('Choose the speaker in this device\'s Settings, Bluetooth.'));
              Future<void>.delayed(const Duration(seconds: 2), again);
            },
          ),
        ),
        volume: const DeviceVolume(),
      );
}
