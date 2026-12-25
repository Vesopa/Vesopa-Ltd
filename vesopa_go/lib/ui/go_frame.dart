/// What sits around every signed-on screen, as on the till:
///
///   * the status chips in the top bar: card payments (Tap to Pay or the
///     venue's Dojo machine), the receipt printer, and the back office link;
///   * the licence: a venue without Vesopa Go on its licence sees why;
///   * offline: the owner's rule is no orders while the back office cannot be
///     reached (2026-10-27), so what would change something waits until it can
///     be, while the page stays to be read ([SellingWaits], and the bar at the
///     bottom in connection_bar.dart);
///   * idle: after the venue's timeout the till's own idle screen and
///     wallpaper, and a PIN to come back when the venue asks for one.
library;

import 'dart:async';

import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsBinding;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../config/constants.dart' show apiBase;
import '../counter/data/lite_state.dart';
import '../counter/ui/brand.dart';
import '../counter/ui/card_pay_screen.dart' show CardPayScreen;
import '../counter/ui/qr_pay_page.dart' show QrPayPage;
import '../counter/ui/receipt_print.dart' show receiptPrinter;
import '../counter/ui/settings_page.dart' show SettingsPage;
import '../data/connection.dart';
import '../data/lan/lan_service.dart';
import '../data/session.dart';
import '../payments/teya_machine.dart';
import 'device_prefs.dart';
import 'fit_text.dart';
import 'idle_sketch.dart';
import 'pages/card_machine_page.dart' show deviceMachine;
import 'pages/connection_page.dart';
import 'pay_motion.dart' show ApprovedBurst;
import 'pages/play_bubble.dart' show PlayTopBarButton;
import 'pages/play_page.dart' show PlayPage;
import 'sounds.dart';
import 'theme.dart';
import 'gateway_mark.dart';
import 'pages/stripe_reader_page.dart' show deviceStripeReader;
import 'package:vesopa_go/l10n/tr.dart';

/// The app's navigator, so the frame (which sits above it, in
/// MaterialApp.builder, and so covers every pushed page too) can tell whether a
/// page or sheet is open over the main screens.
final goNavigator = GlobalKey<NavigatorState>();

