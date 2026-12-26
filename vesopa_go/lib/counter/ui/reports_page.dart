/// Reports: every report of the venue in one list, and the chosen one beside
/// it (owner's layout, 2026-12-25: a list on the left, as iPad Settings).
///
///   Live           the venue over any period, today by default and moving:
///                  overview, by the hour, departments, products, payments,
///                  staff, tills
///   the catalogue  every report the back office runs, under its own headings
///   This device    the X report and End of day, with or without a connection
///
/// On a phone the list is the page and a report opens as a page of its own.
/// The pieces are in reports/: what is read (report_data), the charts
/// (report_charts), the tables (report_table) and the pages (report_panes,
/// device_report).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/connection.dart' show whenBack;
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/journal.dart';
import '../data/receipts.dart' show moneyLong;
import 'receipt_bits.dart';
import 'reports/report_data.dart';
import 'reports/report_panes.dart';

class ReportsPage extends ConsumerWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final s = ref.watch(tapProvider);
    // The till's X report key decides who reads the day, and the venue's
    // option (back office) whether every clerk may.
    final manager = s.clerk?.can(TillPermission.xReport) ?? false;
    if (!s.config.go.reportsClerks && !manager && !s.demo) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_rounded, size: 48),
            const SizedBox(height: 12),
            Text(tr('Reports are for managers'), textAlign: TextAlign.center, style: t.titleLarge),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Text(tr('A manager can open them here with their PIN, or the venue can let every clerk see them in the back office.'), textAlign: TextAlign.center),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                final m = await askReader(context, ref, permission: TillPermission.xReport);
                if (m != null && context.mounted) {
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(), body: _Reports(reader: m))));
                }
              },
              icon: const Icon(Icons.key_rounded),
              label: Text(tr('Manager\'s PIN')),
            ),
          ]),
        ),
      );
    }
    // Somebody else signs on: their own PIN from here.
    return _Reports(key: ValueKey('reports-${s.clerk?.id}'));
  }
}

class _Reports extends ConsumerStatefulWidget {
  const _Reports({super.key, this.reader});

  /// Who opened the reports with their PIN, when the clerk could not.
  final Clerk? reader;

  @override
  ConsumerState<_Reports> createState() => _ReportsState();
}

