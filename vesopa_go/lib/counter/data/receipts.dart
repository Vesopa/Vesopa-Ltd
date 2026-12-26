/// The receipts a venue can look back over: this device's own day (the
/// journal) and what every other till and phone sold, from the back office.
///
/// The back office's side is the till's own receipt history (GET
/// /till/receipts, vesopa_server/src/server.js), read into the same
/// [SaleRecord] the journal keeps, so one receipt opens, prints and goes back
/// the same way wherever it was sold. Everything that decides what is shown and
/// what can still go back is here, away from the screens, and tested.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart' show money;
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';

import 'journal.dart';

// ---- Reading the back office's receipts ------------------------------------

/// A number whether it came as one or as text (MySQL sends DECIMAL as text).
num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
int _int(Object? v) => _num(v).round();
bool _yes(Object? v) => v == true || _num(v) == 1;
DateTime _at(Object? v) => (DateTime.tryParse('${v ?? ''}') ?? DateTime.now()).toLocal();

/// How a payment was made, in the journal's words, from the till's tender
/// method, how the card was read and Go's own reference.
String _kind(Object? method, {Object? entry, String reference = ''}) => switch ('$method') {
      'card' when reference.startsWith('qr:') || entry == 'online' => 'qr',
      'card' when entry == 'contactless' => 'tap',
      'card' => 'machine',
      final m => m,
    };

/// A row of the list. The lines are not in it: [SaleRecord.items] says how many
/// were sold (null from a back office that does not send it yet).
SaleRecord saleFromRow(Map<String, dynamic> r) {
  final total = _int(r['total_minor']);
  final table = _int(r['table_number']);
  final online = _yes(r['paid_online']);
  return SaleRecord(
    id: '${r['id']}',
    number: 0,
    at: _at(r['closed_at']),
    clerk: '${r['clerk_name'] ?? ''}',
    lines: const [],
    subtotalMinor: total,
    discountMinor: _int(r['discount_minor']),
    totalMinor: total,
    payments: [
      for (final m in r['methods'] as List? ?? const []) Paid(kind: _kind(m, entry: online ? 'online' : null), amountMinor: 0),
    ],
    place: table > 0 ? tr('Table {0}', [table]) : '',
    customer: SaleRecord.customerName(r['customer_name'] as String?),
    terminal: '${r['terminal'] ?? ''}',
    fromServer: true,
    items: r['items'] == null ? null : _int(r['items']),
    refundedElsewhereMinor: _int(r['refunded_minor']),
  );
}

/// A whole receipt: GET /till/receipts/:id.
SaleRecord saleFromServer(Map<String, dynamic> body) {
  Map<String, dynamic> map(Object? v) => Map<String, dynamic>.from(v as Map? ?? const {});
  final order = map(body['order']);
  final status = map(body['status']);

  // Each choice is a line of its own there, after its item: put back under it.
  final lines = <SoldLine>[];
  final starts = <int>[]; // where each line begins among the back office's
  for (final (i, raw) in (body['lines'] as List? ?? const []).indexed) {
    final l = map(raw);
    final q = _num(l['quantity'] ?? 1);
    final total = (_num(l['unit_price_minor']) * q).round() - _int(l['discount_minor']);
    final name = '${l['name'] ?? ''}';
    final note = '${l['note'] ?? ''}'.trim();
    if (_yes(l['is_modifier']) && lines.isNotEmpty) {
      final on = lines.removeLast();
      lines.add(SoldLine(
        name: on.name,
        category: '',
        quantity: on.quantity,
        totalMinor: on.totalMinor + total,
        detail: [if (on.detail.isNotEmpty) on.detail, name].join(' · '),
        taxPercent: on.taxPercent,
        parts: on.parts + 1,
      ));
      continue;
    }
    starts.add(i);
    lines.add(SoldLine(
      // Weighed goods: "1.25 × Ham" is one thing on a receipt.
      name: q % 1 == 0 ? name : '$q × $name',
      category: '',
      quantity: q % 1 == 0 ? q.toInt() : 1,
      totalMinor: total,
      detail: note,
      taxPercent: _num(l['tax_percentage']).toDouble(),
      parts: 1,
    ));
  }

  final refunds = [
    for (final raw in status['refunds'] as List? ?? const []) _refund(map(raw), lines, starts),
  ];
  final known = refunds.fold(0, (s, r) => s + r.amountMinor);
  final table = _int(order['table_number']);
  return SaleRecord(
    id: '${order['id']}',
    number: 0,
    at: _at(order['closed_at']),
    clerk: '${order['clerk_name'] ?? ''}',
    lines: lines,
    subtotalMinor: _int(order['subtotal_minor']),
    discountMinor: _int(order['discount_minor']) + _int(order['voucher_minor']),
    totalMinor: _int(order['total_minor']),
    payments: [
      for (final raw in body['payments'] as List? ?? const [])
        if (map(raw) case final p)
          Paid(
            kind: _kind(p['method'], entry: p['entry_mode'], reference: '${p['reference'] ?? ''}'),
            amountMinor: _int(p['amount_minor']),
            tipMinor: _int(p['gratuity_minor']),
            reference: p['reference'] as String?,
          ),
    ],
    refunds: refunds,
    place: table > 0 ? tr('Table {0}', [table]) : '',
    customer: SaleRecord.customerName(order['customer_name'] as String?),
    serviceMinor: _int(order['service_minor']),
    terminal: '${order['terminal'] ?? ''}',
    fromServer: true,
    refundedElsewhereMinor: (_int(status['refunded_minor']) - known).clamp(0, 1 << 40),
  );
}

