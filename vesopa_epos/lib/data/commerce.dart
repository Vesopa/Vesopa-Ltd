import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'customer_repository.dart' show parseMembershipDay;
import 'lan/lan_link.dart' show LanUnavailable;
import 'lan/offline_ledger.dart' show LedgerRefused;
import 'lan/offline_money.dart';
import 'loyalty_schemes.dart';

export 'loyalty_schemes.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Money the till can take, beyond cash and card.
///
/// A gift card and a deposit are *held* money — the venue already has it, so
/// redeeming reduces what is left to pay without taking anything new. A
/// voucher and loyalty points are *discounts* — they reduce the bill itself.
/// The distinction decides what appears on the receipt and in the Z report,
/// so it is modelled explicitly rather than lumped into one "other" tender.
enum TenderKind {
  cash,
  card,
  manualCard,
  giftCard,
  voucher,
  deposit,
  points,
  account;

  String get label => switch (this) {
        TenderKind.cash => tr('Cash'),
        TenderKind.card => tr('Card'),
        TenderKind.manualCard => tr('Manual card'),
        TenderKind.giftCard => tr('Gift Card'),
        TenderKind.voucher => tr('Voucher'),
        TenderKind.deposit => tr('Deposit'),
        TenderKind.points => tr('Points'),
        TenderKind.account => tr('On account'),
      };

  /// What goes in the `method` column, and therefore on the receipt.
  String get method => switch (this) {
        TenderKind.manualCard => 'card',
        TenderKind.giftCard => 'giftcard',
        _ => name.toLowerCase(),
      };
}

/// How the venue takes money: gratuity rules and the quick keys.
class TenderSettings {
  const TenderSettings({
    this.gratuityEnabled = true,
    this.gratuityMode = 'prompt',
    this.gratuityPresets = const [5.0, 10.0, 12.5, 15.0, 20.0],
    this.gratuityDefaultBp = 125,
    this.gratuityRemovable = true,
    this.gratuityMinCovers = 0,
    this.cashPresets = const [500, 1000, 2000],
    this.cashQuickRound = true,
    this.allowPartialCard = true,
    this.allowSplitBill = true,
    this.allowEmptyPay = false,
    this.manualViaDojo = false,
    this.manualConfirm = false,
    this.allowCashback = false,
    this.displayCardResult = true,
  });

  final bool gratuityEnabled;

  /// 'off' | 'prompt' | 'auto'
  final String gratuityMode;

  /// Percentages offered as buttons.
  final List<double> gratuityPresets;

  /// Tenths of a percent: 12.5% is 125. Integer maths keeps it exact.
  final int gratuityDefaultBp;
  final bool gratuityRemovable;
  final int gratuityMinCovers;

  final List<int> cashPresets;
  final bool cashQuickRound;
  final bool allowPartialCard;
  final bool allowSplitBill;

  /// Pay opens the payment screen on an empty check, and an amount keyed
  /// there is rung up as a Quick sale.
  final bool allowEmptyPay;

  /// Manual card goes through Dojo's keyed payment. Off (the default), the
  /// key records a card payment taken on a separate card machine, with
  /// nothing sent to Dojo.
  final bool manualViaDojo;

  /// Ask before saving a manual card taken on a separate machine. Off by
  /// default (2026-10-26, Nicki): the key saves it at once.
  final bool manualConfirm;

  /// A Cashback key beside Card (back office › Tender settings, off by
  /// default): it asks how much and sends it to the card machine with the
  /// sale. Card on its own still goes straight to the machine.
  final bool allowCashback;

  /// Show the card payment on the customer display (back office › Tender
  /// settings, on by default). Off: the display keeps showing the bill and a
  /// decline stays between the clerk and the customer (Nicki, 2026-10-15).
  final bool displayCardResult;

  bool get autoGratuity => gratuityEnabled && gratuityMode == 'auto';
  bool get promptGratuity => gratuityEnabled && gratuityMode == 'prompt';

  /// Whether an automatic service charge applies to a table of [covers].
  bool autoAppliesTo(int? covers) {
    if (!autoGratuity) return false;
    if (gratuityMinCovers <= 0) return true;
    return (covers ?? 0) >= gratuityMinCovers;
  }

  /// Gratuity on [baseMinor] at [bp] tenths of a percent.
  static int gratuityOn(int baseMinor, int bp) =>
      (baseMinor * bp / 1000).round();

  static bool _flag(Object? v) => v == 1 || v == true || v == '1';

  static List<double> _percents(Object? v) {
    final text = (v as String?) ?? '';
    return text
        .split(',')
        .map((s) => double.tryParse(s.trim()))
        .whereType<double>()
        .toList();
  }

  static List<int> _amounts(Object? v) {
    final text = (v as String?) ?? '';
    return text
        .split(',')
        .map((s) => int.tryParse(s.trim()))
        .whereType<int>()
        .toList();
  }

  factory TenderSettings.fromJson(Map<String, dynamic> j) {
    final presets = _percents(j['gratuity_presets']);
    final cash = _amounts(j['cash_presets']);
    return TenderSettings(
      gratuityEnabled: _flag(j['gratuity_enabled']),
      gratuityMode: j['gratuity_mode'] as String? ?? 'prompt',
      // Fall back rather than showing a keypad with no keys on it.
      gratuityPresets:
          presets.isEmpty ? const [5.0, 10.0, 12.5, 15.0, 20.0] : presets,
      gratuityDefaultBp: (j['gratuity_default_bp'] as num?)?.toInt() ?? 125,
      gratuityRemovable: _flag(j['gratuity_removable']),
      gratuityMinCovers: (j['gratuity_min_covers'] as num?)?.toInt() ?? 0,
      cashPresets: cash.isEmpty ? const [500, 1000, 2000] : cash,
      cashQuickRound: _flag(j['cash_quick_round']),
      allowPartialCard: _flag(j['allow_partial_card']),
      allowSplitBill: _flag(j['allow_split_bill']),
      allowEmptyPay: _flag(j['allow_empty_pay']),
      manualViaDojo: _flag(j['allow_manual_dojo']),
      manualConfirm: _flag(j['allow_manual_confirm']),
      allowCashback: _flag(j['allow_cashback']),
      // Absent from an older server: shown, as before.
      displayCardResult: j['allow_display_card_result'] == null || _flag(j['allow_display_card_result']),
    );
  }
}

/// An offer that can reduce a line or a whole sale.
class Promotion {
  const Promotion({
    required this.id,
    required this.name,
    required this.kind,
    this.value = 0,
    this.buyQty = 0,
    this.freeQty = 0,
    this.dealPriceMinor = 0,
    this.scope = 'product',
    this.scopeValue,
    this.minSpendMinor = 0,
    this.daysOfWeek = '1111111',
    this.startTime,
    this.endTime,
    this.badgeText,
    this.badgeColour = '#d81b60',
    this.stackable = false,
    this.priority = 0,
    this.products = const [],
    this.startsOn,
    this.endsOn,
  });

  final int id;
  final String name;

  /// The first and last day the offer runs, as yyyy-mm-dd, or null for no
  /// limit. The server sends only offers live on the day it is asked, but a
  /// till left on overnight keeps that list: checked here as well, so an offer
  /// whose last day was yesterday stops at midnight.
  final String? startsOn;
  final String? endsOn;

