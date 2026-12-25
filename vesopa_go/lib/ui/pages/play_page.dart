// Vesopa Play (owner, 2026-12-19): the venue's music and screens from Vesopa Go.
//
// "Covers first" (the owner chose layout B, 2026-12-23): what was played last,
// the favourites and the playlists as large covers; under them the speakers and
// the screens; and a black player along the foot that is always there. The page
// is laid out by the room it has, not by the device: three parts side by side
// on a wide page, rows that slide sideways on the others.
//
// The parts: play_player.dart (the bar and the full player), play_covers.dart,
// play_speakers.dart, play_screens_panel.dart with play_picture.dart (each
// screen with a live picture), play_library.dart (search and library),
// play_settings.dart, play_controls.dart (the keys and lines). What the page
// shows is kept in play/play_home.dart, so it opens at once. The bubble over
// Go's other pages is play_bubble.dart.
//
// Connecting: "Sign in on this device" opens play.vesopa.com in the app's own
// browser sheet; the QR lets another phone sign in instead.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../data/connection.dart';
import '../../data/session.dart';
import '../../play/apple_music.dart';
import '../../play/cast.dart';
import '../../play/play_home.dart';
import '../../play/play_state.dart';
import '../../play/play_trouble.dart';
import '../../play/spotify_device.dart';
import '../../play/videos_page.dart';
import '../theme.dart';
import 'play_bits.dart';
import 'play_cast_button.dart';
import 'play_controls.dart';
import 'play_covers.dart';
import 'play_library.dart';
import 'play_player.dart';
import 'play_screens.dart' show playEchos;
import 'play_screens_panel.dart';
import 'play_settings.dart';
import 'play_speakers.dart';
import '../tv.dart' show GoDevice;
import 'package:vesopa_go/l10n/tr.dart';

class PlayPage extends StatelessWidget {
  const PlayPage({super.key, this.findTvs, this.tvShowing});
  final Future<List<CastTv>> Function(void Function(CastTv) onFound)? findTvs;
  final Future<bool> Function(CastTv)? tvShowing;

  @override
  Widget build(BuildContext context) => PlaySized(child: _PlayPage(findTvs: findTvs, tvShowing: tvShowing));
}

class _PlayPage extends ConsumerStatefulWidget {
  const _PlayPage({this.findTvs, this.tvShowing});

