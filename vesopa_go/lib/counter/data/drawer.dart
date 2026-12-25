/// The cash drawer today: what should be in it, what that is made of, and
/// every movement, newest first (Cash & stock, owner's choice of 2026-12-25:
/// "Drawer and today's log").
///
/// The figures are the back office's (/api/tap/drawer), so every till's and
/// the Z's agree. With no connection, in the demo, or beside a back office
/// from before that route, they are this device's own: the cash its journal
/// took, and what was moved here since the app was opened.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/session.dart';

import 'journal.dart';

enum DrawerKind {
  noSale('no_sale'),
  paidIn('paid_in'),
  paidOut('expense'),
  refund('refund'),
  float('float'),
  wastage('wastage');

  const DrawerKind(this.wire);

  /// What the back office calls it.
  final String wire;

  static DrawerKind? of(Object? wire) => values.where((k) => k.wire == wire).firstOrNull;
}

/// One thing that happened: money in or out, the drawer opened, stock written off.
@immutable
class DrawerEvent {
  const DrawerEvent({required this.id, required this.kind, required this.at, this.amountMinor = 0, this.reason = '', this.staff = '', this.terminal = '', this.terminalLabel, this.what = '', this.cashMinor});
  final String id;
  final DrawerKind kind;
  final DateTime at;

  /// Always as it was filed, never below nothing: [signedMinor] has the sign.
  final int amountMinor;
  final String reason;
  final String staff;
  final String terminal;

  /// What people read for [terminal], where the back office says it differs.
  final String? terminalLabel;

  /// The stock a wastage was of: "2 × Pint of Bitter".
  final String what;

  /// How much of a refund was cash; null when the back office did not say.
  final int? cashMinor;

  /// A refund to a card or a gift card: on the log, but never in the drawer.
  bool get elsewhere => kind == DrawerKind.refund && cashMinor == 0 && amountMinor > 0;
  bool get out => kind == DrawerKind.paidOut || (kind == DrawerKind.refund && !elsewhere);
  int get signedMinor => out ? -amountMinor : amountMinor;

  /// Null for a kind this app does not know, or a row with no time.
  static DrawerEvent? from(Map<String, dynamic> j) {
    final kind = DrawerKind.of(j['kind']);
    final at = DateTime.tryParse('${j['at']}');
    if (kind == null || at == null) return null;
    return DrawerEvent(
      id: '${j['id'] ?? ''}',
      kind: kind,
      at: at.toLocal(),
      amountMinor: ((j['amount_minor'] as num?)?.toInt() ?? 0).abs(),
      reason: '${j['reason'] ?? ''}'.trim(),
      staff: '${j['staff_name'] ?? ''}'.trim(),
      terminal: '${j['terminal'] ?? ''}'.trim(),
      terminalLabel: j['terminal_label'] as String?,
      what: '${j['what'] ?? ''}'.trim(),
      cashMinor: (j['cash_minor'] as num?)?.toInt().abs(),
    );
  }
}

/// What the log is narrowed to.
enum DrawerFilter {
  all,
  cash,
  wastage;

  bool holds(DrawerEvent e) => switch (this) {
        all => true,
        cash => e.kind != DrawerKind.wastage && !e.elsewhere,
        wastage => e.kind == DrawerKind.wastage,
      };
}

@immutable
class DrawerDay {
  const DrawerDay({
    this.figures = true,
    this.floatMinor,
    this.cashSalesMinor = 0,
    this.paidInMinor = 0,
    this.paidOutMinor = 0,
    this.cashRefundsMinor = 0,
    this.cashbackMinor = 0,
    this.expectedMinor = 0,
    this.events = const [],
    this.since,
    this.local = false,
  });

  /// False for a clerk who may not read the X report: a blind cash-up.
  final bool figures;

  /// Null until somebody has counted a float in today.
  final int? floatMinor;
  final int cashSalesMinor;
  final int paidInMinor;
  final int paidOutMinor;
  final int cashRefundsMinor;

  /// Handed over with a card payment on a Windows till. Nought at most venues.
  final int cashbackMinor;
  final int expectedMinor;

  /// Newest first.
  final List<DrawerEvent> events;
  final DateTime? since;

  /// This device's own figures, not the back office's.
  final bool local;

