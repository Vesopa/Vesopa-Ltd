// The music card of Vesopa Play: Spotify or Apple Music, the song with its
// cover, a line to move through it, the buttons, and how loud.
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
import '../../play/play_state.dart';
import '../theme.dart';
import 'play_bits.dart';
import 'play_screens.dart' show speakerIcon;
import 'play_speakers.dart';
import 'package:vesopa_go/l10n/tr.dart';

class MusicCard extends StatelessWidget {
  const MusicCard({
    super.key,
    required this.status,
    required this.service,
    required this.wide,
    required this.onService,
    required this.onChanged,
    required this.onConnectSpotify,
    required this.onOtherPhone,
    required this.onAppleWeb,
  });

  /// GET /till/play/status.
  final Map<String, dynamic> status;

  /// 'spotify' or 'apple'.
  final String service;

  /// The cover beside the song and the volume below; else the phone's order.
  final bool wide;
  final ValueChanged<String> onService;
  final Future<void> Function() onChanged;
  final VoidCallback onConnectSpotify;
  final VoidCallback onOtherPhone;
  final VoidCallback onAppleWeb;

  bool _set(String who, String what) => (status[who] as Map?)?[what] == true;

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (service == 'apple') {
      body = _set('configured', 'apple') && AppleMusicOnDevice.native
          ? _ApplePlayer(wide: wide, connected: _set('apple', 'connected'), onConnected: onChanged, top: _top)
          : _appleElsewhere(context);
    } else if (!_set('configured', 'spotify')) {
      body = _words(context, [Text(tr('Not set up on this back office yet.'))]);
    } else if (!_set('spotify', 'connected')) {
      body = _words(context, [
        Text((status['spotify'] as Map?)?['status'] == 'expired' ? tr('Spotify asked to be connected again.') : tr('Connect the venue\'s Spotify Premium account to choose music and speakers from here.')),
        const SizedBox(height: 18),
        SpotifyConnectButton(onPressed: onConnectSpotify),
        const SizedBox(height: 6),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: context.playInk, minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 8), textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
          onPressed: onOtherPhone,
          child: Text(tr('Use another phone instead')),
        ),
      ]);
    } else {
      body = _SpotifyPlayer(wide: wide, premium: (status['spotify'] as Map?)?['premium'] != false, top: _top);
    }
    return PlayCard(padding: EdgeInsets.all(wide ? 22 : 16), child: body);
  }

  /// The switch, with the link back to the song's own service beside it.
  Widget _top(BuildContext context, {Widget? link}) {
    final choose = _ServiceSwitch(service: service, onPick: onService, wide: wide);
    if (!wide) return choose;
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Flexible(child: choose), if (link != null) ...[const SizedBox(width: 16), link]]);
  }

  Widget _words(BuildContext context, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _top(context),
        const SizedBox(height: 20),
        DefaultTextStyle.merge(style: const TextStyle(fontSize: 17, height: 1.35), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)),
      ]);

  Widget _appleElsewhere(BuildContext context) {
    final ready = _set('configured', 'apple');
    return _words(context, [
      Text(!ready
          ? tr('Not set up on this back office yet.')
          : _set('apple', 'connected')
              ? tr('Connected. Apple Music plays on the device where it is open. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.')
              : tr('Connect the venue\'s Apple Music subscription on the device that plays.')),
      if (ready) ...[
        const SizedBox(height: 18),
        FilledButton(onPressed: onAppleWeb, child: Text(tr('Open Apple Music player'))),
      ],
    ]);
  }
}

