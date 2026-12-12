/// Where the app finds its venue, fixed at build time.
///
/// `--dart-define=SCRUMV_API=...` and `--dart-define=SCRUMV_SLUG=...` point a
/// build at another server or venue (a test server, or a Scrum V venue of its
/// own later) without a code change. The owner chose the venue on 2026-12-12:
/// pontardawe-rfc, the published Vesopa menu at the café's address.
class AppConfig {
  const AppConfig({required this.apiBase, required this.slug});

  final String apiBase;
  final String slug;

  static const fromEnvironment = AppConfig(
    apiBase: String.fromEnvironment('SCRUMV_API', defaultValue: 'https://menu.vesopa.com'),
    slug: String.fromEnvironment('SCRUMV_SLUG', defaultValue: 'pontardawe-rfc'),
  );

  /// A link the server gave as a path, made absolute on this server.
  Uri absolute(String pathOrUrl) {
    final parsed = Uri.parse(pathOrUrl);
    if (parsed.hasScheme) return parsed;
    return Uri.parse(apiBase).resolve(pathOrUrl);
  }
}
