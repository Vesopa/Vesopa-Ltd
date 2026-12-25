import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/data/basket.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/data/models.dart';
import 'package:vesopa_drop/ui/basket_page.dart';
import 'package:vesopa_drop/ui/dish_sheet.dart';
import 'package:vesopa_drop/ui/rail.dart';
import 'package:vesopa_drop/ui/restaurant_page.dart';

import 'checkout_test.dart' show appWith;
import 'support.dart';

/// The restaurant page in a window of [size], as the iPad gives it.
void window(WidgetTester tester, Size size, {double text = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> openAt(WidgetTester tester, Size size, {Map<String, dynamic>? menu, Seen? seen, double text = 1}) async {
  window(tester, size, text: text);
  await tester.pumpWidget(appWith(fakeServer(seen: seen ?? Seen(), menu: menu)));
  await tester.pumpAndSettle();
  openRestaurant(tester.element(find.byType(Navigator).first.hitTestable(at: Alignment.center)), 'pontardawe-rfc');
  await tester.pumpAndSettle();
  expect(find.byType(RestaurantPage), findsOneWidget);
}

Future<void> resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: '$size');
}

ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(RestaurantPage)));

Restaurant cafe(WidgetTester tester) => container(tester).read(restaurantsProvider).value!.single;

Finder card(WidgetTester tester, String dish) => find.byKey(Key('dish-${cafe(tester).dishes.firstWhere((d) => d.name == dish).id}'));

Finder pill(String section) => find.byKey(Key('section-$section'));

bool lit(WidgetTester tester, String section) =>
    tester.widget<Semantics>(find.ancestor(of: pill(section), matching: find.byType(Semantics)).first).properties.selected ?? false;

final menuScroll = find.descendant(of: find.byType(RefreshIndicator), matching: find.byType(CustomScrollView));

double offset(WidgetTester tester) => tester.widget<CustomScrollView>(menuScroll).controller!.offset;

/// A section's heading on the menu, not its pill or the phone's tab.
Finder heading(String section) => find.descendant(of: menuScroll, matching: find.text(section)).last;

/// The menu with a name and a description nothing else on it has, a dish sold
/// out, and an offer.
Map<String, dynamic> dressed({bool open = true}) {
  final m = openMenu();
  (m['venue'] as Map)['offer'] = {'percent': 10, 'min_spend_minor': 2000};
  ((m['venue'] as Map)['schedule'] as Map)['open'] = open;
  for (final s in m['sections'] as List) {
    for (final i in (s as Map)['items'] as List) {
      if ((i as Map)['name'] == 'Scrum Half') i['out_of_stock'] = true;
      if (i['name'] == 'Chicken Curry') i['description'] = 'Slow cooked with lemongrass';
    }
  }
  return m;
}

