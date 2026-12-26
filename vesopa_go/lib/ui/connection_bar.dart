/// The connection bar: slides up at the bottom, says how it is with the back
/// office and goes again by itself, as the back office's own pages do
/// (vesopa_server public/v2.js and v2.css, "Connection pill"). It took the
/// place of a box over the whole screen with a button to try again (owner,
/// 2026-12-24: "everything should be animated bottom slow connection,
/// disconnected and revive internet"). There is nothing to press: the state is
/// lib/data/connection.dart's, which asks by itself.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/connection.dart';
import '../data/lan/lan_service.dart';
import '../data/models.dart' show VenueMode;
import '../data/session.dart';
import '../modes/device_mode.dart';
import 'theme.dart';
import 'tv.dart';
import 'package:vesopa_go/l10n/tr.dart';

const _slide = Cubic(0.32, 0.72, 0, 1);

/// Around the whole app: the bar over [child], and the moments the app leaves
/// the front and comes back to it.
class ConnectionBar extends ConsumerStatefulWidget {
  const ConnectionBar({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<ConnectionBar> createState() => _ConnectionBarState();
}

class _ConnectionBarState extends ConsumerState<ConnectionBar> with SingleTickerProviderStateMixin {
  late final AppLifecycleListener _life;
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  /// What it said last, kept while it slides away.
  Connection _said = const Connection();
  DeviceMode? _as;
  bool _turned = false;
  Timer? _turnedFor;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onHide: () => ref.read(connectionProvider.notifier).away(),
      onShow: () => ref.read(connectionProvider.notifier).front(),
    );
  }

  @override
  void dispose() {
    _life.dispose();
    _shake.dispose();
    _turnedFor?.cancel();
    super.dispose();
  }

  /// What this device is, once somebody is signed on: null before that and in
  /// the demo, which has no back office to lose.
  DeviceMode? _mode() {
    final s = ref.watch(tapProvider.select((s) => (phase: s.phase, demo: s.demo, venue: s.venue?.mode)));
    if (s.demo || (s.phase != Phase.locked && s.phase != Phase.ready)) return null;
    return (s.venue == VenueMode.connected ? ref.watch(deviceModeProvider.select((d) => d.mode)) : null) ?? DeviceMode.epos;
  }

  (String, String?) _words(Connection c, DeviceMode mode) {
    // The customer reads it: nothing about the till, and only that it is on its way.
    if (mode == DeviceMode.display) return (tr('Reconnecting…'), null);
    return switch (c.line) {
      Line.slow => (tr('Slow connection'), tr('Things may take a moment')),
      Line.offline || Line.reconnecting when _turned => (_title(c), tr('Selling waits until you\'re back online')),
      Line.offline => (_title(c), tr('It carries on when the Wi-Fi is back')),
      Line.ok || Line.back => (
          tr('You\'re back online'),
          c.sent == 0 ? null : (c.sent == 1 ? tr('1 sale sent') : tr('{0} sales sent', [c.sent])),
        ),
      Line.reconnecting => (
          _title(c),
          switch (mode) {
            DeviceMode.kitchen => LanService.instance.linked ? tr('The tills still reach this screen') : tr('The board stays as it is'),
            DeviceMode.terminal => tr('Card payments wait until it is back'),
            _ => tr('Selling waits, nothing is lost'),
          },
        ),
    };
  }

  String _title(Connection c) => c.line == Line.offline ? tr('You\'re offline') : tr('Trying to reconnect');