Refund _refund(Map<String, dynamic> r, List<SoldLine> lines, List<int> starts) {
  final note = '${r['note'] ?? ''}';
  final nos = {for (final n in r['line_nos'] as List? ?? const []) _int(n)};
  final reason = '${r['reason'] ?? ''}';
  return Refund(
    id: '${r['id']}',
    amountMinor: _int(r['amount_minor']),
    // Go writes its route in the note; the till says when a card was refunded.
    kind: RegExp(r'\((toCard|machine)\)|to the card').hasMatch(note) ? 'card' : (note.contains('(cash)') ? 'cash' : ''),
    reason: reason,
    by: '${r['staff_name'] ?? ''}',
    at: _at(r['at']),
    lines: {
      ..._itemsIn(reason, lines),
      for (final (i, start) in starts.indexed)
        if (nos.contains(start)) i: lines[i].quantity,
    },
  );
}

/// The lines named in a refund's reason ("Wrong item: 2× Cola, 1× Chips"),
/// which is all that a refund given on another Go, or before 2026-12-24, says.
Map<int, int> _itemsIn(String reason, List<SoldLine> lines) {
  final at = RegExp(r'(?:^|: )(?=\d+× )').firstMatch(reason);
  if (at == null) return const {};
  final words = reason.substring(at.end);
  final out = <int, int>{};
  for (final name in {for (final l in lines) l.name}) {
    final m = RegExp('(?:^|, )(\\d+)× ${RegExp.escape(name)}(?=, \\d+× |\$)').allMatches(words);
    var n = m.fold(0, (s, x) => s + int.parse(x.group(1)!));
    // The same item on two lines: the first is filled first.
    for (var i = 0; i < lines.length && n > 0; i++) {
      if (lines[i].name != name) continue;
      final take = n.clamp(0, lines[i].quantity);
      if (take > 0) out[i] = take;
      n -= take;
    }
  }
  return out;
}

// ---- This device's own day and the back office's, as one list ---------------

/// [mine], with what the back office knows that this device does not: refunds
/// given on another till. This device's own copy wins on everything else.
SaleRecord mergeSale(SaleRecord mine, SaleRecord server) {
  final had = {for (final r in mine.refunds) r.id};
  final refunds = [...mine.refunds, for (final r in server.refunds) if (!had.contains(r.id)) r]..sort((a, b) => a.at.compareTo(b.at));
  final known = refunds.fold(0, (s, r) => s + r.amountMinor);
  final elsewhere = server.refundedMinor > known ? server.refundedMinor - known : 0;
  return mine.copyWith(refunds: refunds, refundedElsewhereMinor: elsewhere);
}

/// One list, newest first, each sale once.
List<SaleRecord> mergeReceipts(List<SaleRecord> mine, List<SaleRecord> server, {Map<String, List<Refund>> given = const {}}) {
  final theirs = {for (final s in server) s.id: s};
  final own = {for (final s in mine) s.id};
  return [
    for (final s in mine) theirs[s.id] == null ? s : mergeSale(s, theirs[s.id]!),
    for (final s in theirs.values)
      if (!own.contains(s.id)) withGiven(s, given[s.id] ?? const []),
  ]..sort((a, b) => b.at.compareTo(a.at));
}

