/// The charts of the Reports page, drawn here: columns over time, a ring of
/// shares, and ranked bars.
///
/// One hue for amounts, the device's accent. Only the ring uses more, and
/// every part of it is named with its value beside it, so nothing is told by
/// colour alone.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../../data/receipts.dart' show moneyLong;
import '../receipt_bits.dart';
import 'report_data.dart';

/// The accent as a mark: raw lime on white paper is too pale to measure by.
Color chartInk(BuildContext context) => context.goDark ? Tp.lime : Color.lerp(Tp.lime, Tp.limeDeep, 0.35)!;

/// The period before: there to compare with, never the first thing seen.
Color beforeInk(BuildContext context) => context.goDark ? const Color(0xFF55564F) : const Color(0xFFC3C6BA);

/// The ring's tones, in one order: the accent, then four that stay apart for
/// colour-blind eyes on both grounds, then grey for the rest.
List<Color> ringTones(BuildContext context) => context.goDark
    ? [Tp.lime, const Color(0xFF3E8CF0), const Color(0xFFE8743B), const Color(0xFFB06BE0), const Color(0xFF1FA88F), const Color(0xFF7D7E76)]
    : [chartInk(context), const Color(0xFF2F78DB), const Color(0xFFD9622B), const Color(0xFF9A57CC), const Color(0xFF128F79), const Color(0xFF8B8C84)];

/// Which tone each way to pay wears: card is always the accent and cash always
/// blue, whatever they took; one with no tone of its own takes a free one.
List<int> _tonesFor(List<Ranked> parts) {
  final own = {tr('Card'): 0, tr('Cash'): 1, tr('Card (Teya)'): 2, tr('Gift card'): 3, tr('Voucher'): 4};
  final free = [for (var i = 0; i < 5; i++) if (!parts.any((p) => own[p.name] == i)) i];
  return [for (final p in parts) own[p.name] ?? (free.isEmpty ? 5 : free.removeAt(0))];
}

/// The amounts to mark on an axis that must reach [top] (minor units), and
/// down to [low] when money went back: a few round ones, nothing among them.
///
/// Never finer than [least], ten pence unless said: the axis is for the
/// shape, not the pennies.
List<int> moneyTicks(int top, {int low = 0, int least = 10}) {
  if (top <= 0 && low >= 0) return [0, math.max(1000, least)];
  final raw = (math.max(0, top) - math.min(0, low)) / 4;
  final pow = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final step = [1.0, 2.0, if (least <= 10) 2.5, 5.0, 10.0].map((m) => m * pow).firstWhere((s) => s >= raw - 1e-9, orElse: () => 10 * pow);
  final s = math.max(least, step.round());
  return [
    for (var v = -(math.max(0, -low) / s).ceil() * s; v < 0; v += s) v,
    for (var v = 0; v < math.max(0, top) + s && (v == 0 || top > 0); v += s) v,
  ];
}

/// £0, £50, £2.50, £1.5k: as short as it can be said.
String axisMoney(int minor) {
  if (minor < 0) return '-${axisMoney(-minor)}';
  final symbol = money(0).replaceAll(RegExp(r'[0-9.,]'), '');
  if (minor >= 1000000) {
    final k = minor / 100000;
    return '$symbol${k == k.roundToDouble() ? k.round() : k.toStringAsFixed(1)}k';
  }
  return minor % 100 == 0 ? '$symbol${minor ~/ 100}' : money(minor);
}

/// Which names along the foot of a chart are printed, and where each starts:
/// every one, or every second, third, whatever keeps them apart. The one
/// being read, [at], always is.
List<(int, double)> placeNames(List<double> widths, {required double gutter, required double slot, required double width, int? at}) {
  const apart = 8.0;
  final step = math.max(1, ((widths.fold(0.0, math.max) + apart) / slot).ceil());
  double start(int i) => math.max(0.0, math.min(gutter + slot * (i + 0.5) - widths[i] / 2, width - widths[i]));
  final out = <(int, double)>[];
  // The last ones are moved in from the edge, so near it a step apart is not
  // yet clear of the one before.
  var clear = double.negativeInfinity;
  for (var i = 0; i < widths.length; i++) {
    final x = start(i);
    if (i != at) {
      if (i % step != 0 || x < clear) continue;
      if (at != null && x < start(at) + widths[at] + apart && start(at) < x + widths[i] + apart) continue;
    }
    out.add((i, x));
    clear = x + widths[i] + apart;
  }
  return out;
}

