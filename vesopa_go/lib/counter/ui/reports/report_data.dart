/// What the Reports page reads: the venue over a period (the back office's
/// overview, its older `today`, or this device's own day), and any report of
/// the back office's catalogue.
///
/// [ReportsDesk] holds what is chosen (the period, the till, who is reading)
/// for the whole visit, so going from Departments to Staff asks nothing again.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';

import '../../data/day_report.dart';
import '../../data/journal.dart';
import '../receipt_view.dart' show ddmmyy, payKind;

int _n(Object? v) => v is num ? v.round() : (num.tryParse('${v ?? ''}') ?? 0).round();
num _q(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, dynamic>.from(x)];

/// The periods in the order they are offered: the first few as pills, the
/// rest under More. The keys are the back office's own (reports.js RANGES).
const periodPills = ['today', 'yesterday', 'last_7_days', 'this_month', 'custom'];
const periodMore = ['last_30_days', 'this_week', 'last_week', 'last_month', 'this_year', 'last_year'];

String periodName(String key) => switch (key) {
      'today' => tr('Today'),
      'yesterday' => tr('Yesterday'),
      'last_7_days' => tr('Last 7 days'),
      'last_30_days' => tr('Last 30 days'),
      'this_week' => tr('This week'),
      'last_week' => tr('Last week'),
      'this_month' => tr('This month'),
      'last_month' => tr('Last month'),
      'this_year' => tr('This year'),
      'last_year' => tr('Last year'),
      'custom' => tr('Pick dates'),
      _ => key.replaceAll('_', ' '),
    };

/// One of the ranked figures: a department, a product, a till, a way to pay.
@immutable
class Ranked {
  const Ranked(this.name, this.minor, {this.count = 0});
  final String name;
  final int minor;

  /// How many; a part of one for what is sold by weight.
  final num count;

  /// 12, or 0.75: never 0.7500000001.
  String get many => countWords(count);
}

String countWords(num n) => n == n.roundToDouble() ? '${n.round()}' : n.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

/// One column of the sales over time.
@immutable
class SeriesPoint {
  const SeriesPoint(this.label, this.minor, {this.count = 0, this.before});
  final String label;
  final int minor;
  final int count;

  /// The same hour or day in the period before; null when there is none.
  final int? before;
}

/// The figures of the period before, to compare with.
@immutable
class Before {
  const Before({required this.label, required this.sales, required this.netMinor, required this.averageMinor, required this.refundsMinor});
  final String label;
  final int sales;
  final int netMinor;
  final int averageMinor;
  final int refundsMinor;
}

/// The venue (or this device) over one period.
@immutable
class Overview {
  const Overview({
    required this.sales,
    required this.netMinor,
    required this.averageMinor,
    this.covers = 0,
    this.tipsMinor = 0,
    this.discountMinor = 0,
    this.refundsMinor,
    this.refundCount = 0,
    this.before,
    this.unit = 'hour',
    this.points = const [],
    this.payments = const [],
    this.departments = const [],
    this.products = const [],
    this.staff = const [],
    this.tills = const [],
    this.from,
    this.to,
  });

  final int sales;
  final int netMinor;
  final int averageMinor;
  final int covers;
  final int tipsMinor;
  final int discountMinor;

  /// Null when the back office is older and does not say.
  final int? refundsMinor;
  final int refundCount;
  final Before? before;

  /// 'hour', 'day' or 'month': what one column of [points] is.
  final String unit;
  final List<SeriesPoint> points;
  final List<Ranked> payments;
  final List<Ranked> departments;
  final List<Ranked> products;
  final List<Ranked> staff;
  final List<Ranked> tills;
  final DateTime? from;
  final DateTime? to;

  bool get empty => sales == 0 && netMinor == 0;

  /// Biggest first, whoever sorted them.
  static List<Ranked> _ranked(Object? v, {String count = 'count'}) => [
        for (final m in _list(v)) Ranked('${m['name'] ?? ''}'.trim().isEmpty ? tr('Other') : '${m['name']}', _n(m['total_minor']), count: _q(m[count])),
      ]..sort((a, b) => b.minor.compareTo(a.minor));

