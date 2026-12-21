/// What a clerk can do with an order that came in from a phone, in one place.
///
/// Accepting is not a button, it is a small transaction across three systems —
/// the catalogue, this till's own bills, and the server — and it has three
/// different ways of going half-right. It was written once inside the orders
/// sheet, and then the toast needed the same thing. Two copies of this would be
/// two copies of the ordering that makes it safe, and the second one would be
/// the one that got it wrong.
///
/// So both call in here.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/dinein_orders.dart';
import '../data/local/database.dart';
import '../data/staff_session.dart';
import '../data/training_mode.dart';
import '../main.dart';
import 'sale_page.dart' show productsProvider;
import 'widgets/on_screen_keyboard.dart';
import 'widgets/pos_message.dart';
import 'theme.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// What happened, and what to say about it.
@immutable
class DineInOutcome {
  const DineInOutcome(this.message, {this.ok = true});

  final String message;
  final bool ok;
}

/// Claim an order on the server, then ring it onto its table's bill.
///
/// CLAIM FIRST (2026-10-20)
///
/// It used to ring up first and claim second. When the claim then failed -- a
/// slow line, a second till, the kitchen screen -- the food was already on a
/// bill (or a paid order already settled), the order still showed as waiting,
/// and Accept again rang it up a second time. Pontardawe RFC saw exactly that.
///
/// Now the server's atomic claim decides which till takes it, and nothing is
/// rung anywhere until that till has won. If the ring-up after it fails, the
/// order shows "Not on a bill yet" with a Ring up button in the orders sheet,
/// on every till, until somebody puts it on one.
Future<DineInOutcome> acceptDineInOrder(WidgetRef ref, DineInOrder order) async {
  // A real customer's order is never taken in training: it would be rung onto
  // a practice bill, which is never sent to the kitchen or the back office, and
  // the customer's food would quietly never come. Left waiting, it is taken by
  // another till, or here once the trainee signs off.
  if (ref.read(trainingModeProvider)) {
    return DineInOutcome(
      tr('Not in training mode. This is a real customer\'s order: sign off training to take it, or take it on another till.'),
      ok: false,
    );
  }

  // No table, and two quite different reasons for it.
  //
  // A Vesopa Express kiosk has no table by construction: the customer ordered
  // at the screen and is standing at the counter waiting to pay. That order is
  // perfectly good and goes onto a counter bill of its own. Until this, the
  // till refused it with the sentence below -- so a venue with "pay at the
  // counter" switched on had an Accept button that told the clerk a table had
  // been deleted, about an order that never had one, and nothing could be
  // taken. That is what the owner filmed.
  //
  // A QR order whose table really has gone is still refused: there is no bill
  // to put it on and no counter to take it at.
  final tableNumber = order.tableNumber;
  if (tableNumber == null && !order.isKioskCounter) {
    return DineInOutcome(
      tr('That table has been deleted since the order was placed. Ring it up by hand and refuse this one so the customer is told.'),
      ok: false,
    );
  }

  final byPlu = await _catalogue(ref);

  // Everything the till cannot ring, named. A meal arriving without its side
  // because a PLU was deleted last week is worse than being told.
  final missing = [
    for (final line in order.lines)
      if (!byPlu.containsKey(line.pluId)) line.name,
  ];
  if (missing.length == order.lines.length) {
    return DineInOutcome(
      tr('None of these items are in this till\'s catalogue. Ring the order up by hand.'),
      ok: false,
    );
  }

  final claim = await ref.read(dineInServiceProvider).move(order.id, 'accepted');
  if (!claim.ok) {
    await ref.read(dineInOrdersProvider.notifier).refresh();
    return DineInOutcome(
      claim.conflict
          ? tr('Another till or the kitchen has already taken this order, so nothing was rung up here.')
          : tr('{0} Nothing was rung up.', [claim.message]),
      ok: false,
    );
  }

  final String saleId;
  try {
    saleId = await _ringUpOnce(ref, order, byPlu, tableNumber);
  } catch (e) {
    await ref.read(dineInOrdersProvider.notifier).refresh();
    return DineInOutcome(
      'Accepted, but it could not be put on a bill ($e). '
      'Open Orders from tables and press Ring up on it.',
      ok: false,
    );
  }
  await ref.read(dineInServiceProvider).linkSale(order.id, saleId);
  await ref.read(dineInOrdersProvider.notifier).refresh();

  // Where the clerk should go and look for it. A counter order is not on a
  // table, so naming one would send them to the wrong place; the collection
  // number is what the customer is holding and what the kitchen calls out.
  final where = order.isKioskCounter
      ? 'a counter bill (collection ${order.kioskNumber})'
      : order.tableLabel;
  if (order.isPaidOnline) {
    return DineInOutcome(
      tr('Paid online {0}: on its own bill for {1}, already settled.', [_pounds(order.paidMinor), where]),
      ok: missing.isEmpty,
    );
  }

  return DineInOutcome(
    missing.isEmpty
        ? tr('Accepted onto {0}.', [where])
        : 'Accepted onto $where, but ${missing.join(', ')} could '
              'not be rung up — add it by hand.',
    ok: missing.isEmpty,
  );
}

