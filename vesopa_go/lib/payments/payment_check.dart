/// Finding out what became of a card payment when the answer was lost.
///
/// "No connection" says nothing about the card: the machine may have it. So a
/// payment whose answer never came is looked up by the id it was asked for
/// with ([PayControl.askId]), and until somebody can say, the words are "We do
/// not know yet".
///
/// How each payment is looked up later (the `ref` kept in open_cards.dart):
///
///   a plain id        the venue's Dojo card machine
///   pi_…              Tap to Pay (Vesopa Pay)
///   pi_…@tmr_…        a Vesopa Pay card reader
///   stripe:our id     a reader or Google Pay payment Stripe's id never came for
///   teya:Teya's id    a Teya card machine
///   teya-ask:our id   the same, when Teya's id never came
///   teya-sdk:our id   Teya's own software on this device
///   go:our id         another Vesopa Go as the card terminal
///   qr-ask:our id     QR Pay, the customer's own phone
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:vesopa_go/l10n/tr.dart';

import '../data/api.dart';
import 'go_terminal.dart' show terminalOutcome;
import 'payment_service.dart';
import 'stripe_tap.dart' show stripeResult;
import 'teya_machine.dart' show teyaOutcome, teyaRefPrefix;
import 'teya_sdk_mobile.dart' show TeyaMobileSdk;

const stripeAskPrefix = 'stripe:';
const teyaAskPrefix = 'teya-ask:';
const teyaSdkPrefix = 'teya-sdk:';
const goTerminalPrefix = 'go:';
const qrAskPrefix = 'qr-ask:';

/// Whether [e] leaves it open if the card was asked: no answer at all, or the
/// server's own trouble, unless it says for certain that nothing was started.
bool answerLost(TapApiError e) => (e.status == 0 || e.status >= 500) && e.body['started'] != false;

/// The server saying it never had this payment, and now never will.
bool neverArrived(TapApiError e) => e.status == 404 && e.body['known'] == false;

/// A payment nobody can vouch for yet.
PaymentOutcome notKnown(String ref) => PaymentOutcome(PayResult.uncertain,
    paymentId: ref, message: tr('The answer to this payment was lost, so the card may have been charged. Check the payment before taking it again.'));

/// Between tries. Tests set it short.
@visibleForTesting
Duration lookEvery = const Duration(seconds: 2);

/// Whether it was Vesopa itself that answered with [e], and not only the server
/// in front of it, which gives up while the payment may still be starting.
bool _vesopaSaid(TapApiError e) => e.status != 0 && e.body['error'] != null;

/// Whether the server has a payment whose sending ended in [lost]: true, false
/// (it never got there, so nothing was taken), or null when nobody could say.
Future<bool?> findSent(TapApiError lost, Future<void> Function() look) async {
  final until = DateTime.now().add(const Duration(seconds: 75));
  for (var i = 0; i < 30 && DateTime.now().isBefore(until); i++) {
    if (i > 0) await Future<void>.delayed(lookEvery);
    try {
      await look();
      return true;
    } on TapApiError catch (e) {
      if (neverArrived(e)) return false;
      // An older server only says "not here". That settles it when the server
      // itself answered with the trouble, not when the message may still be on
      // its way.
      if (e.status == 404 && _vesopaSaid(lost)) return false;
    }
  }
  return null;
}

/// Send [send], and again while its answer is lost: only for what the server
/// answers with the same payment when it hears the same id twice.
Future<T> sendUntilAnswered<T>(Future<T> Function() send) async {
  TapApiError? lost;
  for (var i = 0; i < 4; i++) {
    if (i > 0) await Future<void>.delayed(lookEvery);
    try {
      return await send();
    } on TapApiError catch (e) {
      // A "no" to the second message says nothing about the first.
      if (!answerLost(e)) throw lost ?? e;
      lost ??= e;
    }
  }
  throw lost!;
}