/// Sales over time. The period before stands behind each column, wider and
/// grey. Touch or drag to read one; the busiest is read out until then. A day
/// that has only begun starts at the left, with room for the hours to come.
class ColumnChart extends StatefulWidget {
  const ColumnChart({super.key, required this.points, required this.title, this.nowLabel = '', this.beforeLabel, this.height = 220, this.value = moneyLong, this.axis = axisMoney, this.least = 10});
  final List<SeriesPoint> points;

  /// What it shows, for a screen reader.
  final String title;

  /// The legend's words; no legend when there is no period before.
  final String nowLabel;
  final String? beforeLabel;
  final double height;
  final String Function(int) value;
  final String Function(int) axis;

  /// The finest step on the axis: see [moneyTicks].
  final int least;

  @override
  State<ColumnChart> createState() => _ColumnChartState();
}

class _ColumnChartState extends State<ColumnChart> {
  int? _at;
  int get _slots => math.max(6, widget.points.length);

  @override
  void didUpdateWidget(ColumnChart old) {
    super.didUpdateWidget(old);
    if (_at != null && old.points.length != widget.points.length) _at = null;
  }

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final scheme = Theme.of(context).colorScheme;
    final points = widget.points;
    final compares = widget.beforeLabel != null && points.any((p) => (p.before ?? 0) != 0);
    final all = [for (final p in points) ...[p.minor, if (compares) p.before ?? 0]];
    final top = all.fold(0, math.max), low = all.fold(0, math.min);
    var best = 0;
    for (var i = 1; i < points.length; i++) {
      if (points[i].minor > points[best].minor) best = i;
    }
    // Only refunds, or nothing at all: no hour of it was busy.
    final busy = points[best].minor > 0;
    final read = _at ?? best;
    final p = points[read.clamp(0, points.length - 1)];
    final small = t.bodySmall!.copyWith(fontSize: 12, color: context.goMuted, fontFeatures: Tp.tabular);
    final words = [
      if (p.count > 0) p.count == 1 ? tr('1 sale') : tr('{0} sales', [p.count]),
      if (compares && p.before != null) tr('{0} before', [widget.value(p.before!)]),
    ].join(' · ');

    return Semantics(
      container: true,
      label: [
        widget.title,
        if (busy) tr('Busiest {0}, {1}', [points[best].label, widget.value(points[best].minor)]),
        for (final q in points) if (q.minor != 0) '${q.label} ${widget.value(q.minor)}',
      ].join('. '),
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // What is under the finger, in one place so it never hides beneath it.
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 16, runSpacing: 6, children: [
          Wrap(spacing: 10, children: [
            Text.rich(
              TextSpan(children: [
                TextSpan(text: _at == null && busy ? tr('Busiest {0}', [p.label]) : p.label, style: TextStyle(color: context.goMuted)),
                TextSpan(text: '  ${widget.value(p.minor)}', style: const TextStyle(fontWeight: FontWeight.w800, fontFeatures: Tp.tabular)),
              ]),
              style: t.bodyMedium?.copyWith(fontSize: 15),
            ),
            if (words.isNotEmpty) Text(words, style: t.bodyMedium?.copyWith(fontSize: 15, color: context.goMuted, fontFeatures: Tp.tabular)),
          ]),
          if (compares)
            Wrap(spacing: 14, runSpacing: 4, children: [
              _Key(colour: chartInk(context), label: widget.nowLabel),
              _Key(colour: beforeInk(context), label: widget.beforeLabel!),
            ]),
        ]),
        const SizedBox(height: 14),
        LayoutBuilder(builder: (context, box) {
          final scaler = MediaQuery.textScalerOf(context);
          final ticks = moneyTicks(top, low: low, least: widget.least);
          TextPainter lay(String s) => TextPainter(text: TextSpan(text: s, style: small), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();
          final marks = [for (final v in ticks) lay(widget.axis(v))];
          final names = [for (final q in points) lay(q.label)];
          final gutter = marks.fold(0.0, (m, x) => math.max(m, x.width)) + 10;
          final foot = names.fold(0.0, (m, x) => math.max(m, x.height)) + 8;
          final slot = (box.maxWidth - gutter) / _slots;
          int? hit(Offset o) => o.dx < 0 || o.dx > gutter + slot * points.length + 4 ? null : ((o.dx - gutter) / slot).floor().clamp(0, points.length - 1);
          void set(int? i) {
            if (i != _at) setState(() => _at = i);
          }

          return MouseRegion(
            onHover: (e) => e.kind == PointerDeviceKind.mouse ? set(hit(e.localPosition)) : null,
            onExit: (_) => set(null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => set(hit(d.localPosition)),
              onHorizontalDragStart: (d) => set(hit(d.localPosition)),
              onHorizontalDragUpdate: (d) => set(hit(d.localPosition)),
              child: TweenAnimationBuilder<double>(
                key: ValueKey('${points.length} ${points.first.label} ${widget.nowLabel}'),
                tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0, end: 1),
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOutCubic,
                builder: (context, grown, _) => CustomPaint(
                  size: Size(box.maxWidth, widget.height + foot),
                  painter: _Columns(
                    points: points,
                    slots: _slots,
                    ticks: ticks,
                    marks: marks,
                    names: names,
                    gutter: gutter,
                    foot: foot,
                    grown: grown,
                    at: _at,
                    compares: compares,
                    now: chartInk(context),
                    before: beforeInk(context),
                    line: scheme.outlineVariant,
                    ground: context.goRaised,
                  ),
                ),
              ),
            ),
          );
        }),
      ]),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.colour, required this.label});
  final Color colour;
  final String label;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 12, height: 12, decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: receiptLetters(context).bodySmall?.copyWith(fontSize: 13, color: context.goMuted))),
      ]);
}

