/// Giving money back, in three steps (owner's design, 2026-12-24): what is
/// coming back, how and why, and done. A full page on a phone, a dialog the
/// width of a phone on an iPad.
///
/// A refund needs a manager. A card sale is refunded to the card through Dojo
/// or Teya (which writes the venue's card log), or on the card machine; a cash
/// sale from the drawer. Either way it goes to the back office as the till's
/// own refund event against its receipt, so it is on the Z beside the voids,
/// never taken off the takings, and no till offers the same money twice.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/payments/payment_check.dart' show answerLost;
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/ui/adaptive.dart';
import 'package:vesopa_go/ui/gateway_mark.dart' show CardGateway, cardGatewayProvider;
import 'package:vesopa_go/ui/pages/card_machine_page.dart' show deviceMachine;
import 'package:vesopa_go/ui/pages/reasons.dart' show reasonsFor;
import 'package:vesopa_go/ui/theme.dart';

import '../data/journal.dart';
import '../data/receipts.dart';
import 'card_pay_screen.dart';
import 'receipt_bits.dart';
import 'receipt_print.dart';
import 'receipt_view.dart';

/// How money goes back: the till's three routes (vesopa_epos
/// dojo_refund.dart DojoRefundRoute), plus the drawer.
enum RefundRoute {
  toCard(Icons.credit_card_rounded),
  machine(Icons.point_of_sale_rounded),
  cash(Icons.payments_rounded);

  const RefundRoute(this.icon);
  final IconData icon;

  String get label => switch (this) {
        toCard => tr('To the same card'),
        machine => tr('On the card machine'),
        cash => tr('Cash'),
      };

  String get detail => switch (this) {
        toCard => tr('The customer does not need it here'),
        machine => tr('They hold their card to it'),
        cash => tr('From the drawer'),
      };
}

/// What the manager chose.
class RefundPlan {
  const RefundPlan({required this.amountMinor, required this.reason, required this.route, this.items = '', this.lines = const {}});
  final int amountMinor;
  final String reason;
  final RefundRoute route;

  /// "2× Burger, 1× Chips" when refunded by item; empty for an amount.
  final String items;

  /// Which of the sale's lines go back, and how many of each.
  final Map<int, int> lines;
}

/// The routes open for [sale]: back to the card only for a card payment
/// Dojo, Teya or Stripe can find; the card machine for any amount (RF-03),
/// where the venue has one: Stripe gives money back only to the card that paid.
List<RefundRoute> refundRoutesFor(SaleRecord? sale, {bool machine = true}) {
  final ref = sale?.cardPayment?.reference ?? '';
  final online = ref.isNotEmpty && !ref.startsWith('manual:') && !ref.startsWith('test:') && !ref.startsWith('qr:');
  return [if (online) RefundRoute.toCard, if (machine) RefundRoute.machine, RefundRoute.cash];
}

/// Why [plan] cannot be given on [sale] as it stands now; null when it can.
String? refundRefusal(SaleRecord sale, RefundPlan plan) {
  final left = sale.refundableMinor < 0 ? 0 : sale.refundableMinor;
  if (left == 0) return tr('This receipt has already been refunded in full.');
  if (plan.amountMinor > left) return tr('Only {0} can still go back on this receipt.', [money(left)]);
  final items = itemsLeft(sale);
  for (final e in plan.lines.entries) {
    if (e.key < items.length && e.value > items[e.key]) return tr('{0} has already been refunded.', [sale.lines[e.key].name]);
  }
  return null;
}

/// [sale] with every refund the back office knows of by now. A sale of this
/// device's own still goes back with no connection, as it always has; one from
/// another till does not, because only the back office knows what is left on it.
Future<SaleRecord> _asItStands(TapApi api, SaleRecord sale) async {
  try {
    final now = await fetchReceipt(api, sale.id).timeout(Duration(seconds: sale.fromServer ? 20 : 4));
    if (now != null) return sale.fromServer ? withGiven(now, sale.refunds) : mergeSale(sale, now);
  } catch (_) {
    if (sale.fromServer) rethrow;
  }
  return sale;
}

