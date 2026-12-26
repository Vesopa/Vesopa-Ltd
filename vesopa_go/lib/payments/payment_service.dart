/// Taking a card payment: the services Go can take one through.
///
///   DojoCardMachine   the venue's Dojo card machine (cloud terminal)
///   StripeTapToPay    Stripe Tap to Pay on this phone, and Stripe's readers
///                     (stripe_tap.dart)
///   TeyaCardMachine   the venue's Teya machines (teya_machine.dart)
///   DemoPayments      the demo venue
///
/// Go never touches card data: the card is read by Stripe's certified SDK or
/// by the card machine, and the bill is settled on the server's answer.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform, ValueNotifier, visibleForTesting;
import 'package:uuid/uuid.dart';

import '../config/constants.dart' show iosTapToPayGranted;
import '../data/api.dart';
import '../ui/pages/card_machine_page.dart' show deviceMachine;
import '../ui/tv.dart' show GoDevice;
import 'stripe_machines.dart' show StripeMachines;
import 'payment_check.dart';
import 'package:vesopa_go/l10n/tr.dart';

enum PayResult { paid, declined, cancelled, uncertain, unavailable }

class PaymentOutcome {
  const PaymentOutcome(this.result, {this.paymentId, this.message});
  final PayResult result;
  final String? paymentId;
  final String? message;
  bool get paid => result == PayResult.paid;
}

bool get _apple => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Whether this copy of Vesopa Go may take Tap to Pay: every one but an iPhone
/// or iPad copy built without Apple's permission ([iosTapToPayGranted]).
bool get tapInThisBuild => !_apple || (debugTapGranted ?? iosTapToPayGranted);

/// Set by tests: a copy built with Apple's permission, or without. Null asks
/// the build itself.
@visibleForTesting
bool? debugTapGranted;

/// What Stripe last said of this iPhone: false for one too old for Tap to Pay,
/// out of date or with no passcode. Null until it is asked (stripe_tap.dart).
final tapSupported = ValueNotifier<bool?>(null);

/// An Android with no NFC, as many tablets are, has nothing to read a card
/// with. Stripe's sandbox needs none: its reader is a pretend one.
bool get _noReader => !_apple && !GoDevice.hasNfc && StripeMachines.environment != 'sandbox';

/// Whether Tap to Pay may be offered on this device at all: not on an iPad, an
/// iPhone copy without Apple's permission, an iPhone that cannot do it, or an
/// Android with no NFC. Where it is false, Go shows no Tap to Pay button, card
/// or set-up screen (App Review 2.1: nothing that cannot work).
bool get tapToPayOnThisPlatform => tapInThisBuild && !GoDevice.isIpad && !(_apple && tapSupported.value == false) && !_noReader;

/// What Tap to Pay is called on this device. Apple's rule: on an iPhone its
/// full name every time, never shortened and never with ours in front of it.
/// [vesopa] puts ours in front everywhere else.
String tapName({bool vesopa = false}) => _apple && !GoDevice.isIpad
    ? tr('Tap to Pay on iPhone')
    : vesopa
        ? tr('Vesopa Tap to Pay')
        : tr('Tap to Pay');

/// What a clerk can do when a card cannot be taken: only ways this device has.
/// [send]: the venue's other devices can take the card for it.
String otherWaysToPay({bool? tap, bool qr = true, bool send = true}) => (tap ?? (tapToPayOnThisPlatform && !GoDevice.isTv))
    ? (qr ? tr('Use {0}, QR Pay or cash.', [tapName()]) : tr('Use {0} or cash.', [tapName()]))
    : qr
        ? tr('Use QR Pay or cash.')
        : send
            ? tr('Take cash, or let another phone take the card: Settings, Cards and payments, Send card payments to another device.')
            : tr('Take cash.');

/// Which copy of Vesopa Go an iPhone has, for the version line in Settings:
/// the test copy and TestFlight's look the same and only one takes Tap to Pay.
/// Null everywhere else.
String? get tapCopyNote => !_apple || GoDevice.isIpad
    ? null
    : tapInThisBuild
        ? tr('This copy has Tap to Pay on iPhone')
        : tr('This copy does not have Tap to Pay on iPhone yet');

/// Where a step of the payment has got to, for the screen.
enum PayStep { preparing, activating, linking, waitingForCard, onMachine, pin, signature, cancelling, confirming, done }

/// What the clerk can do to a payment while it runs: cancel it, and check a
/// customer's signature when the card machine asks (Dojo's accreditation:
/// TS-05 accepting completes the sale, TS-08 declining is never money taken;
/// a cancel before the card is in stops it, ERR-422 after it is left alone).
class PayControl {
  PayControl({this.checkSignature});

