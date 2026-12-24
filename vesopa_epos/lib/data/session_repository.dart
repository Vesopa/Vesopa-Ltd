import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'local/database.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// A count and an amount, which is how every line of a Z report is read.
///
/// "Drink 204.40" says the bar took two hundred pounds. "Drink [55] 204.40"
/// says it did so across fifty-five items, and the two numbers together are
/// what a manager actually checks — an average that has moved is the thing
/// worth asking about, and it cannot be seen without both.
class ReportTally {
  const ReportTally({this.count = 0, this.amountMinor = 0});

  final int count;
  final int amountMinor;

  ReportTally plus(int amountMinor, {int count = 1}) => ReportTally(
        count: this.count + count,
        amountMinor: this.amountMinor + amountMinor,
      );

  bool get isEmpty => count == 0 && amountMinor == 0;

  ReportTally operator +(ReportTally o) => ReportTally(count: count + o.count, amountMinor: amountMinor + o.amountMinor);

  Map<String, Object?> toJson() => {'c': count, 'a': amountMinor};
  static ReportTally fromJson(Object? j) => j is Map
      ? ReportTally(count: (j['c'] as num?)?.toInt() ?? 0, amountMinor: (j['a'] as num?)?.toInt() ?? 0)
      : const ReportTally();
}

/// Sum a set of tallies into the TOTAL line that closes each section.
ReportTally totalOf(Iterable<ReportTally> tallies) {
  var count = 0;
  var amount = 0;
  for (final t in tallies) {
    count += t.count;
    amount += t.amountMinor;
  }
  return ReportTally(count: count, amountMinor: amount);
}

/// A point-in-time reading of the trading period.
class TillReport {
  const TillReport({
    required this.isZ,
    required this.zNumber,
    required this.openedAt,
    required this.closedAt,
    required this.orderCount,
    required this.grossMinor,
    required this.discountMinor,
    required this.taxMinor,
    required this.byMethod,
    required this.byDepartment,
    required this.openingFloatMinor,
    this.covers = 0,
    this.voids = const ReportTally(),
    this.noSales = const ReportTally(),
    this.refunds = const ReportTally(),
    this.expenses = const ReportTally(),
    this.paidIn = const ReportTally(),
    this.cashRefundsMinor = 0,
    this.cashbackMinor = 0,
    this.wastage = const ReportTally(),
    this.discounts = const ReportTally(),
    this.gratuityMinor = 0,
    this.declaredCashMinor,
    this.terminalName,
    this.staffName,
  });

  final bool isZ;
  final int? zNumber;
  final DateTime openedAt;
  final DateTime? closedAt;
  final int orderCount;
  final int grossMinor;
  final int discountMinor;
  final int taxMinor;

  /// Tender and department, each with the count beside the money.
  final Map<String, ReportTally> byMethod;
  final Map<String, ReportTally> byDepartment;

  final int openingFloatMinor;

  /// How many people were served, where the venue counts covers. Zero is a
  /// counter till, and a zero average spend follows from it rather than being
  /// a division nobody can do.
  final int covers;

  /// The lines a manager reads looking for something. See TillEvents.
  final ReportTally voids;
  final ReportTally noSales;
  final ReportTally refunds;

  /// Money paid out of the drawer that was not a refund, and the drawer is
  /// short by it. Counted with its total, like a refund.
  final ReportTally expenses;

  /// Money put into the drawer that was not a sale (2026-10-26): change from
  /// the bank, a float top-up. The drawer holds it, so the Z expects it.
  final ReportTally paidIn;

  /// The part of the refunds handed back in cash from the drawer.
  final int cashRefundsMinor;

  /// Cash handed over as cashback on card payments. It came out of the drawer.
  final int cashbackMinor;

  /// Wastage rung on this till: a count of entries, no money. The till holds
  /// no cost price, and a wastage priced at retail would overstate what was
  /// lost; the back office's Wastage Report has the real figure.
  final ReportTally wastage;

  /// Bills that carried a reduction, and what it came to.
  final ReportTally discounts;

