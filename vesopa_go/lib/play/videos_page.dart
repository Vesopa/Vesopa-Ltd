// Vesopa Play › Videos (owner, 2026-12-19): the venue's own films (the ones
// it uploads for its customer displays, back office Display adverts) played
// in Go with picture-in-picture, so a film keeps playing in a small window
// while the clerk carries on selling. better_player_plus: Media3 on Android,
// AVPlayer and AVPictureInPictureController on iOS.

import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/constants.dart' show apiBase;
import '../data/api.dart';
import '../data/connection.dart';
import '../data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The venue's films, at the foot of Vesopa Play.
class VenueVideos extends ConsumerStatefulWidget {
  const VenueVideos({super.key});
  @override
  ConsumerState<VenueVideos> createState() => _VenueVideosState();
}

class _VenueVideosState extends ConsumerState<VenueVideos> {
  List<Map<String, dynamic>>? _videos;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(apiProvider).getJson('/api/display/adverts');
      final list = [
        for (final a in (r['adverts'] as List?) ?? const [])
          if (a is Map && a['kind'] == 'video' && a['link'] != true) Map<String, dynamic>.from(a),
      ];
      if (mounted) setState(() { _videos = list; _error = null; });
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_error != null) _load();
    });
    final v = _videos;
    if (_error != null) return ListTile(leading: const Icon(Icons.error_outline_rounded), title: Text(_error!));
    if (v == null) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    if (v.isEmpty) {
      return ListTile(
        leading: const Icon(Icons.video_library_outlined),
        title: Text(tr('No videos yet')),
        subtitle: Text(tr('Add films in the back office, under Display adverts. They play here and on the customer displays.')),
      );
    }
    return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: SizedBox(width: double.infinity, child: Text(tr('Tap one to play. Picture-in-picture keeps it playing while you sell.'), style: const TextStyle(fontSize: 16))),
        ),
        for (final a in v)
          ListTile(
            leading: const Icon(Icons.smart_display_rounded, size: 36),
            title: Text('${a['title'] ?? 'Video'}'),
            subtitle: Text(tr('{0} MB', [((a['bytes'] as num? ?? 0) / 1024 / 1024).toStringAsFixed(1)])),
            trailing: const Icon(Icons.play_circle_rounded),
            onTap: () {
              final u = '${a['url']}';
              final url = u.startsWith('http') ? u : '$apiBase$u';
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(title: '${a['title'] ?? 'Video'}', url: url)));
            },
          ),
      ]);
  }
}

/// One film, with picture-in-picture.
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({required this.title, required this.url, super.key});
  final String title;
  final String url;
  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  final _key = GlobalKey();
  late final BetterPlayerController _c = BetterPlayerController(
    const BetterPlayerConfiguration(
      autoPlay: true,
      aspectRatio: 16 / 9,
      fit: BoxFit.contain,
      // iOS: leaving the app carries the film into picture-in-picture.
      autoDetectFullscreenDeviceOrientation: true,
    ),
    betterPlayerDataSource: BetterPlayerDataSource.network(widget.url),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title), actions: [
          IconButton(
            tooltip: tr('Picture-in-picture'),
            icon: const Icon(Icons.picture_in_picture_alt_rounded),
            onPressed: () => _c.enablePictureInPicture(_key),
          ),
        ]),
        body: Center(child: AspectRatio(aspectRatio: 16 / 9, child: BetterPlayer(key: _key, controller: _c))),
      );
}
