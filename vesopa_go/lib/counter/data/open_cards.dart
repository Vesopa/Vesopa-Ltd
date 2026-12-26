/// Card payments this device asked for and has not heard the end of.
///
/// Written down before the card is asked for and crossed out once the answer
/// is known and on the bill, so a payment that ended while its page, or the
/// whole app, was gone is found again when the bill is next opened to pay
/// (pay_page.dart). While one is here, another card payment on its bill is
/// asked about first: the customer may already have paid.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/models.dart';
import '../../data/session.dart';
import '../../l10n/tr.dart';
import '../../payments/payment_check.dart';
import '../../payments/payment_service.dart';
import 'journal.dart';
import 'lite_state.dart';

class OpenCard {
  const OpenCard({
    required this.ask,
    required this.ref,
    required this.billId,
    required this.amountMinor,
    this.tipMinor = 0,
    required this.via,
    this.items = const {},
    this.clerk = '',
    this.known = false,
    required this.at,
  });

  factory OpenCard.fromJson(Map<String, dynamic> j) => OpenCard(
        ask: '${j['ask']}',
        ref: '${j['ref']}',
        billId: '${j['bill']}',
        amountMinor: (j['amount'] as num).toInt(),
        tipMinor: (j['tip'] as num? ?? 0).toInt(),
        via: '${j['via']}',
        items: {for (final e in (j['items'] as Map? ?? const {}).entries) '${e.key}': (e.value as num).toInt()},
        clerk: '${j['clerk'] ?? ''}',
        known: j['known'] == true,
        at: DateTime.parse('${j['at']}'),
      );

  /// The id it was asked for with ([PayControl.askId]).
  final String ask;

  /// How to look it up (payment_check.dart).
  final String ref;
  final String billId;

  /// Towards the bill; the tip is on top.
  final int amountMinor;
  final int tipMinor;
  final String via;

  /// The items it pays for, of a bill split by item.
  final Map<String, int> items;
  final String clerk;

  /// Whether the server said it has it.
  final bool known;
  final DateTime at;

  Map<String, Object?> toJson() => {
        'ask': ask, 'ref': ref, 'bill': billId, 'amount': amountMinor, 'tip': tipMinor, 'via': via,
        'items': items, 'clerk': clerk, 'known': known, 'at': at.toIso8601String(),
      };

  int get totalMinor => amountMinor + tipMinor;

  /// The payment on the bill once it is paid, known by [paymentId].
  Tender tender(String paymentId) => Tender(
        id: paymentId,
        amountMinor: amountMinor,
        tipMinor: tipMinor,
        kind: via,
        at: DateTime.now(),
        clerk: clerk,
        // On the bill QR Pay's are known by qr:<the payment's own id>.
        reference: via == 'qr' ? paymentId.replaceFirst('qr-', 'qr:') : paymentId);
}

/// How a card payment stands: null [outcome] when nobody could say.
class CardEnd {
  const CardEnd(this.card, this.outcome, {this.onBill = false, this.sale});
  final OpenCard card;
  final PaymentOutcome? outcome;

  /// Paid, and on its bill. Paid and not: the bill was closed some other way.
  final bool onBill;

  /// The sale it closed.
  final SaleRecord? sale;

  bool get paid => outcome?.paid ?? false;
  bool get uncertain => outcome == null || outcome!.result == PayResult.uncertain;
}

final openCardsProvider = NotifierProvider<OpenCards, List<OpenCard>>(OpenCards.new);

class OpenCards extends Notifier<List<OpenCard>> {
  static const _key = 'go_open_card_payments';

  /// Payments being followed now: their end comes by itself, and looking one
  /// up could call it off under the customer's card.
  final _following = <String>{};
  bool isRunning(OpenCard c) => _following.contains(c.ask);

  Future<void>? _loaded;

  @override
  List<OpenCard> build() => const [];