/// The top bar's lights, as small icons (owner, 2026-10-28: "use icons,
/// interactive, once clicked show dialogs"): card payments, the receipt
/// printer, and the link to the back office and the tills. Each has a dot for
/// its state; a tap shows what it is connected to.
class StatusChips extends ConsumerWidget {
  const StatusChips({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(tapProvider);
    final via = cardVia(ref.watch(liteSettingsProvider), s.config, tablet: MediaQuery.sizeOf(context).shortestSide >= 600);
    // The gateway that really takes the card, never an assumption of Dojo.
    final stripe = ref.watch(cardGatewayProvider) == CardGateway.stripe;
    final stripeStatus = ref.watch(stripeStatusProvider).value;
    final teya = !stripe && s.config.teya.any;
    final sandbox = stripe ? stripeStatus?.live != true : (teya ? s.config.teya.environment : s.config.environment) != 'live';
    final cardName = teya
        ? tr('Teya card machine')
        : (via == 'tap' ? tr('Tap to Pay on this device') : (stripe ? tr('Vesopa card machine') : tr('Dojo card machine')));
    final lan = LanService.instance;
    // A phone's bar has room for one light: the link to the back office.
    final phone = MediaQuery.sizeOf(context).width < 600;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      // Vesopa Play, before the till light (owner, 2026-12-20).
      PlayTopBarButton(onOpenPage: () => goNavigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const PlayPage()))),
      if (!phone) ...[
      _StatusIcon(
        icon: via == 'tap' ? Icons.contactless_rounded : Icons.point_of_sale_rounded,
        ok: s.online,
        warn: sandbox,
        tooltip: cardName,
        onTap: () async {
          final machine = teya
              ? await deviceTeyaMachine() ?? s.config.teya.machineId
              : (stripe ? await deviceStripeReader() : await deviceMachine());
          // Stripe's test mode uses a simulated reader: no NFC needed.
          final nfc = via == 'tap' && !(stripe && sandbox) ? await nfcProblem() : null;
          if (!context.mounted) return;
          _info(context, tr('Card payments'), Icons.credit_card_rounded, [
            (tr('Takes cards'), cardName),
            (tr('Provider'), stripe ? tr('Stripe') : (teya ? tr('Teya') : tr('Dojo'))),
            (tr('Mode'), stripe && sandbox ? tr('Sandbox (simulated reader)') : (sandbox ? tr('Sandbox (test cards)') : tr('Live'))),
            if (stripe && stripeStatus != null) (tr('Account'), stripeStatus.ready ? tr('Ready to take cards') : tr('Not ready to take cards')),
            if (via == 'machine') (stripe ? tr('Reader') : tr('Machine'), machine ?? tr('The venue\'s default')),
            if (!teya && !stripe && s.config.softwareHouseId.isNotEmpty) (tr('Software house ID'), s.config.softwareHouseId),
            if (nfc != null) ('NFC', nfc),
          ]);
        },
      ),
      _StatusIcon(
        icon: Icons.print_rounded,
        ok: true,
        tooltip: tr('Receipts'),
        onTap: () async {
          final printer = await receiptPrinter();
          if (!context.mounted) return;
          _info(context, tr('Receipts'), Icons.print_rounded, [
            (tr('Receipt printer'), printer.isEmpty ? tr('None set') : printer),
            (tr('Without one'), s.config.go.printAirprintFallback ? tr('AirPrint or Android printing') : tr('No printing')),
            (tr('Kitchen tickets'), s.config.go.printKitchen ? tr('To the kitchen printers and screens') : tr('Off')),
          ]);
        },
      ),
      ],
      _StatusIcon(
        icon: s.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
        ok: s.online,
        badge: s.pendingSync > 0 ? '${s.pendingSync}' : null,
        tooltip: s.online ? tr('Synced') : tr('Offline'),
        onTap: () => _info(context, tr('Connection'), Icons.cloud_done_rounded, [
          (tr('Back office'), s.online ? tr('Connected') : tr('Offline')),
          (tr('Waiting to send'), s.pendingSync == 0 ? tr('Nothing') : '${s.pendingSync}'),
          (tr('Venue network'), lan.linked ? (lan.isHub ? tr('Linked, leading the tills') : tr('Linked to the tills')) : tr('Not linked')),
          (tr('This device'), ref.read(tapProvider.notifier).terminalLabel),
        ], more: () => goNavigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const ConnectionPage()))),
      ),
    ]);
  }
}

void _info(BuildContext context, String title, IconData icon, List<(String, String)> facts, {VoidCallback? more}) => showDialog<void>(
      context: context,
      // Read, and a way to Network and hardware, whatever the connection does.
      builder: (c) => WorksOffline(child: AlertDialog(
        icon: Icon(icon),
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (k, v) in facts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 130, child: Text(k, style: Theme.of(c).textTheme.bodySmall)),
                Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w600))),
              ]),
            ),
        ]),
        actions: [
          if (more != null)
            TextButton(onPressed: () {
              Navigator.pop(c);
              more();
            }, child: Text(tr('Network and hardware'))),
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Done'))),
        ],
      )),
    );

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.icon, required this.ok, required this.tooltip, required this.onTap, this.warn = false, this.badge});
  final IconData icon;
  final bool ok;
  final bool warn;
  final String tooltip;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Stack(clipBehavior: Clip.none, children: [
          Icon(icon, size: 22),
          Positioned(right: -3, top: -3, child: _Dot(colour: !ok ? Tp.amber : (warn ? Tp.amber : Tp.green))),
          if (badge != null)
            Positioned(
              right: -10,
              bottom: -6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(color: Tp.amber, borderRadius: BorderRadius.circular(8)),
                child: Text(badge!, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Tp.ink)),
              ),
            ),
        ]),
      );
}