/// Carry out [plan]: on the card (Dojo or Teya), on the venue's card machine
/// (followed like a sale: prompts, signature, cancel), or from the drawer.
/// Then the till's refund event, for the Z. Null, with the reason on a snack
/// bar, when nothing went back.
Future<Refund?> runRefund(BuildContext context, WidgetRef ref, RefundPlan plan, {SaleRecord? sale, required String manager}) async {
  final messenger = ScaffoldMessenger.of(context);
  final s = ref.read(tapProvider);
  final api = ref.read(apiProvider);
  final session = ref.read(tapProvider.notifier);
  final journal = ref.read(journalProvider.notifier);
  void say(String words) => messenger.showSnackBar(SnackBar(content: Text(words)));

  // Another till may have given it back since this receipt was opened.
  if (sale != null && !s.demo) {
    try {
      final refused = refundRefusal(await _asItStands(api, sale), plan);
      if (refused != null) {
        say(refused);
        return null;
      }
    } catch (e) {
      say(tr('The refund did not go through: {0}', [e is TapApiError ? e.message : tr('No connection to Vesopa. Check the wifi or mobile data.')]));
      return null;
    }
    if (!context.mounted) return null;
  }

  final card = sale?.cardPayment;
  final reason = plan.items.isEmpty ? plan.reason : '${plan.reason}: ${plan.items}';
  switch (plan.route) {
    case RefundRoute.toCard:
      if (!s.demo) {
        final reference = card!.reference!;
        try {
          if (reference.startsWith('pocket:')) {
            // Taken on a Dojo Pocket, which Go no longer drives (2026-11-18):
            // the refund is done in Dojo's own app on the Pocket.
            say(tr('This was paid on a Dojo Pocket. Refund it in the Dojo app on the Pocket.'));
            return null;
          } else {
            await api.refund(reference, amountMinor: plan.amountMinor, approvedBy: manager, reason: reason, attempt: '${sale?.refundedMinor ?? 0}-${plan.amountMinor}');
            session.refunded(reference, (sale?.refundedMinor ?? 0) + plan.amountMinor);
          }
        } on TapApiError catch (e) {
          say(tr('The refund did not go through: {0}', [e.message]));
          return null;
        }
      }
    case RefundRoute.machine:
      final linkedTo = card != null && (card.kind == 'machine' || card.kind == 'tap') && !(card.reference ?? '').contains(':') ? card.reference : null;
      final outcome = await Navigator.of(context).push<PaymentOutcome>(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MachineRefundPage(amountMinor: plan.amountMinor, reason: reason, approvedBy: manager, paymentId: linkedTo, billRef: sale?.id),
      ));
      if (outcome == null || !outcome.paid) return null;
      if (linkedTo != null) session.refunded(linkedTo, (sale?.refundedMinor ?? 0) + plan.amountMinor);
    case RefundRoute.cash:
      break;
  }
  final refund = Refund(
    id: const Uuid().v4(),
    amountMinor: plan.amountMinor,
    kind: plan.route == RefundRoute.cash ? 'cash' : 'card',
    reason: reason,
    by: manager,
    at: DateTime.now(),
    lines: plan.lines,
  );
  // The lines that have gone back whole, for the till's refund screen.
  final lineNos = sale == null ? const <int>[] : lineNumbers(sale, plan.lines);
  if (sale != null) journal.addRefund(sale.id, refund);
  // The till's own refund event (vesopa_server /till/events), for the Z.
  await session.queue('/till/events', {
    'id': refund.id,
    'office': s.venue?.office,
    'kind': 'refund',
    'amount_minor': plan.amountMinor,
    'note': sale == null ? 'No receipt (${plan.route.name})' : 'Receipt ${sale.label} (${plan.route.name})',
    'reason': reason,
    'staff_name': manager,
    'terminal': session.terminalName,
    'order_id': ?sale?.id,
    if (lineNos.isNotEmpty) 'line_nos': lineNos,
    'at': refund.at.toUtc().toIso8601String(),
  });
  return refund;
}

