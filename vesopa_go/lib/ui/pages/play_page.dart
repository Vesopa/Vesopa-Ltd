// Vesopa Play (owner, 2026-12-19): the venue's music and screens from Vesopa Go.
//
// One page (owner chose design A, "the one page design", 2026-12-22). iPad and
// TV: the music card with the playlists under it, and beside them the screens
// and the speakers. A phone: the same in one scroll. There is no sidebar and
// there are no tabs; the gear has the accounts and Alexa.
//
// The parts: play_music.dart (the card), play_screens_panel.dart and
// play_picture.dart (each screen with a live picture), play_speakers.dart,
// play_library.dart (search and library), play_settings.dart. The bubble over
// Go's other pages is play_bubble.dart.
//
// Connecting: "Sign in on this device" opens play.vesopa.com in the app's own
// browser sheet; the QR lets another phone sign in instead.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../../play/apple_music.dart';
import '../../play/cast.dart';
import '../../play/play_state.dart';
import '../../play/play_trouble.dart';
import '../../play/videos_page.dart';
import 'play_bits.dart';
import 'play_cast_button.dart';
import 'play_controls.dart';
import 'play_library.dart';
import 'play_music.dart';
import 'play_screens.dart' show playEchos;
import 'play_screens_panel.dart';
import 'play_settings.dart';
import 'play_speakers.dart';
import 'package:vesopa_go/l10n/tr.dart';

class PlayPage extends ConsumerStatefulWidget {
  const PlayPage({super.key, this.findTvs, this.tvShowing});

