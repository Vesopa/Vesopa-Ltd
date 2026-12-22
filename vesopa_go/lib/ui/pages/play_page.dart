// Vesopa Play (owner, 2026-12-19): the venue's Spotify and Apple Music from
// Vesopa Go. The back office keeps the Spotify sign-in (vesopa_server
// src/play.js); this page steers it through /till/play/... with the live
// state in play/play_state.dart, which also feeds the now-playing pop-up.
//
// Layout (owner, 2026-12-19): the song with a position slider you can drag
// to move through it, volume on - and + buttons that answer at once, and the
// speakers and search in bottom sheets.
//
// Connecting: "Sign in on this device" opens play.vesopa.com in the app's own
// browser sheet; the QR lets another phone sign in instead.
//
// Spotify's design guidelines: the official logo (assets/play), artwork
// unchanged with rounded corners and nothing on top, and "PLAY ON SPOTIFY"
// linking every song back. Apple Music: Apple's own icon, the name in full.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../../play/play_state.dart';
import '../../play/spotify_device.dart';
import '../../config/constants.dart' show apiBase;
import '../../play/apple_music.dart';
import '../../play/audio_route.dart';
import '../../play/cast.dart';
import '../../play/play_notice.dart';
import '../../play/videos_page.dart';
import '../theme.dart';
import 'play_alexa.dart';
import 'package:vesopa_go/l10n/tr.dart';

List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v as List?) ?? const []) if (x is Map) Map<String, dynamic>.from(x)];

String _clock(int ms) {
  final s = (ms / 1000).floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Artwork with rounded corners: a soft tile with a note while it loads or
/// when there is none, never an empty gap or a broken-image icon.
Widget _art(String? url, double size, {bool loading = false}) {
  final radius = BorderRadius.circular(size > 120 ? 14 : 6);
  Widget tile(Widget child) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(borderRadius: radius, color: const Color(0x1F9A9B93)),
        alignment: Alignment.center,
        child: child,
      );
  final note = tile(Icon(Icons.music_note_rounded, size: size * 0.4, color: Tp.muted));
  final img = url == null || url.isEmpty
      ? note
      : ClipRRect(
          borderRadius: radius,
          child: Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => note,
            loadingBuilder: (_, child, p) => p == null ? child : tile(SizedBox(width: size * 0.25, height: size * 0.25, child: const CircularProgressIndicator(strokeWidth: 2))),
          ),
        );
  if (!loading) return img;
  return Stack(alignment: Alignment.center, children: [
    img,
    Container(width: size, height: size, decoration: BoxDecoration(borderRadius: radius, color: const Color(0x88000000))),
    SizedBox(width: size * 0.3, height: size * 0.3, child: const CircularProgressIndicator(color: Colors.white, strokeWidth: 3)),
  ]);
}

Widget spotifyLogo(BuildContext context, {double height = 26}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return SvgPicture.asset(dark ? 'assets/play/spotify-logo-white.svg' : 'assets/play/spotify-logo-black.svg', height: height, semanticsLabel: tr('Spotify'));
}

