/// Receipts: the day's sales, newest first, with what has gone back, on every
/// till of the venue (owner's design, 2026-12-24). Find one by its number, its
/// table, the customer, the clerk or the amount; open it to print it, email it
/// or refund it (refund_page.dart).
///
/// Today is this device's own day (the journal, which needs no connection)
/// with the other tills' sales from the back office. Sales still here from
/// before midnight (no End of day yet) are under a heading for their own day.
/// Earlier days are the back office's. On an iPad the chosen receipt is beside
/// the list; on a phone it is its own page.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/connection.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/journal.dart';
import '../data/receipts.dart';
import 'receipt_bits.dart';
import 'receipt_page.dart';
import 'receipt_view.dart' show ddmmyy, hhmm;
import 'refund_page.dart';

export 'receipt_page.dart' show SaleDetailPage, paidOnline;
export 'refund_page.dart';

class SalesPage extends ConsumerStatefulWidget {
  const SalesPage({super.key});

  @override
  ConsumerState<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends ConsumerState<SalesPage> {
  final _search = TextEditingController();
  ReceiptFilter _filter = ReceiptFilter.all;

  /// The day looked at; null for today, which moves on at midnight by itself.
  DateTime? _day;

  /// The receipt beside the list on an iPad; the newest until one is chosen.
  String? _chosen;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    // Another till's sale shows without leaving the page.
    _again = Timer.periodic(const Duration(minutes: 2), (_) {
      if (_day == null) _fresh();
    });
  }

  @override
  void dispose() {
    _again?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// Asks again for the day, and for the receipt open beside it: a refund given
  /// on another till shows on both.
  void _fresh() {
    ref.invalidate(serverDayProvider);
    ref.invalidate(serverReceiptProvider);
  }

  DateTime get _shown => dayOf(_day ?? DateTime.now());

  void _open(SaleRecord s, {required bool beside}) {
    if (beside) {
      setState(() => _chosen = s.id);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SaleDetailPage(saleId: s.id)));
  }