  void _changed(Connection? was, Connection now) {
    if (now.nudges > (was?.nudges ?? 0)) {
      _turnedFor?.cancel();
      _turnedFor = Timer(const Duration(milliseconds: 2600), () {
        if (mounted) setState(() => _turned = false);
      });
      setState(() => _turned = true);
      if (!MediaQuery.disableAnimationsOf(context)) _shake.forward(from: 0);
    } else if (now.line != was?.line) {
      _turnedFor?.cancel();
      _turned = false;
    } else {
      return;
    }
    // Read out once for each state, and for a touch turned away.
    final mode = _as;
    if (now.line == Line.ok || mode == null || mode == DeviceMode.display || ConnectionHush._open.value > 0) return;
    final (title, words) = _words(now, mode);
    unawaited(SemanticsService.sendAnnouncement(View.of(context), words == null ? title : '$title. $words', Directionality.of(context)));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(connectionProvider, _changed);
    final c = ref.watch(connectionProvider);
    if (c.line != Line.ok) _said = c;
    final mode = _as = _mode();
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (mode != null)
        ValueListenableBuilder<int>(
          valueListenable: ConnectionHush._open,
          builder: (context, hushed, _) {
            // A customer has no use for "slow" or "back".
            final up = c.line != Line.ok && hushed == 0 && (mode != DeviceMode.display || c.down);
            return Positioned(
              left: 16,
              right: 16,
              bottom: _lift(context, mode),
              // It never takes a touch from the page under it.
              child: IgnorePointer(
                child: _Rise(
                  up: up,
                  child: AnimatedBuilder(
                    animation: _shake,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(math.sin(_shake.value * math.pi * 4) * 7 * (1 - _shake.value), 0),
                      child: child,
                    ),
                    child: _Pill(line: _said.line, words: _words(_said, mode), quiet: mode == DeviceMode.display, moves: up),
                  ),
                ),
              ),
            );
          },
        ),
    ]);
  }

  /// Clear of the safe area or the keyboard, and of the keys along the bottom
  /// of the selling screens.
  double _lift(BuildContext context, DeviceMode mode) {
    final media = MediaQuery.of(context);
    final keys = switch (mode) {
      // The PIN page has none there, and its own are still used: under them.
      _ when ref.watch(tapProvider.select((s) => s.phase == Phase.locked)) => 16.0,
      DeviceMode.epos => media.size.shortestSide >= 600 ? 84.0 : (media.size.width > media.size.height ? 64.0 : 112.0),
      DeviceMode.terminal => 48.0, // its name along the bottom
      _ => 16.0,
    };
    return math.max(media.viewPadding.bottom, media.viewInsets.bottom) + (media.viewInsets.bottom > 0 ? 12 : keys);
  }
}

/// Up from the bottom edge and down again; only fading where the device asks
/// for less motion. Nothing is there while it is down.
class _Rise extends StatefulWidget {
  const _Rise({required this.up, required this.child});
  final bool up;
  final Widget child;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));

  @override
  void initState() {
    super.initState();
    if (widget.up) _c.forward();
  }

  @override
  void didUpdateWidget(_Rise old) {
    super.didUpdateWidget(old);
    if (widget.up != old.up) widget.up ? _c.forward() : _c.reverse();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _c,
      child: Center(heightFactor: 1, child: widget.child),
      builder: (context, child) => _c.isDismissed
          ? const SizedBox.shrink()
          : Opacity(
              opacity: (_c.value * 1.5).clamp(0, 1),
              child: FractionalTranslation(translation: Offset(0, still ? 0 : 1.6 * (1 - _slide.transform(_c.value))), child: child),
            ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.line, required this.words, required this.quiet, required this.moves});
  final Line line;
  final (String, String?) words;

  /// Small and plain, for a customer display.
  final bool quiet;
  final bool moves;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    // A television is read from across the room.
    final big = GoDevice.isTv && !quiet;
    final (title, sub) = words;
    final said = Row(mainAxisSize: MainAxisSize.min, children: [
      switch (line) {
        Line.slow => const _Wave(),
        Line.back => const _Tick(),
        _ => ConnectionPlug(apart: line == Line.offline, width: quiet ? 40 : 56, moves: moves),
      },
      SizedBox(width: quiet ? 10 : 14),
      Flexible(
        // Large letters, but not so large that it hides the page it speaks of.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.6,
          // Words in the app's lettering, but no page's colours: it sits over all of them.
          child: DefaultTextStyle.merge(
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white, height: 1.25, decoration: TextDecoration.none),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: quiet ? 13 : (big ? 20 : 15), fontWeight: quiet ? FontWeight.w500 : FontWeight.w700)),
              if (sub != null) Text(sub, style: TextStyle(fontSize: big ? 16 : 13, color: Colors.white.withValues(alpha: 0.82))),
            ]),
          ),
        ),
      ),
    ]);
    return Semantics(
      container: true,
      label: sub == null ? title : '$title. $sub',
      excludeSemantics: true,
      child: AnimatedContainer(
        key: const ValueKey('connection-bar'),
        duration: still ? Duration.zero : const Duration(milliseconds: 300),
        constraints: BoxConstraints(maxWidth: big ? 560 : 420, minHeight: quiet ? 40 : 56),
        padding: quiet ? const EdgeInsets.fromLTRB(12, 6, 16, 6) : const EdgeInsets.fromLTRB(16, 10, 22, 10),
        decoration: BoxDecoration(
          color: switch (line) {
            Line.back => const Color(0xFF1E7B3A),
            Line.slow => const Color(0xFF3A3220),
            _ => const Color(0xFF262622),
          },
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          boxShadow: const [BoxShadow(color: Color(0x47000000), blurRadius: 32, offset: Offset(0, 12))],
        ),
        child: still ? said : AnimatedSize(duration: const Duration(milliseconds: 260), curve: _slide, child: said),
      ),
    );
  }
}

