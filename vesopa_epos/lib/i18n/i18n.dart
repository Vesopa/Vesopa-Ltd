// Welsh (Cymraeg) for this app, without wrapping every string by hand.
//
// HOW IT WORKS. `Text` below is a drop-in for Flutter's Text: the same
// constructors, still usable as `const`, and still a Flutter Text (it extends
// it), so `is Text`, `tester.widget<Text>` and `.data` behave as before. Every
// file imports it in place of Flutter's (`hide Text` on the Flutter import).
// When the language is Welsh it looks its string up in the catalogue (cy.g.dart,
// written by tool/welsh_strings.py --build from shared/welsh/cy.json) just
// before drawing; in English it draws exactly what Flutter's Text draws.
//
// Field labels, hints and tooltips are drawn by Flutter itself, so those call
// sites pass their string through tr().
//
// A string built with interpolation ('Paid $x by card') is matched against
// the catalogue's templates ('Paid {0} by card'); the values keep their place,
// and Welsh can move them. A missing string simply stays in English.
//
// Keep this file the same in vesopa_epos and vesopa_go.

import 'package:flutter/material.dart' as m;
import 'package:flutter/widgets.dart' show BuildContext, Element, Widget, WidgetsBinding;
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

import 'cy.g.dart';

/// The languages a person can pick, by code, with each one's own name.
const appLanguages = <String, String>{'en': 'English', 'cy': 'Cymraeg'};

class Lang {
  Lang._();

  static const _prefsKey = 'vesopa_language';

  /// 'en' or 'cy'. Changes rebuild the whole app (see [set]).
  static final ValueNotifier<String> code = ValueNotifier<String>('en');

  static bool get isWelsh => code.value == 'cy';

  /// Read the saved choice. Call once before runApp; never throws.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefsKey);
      if (saved != null && appLanguages.containsKey(saved)) code.value = saved;
    } catch (_) {}
  }

  /// Switch language, save it, and redraw every screen in place (nothing is
  /// closed or lost: open bills, dialogs and the page you are on stay).
  static Future<void> set(String lang) async {
    if (!appLanguages.containsKey(lang) || lang == code.value) return;
    code.value = lang;
    _cache.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, lang);
    } catch (_) {}
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
  }
}

// ------------------------------------------------------------------ lookup

final Map<String, String> _cache = {};
List<_Template>? _templates;

class _Template {
  _Template(this.en, this.cy) {
    final parts = <String>[];
    final buf = StringBuffer('^');
    var last = 0;
    for (final mt in RegExp(r'\{(\d+)\}').allMatches(en)) {
      final lit = en.substring(last, mt.start);
      parts.add(lit);
      buf.write(RegExp.escape(lit));
      buf.write('(.*?)');
      order.add(int.parse(mt.group(1)!));
      last = mt.end;
    }
    final tail = en.substring(last);
    parts.add(tail);
    buf.write(RegExp.escape(tail));
    buf.write(r'$');
    re = RegExp(buf.toString(), dotAll: true);
    var best = '';
    for (final p in parts) {
      if (p.trim().length > best.length) best = p.trim();
    }
    longest = best;
  }

  final String en;
  final String cy;
  final List<int> order = [];
  late final RegExp re;
  late final String longest;
}

List<_Template> _loadTemplates() {
  final list = [for (final e in cyTemplates.entries) _Template(e.key, e.value)];
  // Most specific first: more fixed text wins over less.
  list.sort((a, b) => b.longest.length.compareTo(a.longest.length));
  return list;
}

final _plural = RegExp(r'^(s|es)$');
final _englishWord = RegExp(
    r'^\s*(this|that|these|those|it|them|the|a|an|all|one|each|every|your|my|our|their|his|her|its|here|there)\s*$',
    caseSensitive: false);
final _letterBefore = RegExp(r'[A-Za-zÀ-ÿŵŷŴŶ]$');

String? _fromTemplate(String s) {
  final list = _templates ??= _loadTemplates();
  for (final t in list) {
    if (t.longest.isNotEmpty && !s.contains(t.longest)) continue;
    final mt = t.re.firstMatch(s);
    if (mt == null) continue;
    final values = <int, String>{};
    var english = false;
    for (var i = 0; i < t.order.length; i++) {
      final v = mt.group(i + 1) ?? '';
      values[t.order[i]] = v;
      if (_englishWord.hasMatch(v)) english = true;
    }
    // "Make this the main till?" is not "Make {0} the main till?" with a
    // value of "this": better left in English than half translated.
    if (english) continue;
    return t.cy.replaceAllMapped(RegExp(r'\{(\d+)\}'), (p) {
      final v = values[int.parse(p.group(1)!)] ?? '';
      // English plural endings glued to a noun ("item{1}" -> "items"):
      // Welsh keeps the noun singular after a number, so drop them.
      if (_plural.hasMatch(v) && _letterBefore.hasMatch(t.cy.substring(0, p.start))) return '';
      return cyExact[v.trim()] ?? v;
    });
  }
  return null;
}

