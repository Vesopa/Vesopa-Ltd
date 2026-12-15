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
