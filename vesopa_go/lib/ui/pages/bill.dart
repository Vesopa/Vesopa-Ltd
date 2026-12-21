/// Bills: every open one, and one bill to split and pay at the table.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../counter/ui/sales_page.dart';

import '../../data/bill_math.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../theme.dart';
import 'order.dart';
import 'member_sheet.dart';
import 'pay_sheet.dart';
import 'package:vesopa_go/l10n/tr.dart';

class BillsPage extends ConsumerWidget {
  const BillsPage({super.key});

  /// How a bill has been paid so far: "card £10.00 · cash £5.00".
  static String paidSoFar(Bill b) {
    final by = <String, int>{};
    for (final t in b.tenders) {
      final kind = switch (t.kind) {
        'cash' => 'cash',
        'giftcard' => 'gift card',
        'deposit' => 'deposit',
        'points' => 'points',
        _ => (t.reference ?? '').startsWith('teya:') ? 'card (Teya)' : 'card',
      };
      by[kind] = (by[kind] ?? 0) + t.amountMinor;
    }
    return [for (final e in by.entries) '${e.key} ${money(e.value)}'].join(' · ');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bills = ref.watch(tapProvider.select((s) => s.bills.values.toList()));
    final t = Theme.of(context).textTheme;
    // Open bills, and today's paid ones with their payments and refunds
    // (the owner, 2026-10-30: "where are the payments and the refunds").
    return DefaultTabController(
      length: 2,
      child: Column(children: [
        TabBar(tabs: [Tab(text: tr('Open')), Tab(text: tr('Paid today'))]),
        Expanded(
          child: TabBarView(children: [
            if (bills.isEmpty)
              Center(child: Text(tr('No open bills'), style: t.bodyLarge))
            else
              ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: bills.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  final b = bills[i];
                  return Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      title: Text(b.name, style: t.titleMedium),
                      subtitle: Text([
                        '${b.lines.length} items · ${b.clerk}${b.heldBy != null ? ' · on ${b.heldBy}' : ''}',
                        if (b.tenders.isNotEmpty) 'Paid so far: ${paidSoFar(b)}',
                      ].join('\n')),
                      isThreeLine: b.tenders.isNotEmpty,
                      trailing: Money(b.dueMinor, style: t.titleMedium),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BillPage(billId: b.id))),
                    ),
                  );
                },
              ),
            // Each receipt with how it was paid, and its refund: back to the
            // card through Dojo or Teya, or cash from the drawer.
            const SalesPage(),
          ]),
        ),
      ]),
    );
  }
}

class BillPage extends ConsumerWidget {
  const BillPage({super.key, required this.billId});
  final String billId;

