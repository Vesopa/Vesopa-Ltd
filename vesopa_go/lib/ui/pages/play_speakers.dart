// Where the music plays: the speakers the venue's Spotify can use, Echos with
// no screen, and this device with its own Bluetooth and AirPlay speakers. On
// the page as a card, and in a sheet from the song's speaker row.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../../play/audio_route.dart';
import '../../play/play_state.dart';
import '../../play/spotify_device.dart';
import '../theme.dart';
import '../tv.dart';
import 'play_bits.dart';
import 'play_screens.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// "This iPad", and the like.
String thisDevice(BuildContext context) {
  if (GoDevice.isTv) return tr('This TV');
  final big = MediaQuery.sizeOf(context).shortestSide >= 600;
  if (Theme.of(context).platform == TargetPlatform.iOS) return big ? tr('This iPad') : tr('This iPhone');
  return big ? tr('This tablet') : tr('This phone');
}

/// The speakers, in a bottom sheet with their volume.
Future<void> showPlaySpeakers(BuildContext context) => showModalBottomSheet<void>(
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
                const PlayVolume(),
              ]),
            ),
            SpeakersList(connected: true, sheet: true, onDone: () => Navigator.pop(ctx)),
          ]),
        ),
      ),
    );

/// How loud the venue's speaker is: it answers at once, and Spotify hears the
/// last of a drag. Nothing while no speaker that can be turned down is on.
class PlayVolume extends ConsumerWidget {
  const PlayVolume({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playNowProvider);
    if (now.device == null || now.device!['supports_volume'] == false) return const SizedBox.shrink();
    return Row(children: [
      Icon(Icons.volume_up_rounded, size: 24, color: context.playQuiet),
      const SizedBox(width: 12),
      Expanded(
        child: PlaySlider(
          key: const ValueKey('play-volume'),
          label: tr('Volume'),
          words: (v) => '${v.round()}%',
          value: (now.volume ?? 0).toDouble(),
          max: 100,
          onChanged: (v) => ref.read(playNowProvider.notifier).setVolume(v.round()),
        ),
      ),
      const SizedBox(width: 12),
      ExcludeSemantics(child: Text('${now.volume ?? '–'}', style: TextStyle(fontSize: 16, color: context.playQuiet, fontFeatures: Tp.tabular))),
    ]);
  }
}

class SpeakersList extends ConsumerStatefulWidget {
  const SpeakersList({super.key, required this.connected, this.sheet = false, this.echos = const [], this.onEchos, this.onDone});

  /// Spotify is connected: without it only this device and the Echos are here.
  final bool connected;

  /// In the sheet every speaker is listed; on the page the first few.
  final bool sheet;

  /// The Echos with no screen, and reading them again.
  final List<Map<String, dynamic>> echos;
  final Future<void> Function()? onEchos;

  /// The music has moved: the sheet closes.
  final VoidCallback? onDone;

  @override
  ConsumerState<SpeakersList> createState() => _SpeakersListState();
}

class _SpeakersListState extends ConsumerState<SpeakersList> {
  static const _few = 5;
  List<Map<String, dynamic>>? _devices;
  AudioRoute? _route;
  String? _error;
  String? _moving;
  Timer? _live;

  @override
  void initState() {
    super.initState();
    _load();
    // Kept up to date while open: no refresh button (owner, 2026-12-20).
    _live = Timer.periodic(const Duration(seconds: 4), (_) => _load());
  }

