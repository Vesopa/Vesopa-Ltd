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
            SpeakersList(connected: connected, service: service, sheet: true, onDone: () => Navigator.pop(ctx)),
          ]),
        ),
      ),
    );

/// How loud the music is, and always here: the speaker Spotify plays on, or
/// this device while there is none. Still, with the reason, only when Spotify
/// says that speaker's volume cannot be changed. It answers at once, and
/// Spotify hears the last of a drag.
class PlayVolume extends ConsumerWidget {
  const PlayVolume({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playNowProvider);
    final d = now.device;
    if (d == null) return const DeviceVolume(named: true);
    return PlayLoudness(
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
  const DeviceVolume({super.key, this.named = false});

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
class SpeakersList extends ConsumerStatefulWidget {
  const SpeakersList({super.key, required this.connected, this.refused = false, this.service = 'spotify', this.sheet = false, this.echos, this.tills = const [], this.onEchos, this.onDone});

  /// Spotify is connected, and accepts the account.
  final bool connected;
  final bool refused;

  /// 'spotify' or 'apple': what each row can be asked to play.
  final String service;

  /// In the sheet every speaker is listed; on the page the first few.
  final bool sheet;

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
  static const _few = 5; // Spotify's on the page; the sheet has them all
  static const _fewer = 3; // cast speakers, and Echos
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
    if (widget.sheet && VesopaCast.supported) unawaited(VesopaCast.find());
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
    final wrong = _apple && !active; // it can play Spotify, not what is chosen
    return PlayRow(
      key: ValueKey('speaker-${d['id']}'),
      icon: speakerIcon('${d['type']}'),
      title: '${d['name']}',
      about: wrong ? tr('Plays Spotify, not Apple Music') : asleep ? tr('Asleep') : shut ? tr('Only its own app can change it') : _kind(d),
      star: d['favourite'] == true,
      lit: active,
      trailing: _moving == '${d['id']}'
          ? const PlayBusy()
          : active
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
    List<T> few<T>(List<T> list, int n) => widget.sheet || list.length <= n + 1 ? list : list.take(n).toList();
    final shown = few(all, _few), someCasts = few(casts, _fewer), someEchos = few(echos, _fewer);
    final total = all.length + casts.length + echos.length;
    final more = total - shown.length - someCasts.length - someEchos.length;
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
      for (final d in shown) _speaker(d),
    ];
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_note != null) Semantics(liveRegion: true, child: words(_note!, colour: Theme.of(context).colorScheme.onSurface)),
      ...playRows(context, here),
      _Part(tr('Spotify speakers'), first: here.isEmpty),
      ...playRows(context, spotify),
      if (casts.isNotEmpty) ...[_Part(tr('Google Cast')), ...playRows(context, [for (final t in someCasts) _cast(t)])],
      if (echos.isNotEmpty) ...[_Part(tr('Echos')), ...playRows(context, [for (final d in someEchos) _echo(d)])],
      if (more > 0) ...[
        Divider(height: 1, thickness: 1, color: context.playLine),
        PlayRow(
          icon: Icons.more_horiz_rounded,
          title: tr('All speakers ({0})', [total]),
          trailing: Icon(Icons.chevron_right_rounded, color: context.playQuiet),
          onTap: () => showPlaySpeakers(context, service: widget.service, connected: _spotify),
        ),
      ],
      const SizedBox(height: 4),
    ]);
  }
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
