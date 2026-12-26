/// The payments on an open bill, each to press, and the sheet that gives one
/// back (counter/data/give_back.dart): how much, how and when it was paid, why
/// it goes back, and a manager's PIN.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../counter/data/give_back.dart';
import '../../counter/ui/check_view.dart' show tenderLabel;
import '../../counter/ui/receipt_bits.dart';
import '../../counter/ui/receipt_page.dart' show whenSold;
import '../../counter/ui/receipt_view.dart' show askManager;
import '../../counter/ui/refund_page.dart' show MachineRefundPage, RefundRoute;
import '../../data/models.dart';
import '../../data/payloads.dart' show isTestTender;
import '../../data/session.dart';
import '../../payments/payment_service.dart' show PaymentOutcome;
import '../gateway_mark.dart' show CardGateway, cardGatewayProvider;
import '../theme.dart';
import 'open_bills.dart' show amberInk;
import 'reasons.dart';
import 'package:vesopa_go/l10n/tr.dart';

String _name(Tender t) => isTestTender(t) ? tr('Test card') : tenderLabel(t.kind);

/// One payment under "Paid so far", to press.
class PaymentRow extends ConsumerStatefulWidget {
  const PaymentRow({super.key, required this.billId, required this.payment});
  final String billId;
  final Tender payment;
  @override
  ConsumerState<PaymentRow> createState() => _PaymentRowState();
}

class _PaymentRowState extends ConsumerState<PaymentRow> {
  @override
  void initState() {
    super.initState();
    // The app was closed while it went back: looked up as the bill opens.
    if (widget.payment.back != null) {
      final giving = ref.read(giveBackProvider);
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(giving.check(widget.billId, widget.payment, ask: false)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final p = widget.payment;
    final unknown = p.back != null;
    final detail = [whenSold(p.at), if (p.clerk.trim().isNotEmpty) p.clerk.trim(), if (p.tipMinor > 0) tr('with {0} tip', [money(p.tipMinor)])].join(' · ');
    return Semantics(
      button: true,
      child: InkWell(
        key: ValueKey('payment-${p.id}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => openPayment(context, widget.billId, p),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              if (unknown) ...[Icon(Icons.help_rounded, size: 20, color: amberInk(context)), const SizedBox(width: 10)],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${_name(p)} ${money(p.amountMinor)}', style: t.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                  Text(unknown ? tr('We do not know yet if it went back') : detail, style: t.bodyMedium?.copyWith(color: unknown ? amberInk(context) : context.goMuted)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: context.goMuted),
            ]),
          ),
        ),
      ),
    );
  }
}

Future<void> openPayment(BuildContext context, String billId, Tender payment) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // Not dragged away while the money is going back.
      showDragHandle: false,
      enableDrag: false,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => GiveBackSheet(billId: billId, payment: payment),
    );

/// "Paid so far" on the sale screen: straight to the payment when there is only
/// one, or a list of them to choose from.
Future<void> openPaid(BuildContext context, Bill bill) async {
  if (bill.tenders.length == 1) return openPayment(context, bill.id, bill.tenders.single);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => Consumer(builder: (context, ref, _) {
      final paid = ref.watch(tapProvider.select((s) => s.bills[bill.id]?.tenders)) ?? const <Tender>[];
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Paid so far'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            for (final t in paid) PaymentRow(key: ValueKey('paid-${t.id}'), billId: bill.id, payment: t),
          ]),
        ),
      );
    }),
  );
}

/// Before more is taken on a bill: a payment that may have gone back is looked
/// at first, or the wrong amount is asked for. False when it is to be pressed
/// again, the bill having changed.
Future<bool> paymentsSettled(BuildContext context, WidgetRef ref, String billId) async {
  Bill? bill() => ref.read(tapProvider).bills[billId];
  final giving = ref.read(giveBackProvider);
  final due = bill()?.dueMinor;
  void say(String words) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(words)));
  for (final t in [...?bill()?.tenders.where((t) => t.back != null)]) {
    // Pressed again while it is looked up: the first press has the answer.
    if (giving.isRunning(t)) {
      say(tr('We do not know yet if it went back'));
      return false;
    }
    final end = await giving.check(billId, t, ask: false);
    if (!context.mounted) return false;
    if (end.given == true) say([tr('{0} given back', [money(t.totalMinor)]), if (bill() case final b?) tr('{0} left to pay', [money(b.dueMinor)])].join(' · '));
    if (end.given == null) await openPayment(context, billId, t);
    if (!context.mounted) return false;
  }
  return bill()?.dueMinor == due && !(bill()?.tenders.any((t) => t.back != null) ?? false);
}

