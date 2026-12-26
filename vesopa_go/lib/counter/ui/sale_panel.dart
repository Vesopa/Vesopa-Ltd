/// The sale so far: its lines, the discount, the total. A sheet from View
/// Sale on a phone; a column of its own beside the menu on a tablet.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/pages/give_back_sheet.dart' show openPaid;
import 'package:vesopa_go/ui/pages/note_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/lite_state.dart';
import 'receipt_view.dart' show askManager;
import 'package:vesopa_go/l10n/tr.dart';

class SalePanel extends ConsumerStatefulWidget {
  const SalePanel({super.key, this.onPay, this.inSheet = false});

  /// Pay, from the tablet's column (the phone pays from its bottom bar).
  final VoidCallback? onPay;
  final bool inSheet;
  @override
  ConsumerState<SalePanel> createState() => _SalePanelState();
}

class _SalePanelState extends ConsumerState<SalePanel> {
  String? _open;

  /// Lines picked by a long press, for one action on all of them.
  final _picked = <String>{};

  void _remove(Bill bill, BillLine l) {
    if (l.sent || l.paidQuantity > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Sent to the kitchen: void it from the table with a reason.'))));
      return;
    }
    ref.read(tapProvider.notifier).changeQuantity(bill.id, l.id, -l.quantity);
    HapticFeedback.mediumImpact();
  }

