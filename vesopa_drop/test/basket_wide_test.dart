import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/app/theme.dart';
import 'package:vesopa_drop/core/api.dart';
import 'package:vesopa_drop/data/basket.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/data/models.dart';
import 'package:vesopa_drop/ui/adaptive.dart';
import 'package:vesopa_drop/ui/basket_page.dart';
import 'package:vesopa_drop/ui/checkout_page.dart';
import 'package:vesopa_drop/ui/dish_sheet.dart';

import 'support.dart';

/// Every width an iPad window can have, and phones.
const widths = [320.0, 375.0, 438.0, 507.0, 592.0, 678.0, 744.0, 790.0, 834.0, 981.0, 1024.0, 1133.0, 1194.0, 1376.0];

final cafe = Restaurant.fromMenu('pontardawe-rfc', openMenu(), base: Uri.parse(config.apiBase));
Dish dish(String name) => cafe.dishes.firstWhere((d) => d.name == name);

void window(WidgetTester tester, Size size, {double text = 1, FakeViewPadding insets = FakeViewPadding.zero}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = insets;
  tester.view.viewPadding = insets;
  tester.platformDispatcher.textScaleFactorTestValue = text;
}

Future<void> resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pumpAndSettle();
}

/// The three screens on their own, so nothing here depends on the menu page.
Future<ProviderContainer> open(WidgetTester tester, Size size, {required Widget home, http.Client? client, double text = 1}) async {
  window(tester, size, text: text);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        configProvider.overrideWithValue(config),
        apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: client ?? fakeServer(seen: Seen()))),
      ],
      child: MaterialApp(theme: dropTheme(), home: home),
    ),
  );
  final box = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  box.listen(restaurantsProvider, (_, _) {});
  await tester.pumpAndSettle();
  return box;
}

/// Curry with chips and a note, two burgers: £31.85.
void fill(ProviderContainer box) {
  final basket = box.read(basketProvider.notifier);
  final curry = dish('Chicken Curry');
  basket.add(cafe, BasketLine(dish: curry, qty: 1, options: [curry.addOns.single.options.first], note: 'No peas'));
  basket.add(cafe, BasketLine(dish: dish('DBL Bacon Cheese Burger'), qty: 2));
}

class Pane extends StatelessWidget {
  const Pane({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Row(
      children: [
        Expanded(child: SizedBox()),
        SizedBox(width: Fit.sidePane, child: BasketPanel()),
      ],
    ),
  );
}

class Opener extends StatelessWidget {
  const Opener(this.open, {super.key});

  final void Function(BuildContext) open;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(onPressed: () => open(context), child: const Text('open')),
    ),
  );
}