  /// Tips taken on the card machine. Not takings — it belongs to whoever earned
  /// it — but it is in the drawer's card total and has to be accounted for.
  final int gratuityMinor;

  final String? terminalName;

  /// Who was signed on when the report was taken.
  final String? staffName;

  /// What was counted in the drawer before this Z was run, when the venue asks.
  ///
  /// Null means nobody was asked — the venue has the declaration switched off,
  /// or this is an X report. Deliberately nullable rather than zero: "not
  /// counted" and "counted, and the drawer was empty" are different facts, and
  /// a Z that printed "down £240.00" because nobody was asked would be worse
  /// than one that says nothing.
  final int? declaredCashMinor;

  /// For the local link: a till's report asked for by the master (2026-11-15).
  Map<String, Object?> toJson() => {
        'is_z': isZ,
        'z': zNumber,
        'opened': openedAt.millisecondsSinceEpoch,
        'closed': closedAt?.millisecondsSinceEpoch,
        'orders': orderCount,
        'gross': grossMinor,
        'discount': discountMinor,
        'tax': taxMinor,
        'by_method': {for (final e in byMethod.entries) e.key: e.value.toJson()},
        'by_department': {for (final e in byDepartment.entries) e.key: e.value.toJson()},
        'float': openingFloatMinor,
        'covers': covers,
        'voids': voids.toJson(),
        'no_sales': noSales.toJson(),
        'refunds': refunds.toJson(),
        'expenses': expenses.toJson(),
        'paid_in': paidIn.toJson(),
        'cash_refunds': cashRefundsMinor,
        'cashback': cashbackMinor,
        'wastage': wastage.toJson(),
        'discounts': discounts.toJson(),
        'gratuity': gratuityMinor,
        'declared': declaredCashMinor,
        'terminal': terminalName,
        'staff': staffName,
      };

  static TillReport fromJson(Map<dynamic, dynamic> j) {
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    Map<String, ReportTally> tallies(String k) => {
          for (final e in (j[k] as Map? ?? const {}).entries) '${e.key}': ReportTally.fromJson(e.value),
        };
    final closed = (j['closed'] as num?)?.toInt();
    return TillReport(
      isZ: j['is_z'] == true,
      zNumber: (j['z'] as num?)?.toInt(),
      openedAt: DateTime.fromMillisecondsSinceEpoch(n('opened')),
      closedAt: closed == null ? null : DateTime.fromMillisecondsSinceEpoch(closed),
      orderCount: n('orders'),
      grossMinor: n('gross'),
      discountMinor: n('discount'),
      taxMinor: n('tax'),
      byMethod: tallies('by_method'),
      byDepartment: tallies('by_department'),
      openingFloatMinor: n('float'),
      covers: n('covers'),
      voids: ReportTally.fromJson(j['voids']),
      noSales: ReportTally.fromJson(j['no_sales']),
      refunds: ReportTally.fromJson(j['refunds']),
      expenses: ReportTally.fromJson(j['expenses']),
      paidIn: ReportTally.fromJson(j['paid_in']),
      cashRefundsMinor: n('cash_refunds'),
      cashbackMinor: n('cashback'),
      wastage: ReportTally.fromJson(j['wastage']),
      discounts: ReportTally.fromJson(j['discounts']),
      gratuityMinor: n('gratuity'),
      declaredCashMinor: (j['declared'] as num?)?.toInt(),
      terminalName: j['terminal'] as String?,
      staffName: j['staff'] as String?,
    );
  }

