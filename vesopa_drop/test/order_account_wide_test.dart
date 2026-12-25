import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/app/theme.dart';
import 'package:vesopa_drop/core/api.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/data/orders.dart';
import 'package:vesopa_drop/data/push.dart';
import 'package:vesopa_drop/ui/account_tab.dart';
import 'package:vesopa_drop/ui/adaptive.dart';
import 'package:vesopa_drop/ui/order_page.dart';
import 'package:vesopa_drop/ui/sign_in_sheet.dart';

import 'account_test.dart' as a;
import 'support.dart';

const ask = PushState(permission: PushPermission.ask);
const granted = PushState(permission: PushPermission.granted);
const denied = PushState(permission: PushPermission.denied);

/// Stands in for the notifier in lib/data/push.dart: remembers what it was
/// asked, and answers as the system would.
class FakePush extends PushNotifier {
  FakePush(this.first, {this.saysYes = true, this.answer});

  final PushState first;
  final bool saysYes;

  /// When given, turnOn waits for it, as it does while the system's question is up.
  final Completer<void>? answer;

  final calls = <String>[];
  final followed = <TrackedOrder>[];

  @override
  Future<PushState> build() async => first;

  void become(PushState s) => state = AsyncData(s);

  @override
  Future<bool> turnOn() async {
    calls.add('on');
    await answer?.future;
    become(saysYes ? granted : denied);
    return saysYes;
  }

  @override
  Future<void> turnOff() async {
    calls.add('off');
    become(const PushState(permission: PushPermission.granted, on: false));
  }

  @override
  Future<void> openSettings() async => calls.add('settings');

  @override
  Future<void> refresh() async => calls.add('refresh');

  @override
  Future<void> follow(TrackedOrder order) {
    followed.add(order);
    // Never answers: the page must not wait for it.
    return Completer<void>().future;
  }
}

Map<String, dynamic> order({
  String id = 'abc123',
  int number = 1042,
  String status = 'placed',
  String? delivery,
  bool demo = false,
  int lines = 3,
  String? note,
}) => {
  'public_id': id,
  'number': number,
  'status': status,
  'status_note': note,
  'is_demo': demo,
  'total_minor': 2395,
  'eta_minutes': 40,
  'placed_at': '2026-12-20T12:00:00Z',
  'accepted_at': '2026-12-20T12:02:00Z',
  'lines': [
    for (var i = 0; i < lines; i++) {'name': 'Chicken Curry with chips and a very long name to wrap', 'qty': 2, 'unit_price_minor': 1195},
  ],
  'venue': {'slug': 'pontardawe-rfc', 'name': 'Scrum V Café & Bistro'},
  if (status == 'awaiting_payment') 'pay': {'url': '/pay/abc123'},
  if (delivery != null) 'delivery': {'state': delivery, 'driver': 'Dai', 'fee_minor': 250, 'cash_due_minor': 2395},
};

/// Answers the order's own route, and counts how often it was asked.
class Orders {
  Orders(this.answers);

  final Map<String, Map<String, dynamic>> answers;
  final asked = <String>[];

