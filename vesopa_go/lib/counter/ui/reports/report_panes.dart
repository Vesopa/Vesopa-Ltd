/// The right-hand side of Reports: a report's name, its period and till, then
/// its chart and its table. The same pane is a page of its own on a phone.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/connection.dart' show whenBack;
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../../data/journal.dart';
import '../../data/receipts.dart' show moneyLong;
import '../receipt_bits.dart';
import '../receipt_view.dart' show ddmmyy, hhmm;
import '../reports_page.dart' show RollingText;
import 'device_report.dart';
import 'report_charts.dart';
import 'report_data.dart';
import 'report_table.dart';

/// The reports with live figures, in the order of the list.
enum LiveReport {
  overview(Icons.insights_rounded),
  time(Icons.schedule_rounded),
  departments(Icons.category_rounded),
  products(Icons.local_cafe_rounded),
  payments(Icons.credit_card_rounded),
  staff(Icons.badge_rounded),
  tills(Icons.point_of_sale_rounded);

  const LiveReport(this.icon);
  final IconData icon;
  String get id => 'live-$name';
}

String liveName(LiveReport r, {String unit = 'hour'}) => switch (r) {
      LiveReport.overview => tr('Overview'),
      LiveReport.time => switch (unit) { 'day' => tr('By the day'), 'month' => tr('By the month'), _ => tr('By the hour') },
      LiveReport.departments => tr('Departments'),
      LiveReport.products => tr('Products'),
      LiveReport.payments => tr('Payments'),
      LiveReport.staff => tr('Staff'),
      LiveReport.tills => tr('Tills'),
    };

String _overTime(String unit) => switch (unit) { 'day' => tr('Sales by the day'), 'month' => tr('Sales by the month'), _ => tr('Sales by the hour') };

const _gap = SizedBox(height: 14, width: 14);

/// Keeps what is on show loaded: at once, again when the period, till or
/// reader changes, every 15 seconds while it is today (a report of the back
/// office's own, which is heavier, every minute), and asks for a manager's
/// PIN the first time one is needed.
class DeskLoader extends ConsumerStatefulWidget {
  const DeskLoader({super.key, required this.desk, this.report, this.asksPin = true, required this.builder});
  final ReportsDesk desk;

  /// A report of the catalogue; null for the live figures.
  final String? report;
  final bool asksPin;
  final WidgetBuilder builder;

  @override
  ConsumerState<DeskLoader> createState() => _DeskLoaderState();
}

class _DeskLoaderState extends ConsumerState<DeskLoader> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.desk.addListener(_need);
    _timer = Timer.periodic(Duration(seconds: widget.report == null ? 15 : 60), (_) {
      // Not under another page: its own loader is at work there.
      if (widget.desk.isToday && (ModalRoute.of(context)?.isCurrent ?? true)) _load();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final had = _asked.at;
      had != null && widget.desk.isToday && DateTime.now().difference(had).inSeconds > 15 ? _load() : _need();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.desk.removeListener(_need);
    super.dispose();
  }

  Asked<Object?> get _asked => widget.report == null ? widget.desk.overview : widget.desk.report(widget.report!);
  Future<void> _load() => widget.report == null ? widget.desk.loadOverview() : widget.desk.loadReport(widget.report!);

  void _need() {
    if (!mounted) return;
    final d = widget.desk;
    if (widget.report == null ? d.liveLocked : d.locked) {
      if (!widget.asksPin || d.pinOffered) return;
      d.pinOffered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) readWithPin(context, ref, d);
      });
      return;
    }
    if (d.demo || (widget.report == null && d.older && !d.isToday)) return;
    if (_asked.value == null && _asked.error == null && !_asked.busy) _load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.desk, builder: (context, _) => widget.builder(context));
}

/// A manager's PIN, typed here and matched to the venue's staff; the back
/// office checks it again with every report.
Future<void> readWithPin(BuildContext context, WidgetRef ref, ReportsDesk desk) async {
  final who = await askReader(context, ref);
  if (who != null) desk.readAs(who);
}

