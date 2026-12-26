/// This device's own day: the X report, and End of day with the ones before.
///
/// From the journal kept on the device, so both are there with or without a
/// connection.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../../data/day_report.dart';
import '../../data/journal.dart';
import '../../data/receipts.dart' show moneyLong;
import '../receipt_bits.dart';
import '../receipt_print.dart';
import '../receipt_view.dart';
import 'report_charts.dart';
import 'report_data.dart';
import 'report_panes.dart';
import 'report_table.dart';

const _gap = SizedBox(height: 14, width: 14);

Widget _since(BuildContext context, DateTime? since) => Text(
      since == null ? tr('Today on this device') : tr('This device since {0} {1}', [ddmmyy(since), hhmm(since)]),
      style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted, fontFeatures: Tp.tabular),
    );

List<Ranked> _ranked(Iterable<Slice> all) => [for (final s in all) Ranked(s.label, s.minor, count: s.count)];

/// The X report: read it as often as needed, nothing is closed.
class DeviceDayPane extends ConsumerWidget {
  const DeviceDayPane({super.key, this.heading = true});
  final bool heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final j = ref.watch(journalProvider);
    final go = ref.watch(tapProvider.select((s) => s.config.go));
    final r = DayReport.of(j.sales);
    final o = Overview.fromDevice(r);
    final since = j.dayStarted ?? r.from;
    final paid = ReportCard(title: tr('Payments'), child: _drawer(r, full: true));
    final staff = !go.reportsStaff || r.byClerk.isEmpty
        ? null
        : ReportCard(
            title: tr('Staff'),
            flush: true,
            child: ReportTable(
              section: ReportSection(
                columns: [
                  ReportColumn(tr('Name')),
                  ReportColumn(tr('Sales'), type: 'number'),
                  if (r.tipsByClerk.isNotEmpty) ReportColumn(tr('Tips'), type: 'money'),
                  if (r.refundsByClerk.isNotEmpty) ReportColumn(tr('Refunds'), type: 'money'),
                  ReportColumn(tr('Amount'), type: 'money'),
                ],
                rows: [
                  for (final c in r.byClerk)
                    [
                      c.label,
                      '${c.count}',
                      if (r.tipsByClerk.isNotEmpty) moneyLong(r.tipsByClerk[c.label] ?? 0),
                      if (r.refundsByClerk.isNotEmpty) moneyLong(r.refundsByClerk[c.label] ?? 0),
                      moneyLong(c.minor),
                    ],
                ],
              ),
            ),
          );
    final hours = !go.reportsHourly || o.points.isEmpty
        ? null
        : ReportCard(title: tr('Sales by the hour'), child: ColumnChart(points: o.points, title: tr('Sales by the hour'), height: 180));
    final categories = r.byCategory.isEmpty ? null : ReportCard(title: tr('By category'), note: r.discountMinor > 0 ? tr('Before discounts') : null, child: RankedBars(rows: _ranked(r.byCategory), total: r.grossMinor));
    final products = !go.reportsProducts || r.byProduct.isEmpty
        ? null
        : ReportCard(title: tr('Product mix'), note: r.byProduct.length > 15 ? tr('Top 15 by value') : null, child: RankedBars(rows: _ranked(r.byProduct.take(15)), total: r.grossMinor, counts: true));
    Widget stack(List<Widget?> cards) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, c) in cards.nonNulls.indexed) ...[if (i > 0) _gap, c]]);

    return ReportPage(title: tr('X report'), heading: heading, under: _since(context, since), children: [
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 620;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ReportFigures(o: o, today: true, wide: wide, live: false),
          _gap,
          if (hours != null) ...[hours, _gap],
          if (wide)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: stack([paid, staff])), _gap, Expanded(child: stack([categories, products]))])
          else
            stack([paid, categories, products, staff]),
          const SizedBox(height: 18),
          _Keys([
            OutlinedButton.icon(
              key: const ValueKey('print-x'),
              style: plainKey(context),
              onPressed: j.sales.isEmpty ? null : () => printReport(context, ref, r, title: tr('X report'), since: since),
              icon: const Icon(Icons.print_rounded),
              label: Text(tr('Print X report'), textAlign: TextAlign.center),
            ),
            if (go.reportsZ) _endKey(context, ref, j, r),
          ]),
        ]);
      }),
    ]);
  }
}

/// End of day: what to count, the key that closes the day, and past ones.
class EndOfDayPane extends ConsumerWidget {
  const EndOfDayPane({super.key, this.heading = true});
  final bool heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final j = ref.watch(journalProvider);
    final go = ref.watch(tapProvider.select((s) => s.config.go));
    final r = DayReport.of(j.sales);
    final t = receiptLetters(context);
    return ReportPage(title: tr('End of day'), heading: heading, under: _since(context, j.dayStarted ?? r.from), children: [
      const SizedBox(height: 16),
      if (go.reportsZ)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('Count in the drawer'), style: t.bodyMedium?.copyWith(fontSize: 15, color: context.goMuted)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(moneyLong(r.cashInDrawerMinor), style: t.headlineMedium?.copyWith(fontSize: 38, fontWeight: FontWeight.w800, letterSpacing: -0.8, fontFeatures: Tp.tabular)),
              ),
              const SizedBox(height: 10),
              _drawer(r, full: false),
              const SizedBox(height: 16),
              _endKey(context, ref, j, r),
              if (j.sales.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(tr('There are no sales on this device to close.'), textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: context.goMuted)),
                ),
            ]),
          ),
        ),
      if (j.zs.isNotEmpty) ...[
        if (go.reportsZ) _gap,
        ReportCard(
          title: tr('Past End of days'),
          flush: true,
          child: ReportTable(
            section: ReportSection(
              columns: [
                ReportColumn(tr('Number')),
                ReportColumn(tr('Date')),
                ReportColumn(tr('Sales'), type: 'number'),
                ReportColumn(tr('Cash'), type: 'money'),
                ReportColumn(tr('Card'), type: 'money'),
                ReportColumn(tr('Refunds'), type: 'money'),
                ReportColumn(tr('Net sales'), type: 'money'),
                ReportColumn(tr('Closed by')),
              ],
              rows: [
                for (final z in j.zs)
                  ['Z ${z.number}', '${ddmmyy(z.to)} ${hhmm(z.to)}', '${z.sales}', moneyLong(z.cashMinor), moneyLong(z.cardMinor), moneyLong(z.refundsMinor), moneyLong(z.netMinor), z.by],
              ],
            ),
          ),
        ),
      ],
    ]);
  }
}

