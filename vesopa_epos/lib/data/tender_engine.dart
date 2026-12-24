import 'commerce.dart';
import 'pricing_engine.dart';
import 'split_portions.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// One payment taken against a bill.
class TenderEntry {
  const TenderEntry({
    required this.kind,
    required this.amountMinor,
    this.reference,
    this.entryMode,
    this.cashbackMinor = 0,
    this.gratuityMinor = 0,
    this.cashBreakdown,
    this.holdId,
    this.saved = false,
    this.lineIds = const [],
  });

  final TenderKind kind;
  final int amountMinor;

  /// The bill's lines this payment paid for, when it was a share of a bill
  /// split by item and has been recorded (Payments.lineIds). Empty otherwise.
  final List<String> lineIds;

  /// Already recorded against the bill (2026-10-26, split bills). A share of a
  /// split bill is written to the order the moment that person has paid, so
  /// leaving the payment screen, or the till going off, cannot lose money that
  /// has been taken -- and a table reopened later starts from what is still
  /// owed. Settling the bill records only the payments that are not [saved].
  final bool saved;

  /// This payment, marked as recorded against the bill.
  TenderEntry asSaved() => TenderEntry(
        kind: kind,
        amountMinor: amountMinor,
        reference: reference,
        entryMode: entryMode,
        cashbackMinor: cashbackMinor,
        gratuityMinor: gratuityMinor,
        cashBreakdown: cashBreakdown,
        holdId: holdId,
        saved: true,
        lineIds: lineIds,
      );

  /// This payment, recorded as paying for [ids].
  TenderEntry forLines(List<String> ids) => TenderEntry(
        kind: kind,
        amountMinor: amountMinor,
        reference: reference,
        entryMode: entryMode,
        cashbackMinor: cashbackMinor,
        gratuityMinor: gratuityMinor,
        cashBreakdown: cashBreakdown,
        holdId: holdId,
        saved: saved,
        lineIds: ids,
      );

  /// The same payment for a different amount (a split share's cash, cut to
  /// what that share owed, the rest handed back as change).
  TenderEntry withAmount(int minor) => TenderEntry(
        kind: kind,
        amountMinor: minor,
        reference: reference,
        entryMode: entryMode,
        cashbackMinor: cashbackMinor,
        gratuityMinor: gratuityMinor,
        cashBreakdown: cashBreakdown,
        holdId: holdId,
        saved: saved,
        lineIds: lineIds,
      );

  /// A gift-card code, deposit reference or card auth code — whatever makes
  /// this payment traceable afterwards.
  final String? reference;

  /// For a gift card: the money reserved on it while the bill is open. Spent
  /// when the sale is recorded, given back on Undo or if the bill is left.
  /// Null for a card spent outright by a back office too old to hold.
  final String? holdId;

  /// 'terminal' | 'manual' | 'hosted' | 'native'. A manually keyed card
  /// carries different liability from a dipped one, so the receipt and the
  /// Z report must be able to tell them apart.
  final String? entryMode;

  /// Cash handed back out of the drawer at the reader's request.
  ///
  /// Cashback is added on the card machine, not on the till, so the till only
  /// learns of it from the transaction result. It has to be recorded or the
  /// drawer is short by exactly this much at cash-up with nothing to explain it.
  final int cashbackMinor;

  /// Gratuity the customer added — on the till, or at the reader.
  final int gratuityMinor;

  /// The notes counted in on the cash keys, encoded by [CashTally.encode]
  /// (`2000x2,500x1`). Null when the clerk simply keyed an amount, and for
  /// every non-cash tender.
  final String? cashBreakdown;

  /// What the card was actually charged: the amount against the bill plus
  /// anything the customer added at the machine.
  int get chargedMinor => amountMinor + cashbackMinor + gratuityMinor;

  String get label => kind.label;
}

/// How a bill is being divided between people.
enum SplitMode {
  /// Not split.
  none,