Future<Clerk?> askReader(BuildContext context, WidgetRef ref, {TillPermission? permission}) async {
  final pin = await showDialog<String>(
    context: context,
    builder: (c) {
      final ctl = TextEditingController();
      return AlertDialog(
        title: Text(tr('Open the reports')),
        content: TextField(
          key: const ValueKey('reports-pin'),
          controller: ctl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 8,
          decoration: InputDecoration(labelText: tr('A manager\'s PIN'), counterText: ''),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(tr('OK'))),
        ],
      );
    },
  );
  if (pin == null || pin.isEmpty) return null;
  final found = permission == null ? ref.read(tapProvider).staff.where((c) => c.pin == pin).firstOrNull : ref.read(tapProvider.notifier).managerByPin(pin, permission);
  if (found == null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(permission == null ? tr('That PIN is not one of this venue\'s staff.') : tr('That PIN cannot {0}', [permission.verb]))),
    );
  }
  return found;
}

/// The scrolling page every report is laid out on: its name (unless the bar
/// above says it), a line under it, and what follows.
class ReportPage extends StatelessWidget {
  const ReportPage({super.key, required this.title, this.under, this.aside, required this.heading, required this.children, this.onRefresh});
  final String title;
  final Widget? under;
  final Widget? aside;
  final bool heading;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(heading ? 20 : 16, heading ? 14 : 4, heading ? 20 : 16, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        if (heading || under != null || aside != null)
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (heading) Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 26)),
                ?under,
              ]),
            ),
            if (aside != null) ...[
              const SizedBox(width: 12),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: math.max(120, (MediaQuery.sizeOf(context).width - 60) * 0.5)), child: aside!),
            ],
          ]),
        ...children,
      ],
    );
    return onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list);
  }
}

/// A card with its name, and a way to all of it.
class ReportCard extends StatelessWidget {
  const ReportCard({super.key, required this.title, this.note, this.onAll, required this.child, this.flush = false});
  final String title;

  /// What the figures are of, when that is not plain: "Before discounts".
  final String? note;
  final VoidCallback? onAll;
  final Widget child;

  /// A table goes from edge to edge.
  final bool flush;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 6, 0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: title),
                      if (note != null) TextSpan(text: '   $note', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: context.goMuted)),
                    ]),
                    style: receiptLetters(context).titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                if (onAll != null)
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: context.goLimeInk),
                    onPressed: onAll,
                    child: Text(tr('See all')),
                  ),
              ]),
            ),
          ),
          flush ? child : Padding(padding: const EdgeInsets.fromLTRB(18, 2, 18, 16), child: child),
        ]),
      );
}

/// Today, Yesterday, Last 7 days, This month, Pick dates, and the rest.
class PeriodRow extends StatelessWidget {
  const PeriodRow({super.key, required this.desk});
  final ReportsDesk desk;

  Future<void> _dates(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
      initialDateRange: desk.custom ?? DateTimeRange(start: now.subtract(const Duration(days: 6)), end: now),
      helpText: tr('Pick dates'),
    );
    if (picked != null) desk.choosePeriod('custom', picked);
  }

  @override
  Widget build(BuildContext context) {
    final more = periodMore.contains(desk.period);
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final k in periodPills)
        ChoicePill(
          key: ValueKey('period-$k'),
          label: k == 'custom' && desk.period == 'custom' ? desk.dates : periodName(k),
          selected: desk.period == k,
          onTap: () => k == 'custom' ? _dates(context) : desk.choosePeriod(k),
        ),
      MenuAnchor(
        menuChildren: [
          for (final k in periodMore)
            MenuItemButton(
              key: ValueKey('period-$k'),
              style: MenuItemButton.styleFrom(minimumSize: const Size(180, 48)),
              onPressed: () => desk.choosePeriod(k),
              trailingIcon: desk.period == k ? const Icon(Icons.check_rounded) : null,
              child: Text(periodName(k)),
            ),
        ],
        builder: (context, menu, _) => ChoicePill(
          key: const ValueKey('period-more'),
          label: more ? periodName(desk.period) : tr('More'),
          selected: more,
          onTap: () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
    ]);
  }
}

/// All tills, or one of them. Nothing to choose when there is only one.
class TillMenu extends StatelessWidget {
  const TillMenu({super.key, required this.desk});
  final ReportsDesk desk;

