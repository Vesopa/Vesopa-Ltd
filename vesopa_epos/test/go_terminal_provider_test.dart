import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_epos/payments/go_terminal_provider.dart';

/// The till's half of a Vesopa Go card terminal (2026-12-15) against a stubbed
/// Vesopa server: its own request id, the card on the receipt, refunds.
void main() {
  GoTerminalProvider provider(MockClient client) => GoTerminalProvider(
        apiBase: 'https://bo.example',
        token: 't',
        deviceId: 'phone',
        deviceName: 'Bar phone',
        tillName: 'Till 1',
        every: Duration.zero,
        client: client,
      );

  test('names the request itself, and puts the card from Stripe on the result', () async {
    String? sentId;
    final p = provider(MockClient((req) async {
      if (req.method == 'POST' && req.url.path == '/api/go/terminal/pay') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sentId = body['id'] as String?;
        expect(body['device_id'], 'phone');
        expect(body['amount_minor'], 450);
        return http.Response(jsonEncode({'id': sentId, 'status': 'waiting'}), 201);
      }
      if (req.url.path == '/api/go/terminal/requests/$sentId') {
        return http.Response(jsonEncode({'id': sentId, 'status': 'paid', 'payment_id': 'pi_abc'}), 200);
      }
      if (req.url.path == '/api/till/stripe/payments/pi_abc') {
        return http.Response(jsonEncode({'id': 'pi_abc', 'status': 'succeeded', 'card': {'brand': 'visa', 'last4': '4242', 'auth_code': 'A1'}}), 200);
      }
      return http.Response('{}', 404);
    }));
    final r = await p.take(450, orderId: 'bill-1');
    expect(sentId, isNotNull);
    expect(sentId!.length, greaterThanOrEqualTo(32));
    expect(r.approved, isTrue);
    expect(r.reference, 'goterm:pi_abc');
    expect(r.cardType, 'visa');
    expect(r.cardLast4, '4242');
    expect(r.authCode, 'A1');
  });

  test('a paid result stands even when the card details cannot be read', () async {
    final p = provider(MockClient((req) async {
      if (req.url.path == '/api/go/terminal/pay') return http.Response(jsonEncode({'id': 'x1', 'status': 'waiting'}), 201);
      if (req.url.path.startsWith('/api/go/terminal/requests/')) {
        return http.Response(jsonEncode({'id': 'x1', 'status': 'paid', 'payment_id': 'pi_zz'}), 200);
      }
      return http.Response('{"error":"down"}', 500);
    }));
    final r = await p.take(100);
    expect(r.approved, isTrue);
    expect(r.cardLast4, isNull);
  });

  test('a Stripe payment is refunded from the till; any other is sent to the terminal', () async {
    final calls = <String>[];
    final p = provider(MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['payment_intent'], 'pi_abc');
      expect(body['amount_minor'], 300);
      return http.Response(jsonEncode({'id': 're_1', 'status': 'succeeded', 'amount_minor': 300}), 201);
    }));
    final ok = await p.refund('goterm:pi_abc', 300);
    expect(ok.ok, isTrue);
    expect(ok.refundId, 're_1');
    expect(calls, ['POST /api/till/stripe/refunds']);

    final other = await p.refund('goterm:dojo-123', 300);
    expect(other.ok, isFalse);
    expect(calls.length, 1);
  });

  group('the local link first (2026-12-15)', () {
    GoTerminalProvider withLan(GoTerminalLanCall lan, MockClient client) => GoTerminalProvider(
          apiBase: 'https://bo.example',
          token: 't',
          deviceId: 'phone',
          deviceName: 'Bar phone',
          tillName: 'Till 1',
          every: Duration.zero,
          lanEvery: Duration.zero,
          lan: lan,
          client: client,
        );

    test('paid over the local link: the server is never asked to send it', () async {
      final cloud = <String>[];
      final lanCalls = <String>[];
      var polls = 0;
      final p = withLan((method, data, timeout) async {
        lanCalls.add(method);
        if (method == 'term.pay') return {'id': data['id'], 'status': 'started'};
        polls += 1;
        return polls < 2
            ? {'id': data['id'], 'status': 'started', 'step': 'waitingForCard'}
            : {'id': data['id'], 'status': 'paid', 'payment_id': 'pi_lan'};
      }, MockClient((req) async {
        cloud.add('${req.method} ${req.url.path}');
        return http.Response('{}', 404);
      }));
      final r = await p.take(700);
      expect(r.approved, isTrue);
      expect(r.reference, 'goterm:pi_lan');
      expect(lanCalls.first, 'term.pay');
      expect(cloud.where((c) => c.contains('/api/go/terminal/pay')), isEmpty);
    });

    test('not on the local link: the same id goes to the server', () async {
      String? lanId;
      String? cloudId;
      final p = withLan((method, data, timeout) async {
        lanId = data['id'] as String?;
        throw Exception('Not on the local link');
      }, MockClient((req) async {
        if (req.url.path == '/api/go/terminal/pay') {
          cloudId = (jsonDecode(req.body) as Map)['id'] as String?;
          return http.Response(jsonEncode({'id': cloudId, 'status': 'waiting'}), 201);
        }
        if (req.url.path.startsWith('/api/go/terminal/requests/')) {
          return http.Response(jsonEncode({'id': cloudId, 'status': 'declined', 'message': 'Declined'}), 200);
        }
        return http.Response('{}', 404);
      }));
      final r = await p.take(700);
      expect(r.approved, isFalse);
      expect(lanId, isNotNull);
      expect(cloudId, lanId);
    });

    test('the terminal saying no over the local link is final: nothing goes to the server', () async {
      var cloud = 0;
      final p = withLan((method, data, timeout) async => {'error': 'Taking a payment on the terminal.', 'busy': true},
          MockClient((req) async {
        cloud += 1;
        return http.Response('{}', 404);
      }));
      final r = await p.take(700);
      expect(r.approved, isFalse);
      expect(r.acquirerStatus, 'NOT_SENT');
      expect(cloud, 0);
    });

    test('the local link drops halfway: followed through the server to the verdict', () async {
      var lanPolls = 0;
      final p = withLan((method, data, timeout) async {
        if (method == 'term.pay') return {'id': data['id'], 'status': 'started'};
        lanPolls += 1;
        throw Exception('gone');
      }, MockClient((req) async {
        if (req.url.path.startsWith('/api/go/terminal/requests/')) {
          return http.Response(jsonEncode({'id': 'x', 'status': 'paid', 'payment_id': 'pi_cloud'}), 200);
        }
        return http.Response('{}', 404);
      }));
      final r = await p.take(700);
      expect(lanPolls, 3);
      expect(r.approved, isTrue);
      expect(r.reference, 'goterm:pi_cloud');
    });
  });
}
