/// The idle screen's own background, for a venue with no picture of its own
/// (owner, 2026-12-12: department stores and new venues had a black screen).
///
/// The Vesopa wordmark over loose, pencil-style line art: thin strokes that
/// wander a little, overshoot their corners and are gone over twice, sketching
/// a skeleton of shapes (rings, a triangle, a tilted frame, construction
/// lines, a few hatches). Drawn in code as vectors, so it is sharp on any
/// screen; generated, not drawn by hand. Ink and lime on cream in Day, cream
/// and lime on ink in Night (the brand: #0B0E0A, #A5C715, #5E7A0E, #F2EFE6).
///
/// Every stroke comes from a fixed seed, so the drawing is the same each time
/// and on every device; [drift] (0..1) moves it very slightly for a living
/// screen without anything rushing about.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import 'package:vesopa_go/i18n/i18n.dart';
/// The sketch's colours for Day or Night.
@immutable
class SketchPalette {
  const SketchPalette({required this.ground, required this.line, required this.accent, required this.wordmark, required this.text});

  final Color ground;
  final Color line;
  final Color accent;
  final Color wordmark;

  /// Words set over the sketch (the time, the venue's name).
  final Color text;

  static const night = SketchPalette(
    ground: Color(0xFF0B0E0A),
    line: Color(0xFFF2EFE6),
    accent: Color(0xFFA5C715),
    wordmark: Color(0xFFF2EFE6),
    text: Colors.white,
  );

  static const day = SketchPalette(
    ground: Color(0xFFF2EFE6),
    line: Color(0xFF0B0E0A),
    accent: Color(0xFF5E7A0E),
    wordmark: Color(0xFF0B0E0A),
    text: Color(0xFF0B0E0A),
  );

  static SketchPalette of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? night : day;
}

/// The default idle background: the line art filling the screen and the
/// Vesopa wordmark in the middle.
class IdleSketch extends StatelessWidget {
  const IdleSketch({super.key, this.drift = 0, this.wordmark = true});
  final double drift;
  final bool wordmark;

  @override
  Widget build(BuildContext context) {
    final p = SketchPalette.of(context);
    return ColoredBox(
      key: const ValueKey('idle-sketch'),
      color: p.ground,
      child: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(child: CustomPaint(painter: IdleSketchPainter(palette: p, drift: drift))),
        if (wordmark)
          Center(
            child: LayoutBuilder(builder: (context, box) {
              final w = math.min(box.maxWidth * 0.56, 340.0);
              return Column(mainAxisSize: MainAxisSize.min, children: [
                Image.asset(
                  'assets/brand/vesopa_wordmark.png',
                  width: w,
                  color: p.wordmark,
                  colorBlendMode: BlendMode.srcIn,
                  filterQuality: FilterQuality.medium,
                  semanticLabel: tr('Vesopa'),
                ),
                SizedBox(height: w * 0.06),
                // A short lime underline, as if ruled by hand under the name.
                CustomPaint(size: Size(w * 0.36, 8), painter: _Underline(p.accent)),
              ]);
            }),
          ),
      ]),
    );
  }
}

class _Underline extends CustomPainter {
  _Underline(this.colour);
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(11);
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.2;
    for (var pass = 0; pass < 2; pass++) {
      final path = Path()..moveTo(0, size.height * 0.55 + rnd.nextDouble() * 1.5);
      path.quadraticBezierTo(size.width * 0.5, size.height * (0.25 + rnd.nextDouble() * 0.3), size.width, size.height * 0.45 + rnd.nextDouble() * 1.5);
      canvas.drawPath(path, paint..color = colour.withValues(alpha: pass == 0 ? 0.95 : 0.45));
    }
  }

  @override
  bool shouldRepaint(_Underline old) => old.colour != colour;
}

/// The line art itself (public for tests).
class IdleSketchPainter extends CustomPainter {
  IdleSketchPainter({required this.palette, this.drift = 0});
  final SketchPalette palette;
  final double drift;

  static const _seed = 20261212;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(_seed);
    final w = size.width;
    final h = size.height;
    final unit = math.min(w, h);
    final sway = math.sin(drift * 2 * math.pi) * unit * 0.004;