  @override
  Widget build(BuildContext context) => MenuAnchor(
        menuChildren: [
          for (final (value, label) in [(null, tr('All tills')), for (final t in desk.tills) (t.value, t.label)])
            MenuItemButton(
              key: ValueKey('till-${value ?? 'all'}'),
              style: MenuItemButton.styleFrom(minimumSize: const Size(180, 48)),
              onPressed: () => desk.chooseTill(value),
              trailingIcon: desk.till == value ? const Icon(Icons.check_rounded) : null,
              child: Text(label),
            ),
        ],
        builder: (context, menu, _) => OutlinedButton.icon(
          key: const ValueKey('reports-till'),
          style: plainKey(context).copyWith(
            minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
            padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
          ),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: const Icon(Icons.point_of_sale_rounded, size: 20),
          label: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: Text(desk.tillName, maxLines: 1, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more_rounded, size: 20),
          ]),
        ),
      );
}

/// A small green light that says the figures are live, and since when.
class _Under extends StatelessWidget {
  const _Under({required this.words, this.liveAt, this.stale = false, this.cutOff = true});
  final String words;
  final DateTime? liveAt;

  /// The last try did not reach the back office: these are its last figures.
  final bool stale;

  /// And that was for want of a connection, not an answer it could not use.
  final bool cutOff;

  @override
  Widget build(BuildContext context) {
    final style = receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted, fontFeatures: Tp.tabular);
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, children: [
      if (words.isNotEmpty) Text(words, style: style),
      if (liveAt != null)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: stale ? Tp.amber : Tp.green, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Flexible(child: Text(!stale ? tr('Live · {0}', [hhmm(liveAt!)]) : (cutOff ? tr('No connection, last at {0}', [hhmm(liveAt!)]) : tr('Could not refresh, last at {0}', [hhmm(liveAt!)])), style: style)),
        ]),
    ]);
  }
}

String _span(DateTime? from, DateTime? to) =>
    from == null ? '' : (to == null || DateUtils.isSameDay(from, to) ? ddmmyy(from) : tr('{0} to {1}', [ddmmyy(from), ddmmyy(to)]));

/// A message where the figures would be, with the way on.
class _Instead extends StatelessWidget {
  const _Instead({required this.icon, required this.title, this.words, this.keys = const []});
  final IconData icon;
  final String title;
  final String? words;
  final List<Widget> keys;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        child: Column(children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(color: context.goRaised, shape: BoxShape.circle),
            child: Icon(icon, size: 28, color: context.goMuted),
          ),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: t.titleMedium?.copyWith(fontSize: 18, fontWeight: FontWeight.w800)),
          if (words != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(words!, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(fontSize: 15, color: context.goMuted))),
            ),
          if (keys.isNotEmpty) ...[const SizedBox(height: 18), Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: keys)],
        ]),
      ),
    );
  }
}

/// Which report is open, whatever kind it is.
class ReportPane extends ConsumerWidget {
  const ReportPane({super.key, required this.desk, required this.id, required this.onOpen, this.heading = true});
  final ReportsDesk desk;

  /// 'live-…', 'device-…' or a key of the back office's catalogue.
  final String id;

  /// Opens another report, by its id.
  final void Function(String id) onOpen;

  /// False when the page's own bar names the report.
  final bool heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (id == 'device-x') return DeviceDayPane(heading: heading);
    if (id == 'device-z') return EndOfDayPane(heading: heading);
    whenBack(ref, () {
      if (desk.demo) return;
      if (desk.catalogue.value == null) unawaited(desk.loadCatalogue());
      if (desk.overview.error != null) unawaited(desk.loadOverview());
      if (desk.report(id).error != null) unawaited(desk.loadReport(id));
    });
    final live = LiveReport.values.where((r) => r.id == id).firstOrNull;
    if (live != null) return _LivePane(desk: desk, report: live, onOpen: onOpen, heading: heading);
    return _EnginePane(desk: desk, report: id, onOpen: onOpen, heading: heading);
  }
}