  /// Several tills' reports as one: every figure added up, the period from
  /// the earliest opening to the latest close. The drawers stay separate in
  /// life, so the cash expected here is the sum of what each should hold.
  static TillReport combined(List<TillReport> reports, {required String name, String? staffName}) {
    Map<String, ReportTally> add(Iterable<Map<String, ReportTally>> maps) {
      final out = <String, ReportTally>{};
      for (final m in maps) {
        for (final e in m.entries) {
          out[e.key] = (out[e.key] ?? const ReportTally()) + e.value;
        }
      }
      return out;
    }

    int sum(int Function(TillReport r) f) => reports.fold(0, (s, r) => s + f(r));
    ReportTally tally(ReportTally Function(TillReport r) f) =>
        reports.fold(const ReportTally(), (s, r) => s + f(r));
    final closes = [for (final r in reports) if (r.closedAt != null) r.closedAt!];
    final declared = reports.isNotEmpty && reports.every((r) => r.declaredCashMinor != null)
        ? sum((r) => r.declaredCashMinor!)
        : null;
    return TillReport(
      isZ: reports.isNotEmpty && reports.every((r) => r.isZ),
      zNumber: null,
      openedAt: reports.map((r) => r.openedAt).reduce((a, b) => a.isBefore(b) ? a : b),
      closedAt: closes.isEmpty ? null : closes.reduce((a, b) => a.isAfter(b) ? a : b),
      orderCount: sum((r) => r.orderCount),
      grossMinor: sum((r) => r.grossMinor),
      discountMinor: sum((r) => r.discountMinor),
      taxMinor: sum((r) => r.taxMinor),
      byMethod: add(reports.map((r) => r.byMethod)),
      byDepartment: add(reports.map((r) => r.byDepartment)),
      openingFloatMinor: sum((r) => r.openingFloatMinor),
      covers: sum((r) => r.covers),
      voids: tally((r) => r.voids),
      noSales: tally((r) => r.noSales),
      refunds: tally((r) => r.refunds),
      expenses: tally((r) => r.expenses),
      paidIn: tally((r) => r.paidIn),
      cashRefundsMinor: sum((r) => r.cashRefundsMinor),
      cashbackMinor: sum((r) => r.cashbackMinor),
      wastage: tally((r) => r.wastage),
      discounts: tally((r) => r.discounts),
      gratuityMinor: sum((r) => r.gratuityMinor),
      declaredCashMinor: declared,
      terminalName: name,
      staffName: staffName,
    );
  }

  /// What should physically be in the drawer: the float plus everything taken
  /// in cash, less what was paid out of it. A window cleaner paid £30 from
  /// the drawer is £30 the drawer is honestly short by, and a Z that called
  /// that "down" would have the manager counting twice.
  ///
  /// Since 2026-10-26 (Pontardawe: "staff have to add points, expenses etc
  /// every day to make the final total; if they don't it looks as if they are
  /// down cash") the whole of the drawer's day is in it: money paid in, cash
  /// refunds and cashback handed over. Points, gift cards, vouchers, deposits
  /// and accounts were never cash and are not in it -- they are listed beside
  /// it as Other payments, so they no longer look like missing cash.
  int get expectedCashMinor =>
      openingFloatMinor +
      cashSalesMinor +
      paidIn.amountMinor -
      expenses.amountMinor -
      cashRefundsMinor -
      cashbackMinor;

  /// Cash taken for sales, after change.
  int get cashSalesMinor => byMethod['cash']?.amountMinor ?? 0;

  /// Card taken (on the machine or keyed), tips included in the payments.
  int get cardMinor => byMethod['card']?.amountMinor ?? 0;

  /// What was paid other than cash and card: points, gift cards, vouchers,
  /// deposits, accounts. Takings, but never in the drawer.
  Map<String, ReportTally> get otherPayments => {
        for (final e in byMethod.entries)
          if (e.key != 'cash' && e.key != 'card') e.key: e.value,
      };

  int get otherPaymentsMinor =>
      otherPayments.values.fold<int>(0, (s, t) => s + t.amountMinor);

  /// Counted minus expected. Positive is over, negative is short.
  ///
  /// Null when nothing was counted, so the caller prints nothing rather than
  /// printing a difference against a figure nobody supplied.
  int? get cashDifferenceMinor {
    final counted = declaredCashMinor;
    return counted == null ? null : counted - expectedCashMinor;
  }

  /// Takings divided by bills. Zero rather than a division by zero on a till
  /// that has not traded.
  int get averageSpendMinor =>
      orderCount == 0 ? 0 : (grossMinor / orderCount).round();