class GiveBackSheet extends ConsumerStatefulWidget {
  const GiveBackSheet({super.key, required this.billId, required this.payment});
  final String billId;
  final Tender payment;
  @override
  ConsumerState<GiveBackSheet> createState() => _GiveBackSheetState();
}

class _GiveBackSheetState extends ConsumerState<GiveBackSheet> {
  Tender get _paid => widget.payment;
  late final ({List<BackWay> ways, String why}) _can;
  BackWay? _way;
  List<String> _reasons = const [];
  String? _reason;
  bool _busy = false;
  bool _given = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    final bill = ref.read(tapProvider).bills[widget.billId];
    _can = bill == null
        ? (ways: const [], why: tr('This bill is no longer open'))
        : backWays(bill, _paid, machine: ref.read(cardGatewayProvider) != CardGateway.stripe);
    _way = _can.ways.firstOrNull;
    unawaited(reasonsFor(ref, 'refund').then((r) {
      if (!mounted) return;
      setState(() {
        _reasons = r;
        _reason = r.firstOrNull;
      });
    }));
  }

  /// A manager first, then [go]; one press at a time.
  Future<void> _approved(String why, Future<BackEnd?> Function(String by) go) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    BackEnd? end;
    try {
      final by = await askManager(context, ref, why: why, permission: TillPermission.refund, say: (words) => _message = words);
      if (by != null) end = await go(by);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _given = end?.given == true;
          if (end != null) _message = end.message;
        });
      }
    }
  }

  Future<void> _give() {
    final giving = ref.read(giveBackProvider);
    final navigator = Navigator.of(context);
    return _approved(tr('Give back {0}', [money(_paid.totalMinor)]), (by) => giving.give(
          widget.billId, _paid,
          way: _way!, reason: _reason ?? tr('Refund'), by: by,
          onMachine: (back) => navigator.push<PaymentOutcome>(MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => MachineRefundPage(
              id: back.id, amountMinor: _paid.totalMinor, reason: back.reason, approvedBy: back.by, offBill: true,
              // Known to the back office by its own id alone.
              paymentId: const {'machine', 'tap'}.contains(_paid.kind) && !(_paid.reference ?? ':').contains(':') ? _paid.reference : null,
            ),
          )),
        ));
  }

  /// What became of it: asked again, or as a manager found it.
  Future<void> _check() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final end = await ref.read(giveBackProvider).check(widget.billId, _paid);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _given = end.given == true;
      _message = end.message ?? (end.given == null ? tr('Still not known. Look for it in your card account before you give anything back by hand.') : null);
    });
  }

  Future<void> _found(bool went) => _approved(went ? tr('It went back') : tr('It did not go back'), (by) async {
        final end = await ref.read(giveBackProvider).settle(widget.billId, _paid, went: went, by: by);
        return BackEnd(end.given, end.given! ? null : tr('The payment stays on the bill.'));
      });

  @override
  Widget build(BuildContext context) {
    final bill = ref.watch(tapProvider.select((s) => s.bills[widget.billId]));
    final now = bill?.tenders.where((t) => t.id == _paid.id).firstOrNull;
    final t = receiptLetters(context);
    final quiet = t.bodyLarge?.copyWith(color: context.goMuted);
    final amount = money(_paid.totalMinor);
    final unknown = now?.back != null && !_busy;
    final close = OutlinedButton(
      key: const ValueKey('give-back-close'),
      style: plainKey(context),
      onPressed: _busy ? null : () => Navigator.pop(context),
      child: Text(tr('Close')),
    );
    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_given) ...[
              Align(child: Icon(Icons.check_circle_rounded, size: 56, color: Tp.lime)),
              const SizedBox(height: 12),
              Text(_way == BackWay.test ? tr('Off the bill') : tr('{0} given back', [amount]), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                [
                  if (_way == BackWay.cash) tr('Give it to the customer from the drawer'),
                  if (bill != null) tr('{0} left to pay', [money(bill.dueMinor)]),
                ].join(' · '),
                textAlign: TextAlign.center,
                style: quiet,
              ),
              const SizedBox(height: 20),
              FilledButton(key: const ValueKey('give-back-done'), onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
            ] else ...[
              Text(tr('Give this payment back'), style: Theme.of(context).textTheme.titleLarge),
              Money(_paid.totalMinor, style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800)),
              Text([_name(_paid), whenSold(_paid.at), if (_paid.clerk.trim().isNotEmpty) _paid.clerk.trim()].join(' · '), style: quiet),
              if (_paid.tipMinor > 0) Text(tr('{0} of it is a tip, which goes back too.', [money(_paid.tipMinor)]), style: t.bodyLarge),
              const SizedBox(height: 16),
              ...now == null
                  ? [Text(tr('This payment is no longer on the bill.'), style: t.bodyLarge), const SizedBox(height: 16), close]
                  : unknown
                      ? _unknown(t, amount, close, machine: now.back!.machine)
                      : _can.ways.isEmpty
                          ? [Text(_can.why, style: t.bodyLarge), const SizedBox(height: 16), close]
                          : _ask(t, quiet, amount, close),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _said() => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(_message!, key: const ValueKey('give-back-said'), style: receiptLetters(context).bodyLarge?.copyWith(color: refundInk(context))),
      );

  List<Widget> _ask(TextTheme t, TextStyle? quiet, String amount, Widget close) => [
        if (_can.ways.length > 1) ...[
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final w in _can.ways)
              ChoicePill(
                key: ValueKey('give-back-${w.name}'),
                label: (w == BackWay.card ? RefundRoute.toCard : RefundRoute.machine).label,
                selected: _way == w,
                onTap: () => _busy ? null : setState(() => _way = w),
              ),
          ]),
          const SizedBox(height: 8),
        ],
        Text(
          switch (_way!) {
            BackWay.card => tr('It goes back to the card that paid. The customer does not need it here.'),
            BackWay.machine => tr('The customer holds their card to the card machine.'),
            BackWay.cash => tr('It comes from the drawer.'),
            BackWay.giftCard => tr('It goes back on the gift card.'),
            BackWay.test => tr('This was a test card. No money was taken, so none goes back: it only comes off the bill.'),
            BackWay.byHand => tr('This was taken on another card machine. Give it back on that machine first, then press the key here.'),
          },
          style: quiet,
        ),
        const SizedBox(height: 16),
        Text(tr('Why?'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          // The venue's own words; the built-in ones have their Welsh.
          for (final r in _reasons) ChoicePill(label: tr(r), selected: _reason == r, onTap: () => _busy ? null : setState(() => _reason = r)),
        ]),
        const SizedBox(height: 20),
        if (_message != null) _said(),
        FilledButton.icon(
          key: const ValueKey('give-back-go'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 58), backgroundColor: Color.lerp(Tp.danger, Colors.black, 0.18), foregroundColor: Colors.white),
          onPressed: _busy ? null : _give,
          icon: const Icon(Icons.undo_rounded),
          label: Text(
            _busy
                ? tr('Giving it back…')
                : _way == BackWay.test || _way == BackWay.byHand
                    ? tr('Take it off the bill')
                    : tr('Give back {0}', [amount]),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 10),
        close,
      ];

  List<Widget> _unknown(TextTheme t, String amount, Widget close, {required bool machine}) => [
        Text(tr('We do not know yet if {0} went back, so it is still on the bill. Check it before you try anything else.', [amount]),
            style: t.bodyLarge?.copyWith(color: amberInk(context), fontWeight: FontWeight.w600)),
        if (!machine) ...[
          const SizedBox(height: 6),
          Text(tr('Checking asks for the same refund: the customer gets the money back once only.'), style: t.bodyMedium?.copyWith(color: context.goMuted)),
        ],
        const SizedBox(height: 16),
        if (_message != null) _said(),
        FilledButton.icon(
          key: const ValueKey('give-back-check'),
          onPressed: _check,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(tr('Check the refund')),
        ),
        const SizedBox(height: 10),
        Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 4, children: [
          TextButton(key: const ValueKey('give-back-went'), onPressed: () => _found(true), child: Text(tr('It went back'))),
          TextButton(key: const ValueKey('give-back-stayed'), onPressed: () => _found(false), child: Text(tr('It did not go back'))),
        ]),
        const SizedBox(height: 10),
        close,
      ];
}