void _say(BuildContext context, String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

class PlayPage extends ConsumerStatefulWidget {
  const PlayPage({super.key});
  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage> {
  Map<String, dynamic>? _status;
  List<Map<String, dynamic>> _playlists = const [];
  String? _error;
  Timer? _tick;
  double? _dragMs;
  bool _hasVideos = false; // shown only when the venue has films (owner, 2026-12-20)
  String _section = 'home'; // the sidebar / tab, remembered
  String _service = 'spotify'; // the console's Spotify | Apple Music switch, remembered
  Map<String, dynamic>? _alexa; // the Vesopa Play Alexa skill: linked Echo Shows and their screens
  Timer? _echos; // a new Echo appears by itself while the Alexa page is open
  late final PlayNowNotifier _now = ref.read(playNowProvider.notifier);

  TapApi get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _section = p.getString('play.section') ?? 'home';
        _service = p.getString('play.service') ?? 'spotify';
      });
    });
    _load();
    Future.microtask(() => _now.pageOpen = true);
    _echos = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_section == 'alexa' && _alexa != null) unawaited(_loadAlexa());
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _echos?.cancel();
    _now.pageOpen = false;
    super.dispose();
  }

  bool get _spotifyOn => (_status?['spotify'] as Map?)?['connected'] == true;

  /// The Alexa skill's linked Echo Shows; an older back office has none.
  Future<void> _loadAlexa() async {
    try {
      final a = await _api.getJson('/till/play/alexa');
      if (mounted) setState(() => _alexa = a);
    } catch (_) {}
  }

  Future<void> _load() async {
    unawaited(_loadAlexa());
    try {
      final s = await _api.getJson('/till/play/status');
      setState(() { _status = s; _error = null; });
      unawaited(_api.getJson('/api/display/adverts').then((r) {
        final any = ((r['adverts'] as List?) ?? const []).any((a) => a is Map && a['kind'] == 'video' && a['link'] != true);
        if (mounted) setState(() => _hasVideos = any);
      }, onError: (Object _) {}));
      if (_spotifyOn) {
        unawaited(_now.refresh());
        final d = await _api.getJson('/till/play/spotify/playlists');
        if (mounted) setState(() => _playlists = _list(d['items']));
      }
    } on TapApiError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    }
  }

  /// Spotify's own sign-in in the app's sign-in sheet (it hands over to the
  /// Spotify app where one is installed), back to vesopago://spotify-auth.
  Future<void> _connectSpotifyHere() async {
    try {
      final r = await _api.post('/till/play/spotify/connect', const {'via': 'app'});
      final answer = await FlutterWebAuth2.authenticate(url: r['url'] as String, callbackUrlScheme: 'vesopago');
      final back = Uri.parse(answer);
      final code = back.queryParameters['code'];
      if (code == null) {
        if (mounted) _say(context, back.queryParameters['error'] == 'access_denied' ? tr('Spotify sign-in was cancelled.') : tr('Spotify did not connect.'));
        return;
      }
      final done = await _api.post('/till/play/spotify/finish', {'code': code, 'state': back.queryParameters['state']});
      if (mounted) {
        _say(context, done['premium'] == false
            ? tr('{0} is connected, but it is not Premium: Spotify only lets Premium accounts be controlled.', [done['account']])
            : tr('{0} is connected.', [done['account']]));
      }
      await _load();
    } on PlatformException catch (e) {
      if (mounted) _say(context, e.code == 'CANCELED' ? tr('Spotify sign-in was cancelled.') : tr('Spotify sign-in could not open here. Use another phone instead.'));
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    }
  }

  Future<void> _connect({bool apple = false}) async {
    try {
      final r = await _api.post('/till/play/link', const {});
      if (!mounted) return;
      final code = r['code'] as String;
      final url = r['url'] as String;
      if (apple) {
        await launchUrl(Uri.parse(url.replaceFirst('/connect?', '/player?')), mode: LaunchMode.inAppBrowserView);
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('Connect music'), style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(tr('Scan with the phone that has the venue\'s Spotify or Apple Music account, or open play.vesopa.com and type the code.'), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Container(color: Colors.white, padding: const EdgeInsets.all(10), child: QrImageView(data: url, size: 180)),
            const SizedBox(height: 10),
            SelectableText(code, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 6)),
            Text(tr('Valid for 15 minutes')),
          ]),
        ),
      );
      _load();
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    }
  }

  // ---- Venue Console (owner chose design C, 2026-12-20) -------------------
  // iPad and TV: a dark sidebar (Now playing, Spotify, Apple Music, Speakers,
  // Kitchen Display, Customer Display, Videos). Phones: the same as tabs.
  // "Now playing" is the console: the song with a Spotify | Apple Music
  // switch, the live speakers, and the venue's Echo Show screens.

  List<_Section> _sections() => [
        const _Section('home', 'Now playing', Icons.graphic_eq_rounded, Tp.brandLime),
        const _Section('spotify', 'Spotify', Icons.music_note_rounded, Color(0xFF1DB954)),
        const _Section('apple', 'Apple Music', Icons.library_music_rounded, Color(0xFFFB7185)),
        const _Section('speakers', 'Speakers', Icons.speaker_group_rounded, Color(0xFFF5F5F0)),
        const _Section('kitchen', 'Kitchen Display', Icons.soup_kitchen_rounded, Tp.amber),
        const _Section('customer', 'Customer Display', Icons.storefront_rounded, Tp.blue),
        const _Section('alexa', 'Alexa', Icons.assistant_rounded, Color(0xFF00CAFF)),
        if (_hasVideos) const _Section('videos', 'Videos', Icons.smart_display_rounded, Color(0xFFC084FC)),
      ];

  String? _meta(String id) {
    final now = ref.watch(playNowProvider);
    final screens = _list(_alexa?['devices']);
    int count(String role) => screens.where((d) => d['role'] == role).length;
    return switch (id) {
      'spotify' => !_spotifyOn ? tr('Connect') : (now.playing ? tr('Playing') : tr('Ready')),
      'apple' => ((_status?['apple'] as Map?)?['connected'] == true) ? tr('Ready') : tr('Connect'),
      'kitchen' => count('kitchen') > 0 ? '${count('kitchen')} Echo' : null,
      'customer' => count('customer') > 0 ? '${count('customer')} Echo' : null,
      'alexa' => _alexa == null ? null : (screens.isNotEmpty || _list(_alexa?['accounts']).isNotEmpty ? tr('Ready') : tr('Connect')),
      _ => null,
    };
  }

  void _pick(String id) {
    setState(() => _section = id);
    SharedPreferences.getInstance().then((p) => p.setString('play.section', id));
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final sections = _sections();
    if (!sections.any((x) => x.id == _section)) _section = 'home';
    final actions = [
      if (_spotifyOn && _section != 'apple') IconButton(onPressed: () => showPlayLibrary(context), icon: const Icon(Icons.library_music_rounded), tooltip: tr('Spotify library')),
      if (_spotifyOn && _section != 'apple') IconButton(onPressed: () => showPlaySearch(context), icon: const Icon(Icons.search_rounded), tooltip: tr('Search Spotify')),
      // Google TV and Chromecast, always at hand (owner, 2026-12-21).
      if (VesopaCast.supported) const CastSignalButton(),
    ];
    if (s == null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Vesopa Play'))),
        body: Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center))),
      );
    }
    if (s['enabled'] == false) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Vesopa Play'))),
        body: Padding(padding: EdgeInsets.all(16), child: Card(child: ListTile(leading: Icon(Icons.music_off_rounded), title: Text(tr('Vesopa Play is switched off')), subtitle: Text(tr('An admin switches it on in the back office, under Vesopa Play (Music).'))))),
      );
    }
    final body = RefreshIndicator(onRefresh: _load, child: _sectionBody(context, s, wide));
    if (wide) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('Vesopa Play')), actions: actions),
        body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Sidebar(sections: sections, selected: _section, meta: _meta, onPick: _pick, alexa: _alexa),
          Expanded(child: body),
        ]),
      );
    }
    final index = sections.indexWhere((x) => x.id == _section).clamp(0, sections.length - 1);
    return DefaultTabController(
      key: ValueKey('${sections.length}-$index'),
      length: sections.length,
      initialIndex: index,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Vesopa Play')),
          actions: actions,
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            onTap: (i) => _pick(sections[i].id),
            tabs: [for (final x in sections) Tab(icon: Icon(x.icon, size: 20), text: x.name, iconMargin: const EdgeInsets.only(bottom: 2))],
          ),
        ),
        body: body,
      ),
    );
  }

  Widget _sectionBody(BuildContext context, Map<String, dynamic> s, bool wide) {
    final pad = EdgeInsets.all(wide ? 28 : 16);
    final title = Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5);
    switch (_section) {
      case 'spotify':
        return ListView(padding: pad, children: [
          _spotifyCard(context, s),
          if (_spotifyOn && _playlists.isNotEmpty) ...[const SizedBox(height: 16), _playlistsCard(context)],
        ]);
      case 'apple':
        return ListView(padding: pad, children: [_appleCard(context, s)]);
      case 'speakers':
        return ListView(padding: pad, children: [
          Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: _spotifyOn ? const _SpeakersSheet(embedded: true) : ListTile(title: Text(tr('Connect Spotify to see the speakers.'))))),
          const SizedBox(height: 12),
          // This device's own speaker: Bluetooth, AirPlay (iPhone, iPad) or the
          // system's output switcher (Android), on every device.
          Card(child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('This device'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(tr('Apple Music and videos play here. Choose a Bluetooth or AirPlay speaker for them.'), style: TextStyle(color: Tp.muted)),
              const SizedBox(height: 10),
              const DeviceSpeakerRow(),
            ]),
          )),
          if (VesopaCast.supported) ...[
            const SizedBox(height: 12),
            Card(child: ListTile(
              leading: const Icon(Icons.cast_rounded),
              title: Text(tr('TVs on this Wi-Fi (Google Cast)')),
              subtitle: Text(tr('Show the Kitchen Display, Customer Display or Now playing on a Google TV or Chromecast')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => pickAndCast(context, ref),
            )),
          ],
        ]);
      case 'kitchen':
      case 'customer':
        return ListView(padding: pad, children: [
          _EchoScreenCard(role: _section, alexa: _alexa, onChanged: _loadAlexa, large: true),
          const SizedBox(height: 16),
          _AlexaHowTo(role: _section),
        ]);
      case 'alexa':
        return AlexaSection(alexa: _alexa, onChanged: _loadAlexa, padding: pad);
      case 'videos':
        return ListView(padding: pad, children: const [VenueVideos()]);
    }
    // The console.
    final venue = ref.watch(tapProvider).venue?.name;
    final player = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [ButtonSegment(value: 'spotify', label: Text(tr('Spotify'))), ButtonSegment(value: 'apple', label: Text(tr('Apple Music')))],
          selected: {_service},
          onSelectionChanged: (v) {
            setState(() => _service = v.first);
            SharedPreferences.getInstance().then((p) => p.setString('play.service', v.first));
          },
        ),
      ),
      if (_service == 'apple') _appleCard(context, s) else _spotifyCard(context, s),
    ]);
    final speakers = Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: _spotifyOn ? const _SpeakersSheet(embedded: true) : ListTile(title: Text(tr('Speakers')), subtitle: Text(tr('Connect Spotify to choose a speaker.'))),
      ),
    );
    final screens = [for (final r in const ['kitchen', 'customer', 'nowplaying']) _EchoScreenCard(role: r, alexa: _alexa, onChanged: _loadAlexa)];
    return ListView(padding: pad, children: [
      Text(venue == null ? tr('Tonight') : tr('Tonight at {0}', [venue]), style: title),
      const SizedBox(height: 16),
      if (wide)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 27, child: player), const SizedBox(width: 16), Expanded(flex: 20, child: Padding(padding: const EdgeInsets.only(top: 58), child: speakers))])
      else ...[player, const SizedBox(height: 12), speakers],
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: Text(tr('Echo Show screens'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
        TextButton.icon(onPressed: () => _pick('alexa'), icon: const Icon(Icons.tune_rounded, size: 18), label: Text(tr('Alexa settings'))),
      ]),
      const SizedBox(height: 10),
      if (wide)
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, c) in screens.indexed) ...[if (i > 0) const SizedBox(width: 16), Expanded(child: c)],
        ]))
      else
        for (final c in screens) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
    ]);
  }

  Widget _spotifyCard(BuildContext context, Map<String, dynamic> s) {
    final sp = Map<String, dynamic>.from((s['spotify'] as Map?) ?? const {});
    if ((s['configured'] as Map?)?['spotify'] != true) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        spotifyLogo(context), const SizedBox(height: 8), Text(tr('Not set up on this back office yet.')),
      ])));
    }
    if (!_spotifyOn) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        spotifyLogo(context),
        const SizedBox(height: 8),
        Text(sp['status'] == 'expired' ? tr('Spotify asked to be connected again.') : tr('Connect the venue\'s Spotify Premium account to choose music and speakers from here.')),
        const SizedBox(height: 12),
        SpotifyConnectButton(onPressed: _connectSpotifyHere),
        TextButton(onPressed: () => _connect(), child: Text(tr('Use another phone instead'))),
      ])));
    }
    final now = ref.watch(playNowProvider);
    final item = now.item;
    final device = now.device;
    final dur = now.durationMs;
    final pos = _dragMs?.round() ?? now.positionAt(DateTime.now());
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [spotifyLogo(context, height: 24), const Spacer(), if (sp['account'] != null) Text('${sp['account']}', style: const TextStyle(color: Tp.muted))]),
      if (sp['premium'] == false) Padding(padding: EdgeInsets.only(top: 8), child: Text(tr('This account is not Premium: Spotify does not let it be controlled.'), style: TextStyle(color: Tp.danger))),
      const SizedBox(height: 12),
      if (item != null)
        Row(children: [
          _art(item['image'] as String?, 96),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('${item['name']}', style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis)),
              if (item['id'] != null) _Heart(id: '${item['id']}'),
            ]),
            Text(((item['artists'] as List?) ?? const []).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Tp.muted)),
            if (item['link'] != null)
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                onPressed: () => launchUrl(Uri.parse(item['link'] as String), mode: LaunchMode.externalApplication),
                child: Text(tr('PLAY ON SPOTIFY')),
              ),
          ])),
        ])
      else
        Text(device == null ? tr('Nothing playing. Choose a speaker.') : tr('Nothing playing on {0}.', [device['name']])),
      if (item != null && dur > 0) ...[
        Slider(
          value: pos.clamp(0, dur).toDouble(),
          max: dur.toDouble(),
          onChanged: (v) => setState(() => _dragMs = v),
          onChangeEnd: (v) { setState(() => _dragMs = null); _guard(() => _now.seek(v.round())); },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(children: [Text(_clock(pos), style: const TextStyle(color: Tp.muted, fontSize: 12)), const Spacer(), Text(_clock(dur), style: const TextStyle(color: Tp.muted, fontSize: 12))]),
        ),
      ],
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(iconSize: 36, onPressed: () => _guard(_now.previous), icon: const Icon(Icons.skip_previous_rounded), tooltip: tr('Back')),
        const SizedBox(width: 8),
        IconButton.filled(iconSize: 44, onPressed: () => _guard(_now.toggle), icon: Icon(now.playing ? Icons.pause_rounded : Icons.play_arrow_rounded), tooltip: now.playing ? tr('Pause') : tr('Play')),
        const SizedBox(width: 8),
        IconButton(iconSize: 36, onPressed: () => _guard(_now.next), icon: const Icon(Icons.skip_next_rounded), tooltip: tr('Next')),
      ]),
      const SizedBox(height: 8),
      if (SpotifyOnDevice.supported)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextButton.icon(
            onPressed: _playHere,
            icon: const Icon(Icons.phone_iphone_rounded),
            label: Text(MediaQuery.sizeOf(context).shortestSide >= 600 ? tr('Play on this tablet (Spotify app)') : tr('Play on this phone (Spotify app)')),
          ),
        ),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => showPlaySpeakers(context),
            icon: const Icon(Icons.speaker_group_rounded),
            label: Text(device == null ? tr('Choose a speaker') : '${device['name']}', overflow: TextOverflow.ellipsis),
          ),
        ),
        if (device != null && device['supports_volume'] != false) ...[
          const SizedBox(width: 8),
          IconButton.filledTonal(onPressed: () => _now.stepVolume(-10), icon: const Icon(Icons.volume_down_rounded), tooltip: tr('Quieter')),
          SizedBox(width: 48, child: Text('${now.volume ?? '–'}%', textAlign: TextAlign.center, style: const TextStyle(fontFeatures: Tp.tabular))),
          IconButton.filledTonal(onPressed: () => _now.stepVolume(10), icon: const Icon(Icons.volume_up_rounded), tooltip: tr('Louder')),
        ],
      ]),
    ])));
  }

  /// Spotify's SDK: this device's Spotify app plays (and shows as a speaker).
  Future<void> _playHere() async {
    final why = await SpotifyOnDevice.connect();
    if (!mounted) return;
    if (why != null) {
      _say(context, why);
      return;
    }
    _say(context, tr('Playing on this device through Spotify.'));
    await Future<void>.delayed(const Duration(seconds: 2));
    await _now.refresh();
  }

  Widget _playlistsCard(BuildContext context) => Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(title: Text(tr('Playlists'))),
          for (final p in _playlists.take(30))
            ListTile(
              leading: _art(p['image'] as String?, 48),
              title: Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text([if (p['owner'] != null) '${p['owner']}', if (p['tracks'] != null) '${p['tracks']} songs'].join(' · ')),
              trailing: const Icon(Icons.play_circle_rounded),
              onTap: () => _guard(() => _now.play('${p['uri']}')),
            ),
        ]),
      );

  Widget _appleCard(BuildContext context, Map<String, dynamic> s) {
    final am = Map<String, dynamic>.from((s['apple'] as Map?) ?? const {});
    final ready = (s['configured'] as Map?)?['apple'] == true;
    // iPhone and iPad: Apple's MusicKit inside Go (owner, 2026-12-19).
    if (ready && AppleMusicOnDevice.native) return _ApplePlayerCard(connected: am['connected'] == true, onConnected: _load);
    return Card(child: ListTile(
      // Apple's own Apple Music icon (Apple Services Marketing Tools), unaltered.
      leading: Image.asset('assets/play/apple-music-icon.png', width: 40, height: 40, semanticLabel: ''),
      title: Text(tr('Apple Music')),
      subtitle: Text(!ready
          ? tr('Not set up on this back office yet.')
          : am['connected'] == true
              ? tr('Connected. Apple Music plays on the device where it is open. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.')
              : tr('Connect the venue\'s Apple Music subscription on the device that plays.')),
      trailing: ready ? FilledButton.tonal(onPressed: () => _connect(apple: true), child: Text(tr('Open Apple Music player'))) : null,
    ));
  }
}

