import 'commerce.dart';

/// A basket line as the pricing engine sees it.
class PricedLine {
  const PricedLine({
    required this.id,
    required this.pluid,
    required this.name,
    required this.quantity,
    required this.unitPriceMinor,
    this.taxPercentage = 0,
    this.department,
    this.group,
    this.note,
    this.discountMinor = 0,
    this.lineDiscountMinor = 0,
    this.promotionName,
    this.promotionId,
    this.addedBy,
    this.addedAt,
    this.parentLineId,
  });

  final String id;
  final int pluid;
  final String name;
  final double quantity;
  final int unitPriceMinor;
  final double taxPercentage;
  final String? department;
  final String? group;
  final String? note;

  /// The line this one modifies, or null when it is an item in its own right.
  ///
  /// Carried through from the order line so the check can show a modifier under
  /// the item it belongs to. The pricing engine itself does not care: a
  /// modifier is priced, discounted and taxed exactly like anything else, which
  /// is the whole reason it is a line rather than a note.
  final String? parentLineId;

  /// What the promotion took off this line. Always positive.
  final int discountMinor;

  /// What the CLERK took off this line by hand, from the line editor.
  ///
  /// Separate from [discountMinor], which is an automatic offer. The two are
  /// different money with different reasons, and a receipt that lumped them
  /// together could not tell a customer which of the two they were given.
  ///
  /// It used to reach `orders.total_minor` and nothing else -- so a clerk
  /// taking a pound off a line reduced the figure on the Pay key and the
  /// customer was still charged the full amount at the payment screen. See the
  /// header of this patch.
  final int lineDiscountMinor;
  final String? promotionName;
  final int? promotionId;

  /// Who put this item on the bill, and when. Carried through pricing untouched
  /// so the check view can group a parked table's items by the person who served
  /// them. Null on a venue that does not use staff sign-on.
  final String? addedBy;
  final DateTime? addedAt;

  /// Before any offer.
  int get grossMinor => (unitPriceMinor * quantity).round();

  /// What the customer actually pays for this line.
  ///
  /// Clamped at zero: an offer and a keyed discount that together came to more
  /// than the line is worth would otherwise make the line pay the customer.
  int get netMinor =>
      (grossMinor - discountMinor - lineDiscountMinor).clamp(0, grossMinor);

  bool get discounted => discountMinor > 0 || lineDiscountMinor > 0;

  PricedLine withDiscount({
    required int discountMinor,
    String? promotionName,
    int? promotionId,
  }) =>
      PricedLine(
        id: id,
        pluid: pluid,
        name: name,
        quantity: quantity,
        unitPriceMinor: unitPriceMinor,
        taxPercentage: taxPercentage,
        department: department,
        group: group,
        note: note,
        discountMinor: discountMinor,
        lineDiscountMinor: lineDiscountMinor,
        promotionName: promotionName,
        promotionId: promotionId,
        addedBy: addedBy,
        addedAt: addedAt,
        parentLineId: parentLineId,
      );
}

/// The full money picture for a bill, in the order it appears on a receipt.
class BasketTotals {
  const BasketTotals({
    required this.lines,
    required this.grossMinor,
    required this.promoMinor,
    required this.dealMinor,
    required this.lineDiscountMinor,
    required this.manualDiscountMinor,
    this.customerDiscountMinor = 0,
    required this.voucherMinor,
    required this.pointsMinor,
    required this.gratuityMinor,
    required this.totalMinor,
    required this.taxMinor,
    this.gratuityBp = 0,
    this.appliedPromotions = const [],
  });

  final List<PricedLine> lines;

  /// Goods at full price.
  final int grossMinor;

  /// Taken off by automatic offers.
  final int promoMinor;

  /// Taken off by the venue's mix & match deals -- "2 Cocktails for £16".
  ///
  /// Its own figure rather than folded into [promoMinor] because the two come
  /// from different pages of the back office and a manager reading a receipt
  /// needs to see which one fired.
  final int dealMinor;

  /// Taken off individual lines by the clerk, added up.
  final int lineDiscountMinor;

  /// Taken off by the clerk.
  final int manualDiscountMinor;

  /// The attached customer's standing entitlement — a staff rate, a member's
  /// 10%. Held apart from [manualDiscountMinor] so the receipt can say *why*
  /// the bill is lower; a clerk who cannot see the loyalty discount land
  /// reasonably concludes it is broken.
  final int customerDiscountMinor;

