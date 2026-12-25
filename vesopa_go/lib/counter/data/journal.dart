/// The day's sales, kept on the device: what the reports, the receipts and
/// refunds read, with or without a signal.
///
/// The back office has every sale too (each one goes up through Go's
/// outbox as the till's own `/till/orders`), so this is the device's own copy
/// for the day, as TouchPoint keeps one. End of day (Z) files a summary and
/// starts a new day; the sales themselves stay in the back office.
///
/// A refund is money handed back and is not a negative sale (the till's rule,
/// vesopa_epos order_repository.dart logRefund): it is kept against the sale
/// it came off and goes on the Z beside the takings, never inside them.
library;

import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/payloads.dart' show isTestTender;
import 'package:vesopa_go/data/session.dart' show tapProvider;

@immutable
class SoldLine {
  const SoldLine({required this.name, required this.category, required this.quantity, required this.totalMinor, this.detail = '', this.taxPercent = 0, this.parts = 0});
  final String name;
  final String category;
  final int quantity;
  final int totalMinor;

  /// The portion and choices, as printed under the line: "Half · Coke".
  final String detail;

  /// The VAT rate in the price, for the receipt's VAT breakdown.
  final double taxPercent;

  /// How many of the back office's receipt lines this one is: itself and each
  /// choice, which are lines of their own there (payloads.dart). 0 when not
  /// known (a sale kept before 2026-12-24).
  final int parts;

