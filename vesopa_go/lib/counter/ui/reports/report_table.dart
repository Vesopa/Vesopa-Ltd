/// A report's table, and the chart its figures can be drawn as.
///
/// The first column stays put while the rest goes sideways, so a figure never
/// loses its name; numbers stand at the right in even figures, and the total
/// is heavier.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../../data/receipts.dart' show moneyLong;
import '../receipt_bits.dart';
import 'report_data.dart';

@immutable
class ReportColumn {
  const ReportColumn(this.label, {this.key = '', this.type = 'text'});
  final String key;
  final String label;

  /// 'text', 'money', 'number' or 'percent', as the back office says.
  final String type;
  bool get numeric => type == 'money' || type == 'number' || type == 'percent';
}

/// One table: the words of every cell, and the numbers behind them.
@immutable
class ReportSection {
  const ReportSection({this.title = '', required this.columns, required this.rows, this.values = const [], this.total});
  final String title;
  final List<ReportColumn> columns;
  final List<List<String>> rows;

  /// The numbers of each row, null where the cell is words.
  final List<List<num?>> values;
  final List<String>? total;

  /// From the back office's answer. An older one sends only the words, so the
  /// numbers are read back out of them.
  factory ReportSection.fromServer(Map<String, dynamic> s) {
    final columns = [
      for (final c in (s['columns'] as List? ?? const [])) if (c is Map) ReportColumn('${c['label'] ?? c['key'] ?? ''}', key: '${c['key'] ?? ''}', type: '${c['type'] ?? 'text'}'),
    ];
    List<num?> numbers(Map<dynamic, dynamic> row) {
      final raw = row['raw'] as List?;
      final words = row['values'] as List? ?? const [];
      return [
        for (var i = 0; i < columns.length; i++)
          if (!columns[i].numeric)
            null
          else if (raw != null)
            (i < raw.length && raw[i] is num ? raw[i] as num : null)
          else
            _read(i < words.length ? '${words[i] ?? ''}' : '', columns[i].type),
      ];
    }

    List<String> words(Map<dynamic, dynamic> row, List<num?> n) {
      final v = row['values'] as List? ?? const [];
      return [
        for (var i = 0; i < columns.length; i++)
          columns[i].type == 'money' && n[i] != null && (i >= v.length || '${v[i] ?? ''}'.isNotEmpty) ? moneyLong(n[i]!.round()) : (i < v.length ? '${v[i] ?? ''}' : ''),
      ];
    }

    final rows = [for (final r in (s['rows'] as List? ?? const [])) if (r is Map) r];
    final values = [for (final r in rows) numbers(r)];
    final total = s['total'] is Map ? s['total'] as Map : null;
    return ReportSection(
      title: '${s['title'] ?? ''}',
      columns: columns,
      rows: [for (var i = 0; i < rows.length; i++) words(rows[i], values[i])],
      values: values,
      total: total == null ? null : words(total, numbers(total)),
    );
  }

  static num? _read(String s, String type) {
    final n = num.tryParse(s.replaceAll(RegExp(r'[^0-9.\-]'), ''));
    return n == null ? null : (type == 'money' ? (n * 100).round() : n);
  }
}

/// What a section can be drawn as: columns when its names are hours, days or
/// months, else ranked bars. Null when a chart would say nothing: one row, a
/// list of single transactions, or a mix of unlike figures.
@immutable
class SectionChart {
  const SectionChart({required this.title, required this.overTime, required this.rows, required this.money});
  final String title;
  final bool overTime;

  /// The amounts in minor units; a plain number in hundredths, so seven and a
  /// half hours are not drawn as eight.
  final List<Ranked> rows;
  final bool money;

  /// One of the amounts as it is read.
  String say(int v) => money ? moneyLong(v) : plain(v);

  /// 750 is 7.5, and 1200 is 12.
  static String plain(int hundredths) => hundredths % 100 == 0 ? '${hundredths ~/ 100}' : (hundredths / 100).toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');

