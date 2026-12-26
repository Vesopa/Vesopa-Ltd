/// What a device is for: EPOS, Vesopa Kitchen, Customer display or Card
/// terminal (owner, 2026-12-25, layout C: "choosing the EPOS, customer
/// display, kitchen display and standalone reader should be improved").
///
/// All the choices at once, each with a picture of the screen it gives and
/// the notifications it gets. Touching one only marks it; the button at the
/// bottom names it and does it, so a wrong touch changes nothing. The same
/// page is used after sign-in (setup.dart), on a device with no use yet, and
/// from Settings (modes/mode_chooser_page.dart), where the one in use says so
/// and there is a way back.
///
/// The pictures move a little, off one ticker, and hold still when Reduce
/// Motion is on.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vesopa_go/l10n/tr.dart';

import '../../data/models.dart';
import '../../modes/device_mode.dart';
import '../../nfc/nfc_state.dart';
import '../device_prefs.dart';
import '../theme.dart';
import '../tv.dart';

const _ground = Color(0xFF111110);
const _panel = Color(0xFF0E0E0D);
const _card = Color(0xFF1C1C1A);
const _line = Color(0xFF33332F);
const _soft = Color(0xFFD5D6CD);
const _muted = Color(0xFFA3A49B);
const _ease = Cubic(0.2, 0, 0, 1);

/// A colour matrix that turns a picture grey (luminance weights).
const _greyscale = <double>[
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
];

/// A thing a device can be: one of the modes beside the venue's tills, or a
/// till on its own ([own], no mode).
enum DeviceUse {
  epos(DeviceMode.epos),
  kitchen(DeviceMode.kitchen),
  display(DeviceMode.display),
  terminal(DeviceMode.terminal),
  own(null);

  const DeviceUse(this.mode);
  final DeviceMode? mode;

  static DeviceUse of(DeviceMode m) => values.firstWhere((u) => u.mode == m);

  String get title => mode == null ? tr('On its own') : tr(mode!.label);

  String get detail => switch (this) {
        epos => tr('Sell at the counter and the tables.'),
        kitchen => tr('Tickets for the kitchen, marked done here.'),
        display => tr('The bill, your adverts and how to pay.'),
        terminal => tr('This device takes card payments for a till.'),
        own => tr('No tills here: a simple menu or a typed amount, and card payments.'),
      };

  /// What it is told about (data/go_notify.dart has the switches).
  String get notices => switch (this) {
        epos || own => tr('Sales, refunds and new orders'),
        kitchen => tr('Kitchen orders only'),
        display || terminal => tr('None, it faces the customer'),
      };
}

/// What a person calls this device.
String deviceWord(BuildContext context) => GoDevice.isTv
    ? tr('TV')
    : GoDevice.isIpad
        ? 'iPad'
        : defaultTargetPlatform == TargetPlatform.iOS && !kIsWeb
            ? 'iPhone'
            : MediaQuery.sizeOf(context).shortestSide >= 600
                ? tr('tablet')
                : tr('phone');

class DeviceUsePicker extends StatefulWidget {
  const DeviceUsePicker({
    super.key,
    required this.venue,
    required this.onUse,
    this.current,
    this.withOwn = false,
    this.locked = const {},
    this.nfc,
    this.onOpenNfc,
    this.onBack,
    this.onSignOut,
  });
  final String venue;

  /// Does it. Answers what went wrong, to be shown over the button, or null.
  final Future<String?> Function(DeviceUse use) onUse;

  /// What the device is used for now, when it is being changed.
  final DeviceMode? current;

  /// Also offer a till on its own (the first page after sign-in).
  final bool withOwn;

  /// Shown but locked, with [DeviceMode.lockNote]: a venue registered through
  /// Vesopa Go has no Kitchen or Customer display (owner, 2026-12-12).
  final Set<DeviceMode> locked;

  /// This device's NFC, for the Card terminal (the device is the reader):
  /// none, that card is disabled with the reason. Null while it is checked.
  final NfcState? nfc;

  /// Opens Android's NFC settings, when NFC is there but off.
  final VoidCallback? onOpenNfc;

