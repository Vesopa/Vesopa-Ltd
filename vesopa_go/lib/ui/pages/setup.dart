/// Signed in: how this device is used. Beside the venue's tills it can be a
/// till (EPOS), a Vesopa Kitchen screen or a customer display (owner,
/// 2026-11-04: the three belong on this first screen, not one step later, and
/// "design the page with graphics and animations and colors"); without tills,
/// it is a till on its own. A device the back office has set (Devices ›
/// Vesopa Go devices) opens in that mode whatever is picked here.
///
/// Each choice carries a small motion picture of what the device will do:
/// a card tapped on a till, tickets landing on a kitchen board, a bill
/// building on a customer's screen, an amount typed on a phone. The glows
/// behind the page drift in the three colours. The cards rise one after
/// another and give a little under the finger. Everything runs off one
/// ticker and holds a still frame when Reduce Motion is on.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'link_screen_page.dart' show linkedModeKey;

import '../../data/models.dart';
import '../../data/session.dart';
import '../../modes/device_mode.dart';
import '../../nfc/nfc_state.dart';
import '../device_prefs.dart';
import '../theme.dart';
import '../tv.dart';
import 'package:vesopa_go/l10n/tr.dart';

const _orange = Color(0xFFFF9F0A); // Apple's system orange
const _blue = Color(0xFF0A84FF); // Apple's system blue
const _grey = Color(0xFF8E8E93);
const _ease = Cubic(0.2, 0, 0, 1);

/// A colour matrix that turns a picture grey (luminance weights).
const _greyscale = <double>[
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
];

enum _Scene { epos, kitchen, display, own }

