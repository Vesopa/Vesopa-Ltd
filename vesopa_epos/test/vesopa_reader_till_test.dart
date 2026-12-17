// Vesopa Reader on the till (2026-12-17): the hardware's TEST payments, and
// the server's answer about this till's reader.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_epos/payments/payment_provider.dart';
import 'package:vesopa_epos/payments/vesopa_reader_till.dart';

void main() {
  test('the server\'s answer: paired Go, readers awake, active', () {
    final s = VesopaReaderState.fromJson({
      'allowed': true,
      'active': true,
      'provider': 'vesopa',
      'paired': {'kind': 'go', 'device_id': 'phone', 'name': 'Bar phone', 'online': true},
      'readers': [
        {'kind': 'reader', 'device_id': 'box1', 'name': 'Bar reader', 'ready': true, 'test_only': true},
      ],
    });
    expect(s.allowed, isTrue);
    expect(s.active, isTrue);
    expect(s.paired!.isGo, isTrue);
    expect(s.paired!.testOnly, isFalse);
    expect(s.readers.single.testOnly, isTrue);
    expect(s.readers.single.kindLabel, contains('test payments only'));
  });

  test('another venue: nothing allowed', () {
    final s = VesopaReaderState.fromJson({'allowed': false});
    expect(s.allowed, isFalse);
    expect(s.paired, isNull);
  });

  test('an approved test payment comes back as a training reference', () async {
    var polls = 0;
    String? jobId;
    final client = MockClient((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/jobs')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['kind'], 'pay');
        expect(body['amount_minor'], 1250);
        jobId = body['id'] as String;
        return http.Response(jsonEncode({'ok': true, 'job': {'id': jobId, 'state': 'pending'}}), 200);
      }
      polls += 1;
      final done = polls >= 2;
      return http.Response(
        jsonEncode({
          'job': {
            'id': jobId,
            'kind': 'pay',
            'state': done ? 'done' : 'sent',
            'result': done
                ? {'status': 'approved', 'card': {'scheme': 'visa', 'last4': '4242'}, 'test': true}
                : null,
          },
        }),
        200,
      );
    });
    final p = VesopaHardwareProvider(
      apiBase: 'https://x',
      token: 't',
      readerId: 'box1',
      readerName: 'Bar reader',
      every: Duration.zero,
      client: client,
    );
    final r = await p.take(1250);
    expect(r.approved, isTrue);
    expect(isVesopaTestReference(r.reference), isTrue);
    expect(r.cardLast4, '4242');
    expect(r.message, contains('No money was taken'));
    expect(p.sandbox, isTrue);
  });

  test('a reader that is not online: not sent, nothing taken', () async {
    final client = MockClient((req) async => http.Response(jsonEncode({'error': 'That reader is not online.'}), 404));
    final p = VesopaHardwareProvider(apiBase: 'https://x', token: 't', readerId: 'box1', readerName: 'Bar reader', client: client);
    final r = await p.take(500);
    expect(r.approved, isFalse);
    expect(r.acquirerStatus, 'NOT_SENT');
    expect(r.outcome, CardOutcome.failed);
  });

  test('a declined tap is final and not a test reference', () {
    final st = VesopaHardwareProvider.stateOf('j1', {
      'state': 'done',
      'result': {'status': 'declined', 'message': 'Card not supported'},
    });
    expect(st.finalState, isTrue);
    expect(st.paid, isFalse);
    expect(st.message, contains('Card not supported'));
  });
}