  /// Leaves things as they are. Null where there is nothing to go back to.
  final VoidCallback? onBack;
  final VoidCallback? onSignOut;

  @override
  State<DeviceUsePicker> createState() => _DeviceUsePickerState();
}

class _DeviceUsePickerState extends State<DeviceUsePicker> with TickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600))..repeat();
  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
  final _button = FocusNode();
  DeviceUse? _picked;
  bool _busy = false;
  String? _problem;

  List<DeviceUse> get _uses => [for (final m in DeviceMode.available) DeviceUse.of(m), if (widget.withOwn && !GoDevice.isTv) DeviceUse.own];

  bool _off(DeviceUse u) => u.mode != null && (widget.locked.contains(u.mode) || (u.mode!.needsNfc && !terminalAllowed(widget.nfc)));

  /// The one marked: what was touched, else the one in use, else the first
  /// that can be chosen (EPOS, or on a TV the kitchen).
  DeviceUse? get _marked {
    final first = _picked ?? (widget.current == null ? null : DeviceUse.of(widget.current!));
    if (first != null && !_off(first)) return first;
    return _uses.where((u) => !_off(u)).firstOrNull;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _loop
        ..stop()
        ..value = 0.8;
      _enter.value = 1;
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _enter.dispose();
    _button.dispose();
    super.dispose();
  }

  void _mark(DeviceUse u) {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() {
      _picked = u;
      _problem = null;
    });
    // With a remote, OK marks it and OK again does it.
    if (GoDevice.isTv) _button.requestFocus();
  }

  Future<void> _use(DeviceUse u) async {
    if (_busy) return;
    if (widget.onBack != null && u.mode == widget.current) return widget.onBack!();
    setState(() {
      _busy = true;
      _problem = null;
    });
    String? problem;
    try {
      problem = await widget.onUse(u);
    } catch (_) {
      problem = tr('That did not work. Nothing was changed.');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: Tp.theme(Brightness.dark, font: Theme.of(context).textTheme.bodyMedium?.fontFamily),
        child: Builder(builder: _page),
      );

  Widget _page(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    // Two across with the picture on top where there is room both ways; a
    // phone, either way up, has rows with the picture beside the words.
    final wide = size.width >= 700 && size.shortestSide >= 500;
    final marked = _marked;
    final edge = wide ? 36.0 : 20.0;

    Widget rise(int i, Widget child) {
      final a = CurvedAnimation(parent: _enter, curve: Interval((0.1 * i).clamp(0, 0.5), (0.1 * i + 0.5).clamp(0, 1), curve: _ease));
      return FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(a), child: child),
      );
    }

    final uses = _uses;
    final cards = [
      for (final (i, u) in uses.indexed)
        rise(i + 1, _UseCard(
          key: ValueKey('mode-${u.name}'),
          use: u,
          tall: wide && u != DeviceUse.own,
          artHeight: size.height < 820 ? 124 : 160,
          marked: u == marked,
          inUse: widget.current != null && u.mode == widget.current,
          autofocus: GoDevice.isTv && u == marked,
          lockNote: widget.locked.contains(u.mode) ? DeviceMode.lockNote : null,
          disabled: _off(u),
          warning: u.mode?.needsNfc ?? false ? widget.nfc?.problem : null,
          onOpenNfc: (u.mode?.needsNfc ?? false) && (widget.nfc?.canOpenSettings ?? false) ? widget.onOpenNfc : null,
          loop: _loop,
          onTap: () => _mark(u),
        )),
    ];
    final own = uses.last == DeviceUse.own ? cards.removeLast() : null;

    return Scaffold(
      backgroundColor: _ground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Column(children: [
              Expanded(
                child: ListView(padding: EdgeInsets.fromLTRB(edge, wide ? 28 : 16, edge, 20), children: [
                  if (widget.onBack != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const ValueKey('use-back'),
                        style: TextButton.styleFrom(foregroundColor: Colors.white, padding: const EdgeInsets.only(right: 12)),
                        onPressed: _busy ? null : widget.onBack,
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: Text(tr('Back')),
                      ),
                    ),
                  rise(0, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(widget.venue, style: t.bodyLarge?.copyWith(color: Tp.lime)),
                    const SizedBox(height: 4),
                    Text(tr('What is this {0} for?', [deviceWord(context)]),
                        style: (wide ? t.headlineLarge : t.headlineMedium)?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5, color: Colors.white)),
                    const SizedBox(height: 6),
                    Text(tr('A manager can change it at any time in Settings, This device.'), style: t.bodyLarge?.copyWith(color: _soft)),
                  ])),
                  const SizedBox(height: 20),
                  if (wide)
                    for (var i = 0; i < cards.length; i += 2)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: IntrinsicHeight(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Expanded(child: cards[i]),
                            const SizedBox(width: 16),
                            Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink()),
                          ]),
                        ),
                      )
                  else
                    for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
                  ?own,
                  // A TV at a venue registered through Vesopa Go: both of its
                  // uses are locked, so say why and where to upgrade (owner,
                  // 2026-12-12).
                  if (marked == null) const _NeedsTillPlan(key: ValueKey('needs-till-plan')),
                ]),
              ),
              // Side by side as well on a phone on its side, where height is short.
              if (marked != null) _bar(t, marked, size.width >= 600, edge),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _bar(TextTheme t, DeviceUse marked, bool wide, double edge) {
    final keep = widget.onBack != null && marked.mode == widget.current;
    final button = FilledButton(
      key: const ValueKey('use-this'),
      focusNode: _button,
      style: FilledButton.styleFrom(
        minimumSize: Size(wide ? 220 : double.infinity, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      onPressed: _busy ? null : () => _use(marked),
      child: _busy
          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
          : Text(keep ? tr('Keep as {0}', [marked.title]) : marked == DeviceUse.own ? tr('Use on its own') : tr('Use as {0}', [marked.title]), textAlign: TextAlign.center),
    );
    final out = widget.onSignOut == null
        ? null
        : TextButton(
            style: TextButton.styleFrom(foregroundColor: _soft),
            onPressed: _busy ? null : widget.onSignOut,
            child: Text(tr('Not this venue? Sign out')),
          );
    return DecoratedBox(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: _line))),
      child: Padding(
        padding: EdgeInsets.fromLTRB(edge, 14, edge, wide ? 18 : 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(liveRegion: true, child: Text(_problem!, key: const ValueKey('use-problem'), style: t.bodyMedium?.copyWith(color: Tp.amber))),
            ),
          if (wide)
            Row(mainAxisAlignment: out == null ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween, children: [if (out != null) Flexible(child: out), button])
          else ...[
            button,
            ?out,
          ],
        ]),
      ),
    );
  }
}