  /// The id this payment is asked for with, made before anything is sent, so
  /// asking again with it can never charge twice.
  final String askId = const Uuid().v4();

  /// Told how to look the payment up later (payment_check.dart): before it is
  /// sent, and again once the server says it has it ([known]).
  Future<void> Function(String ref, {required bool known})? onRef;

  /// Asks the clerk to compare the signature with the card: true accepts.
  Future<bool> Function()? checkSignature;

  /// Told when the machine would not cancel (the card is already in).
  void Function()? onCancelRefused;

  bool _cancel = false;
  bool get cancelRequested => _cancel;
  void cancel() => _cancel = true;
}

/// Follow a sale or refund on the venue's card machine to its verdict: each
/// prompt as a step, a signature answered by the clerk, a cancel sent when
/// the clerk asks. Shared by sales and refunds on the machine.
Future<PaymentOutcome> followMachine({
  required String id,
  required Future<Map<String, dynamic>> Function() poll,
  required Future<Map<String, dynamic>> Function() cancel,
  required Future<void> Function(bool accepted) answer,
  void Function(PayStep step)? onStep,
  PayControl? control,
  int seconds = 180,
}) async {
  var until = DateTime.now().add(Duration(seconds: seconds));
  var cancelSent = false;
  var refused = false;
  var answered = false;
  bool? signature;
  PayStep? last;
  void step(PayStep s) {
    if (s == last) return;
    last = s;
    onStep?.call(s);
  }

  while (DateTime.now().isBefore(until)) {
    if (control != null && control.cancelRequested && !cancelSent) {
      cancelSent = true;
      step(PayStep.cancelling);
      try {
        final r = await cancel();
        if (r['state'] == 'cancelled') return PaymentOutcome(PayResult.cancelled, paymentId: id);
        // Too late to stop: the screen follows the machine again.
        if (refused = r['cancel_refused'] == true) control.onCancelRefused?.call();
      } on TapApiError catch (e) {
        // The verdict is the machine's; a cancel that never got there is sent again.
        cancelSent = !answerLost(e);
      }
    }
    try {
      final p = await poll();
      switch ('${p['state'] ?? ''}') {
        case 'paid':
          return PaymentOutcome(PayResult.paid, paymentId: id);
        case 'failed':
          return PaymentOutcome(PayResult.declined,
              paymentId: id, message: signature == false ? tr('The signature was declined, so nothing was taken.') : tr('Declined'));
        case 'cancelled':
          return PaymentOutcome(PayResult.cancelled, paymentId: id);
        case 'expired':
          return PaymentOutcome(PayResult.uncertain,
              paymentId: id, message: tr('The card machine stopped answering. Check its screen before taking the payment again.'));
        case 'signature':
          if (!answered) {
            answered = true;
            step(PayStep.signature);
            final ok = await (control?.checkSignature?.call() ?? Future.value(true));
            signature = ok;
            try {
              await answer(ok);
            } on TapApiError {
              answered = false; // the machine did not hear it: ask again
            }
            // The machine has the answer; give it time to finish.
            until = DateTime.now().add(const Duration(seconds: 90));
            step(PayStep.confirming);
          }
        default:
          answered = false;
          final prompt = '${p['prompt'] ?? ''}'.toLowerCase();
          if (!cancelSent || refused) {
            step(prompt.contains('pin')
                ? PayStep.pin
                : (prompt.contains('author') || prompt.contains('process') || prompt.contains('remove'))
                    ? PayStep.confirming
                    : PayStep.onMachine);
          }
      }
    } on TapApiError {
      // keep asking: the phone may be between wifi and mobile data
    }
    await Future<void>.delayed(const Duration(milliseconds: 1200));
  }
  return PaymentOutcome(PayResult.uncertain,
      paymentId: id, message: tr('No answer from the card machine yet. Check it before taking the payment again.'));
}

abstract class PaymentService {
  /// Whether this phone can take a tap at all, and why not if not.
  Future<String?> whyUnavailable();

  Future<PaymentOutcome> take({
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'tap',
    void Function(PayStep step)? onStep,
    PayControl? control,
  });
}

/// A venue in Bangladesh (2026-12-09): no card machine and no Tap to Pay;
/// customers pay each bill by QR through BosheBoshe (qr_pay_page.dart).
class QrOnlyPayments implements PaymentService {
  static const why = 'In Bangladesh customers pay by QR: bKash, Nagad, Rocket or a card, through BosheBoshe.';

  @override
  Future<String?> whyUnavailable() async => why;