/// Spotify | Apple Music, each by its own mark, as both ask.
class _ServiceSwitch extends StatelessWidget {
  const _ServiceSwitch({required this.service, required this.onPick, required this.wide});
  final String service;
  final ValueChanged<String> onPick;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    Widget key(String id, String name, Widget mark) {
      final on = service == id;
      final fill = on ? (context.goDark ? const Color(0xFF3C3C37) : Colors.white) : Colors.transparent;
      final button = Semantics(
        container: true,
        button: true,
        selected: on,
        label: name,
        excludeSemantics: true,
        onTap: () => onPick(id),
        child: Material(
          key: ValueKey('service-$id'),
          color: fill,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onPick(id),
            child: Container(
              height: 48,
              padding: EdgeInsets.symmetric(horizontal: wide ? 20 : 10),
              alignment: wide ? null : Alignment.center,
              child: FittedBox(fit: BoxFit.scaleDown, child: mark),
            ),
          ),
        ),
      );
      return wide ? Flexible(child: button) : Expanded(child: button);
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: context.playWell, borderRadius: BorderRadius.circular(16)),
      child: Row(mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max, children: [
        key('spotify', tr('Spotify'), spotifyLogo(context, height: 24)),
        const SizedBox(width: 4),
        key('apple', tr('Apple Music'), Row(mainAxisSize: MainAxisSize.min, children: [
          Image.asset('assets/play/apple-music-icon.png', width: 26, height: 26),
          const SizedBox(width: 9),
          Text(tr('Apple Music'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ])),
      ]),
    );
  }
}

/// "Open in Spotify", "Listen on Apple Music".
Widget _link(BuildContext context, String words, String url) => Semantics(
      link: true,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: context.playInk,
          padding: EdgeInsets.zero,
          minimumSize: const Size(48, 48),
          alignment: Alignment.centerLeft,
          textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w600, decoration: TextDecoration.underline),
        ),
        onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
        child: Text(words),
      ),
    );

/// The song, laid out for the room there is. Both services use it.
class _Player extends StatelessWidget {
  const _Player({required this.wide, required this.top, required this.image, required this.title, this.about, this.link, this.notice, this.loading = false, this.seek, this.buttons, this.foot});
  final bool wide;
  final Widget Function(BuildContext context, {Widget? link}) top;
  final String? image;

  /// The song; null while nothing plays, and [about] then says what to do.
  final String? title;
  final String? about;
  final Widget? link;
  final Widget? notice;
  final bool loading;
  final Widget? seek;
  final Widget? buttons;
  final Widget? foot;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final large = context.playText > 1.5;
        final song = title;
        Widget words(double size, double second) => MediaQuery.withClampedTextScaling(
              // Large already: at 200% it would leave three letters a line.
              maxScaleFactor: 1.5,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(song ?? tr('Nothing playing'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, letterSpacing: -size / 48, height: 1.1)),
                if ((about ?? '').isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(about!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: second, height: 1.25, color: context.playQuiet)),
                ],
              ]),
            );
        final cover = song == null ? null : tr('Cover of {0}', [song]);
        if (!wide) {
          final art = playArt(image, large ? 160 : 112, loading: loading, corner: 6, label: cover);
          final about = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [words(25, 17), if (link != null) link! else const SizedBox(height: 4)]);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            top(context),
            const SizedBox(height: 14),
            if (large) ...[Align(alignment: Alignment.centerLeft, child: art), const SizedBox(height: 12), about] else Row(children: [art, const SizedBox(width: 16), Expanded(child: about)]),
            if (notice != null) ...[const SizedBox(height: 8), notice!],
            if (seek != null) ...[const SizedBox(height: 4), seek!],
            if (buttons != null) ...[SizedBox(height: seek == null ? 14 : 2), buttons!],
            if (foot != null) ...[const SizedBox(height: 14), foot!],
          ]);
        }
        // Never so tall that the buttons leave a TV's or a turned phone's page.
        final size = (box.maxWidth * 0.43).clamp(140.0, math.max(150.0, math.min(400.0, MediaQuery.sizeOf(context).height * 0.38))).toDouble();
        final small = box.maxWidth - size < 330;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          top(context, link: link),
          const SizedBox(height: 18),
          Row(children: [
            playArt(image, size, loading: loading, corner: 8, label: cover),
            const SizedBox(width: 24),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                words(small ? 28 : box.maxWidth > 900 ? 44 : 36, small ? 17 : box.maxWidth > 900 ? 22 : 19),
                if (notice != null) ...[const SizedBox(height: 8), notice!],
                if (seek != null) ...[const SizedBox(height: 6), seek!],
                if (buttons != null) ...[SizedBox(height: seek == null ? 18 : 4), buttons!],
              ]),
            ),
          ]),
          if (foot != null) ...[const SizedBox(height: 10), foot!],
        ]);
      });
}