  /// Finds the TVs, and asks one whether Vesopa is on it. Replaced in tests.
  final Future<List<CastTv>> Function(void Function(CastTv) onFound)? findTvs;
  final Future<bool> Function(CastTv)? tvShowing;
  @override
  ConsumerState<_PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<_PlayPage> {
  bool _hasVideos = false; // shown only when the venue has films (owner, 2026-12-20)
  bool _busy = false; // Apple Music being connected
  int _look = 0;
  Timer? _echos; // a new Echo appears by itself
  Timer? _soon;
  Timer? _played; // what was played last has changed
  late final PlayNowNotifier _now = ref.read(playNowProvider.notifier);
  late final PlayHomeNotifier _home = ref.read(playHomeProvider.notifier);

  TapApi get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      _now.pageOpen = true;
      _load();
    });
    playNudge.addListener(_nudged);
    _echos = Timer.periodic(const Duration(seconds: 10), (_) {
      if (ref.read(playHomeProvider).alexa != null) unawaited(_home.loadAlexa());
    });
  }

  @override
  void dispose() {
    _echos?.cancel();
    _soon?.cancel();
    _played?.cancel();
    playNudge.removeListener(_nudged);
    _now.pageOpen = false;
    super.dispose();
  }

  /// An Echo, a setting or an order changed somewhere: read it again now.
  void _nudged() {
    if (playNudge.value.what == 'player') return;
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      unawaited(playNudge.value.what == 'settings' ? _load() : _home.loadAlexa());
    });
  }

  Future<void> _load() async {
    await _home.load();
    if (!mounted || ref.read(playHomeProvider).status == null) return;
    try {
      final r = await _api.getJson('/api/display/adverts');
      final any = ((r['adverts'] as List?) ?? const []).any((a) => a is Map && a['kind'] == 'video' && a['link'] != true);
      if (mounted && any != _hasVideos) setState(() => _hasVideos = any);
    } catch (_) {} // no films, or not reached: the part is left out
  }

  Future<void> _refresh() async {
    setState(() => _look++);
    await _load();
  }

  Future<void> _connectApple() async {
    setState(() => _busy = true);
    try {
      final dev = await _api.getJson('/till/play/apple/developer-token');
      final r = await AppleMusicOnDevice.authorize(dev['token'] as String);
      // 'authorized', or an older build's 'Status.authorized'.
      if (!'${r['status']}'.toLowerCase().endsWith('authorized')) {
        if (mounted) playSay(context, tr('Apple Music was not allowed ({0}). Allow it in Settings > Vesopa Go > Media & Apple Music.', [r['status']]));
        return;
      }
      final token = r['userToken'] as String?;
      if (token != null && token.isNotEmpty) await _api.post('/till/play/apple/token', {'music_user_token': token});
      if (r['canPlay'] == false && mounted) playSay(context, tr('This Apple ID has no Apple Music subscription, so songs cannot play.'));
      await _load();
    } on TapApiError catch (e) {
      if (mounted) playSay(context, e.message);
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.message ?? tr('Apple Music did not connect.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The Spotify app on this device asks, where there is one; else Spotify's
  /// web sign-in in the app's sign-in sheet, back to vesopago://spotify-auth.
  /// (The sheet never hands over to the Spotify app by itself.)
  ///
  /// [another]: a sheet that keeps no cookies (iPhone, iPad, and Android's
  /// browsers that can), so Spotify asks who it is instead of offering the
  /// account that signed in last (owner, 2026-12-23: "I cannot use another
  /// account"). The Spotify app only ever offers the account it is on, so it
  /// is not asked then.
  /// Another account. The Spotify app offers only the one it is signed in to,
  /// so where there is one the person says which they want.
  Future<void> _changeSpotify() async {
    var another = true;
    if (await SpotifyOnDevice.canAskApp()) {
      if (!mounted) return;
      final app = await askWhichSpotify(context);
      if (app == null) return;
      another = !app;
    }
    if (mounted) await _connectSpotifyHere(another: another);
  }

  Future<void> _connectSpotifyHere({bool another = false}) async {
    try {
      final r = await _api.post('/till/play/spotify/connect', {'via': 'app', if (!another) 'app': true});
      final asked = r['app'];
      if (asked is Map) {
        final code = await SpotifyOnDevice.askApp(asked.cast<String, dynamic>());
        if (code != null) return await _finishSpotify(code, '${asked['state']}');
      }
      final answer = await FlutterWebAuth2.authenticate(url: r['url'] as String, callbackUrlScheme: 'vesopago', options: FlutterWebAuth2Options(preferEphemeral: another));
      final back = Uri.parse(answer);
      final code = back.queryParameters['code'];
      if (code == null) {
        if (mounted) playSay(context, back.queryParameters['error'] == 'access_denied' ? tr('Spotify sign-in was cancelled.') : tr('Spotify did not connect.'));
        return;
      }
      await _finishSpotify(code, back.queryParameters['state']);
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.code == 'CANCELED' ? tr('Spotify sign-in was cancelled.') : e.code == 'SPOTIFY' && (e.message ?? '').isNotEmpty ? tr('Spotify did not connect: {0}', [e.message]) : tr('Spotify sign-in could not open here. Use another phone instead.'));
    } on TapApiError catch (e) {
      if (!mounted) return;
      if (troubleOf(e) != PlayTrouble.refused) return playSay(context, playWords(e));
      // The one that worked before still does; else the card says it all.
      final kept = '${e.body['kept'] ?? ''}';
      if (e.body['why'] == 'vesopa') {
        playSay(context, tr('Spotify has paused Vesopa Play. Vesopa has to put this right.'));
        return _load();
      }
      final who = '${e.body['account'] ?? ''}';
      if (kept.isNotEmpty) playSay(context, who.isEmpty ? tr('Spotify has not accepted that account yet. {0} is still connected.', [kept]) : tr('Spotify has not accepted {0} yet. {1} is still connected.', [who, kept]));
      await _load();
    }
  }

  Future<void> _finishSpotify(String code, String? state) async {
    final done = await _api.post('/till/play/spotify/finish', {'code': code, 'state': state});
    _home.forget('spotify');
    if (mounted) {
      playSay(context, done['premium'] == false
          ? tr('{0} is connected, but it is not Premium: Spotify only lets Premium accounts be controlled.', [done['account']])
          : tr('{0} is connected.', [done['account']]));
    }
    await _load();
  }

  Future<void> _disconnect(String provider, String name) async {
    if (!await sureToDisconnect(context, name) || !mounted) return;
    try {
      await _api.post('/till/play/$provider/disconnect', const {});
      if (provider == 'apple') {
        await AppleMusicOnDevice.stop();
        await AppleMusicOnDevice.forget();
      }
      _home.forget(provider);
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
      await playSheet<void>(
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

  @override
  Widget build(BuildContext context) {
    whenBack(ref, _load);
    final home = ref.watch(playHomeProvider);
    ref.watch(playNowProvider.select((n) => n.refused));
    // Another song: what was played last is a little different soon after.
    ref.listen(playNowProvider.select((n) => n.item?['uri']), (_, uri) {
      if (uri == null) return;
      _played?.cancel();
      _played = Timer(const Duration(seconds: 8), () { if (mounted) unawaited(_home.covers()); });
    });
    final s = home.status;
    if (s == null) {
      return Scaffold(
        appBar: _bar(context),
        body: Center(
          child: home.error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(home.error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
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
    final width = MediaQuery.sizeOf(context).width - MediaQuery.paddingOf(context).horizontal;
    // Large letters take the room of a smaller page.
    final room = width / (1 + (context.playText - 1).clamp(0, 2) * 0.6);
    final wide = room >= 1000 && MediaQuery.sizeOf(context).height >= 620;
    // An iPad across is low: the strips under the covers are smaller there, so
    // that all of it is in sight at once (owner's iPad, 1080 by 810).
    final low = wide && MediaQuery.sizeOf(context).height < 900;
    final settings = IconButton(
      key: const ValueKey('play-settings'),
      iconSize: 28,
      constraints: const BoxConstraints.tightFor(width: 52, height: 52),
      tooltip: tr('Settings'),
      icon: const Icon(Icons.settings_rounded),
      onPressed: () => showPlaySettings(
        context,
        status: s,
        alexa: home.alexa,
        refused: _home.refused,
        onSpotify: _connectSpotifyHere,
        onChangeSpotify: _changeSpotify,
        onDisconnect: _disconnect,
        onOtherPhone: _connect,
        onApple: () => _home.pick('apple'),
        onAlexaChanged: _home.loadAlexa,
      ),
    );
    return Scaffold(
      appBar: wide ? _wideTop(context, home, settings, width, low: low) : _bar(context, actions: [const CastSignalButton(size: 26), settings]),
      body: SafeArea(
        top: false,
        bottom: false,
        child: RefreshIndicator(onRefresh: _refresh, child: LayoutBuilder(builder: (context, box) => _body(context, home, width: width, room: room, wide: wide, tall: box.maxHeight))),
      ),
      bottomNavigationBar: PlayBar(connected: _home.spotifyOn, low: low),
    );
  }

  AppBar _bar(BuildContext context, {List<Widget> actions = const []}) {
    final big = MediaQuery.sizeOf(context).width >= 640;
    return AppBar(
      toolbarHeight: MediaQuery.sizeOf(context).height < 620 ? 56 : 60,
      titleSpacing: 4,
      title: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Vesopa Play'), style: TextStyle(fontSize: big ? 28 : 25, fontWeight: FontWeight.w800, letterSpacing: -0.5))),
      actions: [...actions, SizedBox(width: big ? 14 : 4)],
    );
  }

  /// A wide page: everything about whose music it is, and Search, in one line.
  PreferredSizeWidget _wideTop(BuildContext context, PlayHome home, Widget settings, double width, {required bool low}) => AppBar(
        toolbarHeight: low ? 72 : 88,
        titleSpacing: 0,
        title: Row(children: [
          Text(tr('Vesopa Play'), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          const SizedBox(width: 26),
          _ServiceSwitch(service: home.service, onPick: _home.pick, wide: true),
          const SizedBox(width: 22),
          // Its place is kept whoever it is, so Search does not move.
          if (_account(home) ?? _noAccount(home) case final who) ...[SizedBox(width: math.min(width * 0.17, 136 * context.playText / 0.8), child: _Who(name: who.$1, action: who.$2, onAction: who.$3)), const SizedBox(width: 22)],
          Expanded(child: _SearchField(onTap: _search(home))),
        ]),
        actions: [const SizedBox(width: 10), settings, const SizedBox(width: 20)],
      );

  /// The account in use, and what can be done about it. Null while there is
  /// none: the panel in the covers' place has the way in.
  (String, String, VoidCallback)? _account(PlayHome home) {
    if (home.service == 'apple') return home.appleOn ? (tr('Connected'), tr('Disconnect'), () => _disconnect('apple', tr('Apple Music'))) : null;
    if (!_home.spotifyOn) return null;
    final name = '${home.spotifyAccount['account'] ?? ''}';
    return (name.isEmpty ? tr('Connected') : name, tr('Change account'), _changeSpotify);
  }

  /// The same place while there is no account to name.
  (String, String, VoidCallback) _noAccount(PlayHome home) {
    if (home.service == 'apple') return (tr('Not connected'), tr('Connect'), AppleMusicOnDevice.native ? _connectApple : () => unawaited(_connect(apple: true)));
    if (!_home.refused) return (tr('Not connected'), tr('Connect'), _connectSpotifyHere);
    return home.spotifyAccount['refused_why'] == 'vesopa' ? (tr('Paused by Spotify'), tr('Try again'), () => unawaited(_load())) : (tr('Not accepted yet'), tr('Change account'), _changeSpotify);
  }

  VoidCallback? _search(PlayHome home) => home.service == 'apple' ? (home.appleOn ? () => showAppleSearch(context) : null) : (_home.spotifyOn ? () => showPlaySearch(context) : null);

  /// [tall]: the height there is.
  Widget _body(BuildContext context, PlayHome home, {required double width, required double room, required bool wide, required double tall}) {
    final edge = width >= 1000 ? 32.0 : width >= 640 ? 24.0 : 16.0;
    final large = room >= 640;
    // A tablet: the screens are a line at the foot, the speakers with the volume
    // (play_player.dart), and the page is the music's. A TV keeps both in sight.
    final tablet = large && MediaQuery.sizeOf(context).height >= 620 && !GoDevice.isTv;
    final foot = ScreensPanel.footHeight(context);
    final gap = (width * 0.031).clamp(28.0, 42.0);
    Widget inset(Widget child) => Padding(padding: EdgeInsets.symmetric(horizontal: edge), child: child);

    final panel = _panel(context, home);
    final shelves = panel == null ? _shelves(home) : const <PlayShelf>[];
    final reading = panel == null && (home.service == 'apple' ? home.apple == null : home.spotify == null);
    final size = large ? 164.0 : 150.0;
    final Widget covers;
    if (panel != null) {
      covers = inset(panel);
    } else if (shelves.isNotEmpty) {
      covers = wide ? inset(CoverColumns(shelves: shelves, gap: gap, height: tablet ? tall - foot - 14 : null)) : CoverRows(shelves: shelves, size: size, edge: edge);
    } else if (reading) {
      covers = inset(CoversComing(size: size, count: wide ? 6 : 4));
    } else {
      covers = inset(Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text((home.spotify?.failed.length ?? 0) > 2 && home.service != 'apple' ? tr('The music could not be read just now. Pull down to try again.') : tr('No music here yet. Search to choose some.'), style: TextStyle(fontSize: 17, height: 1.35, color: context.playQuiet)),
      ));
    }

    final speakers = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PlayTitle(tr('Speakers'), hint: tr('Shows all of them'), onTap: () => showPlaySpeakers(context, service: home.service, connected: _home.spotifyOn)),
      SpeakersList(
        look: large ? SpeakersLook.strip : SpeakersLook.rows,
        connected: _home.spotifyOn,
        refused: _home.refused,
        service: home.service,
        echos: playEchos(home.alexa),
        tills: playList(home.alexa?['tills']),
        onEchos: _home.loadAlexa,
      ),
    ]);
    final screens = ScreensPanel(alexa: home.alexa, asked: home.alexaAsked, onChanged: _home.loadAlexa, down: !large, foot: tablet ? edge : null, look: _look, find: widget.findTvs, showing: widget.tvShowing);
    final videos = _hasVideos ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [PlayTitle(tr('Videos')), const PlayCard(child: VenueVideos())]) : null;

    if (tablet) {
      return Stack(children: [
        ListView(padding: EdgeInsets.fromLTRB(0, wide ? 0 : 2, 0, foot + 14), children: [
          if (!wide) inset(_top(context, home, width: width, large: large)),
          covers,
          if (videos != null) ...[const SizedBox(height: 14), inset(videos)],
        ]),
        Positioned(left: 0, right: 0, bottom: 0, child: FocusTraversalGroup(child: screens)),
      ]);
    }
    if (wide) {
      return ListView(padding: const EdgeInsets.only(bottom: 28), children: [
        covers,
        const SizedBox(height: 8),
        inset(LayoutBuilder(builder: (context, box) {
          final each = (box.maxWidth - gap * 2) / 3;
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: box.maxWidth - gap - each, child: FocusTraversalGroup(child: speakers)),
            SizedBox(width: gap),
            SizedBox(width: each, child: FocusTraversalGroup(child: screens)),
          ]);
        })),
        if (videos != null) ...[const SizedBox(height: 14), inset(videos)],
      ]);
    }
    return ListView(padding: const EdgeInsets.fromLTRB(0, 2, 0, 28), children: [
      inset(_top(context, home, width: width, large: large)),
      covers,
      const SizedBox(height: 12),
      inset(FocusTraversalGroup(child: speakers)),
      const SizedBox(height: 14),
      inset(FocusTraversalGroup(child: screens)),
      if (videos != null) ...[const SizedBox(height: 14), inset(videos)],
    ]);
  }

  /// A narrower page: the same under one another, and it goes up with the page.
  Widget _top(BuildContext context, PlayHome home, {required double width, required bool large}) {
    final who = _account(home);
    final search = _SearchField(onTap: _search(home));
    final choose = _ServiceSwitch(service: home.service, onPick: _home.pick, wide: large);
    if (large) {
      // One line where it fits, and always where the page is low.
      final one = width / context.playText >= (MediaQuery.sizeOf(context).height < 620 ? 760 : 900);
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            if (width / context.playText >= 600) choose else Flexible(flex: 3, child: choose),
            const SizedBox(width: 20),
            if (who != null) one ? ConstrainedBox(constraints: BoxConstraints(maxWidth: width * 0.2), child: _Who(name: who.$1, action: who.$2, onAction: who.$3)) : Flexible(flex: 2, child: _Who(name: who.$1, action: who.$2, onAction: who.$3)),
            if (one) ...[const SizedBox(width: 20), Expanded(child: search)],
          ]),
          if (!one) ...[const SizedBox(height: 10), search],
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      choose,
      if (who != null) _Who(name: who.$1, action: who.$2, onAction: who.$3, across: true) else const SizedBox(height: 10),
      search,
      const SizedBox(height: 8),
    ]);
  }

  List<PlayShelf> _shelves(PlayHome home) {
    List<PlayShelf> some(List<PlayShelf> all) => [for (final s in all) if (s.covers.isNotEmpty) s];
    if (home.service == 'apple') {
      final a = home.apple;
      if (a == null) return const [];
      PlayCover cover(Map<String, dynamic> t, Future<void> Function() play) => PlayCover(name: '${t['name'] ?? ''}', about: '${t['artist'] ?? ((t['artists'] as List?) ?? const []).join(', ')}', image: t['image'] as String?, on: AppleMusicOnDevice.now.value.playing && AppleMusicOnDevice.now.value.title == t['name'], play: play);
      final list = a.favouritesList;
      return some([
        PlayShelf(name: tr('Recently played'), covers: [for (final t in a.recent) cover(t, () => AppleMusicOnDevice.playItem(t))]),
        if (list != null) PlayShelf(name: tr('Favourites'), onAll: () => showAppleTracks(context, list), covers: [for (final (i, t) in a.favourites.indexed) cover(t, () => AppleMusicOnDevice.playItem({...list, 'name': t['name'], 'image': t['image']}, startAt: i))]),
        PlayShelf(name: tr('Playlists'), onAll: () => showAppleLibrary(context), covers: [for (final t in a.playlists) cover(t, () => AppleMusicOnDevice.playItem(t))]),
      ]);
    }
    final h = home.spotify;
    if (h == null) return const [];
    final now = ref.watch(playNowProvider.select((n) => (n.item?['uri'], n.context, n.playing)));
    List<PlayCover> songs(List<Map<String, dynamic>> list) {
      final good = [for (final t in list) if ('${t['uri'] ?? ''}'.isNotEmpty) t];
      final uris = [for (final t in good) '${t['uri']}'];
      return [
        for (final (i, t) in good.indexed) PlayCover(name: '${t['name'] ?? ''}', about: ((t['artists'] as List?) ?? const []).join(', '), image: t['image'] as String?, on: now.$3 && now.$1 == t['uri'], play: () => _now.playSongs(uris, i)),
      ];
    }

    return some([
      PlayShelf(name: tr('Recently played'), covers: songs(h.recent), onAll: () => showPlayLibrary(context, open: 'recent')),
      PlayShelf(name: tr('Favourites'), covers: songs(h.liked), onAll: () => showPlayLibrary(context, open: 'liked')),
      PlayShelf(name: tr('Playlists'), onAll: () => showPlayLibrary(context), covers: [for (final p in h.playlists) PlayCover(name: '${p['name'] ?? ''}', about: '${p['owner'] ?? ''}', image: p['image'] as String?, on: now.$3 && now.$2 == p['uri'], play: () => _now.play('${p['uri']}'))]),
    ]);
  }

  /// In the covers' place while there is no music to choose from: what is the
  /// matter, and the way out of it. The speakers and screens stay under it.
  Widget? _panel(BuildContext context, PlayHome home) {
    Widget words(String text, [List<Widget> below = const []]) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: PlayCard(
            padding: const EdgeInsets.all(22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Text(text, style: const TextStyle(fontSize: 18, height: 1.4))),
              if (below.isNotEmpty) ...[const SizedBox(height: 18), Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: below)],
            ]),
          ),
        );
    Widget other(String text, VoidCallback go) => TextButton(
          style: TextButton.styleFrom(foregroundColor: context.playInk, minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 8), textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
          onPressed: go,
          child: Text(text),
        );
    if (home.service == 'apple') {
      if (!home.has('configured', 'apple')) return words(tr('Not set up on this back office yet.'));
      if (!AppleMusicOnDevice.native) {
        return words(
          home.has('apple', 'connected')
              ? tr('Connected. Apple Music plays on the device where it is open. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.')
              : tr('Connect the venue\'s Apple Music subscription on the device that plays.'),
          [FilledButton(onPressed: () => _connect(apple: true), child: Text(tr('Open Apple Music player')))],
        );
      }
      if (home.has('apple', 'connected')) return null;
      return words(tr('Connect the venue\'s Apple Music subscription. It plays on this device; send it to speakers with AirPlay.'), [FilledButton(onPressed: _busy ? null : _connectApple, child: Text(_busy ? tr('Connecting…') : tr('Connect Apple Music')))]);
    }
    if (!home.has('configured', 'spotify')) return words(tr('Not set up on this back office yet.'));
    if (_home.refused) {
      return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: SpotifyRefusedNotice(account: '${home.spotifyAccount['account'] ?? ''}', byVesopa: home.spotifyAccount['refused_why'] == 'vesopa', onOther: _changeSpotify, onTryAgain: () => unawaited(_load())));
    }
    if (!home.has('spotify', 'connected')) {
      return words(home.spotifyAccount['status'] == 'expired' ? tr('Spotify asked to be connected again.') : tr('Connect the venue\'s Spotify Premium account to choose music and speakers from here.'), [SpotifyConnectButton(onPressed: _connectSpotifyHere), other(tr('Use another phone instead'), _connect)]);
    }
    if (home.spotifyAccount['premium'] == false) {
      return words(tr('This account is not Premium: Spotify does not let it be controlled.'), [FilledButton(onPressed: _changeSpotify, child: Text(tr('Use another account')))]);
    }
    return null;
  }
}