  Future<void> _edit(Bill bill, BillLine l) async {
    if (l.sent) return;
    final note = await askNote(context, ref, title: l.product.name, initial: l.note);
    if (note != null) ref.read(tapProvider.notifier).setNote(bill.id, l.id, note);
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(currentSaleProvider);
    final bill = ref.watch(tapProvider.select((s) => id == null ? null : s.bills[id]));
    final t = Theme.of(context).textTheme;
    final dim = t.bodySmall?.color;
    final session = ref.read(tapProvider.notifier);

    if (bill == null || bill.lines.isEmpty) {
      // Scrolls rather than overflows in a short panel (a phone on its side).
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _EmptyBasket(colour: dim ?? Colors.grey),
              const SizedBox(height: 12),
              Text(tr('Nothing on this sale yet'), style: t.titleMedium),
              const SizedBox(height: 4),
              Text(tr('Tap an item to ring it up.'), style: t.bodySmall),
            ],
          ),
        ),
      );
    }

    // A phone on its side gives the panel little more than 300 points: the
    // count and subtotal step aside so the lines and Pay keep their room
    // (owner, 2026-11-26: iPhone landscape).
    return LayoutBuilder(builder: (context, box) {
      final short = box.maxHeight < 420;
      return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, short ? 4 : 8, 8, short ? 2 : 4),
          child: Row(
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(bill.tableId == null ? tr('This sale') : bill.name, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  // Who and since when, as the till's check heads it.
                  if (bill.clerk.trim().isNotEmpty || bill.openedAt != null)
                    Text(
                      [
                        if (bill.clerk.trim().isNotEmpty) bill.clerk.trim(),
                        if (bill.openedAt != null) _clock(bill.openedAt!),
                      ].join(' · '),
                      style: t.bodySmall?.copyWith(fontFeatures: Tp.tabular),
                    ),
                ]),
              ),
              if (short)
                IconButton(
                  tooltip: tr('Discount'),
                  onPressed: bill.paidMinor > 0 ? null : () => _discount(bill),
                  icon: const Icon(Icons.percent_rounded),
                )
              else
                TextButton.icon(
                  onPressed: bill.paidMinor > 0 ? null : () => _discount(bill),
                  icon: const Icon(Icons.percent_rounded, size: 18),
                  label: Text(tr('Discount')),
                ),
              IconButton(
                tooltip: tr('Clear the sale'),
                onPressed: bill.paidMinor > 0 || bill.lines.any((l) => l.sent) ? null : () => _clear(),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.separated(
            itemCount: bill.lines.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 16, endIndent: 16),
            itemBuilder: (context, i) {
              final l = bill.lines[bill.lines.length - 1 - i];
              final open = _open == l.id;
              final picked = _picked.contains(l.id);
              final detail = [for (final c in l.choices) c.name, if (l.note.isNotEmpty) l.note].join(' · ');
              final editable = !l.sent && l.paidQuantity == 0;
              return Dismissible(
                key: ValueKey('line-${l.id}'),
                direction: editable ? DismissDirection.horizontal : DismissDirection.none,
                // Right: one more. Left: off the sale. Neither leaves the row
                // swiped away; the bill itself changes underneath.
                confirmDismiss: (dir) async {
                  if (dir == DismissDirection.startToEnd) {
                    session.changeQuantity(bill.id, l.id, 1);
                    HapticFeedback.selectionClick();
                  } else {
                    _remove(bill, l);
                  }
                  return false;
                },
                background: Container(
                  color: Tp.green.withValues(alpha: 0.85),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.only(left: 20),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, color: Colors.white),
                      SizedBox(width: 6),
                      Text(
                        tr('One more'),
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                secondaryBackground: Container(
                  color: Tp.danger.withValues(alpha: 0.9),
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 20),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr('Remove'),
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                      ),
                      SizedBox(width: 6),
                      Icon(Icons.delete_outline_rounded, color: Colors.white),
                    ],
                  ),
                ),
                child: Material(
                  color: picked ? Tp.lime.withValues(alpha: 0.14) : Colors.transparent,
                  child: InkWell(
                    onTap: _picked.isNotEmpty
                        ? () => setState(() => picked ? _picked.remove(l.id) : _picked.add(l.id))
                        : () => setState(() => _open = open ? null : l.id),
                    onLongPress: editable ? () => setState(() => picked ? _picked.remove(l.id) : _picked.add(l.id)) : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 32,
                                child: Text(
                                  '${l.quantity}×',
                                  style: t.titleSmall?.copyWith(fontFeatures: Tp.tabular, color: dim),
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(l.product.name, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                    if (detail.isNotEmpty) Text(detail, style: t.bodySmall),
                                    if (l.product.allergens.isNotEmpty)
                                      Text(tr('Allergens: {0}', [l.product.allergens.join(', ')]), style: t.bodySmall?.copyWith(color: Tp.amber)),
                                  ],
                                ),
                              ),
                              Money(l.totalMinor, style: t.titleSmall),
                            ],
                          ),
                          if (open && !l.sent && l.paidQuantity == 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  IconButton.filledTonal(
                                    tooltip: l.quantity == 1 ? tr('Remove') : tr('One fewer'),
                                    onPressed: () => session.changeQuantity(bill.id, l.id, -1),
                                    icon: Icon(l.quantity == 1 ? Icons.delete_outline_rounded : Icons.remove_rounded),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton.filledTonal(
                                    tooltip: tr('One more'),
                                    onPressed: () => session.changeQuantity(bill.id, l.id, 1),
                                    icon: const Icon(Icons.add_rounded),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton.filledTonal(tooltip: tr('Note'), onPressed: () => _edit(bill, l), icon: const Icon(Icons.edit_note_rounded)),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        // A long press picked lines: one action for all of them.
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          child: _picked.isEmpty
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Row(
                    children: [
                      Text(tr('{0} picked', [_picked.length]), style: t.titleSmall),
                      const Spacer(),
                      TextButton(onPressed: () => setState(_picked.clear), child: Text(tr('Cancel'))),
                      FilledButton.tonalIcon(
                        onPressed: () {
                          for (final l in [...bill.lines]) {
                            if (_picked.contains(l.id)) _remove(bill, l);
                          }
                          setState(_picked.clear);
                        },
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: Text(tr('Remove')),
                      ),
                    ],
                  ),
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: EdgeInsets.fromLTRB(16, short ? 6 : 10, 16, 0),
          child: Column(
            children: [
              // The till's tender: how many, the subtotal, every deal and
              // discount by name, the service charge, then the total.
              if (!short) _Row(tr('Items'), bill.lines.fold<int>(0, (n, l) => n + l.quantity), count: true),
              if (!short) _Row(tr('Subtotal'), bill.subtotalMinor),
              if (bill.discountMinor > 0) ...[
                // Each mix & match deal by name, as the till lists them.
                for (final d in bill.dealsApplied.deals) _Row(d.times > 1 ? '${d.name} ×${d.times}' : d.name, -d.savingMinor),
                if (bill.discountMinor - bill.dealMinor > 0)
                  _Row(bill.discountReason.isEmpty ? tr('Discount') : tr('Discount ({0})', [bill.discountReason]), -(bill.discountMinor - bill.dealMinor)),
              ],
              if (bill.serviceMinor > 0) _Row(tr('Service ({0}%)', [bill.serviceChargePercent.toStringAsFixed(bill.serviceChargePercent % 1 == 0 ? 0 : 1)]), bill.serviceMinor),
              // Pressed, a payment on it can be given back.
              if (bill.paidMinor > 0)
                _Row(tr('Paid so far'), -bill.paidMinor,
                    onTap: bill.tenders.isEmpty || bill.heldBy != null || ref.read(tapProvider.notifier).lockedOnline(bill) ? null : () => openPaid(context, bill)),
              _Row(bill.paidMinor > 0 ? tr('Left to pay') : tr('Total'), bill.dueMinor, bold: true),
            ],
          ),
        ),
        if (widget.onPay != null)
          Padding(
            padding: short ? const EdgeInsets.fromLTRB(12, 8, 12, 10) : const EdgeInsets.all(16),
            child: FilledButton(key: const ValueKey('panel-pay'), onPressed: widget.onPay, child: Text(tr('Pay {0}', [money(bill.dueMinor)]))),
          )
        else
          SizedBox(height: short ? 8 : 16),
      ],
    );
    });
  }

  void _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Clear this sale?')),
        content: Text(tr('Everything on it comes off. Nothing has been taken.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep it'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Clear'))),
        ],
      ),
    );
    if (ok != true) return;
    ref.read(currentSaleProvider.notifier).clear();
    if (widget.inSheet && mounted) Navigator.pop(context);
  }

  Future<void> _discount(Bill bill) => discountBill(context, ref, bill);
}