/// Where the song is, with its times.
class _Seek extends StatelessWidget {
  const _Seek({required this.at, required this.of, required this.onChanged, required this.onChangeEnd});

  /// In milliseconds.
  final int at, of;
  final ValueChanged<double> onChanged, onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 15, color: context.playQuiet, fontFeatures: Tp.tabular);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Row(children: [
        ExcludeSemantics(child: Text(playClock(at.clamp(0, of)), style: style)),
        const SizedBox(width: 12),
        Expanded(
          child: PlaySlider(
            key: const ValueKey('play-seek'),
            label: tr('Place in the song'),
            words: (v) => tr('{0} of {1}', [playClock(v.round()), playClock(of)]),
            value: at.toDouble(),
            max: of.toDouble(),
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
        const SizedBox(width: 12),
        ExcludeSemantics(child: Text(playClock(of), style: style)),
      ]),
    );
  }
}

/// Back, play or pause (large, in Vesopa's lime), next, and the heart.
class _Buttons extends StatelessWidget {
  const _Buttons({required this.playing, required this.onBack, required this.onPlay, required this.onNext, this.like, this.centred = false});
  final bool playing;
  final VoidCallback onBack, onPlay, onNext;
  final Widget? like;
  final bool centred;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final others = like == null ? 2 : 3;
        final tight = box.maxWidth < 72 + others * (56 + 8);
        final side = tight ? 48.0 : 56.0;
        final main = tight ? 64.0 : 72.0;
        final gap = ((box.maxWidth - main - others * side) / others).clamp(0.0, 18.0);
        Widget key(IconData icon, String name, VoidCallback go) => SizedBox.square(
              dimension: side,
              child: IconButton(iconSize: 34, padding: EdgeInsets.zero, style: IconButton.styleFrom(foregroundColor: context.goText), tooltip: name, onPressed: go, icon: Icon(icon)),
            );
        return Row(mainAxisAlignment: centred ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
          key(Icons.skip_previous_rounded, tr('Back one song'), onBack),
          SizedBox(width: gap),
          SizedBox.square(
            dimension: main,
            child: IconButton.filled(
              key: const ValueKey('play-toggle'),
              style: IconButton.styleFrom(backgroundColor: Tp.brandLime, foregroundColor: GoPalette.lime.on),
              iconSize: 40,
              padding: EdgeInsets.zero,
              tooltip: playing ? tr('Pause') : tr('Play'),
              onPressed: onPlay,
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
          ),
          SizedBox(width: gap),
          key(Icons.skip_next_rounded, tr('Next song'), onNext),
          if (like != null) ...[SizedBox(width: gap), SizedBox.square(dimension: side, child: like)],
        ]);
      });
}

class _SpotifyPlayer extends ConsumerStatefulWidget {
  const _SpotifyPlayer({required this.wide, required this.premium, required this.top});
  final bool wide;
  final bool premium;
  final Widget Function(BuildContext context, {Widget? link}) top;
  @override
  ConsumerState<_SpotifyPlayer> createState() => _SpotifyPlayerState();
}

