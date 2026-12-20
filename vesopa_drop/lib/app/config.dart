/// Where the app finds its server and restaurants, fixed at build time.
///
/// Until the server has its own list of Vesopa Drop restaurants (the next
/// server step), the restaurants are the Vesopa venues named here.
/// `--dart-define=DROP_API=...` and `--dart-define=DROP_VENUES=a,b` point a
/// build at another server or other venues without a code change. The pilot
/// is Scrum V Café & Bistro, whose live Vesopa venue is `pontardawe-rfc`.
class AppConfig {
  const AppConfig({required this.apiBase, required this.venues});

  final String apiBase;
  final List<String> venues;

  static final fromEnvironment = AppConfig(
    apiBase: const String.fromEnvironment('DROP_API', defaultValue: 'https://menu.vesopa.com'),
    venues: const String.fromEnvironment(
      'DROP_VENUES',
      defaultValue: 'pontardawe-rfc',
    ).split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
  );
}
