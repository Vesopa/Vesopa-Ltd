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
import '../../play/apple_music.dart';
import '../../play/play_notice.dart';
import '../../play/videos_page.dart';
import '../theme.dart';

List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v as List?) ?? const []) if (x is Map) Map<String, dynamic>.from(x)];

String _clock(int ms) {
  final s = (ms / 1000).floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

Widget _art(String? url, double size) => url == null
    ? SizedBox(width: size, height: size)
    : ClipRRect(borderRadius: BorderRadius.circular(size > 120 ? 8 : 4), child: Image.network(url, width: size, height: size, fit: BoxFit.cover));

Widget spotifyLogo(BuildContext context, {double height = 26}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return SvgPicture.asset(dark ? 'assets/play/spotify-logo-white.svg' : 'assets/play/spotify-logo-black.svg', height: height, semanticsLabel: 'Spotify');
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
  bool _videos = false; // the Music / Videos switch (owner, 2026-12-19)
  bool _hasVideos = false; // shown only when the venue has films (owner, 2026-12-20)
  late final PlayNowNotifier _now = ref.read(playNowProvider.notifier);

  TapApi get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _load();
    Future.microtask(() => _now.pageOpen = true);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _now.pageOpen = false;
    super.dispose();
  }

  bool get _spotifyOn => (_status?['spotify'] as Map?)?['connected'] == true;

  Future<void> _load() async {
    try {
      final s = await _api.getJson('/till/play/status');
      setState(() { _status = s; _error = null; });
      unawaited(_api.getJson('/api/display/adverts').then((r) {
        final any = ((r['adverts'] as List?) ?? const []).any((a) => a is Map && a['kind'] == 'video' && a['link'] != true);
        if (mounted) setState(() { _hasVideos = any; if (!any) _videos = false; });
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
        if (mounted) _say(context, back.queryParameters['error'] == 'access_denied' ? 'Spotify sign-in was cancelled.' : 'Spotify did not connect.');
        return;
      }
      final done = await _api.post('/till/play/spotify/finish', {'code': code, 'state': back.queryParameters['state']});
      if (mounted) {
        _say(context, done['premium'] == false
            ? '${done['account']} is connected, but it is not Premium: Spotify only lets Premium accounts be controlled.'
            : '${done['account']} is connected.');
      }
      await _load();
    } on PlatformException catch (e) {
      if (mounted) _say(context, e.code == 'CANCELED' ? 'Spotify sign-in was cancelled.' : 'Spotify sign-in could not open here. Use another phone instead.');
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
            Text('Connect music', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('Scan with the phone that has the venue\'s Spotify or Apple Music account, or open play.vesopa.com and type the code.', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Container(color: Colors.white, padding: const EdgeInsets.all(10), child: QrImageView(data: url, size: 180)),
            const SizedBox(height: 10),
            SelectableText(code, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 6)),
            const Text('Valid for 15 minutes'),
          ]),
        ),
      );
      _load();
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('Vesopa Play'), actions: [
        if (_spotifyOn) IconButton(onPressed: () => showPlayLibrary(context), icon: const Icon(Icons.library_music_rounded), tooltip: 'Library'),
        if (_spotifyOn) IconButton(onPressed: () => showPlaySearch(context), icon: const Icon(Icons.search_rounded), tooltip: 'Search'),
      ]),
      body: s == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                if (s['enabled'] == false)
                  const Card(child: ListTile(leading: Icon(Icons.music_off_rounded), title: Text('Vesopa Play is switched off'), subtitle: Text('An admin switches it on in the back office, under Vesopa Play (Music).'))),
                if (s['enabled'] != false && _hasVideos)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: false, icon: Icon(Icons.music_note_rounded), label: Text('Music')),
                        ButtonSegment(value: true, icon: Icon(Icons.smart_display_rounded), label: Text('Videos')),
                      ],
                      selected: {_videos},
                      onSelectionChanged: (v) => setState(() => _videos = v.first),
                    ),
                  ),
                if (s['enabled'] != false && _videos) const VenueVideos(),
                if (s['enabled'] != false && !_videos) ...[
                  _spotifyCard(context, s),
                  if (_spotifyOn && _playlists.isNotEmpty) ...[const SizedBox(height: 12), _playlistsCard(context)],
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
        spotifyLogo(context), const SizedBox(height: 8), const Text('Not set up on this back office yet.'),
      ])));
    }
    if (!_spotifyOn) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        spotifyLogo(context),
        const SizedBox(height: 8),
        Text(sp['status'] == 'expired' ? 'Spotify asked to be connected again.' : 'Connect the venue\'s Spotify Premium account to choose music and speakers from here.'),
        const SizedBox(height: 12),
        SpotifyConnectButton(onPressed: _connectSpotifyHere),
        TextButton(onPressed: () => _connect(), child: const Text('Use another phone instead')),
      ])));
    }
    final now = ref.watch(playNowProvider);
    final item = now.item;
    final device = now.device;
    final dur = now.durationMs;
    final pos = _dragMs?.round() ?? now.positionAt(DateTime.now());
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [spotifyLogo(context, height: 24), const Spacer(), if (sp['account'] != null) Text('${sp['account']}', style: const TextStyle(color: Tp.muted))]),
      if (sp['premium'] == false) const Padding(padding: EdgeInsets.only(top: 8), child: Text('This account is not Premium: Spotify does not let it be controlled.', style: TextStyle(color: Tp.danger))),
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
                child: const Text('PLAY ON SPOTIFY'),
              ),
          ])),
        ])
      else
        Text(device == null ? 'Nothing playing. Choose a speaker.' : 'Nothing playing on ${device['name']}.'),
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
        IconButton(iconSize: 36, onPressed: () => _guard(_now.previous), icon: const Icon(Icons.skip_previous_rounded), tooltip: 'Back'),
        const SizedBox(width: 8),
        IconButton.filled(iconSize: 44, onPressed: () => _guard(_now.toggle), icon: Icon(now.playing ? Icons.pause_rounded : Icons.play_arrow_rounded), tooltip: now.playing ? 'Pause' : 'Play'),
        const SizedBox(width: 8),
        IconButton(iconSize: 36, onPressed: () => _guard(_now.next), icon: const Icon(Icons.skip_next_rounded), tooltip: 'Next'),
      ]),
      const SizedBox(height: 8),
      if (SpotifyOnDevice.supported)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextButton.icon(
            onPressed: _playHere,
            icon: const Icon(Icons.phone_iphone_rounded),
            label: Text(MediaQuery.sizeOf(context).shortestSide >= 600 ? 'Play on this tablet (Spotify app)' : 'Play on this phone (Spotify app)'),
          ),
        ),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => showPlaySpeakers(context),
            icon: const Icon(Icons.speaker_group_rounded),
            label: Text(device == null ? 'Choose a speaker' : '${device['name']}', overflow: TextOverflow.ellipsis),
          ),
        ),
        if (device != null && device['supports_volume'] != false) ...[
          const SizedBox(width: 8),
          IconButton.filledTonal(onPressed: () => _now.stepVolume(-10), icon: const Icon(Icons.volume_down_rounded), tooltip: 'Quieter'),
          SizedBox(width: 48, child: Text('${now.volume ?? '–'}%', textAlign: TextAlign.center, style: const TextStyle(fontFeatures: Tp.tabular))),
          IconButton.filledTonal(onPressed: () => _now.stepVolume(10), icon: const Icon(Icons.volume_up_rounded), tooltip: 'Louder'),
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
    _say(context, 'Playing on this device through Spotify.');
    await Future<void>.delayed(const Duration(seconds: 2));
    await _now.refresh();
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
      title: const Text('Apple Music'),
      subtitle: Text(!ready
          ? 'Not set up on this back office yet.'
          : am['connected'] == true
              ? 'Connected. Apple Music plays on the device where it is open. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.'
              : 'Connect the venue\'s Apple Music subscription on the device that plays.'),
      trailing: ready ? FilledButton.tonal(onPressed: () => _connect(apple: true), child: const Text('Open Apple Music player')) : null,
    ));
  }
}