/// A sale from the back office with the refunds given here that it may not
/// have yet. A row has only a figure, so there the larger of the two stands.
SaleRecord withGiven(SaleRecord s, List<Refund> given) {
  if (given.isEmpty) return s;
  if (s.lines.isEmpty && s.refunds.isEmpty) {
    final here = given.fold(0, (n, r) => n + r.amountMinor);
    return here > s.refundedMinor ? s.copyWith(refundedElsewhereMinor: here) : s;
  }
  return mergeSale(s.copyWith(refunds: given, refundedElsewhereMinor: 0), s);
}

/// Where it was sold, as people say it: the table, the name, or the counter.
/// One paid with a test card says so first.
String receiptTitle(SaleRecord s) => [
      if (s.isTest) tr('Test') else if (s.testMinor > 0) tr('Part test'),
      s.place.isNotEmpty ? s.place : (s.customer.isNotEmpty ? s.customer : tr('Counter')),
    ].join(' · ');

enum ReceiptFilter { all, card, cash, refunded }

/// The rows for [filter] and what was typed in the search.
List<SaleRecord> findReceipts(List<SaleRecord> all, {ReceiptFilter filter = ReceiptFilter.all, String query = ''}) => [
      for (final s in all)
        if (switch (filter) {
              ReceiptFilter.all => true,
              ReceiptFilter.card => s.payments.any((p) => p.isCard && !p.isCredit),
              ReceiptFilter.cash => s.payments.any((p) => !p.isCard),
              ReceiptFilter.refunded => s.refundedMinor > 0,
            } &&
            receiptMatches(s, query))
          s,
    ];

/// By number, table or name, clerk, or amount: "208", "table 7", "rhys",
/// "£24.60", "24".
bool receiptMatches(SaleRecord s, String query) {
  final q = query.trim().toLowerCase().replaceAll(RegExp(r'[£৳,]'), '');
  if (q.isEmpty) return true;
  bool word(String v) => ' ${v.toLowerCase()}'.contains(' $q');
  if (word(receiptTitle(s)) || word(s.customer) || word(s.clerk)) return true;
  // This device's own number, or the one printed on the paper.
  if (s.label.toLowerCase().startsWith(q) || (q.length > 2 && paperNumber(s.id).toLowerCase().startsWith(q))) return true;
  final amount = (s.totalMinor / 100).toStringAsFixed(2);
  // Whole pounds find that many pounds and any pence; "2" is not every £2x.
  return q.contains('.') ? amount.startsWith(q) : amount.split('.').first == q;
}

/// The day at a glance. Refunds are beside the takings, never inside them, and
/// what a test card paid is not takings.
({int count, int takenMinor, int backMinor}) dayFigures(List<SaleRecord> sales) => (
      count: sales.where((s) => !s.isTest).length,
      takenMinor: sales.fold(0, (n, s) => n + s.takenMinor),
      backMinor: sales.fold(0, (n, s) => n + s.refundedMinor),
    );

/// The number at the foot of the printed receipt: the first eight characters of
/// the sale's id, as the till and the back office print it (receipt_pdf.js).
String paperNumber(String id) {
  final clean = id.replaceAll('-', '').toUpperCase();
  return clean.length <= 8 ? clean : clean.substring(0, 8);
}

/// "£1,284.60": the day's money is long enough to need its comma.
String moneyLong(int minor) => money(minor).replaceAllMapped(RegExp(r'\B(?=(\d{3})+\.)'), (_) => ',');

// ---- What can still go back -------------------------------------------------

/// How many of each line have gone back, by the refunds that say so.
List<int> itemsBack(SaleRecord s) {
  final back = List.filled(s.lines.length, 0);
  for (final r in s.refunds) {
    final items = r.lines.isNotEmpty ? r.lines : _itemsIn(r.reason, s.lines);
    for (final e in items.entries) {
      if (e.key < back.length) back[e.key] = (back[e.key] + e.value).clamp(0, s.lines[e.key].quantity);
    }
  }
  return back;
}

/// How many of each line can still go back.
List<int> itemsLeft(SaleRecord s) {
  final back = itemsBack(s);
  return [for (final (i, l) in s.lines.indexed) l.quantity - back[i]];
}