  http.Client get client => MockClient((req) async {
    final id = req.url.pathSegments.last;
    asked.add(id);
    final o = answers[id];
    return http.Response(
      jsonEncode(o ?? {'error': 'Not found'}),
      o == null ? 404 : 200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

void window(WidgetTester tester, double width, double height) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Without [push], the app's own notifier over the platform channel.
Widget host(Widget home, http.Client client, FakePush? push, {Stream<String>? arrivals, double text = 1}) => ProviderScope(
  overrides: [
    configProvider.overrideWithValue(config),
    apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: client)),
    if (push != null) ...[
      pushProvider.overrideWith(() => push),
      pushArrivalsProvider.overrideWith((ref) => arrivals ?? const Stream.empty()),
    ],
  ],
  child: MaterialApp(
    theme: dropTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
      child: child!,
    ),
    home: home,
  ),
);

const page = OrderPage(publicId: 'abc123');
final offer = find.byKey(const Key('live-offer'));
final quiet = find.byKey(const Key('live-on'));

Future<FakePush> open(
  WidgetTester tester,
  Map<String, dynamic> o, {
  FakePush? push,
  Size size = const Size(390, 1400),
  Widget home = page,
}) async {
  final p = push ?? FakePush(ask);
  window(tester, size.width, size.height);
  await tester.pumpWidget(host(home, Orders({'abc123': o}).client, p));
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return p;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('live updates on the order page', () {
    testWidgets('offered on an order still on its way, in words that fit a collection or a delivery', (tester) async {
      await open(tester, order());
      expect(offer, findsOneWidget);
      expect(find.text('Get live updates on this order'), findsOneWidget);
      expect(find.text('We will tell you when it is accepted and ready. Nothing else, ever.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      await open(tester, order(delivery: 'waiting'));
      expect(find.text('We will tell you when it is accepted, on its way and delivered. Nothing else, ever.'), findsOneWidget);
    });

    testWidgets('"Turn on" asks once, follows this order at once and leaves a quiet line', (tester) async {
      final answer = Completer<void>();
      final push = await open(tester, order(), push: FakePush(ask, answer: answer));
      expect(push.followed, hasLength(1));
      await tester.tap(find.byKey(const Key('live-turn-on')));
      await tester.pump();
      // The system's question is up: a second tap does nothing.
      await tester.tap(find.byKey(const Key('live-turn-on')), warnIfMissed: false);
      await tester.pump();
      expect(push.calls, ['on']);
      answer.complete();
      await tester.pump();
      await tester.pump();
      expect(offer, findsNothing);
      expect(quiet, findsOneWidget);
      expect(push.followed, hasLength(2));
      expect(push.followed.last.publicId, 'abc123');
    });

    testWidgets('a no to the system is a no: the card goes and nothing is claimed', (tester) async {
      final push = await open(tester, order(), push: FakePush(ask, saysYes: false));
      await tester.tap(find.byKey(const Key('live-turn-on')));
      await tester.pump();
      await tester.pump();
      expect(offer, findsNothing);
      expect(quiet, findsNothing);
      expect(push.followed, hasLength(1));
    });

    testWidgets('"Not now" puts it away for this visit, through refreshes and resizes', (tester) async {
      final push = await open(tester, order());
      await tester.tap(find.byKey(const Key('live-not-now')));
      await tester.pump();
      expect(offer, findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      window(tester, 1194, 834);
      await tester.pump();
      expect(offer, findsNothing);
      expect(push.calls, isEmpty);
    });

    for (final (why, o, state) in [
      ('a finished order', order(status: 'served'), ask),
      ('a cancelled order', order(status: 'cancelled'), ask),
      ('a test order', order(demo: true), ask),
      ('a collection that is ready: nothing is left to tell', order(status: 'ready'), ask),
      ('the switch turned off', order(), const PushState(permission: PushPermission.ask, on: false)),
      ('a system that said no', order(), denied),
      ('a device that cannot notify', order(), const PushState()),
    ]) {
      testWidgets('not offered for $why', (tester) async {
        await open(tester, o, push: FakePush(state));
        expect(find.text('Order 1042'), findsOneWidget);
        expect(offer, findsNothing);
        expect(quiet, findsNothing);
      });
    }

    testWidgets('no quiet line once the order is finished', (tester) async {
      await open(tester, order(status: 'served'), push: FakePush(granted));
      expect(quiet, findsNothing);
    });

    testWidgets('every fresh look is passed on; an arrival about this order looks again at once', (tester) async {
      final orders = Orders({'abc123': order()});
      final push = FakePush(granted);
      final arrivals = StreamController<String>.broadcast();
      addTearDown(arrivals.close);
      window(tester, 390, 1400);
      await tester.pumpWidget(host(page, orders.client, push, arrivals: arrivals.stream));
      await tester.pump(const Duration(seconds: 1));
      expect(orders.asked, hasLength(1));
      expect(push.followed.map((o) => o.headline), ['Sent to the restaurant']);

      orders.answers['abc123'] = order(status: 'accepted');
      arrivals.add('another-order');
      await tester.pump(const Duration(milliseconds: 100));
      expect(orders.asked, hasLength(1));
      arrivals.add('abc123');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(orders.asked, hasLength(2));
      expect(find.text('Being prepared'), findsOneWidget);
      expect(push.followed.last.headline, 'Being prepared');

      // And still every 10 seconds, as before.
      await tester.pump(const Duration(seconds: 10));
      expect(orders.asked, hasLength(3));
    });

    testWidgets('with the real notifier: the card turns them on, and each notification looks again at once', (tester) async {
      const channel = MethodChannel('vesopa_drop/push');
      final messenger = tester.binding.defaultBinaryMessenger;
      var permission = 'ask';
      final native = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        native.add(call.method);
        switch (call.method) {
          case 'status':
            return {'permission': permission, 'live': false};
          case 'ask':
            permission = 'granted';
            return true;
          case 'token':
            return {'kind': 'fcm', 'token': 'device-1'};
          case 'live':
            return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> arrived() async {
        await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('arrived', 'abc123')), (_) {});
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
      }

      final orders = Orders({'abc123': order()});
      window(tester, 390, 1400);
      await tester.pumpWidget(host(page, orders.client, null));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(offer, findsOneWidget);
      expect(native, isNot(contains('ask')));
      await tester.tap(find.byKey(const Key('live-turn-on')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(native, contains('ask'));
      expect(offer, findsNothing);
      expect(quiet, findsOneWidget);

      int looks() => orders.asked.where((id) => id == 'abc123').length;
      final before = looks();
      await arrived();
      expect(looks(), before + 1);
      // The same order again, as when it is accepted and then ready.
      await arrived();
      expect(looks(), before + 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  });

  group('the order page at every size', () {
    double left(WidgetTester t, Finder f) => t.getTopLeft(f).dx;
    final total = find.text('Total');
    final headline = find.text('Being prepared');

    testWidgets('one column on a phone, two on a wide window, and the same page through a resize', (tester) async {
      await open(tester, order(status: 'accepted'), size: const Size(390, 1100));
      final state = tester.state(find.byType(OrderPage));
      expect(left(tester, headline), 20);
      expect(tester.getTopLeft(total).dy, greaterThan(tester.getTopLeft(headline).dy));

      window(tester, 1194, 834);
      await tester.pump();
      expect(left(tester, total), greaterThan(tester.getTopLeft(headline).dx + 500));
      expect(tester.getTopLeft(total).dy, lessThan(tester.getTopLeft(find.text('Collected')).dy));
      expect(tester.state(find.byType(OrderPage)), same(state));

      // Upright iPad: one column again, no wider than reading width.
      window(tester, 834, 1194);
      await tester.pump();
      expect(tester.getSize(find.byKey(const Key('live-offer'))).width, Fit.form);
      expect(left(tester, headline), (834 - Fit.form) / 2);
    });

    testWidgets('in the Orders pane: no back button, one column when the pane is narrow in a wide window', (tester) async {
      await open(
        tester,
        order(status: 'accepted'),
        size: const Size(1194, 834),
        home: Navigator(
          onGenerateInitialRoutes: (_, _) => [
            MaterialPageRoute<void>(builder: (_) => const SizedBox()),
            MaterialPageRoute<void>(
              builder: (_) => const Row(
                children: [
                  SizedBox(width: 456),
                  Expanded(child: OrderPage(publicId: 'abc123', embedded: true)),
                ],
              ),
            ),
          ],
        ),
      );
      expect(find.byType(BackButton), findsNothing);
      expect(find.text('Order 1042'), findsOneWidget);
      expect(tester.getTopLeft(total).dx - left(tester, headline), lessThan(40));
    });

    testWidgets('pushed over the shell it can go back', (tester) async {
      await open(tester, order(), home: const SizedBox(), size: const Size(1194, 834));
      unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(builder: (_) => page)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BackButton), findsOneWidget);
    });

    testWidgets('another order in the same pane: the first one never shows under its name', (tester) async {
      final orders = Orders({'abc123': order(), 'def456': order(id: 'def456', number: 1043, status: 'accepted')});
      final push = FakePush(ask);
      window(tester, 390, 1400);
      await tester.pumpWidget(host(page, orders.client, push));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('live-not-now')));
      await tester.pumpWidget(host(const OrderPage(publicId: 'def456'), orders.client, push));
      expect(find.text('Order 1042'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Order 1043'), findsOneWidget);
      // "Not now" was about the other order.
      expect(offer, findsOneWidget);
    });

    for (final width in [320.0, 375.0, 507.0, 592.0, 678.0, 744.0, 834.0, 981.0, 1024.0, 1194.0, 1376.0]) {
      testWidgets('nothing overflows at $width', (tester) async {
        for (final text in [1.0, 1.6]) {
          for (final o in [
            order(status: 'ready', delivery: 'out'),
            order(status: 'awaiting_payment'),
            order(status: 'rejected', note: 'Sorry, we are closing early tonight.'),
          ]) {
            window(tester, width, 400);
            await tester.pumpWidget(host(page, Orders({'abc123': o}).client, FakePush(ask), text: text));
            await tester.pump(const Duration(seconds: 1));
            expect(find.text('Order 1042'), findsOneWidget);
            await tester.drag(find.byType(ListView), const Offset(0, -900));
            await tester.pump(const Duration(seconds: 1));
            await tester.pumpWidget(const SizedBox());
          }
        }
      });
    }
  });

  group('the Account tab', () {
    final toggle = find.byKey(const Key('notify-switch'));
    const tab = Scaffold(body: AccountTab());

    Future<FakePush> account(
      WidgetTester tester,
      FakePush push, {
      bool signedIn = false,
      Size size = const Size(390, 1400),
      double text = 1,
    }) async {
      if (signedIn) SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
      final f = a.FakeAccounts(Seen())
        ..name = 'Rhys Evans'
        ..addresses.add({'id': 7, 'label': 'Home', 'line1': '12 Herbert Street', 'postcode': 'SA8 4EG'});
      window(tester, size.width, size.height);
      await tester.pumpWidget(host(tab, f.client(), push, text: text));
      await tester.pumpAndSettle();
      return push;
    }

    for (final signedIn in [false, true]) {
      testWidgets('order notifications: one switch, ${signedIn ? 'signed in' : 'as a guest'}', (tester) async {
        final push = await account(tester, FakePush(ask), signedIn: signedIn);
        expect(find.text('Order notifications'), findsOneWidget);
        expect(find.textContaining('never adverts'), findsOneWidget);
        // Never asked yet, so nothing arrives: the switch does not claim otherwise.
        expect(tester.widget<Switch>(toggle).value, isFalse);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle).value, isTrue);
        // The whole row works too.
        await tester.tap(find.text('Order notifications'));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle).value, isFalse);
        expect(push.calls, ['on', 'off']);
      });
    }

    testWidgets('the switch moves at once and waits for the answer', (tester) async {
      final answer = Completer<void>();
      final push = await account(tester, FakePush(ask, saysYes: false, answer: answer));
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<Switch>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pump();
      expect(push.calls, ['on']);
      answer.complete();
      await tester.pumpAndSettle();
      // The answer was no: only Settings can change it now.
      expect(toggle, findsNothing);
      expect(find.byKey(const Key('notify-settings')), findsOneWidget);
    });

    testWidgets('no row where the device cannot notify', (tester) async {
      await account(tester, FakePush(const PushState()));
      expect(find.text('Order notifications'), findsNothing);
      expect(find.text('NOTIFICATIONS'), findsNothing);
    });

    testWidgets('off in Settings: says so, opens them, and looks again on the way back', (tester) async {
      final push = await account(tester, FakePush(denied));
      expect(find.textContaining('off for Vesopa Drop in this device’s settings'), findsOneWidget);
      await tester.tap(find.byKey(const Key('notify-settings')));
      expect(push.calls, ['settings']);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      expect(push.calls, ['settings', 'refresh']);
      push.become(granted);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, isTrue);
    });

    testWidgets('resizing keeps the place on the page', (tester) async {
      await account(tester, FakePush(ask), signedIn: true, size: const Size(375, 500));
      final list = tester.state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)));
      list.position.jumpTo(180);
      window(tester, 834, 500);
      await tester.pumpAndSettle();
      expect(tester.state(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable))), same(list));
      expect(list.position.pixels, 180);
    });

    testWidgets('never wider than a form, and never cut off', (tester) async {
      for (final signedIn in [false, true]) {
        for (final text in [1.0, 1.6]) {
          for (final width in [320.0, 375.0, 592.0, 600.0, 744.0, 834.0, 1194.0, 1376.0]) {
            await account(tester, FakePush(width > 700 ? ask : denied), signedIn: signedIn, size: Size(width, 2400), text: text);
            expect(
              tester.getSize(find.ancestor(of: find.text('Order notifications'), matching: find.byType(InkWell)).first).width,
              lessThanOrEqualTo(Fit.form),
            );
            await tester.pumpWidget(const SizedBox());
          }
        }
      }
    });
  });

  group('signing in', () {
    final email = find.byKey(const Key('signin-email'));
    final code = find.byKey(const Key('signin-code'));

    Future<void> openSheet(WidgetTester tester, Size size, {double text = 1}) async {
      window(tester, size.width, size.height);
      await tester.pumpWidget(
        host(const Scaffold(body: AccountTab()), a.FakeAccounts(Seen()).client(), FakePush(const PushState()), text: text),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('account-signin')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-signin')));
      await tester.pumpAndSettle();
    }

    Rect card(WidgetTester tester) => tester.getRect(
      find.ancestor(of: find.byType(SignInSheet), matching: find.byWidgetPredicate((w) => w is Material && w.color == Drop.card)).first,
    );

    testWidgets('a sheet from the bottom on a phone, a centred card in a wide window', (tester) async {
      await openSheet(tester, const Size(390, 844));
      expect(card(tester).width, 390);
      expect(card(tester).bottom, 844);
      expect(find.byKey(const Key('form-close')), findsNothing);

      window(tester, 1194, 834);
      await tester.pumpAndSettle();
      expect(card(tester).width, 480);
      expect(card(tester).center.dx, 597);
      expect(card(tester).center.dy, closeTo(417, 1));
    });

    testWidgets('what is typed, and the step, survive the window changing size', (tester) async {
      await openSheet(tester, const Size(1194, 834));
      await tester.enterText(email, 'rhys@example.co.uk');
      window(tester, 375, 812);
      await tester.pumpAndSettle();
      expect(find.text('rhys@example.co.uk'), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      await tester.tap(find.byKey(const Key('signin-go')));
      await tester.pumpAndSettle();
      await tester.enterText(code, '1234');
      window(tester, 834, 1194);
      await tester.pumpAndSettle();
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.text('1234'), findsOneWidget);
      await tester.enterText(code, '123456');
      await tester.pumpAndSettle();
      expect(find.byType(SignInSheet), findsNothing);
      expect(find.text('rhys@example.co.uk'), findsOneWidget);
    });

    testWidgets('the wide card closes by its button, by Escape and by the space around it, not by a tap on it', (tester) async {
      await openSheet(tester, const Size(1194, 834));
      await tester.tap(find.text('Sign in to Vesopa Drop'));
      await tester.pumpAndSettle();
      expect(email, findsOneWidget);
      await tester.tapAt(const Offset(60, 400));
      await tester.pumpAndSettle();
      expect(email, findsNothing);

      await tester.tap(find.byKey(const Key('account-signin')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('form-close')));
      await tester.pumpAndSettle();
      expect(email, findsNothing);

      await tester.tap(find.byKey(const Key('account-signin')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(email, findsNothing);
    });

    testWidgets('it stays clear of the keyboard', (tester) async {
      await openSheet(tester, const Size(1194, 834));
      tester.view.viewInsets = const FakeViewPadding(bottom: 400);
      await tester.pumpAndSettle();
      expect(card(tester).bottom, lessThanOrEqualTo(434));
      window(tester, 390, 844);
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      await tester.pumpAndSettle();
      expect(tester.getRect(email).bottom, lessThan(844 - 336));
    });

    testWidgets('nothing overflows, however short or narrow the window, at large text', (tester) async {
      for (final size in const [Size(320, 480), Size(375, 812), Size(600, 400), Size(834, 1194), Size(1376, 400)]) {
        await openSheet(tester, size, text: 1.6);
        await tester.enterText(email, 'rhys@example.co.uk');
        await tester.ensureVisible(find.byKey(const Key('signin-go')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('signin-go')));
        await tester.pumpAndSettle();
        expect(code, findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a new address keeps its words through a resize too', (tester) async {
      SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
      final f = a.FakeAccounts(Seen());
      window(tester, 1194, 834);
      await tester.pumpWidget(host(const Scaffold(body: AccountTab()), f.client(), FakePush(ask)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-address')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('addr-line1')), '12 Herbert Street');
      window(tester, 507, 834);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('addr-postcode')), 'SA8 4EG');
      window(tester, 1194, 834);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('form-save')));
      await tester.pumpAndSettle();
      expect(f.addresses.single['line1'], '12 Herbert Street');
      expect(f.addresses.single['postcode'], 'SA8 4EG');
    });
  });
}
