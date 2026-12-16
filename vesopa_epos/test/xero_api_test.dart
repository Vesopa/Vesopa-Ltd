// The till's Xero calls (lib/data/xero_api.dart): status read with the
// terminal token; a back office without Xero reads as not connected; send
// carries the day and force flag and reports the back office's refusal.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_epos/data/xero_api.dart';

void main() {
  test('status reads the venue and its days, newest with sales first', () async {
    late http.Request seen;
    final repo = XeroRepository(
      apiBase: 'https://bo.test',
      terminalToken: 'tok',
      client: MockClient((req) async {
        seen = req;
        return http.Response(jsonEncode({
          'connected': true,
          'organisation': 'The Kitchen Ltd',
          'mapped': true,
          'days': [
            {'day': '2026-12-15', 'status': 'empty', 'site_id': 0},
            {'day': '2026-12-14T00:00:00.000Z', 'status': 'held', 'gross_minor': 1200, 'message': 'differ by 6.00'},
            {'day': '2026-12-13', 'status': 'sent', 'type': 'ACCRECCREDIT'},
          ],
        }), 200);
      }),
    );
    final s = await repo.status();
    expect(seen.url.toString(), 'https://bo.test/till/xero/status');
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(s.connected, isTrue);
    expect(s.organisation, 'The Kitchen Ltd');
    expect(s.latest!.day, '2026-12-14');
    expect(s.latest!.label, 'Needs a look');
    expect(s.anyNeedsLook, isTrue);
    expect(s.days.last.creditNote, isTrue);
    expect(s.lost, isFalse);
  });

  test('disconnected in Xero reads as lost, not as never connected', () {
    final s = XeroStatus.fromJson({'connected': false, 'status': 'expired', 'organisation': 'The Kitchen Ltd', 'days': []});
    expect([s.connected, s.lost, s.organisation], [false, true, 'The Kitchen Ltd']);
  });

  test('no Xero on the back office, no token, or no answer: not connected', () async {
    final notFound = XeroRepository(apiBase: 'x', terminalToken: 't', client: MockClient((_) async => http.Response('', 404)));
    expect((await notFound.status()).connected, isFalse);
    final noToken = XeroRepository(apiBase: 'x', terminalToken: null, client: MockClient((_) async => fail('no call')));
    expect((await noToken.status()).connected, isFalse);
    final down = XeroRepository(apiBase: 'x', terminalToken: 't', client: MockClient((_) async => throw Exception('down')));
    expect((await down.status()).connected, isFalse);
  });

  test('send carries day and force; a refusal is the back office\'s words', () async {
    Map<String, dynamic>? body;
    final ok = XeroRepository(
      apiBase: 'https://bo.test',
      terminalToken: 't',
      client: MockClient((req) async {
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'day': '2026-12-14', 'results': [{'day': '2026-12-14', 'status': 'sent'}]}), 200);
      }),
    );
    final r = await ok.send(day: '2026-12-14', force: true);
    expect(body, {'day': '2026-12-14', 'force': true});
    expect(r.single.sent, isTrue);

    final refused = XeroRepository(
      apiBase: 'x',
      terminalToken: 't',
      client: MockClient((_) async => http.Response(jsonEncode({'error': 'Xero is not connected.'}), 409)),
    );
    expect(() => refused.send(), throwsA(isA<XeroException>().having((e) => e.message, 'message', 'Xero is not connected.')));
  });
}
