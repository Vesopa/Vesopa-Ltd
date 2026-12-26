/// The numbers on the Reports screen and the End of day, worked out from the
/// day's sales. Pure, so the same figures are tested and shown.
///
///   gross      what was rung up, before discounts
///   net        what the customers paid (gross less discounts); tips are
///              on top and counted apart, as they are the staff's
///   refunds    money handed back, beside the takings and never inside them
///   card       what bank cards paid: gift cards, points and deposits are named
///              apart, as the card machine and the back office have them
///   test       what test cards paid: no money, so in none of the others
///   cash in drawer   cash taken less cash refunded: what a count should find
library;

import 'package:flutter/foundation.dart';

import 'journal.dart';
import 'package:vesopa_go/l10n/tr.dart';

@immutable
class Slice {
  const Slice(this.label, this.minor, {this.count = 0});
  final String label;
  final int minor;
  final int count;
}

@immutable
class DayReport {
  const DayReport({
    required this.sales,
    required this.grossMinor,
    required this.discountMinor,
    required this.netMinor,
    required this.cashMinor,
    required this.cardMinor,
    required this.tipsMinor,
    required this.refundCashMinor,
    required this.refundCardMinor,
    required this.refundCount,
    required this.byCategory,
    required this.byProduct,
    required this.byClerk,
    required this.byHour,
    this.from,
    this.to,
    this.tapMinor = 0,
    this.machineMinor = 0,
    this.tipsByClerk = const {},
    this.refundsByClerk = const {},
    this.testMinor = 0,
    this.creditMinor = const {},
  });

  /// What test cards paid (a sale part paid with one: that part of it).
  final int testMinor;

  /// What was paid with a gift card, points or a deposit, by its kind.
  final Map<String, int> creditMinor;

  /// Card money by where it was read: on this device (Tap to Pay, a Dojo
  /// Pocket) or on the venue's Dojo card machine.
  final int tapMinor;
  final int machineMinor;

  /// Tips and refunds by the member of staff who took the sale.
  final Map<String, int> tipsByClerk;
  final Map<String, int> refundsByClerk;

  final int sales;
  final int grossMinor;
  final int discountMinor;
  final int netMinor;
  final int cashMinor;
  final int cardMinor;
  final int tipsMinor;
  final int refundCashMinor;
  final int refundCardMinor;
  final int refundCount;

  /// Biggest first.
  final List<Slice> byCategory;
  final List<Slice> byProduct;
  final List<Slice> byClerk;

  /// Net by hour of the day (0..23), for the shape of the day.
  final Map<int, int> byHour;
  final DateTime? from;
  final DateTime? to;

  int get refundsMinor => refundCashMinor + refundCardMinor;
  int get averageMinor => sales == 0 ? 0 : (netMinor / sales).round();
  int get cashInDrawerMinor => cashMinor - refundCashMinor;

  factory DayReport.of(List<SaleRecord> sales) {
    var gross = 0, discount = 0, net = 0, cash = 0, card = 0, tips = 0, rCash = 0, rCard = 0, rCount = 0, tap = 0, machine = 0, count = 0, test = 0;
    final tipsBy = <String, int>{};
    final refundsBy = <String, int>{};
    final credit = <String, int>{};
    final cat = <String, (int, int)>{};
    final prod = <String, (int, int)>{};
    final clerk = <String, (int, int)>{};
    final hour = <int, int>{};
    DateTime? from, to;
    for (final s in sales) {
      test += s.testMinor;
      final who = s.clerk.isEmpty ? tr('Unknown') : s.clerk;
      // Cash handed back for a test sale did leave the drawer.
      if (s.isTest) {
        for (final r in s.refunds.where((r) => r.kind == 'cash')) {
          rCount++;
          rCash += r.amountMinor;
          refundsBy.update(who, (v) => v + r.amountMinor, ifAbsent: () => r.amountMinor);
        }
        continue;
      }
      count++;
      gross += s.subtotalMinor;
      // The part a test card paid comes off, as in the back office.
      discount += s.discountMinor + s.totalMinor - s.takenMinor;
      net += s.takenMinor;
      for (final p in s.payments.where((p) => !p.test)) {
        if (p.isCredit) {
          credit.update(p.kind, (v) => v + p.amountMinor, ifAbsent: () => p.amountMinor);
        } else if (p.isCard) {
          card += p.amountMinor;
          if (p.kind == 'machine') {
            machine += p.amountMinor;
          } else {
            tap += p.amountMinor;
          }
        } else {
          cash += p.amountMinor;
        }
        tips += p.tipMinor;
        if (p.tipMinor > 0) tipsBy.update(who, (v) => v + p.tipMinor, ifAbsent: () => p.tipMinor);
      }
      for (final r in s.refunds) {
        rCount++;
        refundsBy.update(who, (v) => v + r.amountMinor, ifAbsent: () => r.amountMinor);
        if (r.kind == 'cash') {
          rCash += r.amountMinor;
        } else {
          rCard += r.amountMinor;
        }
      }
      for (final l in s.lines) {
        final c = l.category.isEmpty ? tr('Other') : l.category;
        final a = cat[c] ?? (0, 0);
        cat[c] = (a.$1 + l.totalMinor, a.$2 + l.quantity);
        final b = prod[l.name] ?? (0, 0);
        prod[l.name] = (b.$1 + l.totalMinor, b.$2 + l.quantity);
      }
      final k = clerk[who] ?? (0, 0);
      clerk[who] = (k.$1 + s.takenMinor, k.$2 + 1);
      hour[s.at.hour] = (hour[s.at.hour] ?? 0) + s.takenMinor;
      if (from == null || s.at.isBefore(from)) from = s.at;
      if (to == null || s.at.isAfter(to)) to = s.at;
    }
    List<Slice> sorted(Map<String, (int, int)> m) =>
        [for (final e in m.entries) Slice(e.key, e.value.$1, count: e.value.$2)]..sort((a, b) => b.minor.compareTo(a.minor));
    return DayReport(
      sales: count,
      grossMinor: gross,
      discountMinor: discount,
      netMinor: net,
      cashMinor: cash,
      cardMinor: card,
      tipsMinor: tips,
      refundCashMinor: rCash,
      refundCardMinor: rCard,
      refundCount: rCount,
      byCategory: sorted(cat),
      byProduct: sorted(prod),
      byClerk: sorted(clerk),
      byHour: hour,
      from: from,
      to: to,
      tapMinor: tap,
      machineMinor: machine,
      tipsByClerk: tipsBy,
      refundsByClerk: refundsBy,
      testMinor: test,
      creditMinor: credit,
    );
  }
}
