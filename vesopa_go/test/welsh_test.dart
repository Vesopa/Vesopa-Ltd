import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/i18n/cy.g.dart';
import 'package:vesopa_go/i18n/i18n.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() async => Lang.set('en'));

  testWidgets('English is drawn exactly as before', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Text('Save')));
    expect(find.text('Save'), findsOneWidget);
    expect(tr('Save'), 'Save');
  });

  testWidgets('Cymraeg redraws the same widgets in Welsh, in place', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Column(children: [Text('Save'), Text('  Cancel ')]))));
    await Lang.set('cy');
    await tester.pump();
    expect(find.text('Cadw', findRichText: true), findsOneWidget);
    expect(tr('  Cancel '), '  Canslo ');
    expect(tr('Save'), 'Cadw');
    await Lang.set('en');
    await tester.pump();
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('values keep their place and the English plural ending goes', (tester) async {
    await Lang.set('cy');
    expect(tr('This sale · 3 items'), cyTemplates['This sale · {0} item{1}']!.replaceAll('{0}', '3').replaceAll('{1}', ''));
    expect(tr('A string nobody translated'), 'A string nobody translated');
    expect(tr('£4.50'), '£4.50');
  });

  testWidgets('a one-line label that grows in Welsh shrinks to fit, never overflows', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: SizedBox(width: 40, child: Text('Refund', maxLines: 1, softWrap: false))),
    ));
    await Lang.set('cy');
    await tester.pump();
    expect(find.byType(FittedBox), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the choice is kept', (tester) async {
    await Lang.set('cy');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vesopa_language'), 'cy');
  });
}