/// Put an order's lines onto the right table's bill, and answer which bill.
///
/// Shared by the two ways an order is accepted -- a clerk pressing Accept, and
/// the venue's auto-accept setting -- which run the two halves in opposite
/// orders. See `autoAcceptWaiting` for why.
Future<String> _ringUp(
  WidgetRef ref,
  DineInOrder order,
  Map<int, Product> byPlu,
  int? tableNumber,
) async {
  final tables = ref.read(tableRepositoryProvider);
  final orders = ref.read(orderRepositoryProvider);

  final String saleId;
  if (order.isPaidOnline) {
    // Paid on the online menu: a bill of its own, never merged into the
    // table's open one, because it is already paid and the table's is not.
    saleId = await orders.openOrder(tableNumber: tableNumber);
  } else if (tableNumber == null) {
    // A kiosk order paying at the counter: a bill of its own, on no table,
    // exactly like a walk-in rung up at the till. Never merged onto anything
    // already open -- two customers' food on one bill is worse than two bills.
    saleId = await orders.openOrder();
  } else {
    // Onto the bill already on that table when there is one. A second bill for
    // a table that is mid-meal is how a customer ends up paying twice.
    final existing = await tables.orderOn(tableNumber);
    saleId = existing?.id ?? await orders.openOrder(tableNumber: tableNumber);
    if (existing == null) {
      await orders.setTable(saleId, tableNumber);
    }
  }

  final staff = ref.read(staffSessionProvider).staff;
  for (final line in order.lines) {
    final product = byPlu[line.pluId];
    if (product == null) continue;
    await orders.addLine(
      saleId,
      product,
      qty: line.qty.toDouble(),
      addedBy: staff?.name,
    );
  }

  // Paid on Dojo's hosted checkout: the payment goes on as a card tender with
  // Dojo's own reference, which closes the bill -- there is nothing left to
  // pay at the till -- and puts it in the day's takings like any card sale.
  if (order.isPaidOnline) {
    final session = await ref.read(sessionRepositoryProvider).current();
    await orders.settle(
      saleId,
      'card',
      order.paidMinor,
      sessionId: session.id,
      staffId: ref.read(servedByIdProvider),
      staffName: ref.read(servedByProvider) ?? tr('Online menu'),
      reference: order.payReference,
      entryMode: 'online',
    );
  }

  return saleId;
}

String _pounds(int minor) => '£${(minor / 100).toStringAsFixed(2)}';