class _UseCard extends StatelessWidget {
  const _UseCard({
    super.key,
    required this.use,
    required this.tall,
    required this.artHeight,
    required this.marked,
    required this.inUse,
    required this.autofocus,
    required this.disabled,
    required this.loop,
    required this.onTap,
    this.lockNote,
    this.warning,
    this.onOpenNfc,
  });
  final DeviceUse use;
  final bool tall;
  final double artHeight;
  final bool marked;
  final bool inUse;
  final bool autofocus;
  final bool disabled;

  /// Shown but not selectable, with a lock and this note ("Needs a till plan").
  final String? lockNote;

  /// Why this one cannot be used on this device (no NFC), in amber.
  final String? warning;
  final VoidCallback? onOpenNfc;
  final Animation<double> loop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget art = _Picture(use: use, loop: loop, font: t.bodyMedium?.fontFamily);
    // A locked or unusable one keeps its picture, greyed.
    if (disabled) art = Opacity(opacity: 0.4, child: ColorFiltered(colorFilter: const ColorFilter.matrix(_greyscale), child: art));

    Widget pill(String words, {IconData? icon, Key? key}) => Container(
          key: key,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 14, color: _soft), const SizedBox(width: 5)],
            Flexible(child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium?.copyWith(color: _soft, fontWeight: FontWeight.w600))),
          ]),
        );

    final words = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(use.title, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: disabled ? Colors.white60 : Colors.white)),
        if (inUse) pill(tr('In use now')),
      ]),
      const SizedBox(height: 2),
      Text(use.detail, style: t.bodyMedium?.copyWith(color: disabled ? Colors.white54 : _soft)),
      if (lockNote != null) ...[
        const SizedBox(height: 8),
        pill(tr(lockNote!), icon: Icons.lock_outline_rounded, key: ValueKey('lock-note-${use.name}')),
      ] else if (warning == null && (tall || use == DeviceUse.own)) ...[
        const SizedBox(height: 8),
        Row(children: [
          const Icon(Icons.notifications_none_rounded, size: 16, color: _muted),
          const SizedBox(width: 6),
          Expanded(child: Text(use.notices, style: t.bodySmall?.copyWith(color: _muted))),
        ]),
      ],
      if (warning != null) ...[
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.warning_amber_rounded, size: 18, color: Tp.amber),
          const SizedBox(width: 6),
          Expanded(child: Text(warning!, style: t.bodySmall?.copyWith(color: Tp.amber, fontWeight: FontWeight.w600))),
        ]),
        if (onOpenNfc != null)
          TextButton.icon(
            key: const ValueKey('open-nfc-settings'),
            style: TextButton.styleFrom(foregroundColor: Tp.amber, padding: EdgeInsets.zero),
            onPressed: onOpenNfc,
            icon: const Icon(Icons.nfc_rounded, size: 18),
            label: Text(tr('Open NFC settings')),
          ),
      ],
    ]);
    final tick = Icon(
      disabled ? (lockNote != null ? Icons.lock_rounded : Icons.do_not_disturb_on_outlined) : (marked ? Icons.check_circle_rounded : Icons.circle_outlined),
      key: ValueKey('tick-${use.name}${marked ? '-on' : ''}'),
      size: 28,
      color: marked ? Tp.lime : const Color(0xFF77786F),
    );

    return Semantics(
      button: true,
      enabled: !disabled,
      checked: marked,
      inMutuallyExclusiveGroup: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        clipBehavior: Clip.antiAlias,
        // The border is drawn over the picture, so its corners stay whole.
        foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: marked ? Tp.lime : _line, width: 2)),
        decoration: BoxDecoration(color: marked ? Color.alphaBlend(Tp.lime.withValues(alpha: 0.10), _card) : _card, borderRadius: BorderRadius.circular(18)),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            autofocus: autofocus,
            onTap: disabled ? null : onTap,
            child: tall
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Container(color: _panel, height: artHeight, padding: const EdgeInsets.fromLTRB(8, 10, 8, 6), child: art),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: words), const SizedBox(width: 12), tick]),
                    ),
                  ])
                : IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Container(color: _panel, width: 124, padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12), child: Center(child: SizedBox(height: 58, child: art))),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                          child: Row(children: [Expanded(child: words), const SizedBox(width: 8), tick]),
                        ),
                      ),
                    ]),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The picture of one use: what stays still is painted once, and only the
