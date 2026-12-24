import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'local/database.dart';
import 'membership.dart' show membershipLineIntent;
import 'mix_match_engine.dart';
import 'modifier_layout.dart';
import 'price_levels.dart';
import 'pricing_engine.dart';
import 'split_portions.dart' show encodeLineIds;
import 'commerce.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Owns the sale lifecycle. Every write lands in the local database first and
/// is queued for the server second, both inside one transaction: the till is
/// authoritative for its own sales and never blocks on the network.
/// The six prices a catalogue row carries.
///
/// An extension rather than a field on [Product], because [Product] is drift's
/// generated row and every column on it is one the till syncs. This is a way of
/// *reading* five of those columns together, which is a different thing.
extension ProductPricing on Product {
  ProductPrices get prices => ProductPrices(
    priceMinor: priceMinor,
    price2Minor: price2Minor,
    price3Minor: price3Minor,
    price4Minor: price4Minor,
    price5Minor: price5Minor,
    price6Minor: price6Minor,
  );

  /// What to charge for this product at [level], falling back to Price 1 where
  /// the venue has not set one. See `data/price_levels.dart`.
  int priceAt(int level) => prices.at(level);
}

/// Where a product sits in the catalogue, for offers that name a department
/// or a group rather than products.
typedef ProductPlace = ({String? department, String? group});

class OrderRepository {
  OrderRepository(
    this._db, {
    List<Promotion> Function()? promotions,
    bool Function()? trainingMode,
    bool Function()? inDemoVenue,
    DateTime Function()? now,
  })  : promotionsAvailable = promotions ?? _noPromotions,
        _training = trainingMode ?? _notTraining,
        _inDemo = inDemoVenue ?? _notTraining,
        _now = now ?? DateTime.now;

  /// The clock offers are judged by. A happy hour is 17:00-19:00 on the till's
  /// clock; injectable so a test can stand inside it.
  final DateTime Function() _now;

  final AppDatabase _db;

  /// The venue's live offers, read at the moment a bill is totalled.
  ///
  /// A function rather than a list because promotions are cached in
  /// `CommerceRepository` and refreshed when the back office changes them, and
  /// a repository built once at start-up would otherwise hold the set that
  /// existed then — a happy hour that began at five would never apply.
  ///
  /// Defaults to none, so a test or a tool that builds a bare repository
  /// prices exactly as it did before offers existed.
  final List<Promotion> Function() promotionsAvailable;

  static List<Promotion> _noPromotions() => const [];
  static bool _notTraining() => false;
  static const _uuid = Uuid();

  /// Whether a training account is signed on right now. Read when a bill is
  /// opened and when something is logged, never captured -- a trainee signs on
  /// and off all day. See `data/training_mode.dart`.
  final bool Function() _training;

  /// Whether this till is working inside its venue's practice copy.
  ///
  /// Not the same question as [_training], and the difference decides where a
  /// practice sale goes. A trainee is signed on the moment they touch their
  /// PIN; the till is only *in* the practice venue once that venue's token has
  /// arrived. Practice with the broadband down stays on the till, exactly as it
  /// always did. See `data/demo_session.dart`.
  final bool Function() _inDemo;

  Future<String> openOrder({
    int? tableNumber,
    int? roomId,
    String? clerkPin,
  }) async {
    final id = _uuid.v4();
    await _db.into(_db.orders).insert(
          OrdersCompanion.insert(
            id: id,
            tableNumber: Value(tableNumber),
            roomId: Value(roomId),
            clerkPin: Value(clerkPin),
            // A bill opened by a trainee is a practice bill for its whole life.
            training: Value(_training()),
          ),
        );
    return id;
  }

  /// The bill this till had on screen when it last closed, to carry on with.
  ///
  /// An update that restarts the till (admin.vesopa.com Versions, Force) or a
  /// crash leaves the bill being rung up as an open order on no table: this
  /// finds it so the till opens on it again, exactly as it was, instead of on a
  /// blank one with that bill lost in the database. Only this till's own
  /// (not mirrored from another), with something on it, from the last day.
  Future<String?> unfinishedOrder() async {
    final since = DateTime.now().subtract(const Duration(hours: 24));
    final rows = await (_db.select(_db.orders)
          ..where((o) =>
              o.status.equals('open') &
              o.tableNumber.isNull() &
              o.heldBy.isNull() &
              o.createdAt.isBiggerOrEqualValue(since))
          ..orderBy([(o) => OrderingTerm.desc(o.createdAt)])
          ..limit(5))
        .get();
    for (final o in rows) {
      if ((await linesOnce(o.id)).isNotEmpty) return o.id;
    }
    return null;
  }

  /// Make an empty bill match who is signed on.
  ///
  /// Only an empty one: a bill with something on it keeps what it was opened
  /// as, because everything about it -- whether it is ever sent to the server --
  /// follows from that. See the shell, which clears a practice bill rather than
  /// letting a live clerk take money on it.
  Future<void> matchTraining(String orderId, bool training) async {
    final order = await orderOnce(orderId);
    if (order == null || order.training == training) return;
    final lines = await linesOnce(orderId);
    if (lines.isNotEmpty) return;
    await (_db.update(_db.orders)..where((o) => o.id.equals(orderId)))
        .write(OrdersCompanion(training: Value(training)));
  }

  /// A sale paid on the Vesopa Reader hardware (2026-12-17): a TEST payment,
  /// no money taken, so the bill becomes a training sale whatever is on it.
  /// From here it is treated as practice: it leaves the shared bills, prints
  /// TRAINING, is never sent as a sale and stays out of the X and Z.
  Future<void> markTrainingSale(String orderId) async {
    await (_db.update(_db.orders)..where((o) => o.id.equals(orderId)))
        .write(const OrdersCompanion(training: Value(true)));
  }

  /// Throw a practice bill away, lines and all.
  ///
  /// Only ever a practice bill -- a real one is voided, with a reason, through
  /// [voidOrder], and this refuses anything else. Nothing is logged: practice
  /// is not an event anybody reads a report for.
  Future<void> discardPracticeBill(String orderId) async {
    await _db.transaction(() async {
      final order = await orderOnce(orderId);
      if (order == null || !order.training) return;
      await (_db.delete(_db.payments)..where((p) => p.orderId.equals(orderId))).go();
      await (_db.delete(_db.orderLines)..where((l) => l.orderId.equals(orderId))).go();
      await (_db.delete(_db.orders)..where((o) => o.id.equals(orderId))).go();
    });
  }

  /// Practice bills left behind -- a till switched off mid-training -- are
  /// cleared after a day. They were never going anywhere.
  Future<int> sweepPracticeBills({Duration olderThan = const Duration(days: 1)}) async {
    final cutoff = DateTime.now().subtract(olderThan);
    final stale = await (_db.select(_db.orders)
          ..where((o) => o.training.equals(true) & o.createdAt.isSmallerThanValue(cutoff)))
        .get();
    for (final order in stale) {
      await discardPracticeBill(order.id);
    }
    return stale.length;
  }

