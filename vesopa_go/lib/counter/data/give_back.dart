/// Giving a payment back off a bill that is still open: a table pays 20 of 60
/// by card, then wants to pay it all in cash. A closed bill's money goes back
/// from its receipt (refund_page.dart).
///
/// The payment comes off its bill only when the money is certain to have gone
/// back, and then once. Before anything is asked it is marked on the bill
/// ([Tender.back]), which this device keeps, so one that ended while its sheet,
/// or the whole app, was gone is asked about when the bill is next opened.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:vesopa_go/l10n/tr.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/payloads.dart' show isTestTender;
import '../../data/session.dart';
import '../../payments/payment_check.dart' show answerLost;
import '../../payments/payment_service.dart';

/// How it goes back: always the way it came, or the drawer and the card
/// account would each be out by it. [test] took no money, and [byHand] was
/// taken on a machine Vesopa does not know.
enum BackWay { card, machine, cash, giftCard, test, byHand }

/// The ways [t] can go back off [bill], the usual one first, or why there are
/// none. [machine]: the venue has a card machine that gives money back.
({List<BackWay> ways, String why}) backWays(Bill bill, Tender t, {required bool machine}) {
  ({List<BackWay> ways, String why}) no(String why) => (ways: const [], why: why);
  final reference = t.reference ?? '';
  if (isTestTender(t)) return (ways: const [BackWay.test], why: '');
  if (t.kind == 'cash') return (ways: const [BackWay.cash], why: '');
  if (t.kind == 'giftcard') {
    // The back office finds the card by the bill it paid towards.
    return bill.tenders.where((x) => x.kind == 'giftcard').length == 1
        ? (ways: const [BackWay.giftCard], why: '')
        : no(tr('More than one gift card payment is on this bill, so Vesopa cannot tell which card this one goes back to.'));
  }
  if (const {'deposit', 'points', 'voucher'}.contains(t.kind)) return no(tr('Deposits and points cannot be put back from here.'));
  if (t.kind == 'qr') {
    return machine
        ? (ways: const [BackWay.machine], why: '')
        : no(tr('A QR Pay payment cannot go back while the bill is open. Take the rest, then refund it from the receipt.'));
  }
  if (reference.startsWith('pocket:')) return no(tr('This was paid on a Dojo Pocket. Refund it in the Dojo app on the Pocket.'));
  if (reference.isEmpty || reference.startsWith('manual:')) return (ways: const [BackWay.byHand], why: '');
  return (ways: [BackWay.card, if (machine) BackWay.machine], why: '');
}

/// How it ended: [given] is null when nobody can say yet.
class BackEnd {
  const BackEnd(this.given, [this.message]);
  final bool? given;
  final String? message;
}

final giveBackProvider = Provider<GiveBack>(GiveBack.new);

class GiveBack {
  GiveBack(this._ref);
  final Ref _ref;

  /// Under way now: their end comes by itself.
  final _running = <String>{};
  bool isRunning(Tender t) => _running.contains(t.id);

  TapApi get _api => _ref.read(apiProvider);
  TapSession get _session => _ref.read(tapProvider.notifier);
  Tender? _find(String billId, Tender t) => _ref.read(tapProvider).bills[billId]?.tenders.where((x) => x.id == t.id).firstOrNull;

  /// Gives [t] back, tip and all, approved [by] a manager. Null when it is
  /// under way, or off the bill, already. [onMachine] shows the refund on the
  /// card machine; it ends here whether or not its page is still open.
  Future<BackEnd?> give(String billId, Tender t,
      {required BackWay way, required String reason, required String by, required Future<PaymentOutcome?> Function(GivingBack back) onMachine}) async {
    final now = _find(billId, t);
    if (now == null || now.back != null || !_running.add(t.id)) return null;
    try {
      final demo = _ref.read(tapProvider).demo;
      var machine = way == BackWay.machine;
      if (way == BackWay.card && !demo) {
        final seen = await _standing(t);
        // Another device took the bill over meanwhile, and the payment with it.
        if (_find(billId, t) == null) return null;
        if (seen.end != null) return await _settle(billId, t, _new(by, reason), seen.end!);
        machine = seen.machine;
      }
      final back = _new(by, reason, machine: machine);
      final asks = machine || (!demo && (way == BackWay.card || way == BackWay.giftCard));
      if (asks) await _session.givingBack(billId, t.id, back);
      BackEnd end;
      try {
        end = !asks
            ? const BackEnd(true)
            : machine
                ? await _onMachine(back, onMachine)
                : way == BackWay.card
                    ? await _toCard(t, back)
                    : await _toGiftCard(billId, t, back);
      } catch (e) {
        end = BackEnd(null, '$e');
      }
      return await _settle(billId, t, back, end);
    } finally {
      _running.remove(t.id);
    }
  }

  GivingBack _new(String by, String reason, {bool machine = false}) =>
      GivingBack(id: const Uuid().v4(), reason: reason, by: by, at: DateTime.now(), machine: machine);