/// The till's catalogue by PLU, read from the database rather than from the
/// sale screen's stream, which is empty until that screen has drawn once: an
/// order taken automatically as the till opened found no items and rang
/// nothing (2026-10-20).
Future<Map<int, Product>> _catalogue(WidgetRef ref) async {
  var products = ref.read(productsProvider).value;
  if (products == null || products.isEmpty) {
    final db = ref.read(databaseProvider);
    products = await db.select(db.products).get();
  }
  return {for (final p in products) p.pluId: p};
}

/// Orders this till has rung up, so a second press, a retry or the auto-accept
/// pass cannot put the same order on a bill twice before the server knows the
/// bill.
final Map<int, String> _rungHere = {};

Future<String> _ringUpOnce(
  WidgetRef ref,
  DineInOrder order,
  Map<int, Product> byPlu,
  int? tableNumber,
) async {
  final done = _rungHere[order.id];
  if (done != null) return done;
  final saleId = await _ringUp(ref, order, byPlu, tableNumber);
  _rungHere[order.id] = saleId;
  return saleId;
}

/// Whether this till has already put [order] on a bill.
bool rungUpHere(DineInOrder order) => order.saleId != null || _rungHere.containsKey(order.id);

/// Ring up an order this till has ALREADY claimed, and tell the server which
/// bill it landed on.
///
/// Only auto-accept uses this: it claims first, so the sale id cannot travel
/// with the acceptance and follows separately. Answers false when there was
/// nothing it could ring — a table deleted since the order was placed, or a
/// catalogue with none of the items in it — so the caller can say so.
Future<bool> ringUpAcceptedOrder(WidgetRef ref, DineInOrder order) async {
  if (order.saleId != null) return true;
  final tableNumber = order.tableNumber;
  // No table is only a dead end when there is no counter to take it at: a
  // kiosk order is rung onto a counter bill, the same as pressing Accept.
  if (tableNumber == null && !order.isKioskCounter) return false;

  final byPlu = await _catalogue(ref);
  if (!order.lines.any((l) => byPlu.containsKey(l.pluId))) return false;

  try {
    final saleId = await _ringUpOnce(ref, order, byPlu, tableNumber);
    await ref.read(dineInServiceProvider).linkSale(order.id, saleId);
    return true;
  } catch (_) {
    return false;
  }
}

/// Ring up an order that was accepted but is on no bill yet: the clerk's
/// way back when a ring-up failed, or the till that claimed it closed first.
Future<DineInOutcome> ringUpFromSheet(WidgetRef ref, DineInOrder order) async {
  if (ref.read(trainingModeProvider)) {
    return DineInOutcome(tr('Not in training mode. This is a real customer\'s order.'), ok: false);
  }
  if (rungUpHere(order)) {
    return DineInOutcome(tr('This order is already on a bill.'), ok: false);
  }
  final ok = await ringUpAcceptedOrder(ref, order);
  await ref.read(dineInOrdersProvider.notifier).refresh();
  if (!ok) {
    return DineInOutcome(
      tr('It could not be rung up here (its table has gone, or none of the items are in this till). Ring it up by hand, then press Served.'),
      ok: false,
    );
  }
  final where = order.isKioskCounter ? 'a counter bill' : order.tableLabel;
  return DineInOutcome(order.isPaidOnline
      ? tr('On its own bill for {0}, already paid online.', [where])
      : tr('Rung up onto {0}.', [where]));
}

/// Move an order on from the till (Ready, Served, Cancel), in plain words.
Future<DineInOutcome> moveDineInOrder(WidgetRef ref, DineInOrder order, String action, {String? note}) async {
  final r = await ref.read(dineInOrdersProvider.notifier).move(order.id, action, note: note);
  if (r.ok) {
    return DineInOutcome(switch (action) {
      'ready' => tr('{0} is ready. The customer\'s phone says so.', [order.tableLabel]),
      'served' => tr('{0} served.', [order.tableLabel]),
      'rejected' => tr('Cancelled. The customer\'s phone says so. Take the items off the bill if they are on one.'),
      _ => tr('Done.'),
    });
  }
  return DineInOutcome(r.message, ok: false);
}

