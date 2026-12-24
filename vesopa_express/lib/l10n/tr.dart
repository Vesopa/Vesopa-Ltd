/// Welsh (Cymraeg) for this app (owner, 2026-12-22: the till, the kitchen
/// screen, the customer display and the kiosk, each with the language choice in
/// its own settings, as Vesopa Go has it).
///
/// The same arrangement as vesopa_epos/lib/l10n/tr.dart: the English is the
/// key into assets/translations/cy.json, and a string with no Welsh yet shows
/// its English. Arguments fill `{0}`, `{1}` ... `tool/flutter_i18n` wraps the
/// app's text in tr() and lists the keys.
///
/// Which language: this device's own choice (Settings, Language), else the
/// venue's (set in the back office: GET /api/device/language), else English.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// The languages offered, by code, with their names in their own language.
const languageNames = {'en': 'English', 'cy': 'Cymraeg'};

class AppLang {
  AppLang._();

  static const _mineKey = 'vesopa_lang';
  static const _venueKey = 'vesopa_venue_lang';

  /// 'en' or 'cy': what the app shows now. Listen to rebuild on a change.
  static final current = ValueNotifier<String>('en');

  /// This device's own choice: 'en', 'cy', or null to follow the venue.
  static String? mine;

  /// [mine], to listen to.
  static final choice = ValueNotifier<String?>(null);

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
      choice.value = mine;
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
    choice.value = mine;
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

  static Timer? _follow;

  /// Asks the back office for the venue's language now and every ten minutes.
  /// Never throws, and changes nothing when there is no answer.
  static void followVenue({required String apiBase, required Future<String?> Function() token}) {
    Future<void> ask() async {
      try {
        final t = await token();
        if (t == null || t.isEmpty) return;
        final r = await http
            .get(Uri.parse('$apiBase/api/device/language'), headers: {'Authorization': 'Bearer $t', 'Accept': 'application/json'})
            .timeout(const Duration(seconds: 10));
        if (r.statusCode == 200) await noteVenue('${(jsonDecode(r.body) as Map<String, dynamic>)['language']}');
      } catch (_) {}
    }

    _follow?.cancel();
    unawaited(ask());
    _follow = Timer.periodic(const Duration(minutes: 10), (_) => unawaited(ask()));
  }

  /// The Welsh for [en], or [en] itself.
  static String lookup(String en) => current.value == 'cy' ? (_cy[en] ?? en) : en;
}

/// [en] in the language the app shows, with `{0}`, `{1}` ... filled from [args].
String tr(String en, [List<Object?> args = const []]) {
  var s = AppLang.lookup(en);
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}

/// Rebuilds everything under it, in the new language, when the language
/// changes. Pages stay open and keep what is typed in them: only their words
/// are drawn again.
class LanguageScope extends StatefulWidget {
  const LanguageScope({required this.builder, super.key});

  final WidgetBuilder builder;

  @override
  State<LanguageScope> createState() => _LanguageScopeState();
}

class _LanguageScopeState extends State<LanguageScope> {
  @override
  void initState() {
    super.initState();
    AppLang.current.addListener(_changed);
  }

  @override
  void dispose() {
    AppLang.current.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    void again(Element e) {
      e.markNeedsBuild();
      e.visitChildren(again);
    }

    if (mounted) again(context as Element);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Venue, English or Cymraeg on this device, as in Vesopa Go's Settings. The
/// languages' own names are never translated.
class LanguageChoice extends StatelessWidget {
  const LanguageChoice({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: AppLang.choice,
    builder: (context, _, _) => SegmentedButton<String>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(value: '', icon: const Icon(Icons.store), label: Text(tr('Venue'))),
        for (final e in languageNames.entries)
          ButtonSegment(value: e.key, icon: const Icon(Icons.translate), label: Text(e.value)),
      ],
      selected: {AppLang.mine ?? ''},
      onSelectionChanged: (v) => AppLang.setMine(v.first.isEmpty ? null : v.first),
    ),
  );
}

/// The section's heading. Iaith is the Welsh word, for whoever cannot read the
/// English one.
String get languageHeading => AppLang.current.value == 'cy' ? 'Iaith · Language' : 'Language · Iaith';
