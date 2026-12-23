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
import '../../play/play_trouble.dart';
import '../theme.dart';
import 'play_bits.dart';
import 'play_controls.dart';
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
    required this.onChangeSpotify,
    required this.onDisconnectApple,
    required this.onLibrary,
    this.refused = false,
    this.playlists = const [],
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

  /// Another Spotify account; and Apple Music taken off the venue.
  final VoidCallback onChangeSpotify;
  final VoidCallback onDisconnectApple;
  final VoidCallback onLibrary;

  /// Spotify does not accept the account that signed in.
  final bool refused;

  /// The playlists of the service in use: Play starts one when nothing is on.
  final List<Map<String, dynamic>> playlists;

  bool _set(String who, String what) => (status[who] as Map?)?[what] == true;

  @override
  Widget build(BuildContext context) {
    final Widget body;
    final spotify = (status['spotify'] as Map?) ?? const {};
    final account = '${spotify['account'] ?? ''}';
    if (service == 'apple') {
      body = _set('configured', 'apple') && AppleMusicOnDevice.native
          ? _ApplePlayer(wide: wide, connected: _set('apple', 'connected'), onConnected: onChanged, top: _top, playlists: playlists, onLibrary: onLibrary, onDisconnect: onDisconnectApple)
          : _appleElsewhere(context);
    } else if (!_set('configured', 'spotify')) {
      body = _words(context, [Text(tr('Not set up on this back office yet.'))]);
    } else if (!refused && !_set('spotify', 'connected')) {
      body = _words(context, [
        Text(spotify['status'] == 'expired' ? tr('Spotify asked to be connected again.') : tr('Connect the venue\'s Spotify Premium account to choose music and speakers from here.')),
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
      body = _SpotifyPlayer(
        wide: wide,
        premium: spotify['premium'] != false,
        refused: refused,
        account: account,
        playlists: playlists,
        onLibrary: onLibrary,
        onChange: onChangeSpotify,
        onTryAgain: () => unawaited(onChanged()),
        top: _top,
      );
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
  const _Player({required this.wide, required this.top, required this.image, required this.title, this.about, this.link, this.like, this.notice, this.loading = false, required this.seek, required this.buttons, required this.foot});
  final bool wide;
  final Widget Function(BuildContext context, {Widget? link}) top;
  final String? image;

  /// The song; null while nothing plays, and [about] then says what to do.
  final String? title;
  final String? about;
  final Widget? link;
  final Widget? like;
  final Widget? notice;
  final bool loading;

  /// Always here, whatever plays (owner, 2026-12-23): a control that cannot
  /// work just now says why.
  final Widget seek, buttons, foot;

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
          final about = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            words(25, 17),
            if (link != null || like != null) Row(children: [if (link != null) Flexible(child: link!), const Spacer(), ?like]) else const SizedBox(height: 4),
          ]);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            top(context),
            const SizedBox(height: 14),
            if (large) ...[Align(alignment: Alignment.centerLeft, child: art), const SizedBox(height: 12), about] else Row(children: [art, const SizedBox(width: 16), Expanded(child: about)]),
            if (notice != null) ...[const SizedBox(height: 12), notice!],
            const SizedBox(height: 4),
            seek,
            const SizedBox(height: 2),
            buttons,
            const SizedBox(height: 14),
            foot,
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
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: words(small ? 28 : box.maxWidth > 900 ? 44 : 34, small ? 17 : box.maxWidth > 900 ? 22 : 19)),
                  if (like != null) ...[const SizedBox(width: 8), like!],
                ]),
                const SizedBox(height: 6),
                seek,
                const SizedBox(height: 4),
                buttons,
              ]),
            ),
          ]),
          if (notice != null) ...[const SizedBox(height: 16), notice!],
          const SizedBox(height: 14),
          foot,
        ]);
      });
}

class _SpotifyPlayer extends ConsumerStatefulWidget {
  const _SpotifyPlayer({required this.wide, required this.premium, required this.refused, required this.account, required this.playlists, required this.onLibrary, required this.onChange, required this.onTryAgain, required this.top});
  final bool wide;
  final bool premium;
  final bool refused;
  final String account;
  final List<Map<String, dynamic>> playlists;
  final VoidCallback onLibrary, onChange, onTryAgain;
  final Widget Function(BuildContext context, {Widget? link}) top;
  @override
  ConsumerState<_SpotifyPlayer> createState() => _SpotifyPlayerState();
}

class _SpotifyPlayerState extends ConsumerState<_SpotifyPlayer> {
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