/// For a page that says itself how it is with the connection, or that a customer
/// reads: the bar stays down while it is on screen.
mixin ConnectionHush<T extends StatefulWidget> on State<T> {
  static final _open = ValueNotifier<int>(0);

  // After the frame: the bar above is being built in the same one.
  void _count(int by) => WidgetsBinding.instance.addPostFrameCallback((_) => _open.value += by);

  @override
  void initState() {
    super.initState();
    _count(1);
  }

  @override
  void dispose() {
    _count(-1);
    super.dispose();
  }
}

/// A screen that has nothing to show yet, for want of a connection: the same
/// plug, and [again] every few seconds until it is let in. No button.
class ConnectionWait extends ConsumerStatefulWidget {
  const ConnectionWait({super.key, this.words, this.again});

  /// What comes when it is back; one plain line when left out.
  final String? words;
  final VoidCallback? again;

  @override
  ConsumerState<ConnectionWait> createState() => _ConnectionWaitState();
}

class _ConnectionWaitState extends ConsumerState<ConnectionWait> with ConnectionHush {
  Timer? _again;

  @override
  void initState() {
    super.initState();
    if (widget.again != null) _again = Timer.periodic(const Duration(seconds: 5), (_) => widget.again!());
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () => widget.again?.call());
    final t = Theme.of(context).textTheme;
    final ink = Theme.of(context).colorScheme.onSurface;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ConnectionPlug(apart: ref.watch(connectionProvider.select((c) => c.line == Line.offline)), width: 128, colour: ink),
          const SizedBox(height: 22),
          Text(tr('Waiting for the connection'), textAlign: TextAlign.center, style: t.titleLarge?.copyWith(color: ink, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(widget.words ?? tr('It carries on by itself.'), textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: ink.withValues(alpha: 0.65))),
        ]),
      ),
    );
  }
}

/// A plug and its socket: pulled [apart] with no network, else reaching for
/// each other. Drawn as the back office draws it (v2.js PLUG, 64 by 24).
class ConnectionPlug extends StatelessWidget {
  const ConnectionPlug({super.key, required this.apart, this.width = 56, this.colour = Colors.white, this.moves = true});
  final bool apart;
  final double width;
  final Color colour;
  final bool moves;

  @override
  Widget build(BuildContext context) => _Loop(
        time: Duration(milliseconds: apart ? 2400 : 1200),
        moves: moves,
        still: 0.5,
        builder: (t) => CustomPaint(size: Size(width, width * 24 / 64), painter: _PlugPainter(t, apart: apart, colour: colour)),
      );
}

class _PlugPainter extends CustomPainter {
  _PlugPainter(this.t, {required this.apart, required this.colour});
  final double t;
  final bool apart;
  final Color colour;

