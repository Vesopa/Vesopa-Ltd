import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/data/basket.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/data/models.dart';
import 'package:vesopa_drop/data/orders.dart';
import 'package:vesopa_drop/ui/account_tab.dart';
import 'package:vesopa_drop/ui/adaptive.dart';
import 'package:vesopa_drop/ui/basket_page.dart';
import 'package:vesopa_drop/ui/checkout_page.dart';
import 'package:vesopa_drop/ui/dish_sheet.dart';
import 'package:vesopa_drop/ui/home_page.dart';
import 'package:vesopa_drop/ui/order_page.dart';
import 'package:vesopa_drop/ui/orders_tab.dart';
import 'package:vesopa_drop/ui/rail.dart';
import 'package:vesopa_drop/ui/restaurant_page.dart';
import 'package:vesopa_drop/ui/sign_in_sheet.dart';

import 'support.dart';

/// Every width iPadOS gives a window, and the phones.
const widths = <double>[320, 375, 438, 507, 592, 678, 744, 790, 834, 981, 1024, 1032, 1133, 1194, 1210, 1366, 1376];
const heights = <double>[480, 834, 1194];

/// What a person does to the window while something is open.
const journey = [Size(1194, 834), Size(678, 1000), Size(375, 812), Size(834, 1194), Size(1366, 1024)];

/// The app's own letters: the test ones are square, and far wider.
Future<void> loadFonts() async {
  for (final (family, files) in [
    ('Inter', ['Inter-Regular.otf', 'Inter-SemiBold.otf', 'Inter-Bold.otf', 'Inter-ExtraBold.otf']),
    ('SpaceGrotesk', ['SpaceGrotesk.ttf']),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync())));
    }
    await loader.load();
  }
}

/// support.dart's server, with a few older orders to track as well.
MockClient server(Seen seen) {
  final rest = fakeServer(
    seen: seen,
    tracked: _order('abc123', 1042, 'placed', delivery: {'state': 'waiting', 'fee_minor': 250}),
  );
  return MockClient((req) async {
    const track = '/api/public/dinein/order/older-';
    if (req.url.path.startsWith(track)) {
      final n = req.url.path.substring(track.length);
      return http.Response(
        jsonEncode(_order('older-$n', 1000 + int.parse(n), 'served')),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    final copy = http.Request(req.method, req.url)
      ..headers.addAll(req.headers)
      ..bodyBytes = req.bodyBytes;
    return rest.send(copy).then(http.Response.fromStream);
  });
}

Map<String, dynamic> _order(String id, int number, String status, {Map<String, dynamic>? delivery}) => {
  'public_id': id,
  'number': number,
  'status': status,
  'total_minor': 2645,
  'eta_minutes': 40,
  'placed_at': '2026-12-20T12:00:00Z',
  'lines': [
    {'name': 'DBL Bacon Cheese Burger with chips and onion rings', 'qty': 12, 'unit_price_minor': 995},
    for (var i = 0; i < 6; i++) {'name': 'Chicken Curry', 'qty': 1, 'unit_price_minor': 1195},
  ],
  'venue': {'slug': 'pontardawe-rfc', 'name': 'Scrum V Café & Bistro'},
  'delivery': ?delivery,
};

String savedOrders() => jsonEncode([
  for (final (id, days) in [('older-1', 2), ('older-2', 9), ('older-3', 30)])
    MyOrder(
      publicId: id,
      slug: 'pontardawe-rfc',
      restaurant: 'Scrum V Café & Bistro',
      placedAt: DateTime.now().subtract(Duration(days: days)),
      totalPence: 2645,
      delivery: id == 'older-2',
    ).toJson(),
]);

/// A device that can show notifications and has not been asked yet, so the
/// order page's offer and the Account tab's switch are there too.
void notificationsPossible(WidgetTester tester) {
  const channel = MethodChannel('vesopa_drop/push');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'status' ? {'permission': 'ask', 'live': true} : null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

void window(WidgetTester tester, Size size) {
  // The status bar and the home bar, as iPadOS gives them to every window.
  const insets = FakeViewPadding(top: 24, bottom: 20);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = insets
    ..viewPadding = insets;
}

Future<void> start(WidgetTester tester, Size size, {double text = 1, Map<String, Object> saved = const {}, Seen? seen}) async {
  notificationsPossible(tester);
  SharedPreferences.setMockInitialValues(saved);
  window(tester, size);
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(app(client: server(seen ?? Seen())));
  await tester.pumpAndSettle();
}

/// Taps [f], bringing it into view first if it is not.
Future<void> tap(WidgetTester tester, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(tester.element(f), alignment: .4);
    await tester.pumpAndSettle();
  }
  await tester.tap(f.hitTestable().first);
  await tester.pumpAndSettle();
}

ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(HomePage, skipOffstage: false)));