/// The till's discount key, for the sale panel and the payment page: without
/// the permission, a manager's PIN; then a percentage or an amount off.
Future<void> discountBill(BuildContext context, WidgetRef ref, Bill bill) async {
  final allowedBy = await askManager(context, ref, why: tr('Discount'), permission: TillPermission.discount);
  if (allowedBy == null || !context.mounted) return;
  final clerk = ref.read(tapProvider).clerk?.name ?? '';
  final picked = await showModalBottomSheet<(double, int)>(
    context: context,
    showDragHandle: true,
    // As tall as it needs (a phone's half-height sheet cut off Apply).
    isScrollControlled: true,
    builder: (c) => _DiscountSheet(bill: bill),
  );
  if (picked == null) return;
  final (percent, fixed) = picked;
  final label = percent > 0 ? '${percent % 1 == 0 ? percent.toInt() : percent}%' : (fixed > 0 ? money(fixed) : '');
  ref.read(tapProvider.notifier).setDiscount(bill.id, percent: percent, fixedMinor: fixed, reason: label.isEmpty ? '' : tr('{0} by {1}', [label, clerk]));
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.minor, {this.bold = false, this.count = false, this.onTap});
  final String label;
  final int minor;
  final bool bold;

  /// A number of things, not money.
  final bool count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final style = bold ? t.titleLarge?.copyWith(fontWeight: FontWeight.w900) : t.bodyMedium;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          if (count) Text('$minor', style: style?.copyWith(fontFeatures: Tp.tabular)) else Money(minor, style: style),
          if (onTap != null) Icon(Icons.chevron_right_rounded, color: context.goMuted),
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(
        key: const ValueKey('panel-paid'),
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: Align(alignment: Alignment.center, heightFactor: 1, child: row)),
      ),
    );
  }
}

/// A discount on the whole sale: a quick percentage, or an amount off.
class _DiscountSheet extends StatefulWidget {
  const _DiscountSheet({required this.bill});
  final Bill bill;
  @override
  State<_DiscountSheet> createState() => _DiscountSheetState();
}