/// In a sheet the list scrolls inside the space left; in the page it simply
/// takes its height (a Flexible there would have no height to share).
Widget _maybeFlex(bool embedded, Widget child) => embedded ? child : Flexible(child: child);

/// The speakers, in a bottom sheet: favourites first, the playing one marked.
Future<void> showPlaySpeakers(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SpeakersSheet(),
    );

class _SpeakersSheet extends ConsumerStatefulWidget {
  const _SpeakersSheet({this.embedded = false});
  /// Shown inside the page (the console and Speakers) instead of a sheet.
  final bool embedded;
  @override
  ConsumerState<_SpeakersSheet> createState() => _SpeakersSheetState();
}

class _SpeakersSheetState extends ConsumerState<_SpeakersSheet> {
  List<Map<String, dynamic>>? _devices;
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
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await ref.read(apiProvider).getJson('/till/play/spotify/devices');
      if (mounted) setState(() { _devices = _list(d['devices']); _error = null; });
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static IconData _icon(String type) => switch (type.toLowerCase()) {
        'computer' => Icons.computer_rounded,
        'smartphone' => Icons.smartphone_rounded,
        'tablet' => Icons.tablet_rounded,
        'tv' => Icons.tv_rounded,
        'castaudio' || 'castvideo' => Icons.cast_rounded,
        _ => Icons.speaker_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final list = _devices;
    final embedded = widget.embedded;
    final column = Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(tr('Speakers'), style: embedded ? Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800) : Theme.of(context).textTheme.titleLarge),
            subtitle: Text(embedded ? tr('Live. Tap one to play there.') : tr('Tap one to play there. Asleep ones wake when they can.')),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!)),
          if (list == null && _error == null) const Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
          if (list != null && list.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text(tr('No speakers are on. Play here through this device\'s Spotify app, or switch a speaker on.'), textAlign: TextAlign.center),
                if (SpotifyOnDevice.supported) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () async {
                      final why = await ref.read(playNowProvider.notifier).playHere();
                      if (!context.mounted) return;
                      if (why != null) {
                        setState(() => _error = why);
                      } else if (!embedded) {
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.phone_iphone_rounded),
                    label: Text(MediaQuery.sizeOf(context).shortestSide >= 600 ? tr('Play on this tablet') : tr('Play on this phone')),
                  ),
                ],
              ]),
            ),
          if (list != null)
            _maybeFlex(embedded,
              ListView(shrinkWrap: true, physics: embedded ? const NeverScrollableScrollPhysics() : null, children: [
                for (final d in list)
                  ListTile(
                    enabled: true,
                    leading: Icon(_icon('${d['type']}'), color: d['asleep'] == true ? Tp.muted : null),
                    title: Text('${d['name']}', style: d['asleep'] == true ? const TextStyle(color: Tp.muted) : null),
                    subtitle: Text([
                      if (d['asleep'] == true) 'Asleep',
                      if (d['active'] == true) 'Playing',
                      if (d['favourite'] == true) 'Favourite',
                      if (d['volume'] != null) '${d['volume']}%',
                    ].join(' · ')),
                    trailing: _moving == d['id']
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : d['active'] == true
                            ? const Icon(Icons.graphic_eq_rounded, color: Tp.brandLime)
                            : (d['favourite'] == true ? const Icon(Icons.star_rounded) : null),
                    onTap: d['active'] == true || d['restricted'] == true
                        ? null
                        : () async {
                            setState(() => _moving = '${d['id']}');
                            try {
                              await ref.read(playNowProvider.notifier).transfer('${d['id']}');
                              if (embedded) {
                                if (mounted) setState(() => _moving = null);
                                unawaited(_load());
                              } else if (context.mounted) {
                                Navigator.pop(context);
                              }
                            } on TapApiError catch (e) {
                              if (mounted) setState(() { _moving = null; _error = e.message; });
                            }
                          },
                  ),
              ]),
            ),
          const SizedBox(height: 8),
        ]);
    if (embedded) return column;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: column,
      ),
    );
  }
}

/// Search, in a bottom sheet that rises with the keyboard.
Future<void> showPlaySearch(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SearchSheet(),
    );

