/// Type an amount: the raffle, a deposit, the thing not on the menu. It goes
/// on the sale like any item, so it is paid, reported and refunded the same.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../../data/session.dart';
import '../../ui/pages/give_back_sheet.dart' show paymentsSettled;
import '../data/lite_state.dart';
import 'pay_page.dart';
import 'package:vesopa_go/l10n/tr.dart';

class QuickSalePage extends ConsumerStatefulWidget {
  const QuickSalePage({super.key, this.onAdded, this.qr = false, this.terminal = false, this.tips});

  /// A Card terminal's standalone payment (2026-12-15): its own one-line sale,
  /// card only, never mixed with a sale left open on this device.
  final bool terminal;

  /// The terminal's tip setting (back office), passed to the pay screen.
  final bool? tips;

  /// Back to the sale screen after "Add to sale".
  final VoidCallback? onAdded;

  /// Show pay QR (the Home of a venue with no products, 2026-12-12): the
  /// amount goes straight to the QR Pay screen for the customer to scan.
  final bool qr;
  @override
  ConsumerState<QuickSalePage> createState() => _QuickSalePageState();
}

class _QuickSalePageState extends ConsumerState<QuickSalePage> {
  int _minor = 0;

  void _press(String k) {
    HapticFeedback.selectionClick();
    setState(() {
      if (k == '⌫') {
        _minor ~/= 10;
      } else if (k == '00') {
        if (_minor < 100000) _minor *= 100;
      } else if (_minor < 1000000) {
        _minor = _minor * 10 + int.parse(k);
      }
    });
  }

  String _add() {
    if (widget.terminal) {
      final session = ref.read(tapProvider.notifier);
      final bill = session.openTab('Card payment');
      session.addLine(bill.id, Product(id: 'terminal', name: 'Card payment', priceMinor: _minor, category: 'quick'));
      setState(() => _minor = 0);
      return bill.id;
    }
    final id = ref.read(currentSaleProvider.notifier).add(
          Product(id: 'quick', name: 'Quick sale', priceMinor: _minor, category: 'quick'),
        );
    setState(() => _minor = 0);
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              const Spacer(),
              Money(_minor, style: t.displayMedium?.copyWith(fontWeight: FontWeight.w900)),
              const Spacer(),
              for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9'], ['00', '0', '⌫']])
                Row(children: [
                  for (final k in row)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: SizedBox(
                          height: 60,
                          child: Material(
                            color: Theme.of(context).colorScheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              key: ValueKey('qs-$k'),
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => _press(k),
                              child: Center(child: Text(k, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700))),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]),
              const SizedBox(height: 12),
              Row(children: [
                if (!widget.qr && !widget.terminal) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: _minor == 0
                        ? null
                        : () {
                            _add();
                            widget.onAdded?.call();
                          },
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Add to sale'), maxLines: 1, softWrap: false)),
                  ),
                ),
                const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('qs-charge'),
                    onPressed: _minor == 0
                        ? null
                        : () async {
                            // A payment on the sale it goes on may have gone back.
                            final sale = widget.terminal ? null : ref.read(currentSaleProvider);
                            if (sale != null && (!await paymentsSettled(context, ref, sale) || !context.mounted)) return;
                            final id = _add();
                            final session = ref.read(tapProvider.notifier);
                            await Navigator.of(context).push(MaterialPageRoute<void>(
                                builder: (_) => PayPage(billId: id, startQr: widget.qr, startTap: widget.terminal, tips: widget.tips)));
                            if (!widget.terminal) return;
                            // Backed out before any money moved: nothing kept.
                            final left = ref.read(tapProvider).bills[id];
                            if (left != null && left.tenders.isEmpty) session.discard(id);
                            if (context.mounted) Navigator.of(context).maybePop();
                          },
                    // One line, shrinking to fit (owner, 2026-12-12: "Charge"
                    // and the amount broke onto two lines).
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        widget.qr
                            ? (_minor == 0 ? tr('Type the amount') : tr('Show pay QR {0}', [money(_minor)]))
                            : (_minor == 0 ? tr('Charge') : tr('Charge {0}', [money(_minor)])),
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