/// What stands in for figures that are not there: loading, a PIN needed, no
/// connection. Null when there are figures.
Widget? _notYet(BuildContext context, WidgetRef ref, ReportsDesk desk, Asked<Object?> asked, {required bool locked, required VoidCallback again, required void Function(String) onOpen}) {
  if (locked) {
    return _Instead(
      icon: Icons.lock_rounded,
      title: tr('Reports are for managers'),
      words: asked.error ?? tr('A manager can open them here with their PIN.'),
      keys: [
        FilledButton.icon(key: const ValueKey('reports-unlock'), onPressed: () => readWithPin(context, ref, desk), icon: const Icon(Icons.key_rounded), label: Text(tr('Manager\'s PIN'))),
      ],
    );
  }
  if (asked.value != null) return null;
  if (asked.error == null) return const Padding(padding: EdgeInsets.symmetric(vertical: 96), child: Center(child: CircularProgressIndicator()));
  return _Instead(
    icon: asked.status == 0 ? Icons.cloud_off_rounded : Icons.error_outline_rounded,
    title: asked.error!,
    words: asked.status == 0 ? tr('The sales of this device are still here.') : null,
    keys: [
      OutlinedButton(style: plainKey(context), onPressed: again, child: Text(tr('Try again'))),
      if (asked.status == 0) OutlinedButton(style: plainKey(context), onPressed: () => onOpen('device-x'), child: Text(tr('This device'))),
    ],
  );
}

class _LivePane extends ConsumerWidget {
  const _LivePane({required this.desk, required this.report, required this.onOpen, required this.heading});
  final ReportsDesk desk;
  final LiveReport report;
  final void Function(String id) onOpen;
  final bool heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) => DeskLoader(
        desk: desk,
        builder: (context) {
          // The demo's day is this device's, and changes with each sale.
          if (desk.demo) ref.watch(journalProvider);
          final asked = desk.overview;
          final o = desk.demo ? desk.deviceDay() : asked.value;
          final behind = desk.older && !desk.isToday;
          void again() {
            asked.error = null;
            desk.loadOverview();
          }

          final Widget body;
          if (behind) {
            body = _Instead(
              icon: Icons.system_update_alt_rounded,
              title: tr('This period needs the newest back office'),
              words: tr('Today works now. The other reports in the list cover every period.'),
              keys: [
                OutlinedButton(style: plainKey(context), onPressed: () => desk.choosePeriod('today'), child: Text(tr('See today'))),
                if (desk.reports.isNotEmpty) OutlinedButton(style: plainKey(context), onPressed: () => onOpen(desk.reports.first.key), child: Text(desk.reports.first.label)),
              ],
            );
          } else {
            final wait = desk.demo ? null : _notYet(context, ref, desk, asked, locked: desk.liveLocked, again: again, onOpen: onOpen);
            body = wait ?? LayoutBuilder(builder: (context, box) => _LiveBody(desk: desk, report: report, o: o!, onOpen: onOpen, width: box.maxWidth));
          }
          return ReportPage(
            title: liveName(report, unit: desk.unit),
            heading: heading,
            onRefresh: desk.demo ? null : () async => desk.loadOverview(),
            under: _Under(
              words: desk.demo ? tr('Today on this device') : _span(o?.from ?? (desk.isToday ? DateTime.now() : null), o?.to),
              liveAt: desk.isToday && !desk.demo && o != null ? asked.at : null,
              stale: asked.error != null,
              cutOff: asked.status == 0,
            ),
            aside: desk.demo || desk.older || desk.tills.length < 2 ? null : TillMenu(desk: desk),
            children: [
              if (!desk.demo) ...[const SizedBox(height: 14), PeriodRow(desk: desk)],
              const SizedBox(height: 16),
              body,
            ],
          );
        },
      );
}