  /// Card is one line however it was read, as the till's X report has it.
  static List<Ranked> _payments(Object? v) {
    final out = <String, (int, int)>{};
    for (final m in _list(v)) {
      final name = payMethodName('${m['method'] ?? ''}');
      final a = out[name] ?? (0, 0);
      out[name] = (a.$1 + _n(m['total_minor']), a.$2 + _n(m['count']));
    }
    return [for (final e in out.entries) Ranked(e.key, e.value.$1, count: e.value.$2)]..sort((a, b) => b.minor.compareTo(a.minor));
  }

  /// POST /api/tap/reports/overview.
  factory Overview.fromServer(Map<String, dynamic> r) {
    final series = r['series'] is Map ? Map<String, dynamic>.from(r['series'] as Map) : const <String, dynamic>{};
    final b = r['previous'] is Map ? Map<String, dynamic>.from(r['previous'] as Map) : null;
    return Overview(
      sales: _n(r['sales']),
      netMinor: _n(r['net_minor']),
      averageMinor: _n(r['average_minor']),
      covers: _n(r['covers']),
      tipsMinor: _n(r['tips_minor']),
      discountMinor: _n(r['discount_minor']),
      refundsMinor: _n(r['refunds_minor']),
      refundCount: _n(r['refund_count']),
      before: b == null
          ? null
          : Before(label: '${b['label'] ?? ''}', sales: _n(b['sales']), netMinor: _n(b['net_minor']), averageMinor: _n(b['average_minor']), refundsMinor: _n(b['refunds_minor'])),
      unit: '${series['unit'] ?? 'hour'}',
      points: [
        for (final p in _list(series['points']))
          SeriesPoint('${p['label'] ?? p['key'] ?? ''}', _n(p['total_minor']), count: _n(p['count']), before: p['previous_minor'] == null ? null : _n(p['previous_minor'])),
      ],
      payments: _payments(r['payments']),
      departments: _ranked(r['departments'], count: 'quantity'),
      products: _ranked(r['products'], count: 'quantity'),
      staff: _ranked(r['staff']),
      tills: _ranked(r['terminals']),
      from: DateTime.tryParse('${r['from'] ?? ''}')?.toLocal(),
      to: DateTime.tryParse('${r['to'] ?? ''}')?.toLocal(),
    );
  }

  /// GET /api/tap/today: all an older back office has, and today only.
  factory Overview.fromToday(Map<String, dynamic> r) {
    final hours = {for (final h in _list(r['hours'])) _n(h['hour']): _n(h['total_minor'])};
    return Overview(
      sales: _n(r['sales']),
      netMinor: _n(r['net_minor']),
      averageMinor: _n(r['average_minor']),
      covers: _n(r['covers']),
      tipsMinor: _n(r['tips_minor']),
      discountMinor: _n(r['discount_minor']),
      points: _hours(hours),
      payments: _payments(r['payments']),
      departments: _ranked(r['departments']),
      products: _ranked(r['products'], count: 'quantity'),
      staff: _ranked(r['staff']),
    );
  }

  /// This device's own day: the demo, which has no back office.
  factory Overview.fromDevice(DayReport r) => Overview(
        sales: r.sales,
        netMinor: r.netMinor,
        averageMinor: r.averageMinor,
        tipsMinor: r.tipsMinor,
        discountMinor: r.discountMinor,
        refundsMinor: r.refundsMinor,
        refundCount: r.refundCount,
        points: _hours(r.byHour),
        payments: [
          if (r.cardMinor != 0) Ranked(tr('Card'), r.cardMinor),
          if (r.cashMinor != 0) Ranked(tr('Cash'), r.cashMinor),
          for (final e in r.creditMinor.entries) Ranked(payKind(e.key), e.value),
        ]..sort((a, b) => b.minor.compareTo(a.minor)),
        departments: [for (final s in r.byCategory) Ranked(s.label, s.minor, count: s.count)],
        products: [for (final s in r.byProduct.take(25)) Ranked(s.label, s.minor, count: s.count)],
        staff: [for (final s in r.byClerk) Ranked(s.label, s.minor, count: s.count)],
      );