  @override
  void didUpdateWidget(SpeakersList old) {
    super.didUpdateWidget(old);
    if (widget.connected && !old.connected) _load();
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    unawaited(AudioRoutes.current().then((r) {
      if (mounted && r != null) setState(() => _route = r);
    }));
    if (!widget.connected) return;
    try {
      final d = await ref.read(apiProvider).getJson('/till/play/spotify/devices');
      if (mounted) setState(() { _devices = playList(d['devices']); _error = null; });
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _playOn(Map<String, dynamic> d) async {
    setState(() { _moving = '${d['id']}'; _error = null; });
    final why = await playOnSpeaker(context, ref, d);
    if (!mounted) return;
    setState(() { _moving = null; _error = why == null || why.isEmpty ? null : why; });
    if (why == null && widget.onDone != null) {
      widget.onDone!();
    } else {
      unawaited(_load());
    }
  }

  /// Spotify's SDK: this device's Spotify app plays (and shows as a speaker).
  Future<void> _playHere() async {
    setState(() { _moving = 'here'; _error = null; });
    final why = await ref.read(playNowProvider.notifier).playHere();
    if (!mounted) return;
    setState(() { _moving = null; _error = why; });
    if (why != null) return;
    playSay(context, tr('Playing on this device through Spotify.'));
    widget.onDone?.call();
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
    return PlayRow(
      key: ValueKey('speaker-${d['id']}'),
      icon: speakerIcon('${d['type']}'),
      title: '${d['name']}',
      about: asleep ? tr('Asleep') : shut ? tr('Only its own app can change it') : _kind(d),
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
              : asleep
                  ? WakeButton(onPressed: _moving == null ? () => _playOn(d) : null)
                  : shut
                      ? null
                      : _here(context),
      onTap: active || shut || _moving != null ? null : () => _playOn(d),
    );
  }

  static Widget _here(BuildContext context) => Text(tr('Play here'), style: TextStyle(fontSize: 16, color: context.playQuiet));

  Widget _thisDevice() {
    final spotify = widget.connected && SpotifyOnDevice.supported;
    final r = _route;
    return PlayRow(
      key: const ValueKey('speaker-here'),
      icon: routeIcon(r?.kind),
      title: thisDevice(context),
      about: r != null && r.kind != 'device' ? r.label('') : Theme.of(context).platform == TargetPlatform.iOS ? tr('Bluetooth or AirPlay') : tr('Its own speaker or Bluetooth'),
      trailing: _moving == 'here'
          ? const PlayBusy()
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (spotify) _here(context),
              if (AudioRoutes.supported) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: tr('Choose a Bluetooth or AirPlay speaker'),
                  onPressed: () => showDeviceSpeaker(context),
                  icon: Icon(Icons.bluetooth_audio_rounded, color: context.playInk),
                ),
              ],
            ]),
      onTap: _moving != null ? null : spotify ? _playHere : () => showDeviceSpeaker(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget words(String text, {Color? colour}) => Padding(
          padding: const EdgeInsets.all(16),
          child: Text(text, style: TextStyle(fontSize: 16, color: colour ?? context.playQuiet)),
        );
    final all = _devices ?? const [];
    final shown = widget.sheet || all.length <= _few + 1 ? all : all.take(_few).toList();
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: playRows(context, [
      if (_error != null) Semantics(liveRegion: true, child: words(_error!, colour: Theme.of(context).colorScheme.onSurface)),
      if (!widget.connected) words(tr('Connect Spotify to choose a speaker.')),
      if (widget.connected && _devices == null && _error == null) const Padding(padding: EdgeInsets.all(20), child: Center(child: PlayBusy())),
      if (widget.connected && _devices != null && all.isEmpty)
        words(SpotifyOnDevice.supported ? tr('No speakers are on. Play here through this device\'s Spotify app, or switch a speaker on.') : tr('No speakers are on. Open Spotify on one.')),
      for (final d in shown) _speaker(d),
      if (shown.length < all.length)
        PlayRow(
          icon: Icons.more_horiz_rounded,
          title: tr('All speakers ({0})', [all.length]),
          trailing: Icon(Icons.chevron_right_rounded, color: context.playQuiet),
          onTap: () => showPlaySpeakers(context),
        ),
      for (final d in widget.echos)
        PlayRow(
          key: ValueKey('speaker-echo-${d['id']}'),
          icon: Icons.speaker_rounded,
          title: '${d['name'] ?? 'Echo'}',
          about: echoDoes(d),
          lit: echoOn(d),
          trailing: echoOn(d) ? const OnNow() : Icon(Icons.chevron_right_rounded, color: context.playQuiet),
          onTap: () => chooseForEcho(context, ref, d, const [], widget.onEchos ?? () async {}),
        ),
      if (SpotifyOnDevice.supported || AudioRoutes.supported) _thisDevice(),
    ]));
  }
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
class DeviceSpeakerRow extends StatefulWidget {
  const DeviceSpeakerRow({super.key});
  @override
  State<DeviceSpeakerRow> createState() => _DeviceSpeakerRowState();
}

class _DeviceSpeakerRowState extends State<DeviceSpeakerRow> {
  AudioRoute? _route;
  double? _drag;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _read();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _read());
  }

  Future<void> _read() async {
    final r = await AudioRoutes.current();
    if (mounted && _drag == null) setState(() => _route = r);
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AudioRoutes.supported) return const SizedBox.shrink();
    final r = _route;
    final volume = _drag ?? r?.volume;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SpeakerButton(
        key: const ValueKey('device-speaker'),
        icon: routeIcon(r?.kind),
        name: r == null ? tr('Choose a speaker') : r.kind == 'device' ? thisDevice(context) : r.label(''),
        onTap: () async {
          if (!await AudioRoutes.pick() && context.mounted) playSay(context, tr('Choose the speaker in this device\'s Settings, Bluetooth.'));
          Future<void>.delayed(const Duration(seconds: 2), _read);
        },
      ),
      if (volume != null)
        Row(children: [
          Icon(Icons.volume_up_rounded, color: context.playQuiet),
          const SizedBox(width: 12),
          Expanded(child: PlaySlider(
            label: tr('Volume'),
            words: (v) => '${(v * 100).round()}%',
            value: volume,
            max: 1,
            onChanged: (v) => setState(() => _drag = v),
            onChangeEnd: (v) async {
              await AudioRoutes.setVolume(v);
              if (mounted) setState(() => _drag = null);
              _read();
            },
          )),
          const SizedBox(width: 12),
          ExcludeSemantics(child: Text('${(volume * 100).round()}', style: TextStyle(fontSize: 16, color: context.playQuiet, fontFeatures: Tp.tabular))),
        ]),
    ]);
  }
}