class SetupPage extends ConsumerStatefulWidget {
  const SetupPage({super.key});
  @override
  ConsumerState<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends ConsumerState<SetupPage> with TickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600))..repeat();
  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..forward();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Let in by its code (Connect with a code): whoever let it in already
    // said what it is for, and a TV's remote should not have to choose again.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // A venue registered through Vesopa Go: Kitchen and Customer display
      // are shown locked (owner, 2026-12-12).
      unawaited(ref.read(deviceModeProvider.notifier).loadLocks());
      final prefs = await SharedPreferences.getInstance();
      final linked = DeviceMode.parse(prefs.getString(linkedModeKey));
      if (linked == null || !mounted) return;
      await prefs.remove(linkedModeKey);
      await _pick(VenueMode.connected, linked);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _loop
        ..stop()
        ..value = 0.82;
      _enter.value = 1;
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _enter.dispose();
    super.dispose();
  }

  Future<void> _pick(VenueMode mode, DeviceMode? device) async {
    if (_busy || (device != null && ref.read(lockedModesProvider).contains(device))) return;
    _busy = true;
    HapticFeedback.selectionClick();
    try {
      if (device != null) await ref.read(deviceModeProvider.notifier).choose(device);
      await ref.read(tapProvider.notifier).chooseMode(mode);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final venue = ref.watch(tapProvider.select((s) => s.venue));
    final t = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final kind = size.shortestSide >= 600 ? 'iPad' : 'phone';
    final wide = size.width >= 820;
    final locked = ref.watch(lockedModesProvider);

    Widget rise(int i, Widget child) {
      final a = CurvedAnimation(parent: _enter, curve: Interval((0.12 * i).clamp(0, 0.6), (0.12 * i + 0.45).clamp(0, 1), curve: _ease));
      return FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(a), child: child),
      );
    }

    final epos = _ModeCard(
      key: const ValueKey('setup-epos'),
      scene: _Scene.epos,
      tint: Tp.lime,
      loop: _loop,
      tall: wide,
      title: tr('EPOS'),
      body: tr('Take orders and payments: the same tables, bills and menu as your tills.'),
      onTap: () => _pick(VenueMode.connected, DeviceMode.epos),
    );
    final kitchen = _ModeCard(
      key: const ValueKey('setup-kitchen'),
      scene: _Scene.kitchen,
      tint: _orange,
      loop: _loop,
      tall: wide,
      title: tr('Vesopa Kitchen'),
      body: tr('The kitchen\'s tickets from every till, to cook and mark done.'),
      lockNote: locked.contains(DeviceMode.kitchen) ? DeviceMode.lockNote : null,
      onTap: () => _pick(VenueMode.connected, DeviceMode.kitchen),
    );
    final display = _ModeCard(
      key: const ValueKey('setup-display'),
      scene: _Scene.display,
      tint: _blue,
      loop: _loop,
      tall: wide,
      title: tr('Customer display'),
      body: tr('Faces the customer: their bill as it is rung up, how to pay, and your adverts.'),
      lockNote: locked.contains(DeviceMode.display) ? DeviceMode.lockNote : null,
      onTap: () => _pick(VenueMode.connected, DeviceMode.display),
    );
    final own = _ModeCard(
      key: const ValueKey('setup-own'),
      scene: _Scene.own,
      tint: _grey,
      loop: _loop,
      title: tr('On its own'),
      body: tr('No tills needed: a simple menu or a typed amount, and card payments on the {0}. Every sale is in your back office.', [kind]),
      onTap: () => _pick(VenueMode.standalone, null),
    );
    Widget label(String s) => Padding(
          padding: const EdgeInsets.only(bottom: 10, left: 4),
          child: Text(s, style: t.labelMedium?.copyWith(letterSpacing: 1.2, color: Colors.white60)),
        );

    return Theme(
      data: Tp.theme(Brightness.dark, font: Theme.of(context).textTheme.bodyMedium?.fontFamily),
      child: Builder(builder: (context) {
        final t = Theme.of(context).textTheme;
        return Scaffold(
          backgroundColor: const Color(0xFF0B0E0A),
          body: Stack(children: [
            // Three soft glows that drift slowly, in the three modes' colours.
            Positioned.fill(child: AnimatedBuilder(animation: _loop, builder: (_, _) => CustomPaint(painter: _Glow(_loop.value)))),
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: ListView(
                    padding: EdgeInsets.symmetric(horizontal: wide ? 40 : 20, vertical: wide ? 40 : 24),
                    children: [
                      rise(0, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tr('Signed in to {0}', [venue?.name ?? 'your venue']), style: t.titleMedium?.copyWith(color: Tp.lime)),
                        const SizedBox(height: 6),
                        Text(tr('How will this {0} be used?', [kind]),
                            style: t.headlineLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5, color: Colors.white)),
                        const SizedBox(height: 8),
                        Text(tr('Pick one. A manager can change it later in Settings, or set it for this device in the back office.'),
                            style: t.bodyLarge?.copyWith(color: Colors.white70)),
                      ])),
                      SizedBox(height: wide ? 32 : 24),
                      rise(1, label('BESIDE YOUR TILLS')),
                      // A TV is a kitchen screen or a customer display only
                      // (owner, 2026-11-19): no till, nothing on its own.
                      if (wide)
                        IntrinsicHeight(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            if (!GoDevice.isTv) ...[
                              Expanded(child: rise(1, epos)),
                              const SizedBox(width: 16),
                            ],
                            Expanded(child: rise(2, kitchen)),
                            const SizedBox(width: 16),
                            Expanded(child: rise(3, display)),
                          ]),
                        )
                      else ...[
                        if (!GoDevice.isTv) ...[
                          rise(1, epos),
                          const SizedBox(height: 12),
                        ],
                        rise(2, kitchen),
                        const SizedBox(height: 12),
                        rise(3, display),
                      ],
                      if (!GoDevice.isTv) ...[
                        const SizedBox(height: 28),
                        rise(4, label('NO TILLS')),
                        rise(4, own),
                      ],
                      const SizedBox(height: 28),
                      rise(5, Center(
                        child: TextButton(
                          onPressed: () => ref.read(tapProvider.notifier).forgetPhone(),
                          child: Text(tr('Not this venue? Sign out')),
                        ),
                      )),
                    ],
                  ),
                ),
              ),
            ),
          ]),
        );
      }),
    );
  }
}