/// A status light that breathes while it is green.
class _Dot extends StatefulWidget {
  const _Dot({required this.colour});
  final Color colour;
  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600), value: 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ambientMotion(context) && !_c.isAnimating) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.45, end: 1.0).animate(_c),
        child: Container(width: 8, height: 8, decoration: BoxDecoration(color: widget.colour, shape: BoxShape.circle)),
      );
}

/// The licence, offline and idle rules around a signed-on screen.
class GoFrame extends ConsumerStatefulWidget {
  const GoFrame({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<GoFrame> createState() => _GoFrameState();
}

class _GoFrameState extends ConsumerState<GoFrame> {
  Timer? _idle;
  bool _idleShown = false;

  @override
  void initState() {
    super.initState();
    _touch();
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _idle?.cancel();
    super.dispose();
  }

  /// A key from a remote or a keyboard is a touch: it keeps the screen
  /// awake, and the first one wakes it from the idle screen (and goes no
  /// further, as a tap on the idle screen does).
  bool _key(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (_idleShown) {
      _wake();
      return true;
    }
    _touch();
    return false;
  }

  void _touch() {
    _idle?.cancel();
    final go = ref.read(tapProvider).config.go;
    if (!go.idleEnabled || go.idleSeconds <= 0) return;
    _idle = Timer(Duration(seconds: go.idleSeconds), _goIdle);
  }

  void _goIdle() {
    if (!mounted) return;
    // Never over a sale being paid or a sheet that is open: only from the
    // main screens, as the till only idles from the sale screen.
    if (goNavigator.currentState?.canPop() ?? false) {
      _touch();
      return;
    }
    setState(() => _idleShown = true);
  }

  void _wake() {
    final go = ref.read(tapProvider).config.go;
    setState(() => _idleShown = false);
    if (go.idleRequirePin) {
      ref.read(tapProvider.notifier).lock();
    } else {
      _touch();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    // The kitchen has finished a table's food: the ready sound, and a banner.
    ref.listen(tapProvider.select((s) => s.alerts), (before, now) {
      if (now.length > (before?.length ?? 0)) GoSounds.play(ref.read(tapProvider).config.go, GoSound.kitchenReady);
    });
    if (!s.config.licensed && !s.demo) return const Material(child: _NotLicensed());
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touch(),
      child: Stack(children: [
        // The owner's rule: no orders while the back office cannot be reached.
        SellingWaits(
          waits: !s.online && !s.demo,
          onTurnedAway: () {
            HapticFeedback.selectionClick();
            ref.read(connectionProvider.notifier).nudge();
          },
          child: widget.child,
        ),
        Positioned(
          left: 16,
          right: 16,
          top: 0,
          child: SafeArea(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, a) => SlideTransition(position: Tween(begin: const Offset(0, -1.2), end: Offset.zero).animate(a), child: child),
              child: s.alerts.isEmpty
                  ? const SizedBox.shrink()
                  : Material(
                      key: ValueKey(s.alerts.first),
                      color: Tp.lime,
                      elevation: 8,
                      borderRadius: BorderRadius.circular(14),
                      child: ListTile(
                        leading: Icon(Icons.room_service_rounded, color: Tp.onLime),
                        title: Text(s.alerts.first, style: TextStyle(color: Tp.onLime, fontWeight: FontWeight.w800)),
                        subtitle: s.alerts.length > 1 ? Text(tr('and {0} more', [s.alerts.length - 1]), style: TextStyle(color: Tp.onLime)) : null,
                        trailing: TextButton(onPressed: () => ref.read(tapProvider.notifier).clearAlerts(), child: Text(tr('OK'), style: TextStyle(color: Tp.onLime, fontWeight: FontWeight.w800))),
                      ),
                    ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !_idleShown,
            child: AnimatedOpacity(
              opacity: _idleShown ? 1 : 0,
              duration: const Duration(milliseconds: 500),
              child: _idleShown ? IdleScreen(onWake: _wake) : const SizedBox.shrink(),
            ),
          ),
        ),
      ]),
    );
  }
}

/// While the back office cannot be reached: the page can be read and scrolled,
/// and a touch that would change something is turned away.
class SellingWaits extends StatefulWidget {
  const SellingWaits({super.key, required this.waits, required this.onTurnedAway, required this.child});
  final bool waits;
  final VoidCallback onTurnedAway;
  final Widget child;

  @override
  State<SellingWaits> createState() => _SellingWaitsState();
}

class _SellingWaitsState extends State<SellingWaits> {
  Timer? _look;
  bool _free = false;
  _TurnAway? _touch;

  /// Everything works while one of these is open: Settings and what it opens,
  /// the menu that leads there, and a payment already running, which keeps its
  /// Cancel and its result, and the receipt after it. So does a box with no way
  /// past it but its own keys: a card reader being waited for has only Cancel.
  static bool _opens(Element e) {
    final w = e.widget;
    if (w is SettingsPage || w is ConnectionPage || w is NavigationDrawer || w is CardPayScreen || w is QrPayPage || w is ApprovedBurst || w is WorksOffline) return true;
    if (w is! AlertDialog && w is! BottomSheet) return false;
    final route = ModalRoute.of(e);
    return route is PopupRoute && !route.barrierDismissible;
  }

  /// On any other page only the ways out of it do: the menu, Back, the lights
  /// in the bar, and a tap outside an open sheet.
  static bool _leaves(Element e) => switch (e.widget) {
        DrawerButton() || BackButton() || CloseButton() || StatusChips() || ModalBarrier() || IconButton(icon: Icon(icon: Icons.arrow_back_rounded)) => true,
        _ => false,
      };

  /// What is on screen that is [which].
  List<Element> _found(bool Function(Element) which) {
    final found = <Element>[];
    void look(Element e) {
      if (which(e)) found.add(e);
      e.visitChildren(look);
    }

    look(context as Element);
    return found;
  }

  static bool _hits(HitTestResult hit, List<Element> among) {
    final drawn = {for (final e in among) e.renderObject};
    return hit.path.any((h) => drawn.contains(h.target));
  }

  /// Whether this touch is turned away, and if a sideways drag is as well: a
  /// line of the sale swiped off is a change, where a page turned is not.
  (bool, bool) _turns(PointerDownEvent event) {
    if (!widget.waits || _found(_opens).isNotEmpty) return (false, false);
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, event.position, event.viewId);
    return (!_hits(hit, _found(_leaves)), _hits(hit, _found((e) => e.widget is Dismissible)));
  }

  static final _presses = {LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.space, LogicalKeyboardKey.select, LogicalKeyboardKey.gameButtonA};

  /// OK on a remote, or Enter on a keyboard, is a touch where the focus is.
  KeyEventResult _key(KeyEvent event) {
    if (!mounted || !widget.waits || event is KeyUpEvent || !_presses.contains(event.logicalKey)) return KeyEventResult.ignored;
    final at = FocusManager.instance.primaryFocus?.context;
    if (at == null || _found(_opens).isNotEmpty) return KeyEventResult.ignored;
    // Typing carries on; Enter in a one-line field sends what was typed.
    final field = at.findAncestorWidgetOfExactType<EditableText>();
    if (field != null && (event.logicalKey == LogicalKeyboardKey.space || field.maxLines != 1)) return KeyEventResult.ignored;
    var leaves = false;
    at.visitAncestorElements((e) => !(leaves = _leaves(e)));
    if (leaves) return KeyEventResult.ignored;
    if (event is KeyDownEvent) widget.onTurnedAway();
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
    _watch();
  }

  @override
  void didUpdateWidget(SellingWaits old) {
    super.didUpdateWidget(old);
    if (old.waits != widget.waits) _watch();
  }

  /// VoiceOver and TalkBack press a key without touching it, so for them the
  /// page is held as one, and let go as soon as another is open.
  void _watch() {
    _look?.cancel();
    _free = widget.waits && _found(_opens).isNotEmpty;
    if (!widget.waits) return;
    _look = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!SemanticsBinding.instance.semanticsEnabled) return;
      final free = _found(_opens).isNotEmpty;
      if (free != _free) setState(() => _free = free);
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    _look?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        blockUserActions: widget.waits && !_free,
        // A listener hears a move before the page's own gestures do, so even the
        // quickest swipe is turned away.
        child: Listener(
          onPointerMove: (e) => _touch?.moved(e),
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            gestures: {
              _TurnAway: GestureRecognizerFactoryWithHandlers<_TurnAway>(() => _touch = _TurnAway(_turns), (r) => r.onTurnedAway = () => widget.onTurnedAway()),
            },
            child: widget.child,
          ),
        ),
      );
}