class _DiscountSheetState extends State<_DiscountSheet> {
  final _value = TextEditingController();
  bool _percent = true;

  /// What comes off with what is typed (the till's preview, 2026-10-30).
  int get _off {
    final v = double.tryParse(_value.text.trim()) ?? 0;
    final base = widget.bill.subtotalMinor;
    return _percent ? (base * v.clamp(0, 100) / 100).round() : (v * 100).round().clamp(0, base);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final b = widget.bill;
    final off = _off;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Discount'), style: t.titleLarge),
            Text(tr('On {0}', [money(b.subtotalMinor)]), style: t.bodySmall),
            const SizedBox(height: 14),
            // The till's two ways: a percentage or an amount.
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, icon: Icon(Icons.percent_rounded), label: Text(tr('Percentage'))),
                ButtonSegment(value: false, icon: Icon(Icons.currency_pound_rounded), label: Text(tr('Amount'))),
              ],
              selected: {_percent},
              onSelectionChanged: (v) => setState(() {
                _percent = v.first;
                _value.clear();
              }),
            ),
            const SizedBox(height: 12),
            if (_percent)
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final p in const [5, 10, 15, 20, 25, 50])
                  ChoiceChip(
                    label: Text('$p%'),
                    selected: _value.text == '$p',
                    onSelected: (_) => setState(() => _value.text = '$p'),
                  ),
              ]),
            const SizedBox(height: 12),
            TextField(
              controller: _value,
              autofocus: !_percent,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _percent ? tr('Percentage off') : tr('Amount off'),
                prefixText: _percent ? null : '£ ',
                suffixText: _percent ? '%' : null,
              ),
            ),
            const SizedBox(height: 12),
            // What it does to the bill, before it is applied.
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: context.goRaised, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('Comes off the bill'), style: t.bodyMedium),
                    Text(tr('Bill after discount'), style: t.bodySmall),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('-${money(off)}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: Tp.tabular)),
                  Text(money(b.subtotalMinor - off), style: t.bodySmall?.copyWith(fontFeatures: Tp.tabular)),
                ]),
              ]),
            ),
            const SizedBox(height: 12),
            Row(children: [
              if (b.manualDiscountMinor > 0)
                TextButton(onPressed: () => Navigator.pop(context, (0.0, 0)), child: Text(tr('Remove the discount'))),
              const Spacer(),
              TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: off <= 0
                    ? null
                    : () {
                        final v = double.tryParse(_value.text.trim()) ?? 0;
                        Navigator.pop(context, _percent ? (v.clamp(0, 100).toDouble(), 0) : (0.0, off));
                      },
                child: Text(tr('Apply')),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// The empty sale: a basket that gently bobs, waiting for the first item.
class _EmptyBasket extends StatefulWidget {
  const _EmptyBasket({required this.colour});
  final Color colour;
  @override
  State<_EmptyBasket> createState() => _EmptyBasketState();
}

class _EmptyBasketState extends State<_EmptyBasket> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ambientMotion(context) && !_c.isAnimating) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final v = Curves.easeInOut.transform(_c.value);
          return SizedBox(
            width: 96,
            height: 80,
            child: Stack(alignment: Alignment.center, children: [
              // A soft ring breathing behind it.
              Container(
                width: 56 + 22 * v,
                height: 56 + 22 * v,
                decoration: BoxDecoration(shape: BoxShape.circle, color: Tp.lime.withValues(alpha: 0.10 * (1 - v) + 0.04)),
              ),
              Transform.translate(
                offset: Offset(0, -6 * v),
                child: Transform.rotate(angle: (v - 0.5) * 0.12, child: Icon(Icons.shopping_basket_outlined, size: 48, color: widget.colour)),
              ),
            ]),
          );
        },
      );
}

/// 10:12am, as the till's check writes the time.
String _clock(DateTime d) {
  final l = d.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '$h:${l.minute.toString().padLeft(2, '0')}${l.hour < 12 ? 'am' : 'pm'}';
}