  /// Takings divided by people, where covers are counted.
  int get averageCoverMinor =>
      covers == 0 ? 0 : (grossMinor / covers).round();
}

/// Owns the trading period. X reads it; Z reads it, closes it, and opens the
/// next one.
class SessionRepository {
  SessionRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  /// The session sales are currently booked against, opening one if the till
  /// has never traded.
  Future<TillSession> current() async {
    final open = await (_db.select(_db.tillSessions)
          ..where((s) => s.closedAt.isNull())
          ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
          ..limit(1))
        .get();

    if (open.isNotEmpty) return open.first;
    return _open(0);
  }

  Future<TillSession> _open(int floatMinor) async {
    final id = _uuid.v4();
    await _db.into(_db.tillSessions).insert(
          TillSessionsCompanion.insert(
            id: id,
            openingFloatMinor: Value(floatMinor),
          ),
        );
    return (_db.select(_db.tillSessions)..where((s) => s.id.equals(id)))
        .getSingle();
  }

  /// Set the cash counted into the drawer for the period that is open.
  ///
  /// The float has been on the session and printed on the Z since sessions
  /// existed — as "Opening float" — and there has never been a way to enter it.
  /// It was always zero, so "cash expected" was always the takings and never
  /// what should actually be in the drawer.
  ///
  /// Applies to the open period, not the next one. A float is counted in at the
  /// start of a shift and that is when somebody presses this; carrying it
  /// forward to a period nobody has opened yet would put it on the wrong Z.
  ///
  /// Negative is refused. A drawer cannot start owing money, and the arithmetic
  /// below it would balance perfectly all the way to a Z that says the till is
  /// up when it is down.
  Future<TillSession> setOpeningFloat(int minor) async {
    final session = await current();
    if (minor < 0) return session;
    await (_db.update(_db.tillSessions)..where((s) => s.id.equals(session.id)))
        .write(TillSessionsCompanion(openingFloatMinor: Value(minor)));
    return (_db.select(_db.tillSessions)..where((s) => s.id.equals(session.id)))
        .getSingle();
  }

  /// The Z reports this till has already run, newest first.
  ///
  /// For the reprint key on the Functions page. A Z is the document a venue
  /// hands their accountant, and it is printed once on thermal paper next to a
  /// cash drawer — so "the printer had no paper", "it printed and somebody
  /// binned it" and "we need last Tuesday's again" are all ordinary Monday
  /// mornings, and none of them used to have an answer.
  ///
  /// [days] back rather than everything, because that is what was asked for and
  /// because the list is a thing somebody scrolls at a counter. A closed
  /// session with no z_number is not a Z — it cannot happen through zReport,
  /// but a session closed by some future path would show up as a report with
  /// no number on it, and a report nobody can name is worse than absent.
  Future<List<TillSession>> recentZs({int days = 7}) {
    final from = DateTime.now().subtract(Duration(days: days));
    return (_db.select(_db.tillSessions)
          ..where((s) =>
              s.closedAt.isNotNull() &
              s.zNumber.isNotNull() &
              s.closedAt.isBiggerOrEqualValue(from))
          ..orderBy([(s) => OrderingTerm.desc(s.closedAt)]))
        .get();
  }

  /// Rebuild a Z that has already been run.
  ///
  /// Recomputed from the orders rather than stored, and that is deliberate:
  /// the sales are still in the till's own database keyed by session, so the
  /// figures come out identical to the paper — and there is no second copy of
  /// the totals to drift from the first.
  ///
  /// The consequence worth knowing is that this is a *reprint*, not an
  /// archive: a till whose local database is wiped and re-synced has no orders
  /// to rebuild from, and the reprint list will be empty rather than wrong.
  Future<TillReport> reprintZ(
    TillSession session, {
    String? terminalName,
    String? staffName,
  }) =>
      _report(
        session,
        isZ: true,
        terminalName: terminalName,
        staffName: staffName,
      );