  void _pick(DateTime? day) => setState(() {
        _day = day == null || sameDay(day, DateTime.now()) ? null : dayOf(day);
        _chosen = null;
      });

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(context: context, initialDate: _shown, firstDate: DateTime(now.year - 3), lastDate: now, helpText: tr('Pick a day'));
    if (day != null && mounted) _pick(day);
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, _fresh);
    final journal = ref.watch(journalProvider);
    final (sales, given) = (journal.sales, journal.given);
    final server = ref.watch(serverDayProvider(_shown));
    // Today is everything since the last End of day, so a bar's evening is
    // still here after midnight, under its own day; an earlier day is that day.
    final mine = _day == null ? sales : [for (final s in sales) if (sameDay(s.at, _shown)) s];
    final all = mergeReceipts(mine, server.value?.sales ?? const [], given: given);
    final rows = findReceipts(all, filter: _filter, query: _search.text);

    return LayoutBuilder(builder: (context, box) {
      // An iPad, either way up; a phone lying down is wide but has no height.
      final beside = box.maxWidth >= 700 && box.maxHeight >= 440;
      final chosen = beside ? (rows.any((s) => s.id == _chosen) ? _chosen : rows.firstOrNull?.id) : null;
      final since = _day == null ? noEndOfDaySince(journal) : null;
      final list = _list(context, all, rows, server, since: since, chosen: chosen, beside: beside, height: box.maxHeight, width: box.maxWidth);
      if (!beside) return list;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: (box.maxWidth * 0.35).clamp(344.0, 412.0), child: list),
        VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).colorScheme.outlineVariant),
        Expanded(
          child: ColoredBox(
            color: context.goDark ? context.goDeep : context.goRaised,
            child: chosen == null ? const SizedBox.expand() : ReceiptPane(key: ValueKey('pane-$chosen'), saleId: chosen),
          ),
        ),
      ]);
    });
  }

  Widget _list(BuildContext context, List<SaleRecord> all, List<SaleRecord> rows, AsyncValue<ServerDay> server,
      {required DateTime? since, required String? chosen, required bool beside, required double height, required double width}) {
    final waiting = server.isLoading && !server.hasValue && all.isEmpty;
    final letters = MediaQuery.textScalerOf(context).scale(1);
    // A phone lying down: one line for the title, the search and the day, and
    // the foot at the end of the list, so there is room for the receipts.
    // Wide as well: a small phone under Bills has no height either, but no
    // room for all three on one line.
    final low = height < 440 && width >= 560;
    final head = [
      if (low && letters <= 1.3)
        Row(children: [_title(context), const SizedBox(width: 16), Expanded(child: _searchField(context)), const SizedBox(width: 12), _dayKey(context)])
      else ...[
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [_title(context), _dayKey(context)],
        ),
        const SizedBox(height: 14),
        _searchField(context),
      ],
      const SizedBox(height: 14),
      Wrap(spacing: 6, runSpacing: 8, children: [
        for (final (f, label) in [
          (ReceiptFilter.all, tr('All')),
          (ReceiptFilter.card, tr('Card')),
          (ReceiptFilter.cash, tr('Cash')),
          (ReceiptFilter.refunded, tr('Refunded')),
        ])
          ChoicePill(key: ValueKey('filter-${f.name}'), label: label, selected: _filter == f, onTap: () => setState(() => _filter = f)),
      ]),
      const SizedBox(height: 14),
      // The figures are the calendar day's, whatever else is still in the list.
      _figures(context, _day == null ? [for (final s in all) if (sameDay(s.at, _shown)) s] : all),
      if (since != null) _quiet(context, tr('End of day has not been run since {0}.', [dayWords(since)])),
      if (server.hasError && !server.isLoading) _quiet(context, _offline(), again: true),
      if (server.value?.cut ?? false) _quiet(context, tr('Only the latest {0} are shown.', [server.value!.sales.length])),
      const SizedBox(height: 10),
    ];
    final empty = all.isEmpty
        ? (_day == null ? tr('No sales yet today') : tr('No receipts on this day'))
        : tr('No receipt like that');
    final body = [
      if (waiting) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
      if (!waiting && rows.isEmpty && !(server.hasError && _day != null && all.isEmpty))
        Padding(padding: const EdgeInsets.all(32), child: Text(empty, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium)),
    ];
    // The search stays in reach where there is height for it; on a small
    // phone, or with large letters, it goes up with the list.
    final stays = height >= 620 && letters <= 1.3;
    const side = EdgeInsets.symmetric(horizontal: 18);
    // A heading a day, once there is more than today to tell apart.
    final days = byDay(rows);
    final headed = _day == null && days.any((d) => !sameDay(d.day, _shown));
    final entries = <Object>[
      for (final d in days) ...[if (headed) d, ...d.sales],
    ];
    Widget row(int i) => switch (entries[i]) {
          final SaleRecord s => _Row(sale: s, chosen: s.id == chosen, onTap: () => _open(s, beside: beside)),
          (day: final DateTime day, sales: final List<SaleRecord> sold) => _DayHeading(day: day, sales: sold, first: i == 0),
          _ => const SizedBox.shrink(),
        };
    final foot = SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(low ? 6 : 18, 6, low ? 6 : 18, 12),
        // A refund with no receipt (one that cannot be found, an old one):
        // any amount on the card machine (Dojo RF-03) or from the drawer.
        child: OutlinedButton.icon(
          key: const ValueKey('refund-no-receipt'),
          style: plainKey(context).copyWith(minimumSize: const WidgetStatePropertyAll(Size(48, 52))),
          onPressed: () => startRefund(context, ref),
          icon: const Icon(Icons.undo_rounded),
          label: Text(tr('Refund without a receipt'), textAlign: TextAlign.center),
        ),
      ),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (stays) Padding(padding: side.copyWith(top: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: head)),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () {
            _fresh();
            return ref.read(serverDayProvider(_shown).future).then((_) {}, onError: (Object _) {});
          },
          child: ListView.builder(
            key: const ValueKey('receipts'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(12, stays ? 0 : 14, 12, 12),
            itemCount: 1 + body.length + entries.length + (low ? 1 : 0),
            itemBuilder: (context, i) => i == 1 + body.length + entries.length
                ? foot
                : i == 0
                ? (stays
                    ? const SizedBox.shrink()
                    : Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: head)))
                : i <= body.length
                    ? body[i - 1]
                    : row(i - 1 - body.length),
          ),
        ),
      ),
      if (!low) foot,
    ]);
  }

  /// Quietly: what is here is still right, only not everybody's.
  String _offline() => _day == null
      ? tr('No connection: only the sales of this device are here.')
      : tr('No connection: earlier days are in the back office.');

  Widget _quiet(BuildContext context, String words, {bool again = false}) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Row(children: [
          Expanded(child: Text(words, style: receiptLetters(context).bodySmall?.copyWith(fontSize: 13, color: context.goMuted))),
          if (again)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: context.goLimeInk, minimumSize: const Size(48, 48)),
              onPressed: _fresh,
              child: Text(tr('Try again')),
            ),
        ]),
      );

  Widget _title(BuildContext context) => Text(tr('Receipts'), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 28));

  Widget _dayKey(BuildContext context) {
    final yesterday = dayBefore(DateTime.now());
    final label = _day == null ? tr('Today') : (sameDay(_shown, yesterday) ? tr('Yesterday') : ddmmyy(_shown));
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(key: const ValueKey('day-today'), onPressed: () => _pick(null), child: Text(tr('Today'))),
        MenuItemButton(key: const ValueKey('day-yesterday'), onPressed: () => _pick(yesterday), child: Text(tr('Yesterday'))),
        MenuItemButton(key: const ValueKey('day-pick'), onPressed: _pickDate, child: Text(tr('Pick a day'))),
      ],
      builder: (context, menu, _) => OutlinedButton.icon(
        key: const ValueKey('receipts-day'),
        style: plainKey(context).copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
        ),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.expand_more_rounded),
        label: Text(label),
      ),
    );
  }

  Widget _searchField(BuildContext context) => TextField(
        key: const ValueKey('receipts-search'),
        controller: _search,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: tr('Number, table, name or amount'),
          hintStyle: TextStyle(color: context.goMuted),
          prefixIcon: const Icon(Icons.search_rounded),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: tr('Clear'),
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(_search.clear),
                ),
        ),
      );

  /// How many, what was taken, and what went back.
  Widget _figures(BuildContext context, List<SaleRecord> all) {
    final day = dayFigures(all);
    final t = receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted);
    Widget figure(String words, String value, {Color? ink}) {
      final parts = words.split('{0}');
      return Text.rich(
        TextSpan(children: [
          TextSpan(text: parts.first),
          TextSpan(text: value, style: TextStyle(fontWeight: FontWeight.w800, color: ink ?? Theme.of(context).colorScheme.onSurface, fontFeatures: Tp.tabular)),
          TextSpan(text: parts.last),
        ]),
        style: t,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 2, children: [
        figure(day.count == 1 ? tr('{0} receipt') : tr('{0} receipts'), '${day.count}'),
        figure(tr('{0} taken'), moneyLong(day.takenMinor)),
        if (day.backMinor > 0) figure(tr('{0} back'), moneyLong(day.backMinor), ink: refundInk(context)),
      ]),
    );
  }
}