/// Taps a section's pill, sliding the row of pills along to it first.
Future<void> tapPill(WidgetTester tester, String section) async {
  if (pill(section).hitTestable().evaluate().isEmpty) {
    await Scrollable.of(tester.element(pill(section))).position.ensureVisible(tester.renderObject(pill(section)), alignment: .5);
    await tester.pumpAndSettle();
  }
  await tester.tap(pill(section));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('narrow: the phone page. Wider: the rail and cards. Widest: the basket beside them', (tester) async {
    await openAt(tester, const Size(375, 812));
    expect(find.byType(DropRail), findsNothing);
    expect(find.byKey(const Key('menu-search')), findsNothing);
    expect(find.byType(SliverAppBar), findsOneWidget);
    final r = cafe(tester);
    container(tester).read(basketProvider.notifier).add(r, BasketLine(dish: r.dishes.first, qty: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('basket-bar')), findsOneWidget);

    await resize(tester, const Size(834, 1194));
    expect(find.byType(DropRail), findsOneWidget);
    expect(find.byKey(const Key('menu-search')), findsOneWidget);
    expect(find.byType(SliverAppBar), findsNothing);
    expect(find.byType(BasketPanel), findsNothing);
    expect(tester.getSize(find.byKey(const Key('basket-bar'))).width, lessThanOrEqualTo(640));

    await resize(tester, const Size(1194, 834));
    expect(find.byType(BasketPanel), findsOneWidget);
    expect(tester.getSize(find.byType(BasketPanel)), const Size(340, 834));
    expect(find.byKey(const Key('basket-bar')), findsNothing);
    // Three to a row, as in the approved design.
    final tops = [for (final d in r.inSection('Breakfast').take(4)) tester.getTopLeft(find.byKey(Key('dish-${d.id}'))).dy];
    expect(tops.sublist(0, 3).toSet(), hasLength(1));
    expect(tops[3], greaterThan(tops[0]));
  });

  testWidgets('hours, delivery, collection, the offer, sold out and what is in the basket are all there', (tester) async {
    await openAt(tester, const Size(834, 1194), menu: dressed());
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.textContaining('09:00–23:00'), findsOneWidget);
    expect(find.text('40 min'), findsOneWidget);
    expect(find.text('20 min'), findsOneWidget);
    expect(find.text('23:00'), findsOneWidget);
    expect(find.text('10% off over £20.00'), findsOneWidget);

    // With the basket beside it, its switch says the times and the line above
    // the name the hours; the offer stays.
    await resize(tester, const Size(1194, 834));
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.textContaining('09:00–23:00'), findsOneWidget);
    expect(find.text('Delivery · 40 min'), findsOneWidget);
    expect(find.text('Collection · 20 min'), findsOneWidget);
    expect(find.text('10% off over £20.00'), findsOneWidget);
    expect(find.descendant(of: card(tester, 'Scrum Half'), matching: find.text('Sold out')), findsOneWidget);

    await tester.tap(card(tester, 'Hooker'));
    await tester.pumpAndSettle();
    expect(find.byType(DishSheet), findsOneWidget);
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: card(tester, 'Hooker'), matching: find.text('1×')), findsOneWidget);
  });

  testWidgets('with the basket beside it the dishes start right under the name, as in the approved design', (tester) async {
    for (final (size, lowest) in const [(Size(1133, 744), 260.0), (Size(1194, 834), 260.0), (Size(1376, 1032), 260.0)]) {
      await openAt(tester, size);
      final first = cafe(tester).inSection('Breakfast').first;
      expect(tester.getTopLeft(find.byKey(Key('dish-${first.id}'))).dy, lessThan(lowest), reason: '$size');
      // The search beside the name, on an iPad mini too.
      expect(tester.getRect(find.byKey(const Key('menu-search'))).top, lessThan(tester.getRect(find.byTooltip('Back')).bottom));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('another restaurant\'s basket beside it: this one\'s times are still said', (tester) async {
    await openAt(tester, const Size(1194, 834));
    final r = cafe(tester);
    final other = Restaurant.fromMenu('other-venue', openMenu(), base: Uri.parse(config.apiBase));
    container(tester).read(basketProvider.notifier).add(other, BasketLine(dish: r.dishes.first, qty: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('Delivery 40 min'), findsOneWidget);
    expect(find.textContaining('Collection 20 min'), findsOneWidget);
  });

  testWidgets('closed: says when it opens, and the menu can still be read', (tester) async {
    for (final size in const [Size(834, 1194), Size(1194, 834)]) {
      await openAt(tester, size, menu: dressed(open: false));
      expect(find.text('CLOSED'), findsOneWidget);
      expect(find.text('Opens at 09:00. You can still look at the menu.'), findsOneWidget);
      expect(card(tester, 'Hooker'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('back closes it; a tab on the rail closes it and shows that tab', (tester) async {
    await openAt(tester, const Size(834, 1194));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(RestaurantPage), findsNothing);

    openRestaurant(tester.element(find.byType(Navigator).first.hitTestable(at: Alignment.center)), 'pontardawe-rfc');
    await tester.pumpAndSettle();
    final c = container(tester);
    await tester.tap(find.descendant(of: find.byType(RestaurantPage), matching: find.byKey(const Key('rail-Orders'))));
    await tester.pumpAndSettle();
    expect(find.byType(RestaurantPage), findsNothing);
    expect(c.read(shellTabProvider), 2);
  });

  testWidgets('a section pill goes to its section, and the pills follow the scrolling', (tester) async {
    await openAt(tester, const Size(1194, 834));
    expect(lit(tester, 'Breakfast'), isTrue);
    for (final s in ['Kids', 'Snacks', 'Lunch', 'Soft drinks', 'Breakfast']) {
      await tapPill(tester, s);
      expect(lit(tester, s), isTrue, reason: s);
      final gap = tester.getTopLeft(heading(s)).dy - tester.getBottomLeft(pill(s)).dy;
      expect(gap, inInclusiveRange(0, 40), reason: s);
    }

    // By hand: Breakfast has 23 dishes, then Lunch.
    await tester.drag(menuScroll, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(lit(tester, 'Breakfast'), isTrue);
    await tester.scrollUntilVisible(
      card(tester, 'Jacket Potato'),
      200,
      scrollable: find.descendant(of: menuScroll, matching: find.byType(Scrollable)).first,
    );
    await tester.drag(menuScroll, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(lit(tester, 'Breakfast'), isFalse);
    expect(pill('Lunch').hitTestable(), findsOneWidget); // still pinned
    // All the way down lights the last one.
    await tester.fling(menuScroll, const Offset(0, -20000), 9000);
    await tester.pumpAndSettle();
    await tester.fling(menuScroll, const Offset(0, -20000), 9000);
    await tester.pumpAndSettle();
    expect(lit(tester, 'Soft drinks'), isTrue);
  });

  testWidgets('search finds by name and by what is in a dish, says when nothing matches, and clearing goes back', (tester) async {
    await openAt(tester, const Size(1194, 834), menu: dressed());
    await tapPill(tester, 'Kids');
    final before = offset(tester);

    final box = find.byKey(const Key('menu-search'));
    await tester.enterText(box, 'burger');
    await tester.pumpAndSettle();
    expect(card(tester, 'Halloumi Burger').hitTestable(), findsOneWidget);
    expect(card(tester, 'Hooker'), findsNothing);
    expect(pill('Breakfast'), findsNothing);
    expect(tester.widget<TextField>(box).focusNode!.hasFocus, isTrue);

    await tester.enterText(box, 'LEMONGRASS  slow');
    await tester.pumpAndSettle();
    expect(card(tester, 'Chicken Curry').hitTestable(), findsOneWidget);
    expect(find.text('Slow cooked with lemongrass'), findsOneWidget); // why it was found
    expect(card(tester, 'Halloumi Burger'), findsNothing);

    await tester.enterText(box, 'sushi');
    await tester.pumpAndSettle();
    expect(find.text('Nothing on this menu matches “sushi”.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('menu-search-clear')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(box).controller!.text, isEmpty);
    expect(offset(tester), closeTo(before, 1));
    expect(lit(tester, 'Kids'), isTrue);
  });

  testWidgets('typing in the search does not move the menu to the top bar', (tester) async {
    await openAt(tester, const Size(834, 1194));
    await tapPill(tester, 'Lunch');
    final before = offset(tester);
    await tester.tap(find.byKey(const Key('menu-search')));
    await tester.pumpAndSettle();
    expect(offset(tester), closeTo(before, 1));
  });

  testWidgets('resizing keeps the section, the search and an open dish', (tester) async {
    await openAt(tester, const Size(1194, 834));
    await tapPill(tester, 'Kids');
    for (final size in const [
      Size(834, 1194),
      Size(507, 1194),
      Size(375, 1194),
      Size(320, 1194),
      Size(1024, 1366),
      Size(1366, 1024),
      Size(592, 1024),
      Size(678, 1024),
      Size(1194, 834),
    ]) {
      await resize(tester, size);
      expect(heading('Kids').hitTestable(), findsOneWidget, reason: '$size');
      expect(tester.getTopLeft(heading('Kids')).dy, lessThan(330), reason: '$size');
      if (size.width >= 600) expect(lit(tester, 'Kids'), isTrue, reason: '$size');
    }

    // Halfway down a section, and the other way round.
    await resize(tester, const Size(375, 812));
    await tester.scrollUntilVisible(
      find.text('Eggs On Toast'),
      -150,
      scrollable: find.descendant(of: menuScroll, matching: find.byType(Scrollable)).first,
    );
    await Scrollable.ensureVisible(tester.element(find.text('Eggs On Toast')), alignment: .3);
    await tester.pumpAndSettle();
    await resize(tester, const Size(1194, 834));
    expect(card(tester, 'Eggs On Toast').hitTestable(), findsOneWidget);
    expect(lit(tester, 'Breakfast'), isTrue);

    // The search: still typed, still in hand, still filtering.
    final box = find.byKey(const Key('menu-search'));
    await tester.tap(box);
    await tester.enterText(box, 'burger');
    await tester.pumpAndSettle();
    for (final size in const [Size(834, 1194), Size(678, 1024), Size(1194, 500), Size(1194, 834)]) {
      await resize(tester, size);
      final field = tester.widget<TextField>(box);
      expect(field.controller!.text, 'burger', reason: '$size');
      expect(field.focusNode!.hasFocus, isTrue, reason: '$size');
      expect(card(tester, 'Hooker'), findsNothing, reason: '$size');
    }
    await resize(tester, const Size(375, 812));
    expect(find.byKey(const Key('menu-search')), findsNothing);
    expect(find.descendant(of: menuScroll, matching: find.text('Breakfast')), findsWidgets); // the phone shows the whole menu
    await resize(tester, const Size(1194, 834));
    expect(tester.widget<TextField>(box).controller!.text, 'burger');
    expect(card(tester, 'Halloumi Burger').hitTestable(), findsOneWidget);

    // An open dish stays open, with what was chosen.
    await tester.tap(card(tester, 'Halloumi Burger'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('note')), 'No onion');
    for (final size in const [Size(678, 1024), Size(375, 812), Size(1366, 1024)]) {
      await resize(tester, size);
      expect(find.byType(DishSheet), findsOneWidget, reason: '$size');
      expect(find.text('No onion'), findsOneWidget, reason: '$size');
    }
  });

  testWidgets('resized while it glides to a section, it still gets there', (tester) async {
    await openAt(tester, const Size(834, 1194));
    await tester.tap(pill('Kids'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await resize(tester, const Size(1194, 834));
    expect(heading('Kids').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(heading('Kids')).dy, lessThan(200));
    expect(lit(tester, 'Kids'), isTrue);
    // And the pills follow the scrolling again.
    await tester.drag(menuScroll, const Offset(0, 1200));
    await tester.pumpAndSettle();
    expect(lit(tester, 'Kids'), isFalse);
  });

  testWidgets('resized while another page covers it, it comes back to the same section', (tester) async {
    await openAt(tester, const Size(1194, 834));
    await tapPill(tester, 'Carvery');
    final navigator = Navigator.of(tester.element(find.byType(RestaurantPage)));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Over it'))));
    await tester.pumpAndSettle();
    await resize(tester, const Size(834, 1194));
    await resize(tester, const Size(375, 812));
    navigator.pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(heading('Carvery').hitTestable(), findsOneWidget);
  });

  testWidgets('pulling down reads the menu again', (tester) async {
    final seen = Seen();
    await openAt(tester, const Size(1194, 834), seen: seen);
    int reads() => seen.requests.where((r) => r.path == '/api/public/dinein/venue/pontardawe-rfc').length;
    final before = reads();
    await tester.fling(menuScroll, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(reads(), before + 1);
  });

  testWidgets('a short window: the way back stays with the sections', (tester) async {
    await openAt(tester, const Size(852, 400));
    expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
    await tester.drag(menuScroll, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(pill('Breakfast').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Back').hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(RestaurantPage), findsNothing);
  });

  testWidgets('nothing overflows at any window size, at normal and large text', (tester) async {
    await openAt(tester, const Size(320, 400), menu: dressed(open: false));
    const widths = [320, 375, 438, 507, 592, 600, 640, 678, 744, 790, 834, 981, 999, 1000, 1024, 1032, 1133, 1194, 1210, 1366, 1376, 1400];
    for (final text in [1.0, 1.6]) {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      for (final w in widths) {
        for (final h in [400, 834, 1194]) {
          tester.view.physicalSize = Size(w.toDouble(), h.toDouble());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$w x $h at $text');
        }
      }
    }
  });
}