  /// Finds the TVs, and asks one whether Vesopa is on it. Replaced in tests.
  final Future<List<CastTv>> Function(void Function(CastTv) onFound)? findTvs;
  final Future<bool> Function(CastTv)? tvShowing;
  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage> {
  Map<String, dynamic>? _status;
  List<Map<String, dynamic>>? _playlists;
  List<Map<String, dynamic>>? _applePlaylists;
  String? _error;
  bool _hasVideos = false; // shown only when the venue has films (owner, 2026-12-20)
  String _service = 'spotify'; // Spotify or Apple Music, remembered
  Map<String, dynamic>? _alexa; // the venue's Echos and what each screen shows
  bool _alexaAsked = false;
  int _look = 0;
  Timer? _echos; // a new Echo appears by itself
  Timer? _soon;
  late final PlayNowNotifier _now = ref.read(playNowProvider.notifier);

  TapApi get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_remembered());
    _load();
    Future.microtask(() => _now.pageOpen = true);
    playNudge.addListener(_nudged);
    _echos = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_alexa != null) unawaited(_loadAlexa());
    });
  }

  @override
  void dispose() {
    _echos?.cancel();
    _soon?.cancel();
    playNudge.removeListener(_nudged);
    _now.pageOpen = false;
    super.dispose();
  }

  Future<void> _remembered() async {
    final p = await SharedPreferences.getInstance();
    var service = p.getString('play.service') ?? 'spotify';
    // Before the one page, a device came back to the part it was left on. The
    // Spotify and Apple Music parts are the switch now; the others are in sight.
    final part = p.getString('play.section');
    if (part != null) {
      if (part == 'apple' || part == 'spotify') {
        service = part;
        await p.setString('play.service', part);
      }
      await p.remove('play.section');
    }
    if (mounted && service != _service) {
      setState(() => _service = service);
      unawaited(_loadApple());
    }
  }

  /// An Echo, a setting or an order changed somewhere: read it again now.
  void _nudged() {
    if (playNudge.value.what == 'player') return;
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      unawaited(playNudge.value.what == 'settings' ? _load() : _loadAlexa());
    });
  }

  bool _has(String who, String what) => (_status?[who] as Map?)?[what] == true;

  /// Spotify said no to the account: told by the back office's status, or by
  /// the player's own answer from one that does not say.
  bool get _refused => spotifyRefused(_status) || _has('spotify', 'connected') && ref.read(playNowProvider).refused;
  bool get _spotifyOn => _has('spotify', 'connected') && !_refused;

  /// Apple Music with a library to choose from: only inside Go (MusicKit).
  bool get _appleOn => AppleMusicOnDevice.native && _has('configured', 'apple') && _has('apple', 'connected');

  /// The Echos and their screens; an older back office has none.
  Future<void> _loadAlexa() async {
    try {
      final a = await _api.getJson('/till/play/alexa');
      if (mounted) setState(() => _alexa = a);
    } catch (_) {
      // Asked again on the next change, or when the page is pulled down.
    }
    if (mounted && !_alexaAsked) setState(() => _alexaAsked = true);
  }

  Future<void> _load() async {
    unawaited(_loadAlexa());
    try {
      final s = await _api.getJson('/till/play/status');
      if (!mounted) return;
      setState(() { _status = s; _error = null; });
      unawaited(_api.getJson('/api/display/adverts').then((r) {
        final any = ((r['adverts'] as List?) ?? const []).any((a) => a is Map && a['kind'] == 'video' && a['link'] != true);
        if (mounted) setState(() => _hasVideos = any);
      }, onError: (Object _) {}));
      unawaited(_loadApple());
      if (_has('spotify', 'connected')) {
        await _now.refresh();
        if (!mounted || !_spotifyOn) return;
        final d = await _api.getJson('/till/play/spotify/playlists');
        if (mounted) setState(() => _playlists = playList(d['items']));
      }
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadApple() async {
    if (_service != 'apple' || !_appleOn) return;
    try {
      final r = await _api.getJson('/till/play/apple/library');
      if (mounted) setState(() => _applePlaylists = playList(r['playlists']));
    } on TapApiError catch (_) {
      if (mounted) setState(() => _applePlaylists ??= const []);
    }
  }

  Future<void> _refresh() async {
    setState(() => _look++);
    await _load();
  }

  void _pickService(String v) {
    setState(() => _service = v);
    SharedPreferences.getInstance().then((p) => p.setString('play.service', v));
    unawaited(_loadApple());
  }

  /// Spotify's own sign-in in the app's sign-in sheet (it hands over to the
  /// Spotify app where one is installed), back to vesopago://spotify-auth.
  ///
  /// [another]: a sheet that keeps no cookies (iPhone, iPad, and Android's
  /// browsers that can), so Spotify asks who it is instead of offering the
  /// account that signed in last (owner, 2026-12-23: "I cannot use another
  /// account").
  Future<void> _connectSpotifyHere({bool another = false}) async {
    try {
      final r = await _api.post('/till/play/spotify/connect', const {'via': 'app'});
      final answer = await FlutterWebAuth2.authenticate(url: r['url'] as String, callbackUrlScheme: 'vesopago', options: FlutterWebAuth2Options(preferEphemeral: another));
      final back = Uri.parse(answer);
      final code = back.queryParameters['code'];
      if (code == null) {
        if (mounted) playSay(context, back.queryParameters['error'] == 'access_denied' ? tr('Spotify sign-in was cancelled.') : tr('Spotify did not connect.'));
        return;
      }
      final done = await _api.post('/till/play/spotify/finish', {'code': code, 'state': back.queryParameters['state']});
      _now.forget();
      if (mounted) {
        setState(() => _playlists = null);
        playSay(context, done['premium'] == false
            ? tr('{0} is connected, but it is not Premium: Spotify only lets Premium accounts be controlled.', [done['account']])
            : tr('{0} is connected.', [done['account']]));
      }
      await _load();
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.code == 'CANCELED' ? tr('Spotify sign-in was cancelled.') : tr('Spotify sign-in could not open here. Use another phone instead.'));
    } on TapApiError catch (e) {
      if (!mounted) return;
      if (troubleOf(e) != PlayTrouble.refused) return playSay(context, playWords(e));
      // The one that worked before still does; else the card says it all.
      final kept = '${e.body['kept'] ?? ''}';
      final who = '${e.body['account'] ?? ''}';
      if (kept.isNotEmpty) playSay(context, who.isEmpty ? tr('Spotify has not accepted that account yet. {0} is still connected.', [kept]) : tr('Spotify has not accepted {0} yet. {1} is still connected.', [who, kept]));
      await _load();
    }
  }

  Future<void> _disconnect(String provider, String name) async {
    if (!await sureToDisconnect(context, name) || !mounted) return;
    try {
      await _api.post('/till/play/$provider/disconnect', const {});
      if (provider == 'apple') {
        await AppleMusicOnDevice.stop();
        await AppleMusicOnDevice.forget();
      } else {
        _now.forget();
      }
      if (mounted) setState(() => provider == 'apple' ? _applePlaylists = null : _playlists = null);
      await _load();
    } on TapApiError catch (e) {
      if (mounted) playSay(context, e.message);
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
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(tr('Connect music'), style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(tr('Scan with the phone that has the venue\'s Spotify or Apple Music account, or open play.vesopa.com and type the code.'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 16),
              Container(color: Colors.white, padding: const EdgeInsets.all(10), child: QrImageView(data: url, size: 180, semanticsLabel: tr('Code to scan'))),
              const SizedBox(height: 10),
              SelectableText(code, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 6)),
              Text(tr('Valid for 15 minutes'), style: TextStyle(fontSize: 15, color: ctx.playQuiet)),
            ]),
          ),
        ),
      );
      if (mounted) unawaited(_load());
    } on TapApiError catch (e) {
      if (mounted) playSay(context, e.message);
    }
  }

  AppBar _bar(BuildContext context, {List<Widget> actions = const []}) {
    final wide = MediaQuery.sizeOf(context).width >= 640;
    return AppBar(
      toolbarHeight: 64,
      titleSpacing: 4,
      title: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Vesopa Play'), style: TextStyle(fontSize: wide ? 28 : 24, fontWeight: FontWeight.w800, letterSpacing: -0.4))),
      actions: [...actions, SizedBox(width: wide ? 20 : 8)],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(playNowProvider.select((n) => n.refused));
    final s = _status;
    if (s == null) {
      return Scaffold(
        appBar: _bar(context),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: Text(tr('Try again'))),
                  ]),
                ),
        ),
      );
    }
    if (s['enabled'] == false) {
      return Scaffold(
        appBar: _bar(context),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: PlayCard(
              child: ListTile(
                leading: const Icon(Icons.music_off_rounded),
                title: Text(tr('Vesopa Play is switched off')),
                subtitle: Text(tr('An admin switches it on in the back office, under Vesopa Play (Music).')),
              ),
            ),
          ),
        ),
      );
    }
    final apple = _service == 'apple';
    final search = apple ? (_appleOn ? showAppleSearch : null) : (_spotifyOn ? showPlaySearch : null);
    return Scaffold(
      appBar: _bar(context, actions: [
        if (search != null) IconButton(iconSize: 26, onPressed: () => search(context), icon: const Icon(Icons.search_rounded), tooltip: apple ? tr('Search Apple Music') : tr('Search Spotify')),
        // Google TV and Chromecast, always at hand (owner, 2026-12-21).
        const CastSignalButton(),
        IconButton(
          key: const ValueKey('play-settings'),
          iconSize: 26,
          tooltip: tr('Settings'),
          icon: const Icon(Icons.settings_rounded),
          onPressed: () => showPlaySettings(
            context,
            status: s,
            alexa: _alexa,
            refused: _refused,
            onSpotify: _connectSpotifyHere,
            onChangeSpotify: () => _connectSpotifyHere(another: true),
            onDisconnect: _disconnect,
            onOtherPhone: _connect,
            onApple: () => _pickService('apple'),
            onAlexaChanged: _loadAlexa,
          ),
        ),
      ]),
      body: SafeArea(
        top: false,
        bottom: false,
        child: RefreshIndicator(onRefresh: _refresh, child: LayoutBuilder(builder: (context, box) => _body(context, s, box.maxWidth))),
      ),
    );
  }

  Widget _body(BuildContext context, Map<String, dynamic> s, double width) {
    // Large letters take the room of a smaller page.
    final room = width / (1 + (context.playText - 1).clamp(0, 2) * 0.6);
    final two = room >= 940;
    final wide = room >= 640;
    final music = MusicCard(
      status: s,
      service: _service,
      wide: wide,
      onService: _pickService,
      onChanged: _load,
      onConnectSpotify: _connectSpotifyHere,
      onOtherPhone: _connect,
      onAppleWeb: () => _connect(apple: true),
      onChangeSpotify: () => _connectSpotifyHere(another: true),
      onDisconnectApple: () => _disconnect('apple', tr('Apple Music')),
      onLibrary: () => _service == 'apple' ? showAppleLibrary(context) : showPlayLibrary(context),
      refused: _refused,
      playlists: (_service == 'apple' ? _applePlaylists : _playlists) ?? const [],
    );
    final playlists = _playlistsPart(context, wide: wide, bleed: !two);
    final screens = ScreensPanel(alexa: _alexa, asked: _alexaAsked, onChanged: _loadAlexa, look: _look, find: widget.findTvs, showing: widget.tvShowing);
    final speakers = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PlayHead(tr('Speakers')),
      PlayCard(child: SpeakersList(connected: _spotifyOn, refused: _refused, service: _service, echos: playEchos(_alexa), tills: playList(_alexa?['tills']), onEchos: _loadAlexa)),
    ]);
    final videos = _hasVideos ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [PlayHead(tr('Videos')), const PlayCard(child: VenueVideos())]) : null;
    final foot = MediaQuery.paddingOf(context).bottom + 26;

    if (two) {
      final side = (width * 0.374).clamp(360.0, 540.0);
      final edge = width > 1000 ? 28.0 : 20.0;
      return ListView(padding: EdgeInsets.fromLTRB(edge, 6, edge, foot), children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: FocusTraversalGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [music, if (playlists != null) ...[const SizedBox(height: 14), playlists], if (videos != null) ...[const SizedBox(height: 14), videos]])),
          ),
          SizedBox(width: edge),
          SizedBox(width: side, child: FocusTraversalGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [screens, const SizedBox(height: 8), speakers]))),
        ]),
      ]);
    }
    final edge = wide ? 24.0 : 16.0;
    return ListView(padding: EdgeInsets.fromLTRB(edge, 4, edge, foot), children: [
      music,
      const SizedBox(height: 10),
      if (room >= 740)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FocusTraversalGroup(child: screens)),
          const SizedBox(width: 20),
          Expanded(child: FocusTraversalGroup(child: speakers)),
        ])
      else
        screens,
      if (playlists != null) ...[const SizedBox(height: 10), playlists],
      if (room < 740) ...[const SizedBox(height: 10), speakers],
      if (videos != null) ...[const SizedBox(height: 10), videos],
    ]);
  }

  /// The playlists of the service in use, as covers.
  Widget? _playlistsPart(BuildContext context, {required bool wide, required bool bleed}) {
    final apple = _service == 'apple';
    if (apple ? !_appleOn : !_spotifyOn) return null;
    final items = apple ? _applePlaylists : _playlists;
    if (items == null) return null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PlayHead(tr('Playlists'), action: tr('See all'), onAction: () => apple ? showAppleLibrary(context) : showPlayLibrary(context)),
      if (items.isEmpty)
        Text(tr('No playlists here yet. See all has the rest of the library.'), style: TextStyle(fontSize: 16, color: context.playQuiet))
      else
        PlaylistCovers(
          items: items.take(12).toList(),
          size: wide ? 151 : 132,
          bleed: bleed,
          onPlay: (p) => apple ? AppleMusicOnDevice.playItem(p) : _now.play('${p['uri']}'),
        ),
    ]);
  }
}