class _Columns extends CustomPainter {
  _Columns({
    required this.points,
    required this.slots,
    required this.ticks,
    required this.marks,
    required this.names,
    required this.gutter,
    required this.foot,
    required this.grown,
    required this.at,
    required this.compares,
    required this.now,
    required this.before,
    required this.line,
    required this.ground,
  });
  final List<SeriesPoint> points;
  final int slots;
  final List<int> ticks;
  final List<TextPainter> marks;
  final List<TextPainter> names;
  final double gutter;
  final double foot;
  final double grown;
  final int? at;
  final bool compares;
  final Color now;
  final Color before;
  final Color line;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    final headroom = marks.first.height / 2;
    final base = size.height - foot;
    final tall = base - headroom;
    final low = ticks.first, top = ticks.last;
    final slot = (size.width - gutter) / slots;
    double y(int v) => base - tall * (v.clamp(low, top) - low) / (top - low);
    // The foot of the chart, unless more went back than was taken.
    final nothing = y(0);

    if (at != null) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(gutter + slot * at!, headroom, gutter + slot * (at! + 1), base), const Radius.circular(6)), Paint()..color = ground);
    }
    final hair = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (var i = 0; i < ticks.length; i++) {
      final h = y(ticks[i]);
      canvas.drawLine(Offset(gutter, h), Offset(size.width, h), hair);
      marks[i].paint(canvas, Offset(gutter - 10 - marks[i].width, h - marks[i].height / 2));
    }

    void column(double x, double w, int v, Color c) {
      if (v == 0) return;
      final h = math.max(2.0, (nothing - y(v)).abs() * grown);
      final r = Radius.circular(math.min(4, w / 2));
      final paint = Paint()..color = c;
      canvas.drawRRect(
        v > 0
            ? RRect.fromRectAndCorners(Rect.fromLTWH(x - w / 2, nothing - h, w, h), topLeft: r, topRight: r)
            : RRect.fromRectAndCorners(Rect.fromLTWH(x - w / 2, nothing, w, h), bottomLeft: r, bottomRight: r),
        paint,
      );
    }

    final wide = math.min(slot * 0.72, 36.0);
    for (var i = 0; i < points.length; i++) {
      final x = gutter + slot * (i + 0.5);
      if (compares) column(x, wide, points[i].before ?? 0, before);
      column(x, compares ? wide * 0.58 : math.min(wide, 28), points[i].minor, at == null || at == i ? now : now.withValues(alpha: 0.5));
    }

    for (final (i, x) in placeNames([for (final n in names) n.width], gutter: gutter, slot: slot, width: size.width, at: at)) {
      names[i].paint(canvas, Offset(x, base + 8));
    }
  }

  @override
  bool shouldRepaint(_Columns old) => true;
}

/// Shares of a whole, with the whole in the middle and every part named.
class RingChart extends StatelessWidget {
  const RingChart({super.key, required this.parts, required this.title, required this.middle});
  final List<Ranked> parts;
  final String title;