class _ReportsState extends ConsumerState<_Reports> {
  late final _desk = ReportsDesk(ProviderScope.containerOf(context, listen: false), reader: widget.reader);
  final _search = TextEditingController();
  String _open = LiveReport.overview.id;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _push(BuildContext context, String id) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: ListenableBuilder(listenable: _desk, builder: (_, _) => Text(_nameOf(id)))),
          body: Builder(builder: (context) => ReportPane(desk: _desk, id: id, heading: false, onOpen: (next) => _push(context, next))),
        ),
      ));

  String _nameOf(String id) => switch (id) {
        'device-x' => tr('X report'),
        'device-z' => tr('End of day'),
        _ => LiveReport.values.where((r) => r.id == id).map((r) => liveName(r, unit: _desk.unit)).firstOrNull ?? _desk.reports.where((r) => r.key == id).firstOrNull?.label ?? tr('Report'),
      };

  /// Everything there is to open: its heading, then (id, icon, name).
  List<(String, List<(String, IconData, String)>)> _groups() {
    final go = ref.watch(tapProvider.select((s) => s.config.go));
    final past = ref.watch(journalProvider.select((j) => j.zs.isNotEmpty));
    final reports = _desk.reports;
    final groups = _desk.groups;
    final odd = [for (final r in reports) if (!groups.any((g) => g.key == r.group)) r];
    return [
      (
        tr('Live'),
        [
          for (final r in LiveReport.values)
            if (switch (r) {
              LiveReport.time => go.reportsHourly,
              LiveReport.products => go.reportsProducts,
              LiveReport.staff => go.reportsStaff,
              // The demo is one device, and an older back office does not say.
              LiveReport.tills => !_desk.demo && !_desk.older,
              _ => true,
            })
              (r.id, r.icon, liveName(r, unit: _desk.unit)),
        ],
      ),
      for (final g in groups) (g.label, [for (final r in reports) if (r.group == g.key) (r.key, _iconOf(r), r.label)]),
      if (odd.isNotEmpty) (tr('More reports'), [for (final r in odd) (r.key, _iconOf(r), r.label)]),
      (
        tr('This device'),
        [
          ('device-x', Icons.receipt_long_rounded, tr('X report')),
          if (go.reportsZ || past) ('device-z', Icons.lock_clock_rounded, tr('End of day')),
        ],
      ),
    ];
  }

  static IconData _iconOf(CatalogueReport r) {
    const words = {
      'gift': Icons.card_giftcard_rounded,
      'customer': Icons.people_alt_rounded,
      'loyalty': Icons.loyalty_rounded,
      'gratuit': Icons.volunteer_activism_rounded,
      'wage': Icons.payments_rounded,
      'attendance': Icons.schedule_rounded,
      'clerk': Icons.badge_rounded,
      'refund': Icons.undo_rounded,
      'void': Icons.block_rounded,
      'discount': Icons.percent_rounded,
      'tax': Icons.account_balance_rounded,
      'table': Icons.table_restaurant_rounded,
      'cover': Icons.groups_rounded,
      'payment': Icons.credit_card_rounded,
      'expense': Icons.outbox_rounded,
      'cashback': Icons.payments_rounded,
      'transaction': Icons.receipt_long_rounded,
      'time': Icons.schedule_rounded,
      'daily': Icons.calendar_month_rounded,
      '7_days': Icons.calendar_month_rounded,
      'comparison': Icons.compare_arrows_rounded,
      'analysis': Icons.show_chart_rounded,
      'profit': Icons.trending_up_rounded,
      'gp_': Icons.trending_up_rounded,
      'wastage': Icons.delete_outline_rounded,
      'deliver': Icons.local_shipping_rounded,
      'audit': Icons.fact_check_rounded,
      'department': Icons.category_rounded,
      'product': Icons.local_cafe_rounded,
      'stock': Icons.inventory_2_rounded,
    };
    for (final e in words.entries) {
      if (r.key.contains(e.key)) return e.value;
    }
    return switch (r.group) { 'stock' => Icons.inventory_2_rounded, 'staff' => Icons.badge_rounded, 'customers' => Icons.people_alt_rounded, _ => Icons.summarize_rounded };
  }

  @override
  Widget build(BuildContext context) {
    // The list's own "Try again", with no report open beside it or on top.
    whenBack(ref, () {
      if (!_desk.demo && _desk.catalogue.value == null) unawaited(_desk.loadCatalogue());
    });
    return LayoutBuilder(builder: (context, box) {
      // An iPad, either way up; a phone lying down is wide but has no height.
      final beside = box.maxWidth >= 700 && box.maxHeight >= 440;
      final list = ListenableBuilder(listenable: _desk, builder: (context, _) => _list(context, beside: beside));
      if (!beside) return DeskLoader(desk: _desk, asksPin: false, builder: (_) => list);
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: (box.maxWidth * 0.29).clamp(264.0, 320.0), child: list),
        VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).colorScheme.outlineVariant),
        Expanded(
          child: ColoredBox(
            color: context.goDeep,
            child: ReportPane(key: ValueKey('pane-$_open'), desk: _desk, id: _open, onOpen: (id) => setState(() => _open = id)),
          ),
        ),
      ]);
    });
  }

  Widget _list(BuildContext context, {required bool beside}) {
    final all = _groups();
    final t = receiptLetters(context);
    final find = _search.text.trim().toLowerCase();
    final shown = find.isEmpty
        ? all
        : [
            for (final (heading, items) in all)
              (heading, heading.toLowerCase().contains(find) ? items : [for (final i in items) if (i.$3.toLowerCase().contains(find)) i]),
          ];
    final many = all.fold(0, (n, g) => n + g.$2.length) > 12;
    return ListView(
      key: const ValueKey('reports-list'),
      padding: EdgeInsets.fromLTRB(10, 14, 10, 20 + MediaQuery.paddingOf(context).bottom),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(tr('Reports'), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 28)),
        ),
        const SizedBox(height: 14),
        if (many)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: TextField(
              key: const ValueKey('reports-search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: tr('Find a report'),
                hintStyle: TextStyle(color: context.goMuted),
                prefixIcon: const Icon(Icons.search_rounded),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: tr('Clear'), icon: const Icon(Icons.close_rounded), onPressed: () => setState(_search.clear)),
              ),
            ),
          ),
        if (!beside && find.isEmpty) _headline(context),
        for (final (heading, items) in shown)
          if (items.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
              child: Text(heading, style: t.bodyMedium?.copyWith(fontSize: 14, fontWeight: FontWeight.w700, color: context.goMuted)),
            ),
            for (final (id, icon, name) in items) _Entry(id: id, icon: icon, name: name, chosen: beside && id == _open, onward: !beside, onTap: () => beside ? setState(() => _open = id) : _push(context, id)),
          ],
        if (shown.every((g) => g.$2.isEmpty)) Padding(padding: const EdgeInsets.all(24), child: Text(tr('No report like that'), textAlign: TextAlign.center, style: t.bodyLarge)),
        // The rest of the list is the back office's; without it this says so.
        if (!_desk.demo && _desk.catalogue.value == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 12, 0),
            child: _desk.catalogue.error == null
                ? const Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('The back office\'s reports could not be listed.'), style: t.bodyMedium?.copyWith(color: context.goMuted)),
                    TextButton(
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero, foregroundColor: context.goLimeInk),
                      onPressed: _desk.loadCatalogue,
                      child: Text(tr('Try again')),
                    ),
                  ]),
          ),
      ],
    );
  }

  /// A phone's list starts with the one figure most came for.
  Widget _headline(BuildContext context) {
    if (_desk.demo) ref.watch(journalProvider);
    final o = _desk.demo ? _desk.deviceDay() : _desk.overview.value;
    // Waiting for it keeps its place, so the list does not jump as it comes.
    if (o == null && (_desk.liveLocked || _desk.overview.error != null || (_desk.older && !_desk.isToday))) return const SizedBox.shrink();
    final t = receiptLetters(context);
    final b = o?.before;
    final figure = t.headlineMedium?.copyWith(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: -0.6, fontFeatures: Tp.tabular);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('reports-headline'),
          onTap: () => _push(context, LiveReport.overview.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${_desk.dates} · ${tr('Net sales')}', style: t.bodyMedium?.copyWith(color: context.goMuted)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: o == null ? Text('…', style: figure?.copyWith(color: context.goMuted)) : (_desk.demo ? Text(moneyLong(o.netMinor), style: figure) : RollingText(moneyLong(o.netMinor), style: figure)),
                  ),
                  if (o == null) Text('\u00a0', style: t.bodyMedium) else if (b != null && (b.netMinor != 0 || o.netMinor != 0)) Text(ReportFigures.change(o.netMinor, b.netMinor, today: _desk.isToday).$1, style: t.bodyMedium?.copyWith(color: context.goMuted)),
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

/// One report in the list.
class _Entry extends StatelessWidget {
  const _Entry({required this.id, required this.icon, required this.name, required this.chosen, required this.onward, required this.onTap});
  final String id;
  final IconData icon;
  final String name;
  final bool chosen;

  /// It opens a page (a phone), rather than beside the list.
  final bool onward;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: chosen,
        child: Material(
          color: chosen ? chosenTint(context) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('report-${id.replaceFirst('live-', '')}'),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(children: [
                  Icon(icon, size: 22, color: chosen ? Theme.of(context).colorScheme.onSurface : context.goMuted),
                  const SizedBox(width: 12),
                  Expanded(child: Text(name, style: receiptLetters(context).bodyLarge?.copyWith(height: 1.25, fontWeight: chosen ? FontWeight.w700 : FontWeight.w500))),
                  if (onward) Icon(Icons.chevron_right_rounded, size: 22, color: context.goMuted),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Text whose characters roll to their new value when it changes, like an
/// odometer: each digit that changed slides up out and the new one in.
class RollingText extends StatelessWidget {
  const RollingText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Semantics(
        // One figure to a screen reader, not a letter at a time.
        label: text,
        excludeSemantics: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < text.length; i++)
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 420),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) {
                final incoming = child.key == ValueKey('$i${text[i]}');
                return ClipRect(
                  child: SlideTransition(
                    position: Tween(begin: Offset(0, incoming ? 1 : -1), end: Offset.zero).animate(anim),
                    child: FadeTransition(opacity: anim, child: child),
                  ),
                );
              },
              child: Text(text[i], key: ValueKey('$i${text[i]}'), style: style),
            ),
        ]),
      );
}