  static final _hour = RegExp(r'^\d{1,2}(:\d{2}|\s?[ap]m)(\s*(-|–|to)\s*\d{1,2}(:\d{2}|\s?[ap]m))?$', caseSensitive: false);
  static final _day = RegExp(
    r'^(\d{1,2}[/-]\d{1,2}([/-]\d{2,4})?|\d{4}-\d{2}(-\d{2})?|(mon|tue|wed|thu|fri|sat|sun)[a-z]*(,? \d.*)?|(\d{1,2} )?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*( \d{2,4})?)$',
    caseSensitive: false,
  );
  static const _best = ['net_minor', 'total_minor', 'sales_minor', 'gross_minor', 'week_minor', 'value_minor', 'cost_minor'];

  static SectionChart? of(ReportSection s) {
    final name = s.columns.indexWhere((c) => !c.numeric);
    if (name < 0 || s.columns[name].label.trim().isEmpty || s.rows.length < 2) return null;
    if (s.title.toLowerCase().contains('summary')) return null;
    var value = -1;
    for (final k in _best) {
      value = s.columns.indexWhere((c) => c.type == 'money' && c.key == k);
      if (value >= 0) break;
    }
    if (value < 0) value = s.columns.indexWhere((c) => c.type == 'money');
    if (value < 0) value = s.columns.indexWhere((c) => c.type == 'number');
    if (value < 0) return null;
    final money = s.columns[value].type == 'money';
    final names = [for (final r in s.rows) r[name].trim()];
    final amounts = [for (final v in s.values) ((v[value] ?? 0) * (money ? 1 : 100)).round()];
    // One name twice is a list of happenings, not a breakdown.
    if (names.toSet().length != names.length || amounts.any((v) => v < 0) || amounts.where((v) => v > 0).length < 2) return null;
    final hours = names.every(_hour.hasMatch), days = names.every(_day.hasMatch);
    if (!hours && !days && names.where((n) => RegExp(r'\d{1,2}[:/]\d{2}|^#?[0-9a-f-]{8,}$', caseSensitive: false).hasMatch(n)).length * 2 > names.length) return null;
    final rows = [for (var i = 0; i < names.length; i++) Ranked(names[i].isEmpty ? tr('Other') : names[i], amounts[i])];
    final title = s.columns[value].label;
    if ((hours || days) && rows.length <= 62) return SectionChart(title: title, overTime: true, rows: rows, money: money);
    return SectionChart(title: title, overTime: false, rows: (rows..sort((a, b) => b.minor.compareTo(a.minor))), money: money);
  }
}

class ReportTable extends StatefulWidget {
  const ReportTable({super.key, required this.section});
  final ReportSection section;

  @override
  State<ReportTable> createState() => _ReportTableState();
}

class _ReportTableState extends State<ReportTable> {
  static const _page = 50;
  int _shown = _page;
  final _sideways = ScrollController();