class _SpotifyPlayerState extends ConsumerState<_SpotifyPlayer> {
  double? _drag;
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
      if (mounted) playSay(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(playNowProvider);
    final n = ref.read(playNowProvider.notifier);
    final item = now.item;
    final device = now.device;
    final dur = now.durationMs;
    final at = _drag?.round() ?? now.positionAt(DateTime.now());
    final volume = device != null && device['supports_volume'] != false ? now.volume : null;
    return _Player(
      wide: widget.wide,
      top: widget.top,
      image: item?['image'] as String?,
      title: item == null ? null : '${item['name']}',
      about: item != null
          ? ((item['artists'] as List?) ?? const []).join(', ')
          : device == null
              ? tr('Choose a playlist and a speaker.')
              : tr('Choose a playlist. It plays on {0}.', [device['name']]),
      link: item?['link'] == null ? null : _link(context, tr('Open in Spotify'), '${item!['link']}'),
      notice: widget.premium ? null : Text(tr('This account is not Premium: Spotify does not let it be controlled.'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: context.goDark ? const Color(0xFFFF8A8D) : const Color(0xFFB3261E))),
      seek: item == null || dur <= 0
          ? null
          : _Seek(
              at: at,
              of: dur,
              onChanged: (v) => setState(() => _drag = v),
              onChangeEnd: (v) {
                setState(() => _drag = null);
                _guard(() => n.seek(v.round()));
              },
            ),
      buttons: _Buttons(
        playing: now.playing,
        onBack: () => _guard(n.previous),
        onPlay: () => _guard(n.toggle),
        onNext: () => _guard(n.next),
        like: item?['id'] == null ? null : LikeButton(id: '${item!['id']}', size: 28),
        centred: !widget.wide,
      ),
      // On a phone the speaker stands for them all; wider, they are beside.
      foot: widget.wide
          ? const PlayVolume()
          : SpeakerButton(
              key: const ValueKey('play-speaker'),
              icon: speakerIcon('${device?['type'] ?? ''}'),
              name: device == null ? tr('Choose a speaker') : '${device['name']}',
              volume: volume,
              onTap: () => showPlaySpeakers(context),
            ),
    );
  }
}

/// Apple Music played inside Go on iPhone and iPad with Apple's MusicKit:
/// Apple's own sign-in, search on the venue's account, and the song with a
/// slider, back / play / next. iOS adds the lock screen controls and AirPlay.
class _ApplePlayer extends ConsumerStatefulWidget {
  const _ApplePlayer({required this.wide, required this.connected, required this.onConnected, required this.top});
  final bool wide;
  final Widget Function(BuildContext context, {Widget? link}) top;
  final bool connected;
  final Future<void> Function() onConnected;
  @override
  ConsumerState<_ApplePlayer> createState() => _ApplePlayerState();
}

