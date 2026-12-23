// Choosing the music: search and the library, for Spotify and for Apple Music,
// each in a bottom sheet.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../../play/apple_music.dart';
import '../../play/play_state.dart';
import '../../play/play_trouble.dart';
import 'play_bits.dart';
import 'package:vesopa_go/l10n/tr.dart';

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
      if (mounted) playSay(context, e.message);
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
    final items = [...playList(r?['playlists']).take(4), ...playList(r?['albums']).take(4), ...playList(r?['tracks'])];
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
                  leading: playArt(t['image'] as String?, 48),
                  title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_kind(t), maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if ('${t['uri']}'.startsWith('spotify:track:'))
                      IconButton(
                        tooltip: tr('Add to queue'),
                        onPressed: () async {
                          try {
                            await ref.read(apiProvider).post('/till/play/spotify/queue', {'uri': t['uri']});
                            if (context.mounted) playSay(context, tr('Added to the queue'));
                          } on TapApiError catch (e) {
                            if (context.mounted) playSay(context, e.message);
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
                          if (context.mounted) playSay(context, playWords(e));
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

/// The venue's Spotify library in a sheet, open at the playlists: Playlists,
/// Liked Songs, Albums, Queue.
Future<void> showPlayLibrary(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: DefaultTabController(
          length: 4,
          child: Column(children: [
            TabBar(isScrollable: true, tabAlignment: TabAlignment.center, tabs: [Tab(text: tr('Playlists')), Tab(text: tr('Liked Songs')), Tab(text: tr('Albums')), Tab(text: tr('Queue'))]),
            Expanded(child: TabBarView(children: [
              _LibraryList(path: '/till/play/spotify/playlists'),
              _LibraryList(path: '/till/play/spotify/liked'),
              _LibraryList(path: '/till/play/spotify/albums'),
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
      final list = playList(r[widget.key_]);
      if (widget.key_ == 'queue' && r['current'] is Map) list.insert(0, Map<String, dynamic>.from(r['current'] as Map));
      if (mounted) setState(() => _items = list);
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.status == 403 && troubleOf(e) == PlayTrouble.other ? tr('Connect Spotify again once to show the library.') : playWords(e));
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
          leading: playArt(t['image'] as String?, 48),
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
                    if (context.mounted) playSay(context, playWords(e));
                  }
                },
        ),
    ]);
  }
}

/// Plays an Apple Music row: the sheet closes at once and the player shows it
/// loading (with its artwork) until Apple Music starts it.
/// The rest of [songs] follow a song that was tapped in a list, and [startAt]
/// is the place in a playlist to start from.
Future<void> _applePlay(BuildContext context, Map<String, dynamic> t, {int startAt = 0, List<Map<String, dynamic>> songs = const [], int close = 1}) async {
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  for (var i = 0; i < close; i++) {
    nav.pop();
  }
  try {
    await AppleMusicOnDevice.playItem(t, startAt: startAt, songs: songs);
  } on PlatformException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message ?? tr('Apple Music could not play that.'))));
  }
}