/// [s] in the person's language (Welsh when chosen, else unchanged).
String tr(String s) {
  if (!Lang.isWelsh || s.isEmpty) return s;
  final hit = _cache[s];
  if (hit != null) return hit;
  final core = s.trim();
  String out = s;
  if (core.isNotEmpty) {
    final cy = cyExact[core] ?? (core.contains(RegExp(r'[A-Za-z]{2}')) ? _fromTemplate(core) : null);
    if (cy != null) {
      final lead = s.substring(0, s.indexOf(core));
      final trail = s.substring(s.indexOf(core) + core.length);
      out = '$lead$cy$trail';
    }
  }
  if (_cache.length > 5000) _cache.clear();
  _cache[s] = out;
  return out;
}

String? trOrNull(String? s) => s == null ? null : tr(s);

m.InlineSpan _trSpan(m.InlineSpan span) {
  if (span is m.TextSpan) {
    final text = span.text == null ? null : tr(span.text!);
    final kids = span.children == null ? null : [for (final c in span.children!) _trSpan(c)];
    return m.TextSpan(
      text: text,
      children: kids,
      style: span.style,
      recognizer: span.recognizer,
      mouseCursor: span.mouseCursor,
      onEnter: span.onEnter,
      onExit: span.onExit,
      semanticsLabel: trOrNull(span.semanticsLabel),
      locale: span.locale,
      spellOut: span.spellOut,
    );
  }
  return span;
}

// ------------------------------------------------------------------- Text

/// Flutter's Text, drawn in the chosen language. Same API; see the top.
class Text extends m.Text {
  const Text(
    super.data, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.textDirection,
    super.locale,
    super.softWrap,
    super.overflow,
    // ignore: deprecated_member_use
    super.textScaleFactor,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    super.semanticsIdentifier,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.selectionColor,
  });

  const Text.rich(
    super.textSpan, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.textDirection,
    super.locale,
    super.softWrap,
    super.overflow,
    // ignore: deprecated_member_use
    super.textScaleFactor,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    super.semanticsIdentifier,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.selectionColor,
  }) : super.rich();

  @override
  Widget build(BuildContext context) {
    if (!Lang.isWelsh) return super.build(context);
    final d = data;
    final m.Text shown;
    if (d != null) {
      shown = m.Text(
        tr(d),
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow,
        // ignore: deprecated_member_use
        textScaleFactor: textScaleFactor,
        textScaler: textScaler,
        maxLines: maxLines,
        semanticsLabel: trOrNull(semanticsLabel),
        semanticsIdentifier: semanticsIdentifier,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      );
    } else if (textSpan != null) {
      shown = m.Text.rich(
        _trSpan(textSpan!),
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow,
        // ignore: deprecated_member_use
        textScaleFactor: textScaleFactor,
        textScaler: textScaler,
        maxLines: maxLines,
        semanticsLabel: trOrNull(semanticsLabel),
        semanticsIdentifier: semanticsIdentifier,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      );
    } else {
      return super.build(context);
    }
    // A one-line label that comes out longer in Welsh is shrunk to fit its
    // space rather than cut off, so no layout moves (Welsh runs about a fifth
    // longer than English). Text that wraps keeps wrapping as before.
    final oneLine = maxLines == 1 || softWrap == false;
    if (oneLine && d != null && shown.data!.length > d.length) {
      return m.FittedBox(
        fit: m.BoxFit.scaleDown,
        alignment: _alignFor(textAlign),
        child: shown,
      );
    }
    return shown.build(context);
  }
}

m.AlignmentGeometry _alignFor(m.TextAlign? a) {
  switch (a) {
    case m.TextAlign.center:
      return m.Alignment.center;
    case m.TextAlign.right:
      return m.Alignment.centerRight;
    case m.TextAlign.end:
      return m.AlignmentDirectional.centerEnd;
    case m.TextAlign.left:
      return m.Alignment.centerLeft;
    default:
      return m.AlignmentDirectional.centerStart;
  }
}

/// English / Cymraeg, as a full-width choice for a settings page. The
/// language names stay as they are in either language.
class LanguagePicker extends m.StatelessWidget {
  const LanguagePicker({super.key});

  @override
  Widget build(BuildContext context) {
    return m.ValueListenableBuilder<String>(
      valueListenable: Lang.code,
      builder: (context, lang, _) => m.SizedBox(
        width: double.infinity,
        child: m.SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            for (final e in appLanguages.entries)
              m.ButtonSegment<String>(value: e.key, icon: const m.Icon(m.Icons.language), label: m.Text(e.value)),
          ],
          selected: {lang},
          onSelectionChanged: (s) => Lang.set(s.first),
        ),
      ),
    );
  }
}
