/// Giving money back.
///
/// Two ways in, and the order of them is the venue's decision rather than a
/// default that fell out of the code:
///
///   1. **Off a receipt.** Find the sale, tick what is coming back, and the
///      money goes out the way it came in. This is the way, and it is first
///      because it is the only one that ties the refund to a sale: the amount
///      cannot exceed what was paid, the tender is not a guess, and a query
///      three weeks later has a receipt number to start from.
///   2. **Without one.** Type an amount and a reason, under a manager's key.
///      Real venues need it — a customer with no receipt, a delivery gone
///      wrong, a card refund the machine took but the till did not — and
///      pretending otherwise means staff finding a way round it with a no-sale
///      and a note, which is worse in every direction.
///
/// A REFUND IS NOT A NEGATIVE SALE
///
/// It is recorded as a till event beside the voids and the no-sales, not as an
/// order with minus signs on it. A bill settled last Tuesday was taken last
/// Tuesday; rewriting today's gross to account for money handed back would make
/// both days wrong, and the Z already has a Refunds line waiting for exactly
/// this.
///
/// WHAT THIS DOES NOT DO
///
/// It does not send the money back to a bank card. That is the payment
/// terminal's own job — Functions › Card Machine — and a till that claimed to
/// have refunded a card it never spoke to would be worse than one that says
/// where to go. What is recorded here is that the money left the drawer, or
/// that a card refund was raised, and by whom.
///
/// A GIFT CARD IS THE EXCEPTION. Its share of a refund goes back onto the card
/// (or cards) the sale was paid with, by the server, before anything is
/// recorded — the one tender the till can return by itself.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../data/commerce.dart' show CommerceException;
import '../data/receipt_repository.dart';
import '../data/refund_ledger.dart';
import '../data/training_mode.dart';
import 'receipts_page.dart' show receiptListProvider, receiptRepoProvider;
import '../data/till_permissions.dart';
import '../main.dart';
import 'permission_gate.dart';
import 'widgets/basket_panel.dart' show money;
import 'widgets/on_screen_keyboard.dart';
import 'widgets/pos_message.dart';
import 'widgets/receipt_status_badge.dart';
import 'dojo_refund.dart';
import '../payments/teya_provider.dart';
import 'void_dialog.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Start a refund. Opens on the receipt list, or straight on [receipt].
Future<void> showRefund(
  BuildContext context,
  WidgetRef ref, {
  ReceiptSummary? receipt,
}) async {
  if (!await allowed(context, ref, TillPermission.refund)) return;
  if (!context.mounted) return;

  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => RefundPage(initial: receipt)),
  );
}

class RefundPage extends ConsumerStatefulWidget {
  const RefundPage({super.key, this.initial});

  /// Open on this receipt rather than the list (from Receipts › Refund).
  final ReceiptSummary? initial;

  @override
  ConsumerState<RefundPage> createState() => _RefundPageState();
}

class _RefundPageState extends ConsumerState<RefundPage> {
  ReceiptSummary? _chosen;
  ReceiptDetail? _detail;
  bool _loading = false;

  /// The lines being refunded, by their position on the receipt.
  ///
  /// By index and not by id, because a stored receipt line has no id: lines
  /// arrive in the order they were rung and that order *is* their identity —
  /// it is what makes a modifier the answer to the item above it. See
  /// ReceiptLine.isModifier.
  final Set<int> _picked = {};

  @override
  void initState() {
    super.initState();
    final first = widget.initial;
    if (first != null) Future.microtask(() => _open(first));
  }

  /// Lines already given back, on any till. Not offered again.
  Set<int> get _refundedLines => _detail?.refundedLineNos ?? const {};

  /// What can still go back on this receipt.
  int get _remainingMinor => _detail?.summary.refundableMinor ?? 0;

  bool get _fullyRefunded =>
      _detail != null && _detail!.summary.status == ReceiptStatus.refunded;