  /// X report: read the open session without changing anything. Safe to run as
  /// often as the manager likes, mid-service included.
  Future<TillReport> xReport({String? terminalName, String? staffName}) async {
    final session = await current();
    return _report(
      session,
      isZ: false,
      terminalName: terminalName,
      staffName: staffName,
    );
  }

  /// Z report: close the trading period and start a new one.
  ///
  /// The read and the close happen in one transaction, so a sale rung up while
  /// the report is generating cannot land in the closed session after it has
  /// been totalled — it falls into the new one instead. Without that, the
  /// printed Z and the stored Z would disagree.
  Future<TillReport> zReport({
    String? terminalName,
    String? staffName,
    int? declaredCashMinor,
  }) async {
    return _db.transaction(() async {
      final session = await current();
      final report = await _report(
        session,
        isZ: true,
        terminalName: terminalName,
        staffName: staffName,
      );

      final lastZ = await (_db.selectOnly(_db.tillSessions)
            ..addColumns([_db.tillSessions.zNumber.max()]))
          .getSingle();
      final nextZ = (lastZ.read(_db.tillSessions.zNumber.max()) ?? 0) + 1;

      await (_db.update(_db.tillSessions)..where((s) => s.id.equals(session.id)))
          .write(
        TillSessionsCompanion(
          closedAt: Value(DateTime.now()),
          zNumber: Value(nextZ),
        ),
      );

      // The next period starts with the cash that stays in the drawer.
      await _open(session.openingFloatMinor);

      return TillReport(
        isZ: true,
        zNumber: nextZ,
        openedAt: report.openedAt,
        closedAt: DateTime.now(),
        orderCount: report.orderCount,
        grossMinor: report.grossMinor,
        discountMinor: report.discountMinor,
        taxMinor: report.taxMinor,
        byMethod: report.byMethod,
        byDepartment: report.byDepartment,
        openingFloatMinor: report.openingFloatMinor,
        covers: report.covers,
        voids: report.voids,
        noSales: report.noSales,
        refunds: report.refunds,
        expenses: report.expenses,
        // Paid in, cash refunds and cashback were left out of this copy, so a
        // Z (never an X) expected cash the drawer had already handed over:
        // Pontardawe, 2026-11-14, two cashbacks (GBP 45) and the Z "down".
        paidIn: report.paidIn,
        cashRefundsMinor: report.cashRefundsMinor,
        cashbackMinor: report.cashbackMinor,
        wastage: report.wastage,
        discounts: report.discounts,
        gratuityMinor: report.gratuityMinor,
        declaredCashMinor: declaredCashMinor,
        terminalName: report.terminalName,
        staffName: report.staffName,
      );
    });
  }