  factory DrawerDay.fromJson(Map<String, dynamic> j) {
    int of(String k) => (j[k] as num?)?.toInt() ?? 0;
    return DrawerDay(
      figures: j['figures'] != false && j['expected_minor'] != null,
      floatMinor: (j['float_minor'] as num?)?.toInt(),
      cashSalesMinor: of('cash_sales_minor'),
      paidInMinor: of('paid_in_minor'),
      paidOutMinor: of('paid_out_minor').abs(),
      cashRefundsMinor: of('cash_refunds_minor').abs(),
      cashbackMinor: of('cashback_minor').abs(),
      expectedMinor: of('expected_minor'),
      since: DateTime.tryParse('${j['since']}')?.toLocal(),
      events: [
        for (final e in j['events'] as List? ?? const [])
          ?DrawerEvent.from(Map<String, dynamic>.from(e as Map)),
      ],
    );
  }

  /// From what this device knows by itself: the cash in its [journal] and the
  /// [moves] made on it, today and since the last End of day. The back office
  /// counts today alone too, so a day that was never closed does not add up.
  factory DrawerDay.here(JournalState journal, List<DrawerEvent> moves, {bool figures = true}) {
    final now = DateTime.now();
    final midnight = DateTime(now.year, now.month, now.day), last = journal.zs.firstOrNull?.to;
    bool counts(DateTime at) => !at.isBefore(midnight) && (last == null || at.isAfter(last));
    final mine = [for (final m in moves) if (counts(m.at)) m]..sort((a, b) => b.at.compareTo(a.at));
    int sum(DrawerKind k) => mine.where((m) => m.kind == k).fold(0, (n, m) => n + m.amountMinor);
    // Also those of a sale that is not in the journal: the cash was from here.
    final refunds = <String, Refund>{
      for (final r in journal.sales.expand((s) => s.refunds).followedBy(journal.given.values.expand((r) => r)))
        if (r.kind == 'cash' && counts(r.at)) r.id: r,
    }.values;
    // A new float replaces the one before it, never adds to it.
    final float = mine.where((m) => m.kind == DrawerKind.float).firstOrNull?.amountMinor;
    final sold = [for (final s in journal.sales) if (counts(s.at)) for (final p in s.payments) if (!p.isCard) p.amountMinor].fold(0, (n, p) => n + p);
    final back = refunds.fold(0, (n, r) => n + r.amountMinor);
    final paidIn = sum(DrawerKind.paidIn), paidOut = sum(DrawerKind.paidOut);
    return DrawerDay(
      figures: figures,
      floatMinor: float,
      cashSalesMinor: sold,
      paidInMinor: paidIn,
      paidOutMinor: paidOut,
      cashRefundsMinor: back,
      expectedMinor: (float ?? 0) + sold - back + paidIn - paidOut,
      local: true,
      events: [
        ...mine,
        for (final r in refunds) DrawerEvent(id: r.id, kind: DrawerKind.refund, at: r.at, amountMinor: r.amountMinor, reason: r.reason, staff: r.by),
      ]..sort((a, b) => b.at.compareTo(a.at)),
    );
  }
}

/// What was moved on this device since the app was opened, newest first: only
/// read when the back office cannot be asked.
final drawerMovesProvider = NotifierProvider<DrawerMoves, List<DrawerEvent>>(DrawerMoves.new);

class DrawerMoves extends Notifier<List<DrawerEvent>> {
  @override
  List<DrawerEvent> build() {
    // Another venue's drawer is another drawer (Settings, Switch venue).
    ref.watch(tapProvider.select((s) => s.venue?.office));
    return const [];
  }

  /// Kept once, however often it is told.
  void add(DrawerEvent e) => state = [e, for (final x in state) if (x.id != e.id) x].take(200).toList();
}

/// Whose shift is open, from `/till/clock`: null when it does not say.
({bool on, DateTime? since})? shiftOf(Map<String, dynamic> clock, int staffId) {
  final open = clock['open'];
  if (open is! List) return null;
  for (final o in open) {
    if (o is Map && '${o['staff_id']}' == '$staffId') return (on: true, since: DateTime.tryParse('${o['clocked_in_at']}')?.toLocal());
  }
  return (on: false, since: null);
}