  Map<String, Object?> toJson() => {
        'n': name,
        'c': category,
        'q': quantity,
        't': totalMinor,
        if (detail.isNotEmpty) 'd': detail,
        if (taxPercent != 0) 'v': taxPercent,
        if (parts > 0) 'p': parts,
      };
  factory SoldLine.fromJson(Map<String, dynamic> j) => SoldLine(
        name: j['n'] as String,
        category: j['c'] as String? ?? '',
        quantity: (j['q'] as num).toInt(),
        totalMinor: (j['t'] as num).toInt(),
        detail: j['d'] as String? ?? '',
        taxPercent: (j['v'] as num?)?.toDouble() ?? 0,
        parts: (j['p'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class Paid {
  const Paid({required this.kind, required this.amountMinor, this.tipMinor = 0, this.reference, this.test = false});

  /// `cash`, `tap` (on this device) or `machine` (a Dojo card machine).
  final String kind;
  final int amountMinor;
  final int tipMinor;

  /// Dojo's payment id, which a card refund goes back against.
  final String? reference;

  /// A test card, so no money came in: set as the sale is made, and never in a
  /// practice venue, where a pretend payment is meant to count.
  final bool test;
  bool get isCard => kind != 'cash';

  /// Paid with a gift card, a deposit, points or a voucher: not the drawer and
  /// not a bank card, so there is no card for it to go back to.
  bool get isCredit => const {'giftcard', 'deposit', 'points', 'voucher'}.contains(kind);

  /// Paid online by the customer: a QR code, or the venue's page.
  bool get isOnline => kind == 'qr' || kind == 'online';

  Map<String, Object?> toJson() => {'k': kind, 'a': amountMinor, if (tipMinor > 0) 'tip': tipMinor, if (reference != null) 'r': reference, if (test) 'x': true};
  factory Paid.fromJson(Map<String, dynamic> j) =>
      Paid(kind: j['k'] as String, amountMinor: (j['a'] as num).toInt(), tipMinor: (j['tip'] as num?)?.toInt() ?? 0, reference: j['r'] as String?, test: j['x'] == true);
}

@immutable
class Refund {
  const Refund({required this.id, required this.amountMinor, required this.kind, required this.reason, required this.by, required this.at, this.lines = const {}});
  final String id;
  final int amountMinor;

  /// `cash` or `card`; empty when another till did not say.
  final String kind;

  /// Why, with the items when it was given by item: "Wrong item: 2× Cola".
  final String reason;

  /// The manager who approved it.
  final String by;
  final DateTime at;

  /// The sale's lines that went back, by their place on it, and how many of
  /// each: they are not offered again. Empty for a refund of an amount.
  final Map<int, int> lines;

  /// The reason alone, without the items after it.
  String get why => reason.replaceFirst(RegExp(r'(^|: )\d+× .*$'), '');

  Map<String, Object?> toJson() => {
        'id': id,
        'a': amountMinor,
        'k': kind,
        'why': reason,
        'by': by,
        'at': at.toIso8601String(),
        if (lines.isNotEmpty) 'l': {for (final e in lines.entries) '${e.key}': e.value},
      };
  factory Refund.fromJson(Map<String, dynamic> j) => Refund(
        id: j['id'] as String,
        amountMinor: (j['a'] as num).toInt(),
        kind: j['k'] as String,
        reason: j['why'] as String? ?? '',
        by: j['by'] as String? ?? '',
        at: DateTime.parse(j['at'] as String),
        lines: {for (final e in (j['l'] as Map? ?? const {}).entries) int.parse('${e.key}'): (e.value as num).toInt()},
      );
}

/// One finished sale.
@immutable
class SaleRecord {
  const SaleRecord({
    required this.id,
    required this.number,
    required this.at,
    required this.clerk,
    required this.lines,
    required this.subtotalMinor,
    required this.discountMinor,
    required this.totalMinor,
    required this.payments,
    this.changeMinor = 0,
    this.refunds = const [],
    this.place = '',
    this.customer = '',
    this.serviceMinor = 0,
    this.terminal = '',
    this.fromServer = false,
    this.items,
    this.refundedElsewhereMinor = 0,
  });

  /// The bill's id: the same id the back office files the sale under.
  final String id;

  /// The receipt number on this device today: 1, 2, 3... A sale read from the
  /// back office has none (0): it goes by its [label].
  final int number;
  final DateTime at;
  final String clerk;
  final List<SoldLine> lines;
  final int subtotalMinor;
  final int discountMinor;
  final int totalMinor;
  final List<Paid> payments;

  /// Cash handed back over the total.
  final int changeMinor;
  final List<Refund> refunds;

  /// The table it was, for the receipt ("Table 7"); empty at the counter.
  final String place;

  /// The customer's name: the member's, or the name on a counter sale.
  final String customer;
  final int serviceMinor;

  // What the back office adds to a sale (receipts.dart); never kept here.

  /// The till or device that took it; empty for this device.
  final String terminal;

  /// Read from the back office: not in this device's own day.
  final bool fromServer;

  /// How many things were sold, for a row whose lines are not read yet.
  final int? items;

  /// Money the back office says went back that no refund in [refunds] is.
  final int refundedElsewhereMinor;

  /// What people call it: this device's number, or for a sale from the back
  /// office the start of its id, as its PDF and the till print it.
  String get label {
    if (number > 0) return '$number';
    final clean = id.replaceAll('-', '').toUpperCase();
    return clean.length <= 8 ? clean : clean.substring(0, 8);
  }

  int get itemCount => items ?? lines.fold(0, (n, l) => n + l.quantity);
  int get refundedMinor => refunds.fold(refundedElsewhereMinor, (s, r) => s + r.amountMinor);

  /// What can still go back: of a sale a test card paid a part of, only what
  /// was really taken, which is all the back office takes a refund for.
  int get refundableMinor => (isTest ? totalMinor : takenMinor) - refundedMinor;
  int get tipsMinor => payments.fold(0, (s, p) => s + p.tipMinor);

  /// What test cards paid of it, and what was really taken.
  int get testMinor => payments.where((p) => p.test).fold(0, (s, p) => s + p.amountMinor);
  int get takenMinor => testMinor == 0 ? totalMinor : max(0, totalMinor - testMinor);

  /// Paid with test cards alone: a test, not a sale.
  bool get isTest => payments.isNotEmpty && payments.every((p) => p.test);

  /// The card payment a refund goes back to, when the sale was paid by card.
  /// Never a test card's: it would hide the real card behind it.
  Paid? get cardPayment => payments.where((p) => p.isCard && !p.isCredit && !p.test && p.reference != null).firstOrNull;

  SaleRecord copyWith({List<Refund>? refunds, int? refundedElsewhereMinor}) => SaleRecord(
        id: id,
        number: number,
        at: at,
        clerk: clerk,
        lines: lines,
        subtotalMinor: subtotalMinor,
        discountMinor: discountMinor,
        totalMinor: totalMinor,
        payments: payments,
        changeMinor: changeMinor,
        refunds: refunds ?? this.refunds,
        place: place,
        customer: customer,
        serviceMinor: serviceMinor,
        terminal: terminal,
        fromServer: fromServer,
        items: items,
        refundedElsewhereMinor: refundedElsewhereMinor ?? this.refundedElsewhereMinor,
      );

  SaleRecord withRefund(Refund r) => copyWith(refunds: [...refunds, r]);

  Map<String, Object?> toJson() => {
        'id': id,
        'no': number,
        'at': at.toIso8601String(),
        'clerk': clerk,
        'lines': [for (final l in lines) l.toJson()],
        'sub': subtotalMinor,
        'disc': discountMinor,
        'total': totalMinor,
        'pay': [for (final p in payments) p.toJson()],
        if (changeMinor > 0) 'change': changeMinor,
        if (refunds.isNotEmpty) 'refunds': [for (final r in refunds) r.toJson()],
        if (place.isNotEmpty) 'place': place,
        if (customer.isNotEmpty) 'who': customer,
        if (serviceMinor > 0) 'service': serviceMinor,
      };

  factory SaleRecord.fromJson(Map<String, dynamic> j) => SaleRecord(
        id: j['id'] as String,
        number: (j['no'] as num).toInt(),
        at: DateTime.parse(j['at'] as String),
        clerk: j['clerk'] as String? ?? '',
        lines: [for (final l in j['lines'] as List) SoldLine.fromJson(Map<String, dynamic>.from(l as Map))],
        subtotalMinor: (j['sub'] as num).toInt(),
        discountMinor: (j['disc'] as num?)?.toInt() ?? 0,
        totalMinor: (j['total'] as num).toInt(),
        payments: [for (final p in j['pay'] as List) Paid.fromJson(Map<String, dynamic>.from(p as Map))],
        changeMinor: (j['change'] as num?)?.toInt() ?? 0,
        place: j['place'] as String? ?? '',
        customer: j['who'] as String? ?? '',
        serviceMinor: (j['service'] as num?)?.toInt() ?? 0,
        refunds: [for (final r in j['refunds'] as List? ?? const []) Refund.fromJson(Map<String, dynamic>.from(r as Map))],
      );

  /// A paid bill as the journal keeps it.
  factory SaleRecord.fromBill(Bill bill, {required int number, required Map<String, String> categoryNames, int changeMinor = 0, DateTime? at, bool practice = false}) =>
      SaleRecord(
        id: bill.id,
        number: number,
        at: at ?? DateTime.now(),
        clerk: bill.clerk,
        lines: [
          for (final l in bill.lines)
            SoldLine(
              name: l.product.name,
              category: categoryNames[l.product.category] ?? l.product.category,
              quantity: l.quantity,
              totalMinor: l.totalMinor,
              detail: [for (final c in l.choices) c.name, if (l.note.isNotEmpty) l.note].join(' · '),
              taxPercent: l.product.taxPercent,
              parts: 1 + l.choices.length,
            ),
        ],
        subtotalMinor: bill.subtotalMinor,
        discountMinor: bill.discountMinor,
        totalMinor: bill.totalMinor,
        payments: [for (final t in bill.tenders) Paid(kind: t.kind, amountMinor: t.amountMinor, tipMinor: t.tipMinor, reference: t.reference, test: !practice && isTestTender(t))],
        changeMinor: changeMinor,
        place: bill.tableNumber != null ? bill.name : '',
        customer: bill.member?.name ?? (bill.tableNumber == null ? customerName(bill.name) : ''),
        serviceMinor: bill.serviceMinor,
      );

  /// The name on a counter sale, or nothing when it is only what Go calls a
  /// sale nobody named ("Sale", "Quick sale").
  static String customerName(String? name) {
    final n = (name ?? '').trim();
    return RegExp(r'^(sale( \d+)?|quick sale|card payment|counter)$', caseSensitive: false).hasMatch(n) ? '' : n;
  }
}

/// What End of day files before starting a new day.
@immutable
class ZSummary {
  const ZSummary({required this.number, required this.from, required this.to, required this.sales, required this.netMinor, required this.cashMinor, required this.cardMinor, required this.refundsMinor, required this.by});
  final int number;
  final DateTime from;
  final DateTime to;
  final int sales;
  final int netMinor;
  final int cashMinor;
  final int cardMinor;
  final int refundsMinor;
  final String by;

  Map<String, Object?> toJson() => {
        'z': number,
        'from': from.toIso8601String(),
        'to': to.toIso8601String(),
        'sales': sales,
        'net': netMinor,
        'cash': cashMinor,
        'card': cardMinor,
        'refunds': refundsMinor,
        'by': by,
      };
  factory ZSummary.fromJson(Map<String, dynamic> j) => ZSummary(
        number: (j['z'] as num).toInt(),
        from: DateTime.parse(j['from'] as String),
        to: DateTime.parse(j['to'] as String),
        sales: (j['sales'] as num).toInt(),
        netMinor: (j['net'] as num).toInt(),
        cashMinor: (j['cash'] as num).toInt(),
        cardMinor: (j['card'] as num).toInt(),
        refundsMinor: (j['refunds'] as num).toInt(),
        by: j['by'] as String? ?? '',
      );
}

@immutable
class JournalState {
  const JournalState({this.sales = const [], this.zs = const [], this.dayStarted, this.loaded = false, this.given = const {}});

  /// Today's sales, newest first.
  final List<SaleRecord> sales;

  /// Past End of days, newest first (the last 60).
  final List<ZSummary> zs;
  final DateTime? dayStarted;
  final bool loaded;

  /// Refunds given here on sales that are not in [sales] (another till's, or
  /// one from before the last End of day), by the sale's id, for a month. The
  /// back office may not have them yet, and without this the same money would
  /// be offered again the moment it had gone back (the till's RefundLedger).
  final Map<String, List<Refund>> given;

  JournalState copyWith({List<SaleRecord>? sales, List<ZSummary>? zs, DateTime? dayStarted, Map<String, List<Refund>>? given}) => JournalState(
        sales: sales ?? this.sales,
        zs: zs ?? this.zs,
        dayStarted: dayStarted ?? this.dayStarted,
        loaded: loaded,
        given: given ?? this.given,
      );

  int get nextNumber => sales.isEmpty ? 1 : sales.first.number + 1;
  int get nextZ => zs.isEmpty ? 1 : zs.first.number + 1;
}

final journalProvider = NotifierProvider<Journal, JournalState>(Journal.new);

class Journal extends Notifier<JournalState> {
  static const _salesKey = 'vesopa_lite_sales';
  static const _zKey = 'vesopa_lite_z';
  static const _dayKey = 'vesopa_lite_day';
  static const _givenKey = 'vesopa_lite_refunds';

  /// False in tests and the demo's first frame: nothing is read or written.
  static bool persist = true;

  /// Whose day this is: every venue's is kept apart, under its own name. Null
  /// until the session knows ([toVenue]): what was kept before 2026-12-25.
  String? _venue;
  static String _of(String key, String? venue) => venue == null ? key : '$key@$venue';

  /// The read from storage. A sale can be paid before it finishes (the
  /// journal's first use may be the Pay screen), so the read merges into
  /// what is already here, and nothing is written until it is done.
  Future<void> _loading = Future.value();

  @override
  JournalState build() {
    if (persist) _loading = _load();
    return const JournalState();
  }

  Future<void> _load() async {
    final venue = _venue;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = [
        for (final s in jsonDecode(prefs.getString(_of(_salesKey, venue)) ?? '[]') as List) SaleRecord.fromJson(Map<String, dynamic>.from(s as Map)),
      ];
      final zs = [
        for (final z in jsonDecode(prefs.getString(_of(_zKey, venue)) ?? '[]') as List) ZSummary.fromJson(Map<String, dynamic>.from(z as Map)),
      ];
      final day = prefs.getString(_of(_dayKey, venue));
      // Sales recorded while the read was under way, renumbered after the stored ones.
      var next = stored.isEmpty ? 1 : stored.first.number + 1;
      final ids = {for (final s in stored) s.id};
      final early = [
        for (final s in state.sales.reversed)
          if (!ids.contains(s.id)) SaleRecord.fromJson({...s.toJson(), 'no': next++}),
      ].reversed;
      final month = DateTime.now().subtract(const Duration(days: 30));
      final given = {
        for (final e in (jsonDecode(prefs.getString(_givenKey) ?? '{}') as Map).entries)
          '${e.key}': [
            for (final r in e.value as List)
              if (Refund.fromJson(Map<String, dynamic>.from(r as Map)) case final x when x.at.isAfter(month)) x,
          ],
      }..removeWhere((_, list) => list.isEmpty);
      state = JournalState(
        sales: [...early, ...stored],
        zs: zs,
        dayStarted: day == null ? state.dayStarted : DateTime.tryParse(day),
        loaded: true,
        given: {
          ...given,
          for (final e in state.given.entries) e.key: [...?given[e.key], ...e.value],
        },
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = JournalState(sales: state.sales, dayStarted: state.dayStarted, loaded: true, given: state.given);
    }
  }

  /// This device is [office]'s now: it signed in, or moved there (Settings,
  /// Switch venue). The day so far stays with the venue it was taken in, and
  /// this one's comes out. A practice sale in a test venue must never be in the
  /// real day's figures, nor on its Z.
  Future<void> toVenue(String office) async {
    if (_venue == office) return;
    if (!persist) {
      if (_venue != null) state = const JournalState();
      _venue = office;
      return;
    }
    final from = _venue;
    if (from != null && !state.loaded) await _loading;
    if (!ref.mounted) return;
    // From here a sale is the new venue's, also while its day is still read.
    final day = state;
    _venue = office;
    if (from != null) state = const JournalState();
    final before = _loading;
    await (_loading = from == null ? _adopt(office, before) : _write(from, day).then((_) => _load()));
  }

  /// The first start of this version: what is kept without a name is this
  /// venue's. A sale taken before the name was known goes in with it.
  Future<void> _adopt(String office, Future<void> before) async {
    await before;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in const [_salesKey, _zKey, _dayKey]) {
        final kept = prefs.getString(key);
        if (kept == null) continue;
        await prefs.setString(_of(key, office), kept);
        await prefs.remove(key);
      }
    } catch (_) {
      // a full or locked store: the back office still has every sale
    }
    if (!ref.mounted) return;
    state = JournalState(sales: state.sales, dayStarted: state.dayStarted);
    await _load();
  }

  Future<void> _save() async {
    if (!persist) return;
    final venue = _venue;
    await _loading;
    // Another venue's by now: toVenue wrote this one's day as it left.
    if (ref.mounted && venue == _venue) await _write(venue, state);
  }

  Future<void> _write(String? venue, JournalState s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_of(_salesKey, venue), jsonEncode([for (final x in s.sales) x.toJson()]));
      await prefs.setString(_of(_zKey, venue), jsonEncode([for (final z in s.zs) z.toJson()]));
      await prefs.setString(_givenKey, jsonEncode({for (final e in s.given.entries) e.key: [for (final r in e.value) r.toJson()]}));
      if (s.dayStarted != null) await prefs.setString(_of(_dayKey, venue), s.dayStarted!.toIso8601String());
    } catch (_) {
      // a full or locked store: the back office still has every sale
    }
  }