  final int voucherMinor;
  final int pointsMinor;
  final int gratuityMinor;
  final int gratuityBp;

  /// What the customer owes.
  final int totalMinor;

  /// VAT already inside [totalMinor].
  final int taxMinor;

  final List<String> appliedPromotions;

  /// Everything taken off, for the "you saved" line.
  int get savedMinor =>
      promoMinor +
      dealMinor +
      lineDiscountMinor +
      manualDiscountMinor +
      customerDiscountMinor +
      voucherMinor +
      pointsMinor;

  /// Goods after discounts but before service — what gratuity is charged on,
  /// and what loyalty points are earned on.
  int get netGoodsMinor =>
      grossMinor -
      promoMinor -
      dealMinor -
      lineDiscountMinor -
      manualDiscountMinor -
      customerDiscountMinor;

  static const empty = BasketTotals(
    lines: [],
    grossMinor: 0,
    promoMinor: 0,
    dealMinor: 0,
    lineDiscountMinor: 0,
    manualDiscountMinor: 0,
    voucherMinor: 0,
    pointsMinor: 0,
    gratuityMinor: 0,
    totalMinor: 0,
    taxMinor: 0,
  );
}

/// Applies promotions and works out what a bill comes to.
///
/// Deliberately pure and synchronous: the sale screen re-prices on every tap,
/// so this must be cheap and must never depend on the network. Offers are
/// fetched once and cached by [CommerceRepository]; this only decides how they
/// land on a particular basket.
///
/// Order of operations matters and is fixed:
///   goods → line offers → mix & match deals → the clerk's line discounts →
///   whole-sale offers → manual discount → customer discount → voucher →
///   points → gratuity.
///
/// THIS IS THE ONLY PLACE A BILL IS TOTALLED. It was not: `recalculate` in
/// order_repository.dart used to work out its own answer, applying deals and
/// line discounts that this engine had never heard of while missing the
/// promotions this engine applied. The venue filmed the result — a check panel
/// reading 31.77 beside a Pay key reading 30.80 on the same bill. Anything
/// that needs to know what a bill comes to asks here.
/// Gratuity is charged on the discounted goods, never on the pre-discount
/// price, and never on the voucher or points already taken off — charging
/// service on money the customer did not spend is the kind of error that ends
/// up in a complaint.
class PricingEngine {
  const PricingEngine({this.promotions = const [], this.now});

  final List<Promotion> promotions;

  /// Injectable for tests, so a happy-hour offer can be exercised without
  /// waiting for 5pm.
  final DateTime? now;

  DateTime get _now => now ?? DateTime.now();