/// Refuse an order, with a reason the customer will read.
Future<DineInOutcome> refuseDineInOrder(
  WidgetRef ref,
  DineInOrder order,
  String reason,
) async {
  final moved = await ref
      .read(dineInOrdersProvider.notifier)
      .move(order.id, 'rejected', note: reason);
  if (!moved.ok) return DineInOutcome(moved.message, ok: false);
  return order.isWaiting
      ? DineInOutcome(tr('Refused. The customer\'s phone will say so.'))
      : DineInOutcome(tr('Cancelled. The customer\'s phone says so. Take the items off the bill if they are on one.'));
}

/// Say what happened, wherever it happened from.
void sayDineIn(BuildContext context, DineInOutcome outcome) {
  if (!context.mounted) return;
  if (outcome.ok) {
    PosMessenger.success(context, outcome.message);
  } else {
    PosMessenger.error(context, outcome.message);
  }
}

/// The reasons a kitchen turns an order down.
///
/// Fixed rather than fetched, unlike the void reasons: those are a venue's own
/// accounting categories and belong in the back office, while these are
/// sentences a customer reads on their phone thirty seconds later. A venue
/// writing its own is exactly what "Something else…" is for.
const dineInRefusalReasons = <String>[
  'Sorry, the kitchen has closed.',
  'Sorry, we have run out of one of those.',
  'Sorry, we are too busy to take this right now.',
  'Please come to the bar to order.',
  'Sorry, we cannot take orders to that table.',
];

/// Ask why, and hand back the sentence the customer will see.
///
/// Presets first, because four taps out of five are one of them and a clerk
/// refusing an order is doing it under pressure with a queue. "Something else…"
/// opens the same on-screen keyboard the void dialog uses — the till often has
/// no keyboard behind it, and without one that option would be one a clerk can
/// choose and then not answer.
Future<String?> askWhyRefused(BuildContext context, DineInOrder order) =>
    showDialog<String>(
      context: context,
      builder: (_) => _RefusalDialog(order: order),
    );

class _RefusalDialog extends StatefulWidget {
  const _RefusalDialog({required this.order});

  final DineInOrder order;

  @override
  State<_RefusalDialog> createState() => _RefusalDialogState();
}

class _RefusalDialogState extends State<_RefusalDialog> {
  static const _custom = '__custom__';

  String? _selected = dineInRefusalReasons.first;
  final _typed = TextEditingController();

  @override
  void initState() {
    super.initState();
    _typed.addListener(_redraw);
  }