  Future<void> _open(ReceiptSummary summary) async {
    setState(() {
      _chosen = summary;
      _detail = null;
      _picked.clear();
      _loading = true;
    });
    try {
      // The server's refunds plus this till's not yet sent, so a refund
      // given a moment ago is already counted.
      final detail = (await ref.read(receiptRepoProvider).detail(summary.id))
          .withLocal(await RefundLedger.instance.forOrder(summary.id));
      if (mounted) setState(() => _detail = detail);
    } catch (e) {
      if (mounted) {
        PosMessenger.error(context, tr('Could not open that receipt: {0}', [e]));
        setState(() => _chosen = null);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// What the picked lines come to.
  ///
  /// Summed off the receipt's own stored line values, not recalculated from
  /// today's prices: a product that has gone up since Tuesday must not change
  /// what Tuesday's customer gets back.
  ///
  /// Each line at its share of what was actually paid (see
  /// [ReceiptDetail.lineValues]), so offers, discounts, vouchers and points
  /// come off here as they did on the receipt. Picking every line still to go
  /// back refunds exactly what is left, never a penny over or under.
  int get _refundMinor {
    final detail = _detail;
    if (detail == null) return 0;
    final values = detail.lineValues;
    var total = 0;
    var allOpen = true;
    for (var i = 0; i < detail.lines.length; i++) {
      if (_picked.contains(i)) {
        total += values[i];
      } else if (!_refundedLines.contains(i)) {
        allOpen = false;
      }
    }
    if (allOpen && _picked.isNotEmpty) return _remainingMinor;
    return total > _remainingMinor ? _remainingMinor : total;
  }

  /// A line's refund value, with its full price beside it when an offer or
  /// discount made the two differ.
  String _lineValue(ReceiptDetail detail, int i) {
    final value = detail.lineValues[i];
    final full = detail.lines[i].lineTotalMinor;
    return value == full ? money(value) : '${money(value)}  (was ${money(full)})';
  }

  /// How the sale was paid for, in words, so the clerk hands it back that way.
  String get _tenderSummary {
    final tenders = _detail?.tenders ?? const <ReceiptTender>[];
    if (tenders.isEmpty) return 'unknown';
    return tenders
        .map((t) => '${t.method} ${money(t.amountMinor)}')
        .join(', ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Refund')),
        actions: [
          TextButton.icon(
            onPressed: _refundWithoutReceipt,
            icon: const Icon(Icons.receipt_long_outlined),
            label: Text(tr('No receipt')),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _chosen == null ? _pickReceipt() : _pickLines(),
    );
  }

  // ---------------------------------------------------------------------
  // 1. Which sale
  // ---------------------------------------------------------------------

  Widget _pickReceipt() {
    final receipts = ref.watch(receiptListProvider);

    return receipts.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            'Could not read the receipts: $e\n\n'
            'A refund can still be given without one.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
      data: (list) => list.isEmpty
          ? Center(child: Text(tr('No sales to refund yet.')))
          : ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final r = list[i];
                return ListTile(
                  title: Text(money(r.totalMinor),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    [
                      DateFormat('d MMM HH:mm').format(r.closedAt),
                      if (r.tableNumber != null) 'Table ${r.tableNumber}',
                      if (r.clerkName?.isNotEmpty ?? false) r.clerkName!,
                      if (r.customerName?.isNotEmpty ?? false) r.customerName!,
                    ].join('  ·  '),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ReceiptStatusBadge(receipt: r, compact: true),
                      const SizedBox(width: 6),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                  onTap: () => _open(r),
                );
              },
            ),
    );
  }

  // ---------------------------------------------------------------------
  // 2. Which items
  // ---------------------------------------------------------------------

  Widget _pickLines() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final detail = _detail;
    if (detail == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Material(
          color: scheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => setState(() {
                    _chosen = null;
                    _detail = null;
                    _picked.clear();
                  }),
                  icon: const Icon(Icons.arrow_back),
                  tooltip: tr('Another receipt'),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${money(detail.summary.totalMinor)} — '
                        '${DateFormat('d MMM HH:mm').format(detail.summary.closedAt)}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        tr('Paid by {0}', [_tenderSummary]),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _fullyRefunded
                      ? null
                      : () => setState(() {
                          // Everything still to give back, or nothing.
                          // Refunding a whole bill is the common case and
                          // eighteen taps is not the way to say so.
                          final open = [
                            for (var i = 0; i < detail.lines.length; i++)
                              if (!_refundedLines.contains(i)) i,
                          ];
                          if (_picked.length == open.length) {
                            _picked.clear();
                          } else {
                            _picked
                              ..clear()
                              ..addAll(open);
                          }
                        }),
                  child: Text(
                    _picked.isNotEmpty &&
                            _picked.length ==
                                detail.lines.length - _refundedLines.length
                        ? tr('Clear')
                        : tr('Everything'),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (detail.refunds.isNotEmpty || _fullyRefunded)
          _AlreadyRefunded(detail: detail),
        Expanded(
          child: ListView.builder(
            itemCount: detail.lines.length,
            itemBuilder: (context, i) {
              final line = detail.lines[i];
              final done = _refundedLines.contains(i) || _fullyRefunded;
              return CheckboxListTile(
                value: done || _picked.contains(i),
                onChanged: done ? null : (on) => setState(() {
                  if (on ?? false) {
                    _picked.add(i);
                    // A modifier goes back with the item above it, always.
                    // Refunding a gin and keeping the customer's money for the
                    // dash of coke is not a refund anybody meant.
                    for (var j = i + 1;
                        j < detail.lines.length && detail.lines[j].isModifier;
                        j++) {
                      _picked.add(j);
                    }
                  } else {
                    _picked.remove(i);
                    for (var j = i + 1;
                        j < detail.lines.length && detail.lines[j].isModifier;
                        j++) {
                      _picked.remove(j);
                    }
                  }
                }),
                title: Text(
                  line.quantity == 1
                      ? line.name
                      : '${_qty(line.quantity)} × ${line.name}',
                ),
                subtitle: Text(
                  done
                      ? tr('{0}  ·  Already refunded', [_lineValue(detail, i)])
                      : _lineValue(detail, i),
                  style: done
                      ? const TextStyle(
                          color: Color(0xFFA3221A),
                          fontWeight: FontWeight.w600,
                        )
                      : null,
                ),
                // A modifier is ticked and unticked with its item, never on its
                // own — the same rule that governs splitting a bill.
                enabled: !line.isModifier && !done,
                // A modifier goes back with the item it belongs to, so it is
                // indented and not offered as a choice of its own — the same
                // rule that governs splitting a bill.
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.only(
                  left: line.isModifier ? 40 : 12,
                  right: 12,
                ),
              );
            },
          ),
        ),
        _footer(scheme),
      ],
    );
  }

  Widget _footer(ColorScheme scheme) => Material(
        color: scheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _fullyRefunded
                          ? tr('Nothing left to refund')
                          : _remainingMinor < (_detail?.summary.totalMinor ?? 0)
                          ? tr('Refunding  ·  {0} left', [money(_remainingMinor)])
                          : tr('Refunding'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    Text(
                      money(_refundMinor),
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: _refundMinor > 0 && !_fullyRefunded
                    ? _confirmFromReceipt
                    : null,
                icon: const Icon(Icons.undo),
                label: Text(tr('Give it back')),
              ),
            ],
          ),
        ),
      );

  // ---------------------------------------------------------------------
  // Doing it
  // ---------------------------------------------------------------------

  /// What of this refund goes back onto the gift card(s) the sale was paid
  /// with: as much as they paid and has not gone back already, never more
  /// than is being refunded (bug hunt 2026-12-10, id 39).
  int get _toGiftCardMinor {
    final left = _detail?.giftCardLeftMinor ?? 0;
    return left < _refundMinor ? left : _refundMinor;
  }

  Future<void> _confirmFromReceipt() async {
    final detail = _detail;
    if (detail == null || _refundMinor <= 0) return;

    // The guard: never more than is left on the receipt, whichever till gave
    // the earlier refunds. Lines already refunded cannot be ticked; this
    // catches the bill refunded by amount before lines were recorded.
    if (_fullyRefunded || _refundMinor > _remainingMinor) {
      PosMessenger.error(
        context,
        _remainingMinor <= 0
            ? tr('This receipt has already been refunded in full.')
            : 'Only ${money(_remainingMinor)} is left to refund on this '
                  'receipt. ${money(detail.summary.refundedMinor)} has already '
                  'gone back.',
      );
      return;
    }

    final names = [
      for (var i = 0; i < detail.lines.length; i++)
        if (_picked.contains(i)) detail.lines[i].name,
    ];

    // A gift card is the one tender the till can hand back by itself: the
    // money goes back on the card. "Hand it back the same way" asked the clerk
    // to do something they had no means of doing.
    final toCard = _toGiftCardMinor;
    var rest = _refundMinor - toCard;

    // The bank-card share, when the sale was paid on Dojo: that part can go
    // back to the card from here (full or part), rather than the clerk being
    // sent to the card machine. Only what is left on each payment: a second
    // partial refund used to ask for the whole card payment again, get
    // nothing back, and record the cash handed over as £0.00 (id 39).
    final dojoTenders = detail.tenders.where((t) => t.isDojo || t.isTeya).toList();
    final canRefundCard = tillDojo(ref) != null || ref.read(teyaProvider) != null;
    int dojoShare(int of) {
      if (!canRefundCard) return 0;
      final left = dojoTenders.fold<int>(0, (s, t) => s + detail.cardLeftMinor(t));
      return left < of ? left : of;
    }
    var toDojo = dojoShare(rest);
    // Named for where the card was actually paid: a Teya payment said "on
    // Dojo" here (Teya certification recording, 2026-12-14).
    final cardBrand = dojoTenders.isNotEmpty && dojoTenders.every((t) => t.isTeya)
        ? tr('Teya')
        : dojoTenders.any((t) => t.isTeya)
        ? tr('Dojo and Teya')
        : tr('Dojo');

    final ok = await _confirm(
      title: tr('Give back {0}?', [money(_refundMinor)]),
      body: toCard > 0
          ? '${money(toCard)} goes back on the gift card it was paid with.'
              '${rest > 0 ? '\nThe other ${money(rest)}: it was paid by $_tenderSummary, so hand it back the same way.' : ''}'
              '\n\n${names.join(', ')}'
          : toDojo > 0
          ? '${money(toDojo)} was paid by card on $cardBrand. Next you choose how '
              'it goes back: to the card with no card needed, or on the card '
              'machine.\n\n${names.join(', ')}'
          : 'It was paid by $_tenderSummary, so hand it back the same way.\n\n'
              '${names.join(', ')}\n\n'
              'A card refund is raised on the card machine itself — this records '
              'that it happened.',
    );
    if (ok != true || !mounted) return;

    // Why it went back.
    //
    // "Can we have reasons for No Sale, Refunds, Voids and Cancel." A refund
    // off a receipt recorded WHAT was returned and never why, so a manager
    // reading the Z could see the money leave and not what it was for.
    //
    // Asked after the amount is agreed rather than before: the clerk is
    // answering the customer first. Skippable, like the No Sale reason,
    // because a refund that could not be given while somebody stood waiting
    // would be a worse failure than one recorded without a reason.
    final why = await askReason(
      context,
      ref,
      ReasonFor.refund,
      title: tr('Why is this going back?'),
      subtitle: tr('Recorded on the Z report against your name.'),
    );
    if (!mounted) return;

    // The card first, and nothing recorded if it fails: a refund written to
    // the Z while the money never reached the card would be a refund nobody
    // received. Never in training -- a trainee's refund moves no real money.
    String? onCard;
    var giftBack = 0;
    if (toCard > 0 && !ref.read(trainingModeProvider)) {
      try {
        final back = await ref.read(commerceRepositoryProvider).reverseGiftCards(
              orderId: detail.summary.id,
              amountMinor: toCard,
              clerkName: ref.read(servedByProvider),
              note: ['Refund off receipt', ?why].join(' · '),
            );
        giftBack = back.reversedMinor;
        if (back.reversedMinor > 0) {
          onCard = '${money(back.reversedMinor)} back on gift card'
              '${back.codes.length == 1 ? ' ${back.codes.first}' : 's ${back.codes.join(', ')}'}';
        }
      } on CommerceException catch (e) {
        if (mounted) {
          PosMessenger.error(context,
              'Could not put ${money(toCard)} back on the gift card: ${e.message} '
              'Nothing has been refunded.');
        }
        return;
      } catch (_) {
        if (mounted) {
          PosMessenger.error(context,
              'The server could not be reached to put ${money(toCard)} back on '
              'the gift card. Nothing has been refunded; try again.');
        }
        return;
      }
    }
    if (!mounted) return;
    // Less went back on the gift card than was asked (it had already been
    // given back on an earlier refund): the rest goes back the other ways the
    // sale was paid, worked out from what actually went on the card.
    if (giftBack < toCard && !ref.read(trainingModeProvider)) {
      rest = _refundMinor - giftBack;
      toDojo = dojoShare(rest);
    }

    // The Dojo card share, against the original payment(s). Never in training.
    String? onDojo;
    if (toDojo > 0 && !ref.read(trainingModeProvider)) {
      var left = toDojo;
      var back = 0;
      for (final t in dojoTenders) {
        if (left <= 0 || !mounted) break;
        final tLeft = detail.cardLeftMinor(t);
        if (tLeft <= 0) continue;
        final got = await refundDojoPayment(
          context,
          ref,
          intentId: t.reference!,
          capMinor: tLeft < left ? tLeft : left,
          paidMinor: t.amountMinor,
          alreadyRefundedMinor: detail.cardRefundedMinor[t.reference] ?? 0,
          orderId: detail.summary.id,
          reason: why,
          itemNames: names,
        );
        back += got;
        left -= got;
      }
      if (!mounted) return;
      if (back > 0) {
        onDojo = '${money(back)} back to the card via $cardBrand';
      } else {
        // Nothing went back on the card. Recording the refund anyway is only
        // right when it was given some other way, so the clerk says so.
        final anyway = await _confirm(
          title: tr('No card refund was made'),
          body: 'Nothing went back on the card through $cardBrand. Record this '
              'refund anyway? Only do this if the money was given back some '
              'other way, for example on the card machine by hand.',
        );
        if (anyway != true || !mounted) return;
      }
    }

    await _record(
      amountMinor: _refundMinor,
      note: [
        'Receipt ${detail.summary.id}',
        names.join(', '),
        ?onCard,
        ?onDojo,
        ?why,
      ].join(' · '),
      reason: why,
      orderId: detail.summary.id,
      lineNos: (_picked.toList()..sort()),
      // What goes back in cash: what is left after what actually went on the
      // gift card and the card share still left on Dojo, as far as cash paid
      // for this receipt -- a card paid on the separate machine goes back on
      // that machine, not out of the drawer.
      cashMinor: detail.refundCashMinor(
        refundMinor: _refundMinor,
        giftCardMinor: ref.read(trainingModeProvider) ? toCard : giftBack,
        cardMinor: toDojo,
      ),
      done: [?onCard, ?onDojo].isEmpty ? null : [?onCard, ?onDojo].join(', '),
    );
  }

  /// The override. Under a manager's key, and it asks for a reason.
  Future<void> _refundWithoutReceipt() async {
    // A second key on top of the refund key that opened this screen. Refunding
    // against a receipt is bounded by what the customer actually paid; this is
    // not bounded by anything, which is precisely why it is the one that needs
    // a manager standing there.
    if (!await allowed(context, ref, TillPermission.isManager)) return;
    if (!mounted) return;

    final result = await showDialog<({int minor, String reason})>(
      context: context,
      builder: (_) => const _NoReceiptDialog(),
    );
    if (result == null || !mounted) return;

    final ok = await _confirm(
      title: tr('Give back {0}?', [money(result.minor)]),
      body: 'No receipt. ${result.reason}\n\n'
          'This is recorded on the Z report against your name.',
    );
    if (ok != true) return;

    await _record(
      amountMinor: result.minor,
      note: tr('No receipt · {0}', [result.reason]),
      // With no receipt the money comes out of the drawer.
      cashMinor: result.minor,
    );
  }

  Future<bool?> _confirm({required String title, required String body}) =>
      showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Give it back')),
            ),
          ],
        ),
      );

  Future<void> _record({
    required int amountMinor,
    required String note,
    String? reason,
    String? orderId,
    List<int> lineNos = const [],
    String? done,
    int cashMinor = 0,
  }) async {
    final session = await ref.read(sessionRepositoryProvider).current();
    final staff = ref.read(servedByProvider);
    final id = await ref.read(orderRepositoryProvider).logRefund(
          sessionId: session.id,
          amountMinor: amountMinor,
          note: note,
          reason: reason,
          staffName: staff,
          orderId: orderId,
          lineNos: lineNos,
          cashMinor: cashMinor,
        );
    // Held on this till until the server has it, so the receipt reads as
    // refunded straight away, on this screen and in the receipt list.
    if (id != null && orderId != null) {
      await RefundLedger.instance.add(
        orderId,
        ReceiptRefund(
          id: id,
          amountMinor: amountMinor,
          at: DateTime.now(),
          staffName: staff,
          reason: reason,
          lineNos: lineNos,
        ),
      );
    }
    ref.invalidate(receiptListProvider);
    if (!mounted) return;
    PosMessenger.success(
      context,
      '${money(amountMinor)} refunded${done == null ? '' : ' — $done'}. '
      'It is on the Z report.',
    );
    Navigator.of(context).pop();
  }
}