/// The page's own scrolling, not a text box's or a row of chips'.
ScrollPosition? pageScroll(WidgetTester tester, Type page) {
  ScrollPosition? found;
  double most = 0;
  for (final e in find.descendant(of: find.byType(page), matching: find.byType(Scrollable)).evaluate()) {
    final box = e.renderObject! as RenderBox;
    final position = (e as StatefulElement).state is ScrollableState ? ((e.state as ScrollableState).position) : null;
    if (position == null || position.axis != Axis.vertical || box.size.width * box.size.height <= most) continue;
    most = box.size.width * box.size.height;
    found = position;
  }
  return found;
}

/// Words on the screen that a person could not read: squeezed to nothing,
/// taller than the box that clips them, or off the edge of the window.
/// Whatever scrolls into view that way does not count.
List<String> unreadable(WidgetTester tester) {
  final media = tester.view;
  final safe = Rect.fromLTRB(0, media.padding.top, media.physicalSize.width, media.physicalSize.height - media.padding.bottom).inflate(.6);
  final bad = <String>[];
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    final words = p.text.toPlainText().trim();
    if (words.isEmpty || (p.text.style?.fontFamily ?? '').contains('Icons')) continue;
    if (p.size.height < p.textSize.height - .6) bad.add('"$words" is cut to ${p.size.height} of ${p.textSize.height}');
    if (p.didExceedMaxLines) {
      final all = p.getMaxIntrinsicWidth(double.infinity);
      final seen = words.length * p.size.width * (p.maxLines ?? 1) / all;
      if (seen < 6) bad.add('"$words" shows only about ${seen.toStringAsFixed(1)} letters');
    } else if (p.size.width < 2) {
      bad.add('"$words" has no width');
    }
    var across = true, down = true;
    RenderObject child = p;
    for (var up = p.parent; up != null; child = up, up = up.parent) {
      final clip = up.describeApproximatePaintClip(child);
      if (clip != null) {
        final at = MatrixUtils.transformRect(p.getTransformTo(up), Offset.zero & p.size);
        if (up is RenderAbstractViewport) {
          ((up as dynamic).axis as Axis) == Axis.vertical ? down = false : across = false;
        }
        if (across && (at.left < clip.left - .6 || at.right > clip.right + .6)) bad.add('"$words" is cut at the side by ${up.runtimeType}');
        if (down && (at.top < clip.top - .6 || at.bottom > clip.bottom + .6))
          bad.add('"$words" is cut above or below by ${up.runtimeType}');
      }
      if (!across && !down) break;
    }
    final at = MatrixUtils.transformRect(p.getTransformTo(null), Offset.zero & p.size);
    if (across && (at.left < safe.left || at.right > safe.right)) bad.add('"$words" is off the side: $at');
    if (down && (at.top < safe.top || at.bottom > safe.bottom)) bad.add('"$words" is off the top or bottom: $at');
  }
  return bad;
}

final tabBar = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_TabBar', skipOffstage: false);
final rail = find.byType(DropRail, skipOffstage: false);

/// The page at every window size, from its top and scrolled down by up to
/// [down]. Wide windows and narrow ones take turns, so every step is a big
/// change, and half of them come while the page is scrolled.
Future<List<String>> sweep(WidgetTester tester, String what, Type page, {required double text, double down = double.infinity}) async {
  final wrong = <String>[];
  var scrolled = false;
  Future<void> look(String where) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final e = tester.takeException();
    if (e != null) wrong.add('$where: ${'$e'.split('\n').first}');
    wrong.addAll([for (final u in unreadable(tester)) '$where: $u']);
  }

  for (final h in heights) {
    for (var i = 0; i < widths.length; i++) {
      final w = i.isEven ? widths[i ~/ 2] : widths[widths.length - 1 - i ~/ 2];
      final where = '$what, ${w.toInt()} x ${h.toInt()}, text $text';
      window(tester, Size(w, h));
      await look(where);
      scrolled = !scrolled;
      final scroll = pageScroll(tester, page);
      scroll?.jumpTo(scrolled ? min(down, scroll.maxScrollExtent) : 0);
      await look('$where, scrolled ${scrolled ? 'down' : 'back up'}');

      expect(find.byType(page), findsOneWidget, reason: where);
      final wide = Fit.forWidth(w).wide;
      expect(tabBar, wide ? findsNothing : findsOneWidget, reason: where);
      expect(rail, wide ? findsWidgets : findsNothing, reason: where);
      if (wide) expect(find.byType(DropRail).hitTestable(), hasRail.contains(page) ? findsOneWidget : findsNothing, reason: where);
    }
  }
  return wrong;
}