class _SearchSheet extends ConsumerStatefulWidget {
  const _SearchSheet();
  @override
  ConsumerState<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends ConsumerState<_SearchSheet> {
  final _q = TextEditingController();
  Map<String, dynamic>? _r;
  bool _busy = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await ref.read(apiProvider).getJson('/till/play/spotify/search?q=${Uri.encodeQueryComponent(q)}');
      if (mounted) setState(() => _r = r);
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _kind(Map<String, dynamic> t) {
    final parts = '${t['uri']}'.split(':');
    final kind = parts.length > 1 && parts[1].isNotEmpty ? parts[1][0].toUpperCase() + parts[1].substring(1) : '';
    final who = t['artists'] is List ? (t['artists'] as List).join(', ') : '${t['owner'] ?? ''}';
    return [kind, if (who.isNotEmpty) who].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final items = [..._list(r?['playlists']).take(4), ..._list(r?['albums']).take(4), ..._list(r?['tracks'])];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              controller: _q,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _run(),
              decoration: InputDecoration(
                hintText: tr('Search songs, albums, playlists'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _busy
                    ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                    : IconButton(onPressed: _run, icon: const Icon(Icons.arrow_forward_rounded)),
              ),
            ),
          ),
          Expanded(
            child: ListView(children: [
              for (final t in items)
                ListTile(
                  leading: _art(t['image'] as String?, 48),
                  title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_kind(t), maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if ('${t['uri']}'.startsWith('spotify:track:'))
                      IconButton(
                        tooltip: tr('Add to queue'),
                        onPressed: () async {
                          try {
                            await ref.read(apiProvider).post('/till/play/spotify/queue', {'uri': t['uri']});
                            if (context.mounted) _say(context, tr('Added to the queue'));
                          } on TapApiError catch (e) {
                            if (context.mounted) _say(context, e.message);
                          }
                        },
                        icon: const Icon(Icons.queue_music_rounded),
                      ),
                    IconButton(
                      tooltip: tr('Play'),
                      onPressed: () async {
                        try {
                          await ref.read(playNowProvider.notifier).play('${t['uri']}');
                          if (context.mounted) Navigator.pop(context);
                        } on TapApiError catch (e) {
                          if (context.mounted) _say(context, e.message);
                        }
                      },
                      icon: const Icon(Icons.play_circle_rounded),
                    ),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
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
                SvgPicture.asset('assets/play/spotify-logo-green.svg', height: 28, semanticsLabel: tr('Spotify')),
              ]),
            ),
          ),
        ),
      );
}



/// Apple Music played inside Go on iPhone and iPad with Apple's MusicKit:
/// Apple's own sign-in, search on the venue's account, and the song with a
/// slider, back / play / next. iOS adds the lock screen controls and AirPlay.
class _ApplePlayerCard extends ConsumerStatefulWidget {
  const _ApplePlayerCard({required this.connected, required this.onConnected});
  final bool connected;
  final Future<void> Function() onConnected;
  @override
  ConsumerState<_ApplePlayerCard> createState() => _ApplePlayerCardState();
}

class _ApplePlayerCardState extends ConsumerState<_ApplePlayerCard> {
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
        if (mounted) _say(context, tr('Apple Music was not allowed ({0}). Allow it in Settings > Vesopa Go > Media & Apple Music.', [r['status']]));
        return;
      }
      final token = r['userToken'] as String?;
      if (token != null && token.isNotEmpty) await api.post('/till/play/apple/token', {'music_user_token': token});
      if (r['canPlay'] == false && mounted) _say(context, tr('This Apple ID has no Apple Music subscription, so songs cannot play.'));
      await widget.onConnected();
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    } on PlatformException catch (e) {
      if (mounted) _say(context, e.message ?? tr('Apple Music did not connect.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _do(Future<void> Function() f) async {
    try {
      await f();
    } on PlatformException catch (e) {
      if (mounted) _say(context, e.message ?? tr('Apple Music could not do that.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final pending = AppleMusicOnDevice.pending.value;
    final pos = (_drag ?? _seekTo ?? s.time).clamp(0, s.duration > 0 ? s.duration : 1).toDouble();
    final image = s.image ?? AppleMusicOnDevice.artFor(s.title);
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Image.asset('assets/play/apple-music-icon.png', width: 36, height: 36, semanticLabel: ''),
        const SizedBox(width: 10),
        Text(tr('Apple Music'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const Spacer(),
        if (widget.connected) IconButton(onPressed: () => _showAppleLibrary(context), icon: const Icon(Icons.library_music_rounded), tooltip: tr('Apple Music library')),
        if (widget.connected) IconButton(onPressed: () => _showAppleSearch(context), icon: const Icon(Icons.search_rounded), tooltip: tr('Search Apple Music')),
        if (VesopaCast.supported) const CastSignalButton(),
      ]),
      const SizedBox(height: 8),
      if (!widget.connected) ...[
        Text(tr('Connect the venue\'s Apple Music subscription. It plays on this device; send it to speakers with AirPlay.')),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _connect, child: Text(_busy ? tr('Connecting…') : tr('Connect Apple Music'))),
      ] else if (pending != null && s.title == null)
        Row(children: [
          _art(pending['image'] as String?, 84, loading: true),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${pending['name'] ?? ''}', style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(tr('Starting on Apple Music…'), style: TextStyle(color: Tp.muted)),
          ])),
        ])
      else if (s.title == null)
        Text(tr('Nothing playing. Search to choose a song, album or playlist.'))
      else ...[
        Row(children: [
          _art(pending != null ? (pending['image'] as String?) ?? image : image, 84, loading: pending != null),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.title!, style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            if ((s.subtitle ?? '').isNotEmpty) Text(s.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Tp.muted)),
            if (s.link != null)
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                onPressed: () => launchUrl(Uri.parse(s.link!), mode: LaunchMode.externalApplication),
                child: Text(tr('Listen on Apple Music')),
              ),
          ])),
        ]),
        if (s.duration > 0)
          Slider(
            value: pos,
            max: s.duration,
            onChanged: (v) => setState(() => _drag = v),
            onChangeEnd: (v) { setState(() { _drag = null; _seekTo = v; _seekAt = DateTime.now(); }); _do(() => AppleMusicOnDevice.seek(v)); },
          ),
        // The times, as on the Spotify card (owner, 2026-12-20).
        if (s.duration > 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(children: [
              Text(_clock((pos * 1000).round()), style: const TextStyle(color: Tp.muted, fontSize: 12)),
              const Spacer(),
              Text(_clock((s.duration * 1000).round()), style: const TextStyle(color: Tp.muted, fontSize: 12)),
            ]),
          ),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(iconSize: 36, onPressed: () => _do(AppleMusicOnDevice.previous), icon: const Icon(Icons.skip_previous_rounded)),
          const SizedBox(width: 8),
          IconButton.filled(iconSize: 44, onPressed: () => _do(s.playing ? AppleMusicOnDevice.pause : AppleMusicOnDevice.resume),
              icon: Icon(s.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
          const SizedBox(width: 8),
          IconButton(iconSize: 36, onPressed: () => _do(AppleMusicOnDevice.next), icon: const Icon(Icons.skip_next_rounded)),
        ]),
        // Where it plays and how loud: Apple's speaker picker (AirPlay,
        // Bluetooth) and this device's volume (owner, 2026-12-20).
        const SizedBox(height: 8),
        const DeviceSpeakerRow(),
      ],
    ])));
  }
}

/// Plays an Apple Music row: the sheet closes at once and the player shows it
/// loading (with its artwork) until Apple Music starts it.
Future<void> _applePlay(BuildContext context, Map<String, dynamic> t) async {
  final messenger = ScaffoldMessenger.of(context);
  Navigator.pop(context);
  try {
    await AppleMusicOnDevice.playItem(t);
  } on PlatformException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message ?? tr('Apple Music could not play that.'))));
  }
}

/// Search the venue's Apple Music (server) and play the choice inside Go.
Future<void> _showAppleSearch(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _AppleSearchSheet(),
    );

class _AppleSearchSheet extends ConsumerStatefulWidget {
  const _AppleSearchSheet();
  @override
  ConsumerState<_AppleSearchSheet> createState() => _AppleSearchSheetState();
}