/// What has already gone back on this receipt, above its lines.
class _AlreadyRefunded extends StatelessWidget {
  const _AlreadyRefunded({required this.detail});

  final ReceiptDetail detail;

  @override
  Widget build(BuildContext context) {
    final s = detail.summary;
    final look = ReceiptStatusBadge.look(s.status);
    final when = DateFormat('d MMM HH:mm');
    return Container(
      width: double.infinity,
      color: look.bg,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(look.icon, color: look.fg, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.status == ReceiptStatus.refunded
                      ? tr('Refunded in full. This receipt cannot be refunded again.')
                      : '${money(s.refundedMinor)} already refunded. '
                            '${money(s.refundableMinor)} can still go back.',
                  style: TextStyle(color: look.fg, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          for (final r in detail.refunds)
            Padding(
              padding: const EdgeInsets.only(left: 28, top: 3),
              child: Text(
                [
                  '${money(r.amountMinor)} on ${when.format(r.at)}',
                  if (r.staffName?.isNotEmpty ?? false) r.staffName!,
                  if (r.reason?.isNotEmpty ?? false) r.reason!,
                ].join('  ·  '),
                style: TextStyle(color: look.fg, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

/// An amount and a reason, for a refund with nothing to attach it to.
class _NoReceiptDialog extends StatefulWidget {
  const _NoReceiptDialog();

  @override
  State<_NoReceiptDialog> createState() => _NoReceiptDialogState();
}

class _NoReceiptDialogState extends State<_NoReceiptDialog> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  late TextEditingController _focused;

  @override
  void initState() {
    super.initState();
    _focused = _amount;
    _amount.addListener(() => setState(() {}));
    _reason.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  int? get _minor {
    final text = _amount.text.trim();
    if (text.isEmpty) return null;
    final pounds = double.tryParse(text);
    if (pounds == null || pounds <= 0) return null;
    return (pounds * 100).round();
  }

  /// A reason is required, and that is the point of the whole dialog.
  ///
  /// This is the one operation on the till that takes money out of the drawer
  /// with no customer-facing document behind it. "£20, no receipt, no reason"
  /// is not an audit trail, and a manager reading the Z three weeks later has
  /// nothing to go on.
  bool get _canGive => _minor != null && _reason.text.trim().length >= 3;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Refund without a receipt')),
      content: SizedBox(
        width: KeyboardSize.dialogWidth(context, 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _amount,
                autofocus: true,
                keyboardType: TextInputType.none,
                onTap: () => setState(() => _focused = _amount),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
                decoration: const InputDecoration(
                  prefixText: '£ ',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reason,
                keyboardType: TextInputType.none,
                onTap: () => setState(() => _focused = _reason),
                decoration: InputDecoration(
                  labelText: tr('Reason'),
                  hintText: tr('What is being refunded, and why'),
                  border: OutlineInputBorder(),
                ),
              ),
              OnScreenKeyboard(
                controller: _focused,
                mode: _focused == _amount
                    ? PosKeyboardMode.decimal
                    : PosKeyboardMode.text,
                submitLabel: tr('Continue'),
                onSubmit: _canGive ? _submit : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _canGive ? _submit : null,
          child: Text(tr('Continue')),
        ),
      ],
    );
  }

  void _submit() {
    final minor = _minor;
    if (minor == null || !_canGive) return;
    Navigator.pop(context, (minor: minor, reason: _reason.text.trim()));
  }
}

String _qty(double q) =>
    q % 1 == 0 ? q.toStringAsFixed(0) : q.toStringAsFixed(2);