/// What became of the payment behind [ref]: paid, or not and why; uncertain
/// while it is still going on; null when nobody could be asked. [known]: the
/// server had it, so its not being there now proves nothing.
Future<PaymentOutcome?> lookUpPayment(TapApi api, String ref, {bool known = true}) async {
  try {
    if (ref.startsWith(goTerminalPrefix)) return await _onTerminal(api, ref);
    if (ref.startsWith(qrAskPrefix)) return await _qr(api, ref.substring(qrAskPrefix.length));
    if (ref.startsWith(teyaSdkPrefix)) return await TeyaMobileSdk.instance.whatBecameOf(ref.substring(teyaSdkPrefix.length));
    if (ref.startsWith(teyaAskPrefix)) {
      final id = (await api.teyaAsked(ref.substring(teyaAskPrefix.length)))['id'];
      return id == null ? null : await _teya(api, '$id', ref);
    }
    if (ref.startsWith(teyaRefPrefix)) return await _teya(api, ref.substring(teyaRefPrefix.length), ref);
    if (ref.startsWith(stripeAskPrefix)) {
      final r = await api.stripeAsked(ref.substring(stripeAskPrefix.length));
      final id = r['id'];
      return id == null ? null : await _stripe(api, '$id', r['reader'] as String?);
    }
    if (ref.startsWith('pi_')) {
      final [id, ...reader] = ref.split('@');
      return await _stripe(api, id, reader.firstOrNull);
    }
    final p = await api.machinePayment(ref);
    return switch ('${p['state'] ?? ''}') {
      'paid' => PaymentOutcome(PayResult.paid, paymentId: ref),
      'failed' => PaymentOutcome(PayResult.declined, paymentId: ref, message: tr('The payment did not go through. Nothing was taken.')),
      'cancelled' => PaymentOutcome(PayResult.cancelled, paymentId: ref),
      _ => PaymentOutcome(PayResult.uncertain, paymentId: ref),
    };
  } on TapApiError catch (e) {
    return !known && neverArrived(e)
        ? PaymentOutcome(PayResult.unavailable, message: tr('The payment never reached the card machine. Nothing was taken.'))
        : null;
  } catch (_) {
    return null;
  }
}

Future<PaymentOutcome> _teya(TapApi api, String id, String ref) async {
  final st = await api.teyaStatus(id, wait: 1);
  return st['final'] == true ? teyaOutcome(st) : PaymentOutcome(PayResult.uncertain, paymentId: ref);
}

/// Stripe's record of it. One nobody is asking a card for any more is called
/// off, so it is settled: it can never be taken later.
Future<PaymentOutcome> _stripe(TapApi api, String id, String? reader) async {
  final Map<String, dynamic> s;
  final PayResult now;
  if (reader == null) {
    s = await api.stripePaymentState(id);
    now = stripeResult(s['status'] as String?);
  } else {
    s = await api.stripeReaderPaymentState(id, reader);
    now = switch ('${s['state']}') {
      'paid' => PayResult.paid,
      'cancelled' => PayResult.cancelled,
      'failed' => PayResult.declined,
      _ => PayResult.uncertain,
    };
  }
  final left = reader == null ? now == PayResult.declined : s['idle'] == true && s['prompt'] == 'present card';
  if (!left) return PaymentOutcome(now, paymentId: id);
  try {
    await api.stripeCancel(id);
  } on TapApiError {
    // Too late to call off, or no signal: its record below says which.
  }
  return PaymentOutcome(switch ((await api.stripePaymentState(id))['status']) {
    'succeeded' => PayResult.paid,
    'canceled' => PayResult.cancelled,
    _ => PayResult.uncertain,
  }, paymentId: id);
}

/// Nobody is showing its code any more, so it is called off, unless the
/// customer had paid by then.
Future<PaymentOutcome> _qr(TapApi api, String id) async {
  final p = await api.qrCancel(id);
  return PaymentOutcome(switch ('${p['status']}') {
    'paid' => PayResult.paid,
    'cancelled' || 'expired' => PayResult.cancelled,
    'failed' => PayResult.declined,
    _ => PayResult.uncertain,
  }, paymentId: 'qr-${p['intent_id'] ?? id}');
}

Future<PaymentOutcome> _onTerminal(TapApi api, String ref) async {
  final r = await api.terminalLost(ref.substring(goTerminalPrefix.length));
  final status = '${r['status']}';
  if (status == 'waiting' || status == 'started') return PaymentOutcome(PayResult.uncertain, paymentId: ref);
  final o = terminalOutcome(r);
  // The terminal cannot say, but Stripe can, when it got as far as a payment.
  if (o.result == PayResult.uncertain && isStripePayment(o.paymentId)) return _stripe(api, o.paymentId!, null);
  return o;
}