/// What each line is worth back: its share of what was really paid, so a
/// discount, a voucher or service on the whole bill comes off (or on) here as
/// it did on the receipt, and every line together is exactly the total (the
/// till's ReceiptDetail.lineValues).
List<int> lineValues(SaleRecord s) {
  final weights = [for (final l in s.lines) l.totalMinor < 0 ? 0 : l.totalMinor];
  final sum = weights.fold(0, (a, b) => a + b);
  final total = s.takenMinor < 0 ? 0 : s.takenMinor;
  if (sum == 0) return List.filled(weights.length, 0);
  final values = [for (final w in weights) w * total ~/ sum];
  var over = total - values.fold(0, (a, b) => a + b);
  final order = [for (var i = 0; i < weights.length; i++) i]
    ..sort((a, b) => (weights[b] * total % sum).compareTo(weights[a] * total % sum));
  for (final i in order) {
    if (over <= 0) break;
    if (weights[i] == 0) continue;
    values[i]++;
    over--;
  }
  return values;
}

/// What [picked] (how many of each line) comes to: never more than is left on
/// the receipt, and exactly what is left when nothing else is.
int itemsMinor(SaleRecord s, List<int> picked) {
  if (picked.every((n) => n <= 0)) return 0;
  final left = itemsLeft(s);
  final most = s.refundableMinor < 0 ? 0 : s.refundableMinor;
  if ([for (final (i, n) in left.indexed) picked[i] >= n].every((all) => all)) return most;
  final values = lineValues(s);
  var total = 0;
  for (final (i, l) in s.lines.indexed) {
    if (picked[i] <= 0 || l.quantity <= 0) continue;
    // Shared out over the line, so its last one makes up the pennies.
    int worth(int n) => (values[i] * n / l.quantity).round();
    final gone = l.quantity - left[i];
    total += worth(gone + picked[i]) - worth(gone);
  }
  return total.clamp(0, most);
}

/// What can still go back to the card itself: what it paid with its tip, less
/// what has already gone back to a card.
int cardLeft(SaleRecord s) {
  final card = s.cardPayment;
  if (card == null) return 0;
  final gone = s.refunds.fold(s.refundedElsewhereMinor, (n, r) => r.kind == 'cash' ? n : n + r.amountMinor);
  final left = card.amountMinor + card.tipMinor - gone;
  return left < 0 ? 0 : left;
}

/// The back office's line numbers for lines that have now gone back whole, so
/// the till greys them out too (EPOS 1.17). Empty when they are not known.
List<int> lineNumbers(SaleRecord s, Map<int, int> going) {
  if (s.lines.any((l) => l.parts <= 0)) return const [];
  final left = itemsLeft(s);
  final out = <int>[];
  var at = 0;
  for (final (i, l) in s.lines.indexed) {
    if ((going[i] ?? 0) > 0 && going[i]! >= left[i]) out.addAll([for (var n = 0; n < l.parts; n++) at + n]);
    at += l.parts;
  }
  return out;
}

/// Why [sale] cannot be refunded on this device, in plain words with where it
/// can be; null when it can.
///
/// A sale of this device's own day goes back as it always has. One from the
/// back office goes back from here only when everything is known: cash, or a
/// card payment this app can send back itself (its own by Tap to Pay or the
/// card machine, or Teya's), whose server refuses more than was paid. A card
/// taken by a till's own Dojo, Stripe or QR Pay is held by that till's account.
///
/// One a test card paid is not refunded at all: nothing came in, and cash given
/// for it would be the venue's own. One taken by a version before the mark is
/// known by its references; in a [practice] venue a pretend payment counts.
String? refundElsewhere(SaleRecord sale, {String thisDevice = '', bool practice = false}) {
  bool test(Paid p) => (p.kind == 'machine' || p.kind == 'tap') && (p.reference ?? '').startsWith('test:');
  if (sale.isTest || (!practice && sale.payments.isNotEmpty && sale.payments.every(test))) return tr('Paid with a test card: no money was taken, so there is nothing to give back.');
  if (!sale.fromServer) return null;
  if (sale.payments.any((p) => !const {'cash', 'tap', 'machine', 'qr', 'online'}.contains(p.kind))) {
    return tr('Paid with a gift card, points or a deposit. Refund it on the till, under Receipts.');
  }
  final held = sale.payments.where((p) => p.isCard && !goRefunds(p.reference));
  if (held.isEmpty) return null;
  if (sale.terminal.isEmpty) return tr('Paid by card on another till. Refund it there.');
  if (sale.terminal == thisDevice) return tr('This card payment cannot go back from here now. Refund it in your card company\'s own account.');
  return tr('Paid by card on {0}. Refund it there.', [sale.terminal]);
}

