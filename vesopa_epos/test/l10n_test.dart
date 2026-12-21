// Welsh (lib/l10n/tr.dart, assets/translations/cy.json): English until chosen,
// Welsh after, values filled in, English plural endings gone, and a string
// with no Welsh shows its English.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_epos/l10n/tr.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final cy = (jsonDecode(File('assets/translations/cy.json').readAsStringSync()) as Map).cast<String, String>();

  test('English until Welsh is chosen, then Welsh', () async {
    SharedPreferences.setMockInitialValues({});
    await Lang.load();
    final key = cy.keys.firstWhere((k) => !k.contains('{'));
    expect(tr(key), key);
    await Lang.setMine('cy');
    expect(Lang.current.value, 'cy');
    expect(tr(key), cy[key]);
    expect(tr('No Welsh for this one, on purpose'), 'No Welsh for this one, on purpose');
    await Lang.setMine(null);
    expect(tr(key), key);
  });

  test('the venue decides unless this device chose', () async {
    SharedPreferences.setMockInitialValues({});
    await Lang.load();
    await Lang.noteVenue('cy');
    expect(Lang.current.value, 'cy');
    await Lang.setMine('en');
    expect(Lang.current.value, 'en');
  });

  test('every Welsh value keeps its placeholders, and plural endings are gone', () async {
    for (final e in cy.entries) {
      final inKey = RegExp(r'\{\d+\}').allMatches(e.key).map((m) => m[0]).toSet();
      final inValue = RegExp(r'\{\d+\}').allMatches(e.value).map((m) => m[0]).toSet();
      expect(inKey.containsAll(inValue), isTrue, reason: e.key);
    }
    SharedPreferences.setMockInitialValues({'vesopa_lang': 'cy'});
    await Lang.load();
    final plural = cy.keys.firstWhere((k) => RegExp(r'[a-z]\{\d+\}').hasMatch(k), orElse: () => '');
    if (plural.isNotEmpty) {
      final args = List<Object>.generate(4, (i) => i == 0 ? 3 : 's');
      expect(tr(plural, args).contains('{'), isFalse);
    }
  });
}