/// Something that still works while selling waits, over any page.
class WorksOffline extends StatelessWidget {
  const WorksOffline({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Takes a tap or a long press before the key under it does, and leaves a drag
/// to the page, so it still scrolls. Every finger is judged by itself: with a
/// thumb resting on the screen, the next finger's tap is turned away too.
class _TurnAway extends GestureRecognizer {
  _TurnAway(this.turns);
  final (bool, bool) Function(PointerDownEvent) turns;
  VoidCallback? onTurnedAway;
  final _down = <int, ({Offset from, bool swipes, GestureArenaEntry entry, Timer held})>{};
  bool _swipes = false;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (!super.isPointerAllowed(event)) return false;
    final (turned, swipes) = turns(event);
    _swipes = swipes;
    return turned;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final finger = event.pointer;
    _down[finger] = (
      from: event.position,
      swipes: _swipes,
      entry: GestureBinding.instance.gestureArena.add(finger, this),
      // Sooner than any long press.
      held: Timer(const Duration(milliseconds: 400), () => _end(finger, turned: true)),
    );
    GestureBinding.instance.pointerRouter.addRoute(finger, _heard);
  }

  void _heard(PointerEvent event) {
    final touch = _down[event.pointer];
    if (touch == null) return;
    if (event is PointerUpEvent) {
      _end(event.pointer, turned: true);
    } else if (event is PointerCancelEvent || (event.position - touch.from).distance > kTouchSlop) {
      _end(event.pointer, turned: false);
    }
  }

  void moved(PointerMoveEvent event) {
    final touch = _down[event.pointer];
    if (touch == null || !touch.swipes) return;
    final by = event.position - touch.from;
    if (by.dx.abs() > 8 && by.dx.abs() > by.dy.abs()) _end(event.pointer, turned: true);
  }

  void _end(int finger, {required bool turned}) {
    final touch = _down.remove(finger);
    if (touch == null) return;
    touch.held.cancel();
    GestureBinding.instance.pointerRouter.removeRoute(finger, _heard);
    touch.entry.resolve(turned ? GestureDisposition.accepted : GestureDisposition.rejected);
    if (turned) onTurnedAway?.call();
  }

  @override
  void acceptGesture(int pointer) {} // nobody else wants it: turned away once it lifts

  @override
  void rejectGesture(int pointer) => _end(pointer, turned: false); // the page scrolls

  @override
  void dispose() {
    for (final finger in [..._down.keys]) {
      _end(finger, turned: false);
    }
    super.dispose();
  }

  @override
  String get debugDescription => 'turned away';
}

class _NotLicensed extends ConsumerWidget {
  const _NotLicensed();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final venue = ref.watch(tapProvider.select((s) => s.venue?.name));
    // Never a dead end (owner, 2026-10-31: "nothing I can do, go back or
    // whatever"): the venue is named, and the device can leave it for another.
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const GoMark(size: 72),
          const SizedBox(height: 20),
          Text(tr('Vesopa Go is not on this venue\'s licence'), style: t.headlineSmall, textAlign: TextAlign.center),
          if (venue != null && venue.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(venue, style: t.titleMedium?.copyWith(color: context.goMuted), textAlign: TextAlign.center),
          ],
          const SizedBox(height: 8),
          Text(tr('Ask Vesopa to add Vesopa Go to your licences. It works the moment it is added.'), textAlign: TextAlign.center),
          const SizedBox(height: 20),
          Wrap(spacing: 12, runSpacing: 12, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(onPressed: () => ref.read(tapProvider.notifier).refresh(), icon: const Icon(Icons.refresh_rounded), label: Text(tr('Check again'))),
            OutlinedButton.icon(
              onPressed: () async {
                // This screen sits above the app's Navigator (MaterialApp.builder),
                // so the question is asked of the navigator itself: with this
                // screen's own context it had nowhere to open (owner, 2026-10-31).
                final at = goNavigator.currentContext;
                final sure = at == null ||
                    true == await showDialog<bool>(
                  context: at,
                  builder: (c) => AlertDialog(
                    title: Text(tr('Sign out of this venue?')),
                    content: Text(tr('This device goes back to the first screen, to sign in to another venue.')),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                      FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Sign out'))),
                    ],
                  ),
                );
                if (sure == true) await ref.read(tapProvider.notifier).forgetPhone();
              },
              icon: const Icon(Icons.logout_rounded),
              label: Text(tr('Sign out of this venue')),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// The till's idle screen: the venue's wallpaper from the back office (Till
/// settings > Idle screen), the time, and the venue's message.
class IdleScreen extends ConsumerStatefulWidget {
  const IdleScreen({super.key, required this.onWake});
  final VoidCallback onWake;
  @override
  ConsumerState<IdleScreen> createState() => _IdleScreenState();
}

class _IdleScreenState extends ConsumerState<IdleScreen> with SingleTickerProviderStateMixin {
  late final Timer _clock = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800), value: 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ambientMotion(context) && !_pulse.isAnimating) _pulse.repeat(reverse: true);
  }

  @override
  void dispose() {
    _clock.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final url = s.config.idleImageUrl;
    final image = url == null ? null : (url.startsWith('http') ? url : '$apiBase${url.startsWith('/') ? '' : '/'}$url');
    final now = TimeOfDay.now();
    final time = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final narrow = MediaQuery.sizeOf(context).shortestSide < 600;
    // No picture of the venue's own: Go's line art and the Vesopa wordmark,
    // in Day or Night as the device is (owner, 2026-12-12), and the words in
    // the colour that reads on it.
    final sketch = image == null ? SketchPalette.of(context) : null;
    final ink = sketch?.text ?? Colors.white;
    final glassDark = sketch != null && sketch == SketchPalette.day;
    // A Material under it: text outside one is drawn with Flutter's warning
    // underlines (the two yellow lines under the words, iPad 2026-10-28).
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onWake,
      child: Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Tp.inkDeep),
        // The whole picture in the middle, the rest of the screen in its own
        // background colour (Android, 2026-10-30: it was cropped off-centre).
        if (image != null) IdleWallpaper(url: image, fill: DevicePrefs.idleFill) else const IdleSketch(),
        // Keeps the words readable on any picture; off in this device's
        // settings for a picture that is the whole idle screen.
        if (image != null && DevicePrefs.idleShade && (DevicePrefs.idleTop || DevicePrefs.idleMessage))
          const DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x66000000), Color(0x00000000), Color(0xB3000000)])),
          ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // A phone: the time on top, as the iPhone's own lock screen, and
              // the venue's logo and name under it, the name shrinking to fit
              // (owner, 2026-11-02). A tablet keeps them in one row.
              if (DevicePrefs.idleTop && narrow)
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Center(
                    child: Text(time, style: TextStyle(fontSize: 72, height: 1.05, fontWeight: FontWeight.w800, color: ink, fontFeatures: Tp.tabular)),
                  ),
                  const SizedBox(height: 12),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const VenueMark(height: 40, maxWidth: 110),
                    const SizedBox(width: 12),
                    // Its own width, so logo and name sit centred together;
                    // a long name scales down rather than being cut short.
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(s.venue?.name ?? appName,
                            maxLines: 1,
                            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: ink)),
                      ),
                    ),
                  ]),
                ])
              else if (DevicePrefs.idleTop)
                Row(children: [
                  // The venue's own logo, exactly as drawn: no tile behind it
                  // (owner, 2026-10-31); Go's mark only when there is none.
                  const VenueMark(height: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FitText(s.venue?.name ?? appName,
                            maxLines: 2, minSize: 11,
                            style: TextStyle(fontSize: 20, height: 1.15, fontWeight: FontWeight.w700, color: ink)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(time, style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: ink, fontFeatures: Tp.tabular)),
                ]),
              const Spacer(),
              if (DevicePrefs.idleMessage) Center(
                child: FadeTransition(
                  opacity: Tween(begin: 0.7, end: 1.0).animate(_pulse),
                  // Glass, as Apple's own controls over a picture: the
                  // wallpaper blurred through it, a hairline edge, white words.
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                    decoration: BoxDecoration(
                      color: glassDark ? const Color(0xFF0B0E0A).withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: (glassDark ? const Color(0xFF0B0E0A) : Colors.white).withValues(alpha: glassDark ? 0.22 : 0.35), width: 0.8),
                    ),
                    // A venue's message can be a sentence: it wraps between
                    // words and shrinks until it fits, never running off the
                    // screen or splitting a word (iPad, 2026-10-28).
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * 0.8 - 56,
                        maxHeight: MediaQuery.sizeOf(context).height * 0.3,
                      ),
                      child: FitText(s.config.idleMessage,
                          textAlign: TextAlign.center,
                          maxLines: 4,
                          minSize: 14,
                          style: TextStyle(fontSize: 26, height: 1.2, fontWeight: FontWeight.w700, color: ink, letterSpacing: 0.2)),
                    ),
                  ),
                  ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ]),
          ),
        ),
        Positioned(left: 20, bottom: 20, child: SafeArea(child: _Brightness(ink: ink))),
      ]),
      ),
    );
  }
}