/// How the day was paid. [full] goes on to what the drawer should hold; End
/// of day has that above it already.
Widget _drawer(DayReport r, {required bool full}) => Column(children: [
      if (!full) _Line(tr('Net sales'), r.netMinor),
      _Line(tr('Cash'), r.cashMinor),
      _Line(tr('Card'), r.cardMinor),
      if (full) ...[
        if (r.tapMinor > 0 && r.machineMinor > 0) ...[
          _Line(tr('On this device'), r.tapMinor, inside: true),
          _Line(tr('On the card machine'), r.machineMinor, inside: true),
        ],
      ],
      for (final e in r.creditMinor.entries) _Line(payKind(e.key), e.value),
      if (full && r.tipsMinor > 0) _Line(tr('Tips (on top)'), r.tipsMinor),
      if (r.refundCashMinor > 0) _Line(tr('Cash refunded'), -r.refundCashMinor),
      if (r.refundCardMinor > 0) _Line(tr('Card refunded'), -r.refundCardMinor),
      if (r.testMinor > 0) _Line(tr('Test payments (not counted)'), r.testMinor),
      if (full) ...[const Divider(height: 18), _Line(tr('Cash in the drawer'), r.cashInDrawerMinor, bold: true)],
    ]);

class _Line extends StatelessWidget {
  const _Line(this.label, this.minor, {this.bold = false, this.inside = false});
  final String label;
  final int minor;
  final bool bold;

  /// Part of the line above it.
  final bool inside;

  @override
  Widget build(BuildContext context) {
    final style = receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, fontWeight: bold ? FontWeight.w800 : FontWeight.w400, color: inside ? context.goMuted : null);
    return Padding(
      padding: EdgeInsets.fromLTRB(inside ? 16 : 0, 4, 0, 4),
      child: Row(children: [
        Expanded(child: Text(label, style: style)),
        const SizedBox(width: 12),
        Text(moneyLong(minor), style: style?.copyWith(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, fontFeatures: Tp.tabular)),
      ]),
    );
  }
}

/// Two keys side by side, or one above the other where there is no width.
class _Keys extends StatelessWidget {
  const _Keys(this.keys);
  final List<Widget> keys;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => box.maxWidth < 420 * MediaQuery.textScalerOf(context).scale(1)
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(height: 12), k]])
            : Row(children: [for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: k)]]),
      );
}

Widget _endKey(BuildContext context, WidgetRef ref, JournalState j, DayReport r) => FilledButton.icon(
      key: const ValueKey('end-of-day'),
      onPressed: j.sales.isEmpty ? null : () => _endOfDay(context, ref, r),
      icon: const Icon(Icons.lock_clock_rounded),
      label: Text(tr('End of day (Z)'), textAlign: TextAlign.center),
    );

Future<void> _endOfDay(BuildContext context, WidgetRef ref, DayReport r) async {
  final manager = await askManager(context, ref, why: tr('End of day'), permission: TillPermission.zReport);
  if (manager == null || !context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('End the day?')),
      content: Text('${tr('{0} sales, {1}. Count {2} in the drawer.', [r.sales, moneyLong(r.netMinor), moneyLong(r.cashInDrawerMinor)])}\n\n'
          '${tr('Today\'s sales leave this device and a new day starts. The back office keeps every sale.')}'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Not yet'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('End the day'))),
      ],
    ),
  );
  if (ok != true) return;
  final j = ref.read(journalProvider);
  final zTitle = tr('Z report {0}', [j.nextZ]);
  final zSince = j.dayStarted ?? r.from;
  ref.read(journalProvider.notifier).endOfDay(
        summary: ZSummary(
          number: j.nextZ,
          from: j.dayStarted ?? r.from ?? DateTime.now(),
          to: DateTime.now(),
          sales: r.sales,
          netMinor: r.netMinor,
          cashMinor: r.cashMinor,
          cardMinor: r.cardMinor,
          refundsMinor: r.refundsMinor,
          by: manager,
        ),
      );
  if (context.mounted) {
    // The Z prints as the till's does, from the figures the day closed on.
    printReport(context, ref, r, title: zTitle, since: zSince, by: manager);
    final pending = ref.read(tapProvider).pendingSync;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(pending > 0 ? tr('Day ended. {0} sales still to reach the back office: keep the device online.', [pending]) : tr('Day ended.')),
    ));
  }
}