  /// 'percent' | 'amount' | 'fixed_price' | 'multibuy' | 'bogof'
  final String kind;

  /// percent: tenths of a percent. amount/fixed_price: minor units.
  final int value;
  final int buyQty;
  final int freeQty;
  final int dealPriceMinor;

  /// 'product' | 'department' | 'group' | 'order'
  final String scope;
  final String? scopeValue;
  final int minSpendMinor;

  /// Mon-first 7-character mask, e.g. "1111100" for weekdays.
  final String daysOfWeek;
  final String? startTime;
  final String? endTime;

  final String? badgeText;
  final String badgeColour;
  final bool stackable;
  final int priority;
  final List<int> products;

  bool get isMultibuy => kind == 'multibuy' || kind == 'bogof';

  /// Whether this offer is live at [now]. Date range is filtered server-side;
  /// the day and time window has to be checked on the till, because a happy
  /// hour starts while the terminal is already running.
  bool activeAt(DateTime now) {
    final from = _minutes(startTime);
    final to = _minutes(endTime);
    final nowMins = now.hour * 60 + now.minute;

    // A window that ends before it starts runs over midnight, and the small
    // hours belong to the evening it started: a Friday 22:00-02:00 late bar is
    // still Friday's offer at 01:00 on Saturday.
    final overnight = from != null && to != null && to < from;
    final day = overnight && nowMins < to
        ? now.subtract(const Duration(days: 1))
        : now;

    if (!_withinDates(day)) return false;

    // DateTime.weekday is 1=Monday, matching the mask's order.
    if (daysOfWeek.length == 7) {
      if (daysOfWeek[day.weekday - 1] != '1') return false;
    }
    if (from == null || to == null || from == to) return true;

    // The end time is when it stops: a happy hour to 19:00 is over at 19:00.
    return overnight
        ? nowMins >= from || nowMins < to
        : nowMins >= from && nowMins < to;
  }