/// Brightness, as one quick button in the idle screen's corner (owner,
/// 2026-10-30, after iOS and Android's own): a tap opens a slider beside it,
/// a tap on the button again puts it away. Taps here do not wake the screen.
class _Brightness extends StatefulWidget {
  const _Brightness({this.ink = Colors.white});

  /// White over a picture or Night's sketch, ink over Day's.
  final Color ink;
  @override
  State<_Brightness> createState() => _BrightnessState();
}

class _BrightnessState extends State<_Brightness> {
  bool _open = false;
  double _level = 0.6;

  Future<void> _toggle() async {
    if (!_open) {
      try {
        _level = await ScreenBrightness.instance.application;
      } catch (_) {}
    }
    if (mounted) setState(() => _open = !_open);
  }

  Future<void> _set(double v) async {
    setState(() => _level = v);
    try {
      await ScreenBrightness.instance.setApplicationScreenBrightness(v.clamp(0.05, 1.0));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: _open ? 300 : 52,
            height: 52,
            decoration: BoxDecoration(
              color: widget.ink.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: widget.ink.withValues(alpha: 0.25), width: 0.8),
            ),
            child: Row(children: [
              IconButton(color: widget.ink, onPressed: _toggle, icon: Icon(_open ? Icons.close_rounded : Icons.brightness_6_rounded)),
              if (_open)
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: widget.ink,
                      inactiveTrackColor: widget.ink.withValues(alpha: 0.25),
                      thumbColor: widget.ink,
                      overlayColor: widget.ink.withValues(alpha: 0.12),
                    ),
                    child: Slider(value: _level.clamp(0.05, 1.0), min: 0.05, onChanged: _set),
                  ),
                ),
            ]),
          ),
        ),
      );
}

