/// One receipt (owner's design, 2026-12-24). On a phone its own page: the
/// total, what was sold, what has happened to it since, and the paper one press
/// away. On an iPad the printed paper itself, with the keys and the history
/// beside it.
///
/// It is the device's own sale or one from the back office (another till's, an
/// earlier day's), and reads the same either way.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/connection.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/journal.dart';
import '../data/receipts.dart';
import 'receipt_bits.dart';
import 'receipt_paper.dart';
import 'receipt_print.dart';
import 'receipt_view.dart';
import 'refund_page.dart';

/// Whether QR Pay (or any online payment) paid part of [sale].
bool paidOnline(SaleRecord sale) => sale.payments.any((p) => p.isOnline);

/// How it was paid, at a glance.
IconData paidIcon(SaleRecord s) => paidOnline(s)
    ? Icons.qr_code_rounded
    : s.payments.any((p) => p.isCard && !p.isCredit)
        ? Icons.credit_card_rounded
        : s.payments.any((p) => p.isCredit)
            ? Icons.card_giftcard_rounded
            : Icons.payments_outlined;

/// [sale] as it stands: this device's own copy with what the back office adds,
/// or the back office's alone. Null while it is read, or when nobody has it.
({SaleRecord? sale, bool loading, bool failed}) receiptNow(WidgetRef ref, String id) {
  final (own, given) = ref.watch(journalProvider.select((j) => (j.sales.where((s) => s.id == id).firstOrNull, j.given[id])));
  final server = ref.watch(serverReceiptProvider(id));
  final theirs = server.value;
  return (
    sale: own == null ? (theirs == null ? null : withGiven(theirs, given ?? const [])) : (theirs == null ? own : mergeSale(own, theirs)),
    loading: server.isLoading,
    failed: server.hasError,
  );
}

/// What can be done about a refund: the key live, the key shut with why on it,
/// or no key and words saying where it can be done.
({bool open, String? shut, String? note}) _refundState(WidgetRef ref, SaleRecord sale) {
  if (sale.refundableMinor <= 0) return (open: false, shut: tr('Refunded in full'), note: null);
  // Paid online at a Bangladesh venue (QR Pay, 2026-12-10): only Vesopa can
  // refund it; the server refuses the till's refund too.
  if (ref.watch(tapProvider.select((s) => s.config.bangladesh)) && paidOnline(sale)) {
    return (open: false, shut: tr('Paid online: only Vesopa can refund this'), note: tr('Ask for a refund in the back office, under Features & payouts.'));
  }
  final practice = ref.watch(tapProvider.select((s) => s.demo || (s.venue?.test ?? false)));
  final where = refundElsewhere(sale, thisDevice: ref.read(tapProvider.notifier).terminalName, practice: practice);
  return (open: where == null, shut: null, note: where);
}

class SaleDetailPage extends ConsumerWidget {
  const SaleDetailPage({super.key, required this.saleId});
  final String saleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:sale, :loading, :failed) = receiptNow(ref, saleId);
    if (sale == null) {
      return Scaffold(appBar: AppBar(), body: ReceiptMissing(id: saleId, loading: loading, failed: failed));
    }
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 60,
        titleSpacing: 6,
        title: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Receipt {0}', [sale.label]), style: receiptHeading(context))),
        actions: [
          PopupMenuButton<int>(
            key: const ValueKey('receipt-more'),
            tooltip: tr('More'),
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (i) => switch (i) {
              0 => openReceiptPaper(context, sale),
              1 => printReceipt(context, ref, sale, reprint: true),
              _ => emailReceipt(context, ref, sale.id),
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 0, child: Text(tr('See it as printed'))),
              PopupMenuItem(value: 1, child: Text(tr('Print again'))),
              PopupMenuItem(value: 2, child: Text(tr('Email it'))),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(18, 4, 18, 18), children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _TotalCard(sale: sale),
                  const SizedBox(height: 16),
                  _Sold(sale: sale),
                  if (sale.refundedMinor > 0) ...[
                    const SizedBox(height: 16),
                    _Card(child: _Happened(sale: sale, paid: false)),
                  ],
                  if (sale.refundedMinor > 0 && sale.refundableMinor > 0) ...[const SizedBox(height: 14), _Left(sale: sale)],
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton.icon(
                      key: const ValueKey('receipt-paper'),
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.onSurface,
                        minimumSize: const Size(48, 48),
                        textStyle: receiptLetters(context).bodyLarge?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      onPressed: () => openReceiptPaper(context, sale),
                      icon: const Icon(Icons.receipt_long_rounded),
                      label: Text(tr('See it as printed')),
                    ),
                  ),
                ]),
              ),
            ),
          ]),
        ),
        _Keys(sale: sale),
      ]),
    );
  }
}