  Future<void> _pay(BuildContext context, WidgetRef ref, Bill bill, int amount, {Map<String, int> items = const {}}) async {
    final paid = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      // Wide enough on an iPad to read across the counter.
      constraints: const BoxConstraints(maxWidth: 760),
      builder: (_) => PaySheet(bill: bill, amountMinor: amount, items: items),
    );
    if (paid == true && context.mounted && ref.read(tapProvider).bills[bill.id] == null) Navigator.of(context).pop();
  }

  Future<void> _splitEqually(BuildContext context, WidgetRef ref, Bill bill) async {
    final ways = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(title: Text(tr('Split equally between')), children: [
        for (var n = 2; n <= 8; n++) SimpleDialogOption(onPressed: () => Navigator.pop(c, n), child: Text(tr('{0} people', [n]))),
      ]),
    );
    if (ways == null || !context.mounted) return;
    final shares = splitEqually(bill.dueMinor, ways);
    await _pay(context, ref, bill, shares.first);
  }

  Future<void> _splitBySeat(BuildContext context, WidgetRef ref, Bill bill) async {
    final shares = splitBySeat(bill, bill.covers);
    final seat = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(title: Text(tr('Who is paying?')), children: [
        for (final e in shares.entries)
          SimpleDialogOption(onPressed: () => Navigator.pop(c, e.key), child: Row(children: [Text(tr('Seat {0}', [e.key])), const Spacer(), Money(e.value)])),
      ]),
    );
    if (seat == null || !context.mounted) return;
    await _pay(context, ref, bill, shares[seat]!);
  }

  Future<void> _splitByItem(BuildContext context, WidgetRef ref, Bill bill) async {
    final picked = await showModalBottomSheet<Map<String, int>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ItemPicker(bill: bill),
    );
    if (picked == null || picked.isEmpty || !context.mounted) return;
    await _pay(context, ref, bill, priceOfItems(bill, picked), items: picked);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bill = ref.watch(tapProvider.select((s) => s.bills[billId]));
    if (bill == null) return Scaffold(appBar: AppBar(), body: Center(child: Text(tr('Paid and closed'))));
    final t = Theme.of(context).textTheme;
    Widget row(String label, int minor, {TextStyle? style}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [Text(label, style: style), const Spacer(), Money(minor, style: style)]),
        );
    return Scaffold(
      appBar: AppBar(title: Text(bill.name), actions: [
        IconButton(
          tooltip: tr('Add items'),
          icon: const Icon(Icons.add_shopping_cart_rounded),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OrderPage(billId: bill.id))),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (final l in bill.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(width: 32, child: Text('${l.quantity}×', style: t.bodyMedium)),
              Expanded(child: Text(l.product.name + (l.paidQuantity > 0 ? tr('  ({0} paid)', [l.paidQuantity]) : ''), style: t.bodyLarge)),
              Money(l.totalMinor, style: t.bodyLarge),
            ]),
          ),
        const Divider(height: 28),
        row(tr('Subtotal'), bill.subtotalMinor),
        if (bill.member != null)
          Row(children: [
            Expanded(child: Text('${bill.member!.name}${bill.memberDiscountMinor > 0 ? ' (member discount)' : ''}')),
            if (bill.memberDiscountMinor > 0) Money(-bill.memberDiscountMinor),
            IconButton(
              tooltip: tr('Take the member off'),
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: () => ref.read(tapProvider.notifier).setMember(bill.id, null),
            ),
          ]),
        if (bill.voucherMinor > 0) row(tr('Voucher {0}', [bill.voucherCode]), -bill.voucherMinor),
        row(tr('Service charge'), bill.serviceMinor),
        Wrap(spacing: 6, children: [
          for (final p in ref.watch(tapProvider.select((s) => s.config.servicePercents)))
            ChoiceChip(
              label: Text(p == 0 ? tr('None') : '${p.toStringAsFixed(p % 1 == 0 ? 0 : 1)}%'),
              selected: bill.serviceChargePercent == p,
              onSelected: (_) => ref.read(tapProvider.notifier).setServiceCharge(bill.id, p),
            ),
        ]),
        const SizedBox(height: 6),
        if (bill.paidMinor > 0) row(tr('Paid so far'), -bill.paidMinor),
        row(tr('To pay'), bill.dueMinor, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 24),
        FilledButton.icon(
          icon: const Icon(Icons.contactless_rounded),
          label: Text(tr('Take {0}', [money(bill.dueMinor)])),
          onPressed: bill.dueMinor <= 0 ? null : () => _pay(context, ref, bill, bill.dueMinor),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.card_membership_rounded),
              label: Text(bill.member == null ? tr('Member') : tr('Change member')),
              onPressed: () => showModalBottomSheet<bool>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => MemberSheet(billId: bill.id),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.confirmation_number_rounded),
              label: Text(tr('Voucher')),
              onPressed: bill.voucherCode != null ? null : () => askVoucher(context, ref, bill),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => _splitEqually(context, ref, bill), child: Text(tr('Split equally')))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton(onPressed: () => _splitByItem(context, ref, bill), child: Text(tr('By item')))),
        ]),
        if (bill.covers > 1) ...[
          const SizedBox(height: 10),
          OutlinedButton(onPressed: () => _splitBySeat(context, ref, bill), child: Text(tr('By seat'))),
        ],
      ]),
    );
  }
}

class _ItemPicker extends StatefulWidget {
  const _ItemPicker({required this.bill});
  final Bill bill;
  @override
  State<_ItemPicker> createState() => _ItemPickerState();
}

class _ItemPickerState extends State<_ItemPicker> {
  final _picked = <String, int>{};

  @override
  Widget build(BuildContext context) {
    final lines = widget.bill.lines.where((l) => l.unpaidQuantity > 0).toList();
    final total = priceOfItems(widget.bill, _picked);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('What are they paying for?'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final l in lines)
                ListTile(
                  title: Text(l.product.name),
                  subtitle: Text(tr('{0} left · {1} each', [l.unpaidQuantity, money(l.unitMinor)])),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: (_picked[l.id] ?? 0) == 0 ? null : () => setState(() => _picked[l.id] = _picked[l.id]! - 1),
                    ),
                    Text('${_picked[l.id] ?? 0}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: (_picked[l.id] ?? 0) >= l.unpaidQuantity ? null : () => setState(() => _picked[l.id] = (_picked[l.id] ?? 0) + 1),
                    ),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: total == 0 ? null : () => Navigator.pop(context, Map.of(_picked)..removeWhere((_, v) => v == 0)),
            child: Text(tr('Pay {0}', [money(total)])),
          ),
        ]),
      ),
    );
  }
}