/// The same animated page for a device whose venue has tills but which has
/// no mode yet (modes/mode_chooser_page.dart; owner, 2026-11-17: "this screen
/// must be animated like the animated screen"). One card per [DeviceMode],
/// each with its motion picture, over the drifting glows.
class AnimatedModeChooser extends StatefulWidget {
  const AnimatedModeChooser({super.key, required this.venue, required this.onChoose, this.locked = const {}, this.nfc, this.onOpenNfc});
  final String venue;
  final ValueChanged<DeviceMode> onChoose;

  /// Shown but locked, with [DeviceMode.lockNote]: a venue registered through
  /// Vesopa Go has no Kitchen or Customer display (owner, 2026-12-12).
  final Set<DeviceMode> locked;

  /// This device's NFC, for the Card terminal (the device is the reader):
  /// none or switched off, that card is disabled with the reason. Null while
  /// it is being checked.
  final NfcState? nfc;

  /// Opens Android's NFC settings, when NFC is there but off.
  final VoidCallback? onOpenNfc;

  @override
  State<AnimatedModeChooser> createState() => _AnimatedModeChooserState();
}

class _AnimatedModeChooserState extends State<AnimatedModeChooser> with TickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600))..repeat();
  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..forward();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _loop
        ..stop()
        ..value = 0.82;
      _enter.value = 1;
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final kind = size.shortestSide >= 600 ? 'iPad' : 'phone';
    final wide = size.width >= 820;

    Widget rise(int i, Widget child) {
      final a = CurvedAnimation(parent: _enter, curve: Interval((0.12 * i).clamp(0, 0.6), (0.12 * i + 0.45).clamp(0, 1), curve: _ease));
      return FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(a), child: child),
      );
    }

    const green = Color(0xFF30D158); // Apple's system green
    final cards = <Widget>[
      for (final m in DeviceMode.available)
        _ModeCard(
          key: ValueKey('mode-${m.name}'),
          scene: switch (m) {
            DeviceMode.epos => _Scene.epos,
            DeviceMode.kitchen => _Scene.kitchen,
            DeviceMode.display => _Scene.display,
            DeviceMode.terminal => _Scene.own,
          },
          tint: switch (m) {
            DeviceMode.epos => Tp.lime,
            DeviceMode.kitchen => _orange,
            DeviceMode.display => _blue,
            DeviceMode.terminal => green,
          },
          loop: _loop,
          tall: wide,
          title: m.label,
          body: m.detail,
          lockNote: widget.locked.contains(m) ? DeviceMode.lockNote : null,
          warning: m.needsNfc ? widget.nfc?.problem : null,
          disabled: m.needsNfc && !terminalAllowed(widget.nfc),
          warningAction: m.needsNfc && (widget.nfc?.canOpenSettings ?? false) && widget.onOpenNfc != null
              ? TextButton.icon(
                  key: const ValueKey('open-nfc-settings'),
                  onPressed: widget.onOpenNfc,
                  icon: const Icon(Icons.nfc_rounded, size: 18),
                  label: Text(tr('Open NFC settings')),
                )
              : null,
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onChoose(m);
          },
        ),
    ];
    // A TV at a venue registered through Vesopa Go: both of its modes are
    // locked, so say why and where to upgrade (owner, 2026-12-12).
    if (DeviceMode.available.isNotEmpty && DeviceMode.available.every(widget.locked.contains)) {
      cards.add(const _NeedsTillPlan(key: ValueKey('needs-till-plan')));
    }

    return Theme(
      data: Tp.theme(Brightness.dark, font: Theme.of(context).textTheme.bodyMedium?.fontFamily),
      child: Builder(builder: (context) {
        final t = Theme.of(context).textTheme;
        return Scaffold(
          backgroundColor: const Color(0xFF0B0E0A),
          body: Stack(children: [
            Positioned.fill(child: AnimatedBuilder(animation: _loop, builder: (_, _) => CustomPaint(painter: _Glow(_loop.value)))),
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: ListView(
                    padding: EdgeInsets.symmetric(horizontal: wide ? 40 : 20, vertical: wide ? 40 : 24),
                    children: [
                      rise(0, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tr('Signed in to {0}', [widget.venue]), style: t.titleMedium?.copyWith(color: Tp.lime)),
                        const SizedBox(height: 6),
                        Text(tr('How will this {0} be used?', [kind]),
                            style: t.headlineLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5, color: Colors.white)),
                        const SizedBox(height: 8),
                        Text(tr('Choose one. A manager can change it later in Settings, or set it for this device in the back office.'),
                            style: t.bodyLarge?.copyWith(color: Colors.white70)),
                      ])),
                      SizedBox(height: wide ? 32 : 24),
                      if (wide)
                        IntrinsicHeight(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            for (final (i, c) in cards.indexed) ...[if (i > 0) const SizedBox(width: 16), Expanded(child: rise(i + 1, c))],
                          ]),
                        )
                      else
                        for (final (i, c) in cards.indexed) ...[if (i > 0) const SizedBox(height: 12), rise(i + 1, c)],
                      const SizedBox(height: 28),
                      rise(cards.length + 1, Center(
                        child: Text(tr('Not sure? Choose EPOS: it is what most devices are.'),
                            style: t.bodySmall?.copyWith(color: Colors.white60)),
                      )),
                    ],
                  ),
                ),
              ),
            ),
          ]),
        );
      }),
    );
  }
}