  /// What became of one nobody knew the end of. With [ask] it is asked for
  /// again where looking does not say: the same refund, which gives the money
  /// back once however often it is heard.
  Future<BackEnd> check(String billId, Tender t, {bool ask = true}) async {
    final back = _find(billId, t)?.back;
    if (back == null) return BackEnd(_find(billId, t) == null);
    if (!_running.add(t.id)) return const BackEnd(null);
    try {
      BackEnd end;
      if (back.machine) {
        end = await _machineSays(back);
      } else if (t.kind == 'giftcard') {
        end = ask ? await _toGiftCard(billId, t, back, again: true) : const BackEnd(null);
      } else {
        end = (await _standing(t)).end ?? const BackEnd(null);
        // Its trouble says nothing of the refund asked for before.
        if (end.given == false) end = BackEnd(null, end.message);
        if (ask && end.given == null) end = await _toCard(t, back, again: true);
      }
      return await _settle(billId, t, back, end);
    } catch (e) {
      return BackEnd(null, '$e');
    } finally {
      _running.remove(t.id);
    }
  }

  /// A manager has looked for it, in the card account or on the slip: that
  /// counts, also while it is being looked up here. Given only when it came off
  /// for that.
  Future<BackEnd> settle(String billId, Tender t, {required bool went, required String by}) async {
    final back = _find(billId, t)?.back;
    if (back != null) await _settle(billId, t, GivingBack(id: back.id, reason: back.reason, by: by, at: back.at), BackEnd(went));
    return BackEnd(back != null && went);
  }

  Future<BackEnd> _settle(String billId, Tender t, GivingBack back, BackEnd end) async {
    if (end.given == true) {
      await _session.givenBack(billId, t, back, how: switch (t.kind) {
        'cash' => tr('Cash'),
        'giftcard' => tr('Gift card'),
        'qr' => tr('QR Pay'),
        _ => isTestTender(t) ? tr('Test card') : tr('Card'),
      });
    } else if (end.given == false) {
      await _session.givingBack(billId, t.id, null);
    }
    return end;
  }

  /// A payment the back office has a record of, before it is asked to give it
  /// back: another device may have done it, and one taken on a machine that
  /// must see the card again goes back there.
  Future<({BackEnd? end, bool machine})> _standing(Tender t) async {
    if (isStripePayment(t.reference) || t.reference!.contains(':')) return (end: null, machine: false);
    try {
      final p = await _api.payment(t.reference!);
      final gone = (p['refunded_minor'] as num?)?.toInt() ?? 0;
      return (
        end: p['state'] == 'refunded' || gone >= t.totalMinor
            ? const BackEnd(true)
            : gone > 0
                ? BackEnd(false, tr('{0} of this payment has already gone back. Take the rest of the bill, then refund it from the receipt.', [money(gone)]))
                : null,
        machine: '${p['intent_id'] ?? ''}'.startsWith('connect:'),
      );
    } on TapApiError catch (e) {
      return (end: BackEnd(false, e.message), machine: false);
    }
  }

  Future<BackEnd> _toCard(Tender t, GivingBack back, {bool again = false}) async {
    try {
      final r = await _api.giveBack(t.reference!, amountMinor: t.totalMinor, approvedBy: back.by, reason: back.reason);
      return '${r['status']}'.toLowerCase() == 'pending' ? BackEnd(null, tr('The card company is still working on this refund.')) : const BackEnd(true);
    } on TapApiError catch (e) {
      // Stripe's and Teya's words for "all of it has gone back already".
      if (e.body['code'] == 'charge_already_refunded' || e.body['left_minor'] == 0) return const BackEnd(true);
      // A "no" to the second message says nothing about the first.
      return BackEnd(again || answerLost(e) || e.body['code'] == 'idempotency_key_in_use' ? null : false, e.message);
    }
  }

  Future<BackEnd> _toGiftCard(String billId, Tender t, GivingBack back, {bool again = false}) async {
    try {
      await _api.giftCardBack(billId, amountMinor: t.totalMinor, clerk: back.by, reason: back.reason);
      return const BackEnd(true);
    } on TapApiError catch (e) {
      // Nothing of this bill is left to put back: the first message did it.
      if (again && e.status == 409) return const BackEnd(true);
      return BackEnd(again || answerLost(e) ? null : false, e.message);
    }
  }

  Future<BackEnd> _onMachine(GivingBack back, Future<PaymentOutcome?> Function(GivingBack back) show) async {
    final o = await show(back);
    return switch (o?.result) {
      PayResult.paid => const BackEnd(true),
      PayResult.declined => BackEnd(false, tr('The refund was declined. Nothing went back.')),
      PayResult.cancelled => BackEnd(false, tr('The refund was cancelled.')),
      PayResult.unavailable => BackEnd(false, o!.message),
      _ => await _machineSays(back),
    };
  }

  Future<BackEnd> _machineSays(GivingBack back) async {
    try {
      return switch ((await _api.machineRefund(back.id))['state']) {
        'paid' => const BackEnd(true),
        'failed' => BackEnd(false, tr('The refund was declined. Nothing went back.')),
        'cancelled' => BackEnd(false, tr('The refund was cancelled.')),
        _ => const BackEnd(null),
      };
    } on TapApiError catch (e) {
      return BackEnd(null, e.status == 404 ? tr('The back office does not know this refund. Look at the card machine: it shows whether the money went back.') : e.message);
    }
  }
}