/// A manager's approval, then the three steps. For [sale], or with no receipt:
/// any amount, on the card machine or from the drawer.
Future<void> startRefund(BuildContext context, WidgetRef ref, {SaleRecord? sale}) async {
  final manager = await askManager(context, ref,
      why: sale == null ? tr('Refund without a receipt') : tr('Refund receipt {0}', [sale.label]), permission: TillPermission.refund);
  if (manager == null || !context.mounted) return;
  final reasons = await reasonsFor(ref, 'refund');
  if (!context.mounted) return;
  // A Bangladesh venue takes no cards: what goes back there is cash.
  final sheet = RefundSheet(sale: sale, reasons: reasons, manager: manager, cashOnly: ref.read(tapProvider).config.bangladesh);
  if (MediaQuery.sizeOf(context).shortestSide < 600) {
    await Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => sheet));
  } else {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 430, maxHeight: 860), child: sheet),
      ),
    );
  }
}

enum _What { items, everything, amount }

/// The refund: what, how and why, done.
class RefundSheet extends StatelessWidget {
  const RefundSheet({super.key, this.sale, required this.reasons, required this.manager, this.cashOnly = false, this.run});

  /// Null for a refund with no receipt: any amount, on the machine or in cash.
  final SaleRecord? sale;
  final List<String> reasons;

  /// Who approved it.
  final String manager;

  /// Only from the drawer (a Bangladesh venue: no card refunds).
  final bool cashOnly;

  /// Gives the money back; [runRefund] unless a test looks at the plan.
  final Future<Refund?> Function(BuildContext context, RefundPlan plan)? run;

  // Its own messenger, so what went wrong shows on the dialog, not under it.
  @override
  Widget build(BuildContext context) => ScaffoldMessenger(child: _RefundSteps(this));
}

class _RefundSteps extends ConsumerStatefulWidget {
  const _RefundSteps(this.w);
  final RefundSheet w;
  @override
  ConsumerState<_RefundSteps> createState() => _RefundStepsState();
}

class _RefundStepsState extends ConsumerState<_RefundSteps> {
  int _step = 0;
  bool _busy = false;
  Refund? _given;
  final _amount = TextEditingController();
  final _scroll = ScrollController();

  SaleRecord? get _sale => widget.w.sale;
  late final List<int> _left = _sale == null ? const [] : itemsLeft(_sale!);
  late final List<int> _picked = [
    // The only thing on the receipt is what is coming back.
    for (final n in _left) _left.fold(0, (a, b) => a + b) == 1 ? n : 0,
  ];
  late _What _what = _left.any((n) => n > 0) ? _What.items : _What.amount;
  late String _reason = widget.w.reasons.isEmpty ? tr('Refund') : widget.w.reasons.first;
  late final List<RefundRoute> _routes = widget.w.cashOnly ? const [RefundRoute.cash] : refundRoutesFor(_sale, machine: ref.read(cardGatewayProvider) != CardGateway.stripe);
  late RefundRoute _route = _sale?.cardPayment == null ? RefundRoute.cash : _routes.first;

  /// The most this refund can be.
  int get _most => _sale == null ? 1000000 : (_sale!.refundableMinor < 0 ? 0 : _sale!.refundableMinor);
  int get _typed => ((double.tryParse(_amount.text.trim().replaceAll(',', '.').replaceAll(moneySymbol, '')) ?? 0) * 100).round();
  int get _minor => switch (_what) {
        _What.items => itemsMinor(_sale!, _picked),
        _What.everything => _most,
        _What.amount => _typed,
      };
  bool get _ok => _minor > 0 && _minor <= _most;

  /// Too much for the card that paid (a bill split between cash and card).
  bool _tooMuch(RefundRoute r) => r == RefundRoute.toCard && _minor > cardLeft(_sale!);

  Map<int, int> get _lines => switch (_what) {
        _What.items => {for (final (i, n) in _picked.indexed) if (n > 0) i: n},
        _What.everything => {for (final (i, n) in _left.indexed) if (n > 0) i: n},
        _What.amount => const {},
      };

  /// "2 Flat white, 1 Toastie", or with [sign] as the back office keeps it.
  String _itemWords({String sign = ''}) =>
      _what != _What.items ? '' : [for (final e in _lines.entries) '${e.value}$sign ${_sale!.lines[e.key].name}'].join(', ');