/// The pages the rail stands beside; the others cover the whole window.
const hasRail = {HomePage, AccountTab, OrdersTab, RestaurantPage};

Future<void> resize(WidgetTester tester, Size size) async {
  window(tester, size);
  await tester.pumpAndSettle();
}

/// The text box with this key, on the screen or scrolled off it.
EditableText box(WidgetTester tester, String key) =>
    tester.widget(find.descendant(of: find.byKey(Key(key), skipOffstage: false), matching: find.byType(EditableText, skipOffstage: false)));

/// Brings one of the checkout's lines into view: those far off it are not built.
Future<Finder> atCheckout(WidgetTester tester, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) {
    pageScroll(tester, CheckoutPage)!.jumpTo(0);
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byType(CheckoutPage), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(f, 80, scrollable: list);
    await Scrollable.ensureVisible(tester.element(f), alignment: .3);
    await tester.pumpAndSettle();
  }
  return f;
}

void main() {
  setUpAll(loadFonts);

  for (final text in [1.0, 1.6]) {
    testWidgets('every page fits every window, text $text', semanticsEnabled: false, (tester) async {
      final sw = Stopwatch()..start();
      await start(tester, const Size(834, 1194), text: text, saved: {'drop_orders': savedOrders()});
      final provided = container(tester);
      final wrong = <String>[];
      Future<void> check(String what, Type page, {double down = double.infinity}) async {
        await tester.pumpAndSettle();
        wrong.addAll(await sweep(tester, what, page, text: text, down: down));
        await resize(tester, const Size(834, 1194));
        debugPrint('$what ${sw.elapsedMilliseconds}');
      }

      BuildContext on(Type page) => tester.element(find.byType(page));
      void close(Type page) => Navigator.of(on(page)).pop();
      void show(String tab) => provided.read(shellTabProvider.notifier).show(dropTabs.indexWhere((t) => t.label == tab));
      final cafe = provided.read(restaurantsProvider).value!.single;
      Dish dish(String name) => cafe.dishes.firstWhere((d) => d.name == name);

      // A sheet or card leaves its page in view behind it: both are looked at.
      show('Account');
      await tester.pumpAndSettle();
      showSignIn(on(AccountTab));
      await check('sign-in over the account', SignInSheet);
      close(SignInSheet);

      // One order is chosen beside the list, so narrower windows show it alone.
      show('Orders');
      await resize(tester, const Size(1194, 834));
      await tap(tester, find.byKey(const Key('order-older-2')));
      await check('orders', OrdersTab);
      show('Home');
      await tester.pumpAndSettle();

      final basket = provided.read(basketProvider.notifier);
      final burger = dish('DBL Bacon Cheese Burger'), hooker = dish('Hooker');
      basket
        ..add(cafe, BasketLine(dish: burger, qty: 12))
        ..add(cafe, BasketLine(dish: dish('Coke Zero'), qty: 1))
        ..add(
          cafe,
          BasketLine(dish: hooker, qty: 2, options: hooker.addOns.first.options.take(4).toList(), note: 'Sauce on the side, please'),
        );
      await check('home', HomePage);
      showDish(on(HomePage), cafe, dish('Chicken Curry'));
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('add'))); // so it says what is still to choose
      await check('a dish over home', DishSheet);
      close(DishSheet);
      await tester.pumpAndSettle();

      openBasket(on(HomePage));
      await check('basket', BasketPage);
      await tap(tester, find.byKey(const Key('checkout')));
      await tap(tester, find.byKey(const Key('place'))); // so it says what is missing
      await check('checkout', CheckoutPage);
      close(CheckoutPage);
      await tester.pumpAndSettle();
      close(BasketPage);
      await tester.pumpAndSettle();

      openRestaurant(on(HomePage), 'pontardawe-rfc');
      await check('restaurant', RestaurantPage, down: 900);
      close(RestaurantPage);
      await tester.pumpAndSettle();

      Navigator.of(on(HomePage)).push(MaterialPageRoute<void>(builder: (_) => const OrderPage(publicId: 'abc123')));
      await check('order', OrderPage);

      await tester.pumpWidget(const SizedBox());
      expect(wrong.join('\n'), isEmpty);
    });
  }

  for (final (how, sizes) in [
    ('from the widest layout', journey),
    ('from a phone-sized one', [journey[2], journey[3], journey[4], journey[0], journey[1]]),
  ]) {
    testWidgets('resized with things open and typed, nothing is lost, $how', (tester) async {
      final sw = Stopwatch()..start();
      final seen = Seen();
      await start(tester, sizes.first, saved: {'drop_orders': savedOrders()}, seen: seen);

      /// The whole journey; [still] looks at what was open or typed at each size.
      Future<void> through(Future<void> Function(String at, bool wide) still) async {
        for (final size in sizes) {
          await resize(tester, size);
          final at = '${size.width.toInt()} x ${size.height.toInt()}';
          expect(tester.takeException(), isNull, reason: at);
          await still(at, Fit.forWidth(size.width).wide);
        }
        await resize(tester, sizes.first);
        debugPrint('leg ${sw.elapsedMilliseconds}');
      }

      // The search on Home.
      await tester.enterText(find.byKey(const Key('search')), 'burger');
      await tester.pumpAndSettle();
      await through((at, _) async {
        expect(box(tester, 'search').controller.text, 'burger', reason: at);
        expect(box(tester, 'search').focusNode.hasFocus, isTrue, reason: at);
      });

      // A dish with an extra, a note and a quantity.
      await tap(tester, find.text('Scrum V Café & Bistro'));
      await tap(tester, find.descendant(of: find.byType(RestaurantPage), matching: find.text('Hooker')));
      await tap(tester, find.text('Extra Black Pudding'));
      await tap(tester, find.byTooltip('More Hooker'));
      await tester.ensureVisible(find.byKey(const Key('note')));
      await tester.enterText(find.byKey(const Key('note')), 'Sauce on the side');
      await tester.pumpAndSettle();
      final add = tester.widget<Text>(find.descendant(of: find.byKey(const Key('add')), matching: find.byType(Text))).data!;
      expect(add, startsWith('Add 2 ·'));
      await through((at, _) async {
        expect(find.byType(DishSheet), findsOneWidget, reason: at);
        expect(find.text(add).hitTestable(), findsOneWidget, reason: at);
        expect(box(tester, 'note').controller.text, 'Sauce on the side', reason: at);
        expect(box(tester, 'note').focusNode.hasFocus, isTrue, reason: at);
      });
      await tap(tester, find.byKey(const Key('add')));

      // The basket: beside the menu, or its own page from the bar.
      if (find.byKey(const Key('basket-bar')).evaluate().isNotEmpty) {
        await tap(tester, find.byKey(const Key('basket-bar')));
        await through((at, _) async {
          expect(find.byType(BasketPage), findsOneWidget, reason: at);
          expect(find.text('Note: Sauce on the side').hitTestable(), findsOneWidget, reason: at);
        });
      }

      // The checkout, with a name typed and a way to pay chosen.
      await tap(tester, find.byKey(const Key('checkout')));
      await tester.enterText(find.byKey(const Key('name')), 'Rhys Evans');
      final cash = find.text('Cash to the driver');
      await tester.tap(await atCheckout(tester, cash));
      await through((at, _) async {
        expect(
          tester.getSemantics(await atCheckout(tester, cash)),
          isSemantics(hasCheckedState: true, isChecked: true, isInMutuallyExclusiveGroup: true, hasTapAction: true, isFocusable: true),
          reason: at,
        );
        await atCheckout(tester, find.byKey(const Key('name')));
        expect(box(tester, 'name').controller.text, 'Rhys Evans', reason: at);
      });
      for (final (key, words) in [('phone', '07700 900123'), ('line1', '12 Herbert Street'), ('postcode', 'sa84eg')]) {
        await tester.enterText(await atCheckout(tester, find.byKey(Key(key))), words);
      }
      await tester.pump(const Duration(milliseconds: 600));
      await tap(tester, find.byKey(const Key('place')));
      final sent = seen.bodiesTo('/api/public/dinein/venue/pontardawe-rfc/delivery/order').single;
      expect(sent['name'], 'Rhys Evans');
      expect(sent['pay'], 'cash');
      final line = (sent['lines'] as List).single as Map;
      expect(line['qty'], 2);
      expect(line['note'], 'Sauce on the side');
      expect(line['add_ons'], hasLength(1));

      // The order it became.
      await through((at, _) async => expect(find.text('Order 1042').hitTestable(), findsOneWidget, reason: at));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(box(tester, 'search').controller.text, 'burger');

      // An older order chosen in the Orders tab: beside the list, or on its own page.
      await tester.tap(find.bySemanticsLabel('Orders'));
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('order-older-2')));
      final page = tester.state(find.byType(OrderPage));
      final embedded = (page.widget as OrderPage).embedded;
      expect(embedded, Fit.forWidth(sizes.first.width) == WindowSize.expanded);
      await through((at, _) async {
        expect(find.text('Order 1002').hitTestable(), findsOneWidget, reason: at);
        expect(tester.state(find.byType(OrderPage)), same(page), reason: at);
      });
      if (!embedded) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('order-older-2')).hitTestable(), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Home'));
      await tester.pumpAndSettle();
      expect(box(tester, 'search').controller.text, 'burger');
      expect(find.byKey(const Key('basket-bar')), findsNothing);
    });
  }
}