/// The idle picture fitted whole and centred, on its own edge colour, so a
/// picture of any shape fills any screen without being cropped.
class IdleWallpaper extends StatefulWidget {
  const IdleWallpaper({super.key, required this.url, this.fill = false});
  final String url;

  /// Fills the screen, cropping the picture's edges, rather than showing it
  /// whole on its own edge colour (this device's settings).
  final bool fill;
  @override
  State<IdleWallpaper> createState() => IdleWallpaperState();
}

class IdleWallpaperState extends State<IdleWallpaper> {
  static final _edges = <String, Color>{};
  Color? _edge;

  @override
  void initState() {
    super.initState();
    _edge = _edges[widget.url];
    if (_edge == null) _read();
  }

  /// The average of the picture's four corners: its background, in practice.
  Future<void> _read() async {
    final stream = CachedNetworkImageProvider(widget.url).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) async {
      stream.removeListener(listener);
      final img = info.image;
      final data = await img.toByteData();
      if (data == null || !mounted) return;
      int r = 0, g = 0, b = 0;
      final w = img.width, h = img.height;
      for (final (x, y) in [(2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3)]) {
        final i = (y.clamp(0, h - 1) * w + x.clamp(0, w - 1)) * 4;
        r += data.getUint8(i);
        g += data.getUint8(i + 1);
        b += data.getUint8(i + 2);
      }
      final c = Color.fromARGB(255, r ~/ 4, g ~/ 4, b ~/ 4);
      _edges[widget.url] = c;
      if (mounted) setState(() => _edge = c);
    }, onError: (_, _) => stream.removeListener(listener));
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        color: _edge ?? Tp.inkDeep,
        child: CachedNetworkImage(
          imageUrl: widget.url,
          fit: widget.fill ? BoxFit.cover : BoxFit.contain,
          alignment: Alignment.center,
          fadeInDuration: const Duration(milliseconds: 600),
          errorWidget: (_, _, _) => const SizedBox.shrink(),
        ),
      );
}