/// Whose account it is, with what can be done about it.
class _Who extends StatelessWidget {
  const _Who({required this.name, required this.action, required this.onAction, this.across = false});
  final String name, action;
  final VoidCallback onAction;

  /// On one line, from side to side (a phone).
  final bool across;

  @override
  Widget build(BuildContext context) {
    final who = Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w700));
    final what = Text(action, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, height: 1.25, fontWeight: FontWeight.w700, color: context.playInk));
    // The two lines are one thing to touch.
    return Semantics(
      container: true,
      button: true,
      child: InkWell(
        key: const ValueKey('play-account'),
        borderRadius: BorderRadius.circular(10),
        onTap: onAction,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: across && context.playText < 1.4
              ? Row(children: [Expanded(child: who), const SizedBox(width: 12), what])
              : Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [who, what]),
        ),
      ),
    );
  }
}

/// Looks like a field, and opens the search with the keyboard up.
class _SearchField extends StatelessWidget {
  const _SearchField({required this.onTap});

  /// Null: no music to search in yet.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        enabled: onTap != null,
        label: tr('Search'),
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: context.goCard,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: context.playLine)),
          child: InkWell(
            key: const ValueKey('play-search'),
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 54),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Icon(Icons.search_rounded, size: 28, color: onTap == null ? context.playQuiet.withValues(alpha: 0.5) : context.goText),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tr('Search'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, color: context.playQuiet))),
                ]),
              ),
            ),
          ),
        ),
      );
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
          Text(tr('Apple Music'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ])),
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