/// The speakers, in a bottom sheet: favourites first, the playing one marked.
Future<void> showPlaySpeakers(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SpeakersSheet(),
    );

class _SpeakersSheet extends ConsumerStatefulWidget {
  const _SpeakersSheet();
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
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text('Speakers', style: Theme.of(context).textTheme.titleLarge),
            subtitle: const Text('Tap one to play there. Asleep ones wake when they can.'),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!)),
          if (list == null && _error == null) const Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
          if (list != null && list.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                const Text('No speakers are on. Play here through this device\'s Spotify app, or switch a speaker on.', textAlign: TextAlign.center),
                if (SpotifyOnDevice.supported) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () async {
                      final why = await ref.read(playNowProvider.notifier).playHere();
                      if (!context.mounted) return;
                      if (why != null) {
                        setState(() => _error = why);
                      } else {
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.phone_iphone_rounded),
                    label: Text(MediaQuery.sizeOf(context).shortestSide >= 600 ? 'Play on this tablet' : 'Play on this phone'),
                  ),
                ],
              ]),
            ),
          if (list != null)
            Flexible(
              child: ListView(shrinkWrap: true, children: [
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
                              if (context.mounted) Navigator.pop(context);
                            } on TapApiError catch (e) {
                              if (mounted) setState(() { _moving = null; _error = e.message; });
                            }
                          },
                  ),
              ]),
            ),
          const SizedBox(height: 8),
        ]),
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
                hintText: 'Search songs, albums, playlists',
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
                        tooltip: 'Add to queue',
                        onPressed: () async {
                          try {
                            await ref.read(apiProvider).post('/till/play/spotify/queue', {'uri': t['uri']});
                            if (context.mounted) _say(context, 'Added to the queue');
                          } on TapApiError catch (e) {
                            if (context.mounted) _say(context, e.message);
                          }
                        },
                        icon: const Icon(Icons.queue_music_rounded),
                      ),
                    IconButton(
                      tooltip: 'Play',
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
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) async {
      final s = await AppleMusicOnDevice.state();
      if (mounted) setState(() => _s = s);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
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
        if (mounted) _say(context, 'Apple Music was not allowed (${r['status']}). Allow it in Settings > Vesopa Go > Media & Apple Music.');
        return;
      }
      final token = r['userToken'] as String?;
      if (token != null && token.isNotEmpty) await api.post('/till/play/apple/token', {'music_user_token': token});
      if (r['canPlay'] == false && mounted) _say(context, 'This Apple ID has no Apple Music subscription, so songs cannot play.');
      await widget.onConnected();
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
    } on PlatformException catch (e) {
      if (mounted) _say(context, e.message ?? 'Apple Music did not connect.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _do(Future<void> Function() f) async {
    try {
      await f();
    } on PlatformException catch (e) {
      if (mounted) _say(context, e.message ?? 'Apple Music could not do that.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final pos = (_drag ?? s.time).clamp(0, s.duration > 0 ? s.duration : 1).toDouble();
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Image.asset('assets/play/apple-music-icon.png', width: 36, height: 36, semanticLabel: ''),
        const SizedBox(width: 10),
        Text('Apple Music', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const Spacer(),
        if (widget.connected) IconButton(onPressed: () => _showAppleLibrary(context), icon: const Icon(Icons.library_music_rounded), tooltip: 'Apple Music library'),
        if (widget.connected) IconButton(onPressed: () => _showAppleSearch(context), icon: const Icon(Icons.search_rounded), tooltip: 'Search Apple Music'),
      ]),
      const SizedBox(height: 8),
      if (!widget.connected) ...[
        const Text('Connect the venue\'s Apple Music subscription. It plays on this device; send it to speakers with AirPlay.'),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _connect, child: Text(_busy ? 'Connecting…' : 'Connect Apple Music')),
      ] else if (s.title == null)
        const Text('Nothing playing. Search to choose a song, album or playlist.')
      else ...[
        Row(children: [
          _art(s.image, 84),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.title!, style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            if ((s.subtitle ?? '').isNotEmpty) Text(s.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Tp.muted)),
            if (s.link != null)
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                onPressed: () => launchUrl(Uri.parse(s.link!), mode: LaunchMode.externalApplication),
                child: const Text('Listen on Apple Music'),
              ),
          ])),
        ]),
        if (s.duration > 0)
          Slider(
            value: pos,
            max: s.duration,
            onChanged: (v) => setState(() => _drag = v),
            onChangeEnd: (v) { setState(() => _drag = null); _do(() => AppleMusicOnDevice.seek(v)); },
          ),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(iconSize: 36, onPressed: () => _do(AppleMusicOnDevice.previous), icon: const Icon(Icons.skip_previous_rounded)),
          const SizedBox(width: 8),
          IconButton.filled(iconSize: 44, onPressed: () => _do(s.playing ? AppleMusicOnDevice.pause : AppleMusicOnDevice.resume),
              icon: Icon(s.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
          const SizedBox(width: 8),
          IconButton(iconSize: 36, onPressed: () => _do(AppleMusicOnDevice.next), icon: const Icon(Icons.skip_next_rounded)),
        ]),
      ],
    ])));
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
                  hintText: 'Search Apple Music',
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
                      tooltip: 'More',
                      onSelected: (a) async {
                        try {
                          await ref.read(apiProvider).post('/till/play/apple/$a', {'type': '${t['type']}', 'id': '${t['id']}'});
                          if (context.mounted) _say(context, a == 'add' ? 'Added to the library' : 'Loved');
                        } on TapApiError catch (e) {
                          if (context.mounted) _say(context, e.message);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'add', child: Text('Add to library')),
                        PopupMenuItem(value: 'love', child: Text('Love')),
                      ],
                    ),
                    onTap: () async {
                      try {
                        await AppleMusicOnDevice.play('${t['type']}', '${t['id']}');
                        if (context.mounted) Navigator.pop(context);
                      } on PlatformException catch (e) {
                        if (context.mounted) _say(context, e.message ?? 'Apple Music could not play that.');
                      }
                    },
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
      tooltip: _saved == true ? 'Remove from Liked Songs' : 'Add to Liked Songs',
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
                  _say(context, e.status == 403 ? 'Connect Spotify again once to allow adding to the library.' : e.message);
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
        child: const DefaultTabController(
          length: 4,
          child: Column(children: [
            TabBar(isScrollable: true, tabs: [Tab(text: 'Liked Songs'), Tab(text: 'Albums'), Tab(text: 'Playlists'), Tab(text: 'Queue')]),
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
    if (items.isEmpty) return const Center(child: Text('Nothing here yet.'));
    return ListView(children: [
      for (final (i, t) in items.indexed)
        ListTile(
          leading: _art(t['image'] as String?, 48),
          title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(widget.key_ == 'queue' && i == 0 ? 'Playing now' : ((t['artists'] as List?)?.join(', ') ?? '${t['owner'] ?? ''}'),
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
    if (items.isEmpty) return const Center(child: Text('Nothing here yet.'));
    return ListView(children: [
      for (final t in items)
        ListTile(
          leading: _art(t['image'] as String?, 48),
          title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(((t['artists'] as List?) ?? const []).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.play_circle_rounded),
          onTap: () async {
            try {
              await AppleMusicOnDevice.play('${t['type']}', '${t['id']}');
              if (context.mounted) Navigator.pop(context);
            } on PlatformException catch (e) {
              if (context.mounted) _say(context, e.message ?? 'Apple Music could not play that.');
            }
          },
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
        const TabBar(tabs: [Tab(text: 'Songs'), Tab(text: 'Albums'), Tab(text: 'Playlists')]),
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
        label: 'Now playing: ${item['name']}',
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
          IconButton(visualDensity: VisualDensity.compact, tooltip: 'All controls', onPressed: () => showPlayCard(context, onOpenPage), icon: const Icon(Icons.open_in_full_rounded)),
          IconButton(visualDensity: VisualDensity.compact, tooltip: 'Make small', onPressed: () => _bubbleOpen.value = false, icon: const Icon(Icons.close_fullscreen_rounded)),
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
              IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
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
                    child: const Text('PLAY ON SPOTIFY'),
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
              const Padding(padding: EdgeInsets.all(24), child: Text('Nothing playing.')),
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
                label: Text(now.device == null ? 'Choose a speaker' : '${now.device!['name']}'),
              ),
              OutlinedButton.icon(onPressed: () => showPlayLibrary(context), icon: const Icon(Icons.library_music_rounded), label: const Text('Library')),
              OutlinedButton.icon(onPressed: () => showPlaySearch(context), icon: const Icon(Icons.search_rounded), label: const Text('Search')),
              TextButton(onPressed: () { Navigator.pop(context); widget.onOpenPage(); }, child: const Text('Open Vesopa Play')),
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
        message: now.item == null ? 'Vesopa Play' : 'Now playing: ${now.item!['name']}',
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