  /// Equal shares — "four ways".
  equally,

  /// A named amount at a time — "put £20 on this card".
  byAmount,

  /// Chosen items go on one share.
  byItem,
}

/// A single share of a split bill.
class SplitShare {
  const SplitShare({
    required this.index,
    required this.amountMinor,
    this.paidMinor = 0,
    this.lineIds = const [],
    this.name = '',
  });

  final int index;
  final int amountMinor;
  final int paidMinor;

  /// Who this share is, as the clerk typed it ("Carys"): on the share's bill
  /// and its key on the payment screen. Empty means "Share 2".
  final String name;

  /// "Carys", or "Share 2" when nobody named it.
  String get label => name.trim().isEmpty ? tr('Share {0}', [index + 1]) : name.trim();

  /// For [SplitMode.byItem], which basket lines this share covers.
  final List<String> lineIds;

  int get outstandingMinor => amountMinor - paidMinor;
  bool get settled => outstandingMinor <= 0;

  SplitShare withPayment(int minor) => SplitShare(
        index: index,
        amountMinor: amountMinor,
        paidMinor: paidMinor + minor,
        lineIds: lineIds,
        name: name,
      );

  SplitShare withName(String value) => SplitShare(
        index: index,
        amountMinor: amountMinor,
        paidMinor: paidMinor,
        lineIds: lineIds,
        name: value.trim(),
      );
}

/// Tracks what has been paid on a bill and what is left.
///
/// Kept separate from the pricing engine because the two answer different
/// questions: pricing decides what is *owed*, this decides what has been
/// *taken*. Splitting a bill or part-paying it never changes what the goods
/// cost, and conflating the two is how tills end up with a total that drifts
/// as tenders are added.
class TenderState {
  const TenderState({
    required this.totals,
    this.tenders = const [],
    this.splitMode = SplitMode.none,
    this.shares = const [],
    this.activeShare = 0,
  });

  final BasketTotals totals;
  final List<TenderEntry> tenders;
  final SplitMode splitMode;
  final List<SplitShare> shares;

  /// Which share the till is currently taking money for.
  final int activeShare;

  int get paidMinor => tenders.fold(0, (s, t) => s + t.amountMinor);

  /// The items on this bill that have been paid for already: those of a share
  /// of a split by item that is paid, on this screen or recorded earlier (here
  /// or on another till). Ids as the split screen names them, so a unit of a
  /// divided line is `<line id>#2`.
  ///
  /// The split screen leaves these out (Pontardawe RFC, 2026-11-23: a Hooker
  /// and a Pint of Lemonade paid for, and both still offered to split).
  Set<String> get paidLineIds {
    final live = {for (final l in totals.lines) l.id};
    bool onBill(String id) => live.contains(baseLineId(id));
    return {
      for (final t in tenders)
        for (final id in t.lineIds)
          if (onBill(id)) id,
      if (splitMode == SplitMode.byItem)
        for (final s in shares)
          if (s.settled && s.amountMinor > 0)
            for (final id in s.lineIds)
              if (onBill(id)) id,
    };
  }

  /// What is still owed on the whole bill.
  int get outstandingMinor {
    final left = totals.totalMinor - paidMinor;
    return left > 0 ? left : 0;
  }

  /// Money handed over beyond the bill — cash change owed, and only ever from
  /// cash. Overpaying a card is a refund, not change, so the till must not
  /// invite it.
  int get changeMinor {
    final over = paidMinor - totals.totalMinor;
    return over > 0 ? over : 0;
  }

  bool get settled => outstandingMinor <= 0;
  bool get isSplit => splitMode != SplitMode.none && shares.isNotEmpty;

  /// What the current share still owes, or the whole bill when not split.
  int get dueNowMinor {
    if (!isSplit) return outstandingMinor;
    if (activeShare < 0 || activeShare >= shares.length) return outstandingMinor;
    final share = shares[activeShare].outstandingMinor;
    // Never ask for more than the bill has left, even if the shares were
    // rounded up.
    return share < outstandingMinor ? share : outstandingMinor;
  }

