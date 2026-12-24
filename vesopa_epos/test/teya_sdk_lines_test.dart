import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_epos/payments/teya_sdk.dart';

/// Teya's SDK app answers makePaymentAndSubscribe several times under the
/// request's id (seen in its log on 2026-12-14, £9.00 sale): NEW first, then
/// IN_PROGRESS ..., then SUCCESSFUL with isFinal. The first answer completes
/// the call; every later one must reach [TeyaSdk.notifications].
void main() {
  String answer(String id, String state, {bool isFinal = false}) => jsonEncode({
        'jsonrpc': '2.0',
        'result': {
          'type': 'makePaymentAndSubscribe->onPaymentStateChanged',
          'transactionId': 'vesopa-tx-1',
          'amount': 900,
          'tip': 0,
          'currency': 'GBP',
          'state': state,
          'isFinal': isFinal,
        },
        'id': id,
      });

  test('later answers under the same id reach the payment screen', () async {
    final sdk = TeyaSdk.instance;
    final seen = <Map<String, dynamic>>[];
    final sub = sdk.notifications.listen(seen.add);

    final first = sdk.debugLine(answer('9', 'NEW'), awaitingId: '9')!;
    expect((await first)['state'], 'NEW');

    sdk.debugLine(answer('9', 'IN_PROGRESS'));
    sdk.debugLine(answer('9', 'SUCCESSFUL', isFinal: true));
    await Future<void>.delayed(Duration.zero);

    expect(seen.map((s) => s['state']), ['IN_PROGRESS', 'SUCCESSFUL']);
    expect(seen.last['isFinal'], isTrue);
    await sub.cancel();
  });

  test("Teya's approval with £ and · in Windows-1252 bytes is still read", () async {
    // 2026-12-14, £5.00 sale: the SUCCESSFUL answer carries receiptText with
    // "£5.00" and "15-12-26 · 13:23", written by Teya's Java app as 0xA3 and
    // 0xB7. utf8.decoder threw on them and the till never saw the approval.
    final json = answer('5', 'SUCCESSFUL', isFinal: true)
        .replaceFirst('"isFinal":true', '"isFinal":true,"metadata":{"receiptText":"TOTAL £5.00\\n15-12-26 · 13:23"}');
    final cp1252 = [for (final c in json.runes) c == 0xA3 ? 0xA3 : c == 0xB7 ? 0xB7 : c];
    final before = utf8.encode('{"jsonrpc":"2.0","result":{"state":"IN_PROGRESS"},"id":"5"}\r\n');
    final chunks = Stream<List<int>>.fromIterable([
      before.sublist(0, 10),
      [...before.sublist(10), ...cp1252.sublist(0, 40)],
      [...cp1252.sublist(40), 10],
    ]);
    final lines = await teyaLines(chunks).toList();
    expect(lines, hasLength(2));
    final ok = jsonDecode(lines[1]) as Map<String, dynamic>;
    expect(ok['result']['state'], 'SUCCESSFUL');
    expect(ok['result']['metadata']['receiptText'], contains('£5.00'));
    expect(ok['result']['metadata']['receiptText'], contains('·'));
    // And as UTF-8 it reads the same.
    expect(decodeTeyaLine(utf8.encode(json)), json);
  });

  test('requests to Teya are plain ASCII', () {
    final s = asciiJson({'rows': [{'text': '£6.00 · Café 😀'}]});
    expect(s.codeUnits.every((c) => c < 0x80), isTrue);
    expect((jsonDecode(s) as Map)['rows'][0]['text'], '£6.00 · Café 😀');
  });

  test('messages without an id are still state changes; log lines are ignored', () async {
    final sdk = TeyaSdk.instance;
    final seen = <Map<String, dynamic>>[];
    final sub = sdk.notifications.listen(seen.add);
    sdk.debugLine(jsonEncode({
      'jsonrpc': '2.0',
      'result': {'type': 'printCustom*->onPrintingStateChanged', 'status': 'PRINTED'},
    }));
    sdk.debugLine('2026-12-14 21:34:48 INFO something');
    sdk.debugLine(answer('42', 'CANCELED', isFinal: true)); // no call waiting for 42
    await Future<void>.delayed(Duration.zero);
    expect(seen.map((s) => s['status'] ?? s['state']), ['PRINTED', 'CANCELED']);
    await sub.cancel();
  });
}