class _AppleSearchSheetState extends ConsumerState<_AppleSearchSheet> {
  final _q = TextEditingController();
  List<Map<String, dynamic>> _items = const [];
  bool _busy = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await ref.read(apiProvider).getJson('/till/play/apple/search?q=${Uri.encodeQueryComponent(q)}');
      if (mounted) setState(() => _items = [..._list(r['playlists']).take(4), ..._list(r['albums']).take(4), ..._list(r['songs'])]);
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _q,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _run(),
                decoration: InputDecoration(
                  hintText: tr('Search Apple Music'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _busy
                      ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                      : IconButton(onPressed: _run, icon: const Icon(Icons.arrow_forward_rounded)),
                ),
              ),
            ),
            Expanded(
              child: ListView(children: [
                for (final t in _items)
                  ListTile(
                    leading: _art(t['image'] as String?, 48),
                    title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text([
                      switch ('${t['type']}') { 'playlists' => 'Playlist', 'albums' => 'Album', _ => 'Song' },
                      ...((t['artists'] as List?) ?? const []).map((a) => '$a'),
                    ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: PopupMenuButton<String>(
                      tooltip: tr('More'),
                      onSelected: (a) async {
                        try {
                          await ref.read(apiProvider).post('/till/play/apple/$a', {'type': '${t['type']}', 'id': '${t['id']}'});
                          if (context.mounted) _say(context, a == 'add' ? tr('Added to the library') : tr('Loved'));
                        } on TapApiError catch (e) {
                          if (context.mounted) _say(context, e.message);
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'add', child: Text(tr('Add to library'))),
                        PopupMenuItem(value: 'love', child: Text(tr('Love'))),
                      ],
                    ),
                    onTap: () => _applePlay(context, t),
                  ),
              ]),
            ),
          ]),
        ),
      );
}


/// The heart on the playing song: liked in the venue's Spotify library.
class _Heart extends ConsumerStatefulWidget {
  const _Heart({required this.id});
  final String id;
  @override
  ConsumerState<_Heart> createState() => _HeartState();
}

class _HeartState extends ConsumerState<_Heart> {
  bool? _saved;
  String? _for;

  Future<void> _check() async {
    _for = widget.id;
    try {
      final r = await ref.read(apiProvider).getJson('/till/play/spotify/saved?ids=${widget.id}');
      if (mounted && _for == widget.id) setState(() => _saved = (r['saved'] as Map?)?[widget.id] == true);
    } on TapApiError catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_for != widget.id) {
      _saved = null;
      _check();
    }
    return IconButton(
      tooltip: _saved == true ? tr('Remove from Liked Songs') : tr('Add to Liked Songs'),
      icon: Icon(_saved == true ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _saved == true ? Tp.brandLime : null),
      onPressed: _saved == null
          ? null
          : () async {
              final want = !_saved!;
              setState(() => _saved = want);
              try {
                await ref.read(apiProvider).put('/till/play/spotify/${want ? 'save' : 'unsave'}', {'id': widget.id});
              } on TapApiError catch (e) {
                if (mounted) {
                  setState(() => _saved = !want);
                  _say(context, e.status == 403 ? tr('Connect Spotify again once to allow adding to the library.') : e.message);
                }
              }
            },
    );
  }
}

/// The venue's Spotify library in a sheet: Liked Songs, Albums, Playlists, Queue.
Future<void> showPlayLibrary(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: DefaultTabController(
          length: 4,
          child: Column(children: [
            TabBar(isScrollable: true, tabs: [Tab(text: tr('Liked Songs')), Tab(text: tr('Albums')), Tab(text: tr('Playlists')), Tab(text: tr('Queue'))]),
            Expanded(child: TabBarView(children: [
              _LibraryList(path: '/till/play/spotify/liked'),
              _LibraryList(path: '/till/play/spotify/albums'),
              _LibraryList(path: '/till/play/spotify/playlists'),
              _LibraryList(path: '/till/play/spotify/queue', key_: 'queue'),
            ])),
          ]),
        ),
      ),
    );

class _LibraryList extends ConsumerStatefulWidget {
  const _LibraryList({required this.path, this.key_ = 'items'});
  final String path;
  final String key_;
  @override
  ConsumerState<_LibraryList> createState() => _LibraryListState();
}

class _LibraryListState extends ConsumerState<_LibraryList> {
  List<Map<String, dynamic>>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(apiProvider).getJson(widget.path);
      final list = _list(r[widget.key_]);
      if (widget.key_ == 'queue' && r['current'] is Map) list.insert(0, Map<String, dynamic>.from(r['current'] as Map));
      if (mounted) setState(() => _items = list);
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.status == 403 ? 'Connect Spotify again once to show the library.' : e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (_error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)));
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) return Center(child: Text(tr('Nothing here yet.')));
    return ListView(children: [
      for (final (i, t) in items.indexed)
        ListTile(
          leading: _art(t['image'] as String?, 48),
          title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(widget.key_ == 'queue' && i == 0 ? tr('Playing now') : ((t['artists'] as List?)?.join(', ') ?? '${t['owner'] ?? ''}'),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: widget.key_ == 'queue' ? null : const Icon(Icons.play_circle_rounded),
          onTap: widget.key_ == 'queue'
              ? null
              : () async {
                  try {
                    await ref.read(playNowProvider.notifier).play('${t['uri']}');
                    if (context.mounted) Navigator.pop(context);
                  } on TapApiError catch (e) {
                    if (context.mounted) _say(context, e.message);
                  }
                },
        ),
    ]);
  }
}

/// The venue's Apple Music library (songs, albums, playlists), played in Go.
Future<void> _showAppleLibrary(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SizedBox(height: MediaQuery.sizeOf(context).height * 0.8, child: const _AppleLibrary()),
    );

class _AppleLibrary extends ConsumerStatefulWidget {
  const _AppleLibrary();
  @override
  ConsumerState<_AppleLibrary> createState() => _AppleLibraryState();
}

class _AppleLibraryState extends ConsumerState<_AppleLibrary> {
  Map<String, dynamic>? _r;
  String? _error;

  @override
  void initState() {
    super.initState();
    ref.read(apiProvider).getJson('/till/play/apple/library').then((r) {
      if (mounted) setState(() => _r = r);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e is TapApiError ? e.message : '$e');
    });
  }

  Widget _tab(String key) {
    final items = _list(_r?[key]);
    if (items.isEmpty) return Center(child: Text(tr('Nothing here yet.')));
    return ListView(children: [
      for (final t in items)
        ListTile(
          leading: _art(t['image'] as String?, 48),
          title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(((t['artists'] as List?) ?? const []).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.play_circle_rounded),
          onTap: () => _applePlay(context, t),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)));
    if (_r == null) return const Center(child: CircularProgressIndicator());
    return DefaultTabController(
      length: 3,
      child: Column(children: [
        TabBar(tabs: [Tab(text: tr('Songs')), Tab(text: tr('Albums')), Tab(text: tr('Playlists'))]),
        Expanded(child: TabBarView(children: [_tab('songs'), _tab('albums'), _tab('playlists')])),
      ]),
    );
  }
}


// ---------------------------------------------------------------------------
// The now-playing bubble (owner, 2026-12-20): a small round album-art bubble
// that stays out of the way of selling and can be dragged anywhere (its place
// is remembered); tap it for a compact pill, the arrow for a centre card with
// every control.
// ---------------------------------------------------------------------------

/// Where the bubble sits (fractions of the screen) and whether it is open.
final _bubblePos = ValueNotifier<Offset?>(null);
// Wide bar by default (owner, 2026-12-20: "I loved the expanded width view").
final _bubbleOpen = ValueNotifier<bool>(true);

class PlayOverlay extends StatefulWidget {
  const PlayOverlay({required this.child, required this.navigator, super.key});
  final Widget child;
  final GlobalKey<NavigatorState> navigator;
  @override
  State<PlayOverlay> createState() => _PlayOverlayState();
}