  /// Prices a basket.
  ///
  /// [manualDiscountMinor], [voucherMinor] and [pointsMinor] are what the
  /// clerk has already agreed; this clamps them so the bill can never go
  /// below zero however they combine.
  ///
  /// [dealMinor] is what the venue's mix & match deals save on this basket,
  /// from `MixMatchEngine.apply`. It is REQUIRED rather than defaulted, and
  /// that is the guard: a caller that quietly passed nothing is exactly how
  /// the payment screen came to charge a customer who had earned "2 Cocktails
  /// for £16" the full price for both. A basket with no deals passes 0 and
  /// says so.
  BasketTotals price(
    List<PricedLine> rawLines, {
    required int dealMinor,
    int manualDiscountMinor = 0,
    int customerDiscountMinor = 0,
    int voucherMinor = 0,
    int pointsMinor = 0,
    int gratuityBp = 0,
    bool gratuityApplies = false,
  }) {
    // Highest priority first, so a specific offer beats a general one.
    final ranked = [...promotions]
      ..sort((a, b) => b.priority.compareTo(a.priority));

    // An item keeps the offers that were on when it was rung (owner,
    // 2026-12-08): a drink rung at 18:50 in a happy hour to 19:00 keeps its
    // happy-hour price when the bill is paid at 19:10. A whole-sale offer is
    // judged at the time the bill's first item was rung. Lines with no ring
    // time (none from this till) are judged now.
    DateTime? billStart;
    for (final l in rawLines) {
      final at = l.addedAt;
      if (at != null && (billStart == null || at.isBefore(billStart))) {
        billStart = at;
      }
    }
    final live = ranked
        .where((p) => p.activeAt(p.scope == 'order' ? billStart ?? _now : _now))
        .toList();

    final gross = rawLines.fold<int>(0, (s, l) => s + l.grossMinor);

    final priced = <PricedLine>[];
    final applied = <String>{};

    for (final line in rawLines) {
      var best = 0;
      Promotion? bestPromo;
      final rungAt = line.addedAt ?? _now;

      for (final promo in ranked) {
        if (promo.scope == 'order') continue; // handled after the lines
        if (!promo.activeAt(rungAt)) continue;
        if (!promo.covers(
          pluid: line.pluid,
          department: line.department,
          group: line.group,
        )) {
          continue;
        }
        if (promo.minSpendMinor > 0 && gross < promo.minSpendMinor) continue;

        final discount = _discountFor(promo, line);
        // Best-for-the-customer wins among non-stacking offers. Two 10%
        // promotions on one item is a pricing mistake, not a double discount.
        if (discount > best) {
          best = discount;
          bestPromo = promo;
        }
      }

      if (bestPromo != null && best > 0) {
        applied.add(bestPromo.name);
        priced.add(line.withDiscount(
          discountMinor: best,
          promotionName: bestPromo.name,
          promotionId: bestPromo.id,
        ));
      } else {
        priced.add(line);
      }
    }

    var promoTotal = priced.fold<int>(0, (s, l) => s + l.discountMinor);

    /*
     * Mix & match, and the clerk's own per-line reductions.
     *
     * Both come off the goods before any whole-sale percentage, because both
     * are reductions to what the items cost rather than to what the bill
     * comes to: "10% off the bill" means ten per cent of what is actually
     * being charged for the drinks, and charging it on a price the customer is
     * not paying would take off more than the offer promises.
     *
     * Clamped against what is left at each step, so no combination can drive
     * the goods below nothing and come back as change owed.
     */
    final deal = dealMinor.clamp(0, gross - promoTotal);
    final keyed = priced
        .fold<int>(0, (s, l) => s + l.lineDiscountMinor)
        .clamp(0, gross - promoTotal - deal);

    // Whole-sale offers, applied to what is left after line offers, deals and
    // anything the clerk took off by hand.
    final afterLines = gross - promoTotal - deal - keyed;
    var wholeSaleApplied = false;
    for (final promo in live.where((p) => p.scope == 'order')) {
      if (promo.minSpendMinor > 0 && afterLines < promo.minSpendMinor) continue;
      // A second whole-sale offer only joins one that stacks, and only if it
      // stacks itself: "Can combine with other offers" unticked means it does
      // not combine, whichever of the two ranks higher.
      if (wholeSaleApplied && !promo.stackable) continue;
      // What is left on the bill at this point. A second stacking 10% is ten
      // per cent of what the first left, not of the bill before it.
      final headroom = gross - promoTotal - deal - keyed;
      final discount = switch (promo.kind) {
        'percent' => (headroom * promo.value / 1000).round(),
        'amount' => promo.value,
        _ => 0,
      };
      if (discount > 0) {
        // Never take off more than is left on the bill at this point.
        promoTotal += discount.clamp(0, headroom);
        applied.add(promo.name);
        wholeSaleApplied = true;
        // Only the best whole-sale offer applies unless it stacks.
        if (!promo.stackable) break;
      }
    }
    promoTotal = promoTotal.clamp(0, gross - deal - keyed);

    // Each reduction is clamped against what is actually left, so the running
    // total cannot pass through zero and come back as change owed.
    var remaining = gross - promoTotal - deal - keyed;
    final manual = manualDiscountMinor.clamp(0, remaining);
    remaining -= manual;
    // The customer's standing discount sits with the manual one: both are
    // reductions on the goods, before vouchers and points are spent against
    // what is left.
    final customer = customerDiscountMinor.clamp(0, remaining);
    remaining -= customer;
    final voucher = voucherMinor.clamp(0, remaining);
    remaining -= voucher;
    final points = pointsMinor.clamp(0, remaining);
    remaining -= points;

    final gratuity = gratuityApplies && gratuityBp > 0
        ? TenderSettings.gratuityOn(remaining, gratuityBp)
        : 0;

    final total = remaining + gratuity;

    // VAT is inside the price. It is apportioned across the *discounted* line
    // values: a discount reduces the VAT due with it, so working it out from
    // the gross would over-report tax.
    var tax = 0;
    // Every reduction on the bill as a whole is shared out across the lines
    // by what each line is worth after its own offer and keyed discount
    // (`netMinor` has both off already): the deal, the whole-sale offers, the
    // clerk's and the customer's discounts, a voucher and points.
    //
    // The whole-sale offers were left out (bug hunt 2026-12-10, id 14): "10%
    // off the bill" on a £100.00 line at 20% charged £90.00 and declared
    // £16.67 of VAT instead of £15.00, on every bill with such an offer.
    final lineOffers = priced.fold<int>(0, (s, l) => s + l.discountMinor);
    final wholeSale = (promoTotal - lineOffers).clamp(0, promoTotal);
    final shared = deal + wholeSale + manual + customer + voucher + points;
    final base = priced.fold<int>(0, (s, l) => s + l.netMinor);
    for (final line in priced) {
      if (line.taxPercentage <= 0) continue;
      // This line's share of the reductions on the bill as a whole.
      final share = base <= 0 ? 0 : (shared * line.netMinor / base).round();
      final taxable = line.netMinor - share;
      if (taxable <= 0) continue;
      tax += (taxable - taxable / (1 + line.taxPercentage / 100)).round();
    }

    return BasketTotals(
      lines: priced,
      grossMinor: gross,
      promoMinor: promoTotal,
      dealMinor: deal,
      lineDiscountMinor: keyed,
      manualDiscountMinor: manual,
      customerDiscountMinor: customer,
      voucherMinor: voucher,
      pointsMinor: points,
      gratuityMinor: gratuity,
      gratuityBp: gratuityApplies ? gratuityBp : 0,
      totalMinor: total,
      taxMinor: tax,
      appliedPromotions: applied.toList(),
    );
  }

