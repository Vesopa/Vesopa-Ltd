// Vesopa Play (owner, 2026-12-19): the venue's Spotify and Apple Music from
// Vesopa Go. The back office keeps the Spotify sign-in (vesopa_server
// src/play.js); this page steers it through the till endpoints
// /till/play/...: now playing, play / pause / skip, volume, choose the speaker
// (favourites first), search and playlists.
//
// Connecting happens on the manager's own phone: "Connect" makes a 15-minute
// code and shows play.vesopa.com/connect?code=… as a QR, so no music password
// is typed into a shared device.
//
// Apple Music has no Spotify Connect, so it plays where it is signed in: the
// Apple Music button opens the Vesopa Play player (play.vesopa.com/player).
//
// Spotify's design guidelines: the official logo (assets/play), artwork
// unchanged with rounded corners and nothing on top, and "PLAY ON SPOTIFY"
// linking every song back.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../theme.dart';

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

  TapApi get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refreshPlayer());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  static List<Map<String, dynamic>> _list(Object? v) =>
      [for (final x in (v as List?) ?? const []) if (x is Map) Map<String, dynamic>.from(x)];

  bool get _spotifyOn => (_status?['spotify'] as Map?)?['connected'] == true;

  Future<void> _load() async {
    try {
      final s = await _api.getJson('/till/play/status');
      setState(() { _status = s; _error = null; });
      if (_spotifyOn) {
        await Future.wait([_refreshPlayer(), _loadDevices(), _loadPlaylists()]);
      }
    } on TapApiError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _refreshPlayer() async {
    if (!_spotifyOn || !mounted) return;
    try {
      final p = await _api.getJson('/till/play/spotify/player');
      if (mounted) setState(() => _player = p);
    } on TapApiError catch (_) {/* shown on the next action */}
  }

  Future<void> _loadDevices() async {
    try {
      final d = await _api.getJson('/till/play/spotify/devices');
      if (mounted) setState(() => _devices = _list(d['devices']));
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadPlaylists() async {
    try {
      final d = await _api.getJson('/till/play/spotify/playlists');
      if (mounted) setState(() => _playlists = _list(d['items']));
    } on TapApiError catch (_) {}
  }

  Future<void> _act(String action, [Map<String, Object?> body = const {}]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _api.put('/till/play/spotify/$action', body);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await _refreshPlayer();
      if (action == 'transfer') await _loadDevices();
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runSearch() async {
    final q = _search.text.trim();
    if (q.isEmpty) return;
    try {
      final r = await _api.getJson('/till/play/spotify/search?q=${Uri.encodeQueryComponent(q)}');
      setState(() => _results = r);
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _connect({bool apple = false}) async {
    try {
      final r = await _api.post('/till/play/link', const {});
      if (!mounted) return;
      final code = r['code'] as String;
      final url = r['url'] as String;
      if (apple) {
        final player = url.replaceFirst('/connect?', '/player?');
        await launchUrl(Uri.parse(player), mode: LaunchMode.externalApplication);
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Connect music', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('Scan with the phone that has the venue\'s Spotify or Apple Music account, or open play.vesopa.com and type the code.',
                textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Container(color: Colors.white, padding: const EdgeInsets.all(10), child: QrImageView(data: url, size: 200)),
            const SizedBox(height: 12),
            SelectableText(code, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 6)),
            const Text('Valid for 15 minutes'),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication), child: const Text('Open here instead')),
          ]),
        ),
      );
      _load();
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Widget _logo(BuildContext context, {double height = 26}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SvgPicture.asset(dark ? 'assets/play/spotify-logo-white.svg' : 'assets/play/spotify-logo-black.svg',
        height: height, semanticsLabel: 'Spotify');
  }

  Widget _art(String? url, double size) => url == null
      ? SizedBox(width: size, height: size)
      : ClipRRect(borderRadius: BorderRadius.circular(size > 120 ? 8 : 4), child: Image.network(url, width: size, height: size, fit: BoxFit.cover));

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('Vesopa Play'), actions: [
        IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh'),
      ]),
      body: s == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                if (s['enabled'] == false)
                  const Card(child: ListTile(leading: Icon(Icons.music_off_rounded), title: Text('Vesopa Play is switched off'), subtitle: Text('An admin switches it on in the back office, under Vesopa Play (Music).'))),
                if (s['enabled'] != false) ...[
                  _spotifyCard(context, s),
                  if (_spotifyOn) ...[
                    const SizedBox(height: 12),
                    _speakersCard(context),
                    const SizedBox(height: 12),
                    _searchCard(context),
                    if (_playlists.isNotEmpty) ...[const SizedBox(height: 12), _playlistsCard(context)],
                  ],
                  const SizedBox(height: 12),
                  _appleCard(context, s),
                ],
              ]),
            ),
    );
  }

  Widget _spotifyCard(BuildContext context, Map<String, dynamic> s) {
    final sp = Map<String, dynamic>.from((s['spotify'] as Map?) ?? const {});
    if ((s['configured'] as Map?)?['spotify'] != true) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _logo(context), const SizedBox(height: 8), const Text('Not set up on this back office yet.'),
      ])));
    }
    if (!_spotifyOn) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _logo(context),
        const SizedBox(height: 8),
        Text(sp['status'] == 'expired' ? 'Spotify asked to be connected again.' : 'Connect the venue\'s Spotify Premium account to choose music and speakers from here.'),
        const SizedBox(height: 12),
        SpotifyConnectButton(onPressed: () => _connect()),
      ])));
    }
    final p = _player ?? const {};
    final item = p['item'] is Map ? Map<String, dynamic>.from(p['item'] as Map) : null;
    final device = p['device'] is Map ? Map<String, dynamic>.from(p['device'] as Map) : null;
    final playing = p['playing'] == true;
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [_logo(context, height: 24), const Spacer(), if (sp['account'] != null) Text('${sp['account']}', style: const TextStyle(color: Tp.muted))]),
      if (sp['premium'] == false) const Padding(padding: EdgeInsets.only(top: 8), child: Text('This account is not Premium: Spotify does not let it be controlled.', style: TextStyle(color: Tp.danger))),
      const SizedBox(height: 12),
      if (item != null)
        Row(children: [
          _art(item['image'] as String?, 96),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${item['name']}', style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(((item['artists'] as List?) ?? const []).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Tp.muted)),
            if (device != null) Text('On ${device['name']}', style: const TextStyle(color: Tp.muted, fontSize: 13)),
            if (item['link'] != null)
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                onPressed: () => launchUrl(Uri.parse(item['link'] as String), mode: LaunchMode.externalApplication),
                child: const Text('PLAY ON SPOTIFY'),
              ),
          ])),
        ])
      else
        Text(device == null ? 'Nothing playing. Choose a speaker below.' : 'Nothing playing on ${device['name']}.'),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(iconSize: 36, onPressed: () => _act('previous'), icon: const Icon(Icons.skip_previous_rounded), tooltip: 'Back'),
        const SizedBox(width: 8),
        IconButton.filled(iconSize: 44, onPressed: () => _act(playing ? 'pause' : 'play', {if (device != null) 'device_id': device['id']}),
            icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded), tooltip: playing ? 'Pause' : 'Play'),
        const SizedBox(width: 8),
        IconButton(iconSize: 36, onPressed: () => _act('next'), icon: const Icon(Icons.skip_next_rounded), tooltip: 'Next'),
      ]),
      if (device != null && device['supports_volume'] != false)
        Row(children: [
          const Icon(Icons.volume_down_rounded),
          Expanded(child: _VolumeSlider(value: ((device['volume'] as num?) ?? 50).toDouble(), onDone: (v) => _act('volume', {'volume': v.round()}))),
          const Icon(Icons.volume_up_rounded),
        ]),
    ])));
  }

  Widget _speakersCard(BuildContext context) => Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(title: const Text('Speakers'), subtitle: const Text('Tap a speaker to play there. Starred ones are the venue\'s own.'),
              trailing: IconButton(onPressed: _loadDevices, icon: const Icon(Icons.refresh_rounded))),
          if (_devices.isEmpty)
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 16), child: Text('No speakers are on. Switch a speaker on, or open Spotify on a till or phone.')),
          for (final d in _devices)
            ListTile(
              leading: Icon(_deviceIcon('${d['type']}')),
              title: Text('${d['name']}'),
              subtitle: Text([if (d['active'] == true) 'Playing', if (d['favourite'] == true) 'Favourite', if (d['volume'] != null) '${d['volume']}%'].join(' · ')),
              trailing: d['active'] == true ? const Icon(Icons.graphic_eq_rounded, color: Tp.brandLime) : (d['favourite'] == true ? const Icon(Icons.star_rounded) : null),
              onTap: d['active'] == true || d['restricted'] == true ? null : () => _act('transfer', {'device_id': d['id']}),
            ),
        ]),
      );

  static IconData _deviceIcon(String type) => switch (type.toLowerCase()) {
        'computer' => Icons.computer_rounded,
        'smartphone' => Icons.smartphone_rounded,
        'tablet' => Icons.tablet_rounded,
        'tv' => Icons.tv_rounded,
        'castaudio' || 'castvideo' => Icons.cast_rounded,
        _ => Icons.speaker_rounded,
      };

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
        decoration: InputDecoration(hintText: 'Search songs, albums, playlists', prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: IconButton(onPressed: _runSearch, icon: const Icon(Icons.arrow_forward_rounded))),
      ),
      for (final t in [...playlists.take(4), ...albums.take(4), ...tracks])
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: _art(t['image'] as String?, 48),
          title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(_kind(t), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if ('${t['uri']}'.startsWith('spotify:track:'))
              IconButton(tooltip: 'Add to queue', onPressed: () => _queue('${t['uri']}'), icon: const Icon(Icons.queue_music_rounded)),
            IconButton(tooltip: 'Play', onPressed: () => _act('play', {'uri': t['uri']}), icon: const Icon(Icons.play_circle_rounded)),
          ]),
        ),
    ])));
  }

  String _kind(Map<String, dynamic> t) {
    final uri = '${t['uri']}';
    final who = t['artists'] is List ? (t['artists'] as List).join(', ') : (t['owner'] ?? '');
    final kind = uri.split(':').length > 1 ? uri.split(':')[1] : '';
    return [kind[0].toUpperCase() + kind.substring(1), if ('$who'.isNotEmpty) '$who'].join(' · ');
  }

  Future<void> _queue(String uri) async {
    try {
      await _api.post('/till/play/spotify/queue', {'uri': uri});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to the queue')));
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Widget _playlistsCard(BuildContext context) => Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const ListTile(title: Text('Playlists')),
          for (final p in _playlists.take(30))
            ListTile(
              leading: _art(p['image'] as String?, 48),
              title: Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text([if (p['owner'] != null) '${p['owner']}', if (p['tracks'] != null) '${p['tracks']} songs'].join(' · ')),
              trailing: const Icon(Icons.play_circle_rounded),
              onTap: () => _act('play', {'uri': p['uri']}),
            ),
        ]),
      );

  Widget _appleCard(BuildContext context, Map<String, dynamic> s) {
    final am = Map<String, dynamic>.from((s['apple'] as Map?) ?? const {});
    final ready = (s['configured'] as Map?)?['apple'] == true;
    return Card(child: ListTile(
      // Apple's own Apple Music icon (Apple Services Marketing Tools), unaltered.
      leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: SvgPicture.asset('assets/play/apple-music-icon.svg', width: 36, height: 36)),
      title: const Text('Apple Music'),
      subtitle: Text(!ready
          ? 'Not set up on this back office yet.'
          : am['connected'] == true
              ? 'Connected. Apple Music plays on the device where it is open. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.'
              : 'Connect the venue\'s Apple Music subscription on the device that plays: the till, an iPad, or a phone by the speakers.'),
      trailing: ready ? FilledButton.tonal(onPressed: () => _connect(apple: true), child: const Text('Open Apple Music player')) : null,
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
        label: '$words Spotify',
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
                SvgPicture.asset('assets/play/spotify-logo-green.svg', height: 28, semanticsLabel: 'Spotify'),
              ]),
            ),
          ),
        ),
      );
}

/// A volume slider that only sends when the finger lifts.
class _VolumeSlider extends StatefulWidget {
  const _VolumeSlider({required this.value, required this.onDone});
  final double value;
  final ValueChanged<double> onDone;
  @override
  State<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<_VolumeSlider> {
  double? _drag;
  @override
  Widget build(BuildContext context) => Slider(
        value: (_drag ?? widget.value).clamp(0, 100),
        max: 100,
        onChanged: (v) => setState(() => _drag = v),
        onChangeEnd: (v) { widget.onDone(v); setState(() => _drag = null); },
      );
}