/// The venue's own logo, exactly as the venue made it: no tile, frame or
/// background behind it (owner, 2026-10-31). Go's mark when the venue has
/// none anywhere, or it will not load.
///
/// Its corners are rounded by the venue's own radius, 4 to 9 points, 6 unless
/// set (owner, 2026-12-12; back office Vesopa Go options > Look, or a manager
/// in Go's Settings > Appearance): Go's mark and the venue's logo alike.
class VenueMark extends ConsumerWidget {
  const VenueMark({super.key, this.height = 40, this.maxWidth = 180, this.radius});
  final double height;
  final double maxWidth;

  /// A radius to draw with instead of the venue's (Settings' preview).
  final double? radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(tapProvider.select((s) => s.config.markUrl));
    final double r = radius ?? ref.watch(tapProvider.select<double>((s) => s.config.go.markRadius));
    if (url == null) return GoMark(key: const ValueKey('venue-mark-go'), size: height * 0.9, radius: r);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height, maxWidth: maxWidth),
      child: ClipRRect(
        key: const ValueKey('venue-mark-logo'),
        borderRadius: BorderRadius.circular(r),
        child: CachedNetworkImage(
          imageUrl: url.startsWith('http') ? url : '$apiBase${url.startsWith('/') ? '' : '/'}$url',
          fit: BoxFit.contain,
          alignment: Alignment.centerLeft,
          placeholder: (_, _) => SizedBox(height: height, width: height),
          errorWidget: (_, _, _) => GoMark(size: height * 0.9, radius: r),
        ),
      ),
    );
  }
}
