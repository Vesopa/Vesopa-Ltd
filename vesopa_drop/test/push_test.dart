import 'dart:async';
import 'dart:convert';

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
import 'package:vesopa_drop/data/push.dart';
import 'package:vesopa_drop/main.dart';
import 'package:vesopa_drop/ui/order_page.dart';
import 'package:vesopa_drop/ui/rail.dart';

import 'support.dart';

final _aa = 'aa' * 32;
final _bb = 'bb' * 32;
final _card1 = 'c1' * 40;
final _card2 = 'c2' * 40;

const _one = '11111111aaaa4111811111111111aaaa';
const _two = '22222222bbbb4222822222222222bbbb';

/// The native half, as ios/Runner/PushBridge.swift and Android's PushBridge.kt
/// answer it.
class FakePhone {
  FakePhone({this.permission = 'granted', this.token});

  static const channel = MethodChannel('vesopa_drop/push');

  /// Null: this build has no native half.
  String? permission;
  bool live = true;
  String kind = 'apns';
  String? token;

  /// What the person answers when the system asks.
  bool saysYes = true;
  bool showsCards = true;

  /// Orders whose card the person closed.
  final closed = <String>{};
  String? launchedFrom;

  /// Methods that fail with an error from the system.
  final broken = <String>{};

  /// Holds a method's answer back until completed.
  final held = <String, Completer<void>>{};

  final calls = <({String method, Object? args})>[];

  List<String> get names => [for (final c in calls) c.method];
  List<Map<Object?, Object?>> get cards => [
    for (final c in calls)
      if (c.method == 'live') c.args! as Map<Object?, Object?>,
  ];

  TestDefaultBinaryMessenger get _messenger => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void plugIn() {
    _messenger.setMockMethodCallHandler(channel, _answer);
    addTearDown(() => _messenger.setMockMethodCallHandler(channel, null));
  }

  Future<Object?> _answer(MethodCall call) async {
    if (permission == null) throw MissingPluginException();
    calls.add((method: call.method, args: call.arguments));
    final asIs = permission;
    await held[call.method]?.future;
    if (broken.contains(call.method)) throw PlatformException(code: 'broken');
    switch (call.method) {
      case 'status':
        return {'permission': asIs, 'live': live};
      case 'ask':
        permission = saysYes ? 'granted' : 'denied';
        return saysYes;
      case 'token':
        return permission == 'granted' && token != null ? {'kind': kind, 'token': token} : null;
      case 'opened':
        final o = launchedFrom;
        launchedFrom = null;
        return o;
      case 'live':
        return showsCards && !closed.contains((call.arguments as Map)['order']);
      case 'settings' || 'live.stop' || 'forget':
        return null;
    }
    throw MissingPluginException();
  }

  /// Native -> Dart.
  Future<void> says(String method, Object? args) async {
    await _messenger.handlePlatformMessage(channel.name, const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)), (_) {});
  }
}

/// vesopa_server/src/drop_push.js, as the contract has it: a row per order and
/// device, nothing kept for a finished order.
class FakePush {
  final seen = Seen();

  /// (order, token) -> the card's token.
  final rows = <(String, String), String?>{};
  final finished = <String>{};

  /// Where an order is by now, when that is further than the app last saw it.
  final at = <String, String>{};

  /// What to answer next instead: a status, or 0 for no internet.
  final failures = <String, List<int>>{};
  final held = <String, Completer<void>>{};

  /// Orders the tracker answers for.
  final tracked = <String, Map<String, dynamic>>{};

  Iterable<Map<String, dynamic>> to(String what) => seen.bodiesTo('/api/public/drop/push/$what');

  late final client = MockClient((req) async {
    http.Response ok(Object j, [int status = 200]) =>
        http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8'});
    final path = req.url.path;
    if (path.startsWith('/api/public/drop/push/')) {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      seen.requests.add((method: req.method, path: path, headers: req.headers, body: body));
      final what = path.split('/').last;
      await held[what]?.future;
      final fail = failures[what] ?? const [];
      if (fail.isNotEmpty) {
        final status = fail.removeAt(0);
        if (status == 0) throw http.ClientException('offline');
        return ok({'error': 'Not now.'}, status);
      }
      final order = body['order'] as String?;
      final token = body['token'] as String;
      switch (what) {
        case 'watch':
          if (finished.contains(order)) return ok({'ok': true, 'key': 'delivered', 'finished': true});
          rows.putIfAbsent((order!, token), () => null);
          return ok({'ok': true, 'key': at[order] ?? 'placed', 'finished': false});
        case 'live':
          if (!rows.containsKey((order, token))) return ok({'error': 'That order is not being followed.'}, 404);
          rows[(order!, token)] = body['live_token'] as String?;
          return ok({'ok': true});
        case 'off':
          rows.removeWhere((k, _) => k.$2 == token && (order == null || k.$1 == order));
          return ok({'ok': true});
      }
    }
    if (path.startsWith('/api/public/dinein/order/')) {
      final o = tracked[path.split('/').last];
      return o == null ? ok({'error': 'No such order.'}, 404) : ok(o);
    }
    return serving(openMenu()).send(http.Request(req.method, req.url)).then(http.Response.fromStream);
  });
}

Map<String, dynamic> orderJson(
  String status, {
  String id = _one,
  String? delivery,
  String? driver,
  String? note,
  String? venue = 'Scrum V Café & Bistro',
  Map<String, String> times = const {},
  String? outAt,
}) => {
  'public_id': id,
  'number': 1042,
  'status': status,
  'status_note': note,
  'total_minor': 2395,
  ...times,
  'lines': const [],
  'venue': venue == null ? null : {'slug': 'pontardawe-rfc', 'name': venue},
  if (delivery != null) 'delivery': {'state': delivery, 'driver': driver, 'out_at': outAt},
};