class _LiveBody extends ConsumerWidget {
  const _LiveBody({required this.desk, required this.report, required this.o, required this.onOpen, required this.width});
  final ReportsDesk desk;
  final LiveReport report;
  final Overview o;
  final void Function(String id) onOpen;
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final go = ref.watch(tapProvider.select((s) => s.config.go));
    final none = _Instead(
      icon: Icons.bar_chart_rounded,
      title: tr('No sales in this period'),
      words: desk.isToday ? tr('The first sale of the day will show here.') : null,
      // Before opening time there is nothing yet of either day to go by, so
      // it is offered whether or not yesterday had sales by now.
      keys: [
        if (desk.isToday && !desk.demo && !desk.older)
          OutlinedButton(key: const ValueKey('see-yesterday'), style: plainKey(context), onPressed: () => desk.choosePeriod('yesterday'), child: Text(tr('See yesterday'))),
      ],
    );
    Widget chart(double height, {VoidCallback? all}) => ReportCard(
          title: _overTime(o.unit),
          onAll: all,
          child: ColumnChart(points: o.points, title: _overTime(o.unit), nowLabel: desk.dates, beforeLabel: _beforeLabel, height: height),
        );
    void open(LiveReport r) => onOpen(r.id);
    // What was sold is counted at its price: with money taken off the bill it
    // comes to more than the net sales, so it says why.
    final unlike = o.discountMinor > 0 ? tr('Before discounts') : null;

    if (report == LiveReport.overview) {
      final wide = width >= 620;
      final gross = o.departments.fold(0, (n, d) => n + d.minor);
      final left = [
        if (o.payments.isNotEmpty) ReportCard(title: tr('Payments'), onAll: () => open(LiveReport.payments), child: RingChart(parts: _few(o.payments, 5), title: tr('Payments'), middle: tr('Taken'))),
        if (go.reportsStaff && o.staff.isNotEmpty) ReportCard(title: tr('Staff'), onAll: () => open(LiveReport.staff), child: RankedBars(rows: o.staff.take(5).toList(), total: o.netMinor)),
      ];
      final right = [
        if (o.departments.isNotEmpty) ReportCard(title: tr('Top departments'), note: unlike, onAll: () => open(LiveReport.departments), child: RankedBars(rows: o.departments.take(5).toList(), total: gross)),
        if (go.reportsProducts && o.products.isNotEmpty) ReportCard(title: tr('Top products'), note: unlike, onAll: () => open(LiveReport.products), child: RankedBars(rows: o.products.take(5).toList(), total: gross, counts: true)),
      ];
      Widget stack(List<Widget> cards) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, c) in cards.indexed) ...[if (i > 0) _gap, c]]);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReportFigures(o: o, today: desk.isToday, wide: wide, live: !desk.demo),
        _gap,
        if (o.empty)
          none
        else ...[
          if (o.points.isNotEmpty && (go.reportsHourly || o.unit != 'hour')) ...[chart(wide ? 200 : 170, all: go.reportsHourly ? () => open(LiveReport.time) : null), _gap],
          if (wide && left.isNotEmpty && right.isNotEmpty)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: stack(left)), _gap, Expanded(child: stack(right))])
          else
            stack([if (o.payments.isNotEmpty) left.first, ...right, ...left.skip(o.payments.isNotEmpty ? 1 : 0)]),
        ],
      ]);
    }

    if (report == LiveReport.time) {
      if (o.empty || o.points.isEmpty) return none;
      final counts = o.points.any((p) => p.count > 0), before = o.points.any((p) => (p.before ?? 0) != 0);
      return _chartAndTable(
        chart(width >= 620 ? 280 : 200),
        ReportSection(
          columns: [
            ReportColumn(switch (o.unit) { 'day' => tr('Day'), 'month' => tr('Month'), _ => tr('Hour') }),
            if (counts) ReportColumn(tr('Sales'), type: 'number'),
            ReportColumn(tr('Net sales'), type: 'money'),
            if (before) ReportColumn(tr('Before'), type: 'money'),
          ],
          rows: [for (final p in o.points) [p.label, if (counts) '${p.count}', moneyLong(p.minor), if (before) p.before == null ? '' : moneyLong(p.before!)]],
          total: [
            tr('Total'),
            if (counts) '${o.points.fold(0, (n, p) => n + p.count)}',
            moneyLong(o.points.fold(0, (n, p) => n + p.minor)),
            if (before) moneyLong(o.points.fold(0, (n, p) => n + (p.before ?? 0))),
          ],
        ),
      );
    }

    final (rows, name, countName) = switch (report) {
      LiveReport.departments => (o.departments, tr('Department'), tr('Quantity')),
      LiveReport.products => (o.products, tr('Product'), tr('Quantity')),
      LiveReport.payments => (o.payments, tr('Paid by'), tr('Payments')),
      LiveReport.staff => (o.staff, tr('Name'), tr('Sales')),
      _ => (o.tills, tr('Till'), tr('Sales')),
    };
    if (rows.isEmpty) {
      return o.empty ? none : _Instead(icon: report.icon, title: report == LiveReport.tills ? tr('This device is the only till here') : tr('Nothing in this period'));
    }
    // The best sellers are of everything sold, not of the ones listed.
    final sum = rows.fold(0, (n, r) => n + r.minor);
    final whole = report == LiveReport.products && o.departments.isNotEmpty ? o.departments.fold(0, (n, r) => n + r.minor) : sum;
    final counts = rows.any((r) => r.count != 0);
    final averages = counts && (report == LiveReport.staff || report == LiveReport.tills);
    return _chartAndTable(
      ReportCard(
        title: switch (report) {
          LiveReport.products => tr('Top products'),
          LiveReport.payments => tr('How it was paid'),
          LiveReport.departments => tr('Sales by department'),
          LiveReport.staff => tr('Sales by staff'),
          _ => tr('Sales by till'),
        },
        note: report == LiveReport.products || report == LiveReport.departments ? unlike : null,
        child: report == LiveReport.payments
            ? RingChart(parts: _few(rows, 5), title: tr('Payments'), middle: tr('Taken'))
            : RankedBars(rows: rows.take(10).toList(), total: whole, counts: report == LiveReport.products),
      ),
      ReportSection(
        columns: [
          ReportColumn(name),
          if (counts) ReportColumn(countName, type: 'number'),
          if (averages) ReportColumn(tr('Average'), type: 'money'),
          ReportColumn(tr('Amount'), type: 'money'),
          ReportColumn(tr('Share'), type: 'percent'),
        ],
        rows: [
          for (final r in rows)
            [
              r.name,
              if (counts) r.many,
              if (averages) r.count == 0 ? '' : moneyLong((r.minor / r.count).round()),
              moneyLong(r.minor),
              if (whole > 0) '${(r.minor * 100 / whole).toStringAsFixed(1)}%' else '',
            ],
        ],
        total: [
          // The back office sends the best sellers only, not every product.
          report == LiveReport.products && rows.length >= 25 ? tr('These {0} products', [rows.length]) : tr('Total'),
          if (counts) countWords(rows.fold<num>(0, (n, r) => n + r.count)),
          if (averages) '',
          moneyLong(sum),
          if (whole > 0) '${(sum * 100 / whole).toStringAsFixed(1)}%' else '',
        ],
      ),
    );
  }

  String? get _beforeLabel => o.before == null ? null : (o.before!.label.isEmpty ? tr('Before') : tr(o.before!.label));

  /// At most [n] parts in a ring; the small ones together as Other.
  static List<Ranked> _few(List<Ranked> all, int n) => all.length <= n
      ? all
      : [
          ...all.take(n - 1),
          Ranked(tr('Other'), all.skip(n - 1).fold(0, (a, r) => a + r.minor), count: all.skip(n - 1).fold<num>(0, (a, r) => a + r.count)),
        ];

  static Widget _chartAndTable(Widget chart, ReportSection table) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        chart,
        _gap,
        Card(clipBehavior: Clip.antiAlias, child: ReportTable(section: table)),
      ]);
}