  bool _withinDates(DateTime day) {
    final d = _ymd(day);
    final start = _day(startsOn);
    final end = _day(endsOn);
    if (start != null && d.compareTo(start) < 0) return false;
    if (end != null && d.compareTo(end) > 0) return false;
    return true;
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// The date part of what MySQL sends for a DATE: "2026-12-27" or
  /// "2026-12-27T00:00:00.000Z". Only the first ten characters are read, so
  /// a time zone on the end cannot move the day.
  static String? _day(String? v) =>
      (v == null || v.length < 10) ? null : v.substring(0, 10);

  static int? _minutes(String? hhmm) {
    if (hhmm == null || hhmm.isEmpty) return null;
    final parts = hhmm.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  /// Whether this promotion covers a given product.
  bool covers({
    required int pluid,
    String? department,
    String? group,
  }) =>
      switch (scope) {
        'order' => true,
        'department' => scopeValue != null && department == scopeValue,
        'group' => scopeValue != null && group == scopeValue,
        _ => products.contains(pluid),
      };

  factory Promotion.fromJson(Map<String, dynamic> j) => Promotion(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String? ?? '',
        kind: j['kind'] as String? ?? 'percent',
        value: (j['value'] as num?)?.toInt() ?? 0,
        buyQty: (j['buy_qty'] as num?)?.toInt() ?? 0,
        freeQty: (j['free_qty'] as num?)?.toInt() ?? 0,
        dealPriceMinor: (j['deal_price_minor'] as num?)?.toInt() ?? 0,
        scope: j['scope'] as String? ?? 'product',
        scopeValue: j['scope_value'] as String?,
        minSpendMinor: (j['min_spend_minor'] as num?)?.toInt() ?? 0,
        daysOfWeek: j['days_of_week'] as String? ?? '1111111',
        startTime: j['start_time'] as String?,
        endTime: j['end_time'] as String?,
        badgeText: j['badge_text'] as String?,
        badgeColour: j['badge_colour'] as String? ?? '#d81b60',
        stackable: j['stackable'] == 1 || j['stackable'] == true,
        priority: (j['priority'] as num?)?.toInt() ?? 0,
        products: ((j['products'] as List?) ?? const [])
            .map((p) => (p as num).toInt())
            .toList(),
        startsOn: j['starts_on'] as String?,
        endsOn: j['ends_on'] as String?,
      );
}

/// A gift card as the till sees it.
class GiftCard {
  const GiftCard({
    required this.id,
    required this.code,
    required this.balanceMinor,
    required this.status,
    this.kind = 'smart',
    this.expired = false,
    this.recipientName,
    this.availableMinor,
    this.label,
    this.notYet = false,
    this.reason,
    this.serverRedeemable,
  });

  final String id;
  final String code;
  final int balanceMinor;
  final String status;
  final String kind;
  final bool expired;
  final String? recipientName;

  /// What another open bill has not already claimed. A till offers this, not
  /// the balance, so two tills cannot both promise the same money. Null from a
  /// back office too old to hold money, where the balance is all there is.
  final int? availableMinor;

  /// What the voucher is FOR, when it is for one thing: "Sunday lunch for
  /// two". Shown beside the balance so the clerk rings up the right item.
  final String? label;

  /// Bought for a day that has not come yet, or held back after a large
  /// online purchase -- the server says why in [reason].
  final bool notYet;

  /// The server's own words for why the card cannot be spent now.
  final String? reason;

  /// The server's verdict, when it gives one. It knows about holds and waiting
  /// periods; the fallback below does not.
  final bool? serverRedeemable;

  /// What can be taken off this card right now.
  int get spendableMinor => availableMinor ?? balanceMinor;

  bool get redeemable =>
      serverRedeemable ?? (status == 'active' && !expired && balanceMinor > 0);

  factory GiftCard.fromJson(Map<String, dynamic> j) => GiftCard(
        id: j['id'] as String? ?? '',
        code: j['code'] as String? ?? '',
        balanceMinor: (j['balance_minor'] as num?)?.toInt() ?? 0,
        status: j['status'] as String? ?? 'active',
        kind: j['kind'] as String? ?? 'smart',
        expired: j['expired'] == true,
        recipientName: j['recipient_name'] as String?,
        availableMinor: (j['available_minor'] as num?)?.toInt(),
        label: switch (j['label']) {
          final String s when s.trim().isNotEmpty => s.trim(),
          _ => null,
        },
        notYet: j['not_yet'] == true,
        reason: j['reason'] as String?,
        serverRedeemable: j['redeemable'] is bool ? j['redeemable'] as bool : null,
      );
}

/// Money reserved on a gift card for a bill that is still open.
///
/// Tendering a card used to spend it there and then, so Undo took the payment
/// off the till and left the money off the card. Now the card is HELD at
/// tender, SPENT (captured) when the sale is recorded, and GIVEN BACK
/// (released) on Undo or when the bill is left unpaid. A hold the till forgets
/// about lapses on its own after an hour.
class GiftCardHold {
  const GiftCardHold({
    required this.holdId,
    required this.amountMinor,
    required this.code,
    this.label,
    this.availableAfterMinor,
  });

  final String holdId;
  final int amountMinor;
  final String code;
  final String? label;
  final int? availableAfterMinor;

  factory GiftCardHold.fromJson(Map<String, dynamic> j, String code) {
    final card = (j['card'] as Map?)?.cast<String, dynamic>() ?? const {};
    return GiftCardHold(
      holdId: j['hold_id'] as String? ?? '',
      amountMinor: (j['amount_minor'] as num?)?.toInt() ?? 0,
      code: card['code'] as String? ?? code,
      label: card['label'] as String?,
      availableAfterMinor: (card['available_minor'] as num?)?.toInt(),
    );
  }
}

/// The back office predates holds: spend the card the old way instead.
class HoldsUnsupported implements Exception {
  const HoldsUnsupported();
}

/// A deposit held against a booking.
class Deposit {
  const Deposit({
    required this.id,
    required this.reference,
    required this.amountMinor,
    required this.redeemedMinor,
    required this.status,
    this.customerName,
    this.description,
  });

  final String id;
  final String reference;
  final int amountMinor;
  final int redeemedMinor;
  final String status;
  final String? customerName;
  final String? description;

  int get remainingMinor => amountMinor - redeemedMinor;
  bool get redeemable => status == 'held' && remainingMinor > 0;

  factory Deposit.fromJson(Map<String, dynamic> j) => Deposit(
        id: j['id'] as String? ?? '',
        reference: j['reference'] as String? ?? '',
        amountMinor: (j['amount_minor'] as num?)?.toInt() ?? 0,
        redeemedMinor: (j['redeemed_minor'] as num?)?.toInt() ?? 0,
        status: j['status'] as String? ?? 'held',
        customerName: j['customer_name'] as String?,
        description: j['description'] as String?,
      );
}

/// A validated voucher and what it is worth against this bill.
class VoucherCheck {
  const VoucherCheck({
    required this.code,
    required this.valid,
    required this.discountMinor,
    this.name,
    this.reasons = const [],
    this.freeProductPluid,
  });

  final String code;
  final bool valid;
  final int discountMinor;
  final String? name;
  final List<String> reasons;
  final int? freeProductPluid;

  String get problem => reasons.isEmpty ? tr('Not valid') : reasons.first;

  factory VoucherCheck.fromJson(Map<String, dynamic> j) => VoucherCheck(
        code: j['code'] as String? ?? '',
        valid: j['valid'] == true,
        discountMinor: (j['discount_minor'] as num?)?.toInt() ?? 0,
        name: j['name'] as String?,
        reasons: ((j['reasons'] as List?) ?? const []).cast<String>(),
        freeProductPluid: (j['free_product_pluid'] as num?)?.toInt(),
      );
}

/// A loyalty member and what their points are worth.
///
/// The scheme rules travel with the customer rather than being held separately,
/// because every question the till asks — can they redeem, how much is a point
/// worth, what will this sale earn — needs both, and a customer priced against
/// stale settings is a customer given the wrong discount.
class LoyaltyCustomer {
  const LoyaltyCustomer({
    required this.id,
    required this.name,
    required this.pointsBalance,
    required this.pointsValueMinor,
    required this.redeemable,
    this.phone,
    this.cardNumber,
    this.tierName,
    this.tierMultiplier = 1.0,
    this.visits = 0,
    this.discountType = 'none',
    this.discountValue = 0,
    this.enabled = true,
    this.minRedeemPoints = 100,
    this.redeemStepPoints = 100,
    this.pointValueMinor = 1,
    this.pointsPerPound = 1,
    this.minSpendMinor = 0,
    this.membershipExpiry,
    this.photoUrl,
    this.membershipTermMonths = 12,
    this.membershipFeeMinor = 0,
    this.membershipPlu,
    this.membershipRenewalDate,
    this.memberNumber,
    this.scheme,
    this.earns = true,
  });

  final String id;
  final String name;
  /// Points to 5 decimal places (2026-10-22), so a redemption can clear the
  /// exact price of a product and leave a fractional remainder on the card.
  final double pointsBalance;

  /// The membership number: the card without its prefix, so card 999800001 is
  /// member 00001. "The 9998 should not form part of the customer's membership
  /// number." Worked out by the server, which knows every scheme's prefix.
  final String? memberNumber;

  /// The loyalty scheme they are in, or null for none. See
  /// data/loyalty_schemes.dart.
  final LoyaltyScheme? scheme;

  /// False when their scheme does not earn points. A customer in no scheme
  /// earns as every customer did before schemes existed.
  final bool earns;
  final int pointsValueMinor;
  final bool redeemable;
  final String? phone;
  final String? cardNumber;
  final String? tierName;

  /// What this tier multiplies earnings by — the reason for having tiers at
  /// all. 1.0 when the customer is not on one.
  final double tierMultiplier;
  final int visits;

  /// The standing discount this member carries onto every bill.
  ///
  /// Carried here as well as on [TillCustomer] because a swiped card produces
  /// one lookup, not two, and the sale needs the discount at the same moment it
  /// needs the points. The server has always sent these two columns; nothing
  /// read them until a card could put a member on a bill in one movement.
  final String discountType;
  final int discountValue;

  /// Whether the venue's scheme is switched on. A retired scheme still has
  /// members and balances; it just stops moving points.
  final bool enabled;

  final int minRedeemPoints;
  final int redeemStepPoints;
  final int pointValueMinor;
  final int pointsPerPound;

  /// Spend below this earns nothing.
  final int minSpendMinor;

  /// The last day this member's card works, or null for a member with no
  /// membership — an ordinary points customer, who never expires.
  final DateTime? membershipExpiry;

  /// A photograph of the member, as a path under the back office.
  ///
  /// "Ability to upload a photo of a customer that would display on the till
  /// when scanned to confirm it's the right person." A membership card is a
  /// bearer token: without a face, the only check a venue has at the counter is
  /// whether the person holding it knows the name on it.
  final String? photoUrl;

  /// How long a renewal runs for, and what it costs — the venue's settings,
  /// carried on the member so a swipe produces one lookup rather than two.
  final int membershipTermMonths;
  final int membershipFeeMinor;

  /// The product a renewal is rung up as, or null to ring a plain line.
  ///
  /// Retired in favour of the `Renews membership` flag on the product itself,
  /// and kept because a till may be talking to a back office that has not been
  /// updated yet. See `data/membership.dart`.
  final int? membershipPlu;

  /// The night the venue's membership season ends, or null for a venue that
  /// runs rolling months instead.
  ///
  /// SHOWN, NOT APPLIED. The till says "renews to 31 August 2027" so the clerk
  /// can tell the member what they are buying; the server works out the
  /// authoritative date when the renewal is posted. Two tills and a back
  /// office would otherwise each answer from their own clock, and a till's
  /// clock is a thing that drifts.
  final DateTime? membershipRenewalDate;

  /// Whether the card still works, as of the till's own clock.
  ///
  /// The expiry day itself counts: a card that says 31 March works all of the
  /// 31st. Decided against the alternative deliberately — a member told at the
  /// counter that their card ran out today, on the day it says, is an argument
  /// no clerk should have to have.
  ///
  /// A member with no expiry is not expired. Points customers and members share
  /// this table, and null means "not a membership scheme" rather than "expired
  /// at the beginning of time".
  bool get membershipExpired {
    final expiry = membershipExpiry;
    if (expiry == null) return false;
    final now = DateTime.now();
    return expiry.isBefore(DateTime(now.year, now.month, now.day));
  }

  bool get isMember => membershipExpiry != null;

  /// REDEEMING IS BY MONEY, NOT BY WHOLE POINTS (2026-10-22, Meirion).
  ///
  /// Whole points could only ever clear a multiple of the point value, so a
  /// £4.10 item at 7p a point left 6p to find. Now the clerk redeems an
  /// amount of money, and the points spent are that amount divided by the
  /// value, to five decimals — so the bill clears to the penny and the
  /// remainder sits on the card, exactly as Newbridge does.

  /// The whole pence this customer's balance is worth.
  int get balanceWorthMinor => (pointsBalance * pointValueMinor).floor();

  /// The least money a redemption may be: the scheme's minimum points, priced.
  int get minRedeemMinor => minRedeemPoints * pointValueMinor;

  /// The most money this customer can take off a bill of [outstandingMinor]:
  /// the smaller of the bill and what their balance is worth, or nothing when
  /// that is below the scheme's minimum.
  int maxRedeemMinor(int outstandingMinor) {
    if (!enabled || !redeemable || pointValueMinor <= 0) return 0;
    final worth = balanceWorthMinor;
    final cap = outstandingMinor < worth ? outstandingMinor : worth;
    return cap >= minRedeemMinor ? cap : 0;
  }

  /// The points spent to take [minor] off a bill, to five decimals and never
  /// more than the balance.
  double pointsForMinor(int minor) {
    if (pointValueMinor <= 0) return 0;
    final pts = ((minor / pointValueMinor) * 100000).round() / 100000;
    return pts > pointsBalance ? pointsBalance : pts;
  }

  /// A few money amounts the clerk may redeem, smallest first: the amount that
  /// clears the bill, and round pounds below it. One tap clears the product.
  List<int> redeemAmountOptions(int outstandingMinor) {
    final max = maxRedeemMinor(outstandingMinor);
    if (max <= 0) return const [];
    final opts = <int>{max};
    final step = max > 2000 ? 500 : 100;
    for (var m = step; m < max; m += step) {
      if (m >= minRedeemMinor) opts.add(m);
    }
    final list = opts.toList()..sort();
    return list;
  }

  /// Deprecated name kept for callers: the most money redeemable.
  int maxRedeemableAgainst(int outstandingMinor) => maxRedeemMinor(outstandingMinor);

  /// What [points] are worth as money.
  int valueOf(num points) => (points * pointValueMinor).round();

  /// Points, trimmed for showing: whole where whole, else up to two decimals.
  String get pointsLabel => pointsBalance == pointsBalance.roundToDouble()
      ? pointsBalance.toStringAsFixed(0)
      : pointsBalance.toStringAsFixed(2);

  /// Points a spend of [spendMinor] would earn, including this customer's tier
  /// multiplier — the same arithmetic the server does, so the receipt promises
  /// what the ledger will actually award.
  int pointsFor(int spendMinor) {
    if (!enabled || !earns || spendMinor < minSpendMinor) return 0;
    return ((spendMinor ~/ 100) * pointsPerPound * tierMultiplier).round();
  }

  /// Read a MySQL DECIMAL, which arrives over JSON as a string rather than a
  /// number. Every multiplier and rate in the loyalty settings is one of these.
  static double _decimal(Object? value, double fallback) => switch (value) {
        final num n => n.toDouble(),
        final String s => double.tryParse(s) ?? fallback,
        _ => fallback,
      };

  factory LoyaltyCustomer.fromJson(Map<String, dynamic> j) {
    final settings = (j['settings'] as Map?)?.cast<String, dynamic>() ?? {};
    final tierName = j['tier_name'] as String?;
    final tiers = ((settings['tiers'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    final tier = tiers.where((t) => t['name'] == tierName).firstOrNull;

    return LoyaltyCustomer(
      id: j['id'] as String? ?? '',
      name: j['name'] as String? ?? 'Guest',
      phone: j['phone'] as String?,
      cardNumber: j['card_number'] as String?,
      pointsBalance: (j['points_balance'] as num?)?.toDouble() ?? 0,
      pointsValueMinor: (j['points_value_minor'] as num?)?.toInt() ?? 0,
      redeemable: j['redeemable'] == true,
      tierName: tierName,
      // MySQL sends DECIMAL as a *string* ("1.50"), not a number, so a plain
      // `as num?` cast silently yields null and every tier quietly earns ×1.
      tierMultiplier: _decimal(tier?['points_multiplier'], 1.0),
      visits: (j['visits'] as num?)?.toInt() ?? 0,
      discountType: j['discount_type'] as String? ?? 'none',
      discountValue: (j['discount_value'] as num?)?.toInt() ?? 0,
      enabled: settings['enabled'] != 0 && settings['enabled'] != false,
      minRedeemPoints: (settings['min_redeem_points'] as num?)?.toInt() ?? 100,
      redeemStepPoints: (settings['redeem_step_points'] as num?)?.toInt() ?? 100,
      pointValueMinor: (settings['point_value_minor'] as num?)?.toInt() ?? 1,
      pointsPerPound: (settings['points_per_pound'] as num?)?.toInt() ?? 1,
      minSpendMinor: (settings['min_spend_minor'] as num?)?.toInt() ?? 0,
      // The server sends a DATE, which arrives either as `2027-03-31` from a
      // DATE_FORMAT or as a full ISO timestamp from a raw column, depending on
      // which route answered. Both parse; anything else is treated as no
      // membership rather than as an expired one, because guessing wrong in
      // that direction turns a member away at the counter.
      // Through the shared parser, so a swiped member and a picked one agree
      // about which day a card runs out. It reads the day and rebuilds it as
      // local midnight -- see parseMembershipDay for the summer-time trap.
      membershipExpiry: parseMembershipDay(j['membership_expiry']),
      photoUrl: switch (j['photo_url']) {
        final String s when s.trim().isNotEmpty => s,
        _ => null,
      },
      membershipRenewalDate:
          parseMembershipDay((j['settings'] as Map<String, dynamic>?)?['membership_renewal_date']),
      membershipTermMonths:
          (settings['membership_term_months'] as num?)?.toInt() ?? 12,
      membershipFeeMinor:
          (settings['membership_fee_minor'] as num?)?.toInt() ?? 0,
      membershipPlu: (settings['membership_plu'] as num?)?.toInt(),
      memberNumber: switch (j['member_number']) {
        final String s when s.isNotEmpty => s,
        _ => null,
      },
      scheme: LoyaltyScheme.fromJson(settings['scheme']),
      earns: settings['scheme'] == null ||
          (settings['earn_points'] != 0 && settings['earn_points'] != false),
    );
  }
}

/// Talks to the commerce endpoints.
///
/// Read paths (promotions, tender settings) are cached so the till keeps
/// selling and keeps applying offers when the network is down. Write paths
/// (redeeming a card, spending points) are deliberately *not* cached or
/// queued: they move money that another terminal can also move, so they must
/// reach the server and be confirmed before the till treats them as done.
class CommerceRepository {
  CommerceRepository({
    required this.apiBase,
    required this.office,
    this.terminalToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String apiBase;
  final String office;

  /// The till's own signed token. Sent on every call here, so the back office
  /// knows the request comes from one of this venue's tills and not from
  /// anybody who knows the venue's email address and a card code. A till
  /// without one (signed in before tokens existed) still works: the server
  /// counts those calls until every till sends it.
  final String? terminalToken;
  final http.Client _client;

  static const _timeout = Duration(seconds: 10);

  Map<String, String> _headers({bool json = false}) => {
        if (json) 'Content-Type': 'application/json',
        if ((terminalToken ?? '').isNotEmpty)
          'Authorization': tr('Bearer {0}', [terminalToken]),
      };

  TenderSettings? _tender;
  List<Promotion>? _promotions;
  List<LoyaltyScheme>? _schemes;

  /// The venue's live loyalty schemes, from the last time they were read.
  List<LoyaltyScheme> get schemes => _schemes ?? const [];

  LoyaltyScheme? schemeById(int? id) =>
      id == null ? null : schemes.where((s) => s.id == id).firstOrNull;

  /// Read the venue's schemes. Cached, and answers the last list when the back
  /// office cannot be reached -- or none, on a server that has no schemes yet,
  /// which is a till that adds customers exactly as it did before.
  Future<List<LoyaltyScheme>> loadSchemes() async {
    try {
      final res = await _client
          .get(Uri.parse('$apiBase/api/loyalty/schemes/public?$_officeParam'),
              headers: _headers())
          .timeout(_timeout);
      if (res.statusCode != 200) return schemes;
      final list = jsonDecode(res.body);
      if (list is! List) return schemes;
      return _schemes = list
          .map(LoyaltyScheme.fromJson)
          .whereType<LoyaltyScheme>()
          .toList();
    } catch (_) {
      return schemes;
    }
  }

  TenderSettings get tenderSettings => _tender ?? const TenderSettings();
  List<Promotion> get promotions => _promotions ?? const [];

  String get _officeParam => 'office=${Uri.encodeComponent(office)}';

  Future<TenderSettings> loadTenderSettings() async {
    try {
      final res = await _client
          .get(Uri.parse('$apiBase/api/tender-settings/public?$_officeParam'),
              headers: _headers())
          .timeout(_timeout);
      if (res.statusCode != 200) return tenderSettings;
      return _tender = TenderSettings.fromJson(
          jsonDecode(res.body) as Map<String, dynamic>);
    } catch (_) {
      return tenderSettings;
    }
  }

  /// The venue's offers. Kept on the till as well as in memory: a till that
  /// started without the internet used to have none at all, and charged full
  /// price all through happy hour while its deals (in the database) still
  /// worked.
  Future<List<Promotion>> loadPromotions() async {
    try {
      final res = await _client
          .get(Uri.parse('$apiBase/api/promotions/public?$_officeParam'),
              headers: _headers())
          .timeout(_timeout);
      if (res.statusCode != 200) return _promotions ??= await _cachedPromotions();
      final list = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
      _promotions = list.map(Promotion.fromJson).toList();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_promotionsKey, res.body);
      } catch (_) {/* the in-memory copy still works */}
      return promotions;
    } catch (_) {
      return _promotions ??= await _cachedPromotions();
    }
  }

  String get _promotionsKey => 'promotions_cache:$office';

  Future<List<Promotion>> _cachedPromotions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_promotionsKey);
      if (raw == null) return const [];
      return (jsonDecode(raw) as List)
          .cast<Map<String, dynamic>>()
          .map(Promotion.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Look up a gift card. Throws with a readable message so the till can show
  /// the clerk why a card was refused.
  Future<GiftCard> _giftCardOnline(String code) async {
    final res = await _client
        .get(Uri.parse(
            '$apiBase/api/gift-cards/lookup?$_officeParam&code=${Uri.encodeComponent(code)}'),
            headers: _headers())
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(body['error'] as String? ?? tr('No such gift card'));
    }
    return GiftCard.fromJson(body);
  }

  Future<GiftCard> _redeemGiftCardOnline({
    required String code,
    required int amountMinor,
    String? orderId,
    String? clerkName,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/gift-cards/redeem'),
          headers: _headers(json: true),
          body: jsonEncode({
            'office': office,
            'code': code,
            'amount_minor': amountMinor,
            'order_id': orderId,
            'clerk_name': clerkName,
          }),
        )
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(body['error'] as String? ?? tr('Could not redeem'));
    }
    return GiftCard.fromJson(body);
  }

  /// Put money on a gift card once the bill that sold it is paid, making the
  /// card first when it is a new printed one ([create]). See the server's
  /// /gift-cards/load (2026-10-26).
  Future<GiftCard> _loadGiftCardOnline({
    required String code,
    required int amountMinor,
    required String orderId,
    String? clerkName,
    bool create = true,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/gift-cards/load'),
          headers: _headers(json: true),
          body: jsonEncode({
            'office': office,
            'code': code,
            'amount_minor': amountMinor,
            'order_id': orderId,
            'clerk_name': clerkName,
            'create': create,
          }),
        )
        .timeout(_timeout);
    final body = _json(res) ?? const <String, dynamic>{};
    if (res.statusCode != 200) {
      throw CommerceException(body['error'] as String? ?? tr('The gift card could not be topped up'));
    }
    return GiftCard.fromJson(body);
  }

  /// A JSON object from [res], or null when the body is not one -- which is
  /// how a back office without a route answers (an HTML "Cannot POST").
  static Map<String, dynamic>? _json(http.Response res) {
    try {
      final v = jsonDecode(res.body);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// Reserve [amountMinor] on a card for the bill [orderId]. Moves no money.
  ///
  /// Throws [HoldsUnsupported] when the back office has no such route, so the
  /// caller can spend the card the old way; [CommerceException] when the card
  /// is refused, in the server's own words.
  Future<GiftCardHold> _holdGiftCardOnline({
    required String code,
    required int amountMinor,
    required String orderId,
    String? clerkName,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/gift-cards/hold'),
          headers: _headers(json: true),
          body: jsonEncode({
            'office': office,
            'code': code,
            'amount_minor': amountMinor,
            'order_id': orderId,
            'clerk_name': clerkName,
          }),
        )
        .timeout(_timeout);
    final body = _json(res);
    if (res.statusCode == 404 && body == null) throw const HoldsUnsupported();
    if (res.statusCode != 200 || body == null) {
      throw CommerceException(body?['error'] as String? ?? tr('Could not hold that card'));
    }
    return GiftCardHold.fromJson(body, code);
  }

  /// Spend what a hold reserved. Safe to send twice: the second answers as the
  /// first did, so a retry after a dropped connection never spends twice.
  Future<void> _captureGiftCardOnline({required String holdId, required String orderId}) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/gift-cards/capture'),
          headers: _headers(json: true),
          body: jsonEncode({'office': office, 'hold_id': holdId, 'order_id': orderId}),
        )
        .timeout(_timeout);
    final body = _json(res);
    if (res.statusCode != 200 || body?['captured'] != true) {
      throw CommerceException(body?['error'] as String? ?? tr('Could not spend the gift card'));
    }
  }

  /// Give a hold back. True when it was still held; false when there was
  /// nothing to give back -- including when it had already been spent.
  Future<bool> _releaseGiftCardOnline(String holdId) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/gift-cards/release'),
          headers: _headers(json: true),
          body: jsonEncode({'office': office, 'hold_id': holdId}),
        )
        .timeout(_timeout);
    final body = _json(res);
    if (res.statusCode != 200 || body == null) {
      throw CommerceException(body?['error'] as String? ?? tr('Could not give the card back'));
    }
    return body['released'] == true;
  }

  /// Put money back on the gift card(s) that paid for a finished sale.
  ///
  /// By the sale alone: a receipt records that a gift card paid, not which
  /// one, and the server finds the cards from the sale. Never more than they
  /// paid for it, however often it is asked. Returns how much went back, and
  /// onto which cards.
  Future<({int reversedMinor, List<String> codes})> reverseGiftCards({
    required String orderId,
    required int amountMinor,
    String? clerkName,
    String? note,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/gift-cards/reverse'),
          headers: _headers(json: true),
          body: jsonEncode({
            'office': office,
            'order_id': orderId,
            'amount_minor': amountMinor,
            'clerk_name': clerkName,
            'note': ?note,
          }),
        )
        .timeout(_timeout);
    final body = _json(res);
    // Nothing left to put back: every penny the cards paid for this sale has
    // gone back already (an earlier partial refund). Not an error -- the rest
    // of this refund goes back the other ways the sale was paid (1.16.66; bug
    // hunt 2026-12-10, id 39).
    if (res.statusCode == 409) return (reversedMinor: 0, codes: const <String>[]);
    if (res.statusCode != 200 || body == null) {
      throw CommerceException(
          body?['error'] as String? ?? tr('Could not put the money back on the card'));
    }
    final cards = ((body['cards'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .map((c) => c['code'] as String? ?? '')
        .where((c) => c.isNotEmpty)
        .toList();
    return (
      reversedMinor: (body['reversed_minor'] as num?)?.toInt() ?? 0,
      codes: cards,
    );
  }

  Future<Deposit> deposit(String reference) async {
    final res = await _client
        .get(Uri.parse(
            '$apiBase/api/deposits/lookup?$_officeParam&reference=${Uri.encodeComponent(reference)}'),
            headers: _headers())
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(body['error'] as String? ?? tr('No such deposit'));
    }
    return Deposit.fromJson(body);
  }

  Future<int> redeemDeposit({
    required String reference,
    int? amountMinor,
    String? orderId,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/deposits/redeem'),
          headers: _headers(json: true),
          body: jsonEncode({
            'office': office,
            'reference': reference,
            'amount_minor': ?amountMinor,
            'order_id': orderId,
          }),
        )
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(body['error'] as String? ?? tr('Could not redeem'));
    }
    return (body['applied_minor'] as num?)?.toInt() ?? 0;
  }

  Future<VoucherCheck> _checkVoucherOnline({
    required String code,
    required int subtotalMinor,
  }) async {
    final res = await _client
        .get(Uri.parse(
            '$apiBase/api/vouchers/validate?$_officeParam'
            '&code=${Uri.encodeComponent(code)}&subtotal_minor=$subtotalMinor'),
            headers: _headers())
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(body['error'] as String? ?? tr('No such voucher'));
    }
    return VoucherCheck.fromJson(body);
  }

  Future<void> _redeemVoucherOnline(String code) async {
    await _client
        .post(
          Uri.parse('$apiBase/api/vouchers/redeem'),
          headers: _headers(json: true),
          body: jsonEncode({'office': office, 'code': code}),
        )
        .timeout(_timeout);
  }

  /// Find members by name, phone, card number or email.
  ///
  /// A regular is known by name and a card scheme is claimed by scanning, so
  /// exact-phone lookup alone left the clerk unable to find a customer standing
  /// in front of them. Returns an empty list rather than throwing when nothing
  /// matches — no match is an answer, not a failure.
  Future<List<LoyaltyCustomer>> _searchLoyaltyOnline(String query) async {
    final res = await _client
        .get(Uri.parse(
            '$apiBase/api/loyalty/search?$_officeParam'
            '&q=${Uri.encodeComponent(query)}'),
            headers: _headers())
        .timeout(_timeout);
    if (res.statusCode != 200) return const [];
    return (jsonDecode(res.body) as List)
        .cast<Map<String, dynamic>>()
        .map(LoyaltyCustomer.fromJson)
        .toList();
  }

  /// The member with this id, with their scheme and points; null if none.
  Future<LoyaltyCustomer?> _loyaltyByIdOnline(String id) async {
    final res = await _client
        .get(Uri.parse(
            '$apiBase/api/loyalty/customer?$_officeParam&id=${Uri.encodeComponent(id)}'),
            headers: _headers())
        .timeout(_timeout);
    if (res.statusCode != 200) return null;
    return LoyaltyCustomer.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<LoyaltyCustomer> _loyaltyByPhoneOnline(String phone) async {
    final res = await _client
        .get(Uri.parse(
            '$apiBase/api/loyalty/customer?$_officeParam&phone=${Uri.encodeComponent(phone)}'),
            headers: _headers())
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(
          body['error'] as String? ?? tr('No customer with that number'));
    }
    return LoyaltyCustomer.fromJson(body);
  }

  /// The member holding the card that was just swiped.
  ///
  /// Returns null where the card belongs to nobody, rather than throwing.
  /// That is not an error and must not be treated as one: it is the venue's
  /// own case — "if no member is found it would ask, would you like to create
  /// a new member for the card that's been swiped" — and the till turns it
  /// into an offer rather than a failure.
  ///
  /// A genuine failure (the network, a server that is down) still throws, and
  /// the difference matters at the counter. "Nobody holds this card, shall we
  /// enrol them?" and "the till cannot reach the back office" call for two
  /// completely different things from the clerk, and a method that answered
  /// null for both would put the first message in front of a member who has
  /// been with the venue for three years.
  Future<LoyaltyCustomer?> _loyaltyByCardOnline(String cardNumber) async {
    final res = await _client
        .get(
          Uri.parse(
            '$apiBase/api/loyalty/card?$_officeParam'
            '&number=${Uri.encodeComponent(cardNumber)}',
          ),
          headers: _headers(),
        )
        .timeout(_timeout);

    if (res.statusCode == 404) return null;

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(
        body['error'] as String? ?? tr('Could not look that card up'),
      );
    }
    return LoyaltyCustomer.fromJson(body);
  }

