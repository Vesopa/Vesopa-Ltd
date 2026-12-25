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
PushState watched(bool told) => PushState(permission: PushPermission.granted, orders: {'abc123': told});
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
  Orders(this.answers, {this.watch = 404});

  final Map<String, Map<String, dynamic>> answers;

  /// What the server says when asked to follow an order for this device.
  final int watch;
  final asked = <String>[];

  /// The next look waits for this before it is answered, with what was true
  /// when it was asked.
  Completer<void>? held;

  http.Client get client => MockClient((req) async {
    final id = req.url.pathSegments.last;
    asked.add(id);
    if (id == 'watch') return http.Response(watch == 200 ? '{"ok":true,"key":"placed","finished":false}' : '{"error":"No"}', watch);
    final o = answers[id];
    final wait = held;
    held = null;
    await wait?.future;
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
final notYet = find.byKey(const Key('live-not-yet'));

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
    testWidgets('offered on an order still on its way, naming only what is still to come', (tester) async {
      for (final (o, news) in [
        (order(status: 'awaiting_payment'), 'accepted and ready'),
        (order(), 'accepted and ready'),
        (order(status: 'accepted'), 'ready'),
        (order(delivery: 'waiting'), 'accepted, on its way and delivered'),
        (order(status: 'accepted', delivery: 'assigned'), 'on its way and delivered'),
        (order(status: 'ready', delivery: 'waiting'), 'on its way and delivered'),
        (order(status: 'ready', delivery: 'out'), 'delivered'),
        (order(status: 'ready', delivery: 'failed'), 'on its way and delivered'),
      ]) {
        await open(tester, o);
        expect(offer, findsOneWidget);
        expect(find.text('Get live updates on this order'), findsOneWidget);
        expect(find.text('We will tell you when it is $news, or if something goes wrong. Never adverts.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('"Turn on" asks once and follows this order at once; the line waits for what the server says', (tester) async {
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
      expect(quiet, findsNothing);
      expect(notYet, findsNothing);
      expect(push.followed, hasLength(2));
      expect(push.followed.last.publicId, 'abc123');
      for (final told in [false, true, false]) {
        push.become(watched(told));
        await tester.pump();
        await tester.pump();
        expect(quiet, told ? findsOneWidget : findsNothing);
        expect(notYet, told ? findsNothing : findsOneWidget);
      }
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
      await open(tester, order(status: 'served'), push: FakePush(watched(true)));
      expect(quiet, findsNothing);
    });

    testWidgets('an older answer that comes in last does not put the order back a step', (tester) async {
      final orders = Orders({'abc123': order(status: 'accepted', delivery: 'waiting')});
      final push = FakePush(granted);
      final arrivals = StreamController<String>.broadcast();
      addTearDown(arrivals.close);
      window(tester, 390, 1400);
      await tester.pumpWidget(host(page, orders.client, push, arrivals: arrivals.stream));
      await tester.pump(const Duration(seconds: 1));
      final slow = orders.held = Completer<void>();
      await tester.pump(const Duration(seconds: 10));
      expect(orders.asked, hasLength(2));
      orders.answers['abc123'] = order(status: 'ready', delivery: 'out');
      arrivals.add('abc123');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.text('On its way to you'), findsOneWidget);
      slow.complete();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.text('On its way to you'), findsOneWidget);
      expect(push.followed.map((o) => o.stageKey), ['accepted', 'out']);
    });

    testWidgets('back from another app it looks at once', (tester) async {
      final orders = Orders({'abc123': order(status: 'accepted')});
      window(tester, 390, 1400);
      await tester.pumpWidget(host(page, orders.client, FakePush(granted)));
      await tester.pump(const Duration(seconds: 1));
      orders.answers['abc123'] = order(status: 'ready');
      for (final s in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(orders.asked, hasLength(2));
      expect(find.text('Ready to collect'), findsWidgets);
    });

    testWidgets('closed while the payment page is still opening: nothing is looked at, nothing fails', (tester) async {
      final orders = Orders({'abc123': order(status: 'awaiting_payment')});
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final opening = Completer<Object?>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) => opening.future);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      window(tester, 390, 1400);
      await tester.pumpWidget(host(const OrderPage(publicId: 'abc123', openPay: '/pay/abc123'), orders.client, FakePush(ask)));
      await tester.pump(const Duration(seconds: 1));
      final looks = orders.asked.length;
      await tester.pumpWidget(host(const SizedBox(), orders.client, FakePush(ask)));
      opening.complete(true);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(orders.asked, hasLength(looks));
    });

    for (final (id, status, delivery) in [('a collection', 'awaiting_payment', null), ('a delivery', 'awaiting_payment', 'waiting')]) {
      testWidgets('$id already waiting for its card payment can still be paid', (tester) async {
        await open(tester, order(status: status, delivery: delivery));
        expect(find.text('Waiting for payment'), findsOneWidget);
        expect(find.descendant(of: find.byKey(const Key('pay')), matching: find.text('Pay £23.95')), findsOneWidget);
      });
    }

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

    /// The app's own notifier, on a device that answers as told.
    List<String> device(WidgetTester tester, {required String permission, String? token = 'device-1'}) {
      const channel = MethodChannel('vesopa_drop/push');
      final messenger = tester.binding.defaultBinaryMessenger;
      final native = <String>[];
      var now = permission;
      messenger.setMockMethodCallHandler(channel, (call) async {
        native.add(call.method);
        switch (call.method) {
          case 'status':
            return {'permission': now, 'live': false};
          case 'ask':
            now = 'granted';
            return true;
          case 'token':
            return token == null ? null : {'kind': 'fcm', 'token': token};
          case 'live':
            return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      return native;
    }

    for (final (how, watch, token, age, says) in [
      ('the server follows it', 200, 'device-1', const Duration(minutes: 5), 'on'),
      ('the server cannot send notifications', 503, 'device-1', const Duration(minutes: 5), 'not yet'),
      ('the server does not know how yet', 404, 'device-1', const Duration(minutes: 5), 'not yet'),
      ('the phone has no address', 200, null, const Duration(minutes: 5), 'not yet'),
      ('it is an old order nobody closed', 200, 'device-1', const Duration(hours: 13), null),
    ]) {
      testWidgets('allowed, and $how: the page says ${says == null ? 'nothing' : 'live updates are $says'}', (tester) async {
        final native = device(tester, permission: 'granted', token: token);
        final o = order()..['placed_at'] = DateTime.now().toUtc().subtract(age).toIso8601String();
        window(tester, 390, 1400);
        await tester.pumpWidget(host(page, Orders({'abc123': o}, watch: watch).client, null));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 10));
          await tester.pump();
          expect(quiet, says == 'on' ? findsOneWidget : findsNothing);
          expect(notYet, says == 'not yet' ? findsOneWidget : findsNothing);
        }
        expect(native.contains('live'), says == 'on');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('with the real notifier: the card turns them on, and each notification looks again at once', (tester) async {
      final native = device(tester, permission: 'ask');
      const channel = MethodChannel('vesopa_drop/push');
      final messenger = tester.binding.defaultBinaryMessenger;
      Future<void> arrived() async {
        await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('arrived', 'abc123')), (_) {});
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
      }

      final orders = Orders({'abc123': order()..['placed_at'] = DateTime.now().toUtc().toIso8601String()}, watch: 200);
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

    testWidgets('the question before an account is deleted is a box in the middle, not a strip across the window', (tester) async {
      for (final (size, width) in const [(Size(1194, 834), 480.0), (Size(834, 1194), 480.0), (Size(390, 844), 390.0 - 80)]) {
        await account(tester, FakePush(ask), signedIn: true, size: size);
        await tester.scrollUntilVisible(find.byKey(const Key('delete-account')), 200, scrollable: find.byType(Scrollable).first);
        await tester.tap(find.byKey(const Key('delete-account')));
        await tester.pumpAndSettle();
        final box = tester.getRect(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Material)).first);
        expect(box.width, lessThanOrEqualTo(width), reason: '$size');
        expect(box.center.dx, size.width / 2);
        await tester.pumpWidget(const SizedBox());
      }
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

    testWidgets('an order opened from a notification while the code is checked stays, and the sign-in under it goes', (tester) async {
      var checking = Completer<void>();
      final server = a.FakeAccounts(Seen()).client();
      final slow = MockClient((req) async {
        final copy = http.Request(req.method, req.url)
          ..headers.addAll(req.headers)
          ..bodyBytes = req.bodyBytes;
        if (req.url.path.endsWith('/otp/verify')) await checking.future;
        if (req.url.path.endsWith('/order/abc123')) return http.Response(jsonEncode(order()), 200);
        return server.send(copy).then(http.Response.fromStream);
      });
      for (final size in const [Size(1194, 834), Size(390, 844)]) {
        checking = Completer();
        window(tester, size.width, size.height);
        await tester.pumpWidget(host(const Scaffold(body: AccountTab()), slow, FakePush(const PushState())));
        await tester.pumpAndSettle();
        bool? signedIn;
        unawaited(showSignIn(tester.element(find.byType(AccountTab))).then((yes) => signedIn = yes));
        await tester.pumpAndSettle();
        await tester.enterText(email, 'rhys@example.co.uk');
        await tester.tap(find.byKey(const Key('signin-go')));
        await tester.pumpAndSettle();
        await tester.enterText(code, '123456');
        await tester.pump();
        unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(builder: (_) => page)));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(SignInSheet, skipOffstage: false), findsOneWidget);
        checking.complete();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(OrderPage), findsOneWidget, reason: '$size');
        expect(find.byType(SignInSheet, skipOffstage: false), findsNothing, reason: '$size');
        expect(signedIn, isTrue, reason: '$size');
        await tester.pumpWidget(const SizedBox());
        SharedPreferences.setMockInitialValues({});
      }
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
