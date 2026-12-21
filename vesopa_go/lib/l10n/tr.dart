/// Welsh (Cymraeg) for this app (owner, 2026-12-20: "Welsh language for
/// Vesopa EPOS, Vesopa Go and Vesopa back office").
///
/// JSON mapping, as Hiddify does it: one JSON file per language in
/// assets/translations. The English is the key (the same arrangement as the
/// back office's public/i18n/cy.json and vesopa_hosting's src/i18n), so a page
/// reads `Text(tr('Settings'))` and stays readable in English, and a string
/// with no Welsh yet simply shows its English. Arguments fill `{0}`, `{1}` ...
/// `tool/flutter_i18n` wraps the app's text in tr() and lists the keys.
///
/// Which language: this device's own choice (Settings, Language), else the
/// venue's (set in the back office: GET /api/tap/language), else English.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The languages offered, by code, with their names in their own language.
const languageNames = {'en': 'English', 'cy': 'Cymraeg'};

class Lang {
  Lang._();

  static const _mineKey = 'vesopa_lang';
  static const _venueKey = 'vesopa_venue_lang';

  /// 'en' or 'cy': what the app shows now. Listen to rebuild on a change.
  static final current = ValueNotifier<String>('en');

  /// This device's own choice: 'en', 'cy', or null to follow the venue.
  static String? mine;

  /// The venue's language, as the back office last said.
  static String venue = 'en';

  static Map<String, String> _cy = const {};

  static Locale get locale => current.value == 'cy' ? const Locale('cy') : const Locale('en', 'GB');

  static String _pick() => mine ?? venue;

  /// Reads the saved choices and the Welsh. Call once before runApp.
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final m = p.getString(_mineKey);
      mine = languageNames.containsKey(m) ? m : null;
      final v = p.getString(_venueKey);
      venue = languageNames.containsKey(v) ? v! : 'en';
    } catch (_) {}
    await _loadWelsh();
    current.value = _pick();
  }

  static Future<void> _loadWelsh() async {
    if (_cy.isNotEmpty) return;
    try {
      final raw = await rootBundle.loadString('assets/translations/cy.json');
      _cy = (jsonDecode(raw) as Map<String, dynamic>).map((k, v) => MapEntry(k, '$v'));
    } catch (_) {
      _cy = const {};
    }
  }

  /// This device's language: 'en', 'cy', or null to follow the venue.
  static Future<void> setMine(String? code) async {
    mine = languageNames.containsKey(code) ? code : null;
    try {
      final p = await SharedPreferences.getInstance();
      if (mine == null) {
        await p.remove(_mineKey);
      } else {
        await p.setString(_mineKey, mine!);
      }
    } catch (_) {}
    current.value = _pick();
  }

  /// The venue's language from the back office; remembered for the next start.
  static Future<void> noteVenue(String? code) async {
    if (!languageNames.containsKey(code) || code == venue) return;
    venue = code!;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_venueKey, venue);
    } catch (_) {}
    current.value = _pick();
  }

  static DateTime? _asked;

  /// Asks the back office for the venue's language, at most every ten minutes.
  static void refreshVenue(Future<Map<String, dynamic>> Function() fetch) {
    final now = DateTime.now();
    if (_asked != null && now.difference(_asked!) < const Duration(minutes: 10)) return;
    _asked = now;
    unawaited(fetch().then((j) => noteVenue('${j['language']}')).catchError((Object _) {}));
  }

  /// The Welsh for [en], or [en] itself.
  static String lookup(String en) => current.value == 'cy' ? (_cy[en] ?? en) : en;
}

/// [en] in the language the app shows, with `{0}`, `{1}` ... filled from [args].
String tr(String en, [List<Object?> args = const []]) {
  var s = Lang.lookup(en);
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}