/// Nothing to show yet, or at all, and why.
class ReceiptMissing extends ConsumerWidget {
  const ReceiptMissing({super.key, required this.id, required this.loading, required this.failed});
  final String id;
  final bool loading;
  final bool failed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    whenBack(ref, () {
      if (failed) ref.invalidate(serverReceiptProvider(id));
    });
    if (loading) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            failed ? tr('This receipt was sold on another till. Connect this device to open it.') : tr('This sale was closed by an End of day.'),
            textAlign: TextAlign.center,
          ),
          if (failed) ...[
            const SizedBox(height: 16),
            OutlinedButton(onPressed: () => ref.invalidate(serverReceiptProvider(id)), child: Text(tr('Try again'))),
          ],
        ]),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(color: context.goCard, borderRadius: BorderRadius.circular(20)),
        child: child,
      );
}

/// The dark card at the top of a phone's receipt: where, when, how much.
class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.sale});
  final SaleRecord sale;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    const quiet = Color(0xFFC9CDBF);
    final small = t.bodyMedium?.copyWith(fontSize: 15, color: quiet);
    Widget chip(String text, {bool red = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: ShapeDecoration(color: red ? Tp.danger.withValues(alpha: 0.36) : Colors.white.withValues(alpha: 0.16), shape: const StadiumBorder()),
          child: Text(text, style: t.bodySmall?.copyWith(fontSize: 13, fontWeight: FontWeight.w700, color: red ? Color.lerp(Tp.danger, Colors.white, 0.8) : Colors.white)),
        );
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: context.goDark ? Tp.inkRaised : Tp.ink, borderRadius: BorderRadius.circular(24)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [Text(receiptTitle(sale), style: small), Text(whenSold(sale.at), style: small)]),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Money(sale.totalMinor, style: t.displayMedium?.copyWith(fontSize: 46, height: 1.15, fontWeight: FontWeight.w800, color: Colors.white)),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final k in {for (final p in sale.payments) payKind(p.kind)}) chip(k),
          if (sale.refundedMinor > 0) chip(tr('{0} refunded', [money(sale.refundedMinor)]), red: true),
        ]),
      ]),
    );
  }
}

/// "Today 18:21", or the date.
String whenSold(DateTime at) => sameDay(at, DateTime.now()) ? tr('Today {0}', [hhmm(at)]) : '${ddmmyy(at)} ${hhmm(at)}';

String itemsWords(int n) => n == 1 ? tr('1 item') : tr('{0} items', [n]);

/// What was sold, on a phone.
class _Sold extends StatelessWidget {
  const _Sold({required this.sale});
  final SaleRecord sale;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final figures = t.bodyLarge?.copyWith(fontFeatures: Tp.tabular);
    Widget row(Widget child) => DecoratedBox(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: child),
        );
    Widget sum(String label, int minor) => row(Row(children: [Expanded(child: Text(label, style: t.bodyLarge)), Text(money(minor), style: figures)]));
    return _Card(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text([itemsWords(sale.itemCount), if (sale.clerk.isNotEmpty) sale.clerk].join(' · '), style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
        ),
        for (final l in sale.lines)
          row(Row(children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 34),
              child: Text('${l.quantity}×', style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.name, style: t.bodyLarge),
                if (l.detail.isNotEmpty) Text(l.detail, style: t.bodyMedium?.copyWith(color: context.goMuted)),
              ]),
            ),
            const SizedBox(width: 10),
            Text(money(l.totalMinor), style: figures),
          ])),
        // What makes the lines come to the total.
        if (sale.discountMinor > 0) sum(tr('Discount'), -sale.discountMinor),
        if (sale.serviceMinor > 0) sum(tr('Service'), sale.serviceMinor),
        if (sale.tipsMinor > 0) sum(tr('Tip'), sale.tipsMinor),
      ]),
    );
  }
}