  @override
  void dispose() {
    _amount.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _go(int step) {
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _step = step;
      if (_tooMuch(_route)) _route = _routes.firstWhere((r) => !_tooMuch(r));
    });
  }

  Future<void> _refund() async {
    if (_busy) return;
    setState(() => _busy = true);
    final plan = RefundPlan(amountMinor: _minor, reason: _reason, route: _route, items: _itemWords(sign: '×'), lines: _lines);
    Refund? given;
    try {
      given = await (widget.w.run?.call(context, plan) ?? runRefund(context, ref, plan, sale: _sale, manager: widget.w.manager));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _given = given;
        });
        if (_sale != null) {
          ref.invalidate(serverReceiptProvider(_sale!.id));
          ref.invalidate(serverDayProvider);
        }
        if (given != null) _go(2);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final done = _step == 2;
    return PopScope(
      canPop: !_busy && _step != 1,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy && _step == 1) _go(0);
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          toolbarHeight: 60,
          leading: done
              ? null
              : IconButton(
                  tooltip: tr('Back'),
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
                ),
          titleSpacing: 6,
          title: done
              ? null
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_sale == null ? tr('Refund without a receipt') : tr('Refund receipt {0}', [_sale!.label]), style: receiptHeading(context)),
                ),
        ),
        body: LayoutBuilder(builder: (context, box) {
          final low = box.maxHeight < 420;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _progress(),
            Expanded(
              child: done
                  ? _doneBody(low)
                  : SingleChildScrollView(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(18, low ? 8 : 16, 18, 22),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _step == 0 ? _whatBody() : _howBody()),
                    ),
            ),
            switch (_step) { 0 => _whatFoot(low), 1 => _howFoot(low), _ => _doneFoot(low) },
          ]);
        }),
      ),
    );
  }

  Widget _progress() => Semantics(
        label: tr('Step {0} of {1}', [_step + 1, 3]),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
          child: Row(children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 5,
                  decoration: BoxDecoration(color: i <= _step ? context.goLimeInk : context.goLine, borderRadius: BorderRadius.circular(3)),
                ),
              ),
            ],
          ]),
        ),
      );

  Widget _heading(String text) => Text(text, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 26, fontWeight: FontWeight.w800, height: 1.15));

  /// The foot of a step: words, then its key. On a screen lying down, or with
  /// the keyboard up, side by side, to leave the page its room.
  Widget _foot({required Widget words, required Widget button, required bool low}) => DecoratedBox(
        decoration: BoxDecoration(color: context.goCard, border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, low ? 8 : 14, 16, low ? 8 : 16),
            child: low
                ? Row(children: [Expanded(child: words), const SizedBox(width: 12), Expanded(child: button)])
                : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [words, const SizedBox(height: 12), button]),
          ),
        ),
      );

  // ---- 1. What is coming back ------------------------------------------------

  List<Widget> _whatBody() {
    final muted = receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted);
    return [
      _heading(tr('What is coming back?')),
      const SizedBox(height: 14),
      if (_sale != null) ...[
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (_left.any((n) => n > 0))
            ChoicePill(key: const ValueKey('refund-items'), label: tr('Items'), selected: _what == _What.items, onTap: () => setState(() => _what = _What.items)),
          ChoicePill(key: const ValueKey('refund-everything'), label: tr('Everything'), selected: _what == _What.everything, onTap: () => setState(() => _what = _What.everything)),
          ChoicePill(key: const ValueKey('refund-amount'), label: tr('An amount'), selected: _what == _What.amount, onTap: () => setState(() => _what = _What.amount)),
        ]),
        const SizedBox(height: 14),
      ],
      switch (_what) {
        _What.items => Column(children: [for (var i = 0; i < _sale!.lines.length; i++) _item(i)]),
        _What.everything => const SizedBox.shrink(),
        _What.amount => Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: TextField(
              key: const ValueKey('refund-minor'),
              controller: _amount,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontFeatures: Tp.tabular),
              decoration: InputDecoration(
                labelText: tr('Amount'),
                prefixText: '$moneySymbol ',
                errorText: _typed > _most ? tr('Only {0} can go back.', [money(_most)]) : null,
                errorMaxLines: 3,
              ),
            ),
          ),
      },
      if (_sale != null) Text(tr('Up to {0} can go back.', [money(_most)]), style: muted),
    ];
  }

  Widget _item(int i) {
    final line = _sale!.lines[i];
    final t = receiptLetters(context);
    final each = (lineValues(_sale!)[i] / line.quantity).round();
    final back = line.quantity - _left[i];
    final gone = _left[i] <= 0;
    final on = _picked[i] > 0;
    Widget step(IconData icon, String key, String tip, VoidCallback? press) => IconButton.outlined(
          key: ValueKey('refund-$key-$i'),
          tooltip: tip,
          style: IconButton.styleFrom(
            fixedSize: const Size(48, 48),
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant, width: 1.5),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
          ),
          onPressed: press,
          icon: Icon(icon),
        );
    final words = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(line.name, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700, color: gone ? context.goMuted : null)),
      Text(
        [
          line.quantity > 1 ? tr('{0} each', [money(each)]) : money(each),
          tr('{0} sold', [line.quantity]),
          if (gone) tr('already back') else if (back > 0) tr('{0} already back', [back]),
        ].join(' · '),
        style: t.bodyMedium?.copyWith(color: context.goMuted),
      ),
    ]);
    // Already given back: said, and not offered again.
    final keys = gone
        ? null
        : Row(mainAxisSize: MainAxisSize.min, children: [
            step(Icons.remove_rounded, 'fewer', tr('One fewer {0}', [line.name]), _picked[i] == 0 ? null : () => setState(() => _picked[i]--)),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 40),
              child: Text('${_picked[i]}', textAlign: TextAlign.center, style: t.titleLarge?.copyWith(fontSize: 19, fontWeight: FontWeight.w800, fontFeatures: Tp.tabular)),
            ),
            step(Icons.add_rounded, 'more', tr('One more {0}', [line.name]), _picked[i] >= _left[i] ? null : () => setState(() => _picked[i]++)),
          ]);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(
        color: context.goCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: on ? Tp.lime : context.goCard, width: 2),
      ),
      child: LayoutBuilder(
        // Large letters on a small phone: the keys go under the name.
        builder: (context, box) => box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 230 && keys != null
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [words, const SizedBox(height: 8), Align(alignment: Alignment.centerRight, child: keys)])
            : Row(children: [Expanded(child: words), const SizedBox(width: 10), ?keys]),
      ),
    );
  }

  Widget _whatFoot(bool low) {
    final t = receiptLetters(context);
    final n = _picked.fold(0, (a, b) => a + b);
    final style = t.bodyLarge?.copyWith(fontSize: 18);
    return _foot(
      low: low,
      words: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
        Text(
          switch (_what) {
            _What.items => n == 1 ? tr('1 item') : tr('{0} items', [n]),
            _What.everything => tr('Everything'),
            _What.amount => tr('An amount'),
          },
          style: style,
        ),
        Text(money(_minor), style: style?.copyWith(fontWeight: FontWeight.w800, fontFeatures: Tp.tabular)),
      ]),
      button: FilledButton.icon(
        key: const ValueKey('refund-next'),
        style: FilledButton.styleFrom(minimumSize: const Size(48, 58)),
        onPressed: _ok ? () => _go(1) : null,
        icon: const Icon(Icons.chevron_right_rounded),
        label: Text(tr('Next')),
      ),
    );
  }

  // ---- 2. How, and why ---------------------------------------------------------

  List<Widget> _howBody() => [
        _heading(tr('How does it go back?')),
        const SizedBox(height: 12),
        for (final r in _routes) _routeCard(r),
        const SizedBox(height: 12),
        Text(tr('Why?'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 20)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          // The venue's own words; the built-in ones have their Welsh.
          for (final r in widget.w.reasons) ChoicePill(label: tr(r), selected: _reason == r, onTap: () => setState(() => _reason = r)),
        ]),
      ];

  Widget _routeCard(RefundRoute r) {
    final t = receiptLetters(context);
    final on = _route == r;
    final shut = _tooMuch(r);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        selected: on,
        enabled: !shut,
        child: Material(
          color: context.goCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: on ? Tp.lime : Theme.of(context).colorScheme.outlineVariant, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('refund-route-${r.name}'),
            onTap: shut || _busy ? null : () => setState(() => _route = r),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: on ? chosenTint(context) : context.goRaised, borderRadius: BorderRadius.circular(13)),
                  child: Icon(r.icon, size: 22, color: shut ? context.goMuted : Theme.of(context).colorScheme.onSurface),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.label, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700, color: shut ? context.goMuted : null)),
                    Text(shut ? tr('Only {0} can go back to this card', [money(cardLeft(_sale!))]) : r.detail, style: t.bodyMedium?.copyWith(color: context.goMuted)),
                  ]),
                ),
                if (on) Icon(Icons.check_rounded, color: context.goLimeInk, size: 26),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _howFoot(bool low) {
    final args = [money(_minor), widget.w.manager];
    return _foot(
      low: low,
      words: Text(
        switch (_route) {
          RefundRoute.toCard => tr('{0} to the card that paid. {1} approves it.', args),
          RefundRoute.machine => tr('{0} on the card machine. {1} approves it.', args),
          RefundRoute.cash => tr('{0} from the drawer. {1} approves it.', args),
        },
        style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted),
      ),
      button: FilledButton.icon(
        key: const ValueKey('refund-go'),
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 58),
          backgroundColor: Color.lerp(Tp.danger, Colors.black, 0.18),
          foregroundColor: Colors.white,
        ),
        onPressed: _busy || !_ok ? null : _refund,
        icon: const Icon(Icons.undo_rounded),
        label: Text(_busy ? tr('Refunding…') : tr('Refund {0}', [money(_minor)])),
      ),
    );
  }

  // ---- 3. Done -----------------------------------------------------------------

  Widget _doneBody(bool low) {
    final t = receiptLetters(context);
    final given = _given!;
    final quiet = t.bodyLarge?.copyWith(fontSize: 18, color: context.goMuted);
    final items = _itemWords();
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 16),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                width: low ? 64 : 112,
                height: low ? 64 : 112,
                decoration: BoxDecoration(color: Tp.lime, shape: BoxShape.circle),
                child: Icon(Icons.check_rounded, size: low ? 38 : 64, color: Tp.onLime),
              ),
              SizedBox(height: low ? 10 : 24),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(tr('{0} refunded', [money(given.amountMinor)]), style: t.displaySmall?.copyWith(fontSize: 40, height: 1.1, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 14),
              Text(
                switch (_route) {
                  RefundRoute.toCard => tr('Back to the card that paid'),
                  RefundRoute.machine => tr('Back on the card machine'),
                  RefundRoute.cash => tr('Give it to the customer from the drawer'),
                },
                textAlign: TextAlign.center,
                style: quiet,
              ),
              Text(
                [if (_what == _What.everything) tr('Everything') else if (items.isNotEmpty) items, tr(_reason)].join(' · '),
                textAlign: TextAlign.center,
                style: quiet,
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _doneFoot(bool low) {
    final sale = _sale;
    final print = OutlinedButton.icon(
      key: const ValueKey('refund-print'),
      style: plainKey(context),
      onPressed: () => sale == null
          ? printRefund(context, ref, _given!, machine: _route == RefundRoute.machine)
          : printReceipt(context, ref, sale.withRefund(_given!)),
      icon: const Icon(Icons.print_outlined),
      label: Text(tr('Print')),
    );
    final done = FilledButton(
      key: const ValueKey('refund-done'),
      style: FilledButton.styleFrom(minimumSize: const Size(48, 58)),
      onPressed: () => Navigator.of(context).pop(),
      child: Text(tr('Done')),
    );
    final keys = [
      Expanded(child: print),
      // A receipt to email needs a sale in the back office.
      if (sale != null) ...[
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey('refund-email'),
            style: plainKey(context),
            onPressed: () => emailReceipt(context, ref, sale.id),
            icon: const Icon(Icons.mail_outline_rounded),
            label: Text(tr('Email')),
          ),
        ),
      ],
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, low ? 8 : 20),
        child: low
            ? Row(children: [...keys, const SizedBox(width: 10), Expanded(child: done)])
            : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [Row(children: keys), const SizedBox(height: 10), done]),
      ),
    );
  }
}