  /// The words under the total.
  final String middle;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final tones = ringTones(context);
    // Money back can leave a way to pay below nothing: named, but no slice.
    final total = parts.fold(0, (n, p) => n + p.minor);
    final whole = parts.fold(0, (n, p) => n + math.max(0, p.minor));
    final wears = [for (final i in _tonesFor(parts)) tones[i]];
    final slices = [for (var i = 0; i < parts.length; i++) (math.max(0, parts[i].minor), wears[i])];
    final ring = SizedBox.square(
      dimension: 168,
      child: CustomPaint(
        painter: _Ring(slices, context.goRaised),
        child: Center(
          child: SizedBox(
            width: 104,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              FittedBox(fit: BoxFit.scaleDown, child: Text(moneyLong(total), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, fontFeatures: Tp.tabular))),
              FittedBox(fit: BoxFit.scaleDown, child: Text(middle, style: t.bodySmall?.copyWith(fontSize: 13, color: context.goMuted))),
            ]),
          ),
        ),
      ),
    );
    Widget amount(Ranked p) => Text(moneyLong(p.minor), style: t.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w700, fontFeatures: Tp.tabular));
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.4;
    final legend = Column(mainAxisSize: MainAxisSize.min, children: [
      for (final (i, p) in parts.indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 10),
              child: Container(width: 12, height: 12, decoration: BoxDecoration(color: wears[i], borderRadius: BorderRadius.circular(3))),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: t.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                Text(
                  [
                    if (whole > 0) '${(math.max(0, p.minor) * 100 / whole).round()}%',
                    if (p.count > 0) p.count == 1 ? tr('1 payment') : tr('{0} payments', [p.count]),
                  ].join(' · '),
                  style: t.bodySmall?.copyWith(fontSize: 13, color: context.goMuted, fontFeatures: Tp.tabular),
                ),
                if (large) amount(p),
              ]),
            ),
            if (!large) ...[const SizedBox(width: 10), amount(p)],
          ]),
        ),
    ]);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: [title, for (final p in parts) '${p.name} ${moneyLong(p.minor)}'].join('. '),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 330 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0)
            ? Column(children: [ring, const SizedBox(height: 14), legend])
            : Row(children: [ring, const SizedBox(width: 20), Expanded(child: legend)]),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.slices, this.track);
  final List<(int, Color)> slices;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const thick = 20.0;
    final r = size.shortestSide / 2 - thick / 2;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: r);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thick;
    final whole = slices.fold(0, (n, s) => n + s.$1);
    final drawn = slices.where((s) => s.$1 > 0).toList();
    if (whole <= 0) return canvas.drawArc(rect, 0, math.pi * 2, false, pen..color = track);
    final gap = drawn.length < 2 ? 0.0 : 3 / r;
    // A sliver still shows: the least a part takes is its own gap again.
    final least = gap * 2;
    final arcs = [for (final s in drawn) math.max(least, s.$1 / whole * math.pi * 2)];
    final scale = math.pi * 2 / arcs.fold(0.0, (a, b) => a + b);
    var at = -math.pi / 2;
    for (var i = 0; i < drawn.length; i++) {
      final sweep = arcs[i] * scale;
      canvas.drawArc(rect, at + gap / 2, sweep - gap, false, pen..color = drawn[i].$2);
      at += sweep;
    }
  }

  @override
  bool shouldRepaint(_Ring old) => old.slices.toString() != slices.toString() || old.track != track;
}

/// Ranked amounts: a name, its share and value, and a bar to compare by.
class RankedBars extends StatelessWidget {
  const RankedBars({super.key, required this.rows, this.total, this.counts = false, this.value = moneyLong});
  final List<Ranked> rows;

  /// What the shares are of; the rows' own sum when not said.
  final int? total;

  /// "12 × Carling" before the name.
  final bool counts;
  final String Function(int) value;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final sum = total ?? rows.fold<int>(0, (n, r) => n + math.max(0, r.minor));
    final top = rows.fold(1, (m, r) => math.max(m, r.minor));
    // Large letters: the name on a line of its own.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.4;
    final strong = t.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w700, fontFeatures: Tp.tabular);
    Widget name(Ranked r) => Text.rich(
          TextSpan(children: [
            TextSpan(text: r.name),
            if (counts && r.count > 0) TextSpan(text: '  × ${r.count}', style: TextStyle(color: context.goMuted, fontWeight: FontWeight.w400)),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: t.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w500, fontFeatures: Tp.tabular),
        );
    Widget share(Ranked r) =>
        Text(sum > 0 ? '${(r.minor * 100 / sum).round()}%' : '', style: t.bodySmall?.copyWith(fontSize: 13, color: context.goMuted, fontFeatures: Tp.tabular));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final r in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Semantics(
            label: [r.name, if (counts && r.count > 0) '${r.count}', value(r.minor), if (sum > 0) '${(r.minor * 100 / sum).round()}%'].join(', '),
            excludeSemantics: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (large) ...[
                name(r),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [share(r), FittedBox(fit: BoxFit.scaleDown, child: Text(value(r.minor), style: strong))],
                ),
              ] else
                Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Expanded(child: name(r)),
                  const SizedBox(width: 10),
                  share(r),
                  const SizedBox(width: 10),
                  Text(value(r.minor), style: strong),
                ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.65),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: r.minor <= 0 ? 0.0 : math.max(0.01, r.minor / top),
                      child: Container(height: 8, decoration: BoxDecoration(color: chartInk(context), borderRadius: BorderRadius.circular(4))),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
    ]);
  }
}