    Paint pen(Color c, double alpha, double width) => Paint()
      ..color = c.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width;

    final line = palette.line;
    final accent = palette.accent;

    // Faint construction lines first, long and straight-ish, across the page.
    for (var i = 0; i < 5; i++) {
      final y = h * (0.12 + 0.19 * i) + (rnd.nextDouble() - 0.5) * h * 0.05;
      final tilt = (rnd.nextDouble() - 0.5) * h * 0.08;
      _stroke(canvas, rnd, [Offset(-w * 0.05, y + sway), Offset(w * 1.05, y + tilt + sway)], pen(line, 0.07, 0.8), wobble: unit * 0.004);
    }
    for (var i = 0; i < 3; i++) {
      final x = w * (0.18 + 0.32 * i) + (rnd.nextDouble() - 0.5) * w * 0.06;
      _stroke(canvas, rnd, [Offset(x, -h * 0.05), Offset(x + (rnd.nextDouble() - 0.5) * w * 0.1, h * 1.05)], pen(line, 0.06, 0.8), wobble: unit * 0.004);
    }

    // The top of the screen is kept quiet, where the clock and the venue's
    // name sit: the shapes start below them.
    // A big loose ring at the right, partly off the screen, gone over twice
    // and never quite closed.
    _ring(canvas, rnd, Offset(w * 0.9 + sway, h * 0.38), unit * 0.3, pen(line, 0.26, 1.3), passes: 2);
    // A smaller lime ring inside it, off centre.
    _ring(canvas, rnd, Offset(w * 0.8 - sway, h * 0.41), unit * 0.11, pen(accent, 0.55, 1.4), passes: 2);
    // A ring bottom left, partly off the screen.
    _ring(canvas, rnd, Offset(w * 0.08, h * 0.86 + sway), unit * 0.24, pen(line, 0.22, 1.2), passes: 2);

    // A triangle skeleton lower right, its corners overshooting.
    final a = Offset(w * 0.58, h * 0.9);
    final b = Offset(w * 0.98, h * 0.66 + sway);
    final c = Offset(w * 0.86, h * 0.97);
    for (final (p, q) in [(a, b), (b, c), (c, a)]) {
      _stroke(canvas, rnd, [p, q], pen(line, 0.3, 1.2), overshoot: unit * 0.025, passes: 2);
    }
    // Its median, in lime.
    _stroke(canvas, rnd, [a, Offset((b.dx + c.dx) / 2, (b.dy + c.dy) / 2)], pen(accent, 0.5, 1.2), overshoot: unit * 0.01);

    // A tilted frame at the left, like a card sketched in perspective.
    final frame = [
      Offset(w * 0.05, h * 0.29),
      Offset(w * 0.36, h * 0.26 + sway),
      Offset(w * 0.4, h * 0.41),
      Offset(w * 0.08, h * 0.44),
    ];
    for (var i = 0; i < 4; i++) {
      _stroke(canvas, rnd, [frame[i], frame[(i + 1) % 4]], pen(line, 0.26, 1.1), overshoot: unit * 0.02, passes: 2);
    }
    // A diagonal through the frame, and a short hatch in its corner.
    _stroke(canvas, rnd, [frame[0], frame[2]], pen(line, 0.12, 0.9));
    for (var i = 0; i < 6; i++) {
      final t = 0.08 + i * 0.05;
      final p = Offset.lerp(frame[3], frame[2], t)!;
      final q = Offset.lerp(frame[3], frame[0], t)!;
      _stroke(canvas, rnd, [p, q], pen(line, 0.16, 0.8), wobble: unit * 0.002);
    }

    // A long gentle swoop across the lower middle, in lime: a slow wave,
    // sampled finely so it bends rather than kinks.
    Offset wave(double x) => Offset(w * x, h * (0.68 + 0.035 * math.sin(x * 2 * math.pi * 1.1 + 0.7)) + sway);
    final swoop = [for (var i = 0; i <= 24; i++) wave(-0.05 + 1.1 * i / 24)];
    _stroke(canvas, rnd, swoop, pen(accent, 0.45, 1.5), wobble: unit * 0.0015, passes: 2);

