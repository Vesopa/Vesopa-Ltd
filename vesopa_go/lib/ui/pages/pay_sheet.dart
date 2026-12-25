/// Paying: a tip if the venue offers them, then the phone is turned to the
/// customer and they tap -- or the venue's card machine, or cash. The bill is
/// settled on the server's confirmation only.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/constants.dart';
import '../../data/api.dart';
import '../../data/bill_math.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../payments/go_terminal.dart' show GoTerminalChoice, takeOnGoTerminal;
import '../../payments/payment_service.dart';
import '../../payments/stripe_machines.dart';
import '../../payments/stripe_tap.dart' show StripeTapToPay;
import '../../counter/data/lite_state.dart';
import '../../counter/ui/payment_tabs.dart' show canTapHere;
import '../../counter/ui/qr_pay_page.dart' show showQrPay;
import '../pay_motion.dart';
import '../theme.dart';
import '../gateway_mark.dart';
import 'package:vesopa_go/l10n/tr.dart';

class PaySheet extends ConsumerStatefulWidget {
  const PaySheet({super.key, required this.bill, required this.amountMinor, this.items = const {}});
  final Bill bill;
  final int amountMinor;
  final Map<String, int> items;
  @override
  ConsumerState<PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends ConsumerState<PaySheet> {
  double _tipPercent = 0;
  PayStep? _step;
  PaymentOutcome? _outcome;
  bool _closesBill = false;
  bool _cash = false;
  String _via = 'tap';

  int get _tip => tipPercent(widget.amountMinor, _tipPercent);

  @override
  void initState() {
    super.initState();
    // Vesopa Pay: is there a card machine Go can send a payment to? If not, no key for one.
    final s = ref.read(tapProvider);
    if (s.config.tapProvider != 'stripe' || s.demo) return;
    StripeMachines.refresh(ref.read(apiProvider)).then((_) {
      if (mounted) setState(() {});
    });
  }

  /// The ways this device can take a card, its own first, and none that leads
  /// nowhere (2026-12-25: an iPad was offered Tap to Pay, and a card machine
  /// the venue has not got, with no QR Pay beside them).
  List<({String via, IconData icon, String first, String label})> _ways(TapState s, LiteSettings settings) {
    final config = s.config;
    final tap = canTapHere(s);
    final chosen = tap && defaultTargetPlatform == TargetPlatform.iOS ? 'tap' : cardVia(settings, config);
    final machine = (
      via: 'machine',
      icon: Icons.point_of_sale_rounded,
      first: tr('Pay on the card machine'),
      label: tr('Card machine'),
    );
    final ways = [
      if (tap)
        (
          via: 'tap',
          icon: Icons.contactless_rounded,
          first: defaultTargetPlatform == TargetPlatform.iOS ? tapName() : tr('Tap to Pay on this device'),
          label: tapName(),
        ),
      if (!config.bdQrOnly && !(config.tapProvider == 'stripe' && GoTerminalChoice.current == null && StripeMachines.usable.value == false)) machine,
      if (config.bdQrOnly || config.qrPay.available) (via: 'qr', icon: Icons.qr_code_2_rounded, first: tr('QR Pay'), label: tr('QR Pay')),
    ];
    // Nothing at all: the machine's key, which says what the venue is missing.
    if (ways.isEmpty) return [machine];
    return [...ways.where((w) => w.via == chosen), ...ways.where((w) => w.via != chosen)];
  }

  void _take(String via) => via == 'qr' ? _qr() : _card(via);

  /// QR Pay: the customer scans the code and pays on their own phone.
  Future<void> _qr() async {
    _via = 'qr';
    final paid = await showQrPay(context, bill: widget.bill, amountMinor: widget.amountMinor + _tip);
    if (paid == null || !mounted) return;
    final id = 'qr-${paid.intentId}';
    setState(() => _outcome = PaymentOutcome(PayResult.paid, paymentId: id));
    HapticFeedback.heavyImpact();
    _settle('qr', id, reference: 'qr:${paid.intentId}');
  }

  Future<void> _card(String via) async {
    _via = via;
    final s = ref.read(tapProvider);
    final payments = ref.read(paymentsProvider);
    if (via == 'tap') {
      final manager = s.clerk?.can(TillPermission.isManager) ?? false;
      final why = payments is StripeTapToPay ? await payments.whyUnavailable(manager: manager) : await payments.whyUnavailable();
      if (why != null) {
        // On the sheet itself: a bar at the foot of the page is behind it.
        if (mounted) setState(() => _outcome = PaymentOutcome(PayResult.unavailable, message: why));
        return;
      }
    }
    setState(() {
      _step = PayStep.preparing;
      _outcome = null;
    });
    void onStep(PayStep st) => mounted ? setState(() => _step = st) : null;
    // Another device takes the cards for this one (Settings), as on the Pay page.
    final terminal = via == 'machine' ? GoTerminalChoice.current : null;
    final outcome = terminal != null
        ? await takeOnGoTerminal(ref.read(apiProvider),
            terminal: terminal,
            amountMinor: widget.amountMinor + _tip,
            from: ref.read(tapProvider.notifier).terminalLabel,
            billRef: widget.bill.id,
            clerk: s.clerk?.name,
            onStep: onStep)
        : await payments.take(
            amountMinor: widget.amountMinor,
            tipMinor: _tip,
            billRef: widget.bill.id,
            clerk: s.clerk?.name,
            via: via,
            onStep: onStep,
          );
    if (!mounted) return;
    setState(() {
      _outcome = outcome;
      _step = null;
    });
    if (outcome.paid) {
      HapticFeedback.heavyImpact();
      _settle(via, outcome.paymentId!, reference: outcome.paymentId);
    }
  }

  void _settle(String kind, String id, {String? reference}) {
    final s = ref.read(tapProvider);
    _closesBill = (s.bills[widget.bill.id]?.dueMinor ?? 0) - widget.amountMinor <= 0;
    ref.read(tapProvider.notifier).addTender(
          widget.bill.id,
          Tender(id: id, amountMinor: widget.amountMinor, tipMinor: kind == 'cash' ? 0 : _tip, kind: kind, at: DateTime.now(),
              clerk: s.clerk?.name ?? '', reference: reference),
          items: widget.items,
        );
  }

  Future<void> _receipt() async {
    final email = await showDialog<String>(
      context: context,
      builder: (c) {
        final ctl = TextEditingController();
        return AlertDialog(
          title: Text(tr('Email a receipt')),
          content: TextField(controller: ctl, keyboardType: TextInputType.emailAddress, autofocus: true, decoration: InputDecoration(labelText: tr('Email address'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(tr('Send'))),
          ],
        );
      },
    );
    if (email == null || email.isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (ref.read(tapProvider).demo) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Demo: a receipt would go to {0}', [email]))));
      return;
    }
    try {
      // The sale is the bill's own id; give the outbox a moment to deliver it.
      await Future<void>.delayed(const Duration(seconds: 2));
      await ref.read(apiProvider).emailReceipt(widget.bill.id, email);
      messenger.showSnackBar(SnackBar(content: Text(tr('Receipt sent to {0}', [email]))));
    } on TapApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final config = ref.watch(tapProvider.select((s) => s.config));
    final tip = _cash ? 0 : _tip;
    final total = widget.amountMinor + tip;
    final outcome = _outcome;

    if (outcome?.paid == true || _cash) {
      return _Result(
        icon: Icons.check_circle_rounded,
        colour: Tp.lime,
        title: _cash ? tr('Cash {0}', [money(widget.amountMinor)]) : tr('Paid {0}', [money(total)]),
        body: tip > 0 ? tr('Including a {0} tip. Thank you!', [money(tip)]) : tr('Thank you!'),
        badge: _cash || _via == 'qr' ? null : const GatewayBadge(),
        action: FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Done'))),
        secondary: _closesBill && config.receiptEmail
            ? OutlinedButton.icon(onPressed: _receipt, icon: const Icon(Icons.receipt_rounded), label: Text(tr('Email a receipt')))
            : null,
      );
    }

    // The card's turn: the same full-screen prompt as the counter's, on the
    // device's whole height (an iPad's sheet would otherwise sit in the middle).
    if (_step != null) {
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.92,
        child: Theme(data: Tp.theme(Brightness.dark), child: TapPrompt(amountMinor: total, step: _step!, onMachine: _via == 'machine')),
      );
    }
    if (_step != null) {
      final label = switch (_step!) {
        PayStep.preparing => tr('Getting ready…'),
        PayStep.activating => tr('Setting up Tap to Pay on this phone…'),
        PayStep.linking => tr('Linking the venue\'s account…'),
        PayStep.waitingForCard => tr('Hold the card or phone near the top of this phone'),
        PayStep.onMachine => tr('Follow the card machine'),
        PayStep.pin => tr('The customer is entering their PIN'),
        PayStep.signature => tr('Check the customer\'s signature'),
        PayStep.cancelling => tr('Cancelling on the card machine…'),
        PayStep.confirming => tr('Confirming with Dojo…'),
        PayStep.done => tr('Done'),
      };
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Money(total, style: t.displaySmall?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 28),
            _Pulse(active: _step == PayStep.waitingForCard),
            const SizedBox(height: 28),
            Text(label, textAlign: TextAlign.center, style: t.titleMedium),
            if (total > contactlessLimitMinor && _step == PayStep.waitingForCard)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Over £100: the card will ask for its PIN on this screen.'), style: t.bodySmall)),
          ]),
        ),
      );
    }

    final ways = _ways(ref.watch(tapProvider), ref.watch(liteSettingsProvider));
    final others = [
      for (final w in ways.skip(1)) OutlinedButton.icon(onPressed: () => _take(w.via), icon: Icon(w.icon), label: Text(w.label, textAlign: TextAlign.center)),
      if (config.allowCash)
        OutlinedButton.icon(
          onPressed: () {
            _settle('cash', DateTime.now().microsecondsSinceEpoch.toString());
            setState(() => _cash = true);
          },
          icon: const Icon(Icons.payments_rounded),
          label: Text(tr('Cash')),
        ),
    ];

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.bill.name, style: t.titleMedium),
          Money(total, style: t.displaySmall?.copyWith(fontWeight: FontWeight.w900)),
          if (config.tips) ...[
            const SizedBox(height: 16),
            Text(tr('Add a tip?'), style: t.titleSmall),
            const SizedBox(height: 8),
            Row(children: [
              for (final p in [0.0, ...config.tipPercents])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: ChoiceChip(
                      label: SizedBox(width: double.infinity, child: Text(p == 0 ? tr('No tip') : '${p % 1 == 0 ? p.toInt() : p}%', textAlign: TextAlign.center)),
                      selected: _tipPercent == p,
                      onSelected: (_) => setState(() => _tipPercent = p),
                    ),
                  ),
                ),
            ]),
          ],
          if (outcome != null) ...[
            const SizedBox(height: 16),
            Text(
              switch (outcome.result) {
                PayResult.declined => tr('Declined{0}. Try another card.', [outcome.message != null ? ': ${outcome.message}' : '']),
                PayResult.cancelled => tr('Cancelled. Nothing was taken.'),
                PayResult.uncertain => outcome.message ?? tr('Not sure yet.'),
                PayResult.unavailable => outcome.message ?? tr('Tap to Pay is not available.'),
                PayResult.paid => '',
              },
              style: t.bodyMedium?.copyWith(color: outcome.result == PayResult.uncertain ? Tp.amber : Tp.danger),
            ),
          ],
          const SizedBox(height: 20),
          // The venue's way for this device first, the others two by two.
          FilledButton.icon(
            onPressed: () => _take(ways.first.via),
            icon: Icon(ways.first.icon),
            label: Text(ways.first.first, textAlign: TextAlign.center),
          ),
          for (var i = 0; i < others.length; i += 2) ...[
            const SizedBox(height: 10),
            Row(children: [
              for (final (n, key) in others.skip(i).take(2).indexed) ...[if (n > 0) const SizedBox(width: 10), Expanded(child: key)],
            ]),
          ],
        ]),
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.icon, required this.colour, required this.title, required this.body, required this.action, this.secondary, this.badge});
  final IconData icon;
  final Color colour;
  final String title;
  final String body;
  final Widget action;
  final Widget? secondary;

  /// Which gateway took the card.
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Icon(icon, size: 88, color: colour),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Text(body, textAlign: TextAlign.center, style: t.bodyLarge),
          if (badge != null) ...[const SizedBox(height: 14), Center(child: badge!)],
          const SizedBox(height: 24),
          action,
          if (secondary != null) ...[const SizedBox(height: 10), secondary!],
        ]),
      ),
    );
  }
}

/// The contactless waves, breathing while the phone waits for a card.
class _Pulse extends StatefulWidget {
  const _Pulse({required this.active});
  final bool active;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations || !widget.active;
    return SizedBox.square(
      dimension: 160,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Stack(alignment: Alignment.center, children: [
          if (!still)
            for (final d in const [0.0, 0.5])
              Opacity(
                opacity: (1 - ((_c.value + d) % 1)).clamp(0, 1),
                child: Container(
                  width: 80 + 80 * ((_c.value + d) % 1),
                  height: 80 + 80 * ((_c.value + d) % 1),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Tp.lime, width: 3)),
                ),
              ),
          const TapMark(size: 84),
        ]),
      ),
    );
  }
}