  TenderState copyWith({
    BasketTotals? totals,
    List<TenderEntry>? tenders,
    SplitMode? splitMode,
    List<SplitShare>? shares,
    int? activeShare,
  }) =>
      TenderState(
        totals: totals ?? this.totals,
        tenders: tenders ?? this.tenders,
        splitMode: splitMode ?? this.splitMode,
        shares: shares ?? this.shares,
        activeShare: activeShare ?? this.activeShare,
      );

  /// A paid share whose items and payments have gone to a bill of their own
  /// (TableRepository.settleShareOff): its payments, from [tendersFrom] on,
  /// and the share itself leave this bill. What is left is split as before;
  /// one share left is simply the rest of the bill.
  TenderState withoutMovedShare(List<String> lineIds, {required int tendersFrom}) {
    final ids = lineIds.toSet();
    final at = shares.indexWhere(
      (s) => s.lineIds.length == ids.length && ids.containsAll(s.lineIds),
    );
    final kept = tenders.sublist(0, tendersFrom.clamp(0, tenders.length));
    if (at == -1) return copyWith(tenders: kept);
    final rest = [
      for (var i = 0; i < shares.length; i++)
        if (i != at) shares[i],
    ];
    if (rest.length < 2) {
      return TenderState(totals: totals, tenders: kept);
    }
    final renumbered = [
      for (var i = 0; i < rest.length; i++)
        SplitShare(
          index: i,
          amountMinor: rest[i].amountMinor,
          paidMinor: rest[i].paidMinor,
          lineIds: rest[i].lineIds,
          name: rest[i].name,
        ),
    ];
    final next = renumbered.indexWhere((s) => !s.settled);
    return TenderState(
      totals: totals,
      tenders: kept,
      splitMode: splitMode,
      shares: renumbered,
      activeShare: next == -1 ? 0 : next,
    );
  }

  /// The payments from [from] onwards, marked as recorded against the bill.
  TenderState markSavedFrom(int from) => copyWith(tenders: [
        for (var i = 0; i < tenders.length; i++)
          i >= from ? tenders[i].asSaved() : tenders[i],
      ]);

  /// Record a payment, crediting the active share when the bill is split.
  TenderState addTender(TenderEntry entry) {
    final updatedShares = [...shares];
    if (isSplit && activeShare >= 0 && activeShare < updatedShares.length) {
      updatedShares[activeShare] =
          updatedShares[activeShare].withPayment(entry.amountMinor);
    }

    final next = copyWith(
      tenders: [...tenders, entry],
      shares: updatedShares,
    );

    // Move to the next unsettled share automatically: the clerk has just
    // finished with this person and the queue does not wait.
    if (next.isSplit && updatedShares[activeShare].settled) {
      final nextIndex =
          updatedShares.indexWhere((s) => !s.settled, activeShare + 1);
      if (nextIndex != -1) return next.copyWith(activeShare: nextIndex);
    }
    return next;
  }

  /// Swap the last payment for a revised one.
  ///
  /// What the note keys are built on. A customer handing over a twenty and then
  /// a five has made *one* cash payment of £25, not two — the receipt has to say
  /// "2 x £20, 1 x £5" against a single line, and the drawer has to balance
  /// against a single line. So the second tap rewrites the first payment rather
  /// than adding another beside it.
  ///
  /// Deliberately not offered on a split bill. [addTender] moves to the next
  /// unsettled share when one is cleared, so a remove-then-add on a share that
  /// has just been settled would credit the revised amount to the *next* person.
  /// The callers check [isSplit] first and take a fresh tender instead.
  TenderState replaceLastTender(TenderEntry entry) {
    if (tenders.isEmpty) return addTender(entry);
    return removeLastTender().addTender(entry);
  }