class _PlayOverlayState extends State<PlayOverlay> {
  static const _key = 'play.bubble.pos';
  static const _openKey = 'play.bubble.open';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_key);
      if (v != null && v.contains(',')) {
        final parts = v.split(',');
        _bubblePos.value = Offset(double.tryParse(parts[0]) ?? 0.5, double.tryParse(parts[1]) ?? 0.88);
      }
      final open = p.getBool(_openKey);
      if (open != null) _bubbleOpen.value = open;
    });
    _bubbleOpen.addListener(_saveOpen);
  }

  void _saveOpen() => SharedPreferences.getInstance().then((p) => p.setBool(_openKey, _bubbleOpen.value));

  @override
  void dispose() {
    _bubbleOpen.removeListener(_saveOpen);
    super.dispose();
  }

  void _save(Offset f) => SharedPreferences.getInstance().then((p) => p.setString(_key, '${f.dx.toStringAsFixed(3)},${f.dy.toStringAsFixed(3)}'));

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Stack(children: [
      widget.child,
      // Android's "Vesopa Play" media notification follows what plays.
      Consumer(builder: (context, ref, _) {
        PlayNotice.follow(ref);
        return const SizedBox.shrink();
      }),
      ValueListenableBuilder<bool>(
        valueListenable: playPageOpen,
        builder: (context, onPage, _) => onPage
            ? const SizedBox.shrink()
            : ValueListenableBuilder<Offset?>(
                valueListenable: _bubblePos,
                builder: (context, pos, _) => ValueListenableBuilder<bool>(
                  valueListenable: _bubbleOpen,
                  builder: (context, open, _) {
                    final size = mq.size;
                    // The wide bar fits the screen (up to 620 wide); the bubble is 60.
                    final w = open ? (size.width - 24).clamp(0, 620).toDouble() : 60.0;
                    const h = 64.0;
                    // First place: centred, just above the bottom buttons.
                    final f = pos ?? Offset(open ? 0.5 : 0.97, ((size.height - 150 - h) / (size.height - h)).clamp(0.0, 1.0));
                    final left = ((size.width - w) * f.dx).clamp(8.0, size.width - w - 8.0);
                    final top = ((size.height - h) * f.dy).clamp(mq.padding.top + 8.0, size.height - h - mq.padding.bottom - 8.0);
                    return Positioned(
                      left: left,
                      top: top,
                      width: w,
                      child: GestureDetector(
                        onPanUpdate: (d) {
                          final nl = ((left + d.delta.dx) / (size.width - w)).clamp(0.0, 1.0);
                          final nt = ((top + d.delta.dy) / (size.height - h)).clamp(0.0, 1.0);
                          _bubblePos.value = Offset(nl, nt);
                        },
                        onPanEnd: (_) { if (_bubblePos.value != null) _save(_bubblePos.value!); },
                        child: _NowBubble(open: open, onOpenPage: () => widget.navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const PlayPage()))),
                      ),
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}

class _NowBubble extends ConsumerWidget {
  const _NowBubble({required this.open, required this.onOpenPage});
  final bool open;
  final VoidCallback onOpenPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playNowProvider);
    final item = now.item;
    if (!now.connected || item == null || (!now.playing && !open)) return const SizedBox.shrink();
    final n = ref.read(playNowProvider.notifier);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final art = item['image'] as String?;
    if (!open) {
      // The bubble: round album art, a ring while it plays. Tap to open.
      return Semantics(
        button: true,
        label: tr('Now playing: {0}', [item['name']]),
        child: GestureDetector(
          onTap: () => _bubbleOpen.value = true,
          child: Container(
            width: 60,
            height: 60,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Tp.brandLime,
              boxShadow: const [BoxShadow(blurRadius: 10, color: Color(0x55000000))],
            ),
            child: ClipOval(child: art == null ? const ColoredBox(color: Colors.black, child: Icon(Icons.music_note_rounded, color: Colors.white)) : Image.network(art, fit: BoxFit.cover)),
          ),
        ),
      );
    }
    // The pill: compact, collapse to the bubble, or the arrow for the full card.
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(32),
      color: dark ? Tp.inkRaised : Colors.white,
      child: SizedBox(
        height: 64,
        child: Row(children: [
          const SizedBox(width: 8),
          GestureDetector(onTap: () => _bubbleOpen.value = false, child: ClipOval(child: SizedBox(width: 46, height: 46, child: art == null ? const Icon(Icons.music_note_rounded) : Image.network(art, fit: BoxFit.cover)))),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              onTap: () => showPlayCard(context, onOpenPage),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${item['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text([((item['artists'] as List?) ?? const []).join(', '), if (now.device != null) 'on ${now.device!['name']}'].join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Tp.muted, fontSize: 12)),
              ]),
            ),
          ),
          IconButton(visualDensity: VisualDensity.compact, onPressed: () => n.toggle(), icon: Icon(now.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
          IconButton(visualDensity: VisualDensity.compact, onPressed: () => n.next(), icon: const Icon(Icons.skip_next_rounded)),
          IconButton(visualDensity: VisualDensity.compact, tooltip: tr('All controls'), onPressed: () => showPlayCard(context, onOpenPage), icon: const Icon(Icons.open_in_full_rounded)),
          IconButton(visualDensity: VisualDensity.compact, tooltip: tr('Make small'), onPressed: () => _bubbleOpen.value = false, icon: const Icon(Icons.close_fullscreen_rounded)),
          const SizedBox(width: 4),
        ]),
      ),
    );
  }
}

/// The centre card with every control: art, song, slider, back / play /
/// next, volume, the speaker, Library, Search and the heart.
Future<void> showPlayCard(BuildContext context, VoidCallback onOpenPage) => showDialog<void>(
      context: context,
      builder: (_) => _PlayCard(onOpenPage: onOpenPage),
    );

class _PlayCard extends ConsumerStatefulWidget {
  const _PlayCard({required this.onOpenPage});
  final VoidCallback onOpenPage;
  @override
  ConsumerState<_PlayCard> createState() => _PlayCardState();
}

class _PlayCardState extends ConsumerState<_PlayCard> {
  Timer? _tick;
  double? _drag;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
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
      if (mounted) _say(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(playNowProvider);
    final n = ref.read(playNowProvider.notifier);
    final item = now.item;
    final dur = now.durationMs;
    final pos = _drag?.round() ?? now.positionAt(DateTime.now());
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              spotifyLogo(context, height: 22),
              const Spacer(),
              IconButton(tooltip: tr('Close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
            if (item != null) ...[
              _art(item['image'] as String?, 220),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${item['name']}', style: Theme.of(context).textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(((item['artists'] as List?) ?? const []).join(', '), style: const TextStyle(color: Tp.muted)),
                ])),
                if (item['id'] != null) _Heart(id: '${item['id']}'),
              ]),
              if (item['link'] != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => launchUrl(Uri.parse(item['link'] as String), mode: LaunchMode.externalApplication),
                    child: Text(tr('PLAY ON SPOTIFY')),
                  ),
                ),
              if (dur > 0) ...[
                Slider(
                  value: pos.clamp(0, dur).toDouble(),
                  max: dur.toDouble(),
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) { setState(() => _drag = null); _guard(() => n.seek(v.round())); },
                ),
                Row(children: [Text(_clock(pos), style: const TextStyle(color: Tp.muted, fontSize: 12)), const Spacer(), Text(_clock(dur), style: const TextStyle(color: Tp.muted, fontSize: 12))]),
              ],
            ] else
              Padding(padding: EdgeInsets.all(24), child: Text(tr('Nothing playing.'))),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(iconSize: 40, onPressed: () => _guard(n.previous), icon: const Icon(Icons.skip_previous_rounded)),
              const SizedBox(width: 12),
              IconButton.filled(iconSize: 52, onPressed: () => _guard(n.toggle), icon: Icon(now.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
              const SizedBox(width: 12),
              IconButton(iconSize: 40, onPressed: () => _guard(n.next), icon: const Icon(Icons.skip_next_rounded)),
            ]),
            if (now.device != null && now.device!['supports_volume'] != false)
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton.filledTonal(onPressed: () => n.stepVolume(-10), icon: const Icon(Icons.volume_down_rounded)),
                SizedBox(width: 60, child: Text('${now.volume ?? '–'}%', textAlign: TextAlign.center, style: const TextStyle(fontFeatures: Tp.tabular))),
                IconButton.filledTonal(onPressed: () => n.stepVolume(10), icon: const Icon(Icons.volume_up_rounded)),
              ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
              OutlinedButton.icon(
                onPressed: () => showPlaySpeakers(context),
                icon: const Icon(Icons.speaker_group_rounded),
                label: Text(now.device == null ? tr('Choose a speaker') : '${now.device!['name']}'),
              ),
              OutlinedButton.icon(onPressed: () => showPlayLibrary(context), icon: const Icon(Icons.library_music_rounded), label: Text(tr('Library'))),
              OutlinedButton.icon(onPressed: () => showPlaySearch(context), icon: const Icon(Icons.search_rounded), label: Text(tr('Search'))),
              TextButton(onPressed: () { Navigator.pop(context); widget.onOpenPage(); }, child: Text(tr('Open Vesopa Play'))),
            ]),
          ]),
        ),
      ),
    );
  }
}


