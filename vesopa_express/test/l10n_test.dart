// Welsh (lib/l10n/tr.dart, assets/translations/cy.json): English until chosen,
// Welsh after, values filled in, English plural endings gone, and a string
// with no Welsh shows its English.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_express/l10n/tr.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final cy = (jsonDecode(File('assets/translations/cy.json').readAsStringSync()) as Map).cast<String, String>();

  test('English until Welsh is chosen, then Welsh', () async {
    SharedPreferences.setMockInitialValues({});
    await AppLang.load();
    final key = cy.keys.firstWhere((k) => !k.contains('{'));
    expect(tr(key), key);
    await AppLang.setMine('cy');
    expect(AppLang.current.value, 'cy');
    expect(tr(key), cy[key]);
    expect(tr('No Welsh for this one, on purpose'), 'No Welsh for this one, on purpose');
    await AppLang.setMine(null);
    expect(tr(key), key);
  });

  test('the venue decides unless this device chose', () async {
    SharedPreferences.setMockInitialValues({});
    await AppLang.load();
    await AppLang.noteVenue('cy');
    expect(AppLang.current.value, 'cy');
    await AppLang.setMine('en');
    expect(AppLang.current.value, 'en');
  });

  test('every Welsh value keeps its placeholders, and plural endings are gone', () async {
    for (final e in cy.entries) {
      final inKey = RegExp(r'\{\d+\}').allMatches(e.key).map((m) => m[0]).toSet();
      final inValue = RegExp(r'\{\d+\}').allMatches(e.value).map((m) => m[0]).toSet();
      expect(inKey.containsAll(inValue), isTrue, reason: e.key);
    }
    SharedPreferences.setMockInitialValues({'vesopa_lang': 'cy'});
    await AppLang.load();
    final plural = cy.keys.firstWhere((k) => RegExp(r'[a-z]\{\d+\}').hasMatch(k), orElse: () => '');
    if (plural.isNotEmpty) {
      final args = List<Object>.generate(4, (i) => i == 0 ? 3 : 's');
      expect(tr(plural, args).contains('{'), isFalse);
    }
  });

  testWidgets('Settings offers Venue, English and Cymraeg, and the open page changes at once', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(AppLang.load);
    final key = cy.keys.firstWhere((k) => !k.contains('{') && k.trim() == k && cy[k] != k);
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    await t.pumpWidget(LanguageScope(
      builder: (_) => MaterialApp(
        home: Scaffold(
          body: Column(children: [
            Builder(builder: (_) => Text(languageHeading)),
            const LanguageChoice(),
            Builder(builder: (_) => Text(tr(key))),
            TextField(controller: typed),
          ]),
        ),
      ),
    ));
    expect(find.text('Language · Iaith'), findsOneWidget);
    expect(find.text('Venue'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'half typed');

    await t.tap(find.text('Cymraeg'));
    await t.pumpAndSettle();
    expect(find.text('Iaith · Language'), findsOneWidget);
    expect(find.text(cy[key]!), findsOneWidget);
    expect(find.text('half typed'), findsOneWidget);

    await t.tap(find.text('English'));
    await t.pumpAndSettle();
    expect(find.text(key), findsOneWidget);
    expect(AppLang.mine, 'en');
    await t.runAsync(() => AppLang.setMine(null));
  });
}