Future<ProviderContainer> openDish(WidgetTester tester, Size size, String name, {double text = 1, void Function(bool)? answer}) async {
  final box = await open(
    tester,
    size,
    text: text,
    home: Opener((c) async {
      final added = await showDish(c, cafe, dish(name));
      answer?.call(added);
    }),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return box;
}

/// The dish's own box: the card in a wide window.
Rect card(WidgetTester tester) => tester.getRect(
  find.descendant(of: find.byType(DishSheet), matching: find.byWidgetPredicate((w) => w is Material && w.color == Drop.paper)).first,
);

double contrast(Color a, Color b) {
  final l = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (l[1] + .05) / (l[0] + .05);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the basket pane', () {
    testWidgets('empty, it says so and offers no checkout', (tester) async {
      await open(tester, const Size(1194, 834), home: const Pane());
      expect(find.text('Your basket'), findsOneWidget);
      expect(find.text('Your basket is empty'), findsOneWidget);
      expect(find.byKey(const Key('checkout')), findsNothing);
      expect(find.byTooltip('Empty basket'), findsNothing);
      // How to get it can be chosen before anything is in it.
      expect(find.text('Delivery'), findsOneWidget);
      await tester.tap(find.text('Collection'));
      await tester.pumpAndSettle();
      final box = ProviderScope.containerOf(tester.element(find.byType(BasketPanel)));
      expect(box.read(orderModeProvider), OrderMode.collection);
    });

    testWidgets('empty beside a menu, the times are that restaurant\'s', (tester) async {
      await open(
        tester,
        const Size(1194, 834),
        home: const Scaffold(
          body: SizedBox(
            width: Fit.sidePane,
            child: BasketPanel(slug: 'pontardawe-rfc'),
          ),
        ),
      );
      expect(find.text('Your basket is empty'), findsOneWidget);
      expect(find.text('Delivery · 40 min'), findsOneWidget);
      expect(find.text('Collection · 20 min'), findsOneWidget);
    });

    testWidgets('the prices are a column above the subtotal, but not in very large text', (tester) async {
      final box = await open(tester, const Size(1194, 834), home: const Pane());
      fill(box);
      await tester.pumpAndSettle();
      final sum = tester.getTopRight(find.text('£31.85').last).dx;
      for (final price in ['£11.95', '£19.90']) {
        expect(tester.getTopRight(find.text(price)).dx, closeTo(sum, .5), reason: price);
      }
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      await tester.pumpAndSettle();
      expect(tester.getTopRight(find.text('£19.90')).dx, lessThan(sum - 20));
    });

    testWidgets('lines with extras, note and price; quantities change; Empty asks first', (tester) async {
      final box = await open(tester, const Size(1194, 834), home: const Pane());
      fill(box);
      await tester.pumpAndSettle();
      expect(find.text('Scrum V Café & Bistro'), findsOneWidget);
      expect(find.text('Chips'), findsOneWidget);
      expect(find.text('Note: No peas'), findsOneWidget);
      expect(find.text('£19.90'), findsOneWidget);
      expect(find.text('£31.85'), findsOneWidget);

      await tester.tap(find.byTooltip('Fewer DBL Bacon Cheese Burger'));
      await tester.pumpAndSettle();
      expect(find.text('£21.90'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Fewer DBL Bacon Cheese Burger'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Fewer DBL Bacon Cheese Burger'));
      await tester.pumpAndSettle();
      expect(find.text('DBL Bacon Cheese Burger'), findsNothing);

      await tester.tap(find.byTooltip('Empty basket'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(box.read(basketProvider).count, 1);
      await tester.tap(find.byTooltip('Empty basket'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Empty it'));
      await tester.pumpAndSettle();
      expect(box.read(basketProvider).isEmpty, isTrue);
      expect(find.text('Your basket is empty'), findsOneWidget);
    });

    testWidgets('Delivery and Collection follow the restaurant, as on the basket page', (tester) async {
      final box = await open(tester, const Size(1194, 834), home: const Pane());
      fill(box);
      await tester.pumpAndSettle();
      expect(find.text('Delivery · 40 min'), findsOneWidget);
      expect(find.textContaining('Any delivery fee is set by the restaurant'), findsOneWidget);
      await tester.tap(find.textContaining('Collection'));
      await tester.pumpAndSettle();
      expect(box.read(orderModeProvider), OrderMode.collection);
      expect(find.text('Collection: no delivery fee.'), findsOneWidget);
    });

    testWidgets('a restaurant that is not delivering says so', (tester) async {
      final box = await open(
        tester,
        const Size(1194, 834),
        home: const Pane(),
        client: fakeServer(seen: Seen(), delivery: {'available': false}),
      );
      fill(box);
      await tester.pumpAndSettle();
      expect(find.text('No delivery now'), findsOneWidget);
    });

    testWidgets('the button stays put however long the order, clear of the edges, and opens checkout', (tester) async {
      const insets = FakeViewPadding(top: 24, bottom: 20, right: 30);
      final box = await open(tester, const Size(1194, 834), home: const Pane());
      window(tester, const Size(1194, 834), insets: insets);
      fill(box);
      for (final d in cafe.dishes.take(12)) {
        box.read(basketProvider.notifier).add(cafe, BasketLine(dish: d, qty: 1));
        await tester.pumpAndSettle();
      }
      final button = tester.getRect(find.byKey(const Key('checkout')));
      expect(button.height, 58);
      expect(button.bottom, lessThanOrEqualTo(834 - 20));
      expect(button.right, lessThanOrEqualTo(1194 - 30));
      expect(tester.getRect(find.text('Your basket')).top, greaterThanOrEqualTo(24));
      // the dish just added is in view, though the lines run past the pane
      final last = tester.getRect(find.text(cafe.dishes[11].name));
      expect(last.bottom, lessThan(button.top));
      expect(last.top, greaterThan(tester.getRect(find.text('Your basket')).bottom));
      await tester.tap(find.byKey(const Key('checkout')));
      await tester.pumpAndSettle();
      expect(find.byType(CheckoutPage), findsOneWidget);
    });

    testWidgets('its words are easy to read on black', (tester) async {
      final box = await open(tester, const Size(1194, 834), home: const Pane());
      fill(box);
      await tester.pumpAndSettle();
      for (final e in find.descendant(of: find.byType(BasketPanel), matching: find.byType(Text)).evaluate()) {
        final style = DefaultTextStyle.of(e).style.merge((e.widget as Text).style);
        final words = (e.widget as Text).data ?? '';
        final button = words == 'Go to checkout', chosen = words.startsWith('Delivery ·');
        // the chosen tab and the button carry their own ground
        final ground = button
            ? Drop.lime
            : chosen
            ? Drop.white
            : const Color(0xFF1D1D1C); // the lightest black here: the switch's track
        final colour = button ? Drop.ink : style.color!;
        expect(contrast(colour, ground), greaterThanOrEqualTo(4.5), reason: words);
      }
    });

    testWidgets('a resize that takes the pane away while it asks about emptying is safe', (tester) async {
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      final box = await open(
        tester,
        const Size(1194, 834),
        home: ValueListenableBuilder(
          valueListenable: shown,
          builder: (_, on, _) => Scaffold(body: on ? const BasketPanel() : null),
        ),
      );
      fill(box);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Empty basket'));
      await tester.pumpAndSettle();
      shown.value = false;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Empty it'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(box.read(basketProvider).isEmpty, isTrue);
    });
  });

  testWidgets('the basket page is one centred column, 640 at most', (tester) async {
    final box = await open(tester, const Size(1194, 834), home: const BasketPage());
    fill(box);
    await tester.pumpAndSettle();
    final button = tester.getRect(find.byKey(const Key('checkout')));
    expect(button.width, Fit.form);
    expect(button.center.dx, 597);
    await resize(tester, const Size(375, 812));
    expect(tester.getRect(find.byKey(const Key('checkout'))).width, 375 - 32);
  });

  testWidgets('the way out stands over the page it closes, not in the corner of a wide window', (tester) async {
    for (final (page, way) in [(const BasketPage(), find.byTooltip('Close')), (const CheckoutPage(), find.byType(BackButton))]) {
      for (final (size, left) in const [
        (Size(1376, 1032), 172.0),
        (Size(1194, 834), 81.0),
        (Size(834, 1194), 97.0),
        (Size(375, 812), 16.0),
      ]) {
        final box = await open(tester, size, home: Opener((c) => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => page))));
        fill(box);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final icon = tester.getRect(find.descendant(of: way, matching: find.byType(Icon)));
        final content = page is BasketPage && size.width > 640 ? (size.width - 640) / 2 : left;
        expect(icon.left, closeTo(content, 8), reason: '$page at $size');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('a keyboard reaches Delivery and Collection on the basket page and at checkout', (tester) async {
    for (final page in [const BasketPage(), const CheckoutPage()]) {
      final box = await open(tester, const Size(834, 1194), home: page);
      fill(box);
      await tester.pumpAndSettle();
      for (var i = 0; i < 30 && box.read(orderModeProvider) != OrderMode.collection; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        final on = primaryFocus!.context;
        final words = on == null
            ? const <Text>[]
            : tester.widgetList<Text>(find.descendant(of: find.byWidget(on.widget), matching: find.byType(Text)));
        if (words.any((t) => (t.data ?? '').startsWith('Collection'))) await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
      expect(box.read(orderModeProvider), OrderMode.collection, reason: '$page');
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('checkout', () {
    Future<void> details(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('name')), 'Rhys Evans');
      await tester.enterText(find.byKey(const Key('phone')), '07700 900123');
      await tester.scrollUntilVisible(find.byKey(const Key('line1')), 120, scrollable: find.byType(Scrollable).first);
      await tester.enterText(find.byKey(const Key('line1')), '12 Herbert Street');
      await tester.scrollUntilVisible(find.byKey(const Key('postcode')), 120, scrollable: find.byType(Scrollable).first);
      await tester.enterText(find.byKey(const Key('postcode')), 'sa84eg');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      final cash = find.text('Cash to the driver');
      await tester.scrollUntilVisible(cash, 120, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(cash);
      await tester.pumpAndSettle();
    }

    for (final text in const [1.0, 1.6]) {
      testWidgets('a collection says on the button that it is paid for there, at every width, text $text', (tester) async {
        final box = await open(tester, const Size(1194, 834), home: const CheckoutPage(), text: text);
        fill(box);
        box.read(orderModeProvider.notifier).set(OrderMode.collection);
        for (final w in widths) {
          for (final h in const [400.0, 1024.0]) {
            await resize(tester, Size(w, h));
            expect(tester.takeException(), isNull, reason: '$w x $h');
            final button = find.byKey(const Key('place'));
            // Under the form in a short window it can be too far down to be built.
            if (h < 1024 && button.evaluate().isEmpty) continue;
            final words = find.descendant(of: button, matching: find.text('Pay when you collect'));
            expect(words, findsOneWidget, reason: '$w x $h');
            final around = tester.getRect(button);
            final inside = tester.getRect(words);
            expect(around.contains(inside.topLeft) && around.contains(inside.bottomRight), isTrue, reason: '$w x $h');
            expect(find.text('Card'), findsNothing);
          }
        }
      });
    }

    testWidgets('on a wide window the order and the button stay beside the form', (tester) async {
      final box = await open(tester, const Size(1194, 834), home: const Opener(_toCheckout));
      fill(box);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final name = tester.getRect(find.byKey(const Key('name')));
      final button = tester.getRect(find.byKey(const Key('place')));
      expect(name.width, Fit.form);
      expect(button.left, greaterThan(name.right));
      expect(find.text('Your order'), findsOneWidget);
      expect(find.text('Total'), findsOneWidget);
      await tester.drag(find.byKey(const Key('name')), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const Key('place'))), button);
    });

    testWidgets('half a window is one centred column with the button along the bottom', (tester) async {
      final box = await open(tester, const Size(834, 1194), home: const Opener(_toCheckout));
      fill(box);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      for (final k in ['name', 'place']) {
        final r = tester.getRect(find.byKey(Key(k)));
        expect(r.width, Fit.form);
        expect(r.center.dx, 417);
      }
      expect(find.text('Your order'), findsNothing);
    });

    testWidgets('remembers the details "on this phone", or "on this device" in a window no phone has', (tester) async {
      fill(await open(tester, const Size(592, 1800), home: const Opener(_toCheckout)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Remember my details on this phone'), findsOneWidget);
      for (final width in const [678.0, 1194.0]) {
        await resize(tester, Size(width, 1800));
        expect(find.text('Remember my details on this device'), findsOneWidget);
        expect(find.textContaining('this phone'), findsNothing);
      }
    });

    testWidgets('typed words, the way to pay, the error and the cursor survive every resize', (tester) async {
      final box = await open(
        tester,
        const Size(1194, 834),
        home: const Opener(_toCheckout),
        client: fakeServer(seen: Seen(), within: false),
      );
      fill(box);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await details(tester);
      await tester.tap(find.byKey(const Key('place')));
      await tester.pumpAndSettle();
      const error = 'That postcode is outside this restaurant\'s delivery area.';
      expect(find.text(error), findsOneWidget);
      final phone = find.descendant(of: find.byKey(const Key('phone'), skipOffstage: false), matching: find.byType(EditableText));
      await tester.scrollUntilVisible(find.byKey(const Key('phone')), -120, scrollable: find.byType(Scrollable).first);
      await tester.showKeyboard(phone);
      for (final s in const [Size(375, 812), Size(678, 1000), Size(1366, 1024), Size(320, 700), Size(1024, 768)]) {
        await resize(tester, s);
        expect(tester.takeException(), isNull);
        expect(find.text(error), findsOneWidget, reason: '$s');
        expect(find.text('Place order · £31.85'), findsOneWidget, reason: '$s'); // over £30, so free delivery
        expect(tester.widget<EditableText>(phone).controller.text, '07700 900123');
        expect(tester.widget<EditableText>(phone).focusNode.hasFocus, isTrue, reason: '$s');
      }
      await tester.scrollUntilVisible(find.byKey(const Key('postcode')), 120, scrollable: find.byType(Scrollable).first);
      expect(find.text('SA8 4EG'), findsOneWidget);
      final cash = find.text('Cash to the driver');
      await tester.scrollUntilVisible(cash, 120, scrollable: find.byType(Scrollable).first);
      expect(
        tester.getSemantics(cash),
        isSemantics(hasCheckedState: true, isChecked: true, isInMutuallyExclusiveGroup: true, hasTapAction: true, isFocusable: true),
      );
    });

    testWidgets('the same order goes to the restaurant from the wide page as from a phone', (tester) async {
      final sent = <Map<String, dynamic>>[];
      for (final s in const [Size(375, 812), Size(834, 1194), Size(1194, 834)]) {
        final seen = Seen();
        final box = await open(
          tester,
          s,
          home: const Opener(_toCheckout),
          client: fakeServer(seen: seen),
        );
        fill(box);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await details(tester);
        await tester.tap(find.byKey(const Key('place')));
        await tester.pumpAndSettle();
        sent.add(seen.bodiesTo('/api/public/dinein/venue/pontardawe-rfc/delivery/order').single);
        expect(box.read(basketProvider).isEmpty, isTrue);
        await tester.pumpWidget(const SizedBox());
      }
      expect(sent[0]['pay'], 'cash');
      expect(sent[0]['lines'], hasLength(2));
      expect(sent[1], sent[0]);
      expect(sent[2], sent[0]);
    });

    for (final (size, keyboard) in const [
      (Size(375, 812), 336.0),
      (Size(678, 1000), 350.0),
      (Size(834, 1194), 350.0),
      (Size(1194, 834), 420.0),
      (Size(1024, 768), 400.0),
    ]) {
      testWidgets('the keyboard hides neither the box being typed in nor the button, ${size.width.toInt()}', (tester) async {
        final box = await open(tester, size, home: const Opener(_toCheckout));
        fill(box);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final box1 = find.byKey(const Key('postcode'));
        await tester.scrollUntilVisible(box1, 120, scrollable: find.byType(Scrollable).first);
        await tester.showKeyboard(box1);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        final top = size.height - keyboard;
        final field = tester.getRect(find.descendant(of: box1, matching: find.byType(EditableText)));
        final button = tester.getRect(find.byKey(const Key('place')));
        expect(field.bottom, lessThanOrEqualTo(top));
        expect(field.top, greaterThanOrEqualTo(56));
        expect(button.bottom, lessThanOrEqualTo(top));
        expect(button.overlaps(field), isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('a dish', () {
    testWidgets('is today\'s sheet on a phone-sized window, a centred card on a wider one', (tester) async {
      await openDish(tester, const Size(592, 1000), 'Hooker');
      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
      for (final s in const [Size(600, 800), Size(678, 1000), Size(834, 1194), Size(1194, 834), Size(1376, 1032)]) {
        await resize(tester, s);
        expect(find.byType(DraggableScrollableSheet), findsNothing);
        final c = card(tester);
        expect(c.width, lessThanOrEqualTo(760));
        expect(c.height, lessThanOrEqualTo(s.height * .9 + .1));
        expect(c.center.dx, closeTo(s.width / 2, .5));
        expect(c.center.dy, closeTo(s.height / 2, 1));
        final add = tester.getRect(find.byKey(const Key('add')));
        expect(c.contains(add.topLeft) && c.contains(add.bottomRight - const Offset(1, 1)), isTrue);
      }
    });

    testWidgets('the photo keeps the shape of a plate: never a tall strip, and a flat one only in a short window', (tester) async {
      Rect photo() => tester.getRect(find.descendant(of: find.byType(DishSheet), matching: find.byType(Image)));
      for (final name in ['Hooker', 'DBL Bacon Cheese Burger']) {
        await openDish(tester, const Size(1194, 834), name);
        expect(photo().size, const Size(300, 300), reason: name);
        await resize(tester, const Size(678, 1000));
        expect(photo().height, 340, reason: name);
        await resize(tester, const Size(678, 620));
        expect(photo().height, 260, reason: name);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the button is along the bottom, and the allergy words are not cut off where there is height for them', (tester) async {
      for (final size in const [Size(1032, 1376), Size(1194, 834)]) {
        for (final name in ['Hooker', 'DBL Bacon Cheese Burger']) {
          await openDish(tester, size, name);
          final sheet = tester.getRect(find.ancestor(of: find.byKey(const Key('add')), matching: find.byType(IntrinsicHeight)).first);
          expect(tester.getRect(find.byKey(const Key('add'))).bottom, closeTo(sheet.bottom, 16), reason: '$size $name');
          final words = tester.getRect(find.textContaining('Allergens', findRichText: true).first);
          expect(words.bottom, lessThan(sheet.bottom - 16), reason: '$size $name');
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('the photo goes beside the choices where there is width for both', (tester) async {
      await openDish(tester, const Size(1194, 834), 'Hooker');
      Rect photo() => tester.getRect(find.descendant(of: find.byType(DishSheet), matching: find.byType(Image)));
      final add = find.byKey(const Key('add'));
      expect(photo().right, lessThanOrEqualTo(tester.getRect(add).left));
      await resize(tester, const Size(678, 1000));
      expect(photo().width, greaterThan(500));
      expect(photo().bottom, lessThan(tester.getRect(find.text('Beans')).top));
    });

    testWidgets('extras, note, quantity and the cursor survive a resize, in place', (tester) async {
      bool? added;
      final box = await openDish(tester, const Size(1194, 834), 'Hooker', answer: (a) => added = a);
      await tester.tap(find.text('Tinned Tomatoes'));
      await tester.tap(find.text('No Egg'));
      await tester.tap(find.byTooltip('More Hooker'));
      await tester.pumpAndSettle();
      final note = find.byKey(const Key('note'), skipOffstage: false);
      await tester.ensureVisible(note);
      await tester.enterText(note, 'Sauce on the side');
      await tester.pumpAndSettle();
      for (final s in const [Size(375, 812), Size(678, 1000), Size(834, 1194), Size(507, 1000), Size(1376, 1032), Size(620, 400)]) {
        await resize(tester, s);
        expect(tester.takeException(), isNull, reason: '$s');
        final box = tester.widget<EditableText>(find.descendant(of: note, matching: find.byType(EditableText)));
        expect(box.controller.text, 'Sauce on the side');
        expect(box.focusNode.hasFocus, isTrue, reason: '$s');
        expect(find.textContaining('Add 2 ·'), findsOneWidget, reason: '$s');
      }
      await tester.tap(find.byKey(const Key('add')));
      await tester.pumpAndSettle();
      expect(added, isTrue);
      final line = box.read(basketProvider).lines.single;
      expect((line.qty, line.optionsText, line.note), (2, 'Tinned Tomatoes, No Egg', 'Sauce on the side'));
    });

    testWidgets('what was on screen stays on screen when the window changes', (tester) async {
      await openDish(tester, const Size(1194, 834), 'Hooker');
      final extra = find.text('Extra Black Pudding', skipOffstage: false);
      Future<void> visible() async {
        final c = tester.getRect(find.byKey(const Key('add'))).top;
        expect(tester.getRect(extra).bottom, lessThan(c));
        expect(tester.getRect(extra).top, greaterThan(0));
        expect(extra.hitTestable(), findsOneWidget);
      }

      Scrollable.ensureVisible(tester.element(extra), alignment: .3);
      await tester.pumpAndSettle();
      await visible();
      await resize(tester, const Size(507, 834));
      await visible();
      await resize(tester, const Size(678, 834));
      await visible();
      await resize(tester, const Size(1194, 834));
      await visible();
    });

    testWidgets('closes by the x, a tap outside, and Escape', (tester) async {
      final answers = <bool>[];
      await openDish(tester, const Size(1194, 834), 'Hooker', answer: answers.add);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(DishSheet), findsNothing);

      Future<void> again() async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.byType(DishSheet), findsOneWidget);
      }

      await again();
      // a tap on the card's own empty parts is not a tap outside
      await tester.tapAt(card(tester).bottomLeft + const Offset(40, -20));
      await tester.pumpAndSettle();
      expect(find.byType(DishSheet), findsOneWidget);
      await tester.tapAt(const Offset(60, 400));
      await tester.pumpAndSettle();
      expect(find.byType(DishSheet), findsNothing);

      await again();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(DishSheet), findsNothing);

      // and while the note is being typed
      await again();
      await tester.ensureVisible(find.byKey(const Key('note')));
      await tester.showKeyboard(find.byKey(const Key('note')));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(DishSheet), findsNothing);
      expect(answers, [false, false, false, false]);
    }, variant: TargetPlatformVariant(const {TargetPlatform.iOS, TargetPlatform.android}));

    testWidgets('what is still to choose is said on the card, and goes once chosen', (tester) async {
      await openDish(tester, const Size(1194, 834), 'Chicken Curry');
      await tester.tap(find.byKey(const Key('add')));
      await tester.pumpAndSettle();
      final problem = find.text('Choose one from Chips or Rice?.');
      expect(card(tester).contains(tester.getCenter(problem)), isTrue);
      await tester.tap(find.text('Rice'));
      await tester.pumpAndSettle();
      expect(problem, findsNothing);
    });

    testWidgets('the keyboard leaves the note and the button in view', (tester) async {
      for (final (size, keyboard) in const [(Size(1194, 834), 420.0), (Size(678, 1000), 350.0), (Size(834, 1194), 350.0)]) {
        await openDish(tester, size, 'Hooker');
        final note = find.byKey(const Key('note'));
        await tester.ensureVisible(note);
        await tester.pumpAndSettle();
        await tester.showKeyboard(note);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        final add = tester.getRect(find.byKey(const Key('add')));
        expect(add.bottom, lessThanOrEqualTo(size.height - keyboard));
        expect(tester.getRect(find.descendant(of: note, matching: find.byType(EditableText))).bottom, lessThan(add.top));
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('on a phone too: the sheet stands on the keyboard, and goes back down after it', (tester) async {
      final note = find.byKey(const Key('note')), add = find.byKey(const Key('add'));
      for (final (size, keyboard) in const [
        (Size(375, 812), 336.0),
        (Size(320, 568), 253.0),
        (Size(375, 1194), 400.0), // Slide Over
        (Size(507, 480), 260.0),
      ]) {
        for (final name in ['Hooker', 'DBL Bacon Cheese Burger']) {
          final why = '$name at $size';
          await openDish(tester, size, name);
          tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
          await tester.pumpAndSettle();
          final before = tester.getRect(add);
          await tester.ensureVisible(find.byKey(const Key('note'), skipOffstage: false));
          await tester.pumpAndSettle();
          await tester.showKeyboard(note);
          for (final share in const [.2, .5, .8, 1.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: keyboard * share);
            tester.view.padding = FakeViewPadding(top: 47, bottom: (34 - keyboard * share).clamp(0, 34));
            await tester.pump(const Duration(milliseconds: 60));
          }
          await tester.enterText(note, 'No onions, sauce on the side');
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: why);
          final button = tester.getRect(add), words = tester.getRect(find.descendant(of: note, matching: find.byType(EditableText)));
          expect(button.bottom, lessThanOrEqualTo(size.height - keyboard), reason: why);
          expect(words.bottom, lessThan(button.top), reason: why);
          expect(words.top, greaterThan(47), reason: why);
          expect(note.hitTestable(), findsOneWidget, reason: why);
          expect(add.hitTestable(), findsOneWidget, reason: why);

          tester.view.viewInsets = FakeViewPadding.zero;
          tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
          await tester.pumpAndSettle();
          expect(tester.getRect(add), before, reason: why);
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('another restaurant\'s basket: the question is no wider than its words need', (tester) async {
      final box = await openDish(tester, const Size(1376, 1032), 'DBL Bacon Cheese Burger');
      final other = Restaurant.fromMenu('other-venue', openMenu(), base: Uri.parse(config.apiBase));
      box.read(basketProvider.notifier).add(other, BasketLine(dish: other.dishes.first, qty: 1));
      await tester.tap(find.byKey(const Key('add')));
      await tester.pumpAndSettle();
      final question = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Material)).first;
      expect(tester.getSize(question).width, lessThanOrEqualTo(560));
      // Escape answers the question, and only the question
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(DishSheet), findsOneWidget);
      await tester.tap(find.byKey(const Key('add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New basket'));
      await tester.pumpAndSettle();
      expect(box.read(basketProvider).slug, 'pontardawe-rfc');
      expect(find.byType(DishSheet), findsNothing);
    });
  });

  group('nothing runs over its edges', () {
    for (final text in const [1.0, 1.6]) {
      for (final height in const [400.0, 620.0, 1000.0]) {
        testWidgets('text $text, ${height.toInt()} high', (tester) async {
          Future<void> sweep(String what) async {
            for (final w in widths) {
              for (final keyboard in const [0.0, 280.0]) {
                tester.view.physicalSize = Size(w, height);
                tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
                await tester.pump();
                await tester.pump(const Duration(milliseconds: 300));
                expect(tester.takeException(), isNull, reason: '$what at $w x $height, keyboard $keyboard');
              }
            }
            tester.view.viewInsets = FakeViewPadding.zero;
          }

          final box = await open(tester, Size(1194, height), text: text, home: const Pane());
          await tester.pumpAndSettle();
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          fill(box);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          fill(await open(tester, Size(1194, height), text: text, home: const BasketPage()));
          await sweep('basket');

          await tester.pumpWidget(const SizedBox());
          fill(await open(tester, Size(1194, height), text: text, home: const Opener(_toCheckout)));
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('place')));
          await sweep('checkout');

          for (final d in ['Hooker', 'Chicken Curry', 'DBL Bacon Cheese Burger']) {
            await tester.pumpWidget(const SizedBox());
            await openDish(tester, Size(1194, height), d, text: text);
            if (d == 'Chicken Curry') await tester.tap(find.byKey(const Key('add')));
            await sweep(d);
          }
        });
      }
    }
  });
}

void _toCheckout(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CheckoutPage()));
