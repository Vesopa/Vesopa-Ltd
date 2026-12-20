import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_drop/app/config.dart';
import 'package:vesopa_drop/core/api.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/data/models.dart';
import 'package:vesopa_drop/data/pilot.dart';
import 'package:vesopa_drop/main.dart';

/// The live pontardawe-rfc menu as Vesopa served it (copied from Scrum V
/// Express's store snapshot): real dishes, real prices.
final fixture = jsonDecode(File('test/fixtures/pontardawe-rfc.json').readAsStringSync()) as Map<String, dynamic>;

const config = AppConfig(apiBase: 'https://menu.vesopa.com', venues: ['pontardawe-rfc']);

/// An iPhone-sized screen, tall enough that the whole home page is built.
void tallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget app({required MockClient client}) => ProviderScope(
  overrides: [
    configProvider.overrideWithValue(config),
    apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: client)),
  ],
  child: const VesopaDropApp(),
);

MockClient serving(Map<String, dynamic> menu, {List<String>? seen}) => MockClient((req) async {
  seen?.add(req.url.path);
  if (req.url.path == '/api/public/dinein/venue/pontardawe-rfc') return http.Response(jsonEncode(menu), 200);
  return http.Response('{"error":"Not found"}', 404);
});

Map<String, dynamic> openMenu() {
  final m = jsonDecode(jsonEncode(fixture)) as Map<String, dynamic>;
  final schedule = (m['venue'] as Map)['schedule'] as Map;
  schedule['open'] = true;
  return m;
}

void main() {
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
    expect(seen, ['/api/public/dinein/venue/pontardawe-rfc']);
    expect(find.text('Scrum V Café & Bistro'), findsOneWidget);
    expect(find.text('25 min'), findsOneWidget);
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

  testWidgets('tabs not built yet say so plainly', (tester) async {
    tallPhone(tester);
    await tester.pumpWidget(app(client: serving(openMenu())));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Orders'));
    await tester.pumpAndSettle();
    expect(find.textContaining('arrive with checkout'), findsOneWidget);
  });
}