/// small moving part is painted again on each tick.
class _Picture extends StatelessWidget {
  const _Picture({required this.use, required this.loop, this.font});
  final DeviceUse use;
  final Animation<double> loop;
  final String? font;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: FittedBox(
          child: SizedBox(
            width: 300,
            height: 139,
            child: Stack(children: [
              Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _Still(use, font, Lang.current.value)))),
              Positioned.fill(child: RepaintBoundary(child: AnimatedBuilder(animation: loop, builder: (_, _) => CustomPaint(painter: _Moving(use, loop.value))))),
            ]),
          ),
        ),
      );
}

const _tiles = [Color(0xFFA5C715), Color(0xFF4DA3FF), Color(0xFFFF9F0A), Color(0xFFE06C9F), Color(0xFF2BB673), Color(0xFF8E7CC3)];
const _green = Color(0xFF30D158); // Apple's system green
const _box = Color(0xFF232320);

void _fill(Canvas c, double x, double y, double w, double h, Color colour, [double r = 5]) =>
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)), Paint()..color = colour);

class _Still extends CustomPainter {
  _Still(this.use, this.font, this.lang);
  final DeviceUse use;
  final String? font;
  final String lang;

  /// [s] with its baseline box centred on [y]; [x] is its left, middle or right.
  void _text(Canvas c, double x, double y, double size, String s, {Color colour = Colors.white, FontWeight weight = FontWeight.w600, TextAlign align = TextAlign.left, double max = 200}) {
    final p = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontFamily: font, fontSize: size, height: 1.2, color: colour, fontWeight: weight)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: max);
    final dx = switch (align) { TextAlign.center => x - p.width / 2, TextAlign.right => x - p.width, _ => x };
    p.paint(c, Offset(dx, y - p.height / 2));
    p.dispose();
  }

  void _lines(Canvas c, double left, double right, double top, double step, double size) {
    for (final (i, (name, price)) in [(tr('Burger'), 950), (tr('Chips'), 300), (tr('Cola'), 240)].indexed) {
      _text(c, left, top + i * step, size, name, max: right - left - 40);
      _text(c, right, top + i * step, size, money(price), align: TextAlign.right);
    }
  }

  @override
  void paint(Canvas c, Size size) {
    switch (use) {
      case DeviceUse.epos:
        for (var i = 0; i < 12; i++) {
          _fill(c, 14 + (i % 4) * 44, 14 + (i ~/ 4) * 39, 38, 33, _tiles[i % 6].withValues(alpha: 0.85));
        }
        _fill(c, 196, 14, 90, 111, _box, 6);
        _text(c, 204, 29, 10, tr('Table {0}', [7]), colour: _muted);
        _lines(c, 204, 279, 46, 15, 10);
        _fill(c, 202, 99, 78, 20, Tp.lime);
        _text(c, 241, 109, 11, tr('Pay {0}', [money(1490)]), colour: Tp.onLime, weight: FontWeight.w700, align: TextAlign.center, max: 74);
      case DeviceUse.kitchen:
        for (final (i, (name, minutes, colour)) in [(tr('Table {0}', [7]), 2, const Color(0xFF2BB673)), (tr('Table {0}', [3]), 9, const Color(0xFFF5B301)), (tr('Table {0}', [12]), 1, const Color(0xFF2BB673))].indexed) {
          final x = 14.0 + i * 92;
          _fill(c, x, 14, 86, 111, _box, 6);
          _fill(c, x, 14, 86, 20, colour, 6);
          _text(c, x + 7, 24, 10, name, colour: Colors.black, weight: FontWeight.w700, max: 46);
          _text(c, x + 80, 24, 9, tr('{0} min', [minutes]), colour: Colors.black, align: TextAlign.right);
          for (final (k, dish) in ['2 ${tr('Burger')}', '1 ${tr('Chips')}', if (i != 1) '1 ${tr('Fish')}'].indexed) {
            _text(c, x + 7, 47 + k * 16, 11, dish, max: 74);
          }
          _fill(c, x + 6, 104, 74, 16, const Color(0xFF3A3A35), 4);
          _text(c, x + 43, 112, 9, tr('Ready'), align: TextAlign.center, max: 70);
        }
      case DeviceUse.display:
        _fill(c, 14, 14, 130, 111, const Color(0xFF1E2A3A), 6);
        _text(c, 79, 60, 13, tr('Sunday lunch'), colour: const Color(0xFFDCEBFF), weight: FontWeight.w700, align: TextAlign.center, max: 120);
        _text(c, 79, 79, 11, tr('from {0}', [money(1495)]), colour: const Color(0xFF9CC7F5), align: TextAlign.center, max: 120);
        _fill(c, 152, 14, 134, 111, _box, 6);
        _lines(c, 162, 276, 31, 17, 11);
        _fill(c, 162, 84, 114, 1, const Color(0xFF55554F), 0);
        _text(c, 162, 106, 12, tr('Total'), colour: _muted, max: 50);
        _text(c, 276, 105, 18, money(1490), weight: FontWeight.w700, align: TextAlign.right);
      case DeviceUse.terminal:
        _fill(c, 100, 6, 100, 127, _box, 14);
        _text(c, 150, 33, 18, money(1490), weight: FontWeight.w700, align: TextAlign.center, max: 92);
        _text(c, 150, 53, 9, tr('Tap your card'), colour: _muted, align: TextAlign.center, max: 92);
      case DeviceUse.own:
        _fill(c, 100, 6, 100, 127, _box, 14);
        _text(c, 150, 26, 16, money(1490), weight: FontWeight.w700, align: TextAlign.center, max: 92);
        for (var i = 0; i < 9; i++) {
          _fill(c, 110 + (i % 3) * 28, 40 + (i ~/ 3) * 20, 24, 16, const Color(0xFF3A3A35), 4);
        }
        _fill(c, 110, 104, 80, 20, Tp.lime);
        _text(c, 150, 114, 11, tr('Pay'), colour: Tp.onLime, weight: FontWeight.w700, align: TextAlign.center, max: 74);
    }
  }

  @override
  bool shouldRepaint(_Still old) => old.use != use || old.font != font || old.lang != lang;
}