  /// Ring an item. Tapping the same product again bumps the quantity of the
  /// existing line rather than adding a second one, which is what the receipt
  /// is expected to show ("2x - £2.4").
  ///
  /// [addedBy] is the member of staff signed on at the time. A repeat tap that
  /// merges into an existing line does *not* reassign it: the line belongs to
  /// whoever first put it on the bill, and a colleague adding a second round to
  /// somebody else's line should not take the whole line's authorship with it.
  /// Where that matters — a table two people served — the second round lands on
  /// its own line anyway, because the merge only fires within one visit to the
  /// screen.
  ///
  /// [modifiers] are the answers the operator gave to the questions this
  /// product asks — the mixer with the gin, how the steak is cooked. Each one
  /// goes in as its own order line pointing back at this one, so it prices,
  /// taxes, prints and reports as what it is. A product carrying answers is
  /// never merged into an existing line; see below.
  /// See OrderLines.parentLineId.
  /// [priceLevel] is which of the product's six prices to charge. It is the
  /// till's current level, or the customer's tier where their tier names one —
  /// the caller decides, because only the caller knows whose bill this is. See
  /// `data/price_levels.dart`.
  ///
  /// The price is still snapshotted onto the line: what is charged at the
  /// counter is what the bill says for ever, whatever the room switches to
  /// afterwards.
  /// [consolidate] is the venue's answer to "3 x Carling, or Carling three
  /// times". True is what every till has always done and what most venues
  /// want. False writes a line per tap, which some venues ask for because the
  /// bill then reads as the order was called — and because a line each is a
  /// line each to void, rather than editing a quantity.
  Future<void> addLine(
    String orderId,
    Product product, {
    double qty = 1,
    String? addedBy,
    List<Product> modifiers = const [],
    int priceLevel = minPriceLevel,
    bool consolidate = true,
    String? notes,
    int? unitPriceMinor,
  }) async {
    await _db.transaction(() async {
      final now = _now();

      // A member whose loyalty scheme is a price level is charged at that
      // level while its hours are on, whatever the room is on. Decided here
      // rather than by each caller, so no way of ringing an item can miss it.
      priceLevel = await _schemeLevel(orderId, now) ?? priceLevel;

      // A product with answers on it is never merged into an existing line.
      // Two gins are one line at quantity 2; a gin with coke and a gin with
      // tonic are two different things that happen to share a PLU, and adding
      // the second to the first would quietly change what the first customer
      // ordered.
      //
      // Nor is anything merged when the venue has turned consolidation off.
      // Nor is a line with a note: the note says what THIS line is for (a
      // membership plan, see data/membership.dart), and a second one merged
      // into it would be one note standing for two things.
      // A price the clerk typed is never merged either: two open-priced
      // items at different prices are not one line at quantity 2.
      final line = modifiers.isEmpty &&
              consolidate &&
              notes == null &&
              unitPriceMinor == null
          ? await _mergeableLine(orderId, product.pluId)
          : null;

      if (line != null) {
        await (_db.update(_db.orderLines)..where((l) => l.id.equals(line.id)))
            .write(OrderLinesCompanion(quantity: Value(line.quantity + qty)));
        await recalculate(orderId);
        return;
      }

      final parentId = _uuid.v4();
      await _db.into(_db.orderLines).insert(
            OrderLinesCompanion.insert(
              id: parentId,
              orderId: orderId,
              pluId: product.pluId,
              name: product.name,
              quantity: Value(qty),
              // Snapshot the price: a later back-office edit must not restate
              // takings that have already been rung up — and neither must a
              // later change of price level.
              unitPriceMinor: unitPriceMinor ?? product.priceAt(priceLevel),
              taxPercentage: Value(product.taxPercentage),
              // Who rang it and when. Null on a venue that does not use staff
              // sign-on, and the check view simply shows no header for it.
              addedBy: Value(addedBy),
              addedAt: Value(now),
              notes: Value(notes),
            ),
          );

      for (final choice in modifiers) {
        await _db.into(_db.orderLines).insert(
              OrderLinesCompanion.insert(
                id: _uuid.v4(),
                orderId: orderId,
                pluId: choice.pluId,
                name: choice.name,
                // One per parent unit: two double gins want two dashes of coke,
                // and a kitchen reading "2 Steak / 1 Rare" cannot tell which
                // steak is which.
                quantity: Value(qty),
                // An answer is priced at the same level as the thing it is an
                // answer to. A gin on happy hour with a full-price mixer would
                // be a bill nobody could explain.
                unitPriceMinor: choice.priceAt(priceLevel),
                taxPercentage: Value(choice.taxPercentage),
                parentLineId: Value(parentId),
                addedBy: Value(addedBy),
                addedAt: Value(now),
              ),
            );
      }

      await recalculate(orderId);
    });
  }

  /// Ring an amount keyed on the payment screen against an empty check.
  ///
  /// [as] is the venue's open-price product when it has one, so the money
  /// lands in that product's department at its VAT rate. Without one the line
  /// is "Quick sale" at the standard rate and no PLU, which every report reads
  /// as an item with no department.
  Future<void> addQuickSale(
    String orderId, {
    required int amountMinor,
    String? note,
    Product? as,
    String? addedBy,
  }) async {
    if (as != null) {
      return addLine(
        orderId,
        as,
        addedBy: addedBy,
        consolidate: false,
        notes: note,
        unitPriceMinor: amountMinor,
      );
    }
    await _db.transaction(() async {
      await _db.into(_db.orderLines).insert(
            OrderLinesCompanion.insert(
              id: _uuid.v4(),
              orderId: orderId,
              pluId: 0,
              name: 'Quick sale',
              unitPriceMinor: amountMinor,
              taxPercentage: const Value(20),
              addedBy: Value(addedBy),
              addedAt: Value(_now()),
              notes: Value(note),
            ),
          );
      await recalculate(orderId);
    });
  }

  /// Hang answers off a line that is already on the bill.
  ///
  /// [addLine] asks a product's own questions on the way in, which covers the
  /// gin that always asks for a mixer. This is the other direction: a MIXERS
  /// key on the screen or the bar, pressed against whatever the clerk has
  /// picked — the round has been rung, the customer has changed their mind, and
  /// the question belongs to the line rather than to the product.
  ///
  /// The parent must be a line in its own right. Hanging an answer off an
  /// answer would give the bill a depth nothing that reads it — the check, the
  /// receipt, the kitchen ticket — is built to draw, so a modifier line is
  /// refused here rather than producing one.
  ///
  /// Quantity follows the parent's, exactly as it does in [addLine]: two double
  /// gins want two dashes of coke, and a kitchen reading "2 Steak / 1 Rare"
  /// cannot tell which steak is which.
  Future<bool> addModifiersTo(
    String orderId,
    String lineId,
    List<Product> answers, {
    String? addedBy,
  }) async {
    if (answers.isEmpty) return true;
    return _db.transaction(() async {
      final parent = await (_db.select(_db.orderLines)
            ..where((l) => l.id.equals(lineId) & l.orderId.equals(orderId)))
          .getSingleOrNull();
      if (parent == null || parent.parentLineId != null) return false;

      final now = _now();
      for (final choice in answers) {
        await _db.into(_db.orderLines).insert(
              OrderLinesCompanion.insert(
                id: _uuid.v4(),
                orderId: orderId,
                pluId: choice.pluId,
                name: choice.name,
                quantity: Value(parent.quantity),
                unitPriceMinor: choice.priceMinor,
                taxPercentage: Value(choice.taxPercentage),
                parentLineId: Value(lineId),
                addedBy: Value(addedBy),
                addedAt: Value(now),
              ),
            );
      }
      await recalculate(orderId);
      return true;
    });
  }

  /// The line this product could be added to, or null if it must start a new
  /// one.
  ///
  /// Only ever a line of its own — never a modifier — and never one that
  /// already carries answers, for the reason given in [addLine].
  Future<OrderLine?> _mergeableLine(String orderId, int pluId) async {
    final candidates = await (_db.select(_db.orderLines)
          ..where((l) =>
              l.orderId.equals(orderId) &
              l.pluId.equals(pluId) &
              l.parentLineId.isNull()))
        .get();
    if (candidates.isEmpty) return null;

    final parents = await _linesWithChildren(orderId);
    for (final line in candidates) {
      // A membership plan's fee line is that plan's and nobody else's.
      if (membershipLineIntent(line.notes) != null) continue;
      if (!parents.contains(line.id)) return line;
    }
    return null;
  }