/// Vesopa Play in the top bar, before the till light (owner, 2026-12-20):
/// the round album art while music plays (a note when it is paused), opening
/// the centre card with every control. Shown once Spotify is connected.
class PlayTopBarButton extends ConsumerWidget {
  const PlayTopBarButton({required this.onOpenPage, super.key});
  final VoidCallback onOpenPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playNowProvider);
    if (!now.connected) return const SizedBox.shrink();
    final art = now.item?['image'] as String?;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: now.item == null ? tr('Vesopa Play') : tr('Now playing: {0}', [now.item!['name']]),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => now.item == null ? onOpenPage() : showPlayCard(context, onOpenPage),
          child: Container(
            width: 40,
            height: 40,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(shape: BoxShape.circle, color: now.playing ? Tp.brandLime : Colors.transparent),
            child: ClipOval(
              child: art != null && now.playing
                  ? Image.network(art, fit: BoxFit.cover)
                  : const Icon(Icons.queue_music_rounded, size: 26),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Venue Console pieces (owner chose design C, 2026-12-20).
// ---------------------------------------------------------------------------

class _Section {
  const _Section(this.id, this.name, this.icon, this.dot);
  final String id;
  final String name;
  final IconData icon;
  final Color dot;
}

/// The dark sidebar on iPad and TV: each part of Vesopa Play with a coloured
/// dot and a word on its state, and the Alexa skill at the foot.
class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.sections, required this.selected, required this.meta, required this.onPick, required this.alexa});
  final List<_Section> sections;
  final String selected;
  final String? Function(String id) meta;
  final void Function(String id) onPick;
  final Map<String, dynamic>? alexa;

  @override
  Widget build(BuildContext context) {
    final echoes = _list(alexa?['devices']).length;
    return Container(
      width: 248,
      decoration: const BoxDecoration(color: Tp.ink, border: Border(right: BorderSide(color: Tp.inkLine))),
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final x in sections)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Material(
              color: x.id == selected ? Tp.inkRaised : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onPick(x.id),
                child: SizedBox(
                  height: 48,
                  child: Row(children: [
                    const SizedBox(width: 14),
                    Container(width: 10, height: 10, decoration: BoxDecoration(color: x.dot, shape: BoxShape.circle)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(x.name, style: const TextStyle(color: Color(0xFFF5F5F0), fontSize: 15, fontWeight: FontWeight.w600))),
                    if (meta(x.id) != null) Text(meta(x.id)!, style: const TextStyle(color: Color(0xFFB8B8AE), fontSize: 12)),
                    const SizedBox(width: 12),
                  ]),
                ),
              ),
            ),
          ),
        const Spacer(),
        Material(
          color: Tp.inkCard,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
          onTap: () => onPick('alexa'),
          child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const AlexaPair(size: 36),
            const SizedBox(height: 10),
            Text(tr('Alexa skill: Vesopa Play'), style: const TextStyle(color: Color(0xFFC6E24A), fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 2),
            Text(
              alexa == null
                  ? tr('Not on this back office yet')
                  : echoes == 0
                      ? tr('No Echo Show linked yet')
                      : tr('{0} Echo {1} linked', [echoes, echoes == 1 ? tr('Show') : tr('Shows')]),
              style: const TextStyle(color: Color(0xFFB8B8AE), fontSize: 13),
            ),
          ]),
          ),
          ),
        ),
      ]),
    );
  }
}

const _roleNames = {'kitchen': 'Kitchen Display', 'customer': 'Customer Display', 'nowplaying': 'Now playing screen'};

/// Which screen to show, then the TVs on this Wi-Fi to show it on.
Future<void> pickAndCast(BuildContext context, WidgetRef ref) async {
  final role = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Text(tr('Show on a Google TV or Chromecast'), style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      ),
      for (final r in const ['nowplaying', 'kitchen', 'customer'])
        ListTile(leading: const Icon(Icons.tv_rounded), title: Text(tr(_roleNames[r] ?? r)), onTap: () => Navigator.pop(ctx, r)),
    ])),
  );
  if (role != null && context.mounted) await castScreen(context, ref, role);
}

/// The cast button: the screen-and-arcs mark, in the device's accent
/// (Settings, Appearance). Its arcs light in turn, a signal going out, only
/// while a TV is being opened or its connection is lost, and twice when a TV
/// has just connected or come back; then it rests, its arcs lit while a TV
/// shows Vesopa and grey when none does (owner, 2026-12-22). Still when the
/// device asks for less motion.
class CastSignalButton extends ConsumerStatefulWidget {
  const CastSignalButton({super.key, this.size = 24});
  final double size;

  @override
  ConsumerState<CastSignalButton> createState() => _CastSignalButtonState();
}

class _CastSignalButtonState extends ConsumerState<CastSignalButton> with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  CastPhase _phase = VesopaCast.phase.value;

  @override
  void initState() {
    super.initState();
    VesopaCast.phase.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _move();
  }

  void _changed() {
    if (!mounted || _phase == VesopaCast.phase.value) return;
    setState(() => _phase = VesopaCast.phase.value);
    _move(news: true);
  }

  void _move({bool news = false}) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final busy = _phase == CastPhase.connecting || _phase == CastPhase.lost;
    if (still || (!busy && !(news && _phase == CastPhase.connected))) {
      _spin.stop();
      _spin.value = 0;
    } else if (busy) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.repeat(count: 2).whenCompleteOrCancel(() {
        if (mounted && _phase == CastPhase.connected) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    VesopaCast.phase.removeListener(_changed);
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _phase == CastPhase.lost ? scheme.error : scheme.primary;
    final idle = scheme.onSurface.withValues(alpha: 0.35);
    return IconButton(
      tooltip: switch (_phase) {
        CastPhase.idle => tr('Cast to a TV'),
        CastPhase.connecting => tr('Connecting to the TV'),
        CastPhase.connected => tr('Showing on a TV'),
        CastPhase.lost => tr('The TV is not answering'),
      },
      onPressed: () => pickAndCast(context, ref),
      icon: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _spin,
          builder: (context, _) => CustomPaint(painter: _CastSignalPainter(_spin.isAnimating ? _spin.value : null, accent, _phase == CastPhase.idle ? scheme.onSurface : accent, idle, _phase == CastPhase.connected)),
        ),
      ),
    );
  }
}

class _CastSignalPainter extends CustomPainter {
  _CastSignalPainter(this.t, this.accent, this.screen, this.idle, this.lit);

  /// How far the signal has gone; null at rest.
  final double? t;
  final Color accent;
  final Color screen;
  final Color idle;

  /// At rest, a TV is showing Vesopa.
  final bool lit;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final stroke = w * 0.09;
    final frame = Paint()
      ..color = screen
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    // The screen: its top and right edges, open at the bottom left where the
    // signal comes from, as the cast mark is drawn.
    final path = Path()
      ..moveTo(w * 0.08, w * 0.34)
      ..lineTo(w * 0.08, w * 0.16)
      ..lineTo(w * 0.92, w * 0.16)
      ..lineTo(w * 0.92, w * 0.84)
      ..lineTo(w * 0.60, w * 0.84);
    canvas.drawPath(path, frame);
    // The source dot and three arcs, lit one after another.
    final origin = Offset(w * 0.08, w * 0.84);
    canvas.drawCircle(origin, stroke * 0.9, Paint()..color = screen);
    final at = t;
    for (var i = 0; i < 3; i++) {
      final r = w * (0.20 + i * 0.16);
      final double on;
      if (at == null) {
        on = lit ? 1 : 0;
      } else {
        final fade = at > 0.75 ? (1 - (at - 0.75) / 0.25) : 1.0;
        on = ((at * 4 - i).clamp(0.0, 1.0) * fade).clamp(0.0, 1.0);
      }
      final arc = Paint()
        // At rest with no TV the mark is one plain colour, like the icons beside it.
        ..color = at == null && !lit ? screen : Color.lerp(idle, accent, on)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(Rect.fromCircle(center: origin, radius: r), -1.5708, 1.5708, false, arc);
    }
  }

  @override
  bool shouldRepaint(_CastSignalPainter old) => old.t != t || old.accent != accent || old.screen != screen || old.idle != idle || old.lit != lit;
}

