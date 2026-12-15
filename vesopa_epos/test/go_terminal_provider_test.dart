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
}