  static double _between(double t, List<(double, double)> keys) {
    for (var i = 1; i < keys.length; i++) {
      final (from, a) = keys[i - 1];
      final (to, b) = keys[i];
      if (t <= to) return a + (b - a) * Curves.easeInOut.transform(((t - from) / (to - from)).clamp(0, 1));
    }
    return keys.last.$2;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    final line = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Out and tilted a little, or towards each other: how far each half moves.
    final move = apart ? _between(t, const [(0, 0), (.4, -4), (.6, -4), (1, 0)]) : _between(t, const [(0, -3), (.5, 2), (1, -3)]);
    final turn = apart ? _between(t, const [(0, 0), (.4, -6), (.6, 4), (1, 0)]) * math.pi / 180 : 0.0;
    void half(double way, double middle, void Function() draw) {
      canvas
        ..save()
        ..translate(middle + move * way, 12)
        ..rotate(turn * way)
        ..translate(-middle, -12);
      draw();
      canvas.restore();
    }

    half(1, 16, () {
      canvas
        ..drawLine(const Offset(2, 12), const Offset(16, 12), line)
        ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(16, 6, 10, 12), const Radius.circular(3)), line)
        ..drawLine(const Offset(26, 9), const Offset(30, 9), line)
        ..drawLine(const Offset(26, 15), const Offset(30, 15), line);
    });
    half(-1, 48, () {
      canvas
        ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(38, 6, 10, 12), const Radius.circular(3)), line)
        ..drawLine(const Offset(48, 12), const Offset(62, 12), line)
        ..drawLine(const Offset(34, 9), const Offset(38, 9), line)
        ..drawLine(const Offset(34, 15), const Offset(38, 15), line);
    });
    final spark = Paint()
      ..color = const Color(0xFFFFD60A).withValues(alpha: _between(t, const [(0, 0), (.4, 0), (.5, 1), (.6, 1), (1, 0)]))
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(const Offset(32, 3), const Offset(32, 6), spark)
      ..drawLine(const Offset(29, 4.5), const Offset(30.5, 6.5), spark)
      ..drawLine(const Offset(35, 4.5), const Offset(33.5, 6.5), spark);
  }

  @override
  bool shouldRepaint(_PlugPainter old) => old.t != t || old.apart != apart || old.colour != colour;
}

/// Slow: the Wi-Fi's waves, lighting up one after the other from the bottom.
class _Wave extends StatelessWidget {
  const _Wave();

  @override
  Widget build(BuildContext context) => _Loop(
        time: const Duration(milliseconds: 1800),
        still: 0.45,
        builder: (t) => CustomPaint(size: const Size(28, 24), painter: _WavePainter(t)),
      );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    const foot = Offset(14, 20);
    Paint ink(int i) => Paint()
      ..color = Tp.amber.withValues(alpha: (0.35 + 0.65 * ((t * 4 - i) * 2).clamp(0, 1)).toDouble())
      ..style = i == 0 ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(foot, 2, ink(0));
    for (var i = 1; i < 4; i++) {
      canvas.drawArc(Rect.fromCircle(center: foot, radius: 5.0 * i + 0.5), -math.pi * 0.75, math.pi / 2, false, ink(i));
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.t != t;
}

/// Back: a white disc with the bar's green tick, popping in once.
class _Tick extends StatelessWidget {
  const _Tick();

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0.3, end: 1),
        duration: const Duration(milliseconds: 400),
        curve: const Cubic(0.32, 1.6, 0.5, 1),
        builder: (_, v, child) => Transform.scale(scale: v, child: child),
        child: Container(
          width: 26,
          height: 26,
          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
          child: const Icon(Icons.check_rounded, size: 20, color: Color(0xFF1E7B3A)),
        ),
      );
}

/// Runs a drawing round and round; standing at [still] where the device asks
/// for less motion, and while there is nobody to see it.
class _Loop extends StatefulWidget {
  const _Loop({required this.time, required this.still, required this.builder, this.moves = true});
  final Duration time;
  final double still;
  final bool moves;
  final Widget Function(double t) builder;

  @override
  State<_Loop> createState() => _LoopState();
}

class _LoopState extends State<_Loop> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: widget.time);
  bool _on = false;

  void _run() {
    final on = widget.moves && ambientMotion(context);
    if (on && (!_on || _c.duration != widget.time)) {
      _c
        ..duration = widget.time
        ..repeat();
    }
    if (!on) _c.stop();
    _on = on;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(_Loop old) {
    super.didUpdateWidget(old);
    _run();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _c, builder: (_, _) => widget.builder(_on ? _c.value : widget.still));
}