  /// From the first hour traded to the last, the quiet ones at nothing.
  static List<SeriesPoint> _hours(Map<int, int> by) {
    if (by.isEmpty) return const [];
    final first = by.keys.reduce((a, b) => a < b ? a : b), last = by.keys.reduce((a, b) => a > b ? a : b);
    return [for (var h = first; h <= last; h++) SeriesPoint('${h.toString().padLeft(2, '0')}:00', by[h] ?? 0)];
  }
}

/// A way to pay in the words the staff use.
String payMethodName(String m) => switch (m.toLowerCase()) {
      'cash' => tr('Cash'),
      'card' || 'dojo' || 'machine' || 'tap' => tr('Card'),
      'teya' => tr('Card (Teya)'),
      'voucher' => tr('Voucher'),
      'gift_card' || 'gift' || 'giftcard' => tr('Gift card'),
      'points' => tr('Points'),
      'deposit' => tr('Deposit'),
      _ => m.isEmpty ? tr('Other') : '${m[0].toUpperCase()}${m.substring(1).replaceAll('_', ' ')}',
    };

/// A report of the back office's catalogue.
@immutable
class CatalogueReport {
  const CatalogueReport(this.key, this.label, this.group, this.description);
  final String key;
  final String label;
  final String group;
  final String description;
}

/// One answer being waited for, had, or refused.
class Asked<T> {
  T? value;
  String? error;
  int status = 0;
  bool busy = false;
  DateTime? at;
}

class ReportsDesk extends ChangeNotifier {
  ReportsDesk(this._box, {Clerk? reader}) : reader = reader ?? _box.read(tapProvider).clerk {
    if (!demo) loadCatalogue();
  }

  final ProviderContainer _box;

  /// Whose PIN goes with each question: the clerk signed on, or a manager who
  /// typed theirs. Kept for this visit to the page and no longer.
  Clerk? reader;

  /// The reader may not read these: a manager's PIN is needed.
  bool locked = false;

  /// The same for the live figures: an older back office gives today to anyone.
  bool get liveLocked => locked && !older;

  /// The PIN has been asked for by itself once; after that it is a key to press.
  bool pinOffered = false;

  String period = 'today';
  DateTimeRange? custom;
  String? till;

  /// The back office has no overview yet: only its `today`.
  bool older = false;

  final catalogue = Asked<Map<String, dynamic>>();
  final overview = Asked<Overview>();
  final _reports = <String, Asked<Map<String, dynamic>>>{};
  int _turn = 0;

  bool get demo => _box.read(tapProvider).demo;
  TapApi get _api => _box.read(apiProvider);
  bool get isToday => period == 'today';

  List<({String key, String label})> get groups => [for (final g in _list(catalogue.value?['groups'])) (key: '${g['key']}', label: '${g['label']}')];
  List<CatalogueReport> get reports => [for (final r in _list(catalogue.value?['reports'])) CatalogueReport('${r['key']}', '${r['label']}', '${r['group']}', '${r['description'] ?? ''}')];

  /// The tills the venue has, as (what is asked for, what is read).
  List<({String value, String label})> get tills => [for (final t in _list(catalogue.value?['terminals'])) (value: '${t['value'] ?? t['key'] ?? t['label']}', label: '${t['label']}')];
  String get tillName => tills.where((t) => t.value == till).firstOrNull?.label ?? tr('All tills');

  /// The dates in words, for a period that does not say its own.
  String get dates {
    final c = custom;
    if (period != 'custom' || c == null) return periodName(period);
    return DateUtils.isSameDay(c.start, c.end) ? ddmmyy(c.start) : tr('{0} to {1}', [ddmmyy(c.start), ddmmyy(c.end)]);
  }