  /// Undo the last payment. Used when a card is declined after the clerk has
  /// already recorded it, or a note is handed back.
  TenderState removeLastTender() {
    if (tenders.isEmpty) return this;
    final last = tenders.last;
    // A payment already recorded against the bill (a paid share of a split)
    // is a refund now, not an undo.
    if (last.saved) return this;
    final updatedShares = [...shares];
    if (isSplit && activeShare >= 0 && activeShare < updatedShares.length) {
      updatedShares[activeShare] =
          updatedShares[activeShare].withPayment(-last.amountMinor);
    }
    return copyWith(
      tenders: tenders.sublist(0, tenders.length - 1),
      shares: updatedShares,
    );
  }

  /// Take one payment off, wherever it sits. For a gift card that could not
  /// be charged at the end of a sale, which need not be the last payment.
  ///
  /// The last one is [removeLastTender]. Any other is refused on a split bill
  /// (this state is returned unchanged): shares record how much each person
  /// has paid, not which payments, so there is no telling whose it was.
  TenderState removeTenderAt(int index) {
    if (index < 0 || index >= tenders.length) return this;
    if (index == tenders.length - 1) return removeLastTender();
    if (isSplit) return this;
    return copyWith(tenders: [...tenders]..removeAt(index));
  }

  /// Divide what is outstanding into [ways] equal shares.
  ///
  /// Pennies that do not divide evenly go onto the first share rather than
  /// being dropped — four ways on £10.01 is £2.51 + £2.50 + £2.50 + £2.50,
  /// and must still add up to the bill.
  TenderState splitEqually(int ways) {
    if (ways < 2) return copyWith(splitMode: SplitMode.none, shares: const []);

    final base = outstandingMinor ~/ ways;
    final remainder = outstandingMinor - (base * ways);

    return copyWith(
      splitMode: SplitMode.equally,
      activeShare: 0,
      shares: [
        for (var i = 0; i < ways; i++)
          SplitShare(index: i, amountMinor: base + (i == 0 ? remainder : 0)),
      ],
    );
  }

  /// Named amounts, one share each, and whatever is left as a last share
  /// ("put £20 on this card", Newbridge's split by amount; owner, 2026-11-07).
  ///
  /// An amount that would take the shares past what is owed is cut to what is
  /// left, and an amount of nothing is skipped: the shares always add up to
  /// exactly what the bill still owes.
  TenderState splitByAmounts(List<int> amounts) {
    final out = <int>[];
    var left = outstandingMinor;
    for (final a in amounts) {
      if (a <= 0 || left <= 0) continue;
      final take = a < left ? a : left;
      out.add(take);
      left -= take;
    }
    if (left > 0) out.add(left);
    if (out.length < 2) return copyWith(splitMode: SplitMode.none, shares: const []);
    return copyWith(
      splitMode: SplitMode.byAmount,
      activeShare: 0,
      shares: [for (var i = 0; i < out.length; i++) SplitShare(index: i, amountMinor: out[i])],
    );
  }

  /// The shares, named as the clerk typed them; a missing name stays blank.
  TenderState namedShares(List<String> names) {
    if (names.every((n) => n.trim().isEmpty)) return this;
    return copyWith(shares: [
      for (final s in shares) s.withName(s.index < names.length ? names[s.index] : ''),
    ]);
  }

  /// The next share still to pay after the active one, or null.
  SplitShare? get nextUnpaidShare {
    if (!isSplit) return null;
    for (var i = 1; i <= shares.length; i++) {
      final s = shares[(activeShare + i) % shares.length];
      if (!s.settled) return s;
    }
    return null;
  }