/// What has happened to it: paid, and every refund since.
class _Happened extends ConsumerWidget {
  const _Happened({required this.sale, this.paid = true});
  final SaleRecord sale;

  /// With how it was paid (the iPad's; a phone has that at the top).
  final bool paid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final where = sale.fromServer ? ref.read(tapProvider.notifier).labelOf(sale.terminal) : tr('This device');
    String line(List<String> parts) => parts.where((p) => p.isNotEmpty).join(' · ');
    final rows = [
      if (paid)
        for (final p in sale.payments)
          HappenedRow(
            icon: paidIcon(_only(p)),
            title: switch (p.kind) {
              'cash' => tr('Paid {0} in cash', [money(p.amountMinor + p.tipMinor)]),
              'qr' || 'online' => tr('Paid {0} by QR', [money(p.amountMinor + p.tipMinor)]),
              _ when p.isCredit => '${payKind(p.kind)}: ${money(p.amountMinor)}',
              _ when p.test => '${tr('Test card')}: ${money(p.amountMinor + p.tipMinor)}',
              _ => tr('Paid {0} by card', [money(p.amountMinor + p.tipMinor)]),
            },
            detail: line([hhmm(sale.at), where, sale.clerk]),
          ),
      for (final r in sale.refunds)
        HappenedRow(
          icon: Icons.undo_rounded,
          red: true,
          title: switch (r.kind) {
            'card' => tr('{0} back to the card', [money(r.amountMinor)]),
            'cash' => tr('{0} back in cash', [money(r.amountMinor)]),
            _ => tr('{0} refunded', [money(r.amountMinor)]),
          },
          detail: line([if (sameDay(r.at, sale.at)) hhmm(r.at) else '${ddmmyy(r.at)} ${hhmm(r.at)}', tr(r.why), r.by]),
        ),
      if (sale.refundedElsewhereMinor > 0)
        HappenedRow(icon: Icons.undo_rounded, red: true, title: tr('{0} refunded', [money(sale.refundedElsewhereMinor)]), detail: tr('On another till or the card machine')),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, r) in rows.indexed) ...[if (i > 0) const SizedBox(height: 16), r],
    ]);
  }

  SaleRecord _only(Paid p) => SaleRecord(
      id: '', number: 0, at: sale.at, clerk: '', lines: const [], subtotalMinor: 0, discountMinor: 0, totalMinor: 0, payments: [p]);
}

class _Left extends StatelessWidget {
  const _Left({required this.sale});
  final SaleRecord sale;

  @override
  Widget build(BuildContext context) => Text(
        tr('{0} can still go back.', [money(sale.refundableMinor)]),
        style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted),
      );
}

/// Refund's own key, shut with why when it cannot be pressed.
class _RefundKey extends ConsumerWidget {
  const _RefundKey({required this.sale, required this.state});
  final SaleRecord sale;
  final ({bool open, String? shut, String? note}) state;

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton.icon(
        key: const ValueKey('refund'),
        style: darkKey(context),
        onPressed: state.open ? () => startRefund(context, ref, sale: sale) : null,
        icon: Icon(state.note != null ? Icons.lock_rounded : Icons.undo_rounded),
        label: Text(state.shut ?? tr('Refund'), textAlign: TextAlign.center),
      );
}

Widget _where(BuildContext context, String words) => Text(
      words,
      style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted),
    );