  @override
  void dispose() {
    _sideways.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.section;
    final t = receiptLetters(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final line = Theme.of(context).colorScheme.outlineVariant;
    if (s.rows.isEmpty) {
      return Padding(padding: const EdgeInsets.fromLTRB(18, 4, 18, 18), child: Text(tr('Nothing in this period'), style: t.bodyMedium?.copyWith(fontSize: 15, color: context.goMuted)));
    }
    final head = t.bodySmall!.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: context.goMuted);
    final body = t.bodyMedium!.copyWith(fontSize: 15, height: 1.2, fontFeatures: Tp.tabular);
    final bold = body.copyWith(fontWeight: FontWeight.w800);
    final rows = s.rows.take(_shown).toList();
    final many = s.columns.length;

    // The width each column wants: its heading, its total and its three
    // longest cells, which is close enough without measuring every one.
    double wide(String text, TextStyle style) =>
        (TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context), maxLines: 1)..layout()).width;
    double wants(int c) {
      final cells = [for (final r in rows) r[c]]..sort((a, b) => b.length - a.length);
      final cell = [for (final x in cells.take(3)) wide(x, body), wide(s.total?[c] ?? '', bold)].reduce(math.max);
      // A long heading takes two lines before it widens a column of figures.
      final title = wide(s.columns[c].label, head);
      return math.max(cell, title > cell && s.columns[c].label.contains(' ') ? math.max(cell, title * 0.62) : title).ceilToDouble() + 2;
    }

    return LayoutBuilder(builder: (context, box) {
      const side = 18.0;
      final rest = [for (var c = 1; c < many; c++) s.columns[c].numeric ? wants(c) : math.min(wants(c), 230.0 * scale)];
      final room = box.maxWidth - side * 2;
      final mine = wants(0);
      // Closer together before a last column is left half off a phone.
      final bare = mine + rest.fold(0.0, (a, w) => a + w);
      final gap = [22.0, 17.0, 12.0].firstWhere((g) => bare + g * rest.length <= room, orElse: () => 22.0);
      final others = rest.fold(0.0, (a, w) => a + w + gap);
      final fits = mine + others <= room;
      // Too many columns: the names keep up to two fifths and the rest moves.
      final first = fits ? room - others : math.min(mine + 10, math.max(104.0, room * 0.4));
      final tall = 44.0 * math.max(1, scale), headTall = 42.0 * math.max(1, scale);

      Widget cell(String text, TextStyle style, {required bool right, required double width, EdgeInsets pad = EdgeInsets.zero, double inner = 0}) => Container(
            width: width + pad.horizontal,
            padding: pad + EdgeInsets.only(right: inner),
            alignment: right ? Alignment.centerRight : Alignment.centerLeft,
            child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: right ? TextAlign.right : TextAlign.left, style: style),
          );
      Widget band(double height, Widget child, {bool heading = false, bool total = false}) => Container(
            height: height,
            decoration: BoxDecoration(color: total ? context.goRaised : null, border: heading ? null : Border(top: BorderSide(color: line))),
            child: child,
          );
      Widget names(int c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            band(headTall, cell(s.columns[c].label, head, right: false, width: first, pad: const EdgeInsets.only(left: side), inner: fits ? 0 : 8), heading: true),
            for (final r in rows) band(tall, cell(r[c], body, right: false, width: first, pad: const EdgeInsets.only(left: side), inner: fits ? 0 : 8)),
            if (s.total != null) band(tall, cell(s.total![c].isEmpty ? tr('Total') : s.total![c], bold, right: false, width: first, pad: const EdgeInsets.only(left: side), inner: fits ? 0 : 8), total: true),
          ]);
      Widget line2(List<String> cells, TextStyle style, {bool heading = false, bool total = false}) => band(
            heading ? headTall : tall,
            Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var c = 1; c < many; c++) cell(cells[c], style, right: s.columns[c].numeric, width: rest[c - 1], pad: EdgeInsets.only(left: gap)),
              const SizedBox(width: side),
            ]),
            heading: heading,
            total: total,
          );
      final figures = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        line2([for (final c in s.columns) c.label], head, heading: true),
        for (final r in rows) line2(r, body),
        if (s.total != null) line2(s.total!, bold, total: true),
      ]);

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (many == 1)
          names(0)
        else
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: first + side,
              decoration: fits ? null : BoxDecoration(border: Border(right: BorderSide(color: line))),
              child: names(0),
            ),
            Expanded(
              child: fits
                  ? figures
                  : Scrollbar(
                      controller: _sideways,
                      thumbVisibility: true,
                      child: SingleChildScrollView(controller: _sideways, scrollDirection: Axis.horizontal, child: figures),
                    ),
            ),
          ]),
        if (s.rows.length > rows.length)
          Container(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: line))),
            child: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 52), foregroundColor: context.goLimeInk),
              onPressed: () => setState(() => _shown += _page * 4),
              child: Text(tr('Show more: {0} of {1} shown', [rows.length, s.rows.length])),
            ),
          ),
      ]);
    });
  }
}