/// Whether [reference] is a card payment the back office can find and send back
/// for Go: Go's own payments by their id, Stripe's and Teya's.
bool goRefunds(String? reference) {
  final r = reference ?? '';
  if (r.startsWith('teya:')) return r.length > 5;
  if (isStripePayment(r)) return true; // one Stripe account for the venue, whichever till took it
  return RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}$').hasMatch(r);
}

// ---- From the back office ----------------------------------------------------

@immutable
class ServerDay {
  const ServerDay(this.sales, {this.cut = false});
  final List<SaleRecord> sales;

  /// The day had more than the back office sends at once: only the newest are here.
  final bool cut;
}

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// The day before, by the calendar: the night the clocks change is not 24 hours.
DateTime dayBefore(DateTime d) => DateTime(d.year, d.month, d.day - 1);
bool sameDay(DateTime a, DateTime b) => dayOf(a) == dayOf(b);

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// "Saturday 19 December", with the year when it is not this one.
String dayWords(DateTime d) =>
    '${tr(_days[d.weekday - 1])} ${d.day} ${tr(_months[d.month - 1])}${d.year == DateTime.now().year ? '' : ' ${d.year}'}';

/// "Today", "Yesterday", or the day.
String dayName(DateTime d) {
  final now = DateTime.now();
  if (sameDay(d, now)) return tr('Today');
  return sameDay(d, dayBefore(now)) ? tr('Yesterday') : dayWords(d);
}

/// [sales] (newest first) a day at a time. The list called Today is everything
/// since the last End of day, which may be a week of them.
List<({DateTime day, List<SaleRecord> sales})> byDay(List<SaleRecord> sales) {
  final out = <({DateTime day, List<SaleRecord> sales})>[];
  for (final s in sales) {
    if (out.isEmpty || !sameDay(out.last.day, s.at)) out.add((day: dayOf(s.at), sales: []));
    out.last.sales.add(s);
  }
  return out;
}

/// The day the last End of day was run (or the first sale kept, when it never
/// was), for as long as a sale from an earlier day than today is still here.
DateTime? noEndOfDaySince(JournalState j) {
  final now = DateTime.now();
  final oldest = j.sales.isEmpty ? null : j.sales.map((s) => s.at).reduce((a, b) => a.isBefore(b) ? a : b);
  if (oldest == null || sameDay(oldest, now) || oldest.isAfter(now)) return null;
  final started = j.dayStarted;
  return started == null || started.isAfter(oldest) ? oldest : started;
}

/// Every till's sales on a day (local midnight to midnight). Nothing in the
/// demo, and an error with no connection: the page then shows its own.
final serverDayProvider = FutureProvider.autoDispose.family<ServerDay, DateTime>((ref, day) async {
  final (demo, office) = ref.watch(tapProvider.select((s) => (s.demo, s.venue?.office)));
  if (demo || office == null) return const ServerDay([]);
  // The back office dates a sale in UTC, so ask for the days this one touches.
  final from = dayOf(day).toUtc();
  final to = DateTime(day.year, day.month, day.day + 1).subtract(const Duration(seconds: 1)).toUtc();
  final rows = await ref.read(apiProvider).receipts(from: from, to: to, limit: 1000);
  return ServerDay([
    for (final r in rows)
      if (saleFromRow(Map<String, dynamic>.from(r as Map)) case final s when sameDay(s.at, day)) s,
  ], cut: rows.length == 200 || rows.length >= 1000);
}, retry: (_, _) => null);

/// One receipt as the back office has it; null when it has none (not sent yet,
/// or the demo).
final serverReceiptProvider = FutureProvider.autoDispose.family<SaleRecord?, String>((ref, id) async {
  if (ref.watch(tapProvider.select((s) => s.demo || s.venue == null))) return null;
  return fetchReceipt(ref.read(apiProvider), id);
}, retry: (_, _) => null);

Future<SaleRecord?> fetchReceipt(TapApi api, String id) async {
  try {
    return saleFromServer(await api.receipt(id));
  } on TapApiError catch (e) {
    if (e.status == 404) return null;
    rethrow;
  }
}
