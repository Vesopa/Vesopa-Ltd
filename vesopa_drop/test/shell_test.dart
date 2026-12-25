import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/core/api.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/data/local.dart';
import 'package:vesopa_drop/data/orders.dart';
import 'package:vesopa_drop/main.dart';
import 'package:vesopa_drop/ui/account_tab.dart';
import 'package:vesopa_drop/ui/adaptive.dart';
import 'package:vesopa_drop/ui/home_page.dart';
import 'package:vesopa_drop/ui/order_page.dart';
import 'package:vesopa_drop/ui/orders_tab.dart';
import 'package:vesopa_drop/ui/rail.dart';
import 'package:vesopa_drop/ui/restaurant_page.dart';

import 'support.dart';

/// Vesopa with three orders of this device's (their ids start "mine") and two
/// from another phone on the account.
class FakeOrders {
  final looks = <String>[];

  http.Client client() {
    final rest = fakeServer(seen: Seen());
    return MockClient((req) async {
      http.Response ok(Object j) => http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      final path = req.url.path;
      if (path == '/api/public/drop/me') {
        return ok({
          'account': {'email': 'rhys@example.co.uk', 'name': 'Rhys Evans', 'phone': '07700 900123'},
        });
      }
      if (path == '/api/public/drop/orders') {
        return ok({
          'orders': [
            for (final (id, status, age, total) in [
              ('mine-new', 'served', const Duration(hours: 1), 995),
              ('mine-old', 'served', const Duration(days: 9), 1450),
              ('other-live', 'accepted', const Duration(hours: 2), 2395),
              ('other-done', 'served', const Duration(days: 4), 1810),
            ])
              {
                'public_id': id,
                'status': status,
                'total_minor': total,
                'placed_at': DateTime.now().toUtc().subtract(age).toIso8601String(),
                'venue_name': 'Scrum V Café & Bistro',
              },
          ],
        });
      }
      const track = '/api/public/dinein/order/';
      if (path.startsWith(track)) {
        final id = path.substring(track.length);
        looks.add(id);
        return ok({
          'public_id': id,
          'number': numberOf(id),
          'status': id == 'other-live' ? 'accepted' : 'served',
          'total_minor': 995,
          'placed_at': '2026-12-20T12:00:00Z',
          'lines': [
            for (var i = 0; i < 12; i++) {'name': 'Dish $i', 'qty': 1, 'unit_price_minor': 500},
          ],
          'venue': {'slug': 'pontardawe-rfc', 'name': 'Scrum V Café & Bistro'},
        });
      }
      if (path.startsWith('/api/public/drop/')) return ok({'addresses': <Object>[]});
      final copy = http.Request(req.method, req.url)
        ..headers.addAll(req.headers)
        ..bodyBytes = req.bodyBytes;
      return rest.send(copy).then(http.Response.fromStream);
    });
  }

  static int numberOf(String id) =>
      const {'mine-new': 1001, 'mine-mid': 1002, 'mine-old': 1003, 'other-live': 2001, 'other-done': 2002}[id] ?? 9;
}

MyOrder mine(String id, Duration age) => MyOrder(
  publicId: id,
  slug: 'pontardawe-rfc',
  restaurant: 'Scrum V Café & Bistro',
  placedAt: DateTime.now().subtract(age),
  totalPence: 995,
  delivery: id == 'mine-mid',
);

void window(WidgetTester tester, double w, double h, {double text = 1}) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = text;
}

Future<void> resize(WidgetTester tester, double w, double h, {double text = 1}) async {
  window(tester, w, h, text: text);
  await tester.pumpAndSettle();
}

Future<FakeOrders> start(
  WidgetTester tester,
  double w,
  double h, {
  bool orders = true,
  bool account = false,
  double text = 1,
  String tab = 'Home',
}) async {
  final f = FakeOrders();
  SharedPreferences.setMockInitialValues({
    if (orders)
      'drop_orders': jsonEncode([
        for (final o in [
          mine('mine-new', const Duration(hours: 1)),
          mine('mine-mid', const Duration(days: 2)),
          mine('mine-old', const Duration(days: 9)),
        ])
          o.toJson(),
      ]),
    if (account) 'drop_token': 'tok-1',
  });
  window(tester, w, h, text: text);
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        configProvider.overrideWithValue(config),
        apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: f.client())),
        shellTabProvider.overrideWith(() => _StartAt(dropTabs.indexWhere((t) => t.label == tab))),
      ],
      child: const VesopaDropApp(),
    ),
  );
  await tester.pumpAndSettle();
  return f;
}

