// "Check payment status", for every way Go takes a card, and what a lost
// answer means (lib/payments/payment_check.dart, 2026-12-25): paid, not paid
// or still waiting, and never "nothing was taken" when nobody has said so.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pay/pay.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/open_cards.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/go_terminal.dart';
import 'package:vesopa_go/payments/google_pay.dart';
import 'package:vesopa_go/payments/payment_check.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/teya_machine.dart';

/// Google's sheet, with the customer's card given at once.
class _Sheet implements Pay {
  @override
  Future<Map<String, dynamic>> showPaymentSelector(PayProvider provider, List<PaymentItem> items) async => {
        'paymentMethodData': {
          'tokenizationData': {'token': '{"id": "tok_1234"}'},
        },
      };
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Has the payment, and then takes its time to say it cannot be reached.
class _Slow extends TapApi {
  @override
  Future<Map<String, dynamic>> terminalPay({required String deviceId, required int amountMinor, String? reference, required String from, String? clerk, String? id}) async => {'id': id};
  @override
  Future<Map<String, dynamic>> terminalRequest(String id) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    throw const TapApiError(0, 'No connection');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <String>[];
  final sent = <Map<String, dynamic>>[];

  /// A back office that answers "GET /path" with (status, body), a list one
  /// after the other. What it was not told of, it does not have.
  TapApi office(Map<String, Object> answers) {
    final turn = <String, int>{};
    return TapApi(
      base: 'https://office.test',
      client: MockClient((req) async {
        final key = '${req.method} ${req.url.path}';
        asked.add(key);
        if (req.method == 'POST' && req.body.isNotEmpty) sent.add(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
        var a = answers[key];
        if (a is List) {
          final i = turn[key] ?? 0;
          turn[key] = i + 1;
          a = a[i < a.length ? i : a.length - 1] as Object;
        }
        if (a == null) return http.Response('{"error": "Not found"}', 404);
        final (status, body) = a as (int, Map<String, Object?>);
        if (status == 0) throw http.ClientException('No signal');
        return http.Response(jsonEncode(body), status);
      }),
    )
      ..token = 't'
      ..office = 'venue@example.com';
  }

  setUp(() {
    asked.clear();
    sent.clear();
    SharedPreferences.setMockInitialValues({});
    lookEvery = Duration.zero;
  });

  Future<(PayResult?, String?)> look(String ref, Map<String, Object> answers, {bool known = true}) async {
    final o = await lookUpPayment(office(answers), ref, known: known);
    return (o?.result, o?.paymentId);
  }

  const ask = 'a1b2c3d4-0000-4000-8000-000000000001';
  const never = (404, {'error': 'No such payment.', 'known': false});

  test('Dojo: paid, not paid, cancelled and still waiting', () async {
    for (final (state, result) in const [
      ('paid', PayResult.paid),
      ('failed', PayResult.declined),
      ('cancelled', PayResult.cancelled),
      ('waiting', PayResult.uncertain),
    ]) {
      expect(await look(ask, {'GET /api/tap/payments/$ask': (200, {'id': ask, 'state': state})}), (result, ask), reason: state);
    }
  });

  test('Vesopa Pay, Tap to Pay: paid, and one nobody is asking a card for any more is called off', () async {
    expect(await look('pi_1', {'GET /api/till/stripe/payments/pi_1': (200, {'status': 'succeeded'})}), (PayResult.paid, 'pi_1'));
    expect(
      await look('pi_1', {
        'GET /api/till/stripe/payments/pi_1': [
          (200, {'status': 'requires_payment_method'}),
          (200, {'status': 'canceled'}),
        ],
        'POST /api/till/stripe/payments/pi_1/cancel': (200, const <String, Object?>{}),
      }),
      (PayResult.cancelled, 'pi_1'),
    );
    // Paid in the moment before it could be called off: paid it is.
    expect(
      await look('pi_1', {
        'GET /api/till/stripe/payments/pi_1': [
          (200, {'status': 'requires_payment_method'}),
          (200, {'status': 'succeeded'}),
        ],
        'POST /api/till/stripe/payments/pi_1/cancel': (409, {'error': 'Too late'}),
      }),
      (PayResult.paid, 'pi_1'),
    );
  });

  test('Vesopa Pay, a card reader: paid, and still waiting while the reader has it', () async {
    const at = 'GET /api/till/stripe/reader-payments/pi_1';
    expect(await look('pi_1@tmr_1', {at: (200, {'state': 'paid'})}), (PayResult.paid, 'pi_1'));
    expect(await look('pi_1@tmr_1', {at: (200, {'state': 'waiting', 'prompt': 'present card', 'idle': false})}), (PayResult.uncertain, 'pi_1'));
    expect(asked, isNot(contains('POST /api/till/stripe/payments/pi_1/cancel')));
    // Known only by our own id.
    expect(await look('stripe:$ask', {'GET /api/till/stripe/asked/$ask': (200, {'id': 'pi_1', 'reader': 'tmr_1'}), at: (200, {'state': 'paid'})}),
        (PayResult.paid, 'pi_1'));
  });

  test('Teya: by its own id, and by ours when that never came', () async {
    const at = 'GET /api/till/teya/payments/pr_1';
    expect(await look('teya:pr_1', {at: (200, {'id': 'pr_1', 'final': true, 'outcome': 'approved', 'gateway_payment_id': 'gw_1'})}), (PayResult.paid, 'teya:gw_1'));
    expect(await look('teya:pr_1', {at: (200, {'id': 'pr_1', 'final': true, 'outcome': 'declined'})}), (PayResult.declined, 'teya:pr_1'));
    expect((await look('teya:pr_1', {at: (200, {'id': 'pr_1', 'final': false})})).$1, PayResult.uncertain);
    expect(
      await look('teya-ask:vesopa-1', {
        'GET /api/till/teya/asked/vesopa-1': (200, {'id': 'pr_1'}),
        at: (200, {'id': 'pr_1', 'final': true, 'outcome': 'approved', 'gateway_payment_id': 'gw_1'}),
      }),
      (PayResult.paid, 'teya:gw_1'),
    );
  });

  test('another Vesopa Go as the card terminal', () async {
    const at = 'GET /api/go/terminal/requests/$ask';
    expect(await look('go:$ask', {at: (200, {'id': ask, 'status': 'paid', 'payment_id': 'pi_1'})}), (PayResult.paid, 'pi_1'));
    expect((await look('go:$ask', {at: (200, {'id': ask, 'status': 'started'})})).$1, PayResult.uncertain);
    expect((await look('go:$ask', {at: (200, {'id': ask, 'status': 'declined'})})).$1, PayResult.declined);
    // The terminal did not know; Stripe does.
    expect(
      await look('go:$ask', {
        at: (200, {'id': ask, 'status': 'failed', 'uncertain': true, 'payment_id': 'pi_12345678'}),
        'GET /api/till/stripe/payments/pi_12345678': (200, {'status': 'succeeded'}),
      }),
      (PayResult.paid, 'pi_12345678'),
    );
  });

  test('not there: nothing was taken only when the server vouches for it, and never of one it had', () async {
    for (final (ref, path) in const [
      (ask, '/api/tap/payments/$ask'),
      ('stripe:$ask', '/api/till/stripe/asked/$ask'),
      ('teya-ask:$ask', '/api/till/teya/asked/$ask'),
      ('go:$ask', '/api/go/terminal/requests/$ask'),
    ]) {
      expect((await look(ref, {'GET $path': never}, known: false)).$1, PayResult.unavailable, reason: ref);
      expect((await look(ref, {'GET $path': never})).$1, isNull, reason: ref);
      // A server without the route, and no signal.
      expect((await look(ref, const {}, known: false)).$1, isNull, reason: ref);
      expect((await look(ref, {'GET $path': (0, const <String, Object?>{})}, known: false)).$1, isNull, reason: ref);
    }
  });

  test('asked again under the same id when the answer is lost: a Go terminal, Teya and Google Pay', () async {
    const nothing = (0, <String, Object?>{});
    final control = PayControl();
    final refs = <(String, bool)>[];
    control.onRef = (ref, {required known}) async => refs.add((ref, known));
    final o = await takeOnGoTerminal(
      office({
        'POST /api/go/terminal/pay': [nothing, (200, {'id': control.askId})],
        'GET /api/go/terminal/requests/${control.askId}': (200, {'id': control.askId, 'status': 'paid', 'payment_id': 'pi_1'}),
      }),
      terminal: const GoTerminalChoice('dev-1', 'Bar phone'),
      amountMinor: 250,
      from: 'Till',
      control: control,
      every: Duration.zero,
    );
    expect(o.paid, isTrue);
    expect([for (final s in sent) s['id']], [control.askId, control.askId]);
    expect(refs, [('go:${control.askId}', false), ('go:${control.askId}', true)], reason: 'written down before it is sent');

    sent.clear();
    SharedPreferences.setMockInitialValues({'go_teya_machine': 'T1'});
    final teya = PayControl();
    final t = await TeyaCardMachine(office({
      'POST /api/till/teya/payments': [nothing, (201, {'id': 'pr_1'})],
      'GET /api/till/teya/payments/pr_1': (200, {'id': 'pr_1', 'final': true, 'outcome': 'approved', 'gateway_payment_id': 'gw_1'}),
    }), const TeyaSettings(enabled: true), tillName: 'Till').take(amountMinor: 250, control: teya);
    expect(t.paid, isTrue, reason: '${t.message}');
    expect([for (final s in sent) s['idempotency_key']], ['vesopa-${teya.askId}', 'vesopa-${teya.askId}']);

    sent.clear();
    final google = PayControl();
    final id = await takeGooglePay(_Sheet(), office({'POST /api/till/stripe/google-pay': [nothing, (201, {'id': 'pi_1'})]}),
        amountMinor: 250, reference: 'r', control: google);
    expect(id, 'pi_1');
    expect([for (final s in sent) s['id']], [google.askId, google.askId]);
  });

  test('a "no" to the second message is not an answer to the first', () async {
    var n = 0;
    await expectLater(
      sendUntilAnswered<void>(() async => throw n++ == 0 ? const TapApiError(0, 'No signal') : const TapApiError(409, 'Busy')),
      throwsA(isA<TapApiError>().having(answerLost, 'lost', isTrue)),
    );
  });

  test('QR Pay: paid, or its code is called off, and nothing said until it is known', () async {
    for (final (answer, result) in const [
      ((200, {'status': 'paid', 'intent_id': 'pi_dojo'}), (PayResult.paid, 'qr-pi_dojo')),
      ((200, {'status': 'cancelled', 'intent_id': 'pi_dojo'}), (PayResult.cancelled, 'qr-pi_dojo')),
      ((409, {'error': 'The customer may be paying now.'}), (null, null)),
      ((0, <String, Object?>{}), (null, null)),
    ]) {
      expect(await look('qr-ask:qr-abc', {'POST /api/tap/qr/qr-abc/cancel': answer}), result);
    }
  });

  test('an older server that says "not here": certain only after its own answer, not the gateway\'s', () async {
    // 504 from the server in front, which gave up while the payment was being started.
    Future<PaymentOutcome> take((int, Map<String, Object?>) first) => DojoCardMachine(office({'POST /api/tap/payments': first})).take(amountMinor: 250);
    expect((await take((504, const {}))).result, PayResult.uncertain);
    expect((await take((502, const {'error': 'The card machine did not start: busy'}))).result, PayResult.unavailable);
  });

  test('a cancel for a Teya machine that never got there is sent again, not called refused', () async {
    SharedPreferences.setMockInitialValues({'go_teya_machine': 'T1'});
    var refused = 0;
    final control = PayControl()
      ..onCancelRefused = (() => refused += 1)
      ..cancel();
    final o = await TeyaCardMachine(office({
      'POST /api/till/teya/payments': (201, {'id': 'pr_1'}),
      'POST /api/till/teya/payments/pr_1/cancel': [(0, <String, Object?>{}), (200, <String, Object?>{})],
      'GET /api/till/teya/payments/pr_1': [(200, {'id': 'pr_1', 'final': false}), (200, {'id': 'pr_1', 'final': true, 'outcome': 'cancelled'})],
    }), const TeyaSettings(enabled: true), tillName: 'Till').take(amountMinor: 250, control: control);
    expect(o.result, PayResult.cancelled);
    expect(refused, 0);
    expect(asked.where((a) => a.endsWith('/cancel')), hasLength(2));
  });

  test('a Go terminal on a network that never answers: the clerk is not held for half an hour', () async {
    final o = await takeOnGoTerminal(
      _Slow(),
      terminal: const GoTerminalChoice('dev-1', 'Bar phone'),
      amountMinor: 250,
      from: 'Till',
      every: Duration.zero,
      quiet: const Duration(milliseconds: 100),
    ).timeout(const Duration(seconds: 1));
    expect(o.result, PayResult.uncertain);
  });

  test('refused after it was written down: crossed out again, so no bar stays on the bill', () async {
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(office(const {}))]);
    addTearDown(box.dispose);
    final cards = box.read(openCardsProvider.notifier);
    final control = PayControl();
    final end = await cards.follow(
      billId: 'b1',
      amountMinor: 250,
      via: 'tap',
      control: control,
      take: () async {
        await control.onRef!('stripe:${control.askId}', known: false);
        expect(cards.of('b1'), hasLength(1));
        return null;
      },
    );
    expect(end, isNull);
    expect(cards.of('b1'), isEmpty);
  });

  test('a payment still being followed is never looked up under the customer\'s card', () async {
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(office(const {}))]);
    addTearDown(box.dispose);
    final cards = box.read(openCardsProvider.notifier);
    final control = PayControl();
    await cards.follow(
      billId: 'b1',
      amountMinor: 250,
      via: 'tap',
      control: control,
      take: () async {
        await control.onRef!('pi_1', known: true);
        asked.clear();
        final end = await cards.check(cards.of('b1').single);
        expect(end.uncertain, isTrue);
        expect(asked, isEmpty);
        return null;
      },
    );
  });
}
