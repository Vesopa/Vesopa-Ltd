import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/data/models.dart';
import 'package:vesopa_drop/data/pilot.dart';

import 'support.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the live Vesopa menu', () {
    test('becomes the pilot restaurant under its own name, with real prices and photos', () {
      final r = Restaurant.fromMenu('pontardawe-rfc', fixture, base: Uri.parse(config.apiBase));
      expect(r.name, 'Scrum V Café & Bistro');
      expect(r.sections, containsAll(['Breakfast', 'Lunch', 'Carvery']));
      final burger = r.dishes.firstWhere((d) => d.name == 'DBL Bacon Cheese Burger');
      expect(money(burger.pricePence), '£9.95');
      expect(burger.photoAsset, 'assets/pilot/pontardawe-rfc/burger-double-bacon.webp');
      expect(r.deliveryMinutes, 25);
      expect(r.collectionMinutes, 20);
      // Kids Breakfast is in two sections on the tills: one dish here.
      expect(r.dishes.where((d) => d.name == 'Kids Breakfast'), hasLength(1));
    });

    test('a dish without a photo of its own gets none, never another dish\'s', () {
      final r = Restaurant.fromMenu('pontardawe-rfc', fixture, base: Uri.parse(config.apiBase));
      expect(r.dishes.firstWhere((d) => d.name == 'Chocolate').hasPhoto, isFalse);
    });

    test('every pilot photo the app names is in the app', () {
      for (final e in pilotVenues.entries) {
        for (final file in e.value.photos.values.toSet()) {
          expect(File('assets/pilot/${e.key}/$file.webp').existsSync(), isTrue, reason: file);
        }
      }
    });

    test('money is shown in pounds', () {
      expect(money(995), '£9.95');
      expect(money(30), '£0.30');
      expect(money(-150), '-£1.50');
    });
  });

  testWidgets('home shows the pilot restaurant and its dishes from the live menu', (tester) async {
    tallPhone(tester);
    final seen = <String>[];
    await tester.pumpWidget(app(client: serving(openMenu(), seen: seen)));
    await tester.pumpAndSettle();
    // The menu, and whether it delivers just now (nothing else).
    expect(seen.toSet(), {'/api/public/dinein/venue/pontardawe-rfc', '/api/public/dinein/venue/pontardawe-rfc/delivery'});
    expect(find.text('Scrum V Café & Bistro'), findsOneWidget);
    // This fake server has no delivery answer, so no delivery time is promised.
    expect(find.text('25 min'), findsNothing);
    expect(find.text('Popular right now'), findsOneWidget);
    expect(find.text('£17.95'), findsWidgets); // The Front Row
  });

  testWidgets('collection shows the collection time', (tester) async {
    tallPhone(tester);
    await tester.pumpWidget(app(client: serving(openMenu())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collection'));
    await tester.pumpAndSettle();
    expect(find.text('20 min'), findsOneWidget);
  });

  testWidgets('a closed restaurant says when it opens', (tester) async {
    tallPhone(tester);
    final m = openMenu();
    ((m['venue'] as Map)['schedule'] as Map)['open'] = false;
    await tester.pumpWidget(app(client: serving(m)));
    await tester.pumpAndSettle();
    expect(find.text('Closed · opens 09:00'), findsOneWidget);
  });

  testWidgets('search narrows the list and says when nothing matches', (tester) async {
    tallPhone(tester);
    await tester.pumpWidget(app(client: serving(openMenu())));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search')), 'sushi');
    await tester.pumpAndSettle();
    expect(find.text('No restaurant matches that yet.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('search')), 'burger');
    await tester.pumpAndSettle();
    expect(find.text('Scrum V Café & Bistro'), findsOneWidget);
    // Found on the whole menu, not only among its popular dishes.
    expect(find.text('Matching dishes'), findsOneWidget);
    expect(find.text('DBL Bacon Cheese Burger'), findsOneWidget);
    // The restaurant's own name brings what is popular there.
    await tester.enterText(find.byKey(const Key('search')), 'scrum v');
    await tester.pumpAndSettle();
    expect(find.text('Popular right now'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('search')), '');
    await tester.pumpAndSettle();
    expect(find.text('Popular right now'), findsOneWidget);
  });

  testWidgets('an iPad on its side: what a search finds shows above the keyboard, and the rest comes back after it', (tester) async {
    for (final size in const [Size(1133, 744), Size(1194, 834)]) {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(top: 24, bottom: 20);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(client: serving(openMenu())));
      await tester.pumpAndSettle();
      final field = find.descendant(of: find.byKey(const Key('search')), matching: find.byType(EditableText));
      final node = tester.widget<EditableText>(field).focusNode;
      await tester.showKeyboard(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 408);
      await tester.enterText(field, 'burger');
      await tester.pumpAndSettle();
      final keyboard = size.height - 408;
      expect(find.textContaining('Order It.'), findsNothing);
      expect(find.text('More restaurants soon'), findsNothing);
      expect(find.text('Matching dishes'), findsOneWidget);
      expect(tester.getRect(find.text('DBL Bacon Cheese Burger')).bottom, lessThan(keyboard), reason: '$size');
      expect(tester.getRect(find.text('£9.95').first).bottom, lessThan(keyboard), reason: '$size');
      expect(tester.getRect(find.byIcon(Icons.add_rounded).first).bottom, lessThan(keyboard), reason: '$size');
      expect((node.hasFocus, tester.widget<EditableText>(field).focusNode), (true, node));
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(find.textContaining('Order It.'), findsOneWidget);
      expect(node.hasFocus, isTrue);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(find.text('More restaurants soon'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('"More restaurants soon" is read out by itself, not as the name of the cards beside it', (tester) async {
    tester.view
      ..physicalSize = const Size(1194, 834)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(client: serving(openMenu())));
    await tester.pumpAndSettle();
    final node = tester.getSemantics(find.text('More restaurants soon'));
    expect(node.label, contains('More restaurants soon'));
    expect(node.childrenCount, 0);
    expect(node.rect.height, lessThan(120));
  });

  testWidgets('no connection: a plain message and Try again', (tester) async {
    tallPhone(tester);
    var up = false;
    final client = MockClient((req) async {
      if (!up) throw http.ClientException('offline');
      return http.Response(jsonEncode(openMenu()), 200);
    });
    await tester.pumpWidget(app(client: client));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('We couldn\'t load the restaurants'), findsOneWidget);
    expect(find.textContaining('No internet connection'), findsOneWidget);
    up = true;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Scrum V Café & Bistro'), findsOneWidget);
  });

  testWidgets('a small phone with large text does not overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.6)),
        child: app(client: serving(openMenu())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('Scrum V Café & Bistro'), find.byType(CustomScrollView), const Offset(0, -200));
    await tester.dragUntilVisible(find.text('Popular right now'), find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing in the app is promised for a later version', (tester) async {
    tallPhone(tester);
    await tester.pumpWidget(app(client: serving(openMenu())));
    await tester.pumpAndSettle();
    for (final (what, says) in [
      (find.text('Set your address'), 'You can add your address at checkout.'),
      (find.byIcon(Icons.tune_rounded), 'Choose a section under the search box to narrow the list.'),
    ]) {
      await tester.tap(what);
      await tester.pumpAndSettle();
      expect(find.text(says), findsOneWidget);
      expect(find.textContaining('build'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
  });
}