class _ApplePlayerState extends ConsumerState<_ApplePlayer> {
  AppleMusicState _s = const AppleMusicState();
  Timer? _poll;
  double? _drag;
  // The place the person dropped the slider: held until Apple Music reports
  // it, so the slider never jumps back (owner, 2026-12-20).
  double? _seekTo;
  DateTime? _seekAt;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    AppleMusicOnDevice.pending.addListener(_changed);
    _poll = Timer.periodic(const Duration(seconds: 1), (_) async {
      final s = await AppleMusicOnDevice.state();
      if (!mounted) return;
      if (_seekTo != null && (DateTime.now().difference(_seekAt!) > const Duration(seconds: 4) || (s.time - _seekTo!).abs() < 2.5)) _seekTo = null;
      final p = AppleMusicOnDevice.pending.value;
      if (p != null && s.playing && s.title != null) AppleMusicOnDevice.pending.value = null;
      setState(() => _s = s);
    });
  }

  void _changed() { if (mounted) setState(() {}); }

  @override
  void dispose() {
    _poll?.cancel();
    AppleMusicOnDevice.pending.removeListener(_changed);
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      final api = ref.read(apiProvider);
      final dev = await api.getJson('/till/play/apple/developer-token');
      final r = await AppleMusicOnDevice.authorize(dev['token'] as String);
      // 'authorized', or an older build's 'Status.authorized'.
      if (!'${r['status']}'.toLowerCase().endsWith('authorized')) {
        if (mounted) playSay(context, tr('Apple Music was not allowed ({0}). Allow it in Settings > Vesopa Go > Media & Apple Music.', [r['status']]));
        return;
      }
      final token = r['userToken'] as String?;
      if (token != null && token.isNotEmpty) await api.post('/till/play/apple/token', {'music_user_token': token});
      if (r['canPlay'] == false && mounted) playSay(context, tr('This Apple ID has no Apple Music subscription, so songs cannot play.'));
      await widget.onConnected();
    } on TapApiError catch (e) {
      if (mounted) playSay(context, e.message);
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.message ?? tr('Apple Music did not connect.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _do(Future<void> Function() f) async {
    try {
      await f();
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.message ?? tr('Apple Music could not do that.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (!widget.connected) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        widget.top(context),
        const SizedBox(height: 20),
        Text(tr('Connect the venue\'s Apple Music subscription. It plays on this device; send it to speakers with AirPlay.'), style: const TextStyle(fontSize: 17, height: 1.35)),
        const SizedBox(height: 18),
        FilledButton(onPressed: _busy ? null : _connect, child: Text(_busy ? tr('Connecting…') : tr('Connect Apple Music'))),
      ]);
    }
    final pending = AppleMusicOnDevice.pending.value;
    final pos = (_drag ?? _seekTo ?? s.time).clamp(0, s.duration > 0 ? s.duration : 1).toDouble();
    final starting = pending != null && s.title == null;
    final image = pending?['image'] as String? ?? s.image ?? AppleMusicOnDevice.artFor(s.title);
    return _Player(
      wide: widget.wide,
      top: widget.top,
      image: image,
      loading: pending != null,
      title: starting ? '${pending['name'] ?? ''}' : s.title,
      about: starting ? tr('Starting on Apple Music…') : s.title == null ? tr('Search to choose a song, album or playlist.') : s.subtitle,
      link: s.link == null ? null : _link(context, tr('Listen on Apple Music'), s.link!),
      seek: s.title == null || s.duration <= 0
          ? null
          : _Seek(
              at: (pos * 1000).round(),
              of: (s.duration * 1000).round(),
              onChanged: (v) => setState(() => _drag = v / 1000),
              onChangeEnd: (v) {
                setState(() { _drag = null; _seekTo = v / 1000; _seekAt = DateTime.now(); });
                _do(() => AppleMusicOnDevice.seek(v / 1000));
              },
            ),
      buttons: s.title == null
          ? null
          : _Buttons(
              playing: s.playing,
              onBack: () => _do(AppleMusicOnDevice.previous),
              onPlay: () => _do(s.playing ? AppleMusicOnDevice.pause : AppleMusicOnDevice.resume),
              onNext: () => _do(AppleMusicOnDevice.next),
              centred: !widget.wide,
            ),
      // Where it plays and how loud: Apple's speaker picker (AirPlay,
      // Bluetooth) and this device's volume (owner, 2026-12-20).
      foot: s.title == null ? null : const DeviceSpeakerRow(),
    );
  }
}

/// "Connect with Spotify". Spotify's design guidelines give no sign-in button,
/// so this is the official full logo, green on black (the green logo is only
/// allowed on black or white), unaltered, after plain words.
class SpotifyConnectButton extends StatelessWidget {
  const SpotifyConnectButton({required this.onPressed, this.words = 'Connect with', super.key});
  final VoidCallback onPressed;
  final String words;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: tr('{0} Spotify', [words]),
        child: Material(
          color: Colors.black,
          shape: const StadiumBorder(side: BorderSide(color: Color(0xFF2A2A2A))),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(words, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 16)),
                const SizedBox(width: 10),
                spotifyMark('logo-green', height: 28, label: tr('Spotify')),
              ]),
            ),
          ),
        ),
      );
}