class _ModeCard extends StatefulWidget {
  const _ModeCard({
    super.key,
    required this.scene,
    required this.tint,
    required this.loop,
    required this.title,
    required this.body,
    required this.onTap,
    this.tall = false,
    this.lockNote,
    this.warning,
    this.warningAction,
    this.disabled = false,
  });
  final _Scene scene;
  final Color tint;
  final Animation<double> loop;
  final String title;
  final String body;
  final VoidCallback onTap;
  final bool tall;

  /// Shown but not selectable, with a lock and this note ("Needs a till plan").
  final String? lockNote;

  /// Why this card cannot be used on this device (no NFC), in amber under
  /// its words; with [disabled] it cannot be chosen.
  final String? warning;
  final Widget? warningAction;
  final bool disabled;

  bool get _off => lockNote != null || disabled;

  @override
  State<_ModeCard> createState() => _ModeCardState();
}

class _ModeCardState extends State<_ModeCard> {
  bool _down = false;

  /// A lock for a mode the plan does not allow, a bar for one this device
  /// cannot run (no NFC), else the arrow.
  IconData _endIcon(IconData go) => widget.lockNote != null
      ? Icons.lock_rounded
      : widget.disabled
          ? Icons.do_not_disturb_on_outlined
          : go;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tint = widget.tint;
    final art = Container(
      height: widget.tall ? 150 : 96,
      width: widget.tall ? double.infinity : 120,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint.withValues(alpha: 0.28), tint.withValues(alpha: 0.06)],
        ),
      ),
      child: AnimatedBuilder(
        animation: widget.loop,
        builder: (_, _) => CustomPaint(painter: _ScenePainter(widget.scene, widget.loop.value, tint)),
      ),
    );
    final off = widget._off;
    // A locked or unusable mode keeps its picture, greyed and still.
    final dimmed = off
        ? Opacity(opacity: 0.4, child: ColorFiltered(colorFilter: const ColorFilter.matrix(_greyscale), child: art))
        : art;
    final words = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(widget.title, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: off ? Colors.white60 : Colors.white)),
      const SizedBox(height: 4),
      Text(widget.body, style: t.bodyMedium?.copyWith(color: off ? Colors.white38 : Colors.white70)),
      if (widget.lockNote != null) ...[
        const SizedBox(height: 8),
        // The lock's reason, as a quiet pill: visible, never alarming.
        Container(
          key: ValueKey('lock-note-${widget.title}'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white24, width: 0.8),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_outline_rounded, size: 14, color: Colors.white70),
            const SizedBox(width: 6),
            Flexible(
              child: Text(widget.lockNote!,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium?.copyWith(color: Colors.white70, fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      ],
      if (widget.warning != null) ...[
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.warning_amber_rounded, size: 18, color: Tp.amber),
          const SizedBox(width: 6),
          Expanded(child: Text(widget.warning!, style: t.bodySmall?.copyWith(color: Tp.amber, fontWeight: FontWeight.w600))),
        ]),
        if (widget.warningAction != null)
          Theme(
            data: Theme.of(context).copyWith(textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: Tp.amber, padding: EdgeInsets.zero))),
            child: widget.warningAction!,
          ),
      ],
    ]);
    final card = Semantics(
      button: true,
      enabled: !off,
      label: '${widget.title}. ${widget.body}${widget.lockNote == null ? '' : '. Locked: ${widget.lockNote}'}${widget.warning == null ? '' : '. ${widget.warning}'}',
      excludeSemantics: widget.warningAction == null,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 140),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: const Color(0xFF151A13),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: off ? Colors.white12 : (_down ? tint : tint.withValues(alpha: 0.35)), width: _down ? 2 : 1),
            boxShadow: off ? const [] : [BoxShadow(color: tint.withValues(alpha: _down ? 0.3 : 0.08), blurRadius: _down ? 28 : 24, spreadRadius: -6, offset: const Offset(0, 6))],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              splashColor: tint.withValues(alpha: 0.18),
              onTap: off ? null : widget.onTap,
              onHighlightChanged: off ? null : (v) => setState(() => _down = v),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: widget.tall
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        dimmed,
                        const SizedBox(height: 16),
                        words,
                        const Spacer(),
                        const SizedBox(height: 12),
                        Align(alignment: Alignment.bottomRight, child: Icon(_endIcon(Icons.arrow_forward_rounded), color: off ? Colors.white38 : tint)),
                      ])
                    : Row(children: [
                        dimmed,
                        const SizedBox(width: 16),
                        Expanded(child: words),
                        Icon(_endIcon(Icons.chevron_right_rounded), color: off ? Colors.white38 : tint),
                      ]),
              ),
            ),
          ),
        ),
      ),
    );
    return card;
  }
}