  /// What one id on a share is worth.
  ///
  /// A whole line is its own net. A **portion** — `<lineId>#2`, one glass out
  /// of a round of three — is that line's net divided by its quantity, with the
  /// odd penny placed deterministically. See `split_portions.dart` for the
  /// arithmetic and for why the remainder goes where it does.
  ///
  /// Resolved here rather than in the split screen because this is the one
  /// place that decides what a share costs, and a second implementation of
  /// "what is a portion worth" is a second answer waiting to disagree with this
  /// one in front of a table.
  int valueOfId(String id, Map<String, PricedLine> byId) {
    final line = byId[baseLineId(id)];
    if (line == null) return 0;
    final index = portionIndex(id);
    if (index == 0) return line.netMinor;
    // Quantities are held as doubles because a line can be 1.5 kg; a portion is
    // only ever offered on a whole number, so rounding here is reading the
    // count rather than changing it.
    final count = line.quantity.round();
    return portionValue(line.netMinor, count < 1 ? 1 : count, index);
  }

  /// Split by putting named lines on their own shares.
  ///
  /// An id in a group may be a whole line or one portion of one — see
  /// [valueOfId]. Whichever it is, the portions of a line always add back to
  /// the line, so the shares still sum to the bill to the penny and
  /// [_apportion] needs to know nothing about any of this.
  TenderState splitByItems(List<List<String>> groups) {
    if (groups.length < 2) {
      return copyWith(splitMode: SplitMode.none, shares: const []);
    }

    final byId = {for (final l in totals.lines) l.id: l};
    final itemised = <int>[
      for (final group in groups)
        group
            .map((id) => valueOfId(id, byId))
            .fold<int>(0, (s, v) => s + v),
    ];

    // Service, and any reduction taken against the bill rather than a line, is
    // attached to nothing — so it has to be placed, and the shares have to go
    // on summing to the bill either way.
    //
    // AGAINST THE BILL AS RUNG, never against what is still owed. Money already
    // taken is not a discount: a table reopened after one person paid, or the
    // split opened again after a payment, used to spread that payment across
    // every share as if it were an offer, so a share holding a £4.50 breakfast
    // and a £2.00 tea showed £1.82 (Pontardawe RFC, 2026-11-07). What has been
    // paid stays paid on the bill; [dueNowMinor] never asks a share for more
    // than the bill still owes.
    final covered = itemised.fold<int>(0, (s, v) => s + v);

    // Items paid for already are not in any group (the split screen leaves
    // them out), and what they cost is not this split's to place. What is
    // left to place is the bill's service or offer, in proportion to what
    // these shares hold of the items: it was placed on the paid share the
    // same way when that was split off.
    final paid = paidLineIds.difference({for (final g in groups) ...g});
    final paidValue = paid.fold<int>(0, (s, id) => s + valueOfId(id, byId));
    var extra = totals.totalMinor - covered - paidValue;
    if (paidValue > 0 && covered + paidValue != 0) {
      extra = (extra * covered) ~/ (covered + paidValue);
    }
    final amounts = _apportion(itemised, extra, covered);
    if (paidValue > 0 && amounts.isNotEmpty) {
      // The paid share's part of an offer was rounded when it was taken, so
      // these can be a penny or two from what the bill still owes. Owed is
      // what has to be collected, so the pennies go on the largest share.
      final diff = outstandingMinor - amounts.fold<int>(0, (s, v) => s + v);
      if (diff != 0 && diff.abs() <= groups.length + 1) {
        var largest = 0;
        for (var i = 1; i < amounts.length; i++) {
          if (amounts[i] > amounts[largest]) largest = i;
        }
        amounts[largest] += diff;
      }
    }

    return copyWith(
      splitMode: SplitMode.byItem,
      activeShare: 0,
      shares: [
        for (var i = 0; i < groups.length; i++)
          SplitShare(index: i, amountMinor: amounts[i], lineIds: groups[i]),
      ],
    );
  }