    // Joints: small crosses where a sketcher marks a point.
    for (final p in [frame[1], b, wave(0.3), wave(0.72)]) {
      final s = unit * 0.012;
      _stroke(canvas, rnd, [p.translate(-s, -s), p.translate(s, s)], pen(line, 0.35, 1));
      _stroke(canvas, rnd, [p.translate(-s, s), p.translate(s, -s)], pen(line, 0.35, 1));
    }
    // A few dots, as if the pencil rested.
    for (var i = 0; i < 9; i++) {
      final p = Offset(w * rnd.nextDouble(), h * rnd.nextDouble());
      canvas.drawCircle(p, 1 + rnd.nextDouble(), Paint()..color = (i.isEven ? accent : line).withValues(alpha: 0.35));
    }
  }

  /// A line through [points] that wavers a little, like a pencil: each pass
  /// a slightly different path, [overshoot] past both ends.
  void _stroke(Canvas canvas, math.Random rnd, List<Offset> points, Paint paint, {double wobble = 0, double overshoot = 0, int passes = 1}) {
    if (points.length < 2) return;
    final unitWobble = wobble == 0 ? 1.2 : wobble;
    for (var pass = 0; pass < passes; pass++) {
      final pts = [...points];
      if (overshoot > 0) {
        Offset ext(Offset from, Offset to) {
          final d = to - from;
          final len = d.distance;
          return len == 0 ? to : to + d / len * overshoot * (0.6 + rnd.nextDouble() * 0.8);
        }

        pts[0] = ext(pts[1], pts[0]);
        pts[pts.length - 1] = ext(pts[pts.length - 2], pts.last);
      }
      // Each segment in a few pieces, each nudged off the true line.
      final path = Path();
      Offset jitter(Offset p) => p + Offset((rnd.nextDouble() - 0.5) * 2 * unitWobble, (rnd.nextDouble() - 0.5) * 2 * unitWobble);
      var last = jitter(pts.first);
      path.moveTo(last.dx, last.dy);
      for (var i = 1; i < pts.length; i++) {
        final from = pts[i - 1];
        final to = pts[i];
        const pieces = 4;
        for (var k = 1; k <= pieces; k++) {
          final target = jitter(Offset.lerp(from, to, k / pieces)!);
          final mid = jitter(Offset.lerp(last, target, 0.5)!);
          path.quadraticBezierTo(mid.dx, mid.dy, target.dx, target.dy);
          last = target;
        }
      }
      canvas.drawPath(path, pass == 0 ? paint : (Paint()
        ..color = paint.color.withValues(alpha: paint.color.a * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = paint.strokeWidth * 0.8));
    }
  }

  /// A ring drawn the way a hand draws one: the radius wanders, it starts
  /// anywhere and runs a little past where it began.
  void _ring(Canvas canvas, math.Random rnd, Offset centre, double radius, Paint paint, {int passes = 1}) {
    for (var pass = 0; pass < passes; pass++) {
      final start = rnd.nextDouble() * 2 * math.pi;
      final sweep = 2 * math.pi * (1.04 + rnd.nextDouble() * 0.08);
      final squash = 0.92 + rnd.nextDouble() * 0.12;
      final phase = rnd.nextDouble() * 2 * math.pi;
      final path = Path();
      const steps = 72;
      for (var i = 0; i <= steps; i++) {
        final t = start + sweep * i / steps;
        final r = radius * (1 + 0.025 * math.sin(3 * t + phase) + 0.012 * math.sin(7 * t)) + pass * radius * 0.015;
        final p = centre + Offset(math.cos(t) * r, math.sin(t) * r * squash);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, pass == 0 ? paint : (Paint()
        ..color = paint.color.withValues(alpha: paint.color.a * 0.5)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = paint.strokeWidth * 0.8));
    }
  }

  @override
  bool shouldRepaint(IdleSketchPainter old) => old.palette != palette || old.drift != drift;
}