/// The page's drifting glows.
class _Glow extends CustomPainter {
  _Glow(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final a = t * 2 * math.pi;
    void glow(Color c, double x, double y, double r) {
      final centre = Offset(size.width * x, size.height * y);
      canvas.drawCircle(
        centre,
        r,
        Paint()..shader = RadialGradient(colors: [c.withValues(alpha: 0.16), c.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: centre, radius: r)),
      );
    }

    final r = math.max(size.width, size.height) * 0.45;
    glow(Tp.lime, 0.15 + 0.05 * math.sin(a), 0.12 + 0.04 * math.cos(a), r);
    glow(_orange, 0.85 + 0.05 * math.cos(a), 0.35 + 0.05 * math.sin(a), r * 0.8);
    glow(_blue, 0.4 + 0.06 * math.sin(a + 1), 0.95 + 0.03 * math.cos(a), r * 0.9);
  }

  @override
  bool shouldRepaint(_Glow old) => old.t != t;
}

/// The small motion pictures, drawn in a box of any size.
class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene, this.t, this.tint);
  final _Scene scene;
  final double t;
  final Color tint;

  /// 0..1 across [a]..[b] of the loop, eased.
  double _span(double a, double b) => _ease.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

  RRect _rr(double l, double tp, double w, double h, double r) => RRect.fromRectAndRadius(Rect.fromLTWH(l, tp, w, h), Radius.circular(r));

  @override
  void paint(Canvas canvas, Size s) {
    final u = math.min(s.width / 1.6, s.height);
    final o = Offset((s.width - u * 1.6) / 2, (s.height - u) / 2);
    canvas.save();
    canvas.translate(o.dx, o.dy);
    switch (scene) {
      case _Scene.epos:
        _epos(canvas, u);
      case _Scene.kitchen:
        _kitchen(canvas, u);
      case _Scene.display:
        _display(canvas, u);
      case _Scene.own:
        _own(canvas, u);
    }
    canvas.restore();
  }

  Paint get _ink => Paint()..color = Colors.white.withValues(alpha: 0.9);
  Paint get _dim => Paint()..color = Colors.white.withValues(alpha: 0.18);

  /// A till screen; a card comes in, tapped with rings, then a tick.
  void _epos(Canvas c, double u) {
    final screen = _rr(u * 0.18, u * 0.16, u * 0.62, u * 0.68, u * 0.07);
    c.drawRRect(screen, Paint()..color = Colors.black.withValues(alpha: 0.55));
    c.drawRRect(screen, Paint()
      ..color = tint
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 0.02);
    for (var i = 0; i < 3; i++) {
      c.drawRRect(_rr(u * 0.26, u * (0.26 + i * 0.11), u * 0.3, u * 0.06, u * 0.02), _dim);
    }
    final pay = _span(0.55, 0.75);
    c.drawRRect(_rr(u * 0.26, u * 0.62, u * 0.46, u * 0.12, u * 0.03), Paint()..color = Color.lerp(_dim.color, tint, pay)!);
    // The card slides in from the right and taps.
    final inn = _span(0.05, 0.35) - _span(0.85, 1.0);
    final cx = u * (1.55 - 0.45 * inn);
    final card = _rr(cx - u * 0.22, u * 0.32, u * 0.44, u * 0.28, u * 0.04);
    c.drawRRect(card, Paint()..color = tint);
    c.drawRRect(_rr(cx - u * 0.17, u * 0.4, u * 0.1, u * 0.07, u * 0.015), Paint()..color = Colors.black.withValues(alpha: 0.35));
    // Rings from the tap.
    final ring = _span(0.35, 0.7);
    if (ring > 0 && ring < 1) {
      for (var i = 0; i < 2; i++) {
        final p = (ring - i * 0.25).clamp(0.0, 1.0);
        c.drawCircle(Offset(cx, u * 0.46), u * (0.15 + 0.35 * p), Paint()
          ..color = tint.withValues(alpha: (1 - p) * 0.6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = u * 0.015);
      }
    }
    _tick(c, Offset(u * 0.49, u * 0.68), u * 0.05, _span(0.72, 0.82));
  }

  /// A kitchen board: tickets land one by one; the oldest is ticked and goes.
  void _kitchen(Canvas c, double u) {
    for (var i = 0; i < 3; i++) {
      final land = _span(0.08 + i * 0.16, 0.3 + i * 0.16);
      final done = i == 0 ? _span(0.72, 0.9) : 0.0;
      final x = u * (0.12 + i * 0.47);
      final y = u * (0.16 - 0.5 * (1 - land)) - u * 0.25 * done;
      final alpha = land * (1 - done);
      if (alpha <= 0) continue;
      final ticket = _rr(x, y, u * 0.42, u * 0.66, u * 0.05);
      c.drawRRect(ticket, Paint()..color = Colors.black.withValues(alpha: 0.55 * alpha));
      final head = i == 0 ? Color.lerp(tint, const Color(0xFFFF453A), _span(0.4, 0.6))! : tint;
      c.drawRRect(_rr(x, y, u * 0.42, u * 0.14, u * 0.05), Paint()..color = head.withValues(alpha: alpha));
      for (var l = 0; l < 3; l++) {
        c.drawRRect(_rr(x + u * 0.06, y + u * (0.22 + l * 0.12), u * (0.3 - l * 0.06), u * 0.05, u * 0.02),
            Paint()..color = Colors.white.withValues(alpha: 0.6 * alpha));
      }
      if (i == 0) _tick(c, Offset(x + u * 0.21, y + u * 0.56), u * 0.05, _span(0.62, 0.72));
    }
  }

  /// A customer's screen: the bill's lines appear and the total counts up.
  void _display(Canvas c, double u) {
    final screen = _rr(u * 0.1, u * 0.1, u * 1.4, u * 0.72, u * 0.06);
    c.drawRRect(screen, Paint()..color = Colors.black.withValues(alpha: 0.55));
    c.drawRRect(screen, Paint()
      ..color = tint
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 0.02);
    c.drawRRect(_rr(u * 0.7, u * 0.82, u * 0.2, u * 0.08, u * 0.02), Paint()..color = tint.withValues(alpha: 0.6));
    // An advert panel on the right, its colour slowly turning.
    c.drawRRect(_rr(u * 0.92, u * 0.18, u * 0.5, u * 0.56, u * 0.04),
        Paint()..color = HSVColor.fromAHSV(0.55, (t * 360) % 360, 0.55, 0.9).toColor());
    for (var i = 0; i < 4; i++) {
      final show = _span(0.08 + i * 0.13, 0.2 + i * 0.13);
      if (show <= 0) continue;
      final y = u * (0.2 + i * 0.1) + u * 0.04 * (1 - show);
      c.drawRRect(_rr(u * 0.2, y, u * 0.42 * show, u * 0.05, u * 0.02), Paint()..color = Colors.white.withValues(alpha: 0.75 * show));
      c.drawRRect(_rr(u * 0.68, y, u * 0.14 * show, u * 0.05, u * 0.02), Paint()..color = Colors.white.withValues(alpha: 0.4 * show));
    }
    final total = _span(0.6, 0.8);
    c.drawRRect(_rr(u * 0.2, u * 0.62, u * 0.62 * total, u * 0.08, u * 0.03), Paint()..color = tint);
  }

  /// A phone: an amount is typed key by key, then paid.
  void _own(Canvas c, double u) {
    final phone = _rr(u * 0.55, u * 0.06, u * 0.5, u * 0.88, u * 0.08);
    c.drawRRect(phone, Paint()..color = Colors.black.withValues(alpha: 0.55));
    c.drawRRect(phone, Paint()
      ..color = tint
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 0.02);
    final typed = (t * 5).floor().clamp(0, 4);
    c.drawRRect(_rr(u * 0.62, u * 0.16, u * 0.36 * (typed / 4), u * 0.08, u * 0.02), _ink);
    for (var r = 0; r < 3; r++) {
      for (var k = 0; k < 3; k++) {
        final n = r * 3 + k;
        final lit = n == (t * 9 * 2).floor() % 9;
        c.drawCircle(Offset(u * (0.68 + k * 0.12), u * (0.4 + r * 0.14)), u * 0.04,
            Paint()..color = lit ? Tp.lime : Colors.white.withValues(alpha: 0.25));
      }
    }
  }

  void _tick(Canvas c, Offset at, double r, double p) {
    if (p <= 0) return;
    c.drawCircle(at, r * 1.4 * p, Paint()..color = Tp.lime);
    final path = Path()
      ..moveTo(at.dx - r * 0.6, at.dy)
      ..lineTo(at.dx - r * 0.15, at.dy + r * 0.45)
      ..lineTo(at.dx + r * 0.65, at.dy - r * 0.45);
    final metric = path.computeMetrics().first;
    c.drawPath(metric.extractPath(0, metric.length * p), Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.3
      ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_ScenePainter old) => old.t != t || old.scene != scene;
}

/// Every mode this device offers is locked (a TV at a Go-registered venue):
/// why, and the plans page (on a TV with no browser, the address to type).
class _NeedsTillPlan extends StatelessWidget {
  const _NeedsTillPlan({super.key});

  static const plans = 'https://vesopaepos.com/pricing';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF161B14),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Tp.lime.withValues(alpha: 0.45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.lock_outline_rounded, color: Tp.lime, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(tr('Kitchen and customer display need a till plan'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 8),
        Text(
          tr('This venue was registered with Vesopa Go, which runs on phones and tablets. A TV can show the kitchen or the customer display once the venue has a till plan.'),
          style: t.bodyMedium?.copyWith(color: Colors.white70, height: 1.4),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.icon(
            key: const ValueKey('see-plans'),
            onPressed: () => launchUrl(Uri.parse(plans), mode: LaunchMode.externalApplication).catchError((Object _) => false),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(tr('See plans')),
          ),
          Text('vesopaepos.com/pricing', style: t.bodyMedium?.copyWith(color: Tp.lime)),
        ]),
      ]),
    );
  }
}