/// The figures a manager asks first: what was taken, large, and the rest
/// beside it, each with how it stands against the period before.
class ReportFigures extends StatelessWidget {
  const ReportFigures({super.key, required this.o, required this.today, required this.wide, this.live = true});
  final Overview o;

  /// They come again by themselves, so a change rolls into place.
  final bool live;
  final bool today;
  final bool wide;

  /// "8% more than yesterday", and whether that is up.
  static (String, bool?) change(int now, int before, {required bool today, String Function(int) value = moneyLong}) {
    // Yesterday's figures stop at this time of day, so they say "by now": the
    // whole of yesterday may well have been more.
    String was() => today ? tr('{0} by now yesterday', [value(before)]) : tr('{0} before', [value(before)]);
    if (now == before) return (today ? tr('Same as yesterday') : tr('Same as before'), null);
    if (before == 0) return (today ? tr('None by now yesterday') : tr('None before'), null);
    // Nothing yet, or less than nothing then: a share of it would mislead.
    if (now == 0 || before < 0) return (was(), null);
    final up = now > before;
    final by = ((now - before).abs() * 100 / before).round();
    if (by > 999) return (was(), up);
    if (by == 0) return (today ? tr('About the same as yesterday') : tr('About the same as before'), null);
    return (
      up
          ? (today ? tr('{0}% more than yesterday', [by]) : tr('{0}% more than before', [by]))
          : (today ? tr('{0}% less than yesterday', [by]) : tr('{0}% less than before', [by])),
      up,
    );
  }