  @override
  void dispose() {
    _typed.removeListener(_redraw);
    _typed.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  bool get _isCustom => _selected == _custom;

  /// A refusal with nothing written on it is a refusal the customer cannot act
  /// on, so the button stays off until there is something to send.
  bool get _canSend =>
      _isCustom ? _typed.text.trim().isNotEmpty : _selected != null;

  void _send() {
    if (!_canSend) return;
    Navigator.pop(context, _isCustom ? _typed.text.trim() : _selected);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        const Icon(Icons.do_not_disturb_on_outlined, color: Pos.red),
        const SizedBox(width: 12),
        Expanded(
          child: Text(widget.order.isPaidOnline
              ? tr('Cancel and refund {0}?', [_pounds(widget.order.paidMinor)])
              : tr('Cannot take {0}\'s order?', [widget.order.tableLabel])),
        ),
      ],
    ),
    content: SizedBox(
      // Widened once the keyboard is out. The keyboard divides its keys out of
      // whatever width it is given rather than overflowing, so a narrow dialog
      // does not break — it just makes the keys too small to hit.
      width: KeyboardSize.dialogWidth(context, _isCustom ? 540 : 420),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.order.isPaidOnline ? 'This was paid online. ${_pounds(widget.order.paidMinor)} goes back to the customer\'s card, and the order is cancelled. ' : widget.order.isWaiting ? '' : 'It is already in the kitchen: take the items off the bill yourself if they are on one. '}'
              'This goes straight to the phone that ordered it, so write it the '
              'way you would say it across the counter.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            for (final reason in dineInRefusalReasons)
              RadioListTile<String>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: reason,
                // ignore: deprecated_member_use
                groupValue: _selected,
                // ignore: deprecated_member_use
                onChanged: (v) => setState(() => _selected = v),
                title: Text(reason),
              ),
            RadioListTile<String>(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _custom,
              // ignore: deprecated_member_use
              groupValue: _selected,
              // ignore: deprecated_member_use
              onChanged: (v) => setState(() => _selected = v),
              title: Text(tr('Something else…')),
            ),
            if (_isCustom) ...[
              const SizedBox(height: 4),
              TextField(
                controller: _typed,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _send(),
                // Ours is the input method. A hardware keyboard still types
                // into this; this only stops Windows sliding its own touch
                // keyboard over the top of ours.
                keyboardType: TextInputType.none,
                decoration: InputDecoration(
                  hintText: tr('Tell them why'),
                  border: OutlineInputBorder(),
                ),
              ),
              OnScreenKeyboard(
                controller: _typed,
                submitLabel: tr('Send'),
                onSubmit: _canSend ? _send : null,
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Keep it waiting')),
      ),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Pos.red,
          foregroundColor: Colors.white,
        ),
        onPressed: _canSend ? _send : null,
        child: Text(widget.order.isPaidOnline
            ? tr('Refund {0}', [_pounds(widget.order.paidMinor)])
            : tr('Tell them no')),
      ),
    ],
  );
}

/// Refuse an order, asking why first. Shared by the sheet and the toast.
///
/// A paid online order is not refused, it is refunded: the money goes back
/// to the customer's card through Dojo before the order is taken away (the
/// owner, 2026-10-15).
Future<void> refuseWithReason(
  BuildContext context,
  WidgetRef ref,
  DineInOrder order,
) async {
  final reason = await askWhyRefused(context, order);
  if (reason == null || !context.mounted) return;
  final outcome = order.isPaidOnline
      ? await refundDineInOrder(ref, order, reason)
      : await refuseDineInOrder(ref, order, reason);
  if (context.mounted) sayDineIn(context, outcome);
}

/// Give a paid online order's money back through Dojo, and record it on this
/// till as a refund so the takings come down by the same amount.
Future<DineInOutcome> refundDineInOrder(
  WidgetRef ref,
  DineInOrder order,
  String reason,
) async {
  if (ref.read(trainingModeProvider)) {
    return DineInOutcome(
      tr('Not in training mode. This is a real customer\'s money: sign off training to refund it.'),
      ok: false,
    );
  }
  final result = await ref.read(dineInServiceProvider).refund(order.id, reason);
  if (!result.ok) return DineInOutcome(result.message, ok: false);

  // Only when the sale it came off is on this till; otherwise the till that
  // took it records nothing extra and the back office has Dojo's refund.
  final saleId = result.saleId ?? order.saleId;
  final orders = ref.read(orderRepositoryProvider);
  final onThisTill = saleId != null && await orders.orderOnce(saleId) != null;
  final session = await ref.read(sessionRepositoryProvider).current();
  await orders.logRefund(
    sessionId: session.id,
    amountMinor: result.refundedMinor,
    note: tr('Online menu order #{0} refunded to the card', [order.id]),
    reason: reason,
    staffName: ref.read(servedByProvider),
    orderId: onThisTill ? saleId : null,
  );
  await ref.read(dineInOrdersProvider.notifier).refresh();
  return DineInOutcome(
    tr('Refunded {0} to the customer\'s card. Their phone will say so.', [_pounds(result.refundedMinor)]),
  );
}