  /// A bill paid in full. Returns the record, with its receipt number. A bill
  /// already in the journal is not filed twice.
  SaleRecord record(Bill bill, {required Map<String, String> categoryNames, int changeMinor = 0}) {
    final had = state.sales.where((x) => x.id == bill.id).firstOrNull;
    if (had != null) return had;
    var practice = false;
    if (bill.tenders.any(isTestTender)) {
      final s = ref.read(tapProvider);
      practice = s.demo || (s.venue?.test ?? false);
    }
    final rec = SaleRecord.fromBill(bill, number: state.nextNumber, categoryNames: categoryNames, changeMinor: changeMinor, practice: practice);
    state = state.copyWith(sales: [rec, ...state.sales], dayStarted: state.dayStarted ?? rec.at);
    _save();
    return rec;
  }

  /// A bill the session says was paid (a table's, or a counter sale's): filed
  /// unless the screen that took it already did.
  void recordOnce(Bill bill, {required Map<String, String> categoryNames}) => record(bill, categoryNames: categoryNames);

  /// A refund off [saleId]: kept against the sale when it is this device's,
  /// else in [JournalState.given].
  void addRefund(String saleId, Refund refund) {
    state = state.sales.any((s) => s.id == saleId)
        ? state.copyWith(sales: [for (final s in state.sales) s.id == saleId ? s.withRefund(refund) : s])
        : state.copyWith(given: _with(saleId, [refund]));
    _save();
  }

  Map<String, List<Refund>> _with(String saleId, List<Refund> refunds) => {
        ...state.given,
        saleId: [...?state.given[saleId], ...refunds],
      };

  /// End of day: file the summary and start a new day. The day's refunds are
  /// still remembered: the sales open again from the back office.
  ZSummary endOfDay({required ZSummary summary}) {
    var given = state.given;
    for (final s in state.sales) {
      if (s.refunds.isNotEmpty) given = {...given, s.id: [...?given[s.id], ...s.refunds]};
    }
    state = state.copyWith(sales: const [], zs: [summary, ...state.zs].take(60).toList(), dayStarted: DateTime.now(), given: given);
    _save();
    return summary;
  }
}
