import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_go/data/api.dart';

/// The addresses the phone calls are the server's own, as the till calls them.
///
/// Tap once asked for /till/screens and /till/modifiers, which the server does
/// not have (it mounts them under /api: vesopa_server/src/server.js,
/// tillScreenRoutes and tillModifierRoutes; vesopa_epos lib/data/screens.dart
/// and modifiers.dart). The 404 was caught and the menu loaded with no choices
/// and no screens, so nothing looked wrong. This pins every path a menu
/// refresh reads.
void main() {
  test('a menu refresh reads the paths the server serves', () async {
    final seen = <String>[];
    final api = TapApi(
      base: 'https://office.test',
      client: MockClient((req) async {
        seen.add('${req.method} ${req.url.path}');
        final body = switch (req.url.path) {
          '/till/staff' => '{"items": []}',
          '/api/till/screens' => '{"screens": []}',
          _ => req.url.path.endsWith('products') || req.url.path.endsWith('floor') ? '[]' : '{}',
        };
        return http.Response(body, 200);
      }),
    )
      ..token = 't'
      ..office = 'venue@example.com';
    await api.staff();
    await api.products();
    await api.modifiers();
    await api.screens();
    await api.floor();
    await api.tapConfig();
    expect(seen, [
      'GET /till/staff',
      'GET /till/products',
      'GET /api/till/modifiers',
      'GET /api/till/screens',
      'GET /till/floor',
      'GET /api/tap/config',
    ]);
  });

  test('a phone signs up with its mode and its switches; a mode not known yet is left out', () async {
    final seen = <(String, Object?)>[];
    final api = TapApi(
      base: 'https://office.test',
      client: MockClient((req) async {
        seen.add((req.url.path, jsonDecode(req.body)));
        return http.Response('{"ok": true}', 201);
      }),
    )..token = 't';
    await api.pushDevice('fcm-1', 'ios', version: '1.2.3', device: 'device-1', mode: 'kitchen', prefs: {'kitchen': true, 'tv': false});
    await api.pushDevice('fcm-1', 'ios', prefs: {'kitchen': false});
    expect([for (final s in seen) s.$1], everyElement('/api/push/device'));
    expect(seen.first.$2, {
      'token': 'fcm-1',
      'platform': 'ios',
      'app': 'go',
      'app_version': '1.2.3',
      'device_id': 'device-1',
      'mode': 'kitchen',
      'prefs': {'kitchen': true, 'tv': false},
    });
    expect(seen.last.$2, {'token': 'fcm-1', 'platform': 'ios', 'app': 'go', 'prefs': {'kitchen': false}});
  });

  test('every Stripe call goes to the routes the server mounts under /api', () async {
    final seen = <String>[];
    final api = TapApi(
      base: 'https://office.test',
      client: MockClient((req) async {
        seen.add('${req.method} ${req.url.path}');
        return http.Response('{"id": "x", "readers": []}', 200);
      }),
    )
      ..token = 't'
      ..office = 'venue@example.com';
    await api.stripeConfig();
    await api.stripeConnectionToken();
    await api.stripePayment(100);
    await api.stripePaymentState('pi_1');
    await api.stripeReaders();
    await api.stripeAddReader(simulated: true);
    await api.stripeReaderPayment('tmr_1', 100);
    await api.stripeReaderPaymentState('pi_1', 'tmr_1');
    await api.stripeReaderCancel('pi_1', 'tmr_1');
    await api.stripeReaderPresent('tmr_1');
    expect(seen, [
      'GET /api/till/stripe/config',
      'POST /api/till/stripe/connection-token',
      'POST /api/till/stripe/payments',
      'GET /api/till/stripe/payments/pi_1',
      'GET /api/till/stripe/readers',
      'POST /api/till/stripe/readers',
      'POST /api/till/stripe/reader-payments',
      'GET /api/till/stripe/reader-payments/pi_1',
      'POST /api/till/stripe/reader-payments/pi_1/cancel',
      'POST /api/till/stripe/readers/tmr_1/present',
    ]);
  });

  test('a Stripe refund goes to Stripe, named so a retry gives the money back once; others go where they did', () async {
    final seen = <(String, Map<String, dynamic>)>[];
    var status = 'succeeded';
    final api = TapApi(
      base: 'https://office.test',
      client: MockClient((req) async {
        seen.add((req.url.path, jsonDecode(req.body) as Map<String, dynamic>));
        return http.Response('{"id": "re_1", "status": "$status"}', 201);
      }),
    )
      ..token = 't'
      ..office = 'venue@example.com';
    const pi = 'pi_3QabcDEF12345678';
    for (var i = 0; i < 2; i++) {
      await api.refund(pi, amountMinor: 640, approvedBy: 'Meirion', reason: 'Wrong item', attempt: '0-640');
    }
    await api.refund(pi, amountMinor: 640, approvedBy: 'Meirion', reason: 'Wrong item', attempt: '640-640');
    expect(seen.map((s) => s.$1).toSet(), {'/api/till/stripe/refunds'});
    expect(seen.map((s) => s.$2['reference']), ['$pi-0-640', '$pi-0-640', '$pi-640-640']);
    expect((seen.first.$2['payment_intent'], seen.first.$2['amount_minor']), (pi, 640));
    status = 'failed';
    await expectLater(api.refund(pi, amountMinor: 1, approvedBy: 'M', reason: 'r'), throwsA(isA<TapApiError>()));
    seen.clear();
    await api.refund('3f2b8a10-1111-4222-8333-444455556666', amountMinor: 1, approvedBy: 'M', reason: 'r');
    expect(seen.single.$1, '/api/tap/payments/3f2b8a10-1111-4222-8333-444455556666/refund');
  });
}
