import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/page_venue.dart';
import '../platform/push.dart';
import '../platform/watch.dart';
import 'watch_card.dart';
import 'api.dart';
import 'brand.dart';
import 'venue_style.dart';

/// Which venue this app is, and where its server is.
///
/// A BROWSER KNOWS FROM ITS ADDRESS. The app is served at
/// `https://loyalty.vesopa.com/<slug>/`, so the venue is in the path and there
/// is nothing to ask. (It used to be `menu.vesopaepos.com/app/<slug>/`, which
/// now redirects there.)
///
/// NOTHING ELSE HAS AN ADDRESS. Windows, Android and an iPhone have only what
/// they were built with or what somebody told them, so the venue is chosen
/// once, on first run, and kept.
///
/// It used to be a compile-time constant on those platforms. That is fine for
/// a venue with a Store listing of its own and quietly wrong for the one
/// listing that serves every venue: whichever slug was passed at build time
/// became the app for everybody who installed it, and no other venue's member
/// could reach their own card. LOYALTY_SLUG is still honoured -- a venue
/// shipping its own build should not have to ask its members anything -- but
/// it is now a default rather than the only answer.
class AppConfig {
  const AppConfig({required this.base, required this.slug});

  final String base;
  final String slug;

  /// The venue a build was made for, where it was made for one.
  static const buildSlug = String.fromEnvironment('LOYALTY_SLUG');
  static const apiBase = String.fromEnvironment(
    'LOYALTY_API',
    defaultValue: 'https://loyalty.vesopa.com',
  );

  /// The venue in this page's address, in a browser.
  static String? slugFromUrl() {
    if (!kIsWeb) return null;
    final segments = Uri.base.pathSegments.where((s) => s.isNotEmpty).toList();
    // The old address, /app/<slug>/, for a page opened before the redirect.
    final i = segments.indexOf('app');
    if (i >= 0 && i + 1 < segments.length) return segments[i + 1];
    // loyalty.vesopa.com/<slug>/
    if (segments.isNotEmpty && RegExp(r'^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$').hasMatch(segments.first)) {
      return segments.first;
    }
    // A venue's own host: the page says which venue.
    final fromPage = pageVenue();
    if (fromPage != null && RegExp(r'^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$').hasMatch(fromPage)) return fromPage;
    return null;
  }

  /*
   * A venue code, or the link a venue hands out.
   *
   * Somebody typing this in has a table card or a text message in front of
   * them, and what is printed on it is the whole address. Demanding they pick
   * the last word out of it is how a first run gets abandoned, so a full link
   * is accepted and the code taken out of it.
   */
  static String? cleanSlug(String input) {
    var value = input.trim();
    if (value.isEmpty) return null;
    if (value.contains('/')) {
      /*
       * A LINK HAS TO BE AN APP LINK. Taking the last segment of whatever was
       * pasted turned any path at all into a venue code -- ../../etc/passwd
       * became "passwd" -- which the server would then refuse with a message
       * about the venue rather than about what was typed.
       */
      final uri = Uri.tryParse(value.startsWith('http') ? value : 'https://$value');
      final segments = uri?.pathSegments ?? const [];
      final i = segments.indexOf('app');
      if (i < 0 || i + 1 >= segments.length) return null;
      value = segments[i + 1];
    }
    value = value.toLowerCase().trim();
    // The same shape the server accepts (src/loyalty_app.js SLUG).
    return RegExp(r'^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$').hasMatch(value) ? value : null;
  }
  /// What the server records this session as. Four builds now, not two:
  /// a device list that calls an iPhone "windows" is a device list nobody
  /// can use to spot a sign-in they did not make.
  String get platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => 'windows',
    };
  }
}

const _venueKey = 'loyalty_venue_slug';

/// The venue this app is showing, and how it is changed.
///
/// Null means nobody has said yet, which on a native build is the ordinary
/// state of a fresh install and is what puts the venue picker on screen.
class VenueNotifier extends AsyncNotifier<String?> {
  @override
  Future<String?> build() async {
    final fromUrl = AppConfig.slugFromUrl();
    if (fromUrl != null) return fromUrl;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_venueKey);
      if (saved != null && saved.isNotEmpty) return saved;
    } catch (_) {
      // A device that cannot read its own settings can still be told again.
    }
    return AppConfig.buildSlug.isEmpty ? null : AppConfig.buildSlug;
  }

  Future<void> choose(String slug) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_venueKey, slug);
    } catch (_) {
      // Not fatal: this run works, and it asks again next time.
    }
    state = AsyncData(slug);
  }

  /// Forget the venue, so the app asks again. Used by "Change venue".
  Future<void> forget() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_venueKey);
    } catch (_) {
      // Nothing to do: the picker is shown either way.
    }
    state = const AsyncData(null);
  }
}