  /// What one promotion is worth on one line.
  int _discountFor(Promotion promo, PricedLine line) {
    final qty = line.quantity;
    final gross = line.grossMinor;

    switch (promo.kind) {
      case 'percent':
        return (gross * promo.value / 1000).round();

      case 'amount':
        // Per unit, so "50p off" on three items is £1.50.
        return (promo.value * qty).round().clamp(0, gross);

      case 'fixed_price':
        final deal = (promo.value * qty).round();
        return (gross - deal).clamp(0, gross);

      case 'multibuy':
        // "3 for £10": every complete group of `buy_qty` is charged the deal
        // price; the remainder stays at full price.
        if (promo.buyQty <= 0 || qty < promo.buyQty) return 0;
        final groups = qty ~/ promo.buyQty;
        final normal = (line.unitPriceMinor * promo.buyQty * groups).round();
        final deal = promo.dealPriceMinor * groups;
        return (normal - deal).clamp(0, gross);

      case 'bogof':
        // "Buy 2 get 1 free": the cheapest items in each complete group are
        // free. Lines are single-product here, so that is `free_qty` units.
        if (promo.buyQty <= 0 || promo.freeQty <= 0) return 0;
        final blockSize = promo.buyQty + promo.freeQty;
        if (qty < blockSize) return 0;
        final blocks = qty ~/ blockSize;
        return (line.unitPriceMinor * promo.freeQty * blocks)
            .round()
            .clamp(0, gross);

      default:
        return 0;
    }
  }

  /// The products on [lines] that a line offer discounts right now.
  ///
  /// Mix & match leaves these out, so one item is never discounted by an
  /// offer and a deal both.
  Set<int> promotedPlus(List<PricedLine> lines) => {
        for (final l in price(lines, dealMinor: 0).lines)
          if (l.discountMinor > 0) l.pluid,
      };

  /// The badge to paint on a product button, if any offer covers it now.
  Promotion? badgeFor({
    required int pluid,
    String? department,
    String? group,
  }) {
    final live = promotions
        .where((p) =>
            p.activeAt(_now) &&
            (p.badgeText?.isNotEmpty ?? false) &&
            p.covers(pluid: pluid, department: department, group: group))
        .toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));
    return live.isEmpty ? null : live.first;
  }
}

/// The points actually spent on a redemption the bill clamped.
///
/// [points] were put on the bill worth [valueMinor]; [offMinor] is what the
/// bill finally took off for them, which a discount keyed afterwards can make
/// smaller. The customer gives up the same share of the points, to five
/// decimals, never more than they chose (bug hunt 2026-12-10, id 73).
double redeemedPointsFor(
  double points, {
  required int valueMinor,
  required int offMinor,
}) {
  if (points <= 0 || offMinor <= 0) return 0;
  if (valueMinor <= 0 || offMinor >= valueMinor) return points;
  final scaled = points * offMinor / valueMinor;
  return (scaled * 100000).round() / 100000;
}