  /// Play with nothing on: what this device played last, else the first
  /// playlist, else whatever Spotify still has, else the library to choose from.
  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    final n = ref.read(playNowProvider.notifier);
    await _guard(() async {
      final uri = n.last ?? widget.playlists.map((p) => '${p['uri'] ?? ''}').where((u) => u.isNotEmpty).firstOrNull;
      if (uri != null) return n.play(uri);
      await n.toggle();
      if (mounted && !ref.read(playNowProvider).playing) widget.onLibrary();
    });
    if (mounted) setState(() => _starting = false);
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(playNowProvider);
    final n = ref.read(playNowProvider.notifier);
    final item = now.item;
    final device = now.device;
    final dur = now.durationMs;
    final at = _drag?.round() ?? now.positionAt(DateTime.now());
    final red = context.goDark ? const Color(0xFFFF8A8D) : const Color(0xFFB3261E);
    final shut = widget.refused ? tr('Spotify has not accepted this account yet.') : widget.premium ? null : tr('Spotify lets only Premium accounts be controlled.');
    return _Player(
      wide: widget.wide,
      top: widget.top,
      image: item?['image'] as String?,
      loading: _starting,
      title: item == null ? null : '${item['name']}',
      about: item != null
          ? ((item['artists'] as List?) ?? const []).join(', ')
          : widget.refused
              ? null
              : device == null
                  ? tr('Choose a playlist and a speaker.')
                  : tr('Choose a playlist. It plays on {0}.', [device['name']]),
      link: item?['link'] == null ? null : _link(context, tr('Open in Spotify'), '${item!['link']}'),
      like: item?['id'] == null ? null : SizedBox.square(dimension: 48, child: LikeButton(id: '${item!['id']}', size: 28)),
      notice: widget.refused
          ? SpotifyRefusedNotice(account: widget.account, onOther: widget.onChange, onTryAgain: widget.onTryAgain)
          : widget.premium
              ? null
              : Text(tr('This account is not Premium: Spotify does not let it be controlled.'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: red)),
      seek: PlaySeek(
        at: at,
        of: item == null || shut != null ? 0 : dur,
        onChanged: (v) => setState(() => _drag = v),
        onChangeEnd: (v) {
          setState(() => _drag = null);
          _guard(() => n.seek(v.round()));
        },
      ),
      buttons: PlayButtons(
        playing: now.playing,
        busy: _starting,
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
        centred: !widget.wide,
      ),
      foot: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SpeakerAndVolume(
          speaker: SpeakerButton(
            key: const ValueKey('play-speaker'),
            icon: speakerIcon('${device?['type'] ?? ''}'),
            name: device == null ? tr('Choose a speaker') : '${device['name']}',
            onTap: () => showPlaySpeakers(context),
          ),
          volume: const PlayVolume(),
        ),
        // A refused account is changed from the notice above.
        if (!widget.refused) PlayAccountLine(text: widget.account.isEmpty ? tr('Spotify is connected') : tr('Spotify: {0}', [widget.account]), action: tr('Change account'), onAction: widget.onChange),
      ]),
    );
  }
}

/// Apple Music played inside Go on iPhone and iPad with Apple's MusicKit:
/// Apple's own sign-in, search on the venue's account, and the song with a
/// slider, back / play / next. iOS adds the lock screen controls and AirPlay.
class _ApplePlayer extends ConsumerStatefulWidget {
  const _ApplePlayer({required this.wide, required this.connected, required this.onConnected, required this.top, required this.playlists, required this.onLibrary, required this.onDisconnect});
  final bool wide;
  final Widget Function(BuildContext context, {Widget? link}) top;
  final bool connected;
  final Future<void> Function() onConnected;
  final List<Map<String, dynamic>> playlists;
  final VoidCallback onLibrary, onDisconnect;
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

  /// Play with nothing queued: what this device played last, else the first
  /// playlist, else the library to choose from.
  Future<void> _start() async {
    if (AppleMusicOnDevice.pending.value != null) return;
    final t = await AppleMusicOnDevice.last() ?? widget.playlists.firstOrNull;
    if (!mounted) return;
    if (t == null) return widget.onLibrary();
    await _do(() => AppleMusicOnDevice.playItem(t));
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
      about: starting ? tr('Starting on Apple Music…') : s.title == null ? tr('Press play, or choose a playlist.') : s.subtitle,
      link: s.link == null ? null : _link(context, tr('Listen on Apple Music'), s.link!),
      seek: PlaySeek(
        at: (pos * 1000).round(),
        of: s.title == null ? 0 : (s.duration * 1000).round(),
        onChanged: (v) => setState(() => _drag = v / 1000),
        onChangeEnd: (v) {
          setState(() { _drag = null; _seekTo = v / 1000; _seekAt = DateTime.now(); });
          _do(() => AppleMusicOnDevice.seek(v / 1000));
        },
      ),
      buttons: PlayButtons(
        playing: s.playing,
        busy: pending != null,
        skipWhy: s.title == null ? tr('Play something first.') : null,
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
        centred: !widget.wide,
      ),
      // Where it plays and how loud: Apple's speaker picker (AirPlay,
      // Bluetooth) and this device's volume (owner, 2026-12-20).
      foot: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const DeviceSpeakerRow(),
        PlayAccountLine(text: tr('Apple Music is connected'), action: tr('Disconnect'), onAction: widget.onDisconnect),
      ]),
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