  @override
  Widget build(BuildContext context) {
    final b = o.before;
    (String, bool?)? against(int now, int? before, {String Function(int) value = moneyLong}) =>
        before == null || (now == 0 && before == 0) ? null : change(now, before, today: today, value: value);
    String ofSales(int minor) => minor > 0 && o.netMinor > 0 ? tr('{0}% of net sales', [(minor * 1000 / o.netMinor).round() / 10]) : '';
    final small = [
      _Figure(tr('Sales'), '${o.sales}', live: live, change: against(o.sales, b?.sales, value: (n) => '$n')),
      _Figure(tr('Average'), moneyLong(o.averageMinor), live: live, change: against(o.averageMinor, b?.averageMinor)),
      if (o.refundsMinor != null)
        _Figure(
          o.refundCount > 0 ? tr('Refunds ({0})', [o.refundCount]) : tr('Refunds'),
          moneyLong(o.refundsMinor!),
          live: live,
          change: against(o.refundsMinor!, b?.refundsMinor),
          moreIsBad: true,
        ),
      _Figure(tr('Discounts'), moneyLong(o.discountMinor), live: live, words: ofSales(o.discountMinor)),
      if (o.tipsMinor > 0) _Figure(tr('Tips'), moneyLong(o.tipsMinor), live: live, words: ofSales(o.tipsMinor)),
      if (o.covers > 0) _Figure(tr('Covers'), '${o.covers}', live: live, words: tr('{0} each', [moneyLong((o.netMinor / o.covers).round())])),
    ];
    final hero = _Figure(tr('Net sales'), moneyLong(o.netMinor), live: live, change: against(o.netMinor, b?.netMinor), large: true);
    // Large letters: one under another, where nothing has to shrink.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    if (wide && !large) {
      return IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(flex: 4, child: hero),
          _gap,
          Expanded(flex: 7, child: _grid(small, small.length > 4 || small.length == 3 ? 3 : 2, stretch: true)),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [hero, _gap, _grid(small, large ? 1 : 2)]);
  }

  /// Rows filled from edge to edge; a short last row stretches over it.
  static Widget _grid(List<Widget> tiles, int across, {bool stretch = false}) {
    Widget row(int from) => Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = from; i < from + across && i < tiles.length; i++) ...[if (i > from) _gap, Expanded(child: tiles[i])],
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < tiles.length; i += across) ...[
        if (i > 0) _gap,
        if (stretch) Expanded(child: row(i)) else IntrinsicHeight(child: row(i)),
      ],
    ]);
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.change, this.words = '', this.large = false, this.moreIsBad = false, this.live = false});
  final String label;
  final String value;
  final (String, bool?)? change;
  final String words;
  final bool large;

  /// More refunds is not good news.
  final bool moreIsBad;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final figure = t.headlineMedium?.copyWith(fontSize: large ? 38 : 23, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: large ? -0.8 : -0.3, fontFeatures: Tp.tabular);
    final up = change?.$2;
    final under = change?.$1 ?? words;
    // Up is good, unless it is refunds. Down is said, not shouted.
    final ink = up == null || !up ? context.goMuted : (moreIsBad ? refundInk(context) : context.goLimeInk);
    return Semantics(
      label: [label, value, if (under.isNotEmpty) under].join(', '),
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: EdgeInsets.fromLTRB(large ? 18 : 16, large ? 16 : 13, 12, large ? 16 : 13),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: large ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
            Text(label, style: t.bodyMedium?.copyWith(fontSize: large ? 15 : 14, color: context.goMuted)),
            SizedBox(height: large ? 4 : 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: live ? RollingText(value, style: figure) : Text(value, style: figure),
            ),
            if (under.isNotEmpty) ...[
              SizedBox(height: large ? 8 : 4),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (up != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 3, top: 1),
                    child: Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: large ? 18 : 16, color: ink),
                  ),
                Expanded(child: Text(under, style: t.bodySmall?.copyWith(fontSize: large ? 15 : 13, color: context.goMuted, fontFeatures: Tp.tabular))),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