  /// The venue's membership settings, cached for the life of the till session.
  ///
  /// Needed at settle time, when there may be no member on screen to read them
  /// off: the bill knows it carries a renewal line, and this is what says which
  /// PLU that line would have been rung under. Cached because it is the same
  /// three numbers all day and the settle path is the worst moment to add a
  /// round trip to.
  ///
  /// Answers the defaults when the server cannot be reached. A till that
  /// refused to settle a sale because it could not read a setting would be a
  /// till that stops selling when the broadband does.
  Future<({int termMonths, int feeMinor, int? plu, DateTime? renewalDate})>
      membershipSettings() async {
    if (_membership != null) return _membership!;
    try {
      final res = await _client
          .get(Uri.parse('$apiBase/api/loyalty/public?$_officeParam'),
              headers: _headers())
          .timeout(_timeout);
      if (res.statusCode == 200) {
        final j = jsonDecode(res.body) as Map<String, dynamic>;
        _membership = (
          termMonths: (j['membership_term_months'] as num?)?.toInt() ?? 12,
          feeMinor: (j['membership_fee_minor'] as num?)?.toInt() ?? 0,
          plu: (j['membership_plu'] as num?)?.toInt(),
          // The season, for what the till SAYS a renewal buys. The server
          // decides the date that is actually written -- see /loyalty/renew.
          renewalDate: parseMembershipDay(j['membership_renewal_date']),
        );
        return _membership!;
      }
    } catch (_) {
      // Falls through to the defaults below.
    }
    return (termMonths: 12, feeMinor: 0, plu: null, renewalDate: null);
  }