  /// Spread [extra] across shares in proportion to what each is worth.
  ///
  /// This used to put the whole of it on share 1, which is wrong in the case
  /// that actually turns up: a table with a bill-wide offer. Table 1 carrying
  /// −£6.05 across £60.50 gave the entire discount to whoever paid first, so
  /// two people splitting the same bill down the middle paid £24.20 and
  /// £30.25 — and the till gave no reason why.
  ///
  /// Pro-rata by share value instead, decided with the venue on 2026-09-07:
  /// each share carries its portion of the offer in proportion to what it is
  /// worth. Nobody is asked to make a judgement with a table waiting, and the
  /// shares always add back to the bill.
  ///
  /// [extra] is routinely negative — a discount is the common case — and every
  /// step below is written to hold for both signs.
  static List<int> _apportion(List<int> itemised, int extra, int covered) {
    final out = [...itemised];
    if (extra == 0 || out.isEmpty) return out;

    // Nothing to be proportional *to*. Every share is worth nothing — a bill of
    // zero-priced items carrying a service charge — so there is no ratio to be
    // fair with, and it goes on the first share as it always did.
    if (covered == 0) {
      out[0] += extra;
      return out;
    }

    var handed = 0;
    for (var i = 0; i < out.length; i++) {
      // Truncating towards zero, deliberately and in both directions: this can
      // only ever hand out less than [extra] in magnitude, never more, so what
      // is left below is a remainder to place rather than an overdraft to claw
      // back off somebody who has already been quoted a figure.
      final portion = (extra * itemised[i]) ~/ covered;
      out[i] += portion;
      handed += portion;
    }

    // The pennies that would not divide, onto the largest share.
    //
    // They have to go somewhere or the split stops adding up to the bill, and
    // the largest share is where a penny is least likely to be noticed against
    // the figure it is attached to. At most one penny per share can be at
    // stake, so this is a rounding decision, not a fairness one.
    final remainder = extra - handed;
    if (remainder != 0) {
      var largest = 0;
      for (var i = 1; i < itemised.length; i++) {
        if (itemised[i] > itemised[largest]) largest = i;
      }
      out[largest] += remainder;
    }

    return out;
  }

  /// Abandon a split and go back to one bill.
  TenderState clearSplit() =>
      copyWith(splitMode: SplitMode.none, shares: const [], activeShare: 0);

  /// Select which share is being paid.
  TenderState selectShare(int index) =>
      index >= 0 && index < shares.length ? copyWith(activeShare: index) : this;

  /// Notes a UK counter will not take, so a key is never offered for one.
  ///
  /// £50 only, and it is here rather than in the venue's presets because the
  /// round-up below *manufactures* amounts: a £47 bill rounds to £50 on its own,
  /// with nothing in the settings to stop it. Dropping 5000 from the configured
  /// presets alone would leave that key appearing on exactly the bills where a
  /// clerk is most likely to press it by reflex.
  ///
  /// A venue that does take £50 notes puts 5000 back in its cash presets, and
  /// the check below lets a configured preset through — this only governs what
  /// the till invents.
  static const _notOffered = {5000};

  /// Cash rounded up to a sensible note or coin, for the quick keys.
  ///
  /// Returns only amounts above what is owed — a key offering less than the
  /// bill would take a payment the customer has not made.
  List<int> cashSuggestions(List<int> presets) {
    final due = dueNowMinor;
    if (due <= 0) return const [];

    // Exact is always offered, whatever it comes to: it is not a note the
    // customer has to have, it is the bill.
    final out = <int>{due};
    for (final preset in presets) {
      if (preset > due) out.add(preset);
    }
    // The next round pound and the next round five.
    final nextPound = ((due + 99) ~/ 100) * 100;
    if (nextPound > due && !_notOffered.contains(nextPound)) out.add(nextPound);
    final nextFive = ((due + 499) ~/ 500) * 500;
    if (nextFive > due && !_notOffered.contains(nextFive)) out.add(nextFive);

    final list = out.toList()..sort();
    return list.take(5).toList();
  }
}
