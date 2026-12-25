// Vesopa Play on the till (owner, 2026-12-19): the venue's Spotify and Apple
// Music. Now playing, play / pause / skip, volume, choose the speaker
// (favourites first), search, playlists, and "Use this till as a speaker"
// (Spotify Soloist, data/play_api.dart).
//
// Connecting happens on the manager's own phone: Connect shows a QR and a
// code for play.vesopa.com, so no music password is typed into the till.
//
// Spotify's design guidelines: the official logo (assets/play), artwork
// unchanged with rounded corners and nothing on top, and "PLAY ON SPOTIFY"
// linking every song back.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/play_api.dart';
import '../data/session_controller.dart';
import 'theme.dart';
import 'widgets/wallet_qr.dart';
import 'package:vesopa_epos/l10n/tr.dart';

class PlayPage extends ConsumerStatefulWidget {
  const PlayPage({super.key});
  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage> {
  Map<String, dynamic>? _status;
  Map<String, dynamic>? _player;
  List<Map<String, dynamic>> _devices = const [];
  List<Map<String, dynamic>> _playlists = const [];
  Map<String, dynamic>? _results;
  String? _error;
  bool _busy = false;
  Timer? _timer;
  final _search = TextEditingController();
  bool _speakerOn = false;
  // The song's position between answers, a slider being dragged, and a
  // volume chosen with - / + that waits 300 ms before it is sent.
  DateTime _at = DateTime.now();
  double? _dragMs;
  int? _volume;
  Timer? _volumeSend;
  Timer? _tick;
  String _speakerName = tr('Vesopa Till');

  PlayApi get _api => ref.read(playApiProvider);

  @override
  void initState() {
    super.initState();
    _load();
    // The player and the speakers keep themselves up to date (no refresh buttons).
    _timer = Timer.periodic(const Duration(seconds: 5), (_) { _refreshPlayer(); if (_spotifyOn) _loadDevices(); });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted && _player?['playing'] == true) setState(() {}); });
    final s = ref.read(sessionControllerProvider).value;
    final fallback = '${s?.officeName ?? 'Vesopa'} Till';
    TillSpeakerPrefs.read(fallback).then((p) { if (mounted) setState(() { _speakerOn = p.on; _speakerName = p.name; }); });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tick?.cancel();
    _volumeSend?.cancel();
    _search.dispose();
    super.dispose();
  }

  static List<Map<String, dynamic>> _list(Object? v) =>
      [for (final x in (v as List?) ?? const []) if (x is Map) Map<String, dynamic>.from(x)];

  bool get _spotifyOn => (_status?['spotify'] as Map?)?['connected'] == true;

  void _toast(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _load() async {
    try {
      final s = await _api.status();
      setState(() { _status = s; _error = null; });
      if (_spotifyOn) await Future.wait([_refreshPlayer(), _loadDevices(), _loadPlaylists()]);
    } on PlayException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _refreshPlayer() async {
    if (!_spotifyOn || !mounted) return;
    try {
      final p = await _api.get('/spotify/player');
      if (mounted) {
        setState(() {
          _player = p;
          _at = DateTime.now();
          if (_volumeSend?.isActive != true) _volume = ((p['device'] as Map?)?['volume'] as num?)?.toInt();
        });
      }
    } on PlayException catch (_) {}
  }

  Future<void> _loadDevices() async {
    try {
      final d = await _api.get('/spotify/devices');
      if (mounted) setState(() => _devices = _list(d['devices']));
    } on PlayException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadPlaylists() async {
    try {
      final d = await _api.get('/spotify/playlists');
      if (mounted) setState(() => _playlists = _list(d['items']));
    } on PlayException catch (_) {}
  }

  Future<void> _act(String action, [Map<String, Object?> body = const {}]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      try {
        await _api.action(action, body);
      } on PlayException catch (e) {
        // No Spotify speaker on (owner, 2026-12-20): pick one, or make this
        // till the speaker, instead of only saying so.
        if (e.status != 404 || action != 'play') rethrow;
        await _speakerFallback('${body['uri'] ?? ''}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await _refreshPlayer();
      if (action == 'transfer') await _loadDevices();
    } on PlayException catch (e) {
      if (mounted) _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runSearch() async {
    final q = _search.text.trim();
    if (q.isEmpty) return;
    try {
      final r = await _api.get('/spotify/search?q=${Uri.encodeQueryComponent(q)}');
      setState(() => _results = r);
    } on PlayException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  /// Spotify's own sign-in on this till (browser, back to the till by itself).
  Future<void> _connectSpotifyHere() async {
    _toast(tr('Sign in to Spotify in the browser window that opens.'));
    try {
      final done = await _api.connectSpotifyHere();
      if (!mounted) return;
      _toast(done['premium'] == false
          ? tr('{0} is connected, but it is not Premium: Spotify only lets Premium accounts be controlled.', [done['account']])
          : tr('{0} is connected.', [done['account']]));
      await _load();
    } on PlayException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  Future<void> _connect({bool apple = false, bool player = false}) async {
    try {
      final r = await _api.link();
      if (!mounted) return;
      final code = r['code'] as String;
      final url = r['url'] as String;
      if (apple) {
        // Connect with Apple Music: Apple's own MusicKit sign-in starts at once
        // in the browser; the player plays on this till afterwards.
        await launchUrl(Uri.parse(player ? url.replaceFirst('/connect?', '/player?') : '$url&apple=1'), mode: LaunchMode.externalApplication);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Connect music')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            // Sign in on the till (owner, 2026-12-19): Spotify's and Apple's
            // own sign-in pages, in the till's browser.
            FilledButton.icon(
              onPressed: () { Navigator.pop(ctx); launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication); },
              icon: const Icon(Icons.login),
              label: Text(tr('Sign in on this till')),
            ),
            const SizedBox(height: 16),
            Text(tr('Or scan with the phone that has the venue\'s Spotify or Apple Music account, or open play.vesopa.com and type the code.'),
                textAlign: TextAlign.center),
            const SizedBox(height: 16),
            WalletQr(data: url, size: 200),
            const SizedBox(height: 12),
            SelectableText(code, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 6)),
            Text(tr('Valid for 15 minutes')),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Done')))],
        ),
      );
      _load();
    } on PlayException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  /// Play with no active speaker: the venue's favourite (or the first one
  /// on) takes over; with none on, this till becomes the speaker (Spotify
  /// Soloist) and plays.
  /// Play with no active speaker (owner, 2026-12-20): the venue's favourite
  /// (or the first one on) takes over; with none on, the Spotify app on this
  /// till (Spotify's own Windows app) is opened, becomes the speaker, and plays.
  Future<void> _speakerFallback(String uri) async {
    List<Map<String, dynamic>> live() => [for (final d in _devices) if (d['restricted'] != true) d];
    await _loadDevices();
    var list = live();
    if (list.isEmpty && Platform.isWindows) {
      final opened = await launchUrl(Uri.parse(uri.isEmpty ? 'spotify:' : uri), mode: LaunchMode.externalApplication).catchError((Object _) => false);
      if (!opened) {
        throw PlayException(tr('Install the Spotify app on this till (Microsoft Store or spotify.com/download) and sign in with the venue\'s account, then press Play.'));
      }
      for (var i = 0; i < 10 && list.isEmpty; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        await _loadDevices();
        list = live();
      }
      if (list.isEmpty) {
        throw PlayException(tr('Spotify is opening on this till. Sign in there with the venue\'s account if it asks, then press Play again.'));
      }
    }
    if (list.isEmpty) throw PlayException(tr('No Spotify speaker is on. Open Spotify on a speaker, phone or this till.'));
    final computer = list.where((d) => '${d['type']}'.toLowerCase() == 'computer');
    final pick = list.firstWhere((d) => d['favourite'] == true, orElse: () => computer.isNotEmpty ? computer.first : list.first);
    await _api.action('transfer', {'device_id': pick['id'], 'play': uri.isEmpty});
    if (uri.isNotEmpty) await _api.action('play', {'uri': uri, 'device_id': pick['id']});
    await _loadDevices();
  }

  Future<void> _setSpeaker(bool on) async {
    setState(() => _speakerOn = on);
    await TillSpeakerPrefs.write(on: on, name: _speakerName);
    final host = ref.read(soloistHostProvider.notifier);
    if (on) {
      await host.start(_api, _speakerName);
      Future<void>.delayed(const Duration(seconds: 6), _loadDevices);
    } else {
      host.stop();
    }
  }

  Widget _logo(BuildContext context, {double height = 26}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Image.asset(dark ? 'assets/play/spotify-logo-white.png' : 'assets/play/spotify-logo-black.png',
        height: height, semanticLabel: tr('Spotify'));
  }

  Widget _art(String? url, double size) => url == null
      ? SizedBox(width: size, height: size)
      : ClipRRect(borderRadius: BorderRadius.circular(size > 120 ? 8 : 4), child: Image.network(url, width: size, height: size, fit: BoxFit.contain));

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Vesopa Play')), actions: [
        IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: tr('Refresh')),
      ]),
      body: s == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
          : LayoutBuilder(builder: (context, c) {
              final wide = c.maxWidth > 900;
              final left = <Widget>[
                if (s['enabled'] == false)
                  Card(child: ListTile(leading: Icon(Icons.music_off), title: Text(tr('Vesopa Play is switched off')), subtitle: Text(tr('An admin switches it on in the back office, under Vesopa Play (Music).')))),
                if (s['enabled'] != false) ...[
                  _spotifyCard(context, s),
                  if (_spotifyOn) _speakersCard(context),
                  if (SoloistHost.supported) _tillSpeakerCard(context),
                  _appleCard(context, s),
                ],
              ];
              final right = <Widget>[
                if (s['enabled'] != false && _spotifyOn) ...[
                  _searchCard(context),
                  if (_playlists.isNotEmpty) _playlistsCard(context),
                ],
              ];
              if (!wide) return ListView(padding: const EdgeInsets.all(16), children: [...left, ...right]);
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: ListView(padding: const EdgeInsets.all(16), children: left)),
                Expanded(child: ListView(padding: const EdgeInsets.all(16), children: right)),
              ]);
            }),
    );
  }

  Widget _spotifyCard(BuildContext context, Map<String, dynamic> s) {
    final sp = Map<String, dynamic>.from((s['spotify'] as Map?) ?? const {});
    if ((s['configured'] as Map?)?['spotify'] != true) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _logo(context), const SizedBox(height: 8), Text(tr('Not set up on this back office yet.')),
      ])));
    }
    if (!_spotifyOn) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _logo(context),
        const SizedBox(height: 8),
        Text(sp['status'] == 'expired' ? tr('Spotify asked to be connected again.') : tr('Connect the venue\'s Spotify Premium account to choose music and speakers from the till.')),
        const SizedBox(height: 12),
        SpotifyConnectButton(onPressed: _connectSpotifyHere),
        TextButton(onPressed: () => _connect(), child: Text(tr('Use a phone instead'))),
      ])));
    }
    final p = _player ?? const {};
    final item = p['item'] is Map ? Map<String, dynamic>.from(p['item'] as Map) : null;
    final device = p['device'] is Map ? Map<String, dynamic>.from(p['device'] as Map) : null;
    final playing = p['playing'] == true;
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [_logo(context, height: 24), const Spacer(), if (sp['account'] != null) Text('${sp['account']}', style: const TextStyle(color: Pos.graphite))]),
      if (sp['premium'] == false) Padding(padding: EdgeInsets.only(top: 8), child: Text(tr('This account is not Premium: Spotify does not let it be controlled.'), style: TextStyle(color: Pos.red))),
      if (sp['reconnect_soon'] == true) Padding(padding: EdgeInsets.only(top: 8), child: Text(tr('Spotify asks for a new sign-in every 180 days: connect again soon.'), style: TextStyle(color: Pos.amber))),
      const SizedBox(height: 12),
      if (item != null)
        Row(children: [
          _art(item['image'] as String?, 120),
          const SizedBox(width: 16),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${item['name']}', style: Theme.of(context).textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(((item['artists'] as List?) ?? const []).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Pos.graphite)),
            if (device != null) Text(tr('On {0}', [device['name']]), style: const TextStyle(color: Pos.graphite)),
            if (item['link'] != null)
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => launchUrl(Uri.parse(item['link'] as String), mode: LaunchMode.externalApplication),
                child: Text(tr('PLAY ON SPOTIFY')),
              ),
          ])),
        ])
      else
        Text(device == null ? tr('Nothing playing. Choose a speaker.') : tr('Nothing playing on {0}.', [device['name']])),
      if (item != null && ((item['duration_ms'] as num?) ?? 0) > 0) _position(item, playing),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(iconSize: 44, onPressed: () => _act('previous'), icon: const Icon(Icons.skip_previous), tooltip: tr('Back')),
        const SizedBox(width: 12),
        IconButton.filled(iconSize: 56, onPressed: () => _act(playing ? 'pause' : 'play', {if (device != null) 'device_id': device['id']}),
            icon: Icon(playing ? Icons.pause : Icons.play_arrow), tooltip: playing ? tr('Pause') : tr('Play')),
        const SizedBox(width: 12),
        IconButton(iconSize: 44, onPressed: () => _act('next'), icon: const Icon(Icons.skip_next), tooltip: tr('Next')),
      ]),
      if (device != null && device['supports_volume'] != false)
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton.filledTonal(iconSize: 32, onPressed: () => _stepVolume(-10), icon: const Icon(Icons.volume_down), tooltip: tr('Quieter')),
          SizedBox(width: 72, child: Text('${_volume ?? '–'}%', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontFeatures: [FontFeature.tabularFigures()]))),
          IconButton.filledTonal(iconSize: 32, onPressed: () => _stepVolume(10), icon: const Icon(Icons.volume_up), tooltip: tr('Louder')),
        ]),
    ])));
  }

  static String _clock(int ms) {
    final s = (ms / 1000).floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// Drag to move through the song; it runs on by itself between answers.
  Widget _position(Map<String, dynamic> item, bool playing) {
    final dur = (item['duration_ms'] as num).toInt();
    final base = ((_player?['progress_ms'] as num?) ?? 0).toInt();
    final live = playing ? base + DateTime.now().difference(_at).inMilliseconds : base;
    final pos = (_dragMs?.round() ?? live).clamp(0, dur);
    return Column(children: [
      Slider(
        value: pos.toDouble(),
        max: dur.toDouble(),
        onChanged: (v) => setState(() => _dragMs = v),
        onChangeEnd: (v) { setState(() => _dragMs = null); _act('seek', {'position_ms': v.round()}); },
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(children: [Text(_clock(pos), style: const TextStyle(color: Pos.graphite)), const Spacer(), Text(_clock(dur), style: const TextStyle(color: Pos.graphite))]),
      ),
    ]);
  }

  /// - and +: the number changes now, Spotify hears it 300 ms after the last tap.
  void _stepVolume(int by) {
    final v = ((_volume ?? 50) + by).clamp(0, 100);
    setState(() => _volume = v);
    _volumeSend?.cancel();
    _volumeSend = Timer(const Duration(milliseconds: 300), () => _api.action('volume', {'volume': v}).catchError((Object _) => <String, dynamic>{}));
  }

  Widget _speakersCard(BuildContext context) => Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(title: Text(tr('Speakers')), subtitle: Text(tr('Tap a speaker to play there. Asleep ones wake when they can.'))),
          if (_devices.isEmpty)
            Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 16), child: Text(tr('No speakers are on. Switch a speaker on, or use this till as a speaker below.'))),
          for (final d in _devices)
            ListTile(
              leading: Icon(switch ('${d['type']}'.toLowerCase()) {
                'computer' => Icons.computer, 'smartphone' => Icons.smartphone, 'tablet' => Icons.tablet, 'tv' => Icons.tv,
                'castaudio' || 'castvideo' => Icons.cast, _ => Icons.speaker }),
              title: Text('${d['name']}'),
              subtitle: Text([if (d['asleep'] == true) tr('Asleep'), if (d['active'] == true) tr('Playing'), if (d['favourite'] == true) tr('Favourite'), if (d['volume'] != null) '${d['volume']}%'].join(' · ')),
              trailing: d['active'] == true ? const Icon(Icons.graphic_eq, color: Pos.brand) : (d['favourite'] == true ? const Icon(Icons.star) : null),
              onTap: d['active'] == true || d['restricted'] == true ? null : () => _act('transfer', {'device_id': d['id']}),
            ),
        ]),
      );

  Widget _tillSpeakerCard(BuildContext context) {
    final host = ref.watch(soloistHostProvider);
    return Card(child: Column(children: [
      SwitchListTile(
        value: _speakerOn,
        onChanged: (v) => _setSpeaker(v),
        secondary: const Icon(Icons.speaker_group),
        title: Text(tr('Use this till as a speaker')),
        subtitle: Text(host.message ?? tr('Plays Spotify through this till\'s own speakers or sound system, as "{0}".', [_speakerName])),
      ),
      if (_speakerOn && host.phase == 'running' && !host.loggedIn)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(children: [
            Expanded(child: Text(tr('First time only: on a phone on this Wi-Fi, open Spotify, tap the speaker icon and choose this till.'))),
            TextButton(onPressed: () => ref.read(soloistHostProvider.notifier).command('activate'), child: Text(tr('Link now'))),
          ]),
        ),
    ]));
  }

  Widget _searchCard(BuildContext context) {
    final r = _results;
    final tracks = _list(r?['tracks']);
    final playlists = _list(r?['playlists']);
    final albums = _list(r?['albums']);
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(
        controller: _search,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _runSearch(),
        decoration: InputDecoration(hintText: tr('Search songs, albums, playlists'), prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(onPressed: _runSearch, icon: const Icon(Icons.arrow_forward))),
      ),
      for (final t in [...playlists.take(4), ...albums.take(4), ...tracks])
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: _art(t['image'] as String?, 52),
          title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(_kind(t), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if ('${t['uri']}'.startsWith('spotify:track:'))
              IconButton(tooltip: tr('Add to queue'), onPressed: () => _queue('${t['uri']}'), icon: const Icon(Icons.queue_music)),
            IconButton(tooltip: tr('Play'), onPressed: () => _act('play', {'uri': t['uri']}), icon: const Icon(Icons.play_circle)),
          ]),
        ),
    ])));
  }

  String _kind(Map<String, dynamic> t) {
    final parts = '${t['uri']}'.split(':');
    final kind = parts.length > 1 && parts[1].isNotEmpty ? parts[1][0].toUpperCase() + parts[1].substring(1) : '';
    final who = t['artists'] is List ? (t['artists'] as List).join(', ') : '${t['owner'] ?? ''}';
    return [kind, if (who.isNotEmpty) who].join(' · ');
  }

  Future<void> _queue(String uri) async {
    try {
      await _api.queue(uri);
      if (mounted) _toast(tr('Added to the queue'));
    } on PlayException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  Widget _playlistsCard(BuildContext context) => Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(title: Text(tr('Playlists'))),
          for (final p in _playlists.take(30))
            ListTile(
              leading: _art(p['image'] as String?, 52),
              title: Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text([if (p['owner'] != null) '${p['owner']}', if (p['tracks'] != null) '${p['tracks']} songs'].join(' · ')),
              trailing: const Icon(Icons.play_circle),
              onTap: () => _act('play', {'uri': p['uri']}),
            ),
        ]),
      );

  Widget _appleCard(BuildContext context, Map<String, dynamic> s) {
    final am = Map<String, dynamic>.from((s['apple'] as Map?) ?? const {});
    final ready = (s['configured'] as Map?)?['apple'] == true;
    return Card(child: ListTile(
      // Apple's own Apple Music icon (Apple Services Marketing Tools), unaltered.
      leading: Image.asset('assets/play/apple-music-icon.png', width: 40, height: 40, semanticLabel: ''),
      title: Text(tr('Apple Music')),
      subtitle: Text(!ready
          ? tr('Not set up on this back office yet.')
          : am['connected'] == true
              ? tr('Connected. Apple Music plays on the device where it is open. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.')
              : tr('Connect the venue\'s Apple Music subscription on the device that plays: the till, an iPad, or a phone by the speakers.')),
      trailing: ready && !Platform.isIOS
          ? FilledButton.tonal(
              onPressed: () => _connect(apple: true, player: am['connected'] == true),
              child: Text(am['connected'] == true ? tr('Open Apple Music player') : tr('Connect with Apple Music')),
            )
          : null,
    ));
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
        label: tr('{0} Spotify', [tr(words)]),
        child: Material(
          color: Colors.black,
          shape: const StadiumBorder(side: BorderSide(color: Color(0xFF2A2A2A))),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(tr(words), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 17)),
                const SizedBox(width: 12),
                Image.asset('assets/play/spotify-logo-green.png', height: 30, semanticLabel: tr('Spotify')),
              ]),
            ),
          ),
        ),
      );
}