  @override
  Future<PaymentOutcome> take({
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'tap',
    void Function(PayStep step)? onStep,
    PayControl? control,
  }) async =>
      const PaymentOutcome(PayResult.unavailable, message: why);
}

/// The venue's Dojo card machine (the cloud terminal): the server starts the
/// payment on the machine and Go follows it. Dojo's Tap to Pay SDKs (on
/// iPhone, and on a Dojo Pocket) were removed on 2026-11-18 (owner: "Remove
/// DOJO Tap to Pay SDK completely but keep DOJO terminal and Stripe
/// Terminal, Stripe Tap to Pay and Teya Terminal"): Tap to Pay on this device
/// is Stripe's (stripe_tap.dart).
class DojoCardMachine implements PaymentService {
  DojoCardMachine(this.api);

  final TapApi api;

  /// What a clerk reads when this device itself is asked to read a card.
  static String get noTapToPay =>
      tr('Tap to Pay on this device is Vesopa Tap to Pay. Choose it in Settings, Cards and payments, or take this payment on the card machine.');

  @override
  Future<String?> whyUnavailable() async => null;

  @override
  Future<PaymentOutcome> take({
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'machine',
    void Function(PayStep step)? onStep,
    PayControl? control,
  }) async {
    final paymentId = control?.askId ?? const Uuid().v4();
    if (via != 'machine') return PaymentOutcome(PayResult.unavailable, paymentId: paymentId, message: noTapToPay);
    return _onMachine(paymentId, amountMinor, tipMinor, billRef, clerk, onStep, control);
  }

  /// The venue's Dojo card machine: the server starts it, the customer uses
  /// the machine, and the phone asks how it is going -- the kiosk's way.
  Future<PaymentOutcome> _onMachine(String paymentId, int amountMinor, int tipMinor, String? billRef, String? clerk,
      void Function(PayStep step)? onStep, PayControl? control) async {
    try {
      onStep?.call(PayStep.preparing);
      final machine = await deviceMachine();
      await control?.onRef?.call(paymentId, known: false);
      try {
        await api.createPayment(
            id: paymentId, amountMinor: amountMinor, tipMinor: tipMinor, billRef: billRef, clerk: clerk, via: 'machine', terminalId: machine);
      } on TapApiError catch (e) {
        if (!answerLost(e)) rethrow;
        final there = await findSent(e, () => api.machinePayment(paymentId));
        if (there == false) rethrow;
        if (there == null) return notKnown(paymentId);
      }
      await control?.onRef?.call(paymentId, known: true);
      onStep?.call(PayStep.onMachine);
      final outcome = await followMachine(
        id: paymentId,
        poll: () => api.machinePayment(paymentId),
        cancel: () => api.cancelPayment(paymentId),
        answer: (ok) => api.answerSignature(paymentId, accepted: ok, by: clerk),
        onStep: onStep,
        control: control,
      );
      if (outcome.paid) onStep?.call(PayStep.done);
      return outcome;
    } on TapApiError catch (e) {
      return PaymentOutcome(PayResult.unavailable, paymentId: paymentId, message: e.message);
    }
  }
}



/// The demo venue's pretend card payments. An amount ending in 13p is
/// declined, and one ending in 42p on the card machine asks for a signature,
/// so a decline and a signature check can be shown and rehearsed.
class DemoPayments implements PaymentService {
  @override
  Future<String?> whyUnavailable() async => null;

  @override
  Future<PaymentOutcome> take({
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'tap',
    void Function(PayStep step)? onStep,
    PayControl? control,
  }) async {
    final id = const Uuid().v4();
    onStep?.call(PayStep.preparing);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    onStep?.call(via == 'machine' ? PayStep.onMachine : PayStep.waitingForCard);
    for (var i = 0; i < 16; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (control?.cancelRequested == true) return PaymentOutcome(PayResult.cancelled, paymentId: id);
    }
    if (via == 'machine' && (amountMinor + tipMinor) % 100 == 42) {
      onStep?.call(PayStep.signature);
      final ok = await (control?.checkSignature?.call() ?? Future.value(true));
      if (!ok) return PaymentOutcome(PayResult.declined, paymentId: id, message: tr('The signature was declined, so nothing was taken.'));
    }
    onStep?.call(PayStep.confirming);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    onStep?.call(PayStep.done);
    return (amountMinor + tipMinor) % 100 == 13
        ? PaymentOutcome(PayResult.declined, paymentId: id, message: tr('Declined by the card issuer (demo)'))
        : PaymentOutcome(PayResult.paid, paymentId: id);
  }
}