  /// The ids of lines on this order that have modifiers hanging off them.
  Future<Set<String>> _linesWithChildren(String orderId) async {
    final rows = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(orderId) & l.parentLineId.isNotNull()))
        .get();
    final ids = <String>{};
    for (final row in rows) {
      final id = row.parentLineId;
      if (id != null) ids.add(id);
    }
    return ids;
  }

  /// Every line id that must go when [lineIds] go: the lines themselves, plus
  /// the modifiers hanging off them.
  ///
  /// A modifier without its parent is a line reading "Dash Coke £0.50" that
  /// nobody can account for, and — worse — one the kitchen would still be told
  /// about. Anything that removes a line goes through here.
  Future<Set<String>> _withModifiers(String orderId, Set<String> lineIds) async {
    if (lineIds.isEmpty) return lineIds;
    final rows = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(orderId) & l.parentLineId.isNotNull()))
        .get();
    return {
      ...lineIds,
      for (final row in rows)
        if (lineIds.contains(row.parentLineId)) row.id,
    };
  }

  /// Note that the drawer was opened without a sale — the No Sale key.
  ///
  /// Counted rather than valued: the amount is always zero, and the number of
  /// times it happened is the whole point. Beside the void count on the Z
  /// report because they are read together and for the same reason.
  Future<void> logNoSale({
    required String sessionId,
    String? staffName,
    String? note,
  }) => _logEvent(
        kind: 'no_sale',
        sessionId: sessionId,
        staffName: staffName,
        // Why the drawer was opened, where the clerk said. Nullable, and
        // deliberately so: the count is what the Z report reads, and a drawer
        // that would not open because a reason list was unreachable would be a
        // till that stops working over an audit field.
        note: note,
      );

  /// Record money handed back.
  ///
  /// A refund is not a negative sale and is deliberately not stored as one. It
  /// goes on the Z beside the voids and the no-sales, where a manager reads it,
  /// and it does not touch the takings for the period: a bill settled last
  /// Tuesday was taken last Tuesday, and rewriting today's gross to account for
  /// it would make two days both wrong.
  ///
  /// [note] carries what was refunded and why — the receipt it came off where
  /// there is one, or the reason where there is not. It is the whole audit
  /// trail for the one operation on this till that takes money out of the
  /// drawer without a customer standing over it, so it is not optional in
  /// practice even though the column allows null.
  ///
  /// [amountMinor] is positive. The sign belongs to the report, which knows a
  /// refund is money out; storing it negative would mean every reader had to
  /// know that too, and one of them would not.
  ///
  /// [orderId] and [lineNos] tie it to the receipt it came off (EPOS 1.17), so
  /// the same lines cannot be refunded twice. Returns the event id, which is
  /// what the server stores it under, or null in training.
  Future<String?> logRefund({
    required String sessionId,
    required int amountMinor,
    String? note,
    String? reason,
    String? staffName,
    String? orderId,
    List<int> lineNos = const [],
    int cashMinor = 0,
  }) =>
      _logEvent(
        kind: 'refund',
        sessionId: sessionId,
        amountMinor: amountMinor.abs(),
        note: note,
        reason: reason,
        staffName: staffName,
        orderId: orderId,
        lineNos: lineNos,
        cashMinor: cashMinor.abs(),
      );

  /// Money put INTO the drawer that is not a sale: change brought from the
  /// bank, a float top-up, an event's takings counted in (2026-10-26). The
  /// Z adds it to the cash expected, as it takes an expense off.
  Future<void> logPaidIn({
    required String sessionId,
    required int amountMinor,
    required String from,
    String? reason,
    String? staffName,
  }) =>
      _logEvent(
        kind: 'paid_in',
        sessionId: sessionId,
        amountMinor: amountMinor.abs(),
        note: from,
        reason: reason,
        staffName: staffName,
      );

  /// Money paid out of the drawer that is not a refund: the window cleaner,
  /// a taxi for a customer, milk from the shop. Recorded against who it went
  /// to and why, and sent up for the Expenses report.
  Future<void> logExpense({
    required String sessionId,
    required int amountMinor,
    required String paidTo,
    String? reason,
    String? staffName,
  }) =>
      _logEvent(
        kind: 'expense',
        sessionId: sessionId,
        amountMinor: amountMinor.abs(),
        note: paidTo,
        reason: reason,
        staffName: staffName,
      );

  /// Stock thrown away, spilled or sent back, rung at the counter.
  ///
  /// The till keeps no stock count of its own, so nothing local moves: the
  /// event goes up and the back office takes the units off the shelf and
  /// costs them. [amountMinor] is zero -- the value is the server's to work
  /// out from the cost it holds, not the till's to guess from a price.
  Future<void> logWastage({
    required String sessionId,
    required int pluId,
    required String productName,
    required double quantity,
    String? reason,
    String? staffName,
  }) =>
      _logEvent(
        kind: 'wastage',
        sessionId: sessionId,
        note: productName,
        reason: reason,
        staffName: staffName,
        pluId: pluId,
        quantity: quantity,
      );

  /// Record something that is not a sale but belongs on the Z report.
  ///
  /// Kept locally and never deleted by the sync, unlike the outbox entry beside
  /// it — see TillEvents for why that mattered.
  ///
  /// SENT UP AS WELL, since 1.8.0.0. Every one of these is queued to the
  /// outbox and posted to the back office, which until now never heard of a
  /// refund, a no-sale or an expense and so could not report on them. The
  /// local row is the Z report's; the outbox entry is the server's; the id is
  /// shared, so a retry cannot land twice.
  Future<String?> _logEvent({
    required String kind,
    required String sessionId,
    int amountMinor = 0,
    String? note,
    String? reason,
    String? staffName,
    int? pluId,
    double? quantity,
    String? orderId,
    List<int> lineNos = const [],
    int cashMinor = 0,
  }) async {
    // Practice is not counted: a trainee's voids, no-sales and refunds do not
    // belong on the Z a manager reconciles the drawer against.
    if (_training()) return null;
    final id = _uuid.v4();
    final at = DateTime.now();
    await _db.transaction(() async {
      await _db.into(_db.tillEvents).insert(
            TillEventsCompanion.insert(
              id: id,
              sessionId: sessionId,
              kind: kind,
              amountMinor: Value(amountMinor),
              note: Value(note),
              reason: Value(reason),
              staffName: Value(staffName),
              pluId: Value(pluId),
              quantity: Value(quantity),
              at: Value(at),
              cashMinor: Value(cashMinor),
            ),
          );
      // A void is already on its way to /till/voids with the items and the
      // reason; this row is only the Z report's copy. Queuing it as well sent
      // the server a kind it refused, and the till sat on "Syncing" for ever.
      if (kind == 'void') return;
      await _db.into(_db.outboxEntries).insert(
            OutboxEntriesCompanion.insert(
              id: _uuid.v4(),
              // A wastage has its own endpoint: it is a stock document on the
              // server, not a line on a report.
              entity: kind == 'wastage' ? 'wastage' : 'event',
              entityId: id,
              payload: jsonEncode({
                'id': id,
                'kind': kind,
                'amount_minor': amountMinor,
                'note': note,
                'reason': reason,
                'staff_name': staffName,
                'session_id': sessionId,
                'plu_id': pluId,
                'quantity': quantity,
                'order_id': ?orderId,
                if (lineNos.isNotEmpty) 'line_nos': lineNos,
                if (cashMinor != 0) 'cash_minor': cashMinor,
                'at': at.toIso8601String(),
              }),
            ),
          );
    });
    return id;
  }

  /// Void selected lines off an open check, leaving the rest of the sale alone.
  ///
  /// This is the everyday correction — a mis-rung item — as distinct from
  /// [voidOrder], which cancels the whole check. It is audited just as tightly:
  /// a clerk who can quietly remove one £40 line from a bill is a clerk who can
  /// pocket £40, so the reason, the amount and *which items* are logged.
  ///
  /// Returns the value removed, in pence.
  Future<int> voidLines(
    String orderId, {
    required Set<String> lineIds,
    required String reason,
  }) async {
    if (lineIds.isEmpty) return 0;

    return _db.transaction(() async {
      final order =
          await (_db.select(_db.orders)..where((o) => o.id.equals(orderId)))
              .getSingle();
      // A practice bill's lines just go: nothing is logged or sent, because a
      // void on a bill that was never a sale is not a void anybody audits.
      if (order.training) {
        final practice = await _withModifiers(orderId, lineIds);
        var removed = 0;
        for (final line in await (_db.select(_db.orderLines)
              ..where((l) => l.orderId.equals(orderId) & l.id.isIn(practice)))
            .get()) {
          removed += (line.unitPriceMinor * line.quantity).round() - line.lineDiscountMinor;
        }
        await (_db.delete(_db.orderLines)..where((l) => l.id.isIn(practice))).go();
        await recalculate(orderId);
        return removed;
      }
      // A modifier cannot survive the item it modifies: "Dash Coke" left on a
      // bill whose gin was voided is a line nobody can account for, and one the
      // kitchen would still be told about. Valued with the rest, so the void
      // log shows what the bill actually lost.
      final doomed = await _withModifiers(orderId, lineIds);
      final lines = await (_db.select(_db.orderLines)
            ..where((l) => l.orderId.equals(orderId) & l.id.isIn(doomed)))
          .get();
      if (lines.isEmpty) return 0;

      // Value the lines *before* deleting them — afterwards the figure is gone,
      // which is the same reason voidOrder logs first and clears second.
      var amount = 0;
      for (final line in lines) {
        amount += (line.unitPriceMinor * line.quantity).round() -
            line.lineDiscountMinor;
      }

      // A short human summary, so the void log reads "2x Flat White" rather
      // than a bare amount a manager cannot investigate.
      final summary = lines
          .map((l) => '${_qtyLabel(l.quantity)}x ${l.name}')
          .join(', ');

      await _db.into(_db.outboxEntries).insert(
            OutboxEntriesCompanion.insert(
              id: _uuid.v4(),
              entity: 'void',
              entityId: orderId,
              payload: jsonEncode({
                'id': _uuid.v4(),
                'order_id': orderId,
                'clerk_pin': order.clerkPin,
                'reason': reason,
                'items': summary.length > 500
                    ? '${summary.substring(0, 497)}...'
                    : summary,
                'scope': 'item',
                'amount_minor': amount,
                'voided_at': DateTime.now().toIso8601String(),
              }),
            ),
          );

      // Counted on the Z report. The outbox row beside this one is deleted the
      // moment the server takes it, so it cannot be the thing a manager's
      // end-of-day void figure is read from.
      await _logEvent(
        kind: 'void',
        sessionId: order.sessionId ?? '',
        amountMinor: amount,
        note: '$reason — $summary',
        staffName: order.staffName,
      );

      await (_db.delete(_db.orderLines)..where((l) => l.id.isIn(doomed))).go();
      await recalculate(orderId);
      return amount;
    });
  }

  static String _qtyLabel(double q) =>
      q % 1 == 0 ? q.toStringAsFixed(0) : q.toStringAsFixed(2);

  /// Clear the sale without taking money. Nothing is queued for the server:
  /// a voided order was never a sale.
  ///
  /// A [reason] is required and logged to the server via the outbox, so a void
  /// is always explainable after the fact — otherwise it is a way to make
  /// takings vanish without a trace.
  Future<void> voidOrder(String orderId, {required String reason}) async {
    await _db.transaction(() async {
      final order =
          await (_db.select(_db.orders)..where((o) => o.id.equals(orderId)))
              .getSingle();

      // Queue the audit record first, with the amount that was on the bill —
      // after we zero it, that figure is gone. Only a bill that had something
      // on it is worth logging -- and never a practice bill.
      if (order.totalMinor > 0 && !order.training) {
        // What was on it, so Voids & Cancels in the back office says what a
        // cancelled check held rather than "—" (2026-10-14).
        final summary = (await (_db.select(_db.orderLines)
                  ..where((l) => l.orderId.equals(orderId)))
                .get())
            .map((l) => '${_qtyLabel(l.quantity)}x ${l.name}')
            .join(', ');
        await _db.into(_db.outboxEntries).insert(
              OutboxEntriesCompanion.insert(
                id: _uuid.v4(),
                entity: 'void',
                entityId: orderId,
                payload: jsonEncode({
                  'id': _uuid.v4(),
                  'order_id': orderId,
                  'clerk_pin': order.clerkPin,
                  'reason': reason,
                  if (summary.isNotEmpty)
                    'items': summary.length > 500
                        ? '${summary.substring(0, 497)}...'
                        : summary,
                  'scope': 'sale',
                  'amount_minor': order.totalMinor,
                  'voided_at': DateTime.now().toIso8601String(),
                }),
              ),
            );

        // And durably, for the Z report — the outbox entry above does not
        // survive its own delivery.
        await _logEvent(
          kind: 'void',
          sessionId: order.sessionId ?? '',
          amountMinor: order.totalMinor,
          note: tr('{0} — whole bill', [reason]),
          staffName: order.staffName,
        );
      }

      await (_db.delete(_db.orderLines)..where((l) => l.orderId.equals(orderId)))
          .go();
      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId))).write(
        const OrdersCompanion(
          status: Value('void'),
          subtotalMinor: Value(0),
          manualDiscountMinor: Value(0),
          discountMinor: Value(0),
          taxMinor: Value(0),
          totalMinor: Value(0),
        ),
      );
    });
  }

  /// The deals defined in the back office, with the products that qualify.
  Future<MixMatchEngine> mixMatch() async {
    final deals = await (_db.select(_db.mixMatchDeals)
          ..where((d) => d.active.equals(true)))
        .get();
    if (deals.isEmpty) return const MixMatchEngine([], {});

    final links = await _db.select(_db.mixMatchProducts).get();
    final membership = <int, Set<int>>{};
    for (final link in links) {
      membership.putIfAbsent(link.dealId, () => {}).add(link.pluId);
    }
    return MixMatchEngine(deals, membership);
  }

  /// What the deals are saving on this bill, for the basket to show.
  Future<MixMatchResult> dealsOn(String orderId) async {
    final lines = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(orderId)))
        .get();
    return _dealsFor(lines, await placesOf(lines.map((l) => l.pluId)));
  }

  /// The deals on [lines], leaving out every product a line offer has already
  /// discounted. Without that a bottle in the happy hour's department AND in a
  /// "3 for £10" deal was discounted twice, and the two reductions together
  /// could take the bill below what the venue meant to charge.
  Future<MixMatchResult> _dealsFor(
    List<OrderLine> lines,
    Map<int, ProductPlace> places,
  ) async {
    final engine = await mixMatch();
    if (engine.deals.isEmpty) return MixMatchResult.none;
    final promoted = PricingEngine(
      promotions: promotionsAvailable(),
      now: _now(),
    ).promotedPlus(pricedLines(lines, places));
    return engine.apply(lines, excludePlus: promoted);
  }

  /// Which department and group each of these PLUs is in.
  ///
  /// A promotion can name a department ("Happy hour drinks": 20% off Drinks)
  /// or a group. The order lines do not hold either, so every pricing of a
  /// bill looks them up here; without them `Promotion.covers` never matched
  /// and the button's "20% OFF" badge sat over a bill charged in full.
  Future<Map<int, ProductPlace>> placesOf(Iterable<int> plus) async {
    final wanted = plus.toSet();
    if (wanted.isEmpty) return const {};
    final rows = await (_db.select(_db.products)
          ..where((p) => p.pluId.isIn(wanted)))
        .get();
    return {
      for (final p in rows)
        p.pluId: (department: p.departmentName, group: p.groupName),
    };
  }

  /// The order's lines in the pricing engine's shape. The one place this is
  /// done, for the stored total, the sale screen, the payment screen and the
  /// sale sent to the back office, so all four see the same offers.
  static List<PricedLine> pricedLines(
    List<OrderLine> lines,
    Map<int, ProductPlace> places,
  ) =>
      [
        for (final l in lines)
          PricedLine(
            id: l.id,
            pluid: l.pluId,
            name: l.name,
            quantity: l.quantity,
            unitPriceMinor: l.unitPriceMinor,
            taxPercentage: l.taxPercentage,
            department: places[l.pluId]?.department,
            group: places[l.pluId]?.group,
            note: l.notes,
            addedBy: l.addedBy,
            addedAt: l.addedAt,
            parentLineId: l.parentLineId,
            lineDiscountMinor: l.lineDiscountMinor,
          ),
      ];

  /// A discount keyed in by the clerk. Recorded separately from the automatic
  /// deal savings so the two never compound.
  Future<void> applyDiscount(String orderId, int discountMinor) async {
    await _db.transaction(() async {
      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId)))
          .write(OrdersCompanion(manualDiscountMinor: Value(discountMinor)));
      await recalculate(orderId);
    });
  }

  /// The service charge chosen at the Pay screen, in tenths of a percent as
  /// TenderSettings has it (0 for none), stored on the bill so its total
  /// includes it (1.16.66).
  ///
  /// Before this the charge lived on the Pay screen alone: the bill closed on
  /// the payment that reached the total without it, and the payments after
  /// that were lost (bug hunt 2026-12-10, id 13).
  Future<void> setGratuity(String orderId, int bp) async {
    await _db.transaction(() async {
      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId)))
          .write(OrdersCompanion(gratuityBp: Value(bp < 0 ? 0 : bp)));
      await recalculate(orderId);
    });
  }

  /// What the Pay screen changed, stored on the bill before any tender is
  /// written (bug hunt 2026-12-10, ids 12 and 13). [manualDiscountMinor] null
  /// leaves the bill's discount as it is. Only writes when something differs,
  /// so a bill with nothing changed is not recalculated under the payment.
  Future<void> storePayScreen(
    String orderId, {
    int? manualDiscountMinor,
    required int gratuityBp,
  }) async {
    await _db.transaction(() async {
      final order = await orderOnce(orderId);
      if (order == null || !const ['open', 'parked'].contains(order.status)) return;
      final bp = gratuityBp < 0 ? 0 : gratuityBp;
      final discount = manualDiscountMinor ?? order.manualDiscountMinor;
      if (order.gratuityBp == bp && order.manualDiscountMinor == discount) return;
      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId))).write(
        OrdersCompanion(
          gratuityBp: Value(bp),
          manualDiscountMinor: Value(discount),
        ),
      );
      await recalculate(orderId);
    });
  }

  Future<void> setCovers(String orderId, int covers) =>
      (_db.update(_db.orders)..where((o) => o.id.equals(orderId)))
          .write(OrdersCompanion(covers: Value(covers)));

  Future<void> setNotes(String orderId, String notes) =>
      (_db.update(_db.orders)..where((o) => o.id.equals(orderId)))
          .write(OrdersCompanion(notes: Value(notes)));

  /// Attach a customer to the sale, carrying their standing discount so it
  /// applies to the total automatically.
  ///
  /// [membershipExpiry] is REQUIRED, and it is required rather than optional on
  /// purpose. The venue reported that an expired card still worked at the till,
  /// and the reason was that the expiry check lived in one of the four places a
  /// customer can reach a bill from. A parameter with a default would have let
  /// the fifth door be written without anybody thinking about it; one that has
  /// to be filled in makes the question unavoidable, and the compiler asks it.
  ///
  /// Pass null for a customer with no membership at all — a points customer,
  /// who never expires.
  ///
  /// Throws [MembershipExpired] rather than attaching. This is a backstop and
  /// not the user interface: `ui/membership_gate.dart` is what a clerk actually
  /// meets, and it offers to renew. Reaching this exception means a caller
  /// skipped it.
  ///
  /// [scheme] is the member's loyalty scheme, copied onto the bill: its
  /// discount follows its departments, days and hours, and a price-level
  /// scheme moves what is already on the bill to that level. [revertLevel] is
  /// the till's own level, which lines go back to when a price-level member is
  /// replaced by somebody who is not one.
  Future<void> attachCustomer(
    String orderId, {
    required String? id,
    required String name,
    required DateTime? membershipExpiry,
    String discountType = 'none',
    int discountValue = 0,
    String? phone,
    String? email,
    String? cardNumber,
    int? pointsBalance,
    LoyaltyScheme? scheme,
    String? memberNumber,
    int revertLevel = minPriceLevel,
  }) async {
    if (membershipExpiry != null) {
      final now = _now();
      // The expiry day itself counts: a card that says 31 March works all of
      // the 31st. Compared as calendar days so British summer time cannot
      // expire somebody the evening before.
      if (membershipExpiry.isBefore(DateTime(now.year, now.month, now.day))) {
        throw MembershipExpired(name, membershipExpiry);
      }
    }
    await _db.transaction(() async {
      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId))).write(
        OrdersCompanion(
          customerId: Value(id),
          customerName: Value(name),
          customerDiscountType: Value(discountType),
          customerDiscountValue: Value(discountValue),
          // Copied down with the name, because the till has nowhere to look
          // them up again — see Orders.customerPhone.
          customerPhone: Value(phone),
          customerEmail: Value(email),
          customerCardNumber: Value(cardNumber),
          // For the screen facing the customer, which has no network of its
          // own and reads only what this till writes to a file.
          customerPoints: Value(pointsBalance),
          customerScheme: Value(scheme?.encode()),
          customerMemberNo: Value(memberNumber),
        ),
      );
      await _repriceForScheme(orderId, revertLevel);
      await recalculate(orderId);
    });
  }

  /// The price level the bill's scheme charges at [now], or null for the
  /// till's own.
  Future<int?> _schemeLevel(String orderId, DateTime now) async {
    final order = await (_db.select(_db.orders)
          ..where((o) => o.id.equals(orderId)))
        .getSingleOrNull();
    final scheme = LoyaltyScheme.decode(order?.customerScheme);
    if (scheme == null || !scheme.setsPriceLevel || !scheme.activeAt(now)) {
      return null;
    }
    return clampPriceLevel(scheme.priceLevel);
  }

  /// Move the lines already on a bill to the level its scheme charges, or back
  /// to [revertLevel] when it has none.
  ///
  /// Only a line still at one of its product's list prices moves. A price the
  /// clerk typed in, an open-priced item, a line whose product has gone from
  /// the catalogue: all stay exactly as they were rung.
  Future<void> _repriceForScheme(String orderId, int revertLevel) async {
    final target =
        await _schemeLevel(orderId, DateTime.now()) ?? clampPriceLevel(revertLevel);
    final lines = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(orderId)))
        .get();
    if (lines.isEmpty) return;
    final plus = {for (final l in lines) l.pluId};
    final products = {
      for (final p in await (_db.select(_db.products)
            ..where((p) => p.pluId.isIn(plus)))
          .get())
        p.pluId: p,
    };
    for (final l in lines) {
      final product = products[l.pluId];
      if (product == null) continue;
      final listed = {for (final level in priceLevels) product.priceAt(level)};
      if (!listed.contains(l.unitPriceMinor)) continue;
      final wanted = product.priceAt(target);
      if (wanted == l.unitPriceMinor) continue;
      await (_db.update(_db.orderLines)..where((x) => x.id.equals(l.id)))
          .write(OrderLinesCompanion(unitPriceMinor: Value(wanted)));
    }
  }

  /// Remove the attached customer and their discount. [revertLevel] is the
  /// till's own price level, for a bill a price-level member was on.
  Future<void> clearCustomer(String orderId,
      {int revertLevel = minPriceLevel}) async {
    await _db.transaction(() async {
      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId))).write(
        const OrdersCompanion(
          customerId: Value(null),
          customerName: Value(null),
          customerDiscountType: Value('none'),
          customerDiscountValue: Value(0),
          // Every column attachCustomer writes, or taking a customer off a bill
          // leaves their phone number and email address on it.
          customerPhone: Value(null),
          customerEmail: Value(null),
          customerCardNumber: Value(null),
          // Every column attachCustomer writes. A balance left behind would
          // greet the next customer by the last one's points.
          customerPoints: Value(null),
          customerScheme: Value(null),
          customerMemberNo: Value(null),
        ),
      );
      await _repriceForScheme(orderId, revertLevel);
      await recalculate(orderId);
    });
  }

  /// Move a bill onto a table. [roomId] is which room that table is in — see
  /// Orders.roomId, without which two rooms' Table 1 share one bill.
  Future<void> setTable(String orderId, int tableNumber, {int? roomId}) =>
      (_db.update(_db.orders)..where((o) => o.id.equals(orderId)))
          .write(OrdersCompanion(
            tableNumber: Value(tableNumber),
            roomId: Value(roomId),
          ));

  Future<void> removeLine(String orderId, String lineId) async {
    await _db.transaction(() async {
      final doomed = await _withModifiers(orderId, {lineId});
      await (_db.delete(_db.orderLines)..where((l) => l.id.isIn(doomed))).go();
      await recalculate(orderId);
    });
  }

  /// Set an exact quantity on a line. Zero removes it, so the clerk can clear a
  /// line by keying 0 rather than hunting for a delete.
  Future<void> setLineQuantity(
    String orderId,
    String lineId,
    double quantity,
  ) async {
    // The same rule as Void: a part-paid bill cannot come down below what has
    // been paid. See [paidBeyond].
    final paid = await amountPaid(orderId);
    if (paid > 0) {
      final order = await orderOnce(orderId);
      final family = await _withModifiers(orderId, {lineId});
      final lines = await (_db.select(_db.orderLines)
            ..where((l) => l.orderId.equals(orderId) & l.id.isIn(family)))
          .get();
      var drop = 0.0;
      for (final line in lines) {
        final down = line.quantity - (quantity < 0 ? 0 : quantity);
        if (down > 0) drop += line.unitPriceMinor * down;
      }
      if (order != null && order.totalMinor - drop.round() < paid) return;
    }
    await _db.transaction(() async {
      if (quantity <= 0) {
        final doomed = await _withModifiers(orderId, {lineId});
        await (_db.delete(_db.orderLines)..where((l) => l.id.isIn(doomed))).go();
      } else {
        // The parent and everything hanging off it. A modifier is one per unit
        // of what it modifies, so three steaks are three "rare" — a kitchen
        // reading "3 Steak / 1 Rare" cannot tell which steak is which.
        final family = await _withModifiers(orderId, {lineId});
        await (_db.update(_db.orderLines)..where((l) => l.id.isIn(family)))
            .write(OrderLinesCompanion(quantity: Value(quantity)));
      }
      await recalculate(orderId);
    });
  }

  /// Nudge a line up or down by one. Removing the last one clears the line.
  Future<void> stepLineQuantity(
    String orderId,
    String lineId,
    double delta,
  ) async {
    final line =
        await (_db.select(_db.orderLines)..where((l) => l.id.equals(lineId)))
            .getSingle();
    await setLineQuantity(orderId, lineId, line.quantity + delta);
  }

  Future<void> setLineNote(String lineId, String? note) =>
      (_db.update(_db.orderLines)..where((l) => l.id.equals(lineId)))
          .write(OrderLinesCompanion(notes: Value(note)));

  /// Charge a different price for one line.
  ///
  /// A price override, not a discount, and the difference is what the reports
  /// say afterwards. A discount records "this cost £4.00 and £1.00 came off";
  /// an override records "this cost £3.00". A venue price-matching a
  /// competitor, or honouring a shelf label that is wrong, means the second —
  /// and putting it through as a discount would show up in the discount
  /// column all week and be queried.
  ///
  /// Guarded by TillPermission.setPrice at the call site, because this is
  /// somebody deciding what the till charges.
  ///
  /// Refuses a negative price. Zero is allowed and is a real thing — a comped
  /// item goes on the bill at nothing so the kitchen still makes it and the
  /// stock still moves — but a line that pays the customer is never what was
  /// meant, and the arithmetic below it would balance perfectly all the way to
  /// the drawer being short.
  Future<void> setLinePrice(String orderId, String lineId, int minor) async {
    if (minor < 0) return;
    await _db.transaction(() async {
      await (_db.update(_db.orderLines)..where((l) => l.id.equals(lineId)))
          .write(OrderLinesCompanion(unitPriceMinor: Value(minor)));
      await recalculate(orderId);
    });
  }

  Future<void> setLineDiscount(String orderId, String lineId, int minor) async {
    await _db.transaction(() async {
      await (_db.update(_db.orderLines)..where((l) => l.id.equals(lineId)))
          .write(OrderLinesCompanion(lineDiscountMinor: Value(minor)));
      await recalculate(orderId);
    });
  }

  /// What the attached customer's standing discount comes to on [grossMinor].
  ///
  /// Public and static because three places need the same answer — the stored
  /// totals, the sale screen's receipt, and the payment screen's tender maths.
  /// When they each worked it out for themselves, two of them worked it out as
  /// zero and the customer was charged the undiscounted bill.
  ///
  /// A customer's own discount, set on them in the back office, wins. Without
  /// one, their loyalty scheme's applies: on the departments it names, on the
  /// days and hours it names, once they hold the points it asks for.
  /// [departments] says which department each PLU on [lines] is in.
  static int customerDiscountOn(
    Order order,
    List<OrderLine> lines, {
    Map<int, String?> departments = const {},
    DateTime? now,
  }) {
    final grossMinor = lines.fold<int>(
      0,
      (sum, l) => sum + (l.unitPriceMinor * l.quantity).round(),
    );
    switch (order.customerDiscountType) {
      case 'percent':
        return (grossMinor * order.customerDiscountValue / 100).round();
      case 'amount':
        return order.customerDiscountValue;
    }
    final scheme = LoyaltyScheme.decode(order.customerScheme);
    if (scheme == null) return 0;
    return scheme.discountOn(
      [
        for (final l in lines)
          (pluId: l.pluId, grossMinor: (l.unitPriceMinor * l.quantity).round()),
      ],
      departments: departments,
      now: now ?? DateTime.now(),
      points: order.customerPoints,
    );
  }

  /// Which department each of these PLUs is in, for a scheme's discount.
  Future<Map<int, String?>> departmentsOf(Iterable<int> plus) async {
    final wanted = plus.toSet();
    if (wanted.isEmpty) return const {};
    final rows = await (_db.select(_db.products)
          ..where((p) => p.pluId.isIn(wanted)))
        .get();
    return {for (final p in rows) p.pluId: p.departmentName};
  }

  /// Recompute the stored totals from the lines. Totals are derived once and
  /// stored, so a reprint or an end-of-day report never disagrees with what the
  /// customer was actually charged. Public because splitting and merging bills
  /// move lines between orders and must restate both.
  /// Work out what this bill comes to, and store it.
  ///
  /// ONE ENGINE, AND IT IS NOT THIS FUNCTION.
  ///
  /// This used to do its own arithmetic: gross, minus the clerk's manual
  /// discount, minus mix & match, minus per-line discounts, minus the
  /// customer's standing rate. It never applied PROMOTIONS, because those live
  /// in a cache the data layer could not see — and `PricingEngine`, which the
  /// check panel and the payment screen use, applied promotions and had never
  /// heard of deals or per-line discounts.
  ///
  /// So the two answered different numbers for the same bill, and both were
  /// wrong. The venue filmed it: a check panel reading TOTAL £31.77 beside a
  /// Pay key reading £30.80, on a basket where a 10% offer took £3.53 and
  /// "2 Cocktails for £16" took £4.50. The panel had the promotion and not the
  /// deal; the stored total had the deal and not the promotion.
  ///
  /// Now there is one engine and this asks it. What is stored here is what the
  /// customer is charged at the payment screen, what the Pay key says, what the
  /// open-bills strip says and what the reports read.
  Future<void> recalculate(String orderId) async {
    final lines = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(orderId)))
        .get();
    final order =
        await (_db.select(_db.orders)..where((o) => o.id.equals(orderId)))
            .getSingle();

    final totals = await _price(order, lines);

    await (_db.update(_db.orders)..where((o) => o.id.equals(orderId))).write(
      OrdersCompanion(
        subtotalMinor: Value(totals.grossMinor),
        // Everything taken off, which is what every reader of this column
        // means by it: the gap between the shelf price and what is owed for
        // the goods. The service charge is in the total but is not a
        // negative discount.
        discountMinor: Value(
          totals.grossMinor - (totals.totalMinor - totals.gratuityMinor),
        ),
        taxMinor: Value(totals.taxMinor),
        totalMinor: Value(totals.totalMinor),
      ),
    );
  }

  /// The engine's answer for [order], with deals, offers and the customer's
  /// discount -- the stored total and the sale sent to the back office both
  /// come from here.
  Future<BasketTotals> _price(Order order, List<OrderLine> lines) async {
    final places = await placesOf(lines.map((l) => l.pluId));
    final now = _now();

    // Mix & match deals from the back office, worked out on the whole basket
    // before anything is priced: a deal reprices the items themselves.
    final dealSaving = (await _dealsFor(lines, places)).totalSavingMinor;

    return PricingEngine(promotions: promotionsAvailable(), now: now).price(
      pricedLines(lines, places),
      dealMinor: dealSaving,
      manualDiscountMinor: order.manualDiscountMinor,
      customerDiscountMinor: customerDiscountOn(
        order,
        lines,
        departments: order.customerScheme == null
            ? const {}
            : {for (final e in places.entries) e.key: e.value.department},
        now: now,
      ),
      // The Pay screen's service charge, stored on the bill (1.16.66).
      gratuityBp: order.gratuityBp,
      gratuityApplies: order.gratuityBp > 0,
    );
  }

  /// Total taken against an order so far, across all tenders.
  Future<int> amountPaid(String orderId) async {
    final rows = await (_db.select(_db.payments)
          ..where((p) => p.orderId.equals(orderId)))
        .get();
    return rows.fold<int>(0, (sum, p) => sum + p.amountMinor);
  }

  /// What has been paid on this bill, when taking [lineIds] off it would leave
  /// the bill worth less than that. 0 when they can come off.
  ///
  /// A part-paid bill stays open, and voiding its items used to leave the
  /// payments behind on a bill with nothing to show for them. The next
  /// customer's items went onto that bill, which then said it was already paid:
  /// Pontardawe RFC, 2026-11-06, £15.00 of breakfast against £25.79 of somebody
  /// else's card payments, "change" £10.79.
  Future<int> paidBeyond(String orderId, Set<String> lineIds) async {
    final paid = await amountPaid(orderId);
    if (paid == 0) return 0;
    final order = await orderOnce(orderId);
    if (order == null) return 0;
    final doomed = await _withModifiers(orderId, lineIds);
    final lines = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(orderId) & l.id.isIn(doomed)))
        .get();
    var going = 0;
    for (final line in lines) {
      going += (line.unitPriceMinor * line.quantity).round() - line.lineDiscountMinor;
    }
    return order.totalMinor - going < paid ? paid : 0;
  }

  /// Clear a bill with nothing left on it and no money against it, so the
  /// table it was on is free again. True when it went.
  Future<bool> clearIfEmpty(String orderId) async {
    if ((await linesOnce(orderId)).isNotEmpty) return false;
    if (await amountPaid(orderId) > 0) return false;
    await voidOrder(orderId, reason: tr('Empty'));
    return true;
  }

  /// Close a bill that owes nothing, with no new payment: a bill worth £0.00,
  /// or one whose payments already cover it. True when it closed.
  Future<bool> closeIfPaid(
    String orderId, {
    String? sessionId,
    int? staffId,
    String? staffName,
  }) async {
    return _db.transaction(() async {
      final order = await orderOnce(orderId);
      if (order == null || !const ['open', 'parked'].contains(order.status)) return false;
      if (await amountPaid(orderId) < order.totalMinor) return false;
      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId))).write(
        OrdersCompanion(
          status: const Value('closed'),
          closedAt: Value(DateTime.now()),
          sessionId: Value(sessionId),
          staffId: Value(staffId),
          staffName: Value(staffName),
        ),
      );
      if (order.training && !_inDemo()) return true;
      await _enqueue(orderId);
      return true;
    });
  }

  /// The tenders taken against an order — for printing the receipt.
  Future<List<Payment>> paymentsFor(String orderId) =>
      (_db.select(_db.payments)..where((p) => p.orderId.equals(orderId))).get();

  /// Record a tender. The sale only closes — and is only queued for the server
  /// — once it is fully paid, so a split payment does not book a half-paid
  /// order as complete.
  ///
  /// [sessionId] is the trading period the takings fall into; it is stamped at
  /// settlement rather than at open, so a bill parked across a Z report counts
  /// in the session where it was actually paid.
  ///
  /// [staffId] and [staffName] are the member of staff who took the money, for
  /// the same reason and stamped at the same moment.
  /// [reference] is the acquirer's own id for a card payment — Dojo's
  /// `paymentIntentId`. It is what makes a refund, a webhook and a chargeback
  /// enquiry all able to find this sale, so a card tender that arrives without
  /// one is worth noticing rather than quietly accepting.
  Future<void> settle(
    String orderId,
    String method,
    int amountMinor, {
    String? sessionId,
    String? cashBreakdown,
    int? staffId,
    String? staffName,
    String? reference,
    int gratuityMinor = 0,
    String? entryMode,
    int cashbackMinor = 0,
    Iterable<String> lineIds = const [],
  }) async {
    await settleAll(
      orderId,
      [
        TenderRecord(
          method: method,
          amountMinor: amountMinor,
          cashBreakdown: cashBreakdown,
          reference: reference,
          gratuityMinor: gratuityMinor,
          entryMode: entryMode,
          cashbackMinor: cashbackMinor,
          lineIds: lineIds,
        ),
      ],
      sessionId: sessionId,
      staffId: staffId,
      staffName: staffName,
    );
  }

  /// Record every tender of a payment together, then close and queue the sale
  /// ONCE, when they cover it (1.16.66).
  ///
  /// The Pay screen used to call [settle] once per tender, and each call that
  /// found the bill covered closed it and queued the sale again. With a service
  /// charge that the stored total left out, the bill closed on the second of
  /// three payments, the third queued a second copy, and the server refused
  /// that copy as a duplicate: the third payment never reached the back office
  /// (bug hunt 2026-12-10, id 13). Now the tenders go in first, in one
  /// transaction, and a bill that is already closed is never closed or queued
  /// again. True when this closed the bill.
  Future<bool> settleAll(
    String orderId,
    List<TenderRecord> tenders, {
    String? sessionId,
    int? staffId,
    String? staffName,
  }) {
    return _db.transaction(() async {
      for (final t in tenders) {
        await _db.into(_db.payments).insert(
              PaymentsCompanion.insert(
                id: _uuid.v4(),
                orderId: orderId,
                method: t.method,
                amountMinor: t.amountMinor,
                // Which notes were handed over, when the clerk counted them in
                // on the cash keys. Null for everything else.
                cashBreakdown: Value(t.cashBreakdown),
                // The acquirer's id for this payment, and how the card was
                // taken. Null for cash, which has neither.
                reference: Value(t.reference),
                gratuityMinor: Value(t.gratuityMinor),
                entryMode: Value(t.entryMode),
                cashbackMinor: Value(t.cashbackMinor),
                // The items this share of a split paid for, so the split screen
                // leaves them out when the bill is opened again.
                lineIds: Value(encodeLineIds(t.lineIds)),
              ),
            );
      }

      final order =
          await (_db.select(_db.orders)..where((o) => o.id.equals(orderId)))
              .getSingle();
      // Already closed (or voided): the sale has been queued once and is not
      // queued again. A second copy is refused by the server as a duplicate,
      // and whatever it carried that the first did not is lost with it.
      if (!const ['open', 'parked'].contains(order.status)) return false;
      final paid = await amountPaid(orderId);
      if (paid < order.totalMinor) return false;

      await (_db.update(_db.orders)..where((o) => o.id.equals(orderId))).write(
        OrdersCompanion(
          status: const Value('closed'),
          closedAt: Value(DateTime.now()),
          sessionId: Value(sessionId),
          staffId: Value(staffId),
          staffName: Value(staffName),
        ),
      );

      // A practice sale goes to the PRACTICE venue, or nowhere.
      //
      // Queued when this till is in one: the token the outbox sends is that
      // venue's, so the sale lands on its X and Z and in its reports, where a
      // trainee can be shown what they did and a manager can check they can do
      // it. That is the whole point of a practice venue over throwing the sale
      // away, which is what happened before.
      //
      // Not queued when it is not -- practice with no network, or a server too
      // old to have practice venues. It stays on the till, the X and Z leave it
      // out (see SessionRepository), and it is in no figure anywhere. The live
      // venue never sees it either way, because the server throws away a
      // practice sale that reaches it (src/training.js).
      if (order.training && !_inDemo()) return true;

      await _enqueue(orderId);
      return true;
    });
  }

  /// Queue the finished sale for the server. Written in the caller's
  /// transaction: if this fails, the settlement rolls back with it, so a sale
  /// can never be committed locally yet lost to sync.
  Future<void> _enqueue(String orderId) async {
    final order = await (_db.select(_db.orders)..where((o) => o.id.equals(orderId)))
        .getSingle();
    final lines = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(orderId)))
        .get();
    final payments = await (_db.select(_db.payments)
          ..where((pay) => pay.orderId.equals(orderId)))
        .get();

    // What each line's offer took off, so the back office's Promotions chart,
    // its discount report and a reprinted receipt can say which offer fired.
    // The till never sent these, so the chart was always empty.
    final priced = await _price(order, lines);
    final offers = {
      for (final l in priced.lines) l.id: l,
    };

    final payload = jsonEncode({
      'id': order.id,
      'table_number': order.tableNumber,
      // Which room that table is in: a number alone is ambiguous in any
      // venue with two floors.
      'room_id': order.roomId,
      'clerk_pin': order.clerkPin,
      'subtotal_minor': order.subtotalMinor,
      // Without these the back office reports the gross as if nothing had been
      // discounted, and the bill report shows no covers.
      'discount_minor': order.discountMinor,
      'tax_minor': order.taxMinor,
      'total_minor': order.totalMinor,
      // The Pay screen's service charge, inside total_minor (1.16.66). Sent
      // as service_minor, which the back office's Service Charges line reads;
      // a card machine's tip stays on its payment as gratuity_minor, so the
      // two are never counted twice (bug hunt 2026-12-10, id 13).
      if (priced.gratuityMinor > 0) 'service_minor': priced.gratuityMinor,
      if (priced.gratuityMinor > 0) 'gratuity_bp': order.gratuityBp,
      'covers': order.covers,
      'notes': order.notes,
      'customer_name': order.customerName,
      'customer_id': order.customerId,
      'session_id': order.sessionId,
      'closed_at': order.closedAt?.toIso8601String(),
      // Who served it. The server has had a clerk_name column since the receipt
      // work; the till never filled it, so every sale in the back office was
      // attributed to nobody. staff_id is the stable key a report groups by.
      'clerk_name': order.staffName,
      'staff_id': order.staffId,
      // In reading order, each modifier straight after the item it belongs to.
      // The server stores the position and reads it back that way, so a receipt
      // reprinted from history says what the printed one said.
      'lines': [
        for (final l in orderWithModifiers(
          lines,
          idOf: (l) => l.id,
          parentOf: (l) => l.parentLineId,
        ))
          {
            'plu_id': l.pluId,
            // Whether this line hangs off the one above it, which is all a
            // reprint needs in order to indent it. The parent's identity is a
            // till-local uuid and would mean nothing on the server.
            'is_modifier': l.parentLineId != null,
            'name': l.name,
            'quantity': l.quantity,
            'unit_price_minor': l.unitPriceMinor,
            'tax_percentage': l.taxPercentage,
            // The kitchen instruction taken against this item. The server has
            // always had a column for it; the till simply never sent it, so a
            // receipt reprinted from the back office lost every "no ice".
            'note': l.notes,
            // Who put this item on the bill and when, so the back office can
            // answer "who served this table?" per item rather than per sale.
            'added_by': l.addedBy,
            'added_at': l.addedAt?.toIso8601String(),
            'discount_minor': offers[l.id]?.discountMinor ?? 0,
            'promotion_id': offers[l.id]?.promotionId,
            'promotion_name': offers[l.id]?.promotionName,
          },
      ],
      'payments': [
        for (final pay in payments)
          {
            'method': pay.method,
            'amount_minor': pay.amountMinor,
            // Which notes were handed over, so a reprint can reproduce the
            // same breakdown the customer was given at the counter.
            'cash_breakdown': pay.cashBreakdown,
            // The acquirer's own id for this payment. Without it the back
            // office cannot match a Dojo webhook to this sale, and a manager
            // cannot refund it to the original card.
            'reference': pay.reference,
            'gratuity_minor': pay.gratuityMinor,
            'entry_mode': pay.entryMode,
            'cashback_minor': pay.cashbackMinor,
          },
      ],
    });

    await _db.into(_db.outboxEntries).insert(
          OutboxEntriesCompanion.insert(
            id: _uuid.v4(),
            entity: 'order',
            entityId: orderId,
            payload: payload,
          ),
        );
  }

  /// The lines as they stand right now.
  ///
  /// The bill is normally read through [watchLines], which is what keeps the
  /// check live. This is for the caller who needs the current answer once and
  /// is about to write against it — a modifier key deciding which line it is
  /// asking about, chiefly — where subscribing to a stream to read one value
  /// would be a listener to remember to cancel.
  Future<List<OrderLine>> linesOnce(String orderId) =>
      (_db.select(_db.orderLines)..where((l) => l.orderId.equals(orderId)))
          .get();

  Stream<List<OrderLine>> watchLines(String orderId) =>
      (_db.select(_db.orderLines)..where((l) => l.orderId.equals(orderId)))
          .watch();

  /// One order as it stands right now, or null if there is no such row.
  ///
  /// The single-shot twin of [watchOrder], for a caller about to decide
  /// something on the strength of it -- whether a bill is this terminal's to
  /// open, chiefly.
  Future<Order?> orderOnce(String orderId) =>
      (_db.select(_db.orders)..where((o) => o.id.equals(orderId)))
          .getSingleOrNull();

  /// [staffId]'s newest sale held on another till or on Vesopa Go (mirrored
  /// here by bill_sync.dart with heldBy set), not a table's (a table is on the
  /// plan for everyone), with something on it. What follows a clerk from one
  /// device to the next (owner, 2026-11-07).
  Future<Order?> saleHeldElsewhereFor(int staffId) async {
    final rows = await (_db.select(_db.orders)
          ..where((o) =>
              o.staffId.equals(staffId) &
              o.heldBy.isNotNull() &
              o.tableNumber.isNull() &
              o.status.isIn(['open', 'parked']))
          ..orderBy([(o) => OrderingTerm.desc(o.createdAt)]))
        .get();
    for (final o in rows) {
      if ((await linesOnce(o.id)).isNotEmpty) return o;
    }
    return null;
  }

  Stream<Order> watchOrder(String orderId) =>
      (_db.select(_db.orders)..where((o) => o.id.equals(orderId)))
          .watchSingle();
}

/// An expired membership reached a bill without going through the gate.
///
/// Thrown rather than swallowed, because the alternative is exactly the fault
/// the venue reported: a lapsed member served as though they were paid up,
/// quietly, for months. Whoever sees this has added a new way onto a bill and
/// needs to call `checkMembership` first — see `ui/membership_gate.dart`.
/// One tender for [OrderRepository.settleAll]: what a payments row records.
class TenderRecord {
  const TenderRecord({
    required this.method,
    required this.amountMinor,
    this.cashBreakdown,
    this.reference,
    this.gratuityMinor = 0,
    this.entryMode,
    this.cashbackMinor = 0,
    this.lineIds = const [],
  });

  final String method;
  final int amountMinor;
  final String? cashBreakdown;
  final String? reference;
  final int gratuityMinor;
  final String? entryMode;
  final int cashbackMinor;
  final Iterable<String> lineIds;
}

class MembershipExpired implements Exception {
  const MembershipExpired(this.name, this.expiry);

  final String name;
  final DateTime? expiry;

  @override
  String toString() =>
      tr('{0}\'s membership has run out and was not renewed, so they were not put on the bill.', [name]);
}