/// Accept an order and say what happened. Shared by the sheet and the toast.
Future<void> acceptAndSay(
  BuildContext context,
  WidgetRef ref,
  DineInOrder order,
) async {
  final outcome = await acceptDineInOrder(ref, order);
  if (context.mounted) sayDineIn(context, outcome);
}

/// Kept so `unawaited` reads the same way here as everywhere else.
void ignore(Future<void> future) => unawaited(future);

// ---------------------------------------------------------------------------
// Accepting without anybody pressing Accept
// ---------------------------------------------------------------------------

/// Whether this venue has asked for orders to be taken automatically.
///
/// Asked once and held for the life of the till session, like the membership
/// settings: it is one boolean that changes when a manager opens a settings
/// page, and re-reading it on every poll would be a request every thirty
/// seconds per terminal for a value that changes twice a year.
final dineInAutoAcceptProvider = FutureProvider<bool>(
  (ref) => ref.watch(dineInServiceProvider).autoAccept(),
);

/// Guards against two passes overlapping on one terminal.
///
/// The list refreshes on a socket push AND on a thirty-second timer, so two
/// refreshes can land together — and without this the same order would be rung
/// up twice onto the same bill before either claim came back.
bool _autoAccepting = false;

/// Take everything that is waiting, if the venue has asked us to.
///
/// WHY THIS CLAIMS THE ORDER BEFORE IT RINGS IT UP, WHICH IS BACKWARDS
///
/// `acceptDineInOrder` deliberately does the opposite: it rings the lines onto
/// a bill first and only then tells the server, so that the worst case is an
/// order sitting on a bill and still showing as waiting — visible, and fixable
/// by pressing Accept again. That is the right order for a clerk pressing a
/// key, and it is the wrong one here.
///
/// The difference is how many terminals are doing it. One clerk presses Accept
/// on one till. Auto-accept runs on EVERY till in the venue at once, and bills
/// are local to each terminal — so if three tills all ring the order up and
/// only one wins the server's transition, the other two are left holding local
/// bills with the same food on them. That is a table charged twice, quietly,
/// with nobody having touched anything.
///
/// So the claim goes first. The server's transition is atomic — it updates
/// `WHERE status IN ('placed')` — so exactly one terminal wins and the other
/// two do nothing at all. The cost is the failure this inversion creates: a
/// claim that succeeds and a ring-up that then fails leaves an order marked
/// accepted with nothing on a bill. It is the smaller of the two, it is loud
/// (the clerk is told), and it is recoverable by ringing the order up by hand
/// — which charging a table twice is not.
Future<void> autoAcceptWaiting(WidgetRef ref) async {
  if (_autoAccepting) return;
  // Not while a trainee is on: see acceptDineInOrder. The other tills take it.
  if (ref.read(trainingModeProvider)) return;

  final on = ref.read(dineInAutoAcceptProvider).value ?? false;

  // Paid on the online menu: always taken straight away, whatever the venue's
  // setting -- the customer has paid and is waiting for food, not for a clerk
  // (the owner, 2026-10-15).
  final waiting = [
    for (final order in ref.read(dineInOrdersProvider).value ?? const [])
      if (order.isWaiting && (on || order.isPaidOnline)) order,
  ];
  if (waiting.isEmpty) return;

  _autoAccepting = true;
  try {
    for (final order in waiting) {
      // Claimed first, and `by: auto` so the back office can answer "why did
      // this go straight to the kitchen?" months later.
      final claimed = await ref
          .read(dineInServiceProvider)
          .move(order.id, 'accepted', by: 'auto');
      // Another terminal got there first, or the order was withdrawn. Either
      // way this till has nothing to do and must not ring anything up.
      if (!claimed.ok) continue;

      await ringUpAcceptedOrder(ref, order);
    }
  } finally {
    _autoAccepting = false;
    await ref.read(dineInOrdersProvider.notifier).refresh();
  }
}