/// A day in the list: its name, how many of these receipts, and their total.
class _DayHeading extends StatelessWidget {
  const _DayHeading({required this.day, required this.sales, required this.first});
  final DateTime day;
  final bool first;
  final List<SaleRecord> sales;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final sum = dayFigures(sales);
    final count = sum.count == 1 ? tr('{0} receipt', [1]) : tr('{0} receipts', [sum.count]);
    return Padding(
      key: ValueKey('day-${day.year}-${day.month}-${day.day}'),
      padding: EdgeInsets.fromLTRB(12, first ? 8 : 20, 12, 8),
      child: Semantics(
        header: true,
        child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
          Text(dayName(day), style: t.bodyLarge?.copyWith(fontSize: 17, fontWeight: FontWeight.w800)),
          Text('$count · ${moneyLong(sum.takenMinor)}', style: t.bodyMedium?.copyWith(color: context.goMuted, fontFeatures: Tp.tabular)),
        ]),
      ),
    );
  }
}

/// One sale: how it was paid, where, and what it came to.
class _Row extends StatelessWidget {
  const _Row({required this.sale, required this.chosen, required this.onTap});
  final SaleRecord sale;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final n = sale.itemCount;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: chosen ? chosenTint(context) : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('receipt-${sale.label}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: chosen ? context.goCard : context.goRaised, borderRadius: BorderRadius.circular(12)),
                child: Icon(paidIcon(sale), size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(receiptTitle(sale), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                  // The day is the list's own, or its heading's: only the time here.
                  OneLine(
                    [
                      sale.label,
                      hhmm(sale.at),
                      if (n > 0) itemsWords(n),
                      if (paidOnline(sale)) tr('Paid by QR') else if (sale.clerk.trim().isNotEmpty) sale.clerk.trim().split(RegExp(r'\s+')).first,
                    ],
                    style: t.bodyMedium?.copyWith(color: context.goMuted),
                  ),
                ]),
              ),
              const SizedBox(width: 10),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Money(sale.totalMinor, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                if (sale.refundedMinor > 0)
                  Text('-${money(sale.refundedMinor)}', style: t.bodySmall?.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: refundInk(context), fontFeatures: Tp.tabular)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