  /// What was written down before the app was last closed.
  Future<void> load() => _loaded ??= _load();

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance().timeout(const Duration(seconds: 2));
      final had = [for (final j in jsonDecode(p.getString(_key) ?? '[]') as List) OpenCard.fromJson(Map<String, dynamic>.from(j as Map))];
      // A week on, the venue has settled it some other way.
      final recent = had.where((c) => DateTime.now().difference(c.at).inDays < 7 && !state.any((s) => s.ask == c.ask));
      state = [...recent, ...state];
    } catch (_) {
      // Nothing to read: nothing is known to be open.
    }
  }

  List<OpenCard> of(String billId) => [for (final c in state) if (c.billId == billId) c];

  Future<void> _put(OpenCard card) {
    state = [for (final c in state) if (c.ask != card.ask) c, card];
    return _save();
  }

  void _remove(OpenCard card) {
    if (!state.any((c) => c.ask == card.ask)) return;
    state = [for (final c in state) if (c.ask != card.ask) c];
    unawaited(_save());
  }

  /// Trouble writing it down never stops a payment.
  Future<void> _save() async {
    try {
      await load();
      final p = await SharedPreferences.getInstance().timeout(const Duration(seconds: 2));
      await p.setString(_key, jsonEncode(state)).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  /// Takes a card payment towards [billId] with [take] and sees it through,
  /// whether or not the page that asked is still open: written down before
  /// the card is asked for, on the bill the moment it is paid, and crossed out
  /// when its end is certain. Null when nothing was taken and [take] has said
  /// so itself (it answers null).
  Future<CardEnd?> follow({
    required String billId,
    required int amountMinor,
    int tipMinor = 0,
    required String via,
    Map<String, int> items = const {},
    required PayControl control,
    required Future<PaymentOutcome?> Function() take,
  }) async {
    final at = DateTime.now();
    final office = ref.read(apiProvider).office;
    final clerk = ref.read(tapProvider).clerk?.name ?? '';
    OpenCard as(String ref, {bool known = false}) => OpenCard(
        ask: control.askId, ref: ref, billId: billId, amountMinor: amountMinor, tipMinor: tipMinor, via: via, items: items, clerk: clerk, known: known, at: at);
    OpenCard? card;
    control.onRef = (ref, {required known}) => _put(card = as(ref, known: known));
    _following.add(control.askId);
    PaymentOutcome? outcome;
    try {
      outcome = await take();
    } catch (e) {
      // [PayControl.onRef] comes before anything is sent: without it, nothing was.
      outcome = card == null
          ? PaymentOutcome(PayResult.unavailable, message: tr('The payment could not start ({0}). Nothing was taken.', [e]))
          : PaymentOutcome(PayResult.uncertain, message: tr('The payment stopped unexpectedly ({0}). Check it before taking it again.', [e]));
    } finally {
      _following.remove(control.askId);
    }
    if (card != null && _elsewhere(office)) return CardEnd(card!, notKnown(card!.ref));
    if (outcome == null) {
      if (card != null) _remove(card!);
      return null;
    }
    if (outcome.result == PayResult.uncertain && card == null) await _put(card = as(outcome.paymentId ?? ''));
    return _settle(card ?? as(outcome.paymentId ?? ''), outcome);
  }

  /// Look-ups running now: asked for twice, it is one question and one answer.
  final _looking = <String, Future<CardEnd>>{};

  /// The device has gone to another venue since [office]. A payment asked for
  /// there stays written down: its bill is put away with the venue, and only
  /// that back office can say how it ended.
  bool _elsewhere(String? office) => ref.read(apiProvider).office != office;

  /// What became of [card], looked up and, when it is certain, settled.
  Future<CardEnd> check(OpenCard card) => _looking[card.ask] ??= _check(card).whenComplete(() {
        _looking.remove(card.ask);
      });

  Future<CardEnd> _check(OpenCard card) async {
    if (card.ref.isEmpty || isRunning(card)) return CardEnd(card, null);
    // Teya's own software has to be running before it can be asked.
    if (card.ref.startsWith(teyaSdkPrefix)) await ref.read(paymentsProvider).whyUnavailable();
    final office = ref.read(apiProvider).office;
    final outcome = await lookUpPayment(ref.read(apiProvider), card.ref, known: card.known);
    return _elsewhere(office) ? CardEnd(card, null) : _settle(card, outcome);
  }

  CardEnd _settle(OpenCard card, PaymentOutcome? outcome) {
    final end = outcome != null && outcome.paid
        ? _paid(card, outcome)
        : CardEnd(card, outcome);
    if (!end.uncertain) _remove(card);
    return end;
  }

  CardEnd _paid(OpenCard card, PaymentOutcome outcome) {
    final put = putOnBill(card.billId, card.tender(outcome.paymentId ?? card.ref), items: card.items);
    return CardEnd(card, outcome, onBill: put.done, sale: put.sale);
  }

  /// Puts [tender] on [billId], once, and files the sale if that closes it.
  /// Not done: the bill is not here any more and never had this payment.
  ({bool done, SaleRecord? sale}) putOnBill(String billId, Tender tender, {Map<String, int> items = const {}, int change = 0}) {
    final bill = ref.read(tapProvider).bills[billId];
    if (bill == null) {
      final filed = ref
          .read(journalProvider)
          .sales
          .where((s) => s.id == billId && tender.reference != null && s.payments.any((p) => p.reference == tender.reference))
          .firstOrNull;
      return (done: filed != null, sale: filed);
    }
    if (bill.tenders.any((t) => t.id == tender.id)) return (done: true, sale: null);
    final closes = bill.dueMinor - tender.amountMinor <= 0;
    final paid = bill.copyWith(tenders: [...bill.tenders, tender]);
    // Filed before the tender closes the bill, so the record has the change.
    final rec = closes
        ? ref.read(journalProvider.notifier).record(paid, categoryNames: categoryNames(ref.read(tapProvider)), changeMinor: change)
        : null;
    ref.read(tapProvider.notifier).addTender(billId, tender, items: items);
    if (rec != null && ref.read(currentSaleProvider) == billId) ref.read(currentSaleProvider.notifier).finished();
    return (done: true, sale: rec);
  }
}