  /// What a column of the sales is, before the figures have come.
  String get unit {
    final o = overview.value;
    if (o != null) return o.unit;
    if (period == 'custom') return custom != null && DateUtils.isSameDay(custom!.start, custom!.end) ? 'hour' : 'day';
    return switch (period) { 'today' || 'yesterday' => 'hour', 'this_year' || 'last_year' => 'month', _ => 'day' };
  }

  Asked<Map<String, dynamic>> report(String key) => _reports.putIfAbsent(key, Asked.new);

  void choosePeriod(String key, [DateTimeRange? dates]) {
    period = key;
    custom = key == 'custom' ? dates : null;
    _fresh();
  }

  void chooseTill(String? value) {
    till = value;
    _fresh();
  }

  void readAs(Clerk c) {
    reader = c;
    locked = false;
    _fresh();
  }

  /// Everything had so far was for another period, till or reader.
  void _fresh() {
    _turn++;
    overview
      ..value = null
      ..error = null
      ..busy = false;
    _reports.clear();
    notifyListeners();
  }

  String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  String? get _from => period == 'custom' && custom != null ? _day(custom!.start) : null;
  String? get _to => period == 'custom' && custom != null ? _day(custom!.end) : null;

  Future<void> loadCatalogue() async {
    if (catalogue.busy) return;
    catalogue
      ..busy = true
      ..error = null;
    notifyListeners();
    try {
      catalogue
        ..value = await _api.reportCatalogue()
        ..error = null;
    } on TapApiError catch (e) {
      catalogue
        ..error = e.message
        ..status = e.status;
    }
    catalogue.busy = false;
    notifyListeners();
  }

  /// Something answered: if there was no connection when the list was asked
  /// for, it can be had now.
  void _answered() {
    if (!catalogue.busy && catalogue.value == null && catalogue.error != null && catalogue.status == 0) loadCatalogue();
  }

  /// [ask] into [into], unless the period, till or reader changed meanwhile.
  Future<void> _into<T>(Asked<T> into, Future<T> Function(Clerk who) ask) async {
    if (into.busy || locked) return;
    final who = reader;
    if (who == null) {
      locked = true;
      notifyListeners();
      return;
    }
    final turn = _turn;
    into.busy = true;
    if (into.value == null) notifyListeners();
    try {
      final v = await ask(who);
      if (turn != _turn) return;
      into
        ..value = v
        ..error = null
        ..at = DateTime.now();
      _answered();
    } on TapApiError catch (e) {
      if (turn != _turn) return;
      into
        ..error = e.message
        ..status = e.status;
      if (e.status == 403) locked = true;
    }
    into.busy = false;
    notifyListeners();
  }

  Future<void> loadOverview() async {
    if (demo) return;
    // Today needs nobody's PIN on an older back office, so it asks for none.
    if (older) return _loadToday();
    await _into(overview, (who) async => Overview.fromServer(
          await _api.reportOverview(period: period, from: _from, to: _to, terminal: till, clerkId: who.id, pin: who.pin),
        ));
    if (overview.status == 404 && overview.error != null && !older) {
      older = true;
      till = null;
      overview
        ..error = null
        ..status = 0;
      notifyListeners();
      await _loadToday();
    }
  }

  Future<void> _loadToday() async {
    if (!isToday || overview.busy) return;
    final turn = _turn;
    overview.busy = true;
    if (overview.value == null) notifyListeners();
    try {
      final v = Overview.fromToday(await _api.today());
      if (turn != _turn) return;
      overview
        ..value = v
        ..error = null
        ..at = DateTime.now();
      _answered();
    } on TapApiError catch (e) {
      if (turn != _turn) return;
      overview
        ..error = e.message
        ..status = e.status;
    }
    overview.busy = false;
    notifyListeners();
  }

  Future<void> loadReport(String key) => _into(
        report(key),
        (who) => _api.runReport(report: key, period: period, from: _from, to: _to, terminal: till, clerkId: who.id, pin: who.pin),
      );

  /// What the demo shows: this device's own day.
  Overview deviceDay() => Overview.fromDevice(DayReport.of(_box.read(journalProvider).sales));
}
