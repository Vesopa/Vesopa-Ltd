import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../play/cast.dart';
import 'play_screens.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The cast button: the screen-and-arcs mark, in the device's accent
/// (Settings, Appearance). Its arcs light in turn, a signal going out, only
/// while a TV is being opened or its connection is lost, and twice when a TV
/// has just connected or come back; then it rests, its arcs lit while a TV
/// shows Vesopa and grey when none does (owner, 2026-12-22). Still when the
/// device asks for less motion.
class CastSignalButton extends ConsumerStatefulWidget {
  const CastSignalButton({super.key, this.size = 24});
  final double size;

  @override
  ConsumerState<CastSignalButton> createState() => _CastSignalButtonState();
}

class _CastSignalButtonState extends ConsumerState<CastSignalButton> with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  CastPhase _phase = VesopaCast.phase.value;

  @override
  void initState() {
    super.initState();
    VesopaCast.phase.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _move();
  }

  void _changed() {
    if (!mounted || _phase == VesopaCast.phase.value) return;
    setState(() => _phase = VesopaCast.phase.value);
    _move(news: true);
  }

  void _move({bool news = false}) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final busy = _phase == CastPhase.connecting || _phase == CastPhase.lost;
    if (still || (!busy && !(news && _phase == CastPhase.connected))) {
      _spin.stop();
      _spin.value = 0;
    } else if (busy) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.repeat(count: 2).whenCompleteOrCancel(() {
        if (mounted && _phase == CastPhase.connected) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    VesopaCast.phase.removeListener(_changed);
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _phase == CastPhase.lost ? scheme.error : scheme.primary;
    final idle = scheme.onSurface.withValues(alpha: 0.35);
    return IconButton(
      tooltip: switch (_phase) {
        CastPhase.idle => tr('Screens and speakers'),
        CastPhase.connecting => tr('Connecting to the TV'),
        CastPhase.connected => tr('Showing on a TV'),
        CastPhase.lost => tr('The TV is not answering'),
      },
      onPressed: () => showScreens(context),
      icon: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _spin,
          builder: (context, _) => CustomPaint(painter: _CastSignalPainter(_spin.isAnimating ? _spin.value : null, accent, _phase == CastPhase.idle ? scheme.onSurface : accent, idle, _phase == CastPhase.connected)),
        ),
      ),
    );
  }
}

class _CastSignalPainter extends CustomPainter {
  _CastSignalPainter(this.t, this.accent, this.screen, this.idle, this.lit);

  /// How far the signal has gone; null at rest.
  final double? t;
  final Color accent;
  final Color screen;
  final Color idle;

  /// At rest, a TV is showing Vesopa.
  final bool lit;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final stroke = w * 0.09;
    final frame = Paint()
      ..color = screen
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    // The screen: its top and right edges, open at the bottom left where the
    // signal comes from, as the cast mark is drawn.
    final path = Path()
      ..moveTo(w * 0.08, w * 0.34)
      ..lineTo(w * 0.08, w * 0.16)
      ..lineTo(w * 0.92, w * 0.16)
      ..lineTo(w * 0.92, w * 0.84)
      ..lineTo(w * 0.60, w * 0.84);
    canvas.drawPath(path, frame);
    // The source dot and three arcs, lit one after another.
    final origin = Offset(w * 0.08, w * 0.84);
    canvas.drawCircle(origin, stroke * 0.9, Paint()..color = screen);
    final at = t;
    for (var i = 0; i < 3; i++) {
      final r = w * (0.20 + i * 0.16);
      final double on;
      if (at == null) {
        on = lit ? 1 : 0;
      } else {
        final fade = at > 0.75 ? (1 - (at - 0.75) / 0.25) : 1.0;
        on = ((at * 4 - i).clamp(0.0, 1.0) * fade).clamp(0.0, 1.0);
      }
      final arc = Paint()
        // At rest with no TV the mark is one plain colour, like the icons beside it.
        ..color = at == null && !lit ? screen : Color.lerp(idle, accent, on)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(Rect.fromCircle(center: origin, radius: r), -1.5708, 1.5708, false, arc);
    }
  }

  @override
  bool shouldRepaint(_CastSignalPainter old) => old.t != t || old.accent != accent || old.screen != screen || old.idle != idle || old.lit != lit;
}