/// The keys along the foot of a phone's receipt.
class _Keys extends ConsumerWidget {
  const _Keys({required this.sale});
  final SaleRecord sale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = _refundState(ref, sale);
    final keyed = state.open || state.shut != null;
    // Words on the two when Refund is not there to need the room.
    Widget key(String id, IconData icon, String words, VoidCallback press) => keyed
        ? Tooltip(
            message: words,
            child: OutlinedButton(
              key: ValueKey(id),
              style: plainKey(context).copyWith(
                minimumSize: const WidgetStatePropertyAll(Size(Tp.target, Tp.target)),
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              ),
              onPressed: press,
              child: Icon(icon, semanticLabel: words),
            ),
          )
        : Expanded(child: OutlinedButton.icon(key: ValueKey(id), style: plainKey(context), onPressed: press, icon: Icon(icon), label: Text(words)));
    return DecoratedBox(
      decoration: BoxDecoration(color: context.goCard, border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (state.note != null) ...[_where(context, state.note!), const SizedBox(height: 10)],
                Row(children: [
                  if (keyed) ...[Expanded(child: _RefundKey(sale: sale, state: state)), const SizedBox(width: 10)],
                  key('receipt-print', Icons.print_outlined, tr('Print again'), () => printReceipt(context, ref, sale, reprint: true)),
                  const SizedBox(width: 10),
                  key('receipt-email', Icons.mail_outline_rounded, tr('Email it'), () => emailReceipt(context, ref, sale.id)),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The chosen receipt beside the list, on an iPad.
class ReceiptPane extends ConsumerWidget {
  const ReceiptPane({super.key, required this.saleId});
  final String saleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:sale, :loading, :failed) = receiptNow(ref, saleId);
    if (sale == null) return ReceiptMissing(id: saleId, loading: loading, failed: failed);
    final paper = ReceiptPaper(sale: sale);
    final history = _History(sale: sale);
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 600 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.3)) {
        // An iPad held upright: the keys first, then the paper, with what has
        // happened to it under that, so the receipt is what is seen.
        final paired = MediaQuery.textScalerOf(context).scale(1) <= 1.15;
        return ListView(padding: const EdgeInsets.all(24), children: [_Beside(sale: sale, paired: paired), const SizedBox(height: 24), paper, const SizedBox(height: 24), history]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // A long receipt scrolls; its keys stay where they are.
        SizedBox(
          width: box.maxWidth >= 700 ? 396 : 336,
          child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(26, 22, 15, 40), child: paper),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(15, 22, 26, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_Beside(sale: sale), const SizedBox(height: 22), history]),
          ),
        ),
      ]);
    });
  }
}

/// What has happened to it, and what can still go back.
class _History extends StatelessWidget {
  const _History({required this.sale});
  final SaleRecord sale;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Card(padding: const EdgeInsets.all(18), child: _Happened(sale: sale)),
        if (sale.refundedMinor > 0 && sale.refundableMinor > 0) ...[const SizedBox(height: 22), _Left(sale: sale)],
      ]);
}

/// What it came to, and the keys.
class _Beside extends ConsumerWidget {
  const _Beside({required this.sale, this.paired = false});
  final SaleRecord sale;

  /// Print and Email on one line, where there is the width for both.
  final bool paired;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = receiptLetters(context);
    final state = _refundState(ref, sale);
    final print = OutlinedButton.icon(
      key: const ValueKey('receipt-print'),
      style: plainKey(context),
      onPressed: () => printReceipt(context, ref, sale, reprint: true),
      icon: const Icon(Icons.print_outlined),
      label: Text(tr('Print again')),
    );
    final email = OutlinedButton.icon(
      key: const ValueKey('receipt-email'),
      style: plainKey(context),
      onPressed: () => emailReceipt(context, ref, sale.id),
      icon: const Icon(Icons.mail_outline_rounded),
      label: Text(tr('Email it')),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(receiptTitle(sale), style: t.bodyMedium?.copyWith(fontSize: 15, color: context.goMuted)),
      Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(fit: BoxFit.scaleDown, child: Money(sale.totalMinor, style: t.displayMedium?.copyWith(fontSize: 44, height: 1.1, fontWeight: FontWeight.w800))),
      ),
      if (sale.refundedMinor > 0) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: ShapeDecoration(color: Tp.danger.withValues(alpha: 0.15), shape: const StadiumBorder()),
            child: Text(tr('{0} refunded', [money(sale.refundedMinor)]), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: refundInk(context))),
          ),
        ),
      ],
      const SizedBox(height: 22),
      if (state.open || state.shut != null) ...[_RefundKey(sale: sale, state: state), const SizedBox(height: 10)],
      if (state.note != null) ...[_where(context, state.note!), const SizedBox(height: 12)],
      if (paired)
        Row(children: [Expanded(child: print), const SizedBox(width: 10), Expanded(child: email)])
      else ...[
        print,
        const SizedBox(height: 10),
        email,
      ],
    ]);
  }
}