/// The part that moves: a product is touched, a ticket is marked ready, light
/// crosses the advert, the waves go out, a key is pressed.
class _Moving extends CustomPainter {
  _Moving(this.use, this.t);
  final DeviceUse use;
  final double t;

  /// Up and down once across [a]..[b] of the loop.
  double _pulse(double a, double b) {
    final p = ((t - a) / (b - a)).clamp(0.0, 1.0);
    return math.sin(p * math.pi);
  }

  @override
  void paint(Canvas c, Size size) {
    switch (use) {
      case DeviceUse.epos:
        for (final (i, tile) in const [1, 6, 8].indexed) {
          _fill(c, 14 + (tile % 4) * 44, 14 + (tile ~/ 4) * 39, 38, 33, Colors.white.withValues(alpha: 0.45 * _pulse(0.08 + i * 0.18, 0.24 + i * 0.18)));
        }
        _fill(c, 202, 99, 78, 20, Colors.white.withValues(alpha: 0.4 * _pulse(0.7, 0.9)));
      case DeviceUse.kitchen:
        final p = _pulse(0.35, 0.95);
        _fill(c, 20, 104, 74, 16, _green.withValues(alpha: math.min(1, p * 1.8)), 4);
        if (p > 0.3) {
          c.drawPath(
            Path()
              ..moveTo(51, 112)
              ..lineTo(55, 116)
              ..lineTo(63, 107.5),
            Paint()
              ..color = Colors.black.withValues(alpha: p)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.2
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          );
        }
      case DeviceUse.display:
        c.save();
        c.clipRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(14, 14, 130, 111), const Radius.circular(6)));
        final x = -40 + 240 * t;
        c.drawRect(
          Rect.fromLTWH(x, 14, 60, 111),
          Paint()..shader = LinearGradient(colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0)]).createShader(Rect.fromLTWH(x, 14, 60, 111)),
        );
        c.restore();
      case DeviceUse.terminal:
        for (var i = 0; i < 4; i++) {
          final p = _pulse(0.05 + i * 0.12, 0.55 + i * 0.12);
          c.drawArc(
            Rect.fromCircle(center: const Offset(126, 94), radius: 12.0 + i * 11),
            -math.pi / 4,
            math.pi / 2,
            false,
            Paint()
              ..color = _green.withValues(alpha: 0.35 + 0.65 * p)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4
              ..strokeCap = StrokeCap.round,
          );
        }
      case DeviceUse.own:
        for (final (i, k) in const [0, 3, 8, 7].indexed) {
          _fill(c, 110 + (k % 3) * 28, 40 + (k ~/ 3) * 20, 24, 16, Tp.lime.withValues(alpha: 0.8 * _pulse(0.05 + i * 0.16, 0.2 + i * 0.16)), 4);
        }
        _fill(c, 110, 104, 80, 20, Colors.white.withValues(alpha: 0.4 * _pulse(0.75, 0.92)));
    }
  }

  @override
  bool shouldRepaint(_Moving old) => old.t != t || old.use != use;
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