Future<void> goTo(WidgetTester tester, String tab) async {
  await tester.tap(find.bySemanticsLabel(tab));
  await tester.pumpAndSettle();
}

Finder row(String id) => find.byKey(Key('order-$id'));
final back = find.byKey(const Key('back-to-orders'));
final list = find.textContaining('Orders placed on this').hitTestable();

/// The one order showing inside the tab, if any.
String? inPane(WidgetTester tester) {
  final f = find.byType(OrderPage).hitTestable();
  if (f.evaluate().isEmpty) return null;
  final page = tester.widget<OrderPage>(f);
  expect(page.embedded, isTrue);
  return page.publicId;
}

ScrollPosition scroll(WidgetTester tester, Type page) =>
    tester.state<ScrollableState>(find.descendant(of: find.byType(page), matching: find.byType(Scrollable)).first).position;

void main() {
  group('the frame', () {
    testWidgets('a phone-sized window has the tab bar, a wider one the rail', (tester) async {
      await start(tester, 599, 900);
      expect(find.byType(DropRail), findsNothing);
      expect(find.byType(BackdropFilter), findsOneWidget);

      await resize(tester, 600, 900);
      expect(find.byType(DropRail), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.getTopLeft(find.byType(HomePage)).dx, 96);
      expect(tester.getSize(find.byType(IndexedStack)).height, 900);

      await goTo(tester, 'Account');
      expect(find.byType(AccountTab).hitTestable(), findsOneWidget);
      await resize(tester, 375, 812);
      expect(find.byType(AccountTab).hitTestable(), findsOneWidget);
    });

    testWidgets('resizing keeps what was typed and where Home was scrolled to', (tester) async {
      await start(tester, 390, 640);
      await tester.enterText(find.byKey(const Key('search')), 'burger');
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -90));
      await tester.pumpAndSettle();
      final home = tester.state(find.byType(HomePage));
      final at = scroll(tester, HomePage).pixels;
      expect(at, greaterThan(20));

      for (final (w, h) in [(700.0, 500.0), (1194.0, 500.0), (320.0, 640.0), (834.0, 500.0), (390.0, 640.0)]) {
        await resize(tester, w, h);
        expect(tester.takeException(), isNull, reason: '$w x $h');
        expect(tester.state(find.byType(HomePage)), same(home), reason: '$w x $h');
        expect(scroll(tester, HomePage).pixels, moreOrLessEquals(at), reason: '$w x $h');
        final box = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('search'), skipOffstage: false),
            matching: find.byType(EditableText, skipOffstage: false),
          ),
        );
        expect(box.controller.text, 'burger', reason: '$w x $h');
      }
    });

    testWidgets('resizing keeps the tab, and every page', (tester) async {
      await start(tester, 1194, 834);
      await goTo(tester, 'Account');
      List<Element> pages() =>
          tester.elementList(find.descendant(of: find.byType(IndexedStack), matching: find.byType(ExcludeFocus))).toList();
      final before = pages().length;
      final tab = tester.state(find.byType(OrdersTab, skipOffstage: false));
      await resize(tester, 375, 834);
      expect(find.text('One account.\nEvery restaurant.').hitTestable(), findsOneWidget);
      expect(tester.state(find.byType(OrdersTab, skipOffstage: false)), same(tab));
      await resize(tester, 1194, 834);
      expect(find.text('One account.\nEvery restaurant.').hitTestable(), findsOneWidget);
      expect(tester.state(find.byType(OrdersTab, skipOffstage: false)), same(tab));
      expect(pages().length, before);
    });
  });

  group('the Search tab', () {
    final field = find.descendant(of: find.byKey(const Key('search')), matching: find.byType(EditableText));
    FocusNode focus(WidgetTester tester) => tester.widget<EditableText>(field).focusNode;
    bool lit(WidgetTester tester, String tab) =>
        tester.getSemantics(find.bySemanticsLabel(tab)).flagsCollection.isSelected == Tristate.isTrue;

    for (final (w, h) in const [(390.0, 640.0), (834.0, 600.0), (1194.0, 600.0)]) {
      testWidgets('is Home from the top with its search box ready to type in, $w wide', (tester) async {
        await start(tester, w, h);
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(scroll(tester, HomePage).pixels, greaterThan(100));
        await goTo(tester, 'Account');
        await goTo(tester, 'Search');
        expect(find.byType(HomePage).hitTestable(), findsOneWidget);
        expect(scroll(tester, HomePage).pixels, 0);
        expect((focus(tester).hasFocus, tester.testTextInput.isVisible), (true, true));
        expect((lit(tester, 'Search'), lit(tester, 'Home')), (true, false));
        await tester.enterText(field, 'burger');
        await tester.pumpAndSettle();
        expect(find.text('DBL Bacon Cheese Burger', skipOffstage: false), findsWidgets);

        // Put away, and chosen again.
        focus(tester).unfocus();
        await tester.pumpAndSettle();
        await goTo(tester, 'Search');
        expect((focus(tester).hasFocus, tester.testTextInput.isVisible), (true, true));
        // As Android's back does it: the box stays chosen.
        tester.testTextInput.hide();
        await goTo(tester, 'Search');
        expect((focus(tester).hasFocus, tester.testTextInput.isVisible), (true, true));

        // Home is Home: the words stay, the keyboard goes.
        await goTo(tester, 'Home');
        expect((focus(tester).hasFocus, tester.testTextInput.isVisible), (false, false));
        expect(tester.widget<EditableText>(field).controller.text, 'burger');
        expect((lit(tester, 'Search'), lit(tester, 'Home')), (false, true));
      });
    }

    testWidgets('from a restaurant beside the rail it goes there too', (tester) async {
      await start(tester, 1194, 834);
      await tester.tap(find.text('Scrum V Café & Bistro').first);
      await tester.pumpAndSettle();
      expect(find.byType(RestaurantPage), findsOneWidget);
      await tester.tap(find.byKey(const Key('rail-Search')).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(RestaurantPage), findsNothing);
      expect((focus(tester).hasFocus, tester.testTextInput.isVisible), (true, true));
    });
  });

  testWidgets('Page Down and Page Up never fail, on any tab', (tester) async {
    for (final w in const [390.0, 1194.0]) {
      await start(tester, w, 600);
      for (final tab in ['Home', 'Search', 'Orders', 'Account']) {
        await goTo(tester, tab);
        primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        for (final key in [LogicalKeyboardKey.pageDown, LogicalKeyboardKey.pageUp]) {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$tab, $w');
        }
      }
      await tester.pumpWidget(const SizedBox());
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));

  group('orders', () {
    testWidgets('a phone: a list, and an order opens its own page', (tester) async {
      final f = await start(tester, 375, 812);
      await goTo(tester, 'Orders');
      expect(find.byType(OrderPage), findsNothing);
      expect(f.looks, isEmpty);
      expect(find.text('Orders placed on this phone.'), findsOneWidget);
      await tester.tap(row('mine-mid'));
      await tester.pumpAndSettle();
      expect(tester.widget<OrderPage>(find.byType(OrderPage)).embedded, isFalse);
      expect(list, findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(list, findsOneWidget);
    });

    testWidgets('an iPad upright: the list is centred, and an order opens its own page', (tester) async {
      await start(tester, 834, 1194);
      await goTo(tester, 'Orders');
      expect(find.byType(OrderPage), findsNothing);
      final r = tester.getRect(row('mine-new'));
      expect(r.width, lessThanOrEqualTo(640));
      expect(r.center.dx, moreOrLessEquals(96 + (834 - 96) / 2));
      await tester.tap(row('mine-new'));
      await tester.pumpAndSettle();
      expect(tester.widget<OrderPage>(find.byType(OrderPage)).embedded, isFalse);
    });

    testWidgets('nothing is fetched for the pane before the Orders tab is opened', (tester) async {
      final f = await start(tester, 1194, 834);
      expect(f.looks, isEmpty);
      await goTo(tester, 'Orders');
      expect(f.looks, ['mine-new']);
    });

    testWidgets('a wide window: the list, and the chosen order beside it', (tester) async {
      await start(tester, 1194, 834);
      await goTo(tester, 'Orders');
      expect(inPane(tester), 'mine-new', reason: 'the newest, until one is chosen');
      expect(tester.getSemantics(row('mine-new')), isSemantics(isSelected: true));
      expect(tester.getSemantics(row('mine-old')), isSemantics(isSelected: false));
      expect(tester.getRect(row('mine-new')).right, lessThan(tester.getRect(find.byType(OrderPage)).left));
      expect(tester.getRect(find.byType(OrderPage)).left, 96 + 360);

      await tester.tap(row('mine-old'));
      await tester.pumpAndSettle();
      expect(inPane(tester), 'mine-old');
      expect(tester.getSemantics(row('mine-old')), isSemantics(isSelected: true));
      expect(tester.getSemantics(row('mine-new')), isSemantics(isSelected: false));
      expect(find.byType(OrderPage), findsOneWidget);
      expect(back, findsNothing);
    });

    testWidgets('a chosen order survives a narrower window, with a way back to the list', (tester) async {
      final f = await start(tester, 1194, 500);
      await goTo(tester, 'Orders');
      await tester.tap(row('mine-old'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(OrderPage), const Offset(0, -160));
      await tester.pumpAndSettle();
      final page = tester.state(find.byType(OrderPage));
      final at = scroll(tester, OrderPage).pixels;
      expect(at, greaterThan(100));
      final looks = f.looks.length;

      for (final (w, h) in [(834.0, 500.0), (375.0, 500.0), (678.0, 500.0)]) {
        await resize(tester, w, h);
        expect(inPane(tester), 'mine-old', reason: '$w');
        expect(tester.state(find.byType(OrderPage)), same(page), reason: '$w');
        expect(scroll(tester, OrderPage).pixels, moreOrLessEquals(at), reason: '$w');
        expect(back.hitTestable(), findsOneWidget, reason: '$w');
        expect(row('mine-old').hitTestable(), findsNothing, reason: '$w');
      }

      await resize(tester, 1194, 500);
      expect(inPane(tester), 'mine-old');
      expect(tester.state(find.byType(OrderPage)), same(page));
      expect(row('mine-old').hitTestable(), findsOneWidget);
      expect(back, findsNothing);
      expect(f.looks.length, looks, reason: 'resizing does not load the order again');

      await resize(tester, 375, 812);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(inPane(tester), isNull);
      expect(row('mine-old').hitTestable(), findsOneWidget);

      await resize(tester, 1194, 834);
      expect(inPane(tester), 'mine-new', reason: 'going back cleared the choice');
    });

    testWidgets('an order nobody chose does not take over a narrower window', (tester) async {
      await start(tester, 1194, 834);
      await goTo(tester, 'Orders');
      expect(inPane(tester), 'mine-new');
      await resize(tester, 375, 812);
      expect(inPane(tester), isNull);
      expect(back, findsNothing);
      expect(row('mine-new').hitTestable(), findsOneWidget);
    });

    testWidgets('the list keeps its place while the order has the window', (tester) async {
      await start(tester, 1100, 400, account: true);
      await goTo(tester, 'Orders');
      await tester.drag(row('mine-new'), const Offset(0, -150));
      await tester.pumpAndSettle();
      final at = scroll(tester, OrdersTab).pixels;
      expect(at, greaterThan(100));
      await tester.tap(row('mine-old'));
      await tester.pumpAndSettle();
      await resize(tester, 700, 400);
      expect(back.hitTestable(), findsOneWidget);
      await resize(tester, 1100, 400);
      expect(scroll(tester, OrdersTab).pixels, moreOrLessEquals(at));
    });

    testWidgets("Android's back does what Back to orders does, and only on this tab", (tester) async {
      await start(tester, 1194, 834);
      await goTo(tester, 'Orders');
      await tester.tap(row('mine-old'));
      await resize(tester, 700, 834);
      expect(inPane(tester), 'mine-old');

      await goTo(tester, 'Home');
      final route = ModalRoute.of(tester.element(find.byType(HomePage)))!;
      expect(route.popDisposition, isNot(RoutePopDisposition.doNotPop));

      await goTo(tester, 'Orders');
      expect(route.popDisposition, RoutePopDisposition.doNotPop);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(inPane(tester), isNull);
      expect(row('mine-old').hitTestable(), findsOneWidget);
      expect(route.popDisposition, isNot(RoutePopDisposition.doNotPop));
    });

    testWidgets('orders on the account choose, show and go back the same way', (tester) async {
      await start(tester, 1366, 1024, account: true);
      await goTo(tester, 'Orders');
      expect(find.text('ON YOUR ACCOUNT'), findsOneWidget);
      expect(inPane(tester), 'other-live', reason: 'under way beats a newer one that is done');
      expect(tester.getSemantics(row('other-live')), isSemantics(isSelected: true));

      await tester.tap(row('other-done'));
      await tester.pumpAndSettle();
      expect(inPane(tester), 'other-done');
      await resize(tester, 678, 1000);
      expect(inPane(tester), 'other-done');
      await tester.tap(back);
      await tester.pumpAndSettle();
      await tester.tap(row('other-done'));
      await tester.pumpAndSettle();
      expect(tester.widget<OrderPage>(find.byType(OrderPage)).embedded, isFalse);
    });

    testWidgets('an order under way is looked at every 10 seconds while it shows, and at once when it is back', (tester) async {
      final f = await start(tester, 1366, 1024, account: true);
      Future<void> wait(int seconds) async {
        f.looks.clear();
        for (var i = 0; i < seconds; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }

      await goTo(tester, 'Orders');
      expect(inPane(tester), 'other-live');
      expect(f.looks, ['other-live']);
      await wait(20);
      expect(f.looks, ['other-live', 'other-live']);

      await goTo(tester, 'Home');
      await wait(35);
      expect(f.looks, isEmpty, reason: 'behind another tab');
      await goTo(tester, 'Orders');
      expect(f.looks, ['other-live'], reason: 'back on the screen');

      await resize(tester, 678, 1000);
      await wait(35);
      expect(f.looks, isEmpty, reason: 'no room for the pane');
      await resize(tester, 1366, 1024);
      expect(f.looks, ['other-live'], reason: 'room for it again');
      await wait(20);
      expect(f.looks, hasLength(2));

      // One that is over has nothing new to say.
      await tester.tap(row('other-done'));
      await tester.pumpAndSettle();
      await goTo(tester, 'Home');
      f.looks.clear();
      await goTo(tester, 'Orders');
      expect(inPane(tester), 'other-done');
      expect(f.looks, isEmpty);

      // On its own page, as on a phone.
      await resize(tester, 375, 812);
      await tester.tap(back);
      await tester.pumpAndSettle();
      f.looks.clear();
      await tester.tap(row('other-live'));
      await tester.pumpAndSettle();
      expect(f.looks, ['other-live']);
      await wait(20);
      expect(f.looks, ['other-live', 'other-live']);
    });

    testWidgets('a new order is the one showing, not the old one looked at before it', (tester) async {
      await start(tester, 1194, 834);
      await goTo(tester, 'Orders');
      await tester.tap(row('mine-old'));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(OrdersTab)));
      await container.read(myOrdersProvider.notifier).add(mine('brand-new', Duration.zero));
      await tester.pumpAndSettle();
      expect(inPane(tester), 'brand-new');
      await tester.tap(row('mine-old'));
      await tester.pumpAndSettle();
      expect(inPane(tester), 'mine-old');
    });

    testWidgets('no orders: one message, no wider than a form, and no pane with nothing to choose', (tester) async {
      final f = await start(tester, 1376, 1032, orders: false);
      await goTo(tester, 'Orders');
      final words = find.text('No orders yet').hitTestable();
      expect(words, findsOneWidget);
      expect(find.byType(OrderPage), findsNothing);
      expect(find.textContaining('The order you choose'), findsNothing);
      final card = tester.getRect(find.ancestor(of: words, matching: find.byType(Container)).first);
      expect(card.width, Fit.form);
      expect(card.center.dx, 96 + (1376 - 96) / 2);
      expect(f.looks, isEmpty);
    });
  });

  testWidgets('Orders fits every iPad window, with large text too', (tester) async {
    // The app's own letters: the test ones are square, and far wider.
    for (final (name, file) in [('Inter', 'Inter-Regular.otf'), ('SpaceGrotesk', 'SpaceGrotesk.ttf')]) {
      await (FontLoader(name)..addFont(Future.value(ByteData.view(File('assets/fonts/$file').readAsBytesSync().buffer)))).load();
    }
    const widths = <double>[320, 375, 438, 507, 592, 678, 744, 790, 834, 981, 1024, 1032, 1133, 1194, 1210, 1366, 1376];
    for (final text in [1.0, 1.6]) {
      for (final orders in [true, false]) {
        await start(tester, 1194, 834, orders: orders, account: orders, text: text, tab: 'Orders');
        for (final w in widths) {
          for (final h in [400.0, 1024.0]) {
            await resize(tester, w, h, text: text);
            expect(tester.takeException(), isNull, reason: '$w x $h, text $text, orders $orders');
          }
        }
        await tester.pumpWidget(const SizedBox());
      }
    }
  });
}

class _StartAt extends ShellTab {
  _StartAt(this.tab);

  final int tab;

  @override
  int build() => tab;
}