  Future<TillReport> _report(
    TillSession session, {
    required bool isZ,
    String? terminalName,
    String? staffName,
  }) async {
    // Only settled sales count. Parked and voided orders are deliberately
    // excluded — a bill still sitting on a table is not takings. So are
    // practice sales (training mode): no money changed hands, and a trainee's
    // afternoon must not inflate the drawer the manager counts against.
    final orders = await (_db.select(_db.orders)
          ..where((o) =>
              o.sessionId.equals(session.id) &
              o.status.equals('closed') &
              o.training.equals(false)))
        .get();

    final ids = orders.map((o) => o.id).toList();

    var gross = 0;
    var discount = 0;
    var tax = 0;
    var covers = 0;
    var discountedBills = 0;
    for (final o in orders) {
      gross += o.totalMinor;
      discount += o.discountMinor;
      tax += o.taxMinor;
      covers += o.covers ?? 0;
      if (o.discountMinor > 0) discountedBills++;
    }

    final byMethod = <String, ReportTally>{};
    var gratuity = 0;
    var cashback = 0;
    if (ids.isNotEmpty) {
      final payments = await (_db.select(_db.payments)
            ..where((p) => p.orderId.isIn(ids)))
          .get();
      // CHANGE IS NOT TAKINGS (2026-10-19).
      //
      // A cash payment row holds what was handed over -- a £20 note for a
      // £7.50 round is a £20 row, so the receipt can print "Change £12.50".
      // Added up as it stood, every note's change counted as cash taken:
      // Pontardawe's Saturday Z showed cash £527.20 and payments £1,235.49
      // against £1,025.69 of sales, and "cash expected" asked for £209.80 the
      // drawer had already given back. So each sale's overpayment comes off
      // its cash before anything is added up. Card cannot overpay, and the
      // departments were right all along.
      final byOrder = <String, List<Payment>>{};
      for (final p in payments) {
        (byOrder[p.orderId] ??= []).add(p);
      }
      final totalOf = {for (final o in orders) o.id: o.totalMinor};
      for (final entry in byOrder.entries) {
        final rows = entry.value;
        var change = rows.fold<int>(0, (s, p) => s + p.amountMinor) -
            (totalOf[entry.key] ?? 0);
        for (final p in rows.reversed) {
          var amount = p.amountMinor;
          if (change > 0 && p.method == 'cash') {
            final off = change < amount ? change : amount;
            amount -= off;
            change -= off;
          }
          // One tender taken is one count, whatever it settled — a bill split
          // across two cards is two card payments, and that is what the drawer
          // reconciliation is counting against.
          byMethod[p.method] =
              (byMethod[p.method] ?? const ReportTally()).plus(amount);
          gratuity += p.gratuityMinor;
          cashback += p.cashbackMinor;
        }
      }
    }

    final byDepartment = <String, ReportTally>{};
    if (ids.isNotEmpty) {
      final lines = await (_db.select(_db.orderLines)
            ..where((l) => l.orderId.isIn(ids)))
          .get();
      final products = await _db.select(_db.products).get();
      final deptOf = {
        for (final p in products) p.pluId: p.departmentName ?? tr('Other'),
      };
      for (final l in lines) {
        final dept = deptOf[l.pluId] ?? tr('Other');
        // Counted by items sold rather than by lines: three of something on one
        // line is three sales of it, and a department count that said "1" for a
        // round of three would not reconcile against stock.
        byDepartment[dept] = (byDepartment[dept] ?? const ReportTally()).plus(
          (l.unitPriceMinor * l.quantity).round(),
          count: l.quantity.round(),
        );
      }
    }

    // Voids, no-sales and refunds. Read from the till's own log rather than
    // from the outbox, which is emptied as it is delivered — see TillEvents.
    final events = await (_db.select(_db.tillEvents)
          ..where((e) => e.sessionId.equals(session.id)))
        .get();
    var voids = const ReportTally();
    var noSales = const ReportTally();
    var refunds = const ReportTally();
    var expenses = const ReportTally();
    var paidIn = const ReportTally();
    var cashRefunds = 0;
    var wastage = const ReportTally();
    for (final e in events) {
      switch (e.kind) {
        case 'void':
          voids = voids.plus(e.amountMinor);
        case 'no_sale':
          noSales = noSales.plus(e.amountMinor);
        case 'refund':
          refunds = refunds.plus(e.amountMinor);
          cashRefunds += e.cashMinor;
        case 'paid_in':
          paidIn = paidIn.plus(e.amountMinor);
        case 'expense':
          expenses = expenses.plus(e.amountMinor);
        case 'wastage':
          wastage = wastage.plus(0);
      }
    }

    return TillReport(
      isZ: isZ,
      zNumber: session.zNumber,
      openedAt: session.openedAt,
      closedAt: session.closedAt,
      orderCount: orders.length,
      grossMinor: gross,
      discountMinor: discount,
      taxMinor: tax,
      byMethod: byMethod,
      byDepartment: byDepartment,
      openingFloatMinor: session.openingFloatMinor,
      covers: covers,
      voids: voids,
      noSales: noSales,
      refunds: refunds,
      expenses: expenses,
      paidIn: paidIn,
      cashRefundsMinor: cashRefunds,
      cashbackMinor: cashback,
      wastage: wastage,
      discounts: ReportTally(count: discountedBills, amountMinor: discount),
      gratuityMinor: gratuity,
      terminalName: terminalName,
      staffName: staffName,
    );
  }
}
