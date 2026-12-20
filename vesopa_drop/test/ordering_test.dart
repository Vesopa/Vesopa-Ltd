import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/data/basket.dart';
import 'package:vesopa_drop/data/models.dart';

import 'support.dart';

Restaurant pilot() => Restaurant.fromMenu('pontardawe-rfc', openMenu(), base: Uri.parse(config.apiBase));

Restaurant other() {
  final m = openMenu();
  return Restaurant.fromMenu('other-venue', m, base: Uri.parse(config.apiBase));
}

Future<void> openCafe(WidgetTester tester) async {
  tallPhone(tester);
  await tester.pumpWidget(app(client: serving(openMenu())));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Scrum V Café & Bistro'));
  await tester.pumpAndSettle();
}

Future<void> openDish(WidgetTester tester, String section, String dish) async {
  // the section tab jumps there when it is on screen; then into the middle
  // of the screen, clear of the pinned tabs and the basket bar
  if (find.text(section).evaluate().isNotEmpty) {
    await tester.tap(find.text(section).first, warnIfMissed: false); // the pinned tab comes first
    await tester.pumpAndSettle();
  }
  if (find.text(dish).evaluate().isEmpty) {
    await tester.scrollUntilVisible(find.text(dish), 150, scrollable: find.byType(Scrollable).first, maxScrolls: 200);
  }
  Scrollable.ensureVisible(tester.element(find.text(dish)), alignment: .45);
  await tester.pumpAndSettle();
  await tester.tap(find.text(dish));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('extras and the basket', () {
    test('the restaurant\'s own extras come with each dish, with their rules', () {
      final curry = pilot().dishes.firstWhere((d) => d.name == 'Chicken Curry');
      final g = curry.addOns.single;
      expect(g.name, 'Chips or Rice?');
      expect((g.min, g.max, g.single), (1, 1, true));
      expect(g.options.firstWhere((o) => o.name == 'Chips').pricePence, 300);
      expect(optionsProblem(curry.addOns, {}), 'Choose one from Chips or Rice?.');
      expect(optionsProblem(curry.addOns, {253}), isNull);
    });

    test('a line is sent in the shape Vesopa online ordering reads', () {
      final curry = pilot().dishes.firstWhere((d) => d.name == 'Chicken Curry');
      final chips = curry.addOns.single.options.firstWhere((o) => o.name == 'Chips');
      final line = BasketLine(dish: curry, qty: 2, options: [chips], note: '  no peas  ');
      expect(line.toJson(), {
        'item_id': curry.id,
        'qty': 2,
        'note': 'no peas',
        'add_ons': [253],
      });
      expect(money(line.totalPence), '£23.90');
    });

    test('the same dish cooked the same way is one line; a different extra is another', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final r = pilot();
      final curry = r.dishes.firstWhere((d) => d.name == 'Chicken Curry');
      final o = curry.addOns.single.options;
      final b = c.read(basketProvider.notifier);
      b.add(r, BasketLine(dish: curry, qty: 1, options: [o[0]]));
      b.add(r, BasketLine(dish: curry, qty: 2, options: [o[0]]));
      b.add(r, BasketLine(dish: curry, qty: 1, options: [o[1]]));
      final basket = c.read(basketProvider);
      expect(basket.lines.map((l) => l.qty), [3, 1]);
      expect(basket.count, 4);
      expect(basket.countOf(curry.id), 4);
      b.setQty(0, 0);
      expect(c.read(basketProvider).lines, hasLength(1));
      b.setQty(0, 0);
      expect(c.read(basketProvider).isEmpty, isTrue);
      expect(c.read(basketProvider).slug, isNull);
    });

    test('one restaurant at a time', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final a = pilot(), z = other();
      final b = c.read(basketProvider.notifier);
      b.add(a, BasketLine(dish: a.dishes.first, qty: 1));
      expect(b.wouldReplace(a.slug), isFalse);
      expect(b.wouldReplace(z.slug), isTrue);
      b.add(z, BasketLine(dish: z.dishes[1], qty: 1));
      expect(c.read(basketProvider).slug, 'other-venue');
      expect(c.read(basketProvider).lines.single.dish.id, z.dishes[1].id);
    });

    test('a dish sold out since it was added is taken out, and says which', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final r = pilot();
      final b = c.read(basketProvider.notifier);
      b.add(r, BasketLine(dish: r.dishes.firstWhere((d) => d.name == 'Pancakes'), qty: 1));
      b.add(r, BasketLine(dish: r.dishes.firstWhere((d) => d.name == 'Chips'), qty: 2));
      final m = openMenu();
      for (final s in m['sections'] as List) {
        for (final i in (s as Map)['items'] as List) {
          if ((i as Map)['name'] == 'Pancakes') i['out_of_stock'] = true;
        }
      }
      final gone = b.reconcile(Restaurant.fromMenu('pontardawe-rfc', m, base: Uri.parse(config.apiBase)));
      expect(gone, ['Pancakes']);
      expect(c.read(basketProvider).lines.single.dish.name, 'Chips');
    });
  });

  testWidgets('a restaurant opens with its sections, times and dishes', (tester) async {
    await openCafe(tester);
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.text('Open until'), findsOneWidget);
    expect(find.text('23:00'), findsOneWidget);
    expect(find.text('Breakfast'), findsWidgets);
    expect(find.text('The Front Row'), findsOneWidget);
    expect(find.text('£17.95'), findsOneWidget);
  });

  testWidgets('a required choice must be made; priced extras are added to the price', (tester) async {
    await openCafe(tester);
    await openDish(tester, 'Lunch', 'Chicken Curry');
    expect(find.text('Choose 1'), findsOneWidget);
    expect(find.textContaining('not listed for this dish'), findsOneWidget); // allergens never shown as "none"
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    expect(find.text('Choose one from Chips or Rice?.'), findsOneWidget);
    await tester.tap(find.text('Chips').last); // the sheet's choice, over the menu's Chips dish
    await tester.pumpAndSettle();
    expect(find.text('Add 1 · £11.95'), findsOneWidget);
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('basket-bar')), findsOneWidget);
    expect(find.text('£11.95'), findsWidgets);
    expect(find.text('1×'), findsOneWidget);
  });

  testWidgets('the basket shows lines, changes quantities and empties', (tester) async {
    await openCafe(tester);
    await openDish(tester, 'Breakfast', 'Pancakes');
    await tester.tap(find.byTooltip('More Pancakes'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('note')), 'Syrup on the side');
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('basket-bar')));
    await tester.pumpAndSettle();
    expect(find.text('Your basket'), findsOneWidget);
    expect(find.text('Note: Syrup on the side'), findsOneWidget);
    expect(find.text('£13.00'), findsNWidgets(2)); // the line, and the subtotal
    expect(find.text('Go to checkout · £13.00'), findsOneWidget);
    await tester.tap(find.byTooltip('Fewer Pancakes'));
    await tester.pumpAndSettle();
    expect(find.text('Go to checkout · £6.50'), findsOneWidget);
    await tester.tap(find.byTooltip('Fewer Pancakes'));
    await tester.pumpAndSettle();
    expect(find.text('Your basket is empty'), findsOneWidget);
  });

  testWidgets('menu and dish fit a small phone with large text', (tester) async {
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
    // into the middle of the screen, clear of the floating tab bar
    Scrollable.ensureVisible(tester.element(find.text('Scrum V Café & Bistro')), alignment: .3);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scrum V Café & Bistro'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await openDish(tester, 'Lunch', 'Chicken Curry');
    await tester.tap(find.text('Chips').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