/// A report of the back office's own, run over the chosen period and till.
class _EnginePane extends ConsumerWidget {
  const _EnginePane({required this.desk, required this.report, required this.onOpen, required this.heading});
  final ReportsDesk desk;
  final String report;
  final void Function(String id) onOpen;
  final bool heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) => DeskLoader(
        desk: desk,
        report: report,
        builder: (context) {
          final asked = desk.report(report);
          final r = asked.value;
          final listed = desk.reports.where((x) => x.key == report).firstOrNull;
          void again() {
            asked.error = null;
            desk.loadReport(report);
          }

          final from = DateTime.tryParse('${r?['from'] ?? ''}')?.toLocal(), to = DateTime.tryParse('${r?['to'] ?? ''}')?.toLocal();
          return ReportPage(
            title: listed?.label ?? '${r?['name'] ?? tr('Report')}',
            heading: heading,
            onRefresh: () => desk.loadReport(report),
            under: _Under(words: _span(from, to), liveAt: desk.isToday && r != null ? asked.at : null, stale: asked.error != null, cutOff: asked.status == 0),
            aside: desk.tills.length < 2 ? null : TillMenu(desk: desk),
            children: [
              if (listed != null && listed.description.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 6), child: Text(listed.description, style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted))),
              const SizedBox(height: 14),
              PeriodRow(desk: desk),
              const SizedBox(height: 16),
              _notYet(context, ref, desk, asked, locked: desk.locked, again: again, onOpen: onOpen) ?? _body(context, r!),
            ],
          );
        },
      );

  Widget _body(BuildContext context, Map<String, dynamic> r) {
    final cards = [for (final h in (r['highlights'] as List? ?? const [])) if (h is Map) h];
    final sections = [for (final s in (r['sections'] as List? ?? const [])) if (s is Map) ReportSection.fromServer(Map<String, dynamic>.from(s))];
    final nothing = sections.every((s) => s.rows.isEmpty);
    if (nothing) return _Instead(icon: Icons.bar_chart_rounded, title: tr('Nothing in this period'), words: tr('Try another period, or all tills.'));
    final first = sections.first;
    final chart = SectionChart.of(first);
    return LayoutBuilder(builder: (context, box) {
      final across = MediaQuery.textScalerOf(context).scale(1) > 1.5 ? 1 : (box.maxWidth >= 620 ? 3 : 2);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (cards.isNotEmpty) ...[
          ReportFigures._grid([for (final h in cards) _Figure('${h['label'] ?? ''}', '${h['value'] ?? ''}', words: '${h['hint'] ?? ''}')], across),
          _gap,
        ],
        if (chart != null) ...[
          ReportCard(
            title: first.title.isEmpty || first.title.toLowerCase() == chart.title.toLowerCase() ? chart.title : '${first.title} · ${chart.title}',
            child: chart.overTime
                ? ColumnChart(
                    points: [for (final x in chart.rows) SeriesPoint(x.name, x.minor)],
                    title: first.title,
                    height: box.maxWidth >= 620 ? 220 : 180,
                    value: chart.say,
                    axis: chart.money ? axisMoney : SectionChart.plain,
                    least: chart.money ? 10 : 100,
                  )
                : RankedBars(rows: chart.rows.take(8).toList(), total: chart.rows.fold<int>(0, (n, x) => n + x.minor), value: chart.say),
          ),
          _gap,
        ],
        for (final (i, s) in sections.indexed) ...[
          if (i > 0) _gap,
          if (s.title.isEmpty)
            Card(clipBehavior: Clip.antiAlias, child: ReportTable(section: s))
          else
            ReportCard(title: s.title, flush: true, child: ReportTable(key: ValueKey('$report-$i'), section: s)),
        ],
      ]);
    });
  }
}
