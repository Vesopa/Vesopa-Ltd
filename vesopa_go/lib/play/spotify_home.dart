// GET /till/play/spotify/home: what was played last, the playlists and the
// liked songs, for the front of Vesopa Play. The back office reads the parts
// side by side; one that failed is named in [failed] and is empty.

class SpotifyHome {
  const SpotifyHome({this.recent = const [], this.playlists = const [], this.liked = const [], this.likedTotal = 0, this.failed = const []});

  /// Songs: uri, id, name, duration_ms, artists, album, image, link; in
  /// [recent] played_at too. At most twelve of each.
  final List<Map<String, dynamic>> recent;
  final List<Map<String, dynamic>> liked;

  /// uri, id, name, owner, image, tracks, link.
  final List<Map<String, dynamic>> playlists;
  final int likedTotal;
  final List<String> failed;

  static List<Map<String, dynamic>> _maps(Object? v) => [for (final x in v is List ? v : const []) if (x is Map) Map<String, dynamic>.from(x)];

  factory SpotifyHome.from(Map<String, dynamic> j) => SpotifyHome(
        recent: _maps(j['recent']),
        playlists: _maps(j['playlists']),
        liked: _maps(j['liked']),
        likedTotal: (j['liked_total'] as num?)?.toInt() ?? 0,
        failed: [for (final x in j['failed'] is List ? j['failed'] as List : const []) '$x'],
      );
}