final venueProvider = AsyncNotifierProvider<VenueNotifier, String?>(VenueNotifier.new);

/// Where to talk to, and as which venue.
///
/// Empty while the venue is unknown. Nothing that needs a venue is built
/// until it is: main.dart shows the picker instead.
final configProvider = Provider<AppConfig>((ref) {
  final slug = ref.watch(venueProvider).value ?? '';
  // In a browser the address is also the server. Everywhere else the
  // server is a constant, because there is no address to take it from.
  final base = AppConfig.slugFromUrl() != null ? Uri.base.origin : AppConfig.apiBase;
  return AppConfig(base: base, slug: slug);
});

final apiProvider = Provider<LoyaltyApi>((ref) {
  final c = ref.watch(configProvider);
  return LoyaltyApi(base: c.base, slug: c.slug);
});

/// The venue's look, fonts loaded.
///
/// LAST TIME'S LOOK AT ONCE, TODAY'S BEHIND IT. The app cannot draw a page
/// until it has its branding, and the opening (ui/venue_intro.dart) waits for
/// it: on a bad line that was seconds of crest every time the app opened
/// (owner, 2026-12-17: "taking too long to load"). So the branding is kept on
/// the device; an app opened before starts from the copy kept, fetches the
/// venue's current one alongside, and redraws only if it changed. The first
/// start still waits for the server, having nothing else.
final brandProvider = FutureProvider<Brand>((ref) async {
  final api = ref.watch(apiProvider);
  final kept = await _keptBrand(api.slug);
  if (kept != null) {
    unawaited(() async {
      try {
        final fresh = await api.app();
        if (jsonEncode(fresh) == kept.raw) return;
        await _keepBrand(api.slug, fresh);
        if (ref.mounted) ref.invalidateSelf();
      } catch (_) {
        // Offline, or the server busy: the kept look will do until next time.
      }
    }());
    final brand = Brand.fromJson(kept.json, api.resolve);
    // The venue's own typeface arrives when it arrives; the page is not held
    // for it.
    unawaited(brand.loadFonts());
    return VenueStyle.apply(brand);
  }
  final json = await api.app();
  unawaited(_keepBrand(api.slug, json));
  final brand = Brand.fromJson(json, api.resolve);
  await brand.loadFonts();
  // A venue app's own palette and typeface (nothing changes elsewhere).
  return VenueStyle.apply(brand);
});

String _brandKey(String slug) => 'loyalty_brand_$slug';

Future<({String raw, Map<String, dynamic> json})?> _keptBrand(String slug) async {
  if (slug.isEmpty) return null;
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_brandKey(slug));
    if (raw == null) return null;
    final json = jsonDecode(raw);
    return json is Map<String, dynamic> ? (raw: raw, json: json) : null;
  } catch (_) {
    return null;
  }
}

Future<void> _keepBrand(String slug, Map<String, dynamic> json) async {
  if (slug.isEmpty) return;
  try {
    await (await SharedPreferences.getInstance()).setString(_brandKey(slug), jsonEncode(json));
  } catch (_) {
    // Fetched again next time.
  }
}

String _tokenKey(String slug) => 'loyalty_token_$slug';

/// Keep a sign-in token for a venue before the app has switched to it.
///
/// Continue with Vesopa learns the venue and the token in one answer; writing
/// the token first means the venue's session finds it the moment it is built.
Future<void> rememberToken(String slug, String token) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_tokenKey(slug), token);
}

/// The customer's sign-in token for this venue. Null when signed out.
class SessionNotifier extends AsyncNotifier<String?> {
  String get _key => _tokenKey(ref.read(configProvider).slug);

  @override
  Future<String?> build() async {
    // Watched, so a change of venue is a change of session, not the last
    // venue's token carried into the next one.
    ref.watch(configProvider);
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_key);
    ref.read(apiProvider).token = token;
    return token;
  }

  Future<void> signedIn(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, token);
    ref.read(apiProvider).token = token;
    state = AsyncData(token);
  }

  /// Forget the token here. The server side is the caller's (sign out, remove).
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    ref.read(apiProvider).token = null;
    state = const AsyncData(null);
    // Signed out here, so the card goes from the watch too.
    unawaited(sendToWatch(watchSignedOut));
  }
}