  ({int termMonths, int feeMinor, int? plu, DateTime? renewalDate})? _membership;

  /// Renew a membership, and say what it now runs to.
  ///
  /// The date is computed by the server, not here. Two tills and a back office
  /// would otherwise each add a term to whatever they last synced, on whatever
  /// their own clock said, and a member would end up with a different expiry
  /// depending on which terminal took the money.
  ///
  /// Not cached and not queued, like every other write in this class: a
  /// renewal is a change to what somebody has paid for, and a till that says
  /// "renewed" on a request that never arrived has told a customer something
  /// untrue.
  Future<LoyaltyCustomer> _renewMembershipOnline(String customerId) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/loyalty/renew'),
          headers: _headers(json: true),
          body: jsonEncode({'office': office, 'customer_id': customerId}),
        )
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(
        body['error'] as String? ?? tr('Could not renew that membership'),
      );
    }
    return LoyaltyCustomer.fromJson(body);
  }

  Future<LoyaltyCustomer> enrol({
    required String phone,
    required String name,
    String? email,
    int? schemeId,
    String? cardNumber,
    bool marketingOptIn = false,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/loyalty/customer'),
          headers: _headers(json: true),
          body: jsonEncode({
            'office': office,
            'phone': phone,
            'name': name,
            'email': email,
            // Which scheme they asked to join. Absent, the server picks the
            // one the card's prefix names, then the venue's default.
            'scheme_id': ?schemeId,
            'card_number': ?cardNumber,
            'marketing_opt_in': marketingOptIn,
          }),
        )
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) {
      throw CommerceException(body['error'] as String? ?? tr('Could not enrol'));
    }
    // The create response is a bare customer row without the settings block,
    // so re-read it to get the redemption rules with it.
    return loyaltyByPhone(phone);
  }

  /// Award or spend points. Returns the new balance.
  Future<double> _movePointsOnline({
    required String customerId,
    required String kind,
    num? points,
    int spendMinor = 0,
    int? eligibleSpendMinor,
    // The exact money a redemption takes off the bill, so the points ledger
    // records what the customer actually got rather than points x value,
    // which can differ by a rounding crumb once points are fractional.
    int? valueMinor,
    String? orderId,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$apiBase/api/loyalty/points'),
          headers: _headers(json: true),
          body: jsonEncode({
            'office': office,
            'customer_id': customerId,
            'kind': kind,
            'points': ?points,
            'value_minor': ?valueMinor,
            'spend_minor': spendMinor,
            // The part of the spend that earns, for a scheme that earns on
            // some departments only. Absent is the whole spend.
            'eligible_spend_minor': ?eligibleSpendMinor,
            'order_id': orderId,
          }),
        )
        .timeout(_timeout);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw CommerceException(body['error'] as String? ?? tr('Could not update points'));
    }
    return (body['points_balance'] as num?)?.toDouble() ?? 0;
  }

  // ---- With the internet down (2026-10-27) -----------------------------------
  //
  // Each money call below tries the back office first, as it always has. Only
  // when the NETWORK fails -- not when the server says no -- does it go to the
  // venue's main till over the local link, which holds the venue's balances
  // while offline (lan/offline_money.dart). A refusal there reads like the
  // server's ("There is not that much on the card"). With no main till to ask
  // either, the original network error stands, exactly as before.

  //
  // A write the back office cannot recognise a second time (a gift card or
  // voucher redeemed, points spent, a membership renewed) goes to the main
  // till ONLY when it plainly never reached the back office: the connection
  // could not be made. A timeout is not that. The back office may have done
  // it and been slow to say so, and the main till's copy is replayed to it
  // later as a new request -- so the card was debited, or the points taken,
  // twice for one sale (bug hunt 2026-12-10, id 41). Such a timeout now
  // stands as the error it is, and the clerk is told.

  /// Whether a failed call may be done on the main till's ledger instead.
  ///
  /// [idempotent] calls -- reads, and writes the back office keys on the sale
  /// so a replay is recognised -- fall back on any network failure, as they
  /// always have. Others only when the request cannot have been received.
  static bool offlineFallbackAllowed(Object e, {bool idempotent = true}) {
    if (idempotent) {
      return e is SocketException || e is TimeoutException || e is http.ClientException || e is HandshakeException;
    }
    return _neverSent(e);
  }

  /// A failure that means the request did not reach the back office at all.
  static bool _neverSent(Object e) {
    if (e is HandshakeException) return true;
    final message = switch (e) {
      SocketException() => '${e.message} ${e.osError?.message ?? ''}',
      http.ClientException() => e.message,
      _ => null,
    };
    if (message == null) return false;
    return RegExp(
      r'host lookup|refused|unreachable|no route to host|no address associated|nodename nor servname',
      caseSensitive: false,
    ).hasMatch(message);
  }

  Future<T> _orLocal<T>(
    Future<T> Function() online,
    Future<T> Function(OfflineMoney o) local, {
    bool idempotent = true,
  }) async {
    try {
      return await online();
    } catch (e, st) {
      final o = OfflineMoney.instance;
      if (!offlineFallbackAllowed(e, idempotent: idempotent) || !o.ready) rethrow;
      try {
        return await local(o);
      } on LedgerRefused catch (r) {
        throw CommerceException(r.message);
      } on LanUnavailable {
        Error.throwWithStackTrace(e, st);
      }
    }
  }

  Future<GiftCard> giftCard(String code) => _orLocal(() => _giftCardOnline(code), (o) async {
        final j = o.ledger.giftCard(code);
        if (j == null) throw CommerceException(tr('No such gift card'));
        return GiftCard.fromJson(j);
      });

  Future<GiftCard> redeemGiftCard({
    required String code,
    required int amountMinor,
    String? orderId,
    String? clerkName,
  }) =>
      _orLocal(
        () => _redeemGiftCardOnline(code: code, amountMinor: amountMinor, orderId: orderId, clerkName: clerkName),
        (o) async {
          await o.apply('gift_redeem', {
            'office': office,
            'code': code,
            'amount_minor': amountMinor,
            'order_id': orderId,
            'clerk_name': clerkName,
          });
          return GiftCard.fromJson(o.ledger.giftCard(code) ?? {'code': code});
        },
        idempotent: false,
      );

  Future<GiftCard> loadGiftCard({
    required String code,
    required int amountMinor,
    required String orderId,
    String? clerkName,
    bool create = true,
  }) =>
      _orLocal(
        () => _loadGiftCardOnline(
            code: code, amountMinor: amountMinor, orderId: orderId, clerkName: clerkName, create: create),
        (o) async {
          await o.apply('gift_load', {
            'office': office,
            'code': code,
            'amount_minor': amountMinor,
            'order_id': orderId,
            'clerk_name': clerkName,
            'create': create,
          });
          return GiftCard.fromJson(o.ledger.giftCard(code) ?? {'code': code, 'balance_minor': amountMinor});
        },
      );

  Future<GiftCardHold> holdGiftCard({
    required String code,
    required int amountMinor,
    required String orderId,
    String? clerkName,
  }) =>
      _orLocal(
        () => _holdGiftCardOnline(code: code, amountMinor: amountMinor, orderId: orderId, clerkName: clerkName),
        (o) async {
          final card = o.ledger.giftCard(code);
          if (card == null) throw CommerceException(tr('No such gift card'));
          final available = (card['available_minor'] as num?)?.toInt() ?? 0;
          if (card['redeemable'] != true) {
            throw CommerceException('${card['reason'] ?? 'This gift card cannot be used'}');
          }
          if (amountMinor > available) throw CommerceException(tr('There is not that much on the card'));
          final id = 'offline-${DateTime.now().microsecondsSinceEpoch}';
          o.holds[id] = (code: code, amountMinor: amountMinor, orderId: orderId, clerk: clerkName);
          return GiftCardHold(
            holdId: id,
            amountMinor: amountMinor,
            code: code,
            label: card['label'] as String?,
            availableAfterMinor: available - amountMinor,
          );
        },
      );

  Future<void> captureGiftCard({required String holdId, required String orderId}) async {
    // A hold taken offline was never on the cloud: it is spent on the main
    // till, whatever the internet is doing now, and replayed from there.
    if (holdId.startsWith('offline-')) {
      final o = OfflineMoney.instance;
      final h = o.holds[holdId];
      if (h == null) throw CommerceException(tr('That gift card hold has gone; take the card again'));
      try {
        await o.apply('gift_redeem', {
          'office': office,
          'code': h.code,
          'amount_minor': h.amountMinor,
          'order_id': orderId,
          'clerk_name': h.clerk,
        });
      } on LedgerRefused catch (r) {
        throw CommerceException(r.message);
      } on LanUnavailable {
        throw CommerceException(tr('The main till could not be reached to spend the gift card'));
      }
      o.holds.remove(holdId);
      return;
    }
    return _captureGiftCardOnline(holdId: holdId, orderId: orderId);
  }

  Future<bool> releaseGiftCard(String holdId) async {
    if (holdId.startsWith('offline-')) return OfflineMoney.instance.holds.remove(holdId) != null;
    return _releaseGiftCardOnline(holdId);
  }

  Future<VoucherCheck> checkVoucher({required String code, required int subtotalMinor}) => _orLocal(
        () => _checkVoucherOnline(code: code, subtotalMinor: subtotalMinor),
        (o) async {
          final j = o.ledger.voucher(code, subtotalMinor);
          if (j == null) throw CommerceException(tr('No such voucher'));
          return VoucherCheck.fromJson(j);
        },
      );

  Future<void> redeemVoucher(String code) => _orLocal(
        () => _redeemVoucherOnline(code),
        (o) async {
          await o.apply('voucher', {'office': office, 'code': code});
        },
        idempotent: false,
      );

  Future<List<LoyaltyCustomer>> searchLoyalty(String query) => _orLocal(
        () => _searchLoyaltyOnline(query),
        (o) async => [for (final j in o.ledger.search(query)) LoyaltyCustomer.fromJson(j)],
      );

  Future<LoyaltyCustomer?> loyaltyById(String id) => _orLocal(
        () => _loyaltyByIdOnline(id),
        (o) async {
          final j = o.ledger.memberById(id);
          return j == null ? null : LoyaltyCustomer.fromJson(j);
        },
      );

  Future<LoyaltyCustomer> loyaltyByPhone(String phone) => _orLocal(
        () => _loyaltyByPhoneOnline(phone),
        (o) async {
          final j = o.ledger.memberByPhone(phone);
          if (j == null) throw CommerceException(tr('No customer with that number'));
          return LoyaltyCustomer.fromJson(j);
        },
      );

  Future<LoyaltyCustomer?> loyaltyByCard(String cardNumber) => _orLocal(
        () => _loyaltyByCardOnline(cardNumber),
        (o) async {
          final j = o.ledger.memberByCard(cardNumber);
          return j == null ? null : LoyaltyCustomer.fromJson(j);
        },
      );

  Future<LoyaltyCustomer> renewMembership(String customerId) => _orLocal(
        () => _renewMembershipOnline(customerId),
        (o) async {
          final member = o.ledger.memberById(customerId);
          if (member == null) throw CommerceException(tr('No such member'));
          // What the till says until the server, back online, works out the
          // real date (/loyalty/renew computes it; this is only the estimate).
          final today = DateTime.now();
          final current = parseMembershipDay(member['membership_expiry']);
          final from = current != null && current.isAfter(today) ? current : DateTime(today.year, today.month, today.day);
          final months = _membership?.termMonths ?? 12;
          final until = DateTime(from.year, from.month + months, from.day);
          final day = '${until.year.toString().padLeft(4, '0')}-${until.month.toString().padLeft(2, '0')}'
              '-${until.day.toString().padLeft(2, '0')}';
          await o.apply('renew', {'office': office, 'customer_id': customerId, 'offline_expiry': day});
          return LoyaltyCustomer.fromJson(o.ledger.memberById(customerId)!);
        },
        idempotent: false,
      );

  Future<double> movePoints({
    required String customerId,
    required String kind,
    num? points,
    int spendMinor = 0,
    int? eligibleSpendMinor,
    int? valueMinor,
    String? orderId,
  }) =>
      _orLocal(
        () => _movePointsOnline(
          customerId: customerId,
          kind: kind,
          points: points,
          spendMinor: spendMinor,
          eligibleSpendMinor: eligibleSpendMinor,
          valueMinor: valueMinor,
          orderId: orderId,
        ),
        (o) async {
          await o.apply('points', {
            'office': office,
            'customer_id': customerId,
            'kind': kind,
            'points': ?points,
            'value_minor': ?valueMinor,
            'spend_minor': spendMinor,
            'eligible_spend_minor': ?eligibleSpendMinor,
            'order_id': orderId,
          });
          return (o.ledger.memberById(customerId)?['points_balance'] as num?)?.toDouble() ?? 0;
        },
        // Earning is recognised by the sale it is for; spending is not.
        idempotent: kind == 'earn',
      );
}

/// A refusal the clerk needs to see, as opposed to a bug.
class CommerceException implements Exception {
  const CommerceException(this.message);
  final String message;
  @override
  String toString() => message;
}