/// One Echo Show screen of the Vesopa Play Alexa skill: what it shows right
/// now (the same words the Echo Show draws), the Echo Shows linked to it, and
/// "Link an Echo Show".
class _EchoScreenCard extends ConsumerWidget {
  const _EchoScreenCard({required this.role, required this.alexa, required this.onChanged, this.large = false});
  final String role;
  final Map<String, dynamic>? alexa;
  final Future<void> Function() onChanged;
  final bool large;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = [for (final d in _list(alexa?['devices'])) if (d['role'] == role) d];
    final screen = Map<String, dynamic>.from(((alexa?['screens'] as Map?)?[role] as Map?) ?? const {});
    final now = ref.watch(playNowProvider);
    if (role == 'nowplaying' && screen.isEmpty && now.item != null) {
      screen.addAll({'title': 'VESOPA PLAY', 'line1': now.item!['name'], 'line2': ((now.item!['artists'] as List?) ?? const []).join(', ')});
    }
    final fallback = switch (role) {
      'kitchen' => {'title': 'ORDERS', 'line1': tr('No orders waiting'), 'line2': tr('Say "Alexa, ask Vesopa Screen what\'s next"')},
      'customer' => {'title': tr('YOUR ORDER'), 'line1': tr('Welcome'), 'line2': tr('Orders ready for collection show here')},
      _ => {'title': tr('VESOPA PLAY'), 'line1': tr('Nothing playing'), 'line2': tr('Say "Alexa, ask Vesopa Screen to play some jazz"')},
    };
    String word(String k) => '${screen[k] ?? fallback[k] ?? ''}';
    final linked = devices.isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(_roleNames[role]!, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: linked ? const Color(0xFFE8F2C4) : const Color(0x1F9A9B93), borderRadius: BorderRadius.circular(10)),
              child: Text(linked ? tr('Echo Show') : tr('Not linked'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: linked ? const Color(0xFF3E5006) : Tp.muted)),
            ),
          ]),
          const SizedBox(height: 10),
          // A small copy of what the Echo Show draws.
          Container(
            width: double.infinity,
            height: large ? 240 : null,
            constraints: const BoxConstraints(minHeight: 132),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Tp.ink, borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(word('title').toUpperCase(), style: const TextStyle(color: Color(0xFFC6E24A), fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
              const SizedBox(height: 6),
              Text(word('line1'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: const Color(0xFFF5F5F0), fontSize: large ? 24 : 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(word('line2'), maxLines: large ? 4 : 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: const Color(0xFFB8B8AE), fontSize: large ? 16 : 13)),
              if (large) ...[
                const Spacer(),
                for (final l in _list(screen['rows']).take(4))
                  Text('${l['text']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFF5F5F0), fontSize: 14)),
              ],
            ]),
          ),
          const SizedBox(height: 10),
          if (linked)
            for (final d in devices)
              Row(children: [
                const Icon(Icons.tv_rounded, size: 16, color: Tp.muted),
                const SizedBox(width: 6),
                Expanded(child: Text('${d['name'] ?? 'Echo Show'}', style: const TextStyle(color: Tp.muted, fontSize: 13), overflow: TextOverflow.ellipsis)),
                if (large)
                  TextButton(
                    onPressed: () async {
                      try {
                        await ref.read(apiProvider).post('/till/play/alexa/devices/${d['id']}/unlink', const {});
                        await onChanged();
                      } on TapApiError catch (e) {
                        if (context.mounted) _say(context, e.message);
                      }
                    },
                    child: Text(tr('Unlink')),
                  ),
              ])
          else
            Text(alexa == null ? tr('Needs the newest back office.') : tr('No Echo Show on this screen yet.'), style: const TextStyle(color: Tp.muted, fontSize: 13)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (alexa != null)
              OutlinedButton.icon(
                onPressed: () => linkEcho(context, ref, role, onChanged),
                icon: const Icon(Icons.add_link_rounded, size: 18),
                label: Text(tr('Link an Echo Show')),
              ),
            // Google TV and Chromecast on the Wi-Fi (owner, 2026-12-20).
            if (VesopaCast.supported)
              OutlinedButton.icon(
                key: ValueKey('cast-$role'),
                onPressed: () => castScreen(context, ref, role),
                icon: const Icon(Icons.cast_rounded, size: 18),
                label: Text(tr('Show on a TV')),
              ),
          ]),
        ]),
      ),
    );
  }
}

/// This device's speaker and volume: the speaker in use (Bluetooth, AirPlay,
/// the device itself), a button for the system's speaker picker, and a volume
/// slider. The same on iPhone, iPad and Android.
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
    final device = MediaQuery.sizeOf(context).shortestSide >= 600 ? 'tablet' : 'phone';
    final icon = switch (r?.kind) { 'bluetooth' => Icons.bluetooth_audio_rounded, 'airplay' => Icons.airplay_rounded, 'wired' => Icons.headphones_rounded, _ => Icons.speaker_phone_rounded };
    final volume = _drag ?? r?.volume;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton.icon(
        key: const ValueKey('device-speaker'),
        onPressed: () async {
          if (!await AudioRoutes.pick() && context.mounted) _say(context, tr('Choose the speaker in this device\'s Settings, Bluetooth.'));
          Future<void>.delayed(const Duration(seconds: 2), _read);
        },
        icon: Icon(icon),
        label: Text(r == null ? tr('Choose a speaker') : r.label(device), overflow: TextOverflow.ellipsis),
      ),
      if (volume != null)
        Row(children: [
          const Icon(Icons.volume_down_rounded, color: Tp.muted),
          Expanded(child: Slider(
            value: volume.clamp(0.0, 1.0),
            onChanged: (v) => setState(() => _drag = v),
            onChangeEnd: (v) async {
              await AudioRoutes.setVolume(v);
              if (mounted) setState(() => _drag = null);
              _read();
            },
          )),
          const Icon(Icons.volume_up_rounded, color: Tp.muted),
        ]),
    ]);
  }
}

/// Finds the Google TVs and Chromecasts on this Wi-Fi and puts [role]'s
/// screen on the one chosen: Vesopa's Cast receiver, given a token for this
/// venue and screen by the back office.
Future<void> castScreen(BuildContext context, WidgetRef ref, String role) async {
  final tv = await showModalBottomSheet<CastTv>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => _CastPicker(title: tr('Show {0} on a TV', [_roleNames[role]])),
  );
  if (tv == null || !context.mounted) return;
  _say(context, tr('Opening Vesopa Play on {0}…', [tv.name]));
  try {
    final r = await ref.read(apiProvider).post('/till/play/cast/token', {'role': role});
    await VesopaCast.show(tv, {'type': 'show', 'role': role, 'token': '${r['token']}', 'api': apiBase});
    if (context.mounted) _say(context, tr('{0} is on {1}.', [_roleNames[role], tv.name]));
  } on TapApiError catch (e) {
    if (context.mounted) _say(context, e.message);
  } on CastFailure catch (e) {
    if (context.mounted) _say(context, e.message);
  } catch (_) {
    if (context.mounted) _say(context, tr('Could not reach {0}. Check it is on and on the same Wi-Fi.', [tv.name]));
  }
}

/// The TVs on this Wi-Fi, found as the sheet opens; tap one to choose it.
class _CastPicker extends StatefulWidget {
  const _CastPicker({required this.title});
  final String title;
  @override
  State<_CastPicker> createState() => _CastPickerState();
}

class _CastPickerState extends State<_CastPicker> {
  List<CastTv>? _tvs;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    setState(() => _tvs = null);
    final found = await VesopaCast.find();
    if (mounted) setState(() => _tvs = found);
  }

  @override
  Widget build(BuildContext context) {
    final tvs = _tvs;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(tr('Google TVs and Chromecasts on this Wi-Fi'), style: TextStyle(color: Tp.muted)),
          const SizedBox(height: 12),
          if (tvs == null)
            ListTile(leading: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2.5)), title: Text(tr('Looking for TVs…')))
          else if (tvs.isEmpty) ...[
            ListTile(
              leading: Icon(Icons.tv_off_rounded),
              title: Text(tr('No TV found')),
              subtitle: Text(tr('Check the TV is on and on the same Wi-Fi. On iPhone and iPad, allow Local Network for Vesopa Go in Settings.')),
            ),
            TextButton.icon(onPressed: _search, icon: const Icon(Icons.refresh_rounded), label: Text(tr('Look again'))),
          ] else
            for (final tv in tvs)
              ListTile(
                leading: const Icon(Icons.tv_rounded),
                title: Text(tv.name),
                subtitle: Text(tv.model ?? tr('Google Cast')),
                trailing: const Icon(Icons.cast_rounded),
                onTap: () => Navigator.pop(context, tv),
              ),
        ]),
      ),
    );
  }
}

/// A six-digit code the Echo Show is told once: "Alexa, open Vesopa Screen",
/// then the code. The skill then knows the venue and which screen to draw.
Future<void> linkEcho(BuildContext context, WidgetRef ref, String role, Future<void> Function() onChanged) async {
  try {
    final r = await ref.read(apiProvider).post('/till/play/alexa/link', {'role': role});
    if (!context.mounted) return;
    final code = '${r['code']}';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Link an Echo Show: {0}', [_roleNames[role]])),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('1. On the Echo Show, say "Alexa, open Vesopa Screen".')),
          const SizedBox(height: 6),
          Text(tr('2. When it asks for the code, say these six numbers:')),
          const SizedBox(height: 12),
          Center(child: SelectableText(code.split('').join(' '), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 4))),
          const SizedBox(height: 8),
          Text(tr('The code works for 15 minutes. The Vesopa Play skill must be enabled in the Alexa app first.'), style: TextStyle(color: Tp.muted, fontSize: 13)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Done')))],
      ),
    );
    await onChanged();
  } on TapApiError catch (e) {
    if (context.mounted) _say(context, e.message);
  }
}

/// What staff can say to the Echo Show on each screen.
class _AlexaHowTo extends StatelessWidget {
  const _AlexaHowTo({required this.role});
  final String role;

  @override
  Widget build(BuildContext context) {
    final lines = role == 'kitchen'
        ? const ['"Alexa, ask Vesopa Screen what\'s next"', '"Alexa, tell Vesopa Screen order 12 is ready"', '"Alexa, ask Vesopa Screen how many orders are waiting"']
        : ['"Alexa, open Vesopa Screen" shows the order being rung up and its total', tr('Orders ready for collection appear by themselves'), '"Alexa, ask Vesopa Screen to play some jazz" plays on the venue\'s Spotify'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('What to say'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('•  '), Expanded(child: Text(l))])),
        ]),
      ),
    );
  }
}