final sessionProvider = AsyncNotifierProvider<SessionNotifier, String?>(SessionNotifier.new);

/// Sign out on this device: notifications stopped, the server told, the token
/// forgotten. [remove] takes the app off the membership instead (every device).
///
/// Never fails. A member who cannot reach the server, or whose account the
/// server will no longer answer for, must still be able to leave: the token
/// is forgotten here whatever the server says. Shared by Account, Settings
/// and every "could not load" page, so there is always a way out.
Future<void> signOutHere(WidgetRef ref, {bool remove = false}) async {
  final api = ref.read(apiProvider);
  try {
    final choices = await Choices.of(ref.read(configProvider).slug);
    await choices.setNotifications(false);
  } catch (_) {
    // Nothing to switch off.
  }
  try {
    final endpoint = await pushUnsubscribe();
    if (endpoint != null) await api.removePush(endpoint).timeout(const Duration(seconds: 8));
    await (remove ? api.removeApp() : api.signOut()).timeout(const Duration(seconds: 8));
  } catch (_) {
    // Signed out here regardless, below.
  }
  await ref.read(sessionProvider.notifier).clear();
}

final meProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final token = await ref.watch(sessionProvider.future);
  if (token == null) throw ApiError('Please sign in.', status: 401);
  return ref.read(apiProvider).me();
});

final messagesProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final token = await ref.watch(sessionProvider.future);
  if (token == null) throw ApiError('Please sign in.', status: 401);
  return ref.read(apiProvider).messages();
});

/// The customer's two choices, kept on this device.
class Choices {
  Choices(this._prefs, this._slug);

  final SharedPreferences _prefs;
  final String _slug;

  static Future<Choices> of(String slug) async => Choices(await SharedPreferences.getInstance(), slug);

  bool get notifications => _prefs.getBool('push_on_$_slug') ?? false;
  Future<void> setNotifications(bool on) => _prefs.setBool('push_on_$_slug', on);

  /// Whether this device has been asked about notifications yet, by the
  /// welcome tour, the switch in Settings, or the start-up question.
  bool get notificationsAsked =>
      _prefs.getBool('push_asked_$_slug') ?? _prefs.containsKey('push_on_$_slug');
  Future<void> setNotificationsAsked() => _prefs.setBool('push_asked_$_slug', true);

}

/// On every start, signed in: hand the server this device's notification
/// channel again (a browser can rotate it; a Windows channel lasts thirty
/// days).
/// Returns whether they are at the venue now.
Future<bool> refreshChannels(LoyaltyApi api, Brand brand, String slug) async {
  final choices = await Choices.of(slug);
  // A member who skipped the welcome tour, or signed in before it asked, was
  // never asked about notifications, so on Android 13+ and iPhone they never
  // got any. Asked once, here, with the platform's own question. Not in a
  // browser: it only allows the question after a tap (the bell does that).
  if (!kIsWeb && !choices.notificationsAsked && pushAvailable(brand)) {
    await choices.setNotificationsAsked();
    if (await pushAskPermission()) await choices.setNotifications(true);
  }
  if (choices.notifications && pushAvailable(brand)) {
    final channel = await pushCurrent(brand);
    if (channel != null) {
      try {
        if (channel.isDeviceToken) {
          await api.addDeviceToken(channel.kind, channel.channelUri!);
        } else if (channel.kind == 'wns') {
          await api.addWindowsChannel(channel.channelUri!);
        } else {
          await api.addWebPush(channel.subscription!);
        }
      } catch (_) {
        // Next start.
      }
    }
  }
  // Location is not used (owner, 2026-10-25): no "nearby" check any more.
  return false;
}

/// Money in the venue's currency. Every Vesopa venue is in the UK.
String money(int minor) => '£${(minor / 100).toStringAsFixed(2)}';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "12 Sep 2026, 18:40" from the server's timestamp.
String when(Object? iso, {bool time = true}) {
  final d = iso is String ? DateTime.tryParse(iso)?.toLocal() : null;
  if (d == null) return '';
  final day = '${d.day} ${_months[d.month - 1]} ${d.year}';
  if (!time) return day;
  return '$day, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