TrackedOrder order(
  String status, {
  String id = _one,
  String? delivery,
  String? driver,
  String? note,
  String? venue = 'Scrum V Café & Bistro',
  Map<String, String> times = const {},
  String? outAt,
}) => TrackedOrder.fromJson(
  orderJson(status, id: id, delivery: delivery, driver: driver, note: note, venue: venue, times: times, outAt: outAt),
);

/// Lets everything already on its way arrive.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late FakePhone phone;
  late FakePush server;
  late ProviderContainer app;

  /// The app started on [p], without its screens.
  Future<PushNotifier> start(FakePhone p, [FakePush? s]) async {
    phone = p..plugIn();
    server = s ?? FakePush();
    app = ProviderContainer.test(
      overrides: [
        configProvider.overrideWithValue(config),
        apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: server.client)),
      ],
    );
    await app.read(pushProvider.future);
    await settle();
    return app.read(pushProvider.notifier);
  }

  PushState now() => app.read(pushProvider).value!;

  /// An order placed from this phone.
  Future<void> placed(String id, {Duration ago = Duration.zero}) async {
    await app.read(myOrdersProvider.future); // the Orders tab has read them since launch
    await app
        .read(myOrdersProvider.notifier)
        .add(
          MyOrder(
            publicId: id,
            slug: 'pontardawe-rfc',
            restaurant: 'Scrum V Café & Bistro',
            placedAt: DateTime.now().subtract(ago),
            totalPence: 2395,
            delivery: true,
          ),
        );
  }

  group('the stages, row by row', () {
    const v = 'Scrum V Café & Bistro';
    void row(String name, TrackedOrder o, (String key, String headline, String detail, int stage, int stages, String state) want) =>
        test(name, () => expect((o.stageKey, o.headline, o.detail, o.stage, o.stages, o.liveState), want));

    row('paying, collection', order('awaiting_payment'), (
      'paying',
      'Waiting for payment',
      '$v gets your order once you have paid.',
      0,
      4,
      'active',
    ));
    row('paying, delivery', order('awaiting_payment', delivery: 'waiting'), (
      'paying',
      'Waiting for payment',
      '$v gets your order once you have paid.',
      0,
      5,
      'active',
    ));
    row('placed, collection', order('placed'), ('placed', 'Sent to the restaurant', 'Waiting for $v to accept it.', 1, 4, 'active'));
    row('placed, delivery', order('placed', delivery: 'waiting'), (
      'placed',
      'Sent to the restaurant',
      'Waiting for $v to accept it.',
      1,
      5,
      'active',
    ));
    row('accepted, collection', order('accepted'), ('accepted', 'Being prepared', '$v is making your order.', 2, 4, 'active'));
    row('accepted, delivery with a driver named', order('accepted', delivery: 'assigned', driver: 'Sam'), (
      'accepted',
      'Being prepared',
      '$v is making your order.',
      2,
      5,
      'active',
    ));
    row('ready, collection', order('ready'), ('ready', 'Ready to collect', 'Order 1042 is ready at $v.', 3, 4, 'active'));
    row('ready, delivery', order('ready', delivery: 'waiting'), (
      'packed',
      'Ready, waiting for the driver',
      'Order 1042 is packed at $v.',
      3,
      5,
      'active',
    ));
    row('served before the driver leaves', order('served', delivery: 'assigned', driver: 'Sam'), (
      'packed',
      'Ready, waiting for the driver',
      'Order 1042 is packed at $v.',
      3,
      5,
      'active',
    ));
    row('out, driver named', order('ready', delivery: 'out', driver: 'Sam'), (
      'out',
      'On its way to you',
      'Sam is bringing your order.',
      4,
      5,
      'active',
    ));
    row('out, nobody named, whatever the kitchen says', order('accepted', delivery: 'out'), (
      'out',
      'On its way to you',
      'Your driver is on the way.',
      4,
      5,
      'active',
    ));
    row('delivered', order('served', delivery: 'delivered', driver: 'Sam'), (
      'delivered',
      'Delivered. Enjoy!',
      'Thank you for ordering from $v.',
      5,
      5,
      'done',
    ));
    row('collected', order('served'), ('served', 'Collected. Enjoy!', 'Thank you for ordering from $v.', 4, 4, 'done'));
    row('the driver could not deliver', order('served', delivery: 'failed', driver: 'Sam'), (
      'failed',
      'The driver could not deliver',
      'Please call $v about order 1042.',
      4,
      5,
      'problem',
    ));
    row('rejected, with the restaurant\'s note', order('rejected', note: 'Sorry, we have run out of chips.'), (
      'rejected',
      'The restaurant could not take this order',
      'Sorry, we have run out of chips.',
      1,
      4,
      'stopped',
    ));
    row('rejected, no note', order('rejected', delivery: 'waiting'), (
      'rejected',
      'The restaurant could not take this order',
      'Please call $v if you need help.',
      1,
      5,
      'stopped',
    ));
    row('cancelled, with a note', order('cancelled', note: 'As you asked.'), (
      'cancelled',
      'Order cancelled',
      'As you asked.',
      1,
      4,
      'stopped',
    ));
    row('cancelled after a refund wins over the driver', order('cancelled', delivery: 'failed', outAt: '2026-12-24T18:30:00Z'), (
      'cancelled',
      'Order cancelled',
      'Please call $v if you need help.',
      4,
      5,
      'stopped',
    ));

    test('a stopped order keeps the last step its own times tell of', () {
      const a = {'accepted_at': '2026-12-24T18:00:00Z'};
      expect(order('cancelled', times: a).stage, 2);
      expect(order('cancelled', times: {...a, 'ready_at': '2026-12-24T18:20:00Z'}).stage, 3);
    });

    test('a restaurant with no name still makes a sentence', () {
      expect(order('awaiting_payment', venue: null).detail, 'The restaurant gets your order once you have paid.');
      expect(order('placed', venue: null).detail, 'Waiting for the restaurant to accept it.');
      expect(order('accepted', venue: null).detail, 'The restaurant is making your order.');
      expect(order('rejected', venue: null).detail, 'Please call the restaurant if you need help.');
    });

    test('a note of several lines is one line, as the server sends it', () {
      expect(order('rejected', note: ' Sorry.\r\nNo bread. ').detail, 'Sorry. No bread.');
    });

    test('only what is over is finished', () {
      expect([
        for (final o in [order('served', delivery: 'failed'), order('served', delivery: 'waiting'), order('ready')]) o.finished,
      ], everyElement(isFalse));
      expect([
        for (final o in [order('served'), order('served', delivery: 'delivered'), order('rejected'), order('cancelled')]) o.finished,
      ], everyElement(isTrue));
    });
  });

  group('what this phone allows', () {
    for (final (said, means) in [
      ('ask', PushPermission.ask),
      ('granted', PushPermission.granted),
      ('denied', PushPermission.denied),
      ('unsupported', PushPermission.unsupported),
      ('something new', PushPermission.unsupported),
    ]) {
      test('"$said"', () async {
        await start(FakePhone(permission: said, token: _aa));
        expect(now().permission, means);
        expect(now().live, isTrue);
        expect(now().on, isTrue);
        expect(now().working, said == 'granted');
      });
    }

    test('no native half: nothing works, nothing crashes, nothing is sent', () async {
      final push = await start(FakePhone(permission: null, token: _aa));
      expect(now().supported, isFalse);
      await push.follow(order('placed'));
      expect(await push.turnOn(), isFalse);
      await push.openSettings();
      await push.refresh();
      await push.turnOff();
      await settle();
      expect(now().on, isFalse);
      expect(server.seen.requests, isEmpty);
    });

    test('a system error on any call is only a missing answer', () async {
      for (final method in ['status', 'ask', 'token', 'settings', 'live', 'live.stop', 'forget']) {
        SharedPreferences.setMockInitialValues({});
        final p = FakePhone(permission: 'ask', token: _aa)..broken.add(method);
        final push = await start(p);
        await push.follow(order('placed'));
        expect(await push.turnOn(), method != 'status' && method != 'ask', reason: method);
        await settle();
        await push.follow(order('accepted'));
        await push.openSettings();
        await push.refresh();
        await push.turnOff();
        await settle();
        expect(now().on, isFalse, reason: method);
        expect(server.rows, isEmpty, reason: method);
      }
    });
  });

  group('following an order', () {
    test('is told to the server once, and moves the card only when something changed', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed', delivery: 'waiting'));
      expect(server.to('watch'), [
        {'kind': 'apns', 'token': _aa, 'order': _one},
      ]);
      expect(phone.cards, [
        {
          'order': _one,
          'number': 1042,
          'restaurant': 'Scrum V Café & Bistro',
          'delivery': true,
          'key': 'placed',
          'headline': 'Sent to the restaurant',
          'detail': 'Waiting for Scrum V Café & Bistro to accept it.',
          'stage': 1,
          'stages': 5,
          'state': 'active',
        },
      ]);
      await push.follow(order('placed', delivery: 'waiting'));
      await push.follow(order('placed', delivery: 'waiting'));
      expect(phone.cards, hasLength(1));
      await push.follow(order('ready', delivery: 'out'));
      await push.follow(order('ready', delivery: 'out', driver: 'Sam')); // the same stage, another sentence
      expect(
        [for (final c in phone.cards) c['detail']],
        ['Waiting for Scrum V Café & Bistro to accept it.', 'Your driver is on the way.', 'Sam is bringing your order.'],
      );
      expect(server.to('watch'), hasLength(1));
      expect(phone.names.where((n) => n == 'ask'), isEmpty);
    });

    test('several looks at once still register it once, and move the card in order', () async {
      final push = await start(FakePhone(token: _aa));
      await Future.wait([
        push.follow(order('placed')),
        push.follow(order('placed')),
        push.follow(order('accepted')),
        push.follow(order('ready')),
      ]);
      expect(server.to('watch'), hasLength(1));
      expect([for (final c in phone.cards) c['key']], ['placed', 'accepted', 'ready']);
    });

    test('Android\'s kind goes along', () async {
      final push = await start(
        FakePhone(token: 'fcm-token:1')
          ..kind = 'fcm'
          ..live = false,
      );
      await push.follow(order('placed'));
      expect(server.to('watch').single, {'kind': 'fcm', 'token': 'fcm-token:1', 'order': _one});
      expect(phone.cards, hasLength(1)); // the native half decides what `live` is there
    });

    for (final (what, status) in [
      ('no internet', 0),
      ('a server error', 500),
      ('too many calls', 429),
      ('not found', 404),
      ('refused', 400),
    ]) {
      test('$what when registering: tried again on the next look, then no more', () async {
        final push = await start(FakePhone(token: _aa));
        server.failures['watch'] = [status];
        await push.follow(order('placed'));
        expect(server.rows, isEmpty);
        expect(phone.cards, isEmpty); // nobody could move it once the app is closed
        await push.follow(order('placed'));
        expect(server.rows.keys, [(_one, _aa)]);
        expect(phone.cards, hasLength(1));
        await push.follow(order('placed'));
        expect(server.to('watch'), hasLength(2));
      });
    }

    test('a server that keeps refusing is asked less and less often', () async {
      final push = await start(FakePhone(token: _aa));
      server.failures['watch'] = List.filled(5, 503, growable: true);
      final asked = <int>[];
      for (var look = 1; look <= 40; look++) {
        final before = server.to('watch').length;
        await push.follow(order('placed'));
        if (server.to('watch').length > before) asked.add(look);
      }
      expect(asked, [1, 2, 4, 8, 16, 32]); // the sixth got through
      expect(server.rows.keys, [(_one, _aa)]);
    });

    test('a card that is there moves while the server cannot be told', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      server.rows.clear();
      await phone.says('live.token', {'order': _one, 'token': _card1}); // 404: not watched after all
      await settle();
      server.failures['watch'] = [503];
      await push.follow(order('accepted'));
      expect([for (final c in phone.cards) c['key']], ['placed', 'accepted']);
    });

    test('the system is slow to say what the token is: the card waits, and a newer token wins', () async {
      final push = await start(FakePhone(token: _aa));
      phone.held['token'] = Completer();
      final looking = push.follow(order('placed'));
      await settle();
      expect(phone.cards, isEmpty);
      unawaited(phone.says('token', {'kind': 'apns', 'token': _bb})); // the newer one wins
      phone.held['token']!.complete();
      await looking;
      await settle();
      expect(server.rows.keys, [(_one, _bb)]);
      expect(phone.cards, hasLength(1));
    });

    test('collected while it was still being registered: no card starts after its end', () async {
      final push = await start(FakePhone(token: _aa));
      server.held['watch'] = Completer();
      final looking = push.follow(order('ready'));
      await settle();
      await push.follow(order('served'));
      server.held['watch']!.complete();
      await looking;
      expect([for (final c in phone.cards) c['key']], ['served']);
    });

    test('accepted while it was being registered: the open page looks again, once', () async {
      final push = await start(FakePhone(token: _aa));
      final again = <String>[];
      app.listen(pushArrivalsProvider, (_, next) => again.add(next.value ?? ''));
      server.at[_one] = 'accepted';
      await push.follow(order('placed'));
      await settle();
      expect(again, [_one]);
      await push.follow(order('accepted'));
      await push.follow(order('ready'));
      await settle();
      expect(again, [_one]);
      expect([for (final c in phone.cards) c['key']], ['placed', 'accepted', 'ready']);
      // Finished by then, and still at the same step.
      server.finished.add(_two);
      await push.follow(order('ready', id: _two));
      await push.follow(order('placed', id: 'c' * 32));
      await settle();
      expect(again, [_one, _two]);
    });

    test('an order registered when the app started is not looked at twice', () async {
      final push = await start(FakePhone(token: _aa));
      await placed(_one);
      await push.turnOn();
      await settle();
      expect(server.to('watch'), hasLength(1));
      final again = <String>[];
      app.listen(pushArrivalsProvider, (_, next) => again.add(next.value ?? ''));
      await push.follow(order('accepted'));
      await settle();
      expect(again, isEmpty);
    });

    test('no token yet: the next look asks for it again', () async {
      final push = await start(FakePhone());
      await push.follow(order('placed'));
      expect(server.seen.requests, isEmpty);
      phone.token = _aa;
      await push.follow(order('placed'));
      expect(server.rows.keys, [(_one, _aa)]);
    });

    test('a restaurant the tracker has no name for goes by the name the order was placed with', () async {
      final push = await start(FakePhone(token: _aa));
      await placed(_one);
      await push.follow(order('accepted', venue: null));
      expect(phone.cards.single['restaurant'], 'Scrum V Café & Bistro');
      expect(phone.cards.single['detail'], 'Scrum V Café & Bistro is making your order.');
      await push.follow(order('accepted', id: _two, venue: null));
      expect(phone.cards.last['restaurant'], 'The restaurant');
      expect(phone.cards.last['detail'], 'The restaurant is making your order.');
    });

    test('a card that could not be shown is tried again', () async {
      final push = await start(FakePhone(token: _aa)..showsCards = false);
      await push.follow(order('placed'));
      phone.showsCards = true;
      phone.broken.add('live');
      await push.follow(order('placed'));
      phone.broken.clear();
      await push.follow(order('placed'));
      await push.follow(order('placed'));
      expect(phone.cards, hasLength(3));
    });

    test('finished: the card ends, and it is never registered or shown again', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('ready'));
      await push.follow(order('served'));
      await push.follow(order('served'));
      expect([for (final c in phone.cards) (c['key'], c['state'])], [('ready', 'active'), ('served', 'done')]);
      expect(server.to('watch'), hasLength(1));
    });

    test('an order that was finished all along is not registered', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('served', delivery: 'delivered'));
      await push.follow(order('rejected', id: _two));
      expect(server.seen.requests, isEmpty);
      expect([for (final c in phone.cards) c['state']], ['done', 'stopped']);
    });

    test('the server says it is finished before the app sees it: no second registration, and the card still ends', () async {
      final push = await start(FakePhone(token: _aa));
      server.finished.add(_one);
      await push.follow(order('ready', delivery: 'out'));
      await push.follow(order('ready', delivery: 'out'));
      expect(server.to('watch'), hasLength(1));
      await push.follow(order('served', delivery: 'delivered'));
      expect(phone.cards.last['state'], 'done');
      expect(server.to('watch'), hasLength(1));
    });

    test('cancelled: the bar goes by the order\'s times when it got further unseen', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      await push.follow(order('cancelled', times: {'accepted_at': '2026-12-24T18:00:00Z', 'ready_at': '2026-12-24T18:20:00Z'}));
      expect(phone.cards.last['stage'], 3);
    });

    test('cancelled: the bar stays at the last step the person saw', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('awaiting_payment'));
      await push.follow(order('cancelled'));
      await push.follow(order('ready', id: _two));
      await push.follow(order('cancelled', id: _two));
      expect([for (final c in phone.cards) (c['key'], c['stage'])], [('paying', 0), ('cancelled', 0), ('ready', 3), ('cancelled', 3)]);
    });

    test('an old order nobody closed is left alone', () async {
      final push = await start(FakePhone(token: _aa));
      final old = DateTime.now().toUtc().subtract(const Duration(hours: 13)).toIso8601String();
      final new_ = DateTime.now().toUtc().subtract(const Duration(hours: 1)).toIso8601String();
      await push.follow(order('ready', times: {'placed_at': old}));
      expect(phone.cards, isEmpty);
      expect(server.seen.requests, isEmpty);
      await push.follow(order('ready', id: _two, times: {'placed_at': new_}));
      expect(phone.cards, hasLength(1));
      expect(server.rows.keys, [(_two, _aa)]);
    });
  });

  group('the card\'s own token', () {
    test('goes to the server once the order is watched, and again when it changes', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      expect(server.rows, {(_one, _aa): _card1});
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await push.follow(order('placed'));
      expect(server.to('live'), hasLength(1));
      await phone.says('live.token', {'order': _one, 'token': _card2});
      await settle();
      expect(server.rows, {(_one, _aa): _card2});
    });

    test('from a card left from before the app was closed waits for the order to be watched', () async {
      final push = await start(FakePhone(token: _aa));
      server.held['watch'] = Completer();
      final looking = push.follow(order('placed'));
      await settle();
      unawaited(phone.says('live.token', {'order': _one, 'token': _card1}));
      await settle();
      expect(server.to('watch'), hasLength(1));
      expect(server.to('live'), isEmpty);
      server.held['watch']!.complete();
      await looking;
      expect(server.rows, {(_one, _aa): _card1});
      expect(server.to('watch'), hasLength(1));
    });

    test('is answered only once the server has it: iOS keeps the app awake until then', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      server.held['live'] = Completer();
      var answered = false;
      final said = phone.says('live.token', {'order': _one, 'token': _card1}).then((_) => answered = true);
      await settle();
      expect((server.to('live').length, answered), (1, false));
      server.held['live']!.complete();
      await said;
      expect(server.rows, {(_one, _aa): _card1});
    });

    test('that comes when registering failed has it tried again, and is sent after it', () async {
      final push = await start(FakePhone(token: _aa));
      server.failures['watch'] = [0];
      await push.follow(order('placed'));
      expect(server.rows, isEmpty);
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      expect(server.rows, {(_one, _aa): _card1});
      expect([for (final r in server.seen.requests) r.path.split('/').last], ['watch', 'watch', 'live']);
    });

    test('that did not get through is sent on the next look', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      server.failures['live'] = [0];
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      expect(server.rows, {(_one, _aa): null});
      await push.follow(order('placed'));
      expect(server.rows, {(_one, _aa): _card1});
    });

    test('the server had forgotten the order: watched again, then told', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      server.rows.clear();
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      expect(server.rows, isEmpty);
      await push.follow(order('placed'));
      expect(server.rows, {(_one, _aa): _card1});
    });

    test('closed by the person: the server is told, and the native half keeps it closed', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      phone.closed.add(_one);
      await phone.says('live.token', {'order': _one, 'token': null});
      await settle();
      expect(server.to('live').last, {'token': _aa, 'order': _one, 'live_token': null});
      expect(server.rows, {(_one, _aa): null}); // ordinary notifications still come
      await push.follow(order('accepted'));
      await push.follow(order('served'));
      await push.follow(order('served'));
      expect([for (final c in phone.cards) c['key']], ['placed', 'accepted', 'served']);
      expect(server.to('watch'), hasLength(1));
    });

    test('a card iOS ended for its age: the next look puts a new one there', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      await phone.says('live.token', {'order': _one, 'token': null});
      await settle();
      await push.follow(order('placed'));
      expect(phone.cards, hasLength(2));
    });

    test('nonsense from the native half is ignored', () async {
      await start(FakePhone(token: _aa));
      for (final (m, a) in <(String, Object?)>[
        ('live.token', null),
        ('live.token', {'order': 7, 'token': 'x'}),
        ('token', {'kind': 'apns'}),
        ('token', {'kind': 'apns', 'token': ''}),
        ('token', 'x'),
        ('arrived', null),
        ('open', 12),
        ('something.new', null),
      ]) {
        await phone.says(m, a);
      }
      await settle();
      expect(server.seen.requests, isEmpty);
    });
  });

  group('without permission', () {
    for (final permission in ['ask', 'denied']) {
      test('"$permission": no card that would stand still, and nothing asked or sent', () async {
        final push = await start(FakePhone(permission: permission, token: _aa));
        await push.follow(order('placed'));
        await push.follow(order('accepted'));
        expect(phone.cards, isEmpty);
        await push.follow(order('served')); // one from before, if there is any, ends
        await settle();
        expect([for (final c in phone.cards) c['key']], ['served']);
        expect(phone.names, isNot(contains('ask')));
        expect(phone.names, isNot(contains('token')));
        expect(server.seen.requests, isEmpty);
      });
    }

    test('then allowed: the order is watched, and has its card', () async {
      final push = await start(FakePhone(permission: 'ask', token: _aa));
      await push.follow(order('placed'));
      expect(await push.turnOn(), isTrue);
      await push.follow(order('placed')); // as its page does at once
      expect(now().working, isTrue);
      expect(phone.names, ['status', 'status', 'ask', 'status', 'token', 'live']);
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      expect(server.rows, {(_one, _aa): _card1});
    });

    test('taken away while a card is there: it still moves', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      phone.permission = 'denied';
      await push.refresh();
      await push.follow(order('accepted'));
      expect([for (final c in phone.cards) c['key']], ['placed', 'accepted']);
    });
  });

  group('the app starts again', () {
    /// Placed on this phone, and kept.
    void kept(Iterable<String> ids, {Duration ago = Duration.zero}) => SharedPreferences.setMockInitialValues({
      'drop_push_token': _aa,
      'drop_orders': jsonEncode([
        for (final id in ids)
          MyOrder(
            publicId: id,
            slug: 'pontardawe-rfc',
            restaurant: 'Scrum V Café & Bistro',
            placedAt: DateTime.now().subtract(ago),
            totalPence: 2395,
            delivery: false,
          ).toJson(),
      ]),
    });

    test('an order it could not register before is registered, with no page open', () async {
      kept([_one, _two]);
      final s = FakePush()..finished.add(_two);
      await start(FakePhone(token: _aa), s);
      expect(server.rows.keys, [(_one, _aa)]);
      expect(phone.cards, isEmpty); // nothing has been read of the order yet
    });

    test('the token changed while it was closed: the order moves to the new one', () async {
      kept([_one]);
      final s = FakePush()..rows[(_one, _aa)] = null;
      await start(FakePhone(token: _bb), s);
      await settle();
      expect(server.rows.keys, [(_one, _bb)]);
    });

    test('old orders, no permission, or switched off: nothing is sent', () async {
      kept([_one], ago: const Duration(hours: 13));
      await start(FakePhone(token: _aa));
      expect(server.seen.requests, isEmpty);
      kept([_one]);
      await start(FakePhone(permission: 'ask', token: _aa));
      expect(server.seen.requests, isEmpty);
      expect(phone.names, ['status']);
    });
  });

  group('the switch', () {
    test('on: watches this phone\'s unfinished orders of the last 12 hours', () async {
      final push = await start(FakePhone(permission: 'ask', token: _aa));
      const old = '33333333cccc4333833333333333cccc';
      await placed(old, ago: const Duration(hours: 13));
      await placed(_one, ago: const Duration(hours: 11));
      await placed(_two);
      server.finished.add(_two);
      expect(await push.turnOn(), isTrue);
      await settle();
      expect({for (final b in server.to('watch')) b['order']}, {_one, _two});
      expect(server.rows.keys, [(_one, _aa)]);
      await push.follow(order('placed'));
      expect(server.to('watch'), hasLength(2));
    });

    test('on, already allowed: the system is not asked again', () async {
      final push = await start(FakePhone(token: _aa));
      expect(await push.turnOn(), isTrue);
      expect(phone.names, isNot(contains('ask')));
    });

    test('the person says no: false, and only Settings can change it', () async {
      final push = await start(FakePhone(permission: 'ask', token: _aa)..saysYes = false);
      await placed(_one);
      expect(await push.turnOn(), isFalse);
      expect(now().permission, PushPermission.denied);
      expect(await push.turnOn(), isFalse);
      expect(phone.names.where((n) => n == 'ask'), hasLength(1));
      expect(server.seen.requests, isEmpty);
      await push.openSettings();
      expect(phone.names.last, 'settings');
    });

    test('allowed in Settings: seen on the way back, and the order is watched', () async {
      await start(FakePhone(permission: 'denied', token: _aa));
      await placed(_one);
      phone.permission = 'granted';
      await app.read(pushProvider.notifier).refresh();
      await settle();
      expect(now().working, isTrue);
      expect(server.rows.keys, [(_one, _aa)]);
      expect(phone.names, isNot(contains('ask')));
    });

    test('on with no internet: tried again when the app comes back to the front', () async {
      final push = await start(FakePhone(token: _aa));
      await placed(_one);
      server.failures['watch'] = [0];
      expect(await push.turnOn(), isTrue);
      await settle();
      expect(server.rows, isEmpty);
      await push.refresh();
      expect(server.rows.keys, [(_one, _aa)]);
      await push.refresh();
      expect(server.to('watch'), hasLength(2));
    });

    test('an older look cannot undo a newer answer', () async {
      final push = await start(FakePhone(permission: 'ask', token: _aa));
      final gate = phone.held['status'] = Completer();
      final looking = push.refresh();
      await settle();
      phone.held.remove('status');
      expect(await push.turnOn(), isTrue);
      gate.complete();
      await looking;
      expect(now().working, isTrue);
    });

    test('off: the server forgets this phone, the cards go, and it is remembered', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      await push.follow(order('ready', id: _two));
      expect(server.rows, hasLength(2));
      phone.calls.clear();
      await push.turnOff();
      await settle();
      expect(now().on, isFalse);
      expect(server.to('off'), [
        {'token': _aa},
      ]);
      expect(server.rows, isEmpty);
      expect(phone.names, ['live.stop', 'forget']);
      // Nothing follows an order now.
      phone.calls.clear();
      await push.follow(order('accepted'));
      await phone.says('live.token', {'order': _one, 'token': null});
      await phone.says('token', {'kind': 'apns', 'token': _bb});
      await settle();
      expect(phone.calls, isEmpty);
      expect(server.rows, isEmpty);

      // The next start of the app.
      final again = await start(FakePhone(token: _aa), server);
      expect(now().on, isFalse);
      expect(now().permission, PushPermission.granted);
      await again.follow(order('accepted'));
      expect(phone.names, ['status']);
      expect(server.to('off'), hasLength(1)); // it got through the first time
    });

    test('off when no order was ever followed: the server has nothing to forget', () async {
      final push = await start(FakePhone(token: _aa));
      await push.turnOff();
      await settle();
      expect(server.seen.requests, isEmpty);
      expect(phone.names, ['status', 'live.stop', 'forget']);
    });

    test('off with no internet: off at once here, and the server told when the app next starts', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      server.failures['off'] = [0];
      await push.turnOff();
      await settle();
      expect(now().on, isFalse);
      expect(phone.names, containsAllInOrder(['live.stop', 'forget']));
      expect(server.rows, hasLength(1));

      await start(FakePhone(permission: 'denied'), server);
      expect(server.rows, isEmpty);
      await start(FakePhone(permission: 'denied'), server);
      expect(server.to('off'), hasLength(2)); // not again once it has
    });

    test('off with no internet, and the app only put away: the server told when it is back at the front', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      server.failures['off'] = [0, 0];
      await push.turnOff();
      await settle();
      expect(server.rows, hasLength(1));
      await push.refresh(); // still no internet
      await settle();
      expect(server.rows, hasLength(1));
      await push.refresh();
      await settle();
      expect(server.rows, isEmpty);
      await push.refresh();
      await settle();
      expect(server.to('off'), hasLength(3)); // not again once it has
    });

    test('off after permission was taken away: the token last used still goes', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      phone.permission = 'denied';
      await push.refresh();
      await push.turnOff();
      await settle();
      expect(server.rows, isEmpty);
    });

    test('off while the order is being registered: taken back', () async {
      final push = await start(FakePhone(token: _aa));
      server.held['watch'] = Completer();
      final looking = push.follow(order('placed'));
      await settle();
      await push.turnOff();
      server.held['watch']!.complete();
      await looking;
      expect(server.rows, isEmpty);
      expect(server.to('off'), hasLength(2)); // once before it arrived, once after
    });

    test('off and on again: followed again, card and all', () async {
      final push = await start(FakePhone(token: _aa));
      await placed(_one);
      await push.follow(order('placed'));
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      server.held['off'] = Completer();
      await push.turnOff(); // the switch does not wait for the server
      expect(await push.turnOn(), isTrue);
      await settle();
      expect(now().working, isTrue);
      expect(server.to('watch'), hasLength(1)); // not before the server has forgotten the old
      server.held['off']!.complete();
      await settle();
      expect(server.rows.keys, [(_one, _aa)]);
      phone.calls.clear();
      await push.follow(order('placed'));
      expect(phone.cards, hasLength(1));
      await phone.says('live.token', {'order': _one, 'token': _card2});
      await settle();
      expect(server.rows, {(_one, _aa): _card2});
    });
  });

  group('which orders are watched, as the screens are told', () {
    test('only what the server said yes to; an old order or one never asked about is not there', () async {
      final push = await start(FakePhone(token: _aa));
      server.failures['watch'] = [503];
      await push.follow(order('placed'));
      expect(now().orders, {_one: false});
      await push.follow(order('placed'));
      expect(now().orders, {_one: true});
      await push.follow(
        order('placed', id: _two, times: {'placed_at': DateTime.now().toUtc().subtract(const Duration(hours: 13)).toIso8601String()}),
      );
      expect(now().orders, {_one: true});
      await push.follow(order('served'));
      expect(now().orders, isEmpty);
    });

    test('no address for this phone: none; a new one: each again as the server is told', () async {
      final push = await start(FakePhone());
      await push.follow(order('placed'));
      expect(now().orders, {_one: false});
      phone.token = _aa;
      await push.follow(order('placed'));
      expect(now().orders, {_one: true});
      server.held['watch'] = Completer();
      phone.token = _bb;
      unawaited(phone.says('token', {'kind': 'apns', 'token': _bb}));
      await settle();
      server.held['watch']!.complete();
      await settle();
      expect(now().orders, {_one: true});
    });

    test('the server forgot it: not any more; switched off: nothing', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      server.rows.clear();
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      expect(now().orders, {_one: false});
      await push.follow(order('placed'));
      await settle();
      expect(now().orders, {_one: true});
      await push.turnOff();
      expect(now().orders, isEmpty);
    });
  });

  group('the system replaces the token', () {
    test('every order is watched with the new one, card and all, and the old one goes', () async {
      final push = await start(FakePhone(token: _aa));
      await placed(_two); // placed here, its page not opened since
      await push.follow(order('placed'));
      await phone.says('live.token', {'order': _one, 'token': _card1});
      await settle();
      phone.token = _bb;
      await phone.says('token', {'kind': 'apns', 'token': _bb});
      await settle();
      expect(server.rows, {(_one, _bb): _card1, (_two, _bb): null});
      expect(server.to('off').single, {'token': _aa});
      await phone.says('token', {'kind': 'apns', 'token': _bb}); // the same again
      await settle();
      await push.follow(order('placed'));
      expect(server.to('watch'), hasLength(3));
    });

    test('while the order is being registered with the old one', () async {
      final push = await start(FakePhone(token: _aa));
      server.held['watch'] = Completer();
      final looking = push.follow(order('placed'));
      await settle();
      unawaited(phone.says('token', {'kind': 'apns', 'token': _bb}));
      server.held['watch']!.complete();
      await looking;
      await settle();
      expect(server.rows.keys, [(_one, _bb)]);
    });

    test('while the app was closed: the old one goes with the next look', () async {
      final push = await start(FakePhone(token: _aa));
      await push.follow(order('placed'));
      final again = await start(FakePhone(token: _bb), server);
      await again.follow(order('placed'));
      await settle();
      expect(server.rows.keys, [(_one, _bb)]);
    });

    test('nothing happens without permission', () async {
      await start(FakePhone(permission: 'denied'));
      await placed(_one);
      await phone.says('token', {'kind': 'apns', 'token': _bb});
      await settle();
      expect(server.seen.requests, isEmpty);
    });
  });

  test('a notification while the app is open reaches its page, twice for two', () async {
    await start(FakePhone(token: _aa));
    final heard = <String>[];
    app.listen(pushArrivalsProvider, (_, next) {
      if (next.value case final id? when id.isNotEmpty) heard.add(id);
    });
    for (final id in [_one, _one, _two, _one]) {
      await phone.says('arrived', id);
      await settle();
    }
    expect(heard, [_one, _one, _two, _one]);
  });

  group('in the app', () {
    Future<void> open(WidgetTester tester, FakePhone p) async {
      phone = p..plugIn();
      server = FakePush()
        ..tracked[_one] = orderJson('accepted')
        ..tracked[_two] = orderJson('ready', id: _two);
      tallPhone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            configProvider.overrideWithValue(config),
            apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: server.client)),
          ],
          child: const VesopaDropApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tapped(WidgetTester tester, String id) async {
      await phone.says('open', id);
      await tester.pumpAndSettle();
    }

    /// Every open page of an order, the ones underneath too.
    List<String> pages(WidgetTester tester) => [
      for (final p in tester.widgetList<OrderPage>(find.byType(OrderPage, skipOffstage: false))) p.publicId,
    ];

    testWidgets('nothing is asked at launch, and nothing sent', (tester) async {
      await open(tester, FakePhone(permission: 'ask', token: _aa));
      await tester.pump(const Duration(minutes: 1));
      expect(phone.names.toSet(), {'status', 'opened'});
      expect(phone.names.where((n) => n == 'opened'), hasLength(1));
      expect(server.seen.requests, isEmpty);
      expect(pages(tester), isEmpty);
    });

    testWidgets('back at the front, it looks at what the system allows again', (tester) async {
      await open(tester, FakePhone(permission: 'denied', token: _aa));
      final at = tester.element(find.byType(VesopaDropApp));
      final container = ProviderScope.containerOf(at);
      phone.permission = 'granted';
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
      await tester.pumpAndSettle();
      expect(container.read(pushProvider).value!.working, isTrue);
      expect(phone.names, isNot(contains('ask')));
    });

    testWidgets('launched from a notification: that order opens over the home page', (tester) async {
      await open(tester, FakePhone(token: _aa)..launchedFrom = _one);
      expect(pages(tester), [_one]);
      expect(find.text('Being prepared'), findsOneWidget);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Scrum V Café & Bistro'), findsWidgets);
      expect(pages(tester), isEmpty);
    });

    testWidgets('a tap opens the order, and the same one never twice', (tester) async {
      await open(tester, FakePhone(token: _aa));
      await tapped(tester, _one);
      expect(pages(tester), [_one]);
      await tapped(tester, _one);
      expect(pages(tester), [_one]);
      await tapped(tester, _two);
      expect(pages(tester), [_one, _two]);
      expect(find.text('Ready to collect'), findsWidgets);
      await tapped(tester, _one); // underneath: to the front
      expect(pages(tester), [_two, _one]);
      expect(find.text('Being prepared'), findsOneWidget);
    });

    testWidgets('on an iPad, an order already showing beside the list is not opened again', (tester) async {
      SharedPreferences.setMockInitialValues({
        'drop_orders': jsonEncode([
          MyOrder(
            publicId: _one,
            slug: 'pontardawe-rfc',
            restaurant: 'Scrum V Café & Bistro',
            placedAt: DateTime.now(),
            totalPence: 2395,
            delivery: false,
          ).toJson(),
        ]),
      });
      await open(tester, FakePhone(token: _aa));
      tester.view.physicalSize = const Size(1194, 834);
      final container = ProviderScope.containerOf(tester.element(find.byType(VesopaDropApp)));
      Future<void> show(int tab) async {
        container.read(shellTabProvider.notifier).show(tab);
        await tester.pumpAndSettle();
      }

      await show(2);
      expect(pages(tester), [_one]);
      await tapped(tester, _one);
      expect(pages(tester), [_one]);

      Future<void> opensOver() async {
        await tapped(tester, _one);
        expect(pages(tester), [_one, _one]); // the pane's, hidden, and the page over it
        expect(find.byType(OrderPage), findsOneWidget);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
      }

      // Kept but hidden behind another tab, or in Split View with no room for it.
      await show(0);
      await opensOver();
      await show(2);
      tester.view.physicalSize = const Size(507, 834);
      await tester.pumpAndSettle();
      await opensOver();
    });

    testWidgets('only an order\'s own id opens anything', (tester) async {
      await open(tester, FakePhone(token: _aa)..launchedFrom = '../account');
      for (final bad in ['', 'short', '$_one/..', 'https://example.com/aaaaaaaa', 'a' * 65, '$_one\n']) {
        await tapped(tester, bad);
      }
      expect(pages(tester), isEmpty);
    });

    testWidgets('a phone without the native half opens as ever', (tester) async {
      await open(tester, FakePhone(permission: null));
      expect(tester.takeException(), isNull);
      expect(find.text('Scrum V Café & Bistro'), findsWidgets);
    });
  });
}