/// A refund on the venue's card machine, shown as a card payment is: the
/// machine's prompts as steps, the clerk's signature check, and Cancel.
class MachineRefundPage extends ConsumerStatefulWidget {
  const MachineRefundPage({super.key, required this.amountMinor, required this.reason, required this.approvedBy, this.paymentId, this.billRef, this.id, this.offBill = false});
  final int amountMinor;
  final String reason;
  final String approvedBy;
  final String? paymentId;
  final String? billRef;

  /// The id to ask for it with, where somebody has to look it up later.
  final String? id;

  /// Off a bill that is still open (give_back.dart).
  final bool offBill;
  @override
  ConsumerState<MachineRefundPage> createState() => _MachineRefundPageState();
}

class _MachineRefundPageState extends ConsumerState<MachineRefundPage> {
  PayStep _step = PayStep.preparing;
  PaymentOutcome? _result;
  bool _cancelling = false;
  late final PayControl _control = PayControl(checkSignature: _checkSignature)
    ..onCancelRefused = () {
      if (!mounted) return;
      setState(() => _cancelling = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('The card is already in. Wait for the card machine to finish.'))));
    };

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<bool> _checkSignature() async {
    final ok = await showAdaptiveDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog.adaptive(
        title: Text(tr('Check the signature')),
        content: Text(tr('Compare the customer\'s signature on the card machine\'s slip with the one on the back of their card.')),
        actions: [
          adaptiveAction(c, label: tr('Decline'), destructive: true, onPressed: () => Navigator.pop(c, false)),
          adaptiveAction(c, label: tr('Accept'), primary: true, onPressed: () => Navigator.pop(c, true)),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _run() async {
    final s = ref.read(tapProvider);
    PaymentOutcome outcome;
    if (s.demo) {
      for (final st in const [PayStep.onMachine, PayStep.pin, PayStep.confirming]) {
        if (!mounted) return;
        setState(() => _step = st);
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (_control.cancelRequested) break;
      }
      outcome = PaymentOutcome(_control.cancelRequested ? PayResult.cancelled : PayResult.paid, paymentId: 'demo');
    } else {
      final api = ref.read(apiProvider);
      final id = widget.id ?? const Uuid().v4();
      try {
        await api.startMachineRefund(
          id: id,
          amountMinor: widget.amountMinor,
          approvedBy: widget.approvedBy,
          reason: widget.reason,
          paymentId: widget.paymentId,
          billRef: widget.billRef,
          terminalId: await deviceMachine(),
          offBill: widget.offBill,
        );
        if (mounted) setState(() => _step = PayStep.onMachine);
        outcome = await followMachine(
          id: id,
          poll: () => api.machineRefund(id),
          cancel: () => api.cancelMachineRefund(id),
          answer: (ok) => api.answerRefundSignature(id, accepted: ok),
          onStep: (st) => mounted ? setState(() => _step = st) : null,
          control: _control,
        );
      } on TapApiError catch (e) {
        // With no answer the machine may have been asked all the same.
        outcome = PaymentOutcome(widget.offBill && answerLost(e) ? PayResult.uncertain : PayResult.unavailable, message: e.message);
      }
    }
    if (!mounted) return;
    if (outcome.paid) {
      setState(() => _step = PayStep.done);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (mounted) Navigator.pop(context, outcome);
      return;
    }
    setState(() {
      _result = outcome;
      _cancelling = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mapped = cardStepOf(_step, machine: true);
    final r = _result;
    return Theme(
      data: Tp.theme(Brightness.dark, font: Theme.of(context).textTheme.bodyMedium?.fontFamily),
      child: CardPayScreen(
        amountMinor: widget.amountMinor,
        heading: widget.paymentId == null ? tr('Refund on the card machine') : tr('Refund to the card'),
        step: mapped.step,
        detail: _step == PayStep.onMachine ? tr('Ask the customer to present their card on the card machine') : mapped.detail,
        device: tr("The venue's card machine"),
        machine: true,
        result: r == null ? null : (r.result == PayResult.declined ? PaymentOutcome(PayResult.declined, message: r.message == 'Declined' ? tr('The refund was declined. Nothing went back.') : r.message) : r),
        actions: [
          if (r != null) (icon: Icons.close_rounded, label: tr('Close'), onPressed: () => Navigator.pop(context, r), primary: true),
        ],
        onCancel: r == null && const {PayStep.onMachine, PayStep.pin, PayStep.cancelling}.contains(_step)
            ? () {
                _control.cancel();
                setState(() => _cancelling = true);
              }
            : null,
        cancelling: _cancelling,
      ),
    );
  }
}