/// Search the venue's Apple Music (server) and play the choice inside Go.
Future<void> showAppleSearch(BuildContext context) => showModalBottomSheet<void>(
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
      if (mounted) setState(() => _items = [...playList(r['playlists']).take(4), ...playList(r['albums']).take(4), ...playList(r['songs'])]);
    } on TapApiError catch (e) {
      if (mounted) playSay(context, e.message);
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
                    leading: playArt(t['image'] as String?, 48),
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
                          if (context.mounted) playSay(context, a == 'add' ? tr('Added to the library') : tr('Loved'));
                        } on TapApiError catch (e) {
                          if (context.mounted) playSay(context, e.message);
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

/// The venue's Apple Music library (songs, albums, playlists), played in Go.
Future<void> showAppleLibrary(BuildContext context) => showModalBottomSheet<void>(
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
    final items = playList(_r?[key]);
    if (items.isEmpty) return Center(child: Text(tr('Nothing here yet.')));
    return ListView(children: [
      for (final (i, t) in items.indexed)
        ListTile(
          leading: playArt(t['image'] as String?, 48),
          title: Text('${t['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(((t['artists'] as List?) ?? const []).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: AppleMusicOnDevice.hasTracks(t)
              ? IconButton(key: ValueKey('apple-songs-${t['library_id']}'), tooltip: tr('Songs in {0}', [t['name']]), onPressed: () => _showAppleTracks(context, t), icon: const Icon(Icons.queue_music_rounded))
              : const Icon(Icons.play_circle_rounded),
          onTap: () => key == 'songs' ? _applePlay(context, t, startAt: i, songs: items) : _applePlay(context, t),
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

/// The songs of a playlist or album in the library; a tap starts there and the
/// rest follow.
Future<void> _showAppleTracks(BuildContext context, Map<String, dynamic> t) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SizedBox(height: MediaQuery.sizeOf(context).height * 0.8, child: _AppleTracks(of: t)),
    );

class _AppleTracks extends StatefulWidget {
  const _AppleTracks({required this.of});
  final Map<String, dynamic> of;
  @override
  State<_AppleTracks> createState() => _AppleTracksState();
}

class _AppleTracksState extends State<_AppleTracks> {
  late final Future<List<Map<String, dynamic>>> _songs = AppleMusicOnDevice.tracks(widget.of);

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Semantics(header: true, child: Text('${widget.of['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
        ),
        Expanded(
          child: FutureBuilder(
            future: _songs,
            builder: (context, got) {
              if (got.hasError) {
                final e = got.error;
                return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(e is PlatformException ? e.message ?? '' : tr('Apple Music could not do that.'), textAlign: TextAlign.center)));
              }
              final songs = got.data;
              if (songs == null) return const Center(child: CircularProgressIndicator());
              if (songs.isEmpty) return Center(child: Text(tr('There are no songs in it yet.')));
              return ListView.builder(
                itemCount: songs.length,
                itemBuilder: (context, i) => ListTile(
                  key: ValueKey('apple-song-$i'),
                  minTileHeight: 56,
                  leading: playArt(songs[i]['image'] as String?, 48),
                  title: Text('${songs[i]['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${songs[i]['artist'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  // Both sheets close: this one and the library under it.
                  onTap: () => _applePlay(context, {...widget.of, 'name': songs[i]['name'], 'image': songs[i]['image']}, startAt: i, close: 2),
                ),
              );
            },
          ),
        ),
      ]);
}

/// Playlists as covers in a row to swipe; one tap plays.
class PlaylistCovers extends StatefulWidget {
  const PlaylistCovers({super.key, required this.items, required this.size, required this.onPlay, this.bleed = false});
  final List<Map<String, dynamic>> items;
  final double size;
  final Future<void> Function(Map<String, dynamic> playlist) onPlay;

  /// They run on to the edge of the page; else they stop at their column.
  final bool bleed;
  @override
  State<PlaylistCovers> createState() => _PlaylistCoversState();
}

class _PlaylistCoversState extends State<PlaylistCovers> {
  Map<String, dynamic>? _starting;

  Future<void> _play(Map<String, dynamic> p) async {
    if (_starting != null) return;
    setState(() => _starting = p);
    try {
      await widget.onPlay(p);
    } on TapApiError catch (e) {
      if (mounted) playSay(context, playWords(e));
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.message ?? tr('Apple Music could not play that.'));
    } finally {
      if (mounted) setState(() => _starting = null);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: widget.bleed ? Clip.none : Clip.hardEdge,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, p) in widget.items.indexed) ...[
            if (i > 0) const SizedBox(width: 18),
            SizedBox(
              width: widget.size,
              child: Semantics(
                container: true,
                button: true,
                hint: tr('Play'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _play(p),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    playArt(p['image'] as String?, widget.size, corner: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 9, bottom: 6),
                      child: Text(identical(_starting, p) ? tr('Starting…') : '${p['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, height: 1.25, fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
              ),
            ),
          ],
        ]),
      );
}
