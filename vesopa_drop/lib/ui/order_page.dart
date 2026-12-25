import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/theme.dart';
import '../core/api.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import '../data/orders.dart';
import '../data/push.dart';
import 'adaptive.dart';

/// One order, live: what stage it is at, from the restaurant's own screens,
/// checked every 10 seconds while it is on the screen. Behind another tab it
/// waits, and looks again the moment it is back, as it does when the app itself
/// comes back to the front.
class OrderPage extends ConsumerStatefulWidget {
  const OrderPage({super.key, required this.publicId, this.openPay, this.embedded = false});

  final String publicId;

  /// Just placed and to be paid by card: the payment page opens at once.
  final String? openPay;

  /// Inside the Orders tab's pane, beside the list: no back button, and the
  /// pane's own background shows.
  final bool embedded;

  @override
  ConsumerState<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends ConsumerState<OrderPage> {
  TrackedOrder? _order;
  String? _error;
  Timer? _timer;
  late final AppLifecycleListener _front;
  String? _lastHeadline;

  /// Looks are numbered: they can overlap (the timer's and a notification's),
  /// and an older answer that arrives last must not put the order, or its live
  /// card, back a step.
  int _asked = 0;
  int _answered = 0;

  /// Not behind another tab, nor in a pane there is no room for.
  bool _showing = false;

  /// Orders whose "Get live updates" card was put away on this visit.
  final _notNow = <String>{};
  bool _turningOn = false;

  /// The scooter keeps riding when the page changes between one column and two.
  final _hero = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.openPay != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(widget.openPay!));
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _look());
    // What came while the app was away is on the Lock Screen, not here yet.
    _front = AppLifecycleListener(onResume: _look);
  }

  /// Also right after initState, for the first look.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final showing = Visibility.of(context);
    if (showing == _showing) return;
    _showing = showing;
    _look();
  }

  /// The Orders pane may show another order in the same place.
  @override
  void didUpdateWidget(OrderPage old) {
    super.didUpdateWidget(old);
    if (old.publicId == widget.publicId) return;
    _order = null;
    _error = null;
    _lastHeadline = null;
    _look();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _front.dispose();
    super.dispose();
  }

  /// Asks the restaurant again, if there is somebody to see it and anything
  /// left to happen.
  void _look() {
    if (_showing && !(_order?.finished ?? false)) _load();
  }

  Future<void> _load() async {
    // Closed while the payment page was opening over it.
    if (!mounted) return;
    final id = widget.publicId;
    final look = ++_asked;
    try {
      final o = await ref.read(dropApiProvider).track(id);
      if (!mounted || id != widget.publicId || look < _answered) return;
      _answered = look;
      if (_lastHeadline != null && _lastHeadline != o.headline) HapticFeedback.mediumImpact();
      _lastHeadline = o.headline;
      setState(() {
        _order = o;
        _error = null;
      });
      // Its notifications and live card keep up on their own; the page never waits for them.
      unawaited(ref.read(pushProvider.notifier).follow(o));
    } on ApiException catch (e) {
      if (mounted && id == widget.publicId) setState(() => _error = e.message);
    }
  }

  /// The system asks its own question; a no is a no, and the card goes.
  Future<void> _turnOn() async {
    setState(() => _turningOn = true);
    final push = ref.read(pushProvider.notifier);
    var on = false;
    try {
      on = await push.turnOn();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _turningOn = false);
    final o = _order;
    if (on && o != null) unawaited(push.follow(o));
  }

  Future<void> _pay() async {
    final url = _order?.payUrl;
    if (url != null) await _open(url);
  }

  Future<void> _open(String url) async {
    try {
      await launchUrl(ref.read(dropApiProvider).absolute(url), mode: LaunchMode.inAppBrowserView);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The payment page could not open. Please try again.')));
      }
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    // A notification about this order while it is open: look again at once.
    ref.listen(pushArrivalsProvider, (_, next) {
      if (next.value == widget.publicId) _load();
    });
    final push = ref.watch(pushProvider).value ?? const PushState();
    // By this page's own box, not the window: in the Orders pane it can be
    // narrow in a wide window.
    return LayoutBuilder(builder: (context, box) => _page(context, box.maxWidth, push));
  }

  static const _twoColumnsFrom = 900.0;
  static const _twoColumns = 1040.0;

  Widget _page(BuildContext context, double width, PushState push) {
    final o = _order;
    final pad = MediaQuery.paddingOf(context);
    final room = width - pad.horizontal;
    final wide = room >= _twoColumnsFrom;
    // What is left over goes to the sides; the title lines up with the page under it.
    final side = math.max(20.0, (room - (wide ? _twoColumns : Fit.form)) / 2);
    final ground = widget.embedded ? Colors.transparent : Drop.ink;
    return Scaffold(
      backgroundColor: ground,
      appBar: inLineWith(
        side,
        AppBar(
          automaticallyImplyLeading: !widget.embedded,
          centerTitle: widget.embedded ? false : null,
          titleSpacing: widget.embedded ? 20 : null,
          backgroundColor: ground,
          foregroundColor: Drop.white,
          surfaceTintColor: Colors.transparent,
          title: Text(o == null ? 'Your order' : 'Order ${o.number}', style: Drop.display(19)),
        ),
      ),
      body: o == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(color: Drop.lime)
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Drop.softer),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _load,
                            style: FilledButton.styleFrom(backgroundColor: Drop.lime, foregroundColor: Drop.ink),
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
            )
          : RefreshIndicator(
              color: Drop.ink,
              backgroundColor: Drop.lime,
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad.left + side, 8, pad.right + side, pad.bottom + 32),
                children: wide
                    ? [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _progress(o)),
                            ),
                            const SizedBox(width: 32),
                            SizedBox(width: 380, child: Column(children: [_details(o), ..._live(o, push)])),
                          ],
                        ),
                      ]
                    : [..._progress(o), ..._live(o, push), const SizedBox(height: 22), _details(o)],
              ),
            ),
    );
  }

  /// Where the order is.
  List<Widget> _progress(TrackedOrder o) => [
    _Hero(key: _hero, order: o),
    const SizedBox(height: 18),
    Semantics(liveRegion: true, child: Text(o.headline, style: Drop.display(28, height: 1.1))),
    if (o.statusNote != null) ...[const SizedBox(height: 6), Text(o.statusNote!, style: const TextStyle(color: Drop.softer, height: 1.4))],
    if (!o.finished && !o.awaitingPayment && o.etaMinutes != null) ...[
      const SizedBox(height: 6),
      Text(
        o.isDelivery ? 'Usually about ${o.etaMinutes} min from the order' : 'Usually ready in about ${o.etaMinutes} min',
        style: const TextStyle(color: Drop.lime, fontWeight: FontWeight.w600),
      ),
    ],
    if (o.isDemo) ...[
      const SizedBox(height: 10),
      const _Box(warn: true, child: Text('This is a test order: no money was taken and no food will be made.')),
    ],
    if (o.awaitingPayment && o.payUrl != null) ...[
      const SizedBox(height: 16),
      _Box(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The restaurant gets your order once the card payment goes through.',
              style: TextStyle(color: Drop.white, height: 1.4),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('pay'),
              onPressed: _pay,
              icon: const Icon(Icons.lock_rounded, size: 18),
              label: Text('Pay ${money(o.totalPence)}'),
              style: FilledButton.styleFrom(
                backgroundColor: Drop.lime,
                foregroundColor: Drop.ink,
                minimumSize: const Size(double.infinity, 52),
                textStyle: const TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
          ],
        ),
      ),
    ],
    if (!o.stopped && !o.awaitingPayment) ...[
      const SizedBox(height: 22),
      _Progress(steps: o.steps),
      const SizedBox(height: 18),
      for (final s in o.steps) _StepRow(step: s),
    ],
    if (o.delivery?.cashDuePence != null && o.delivery!.cashDuePence! > 0 && o.delivery!.state != 'delivered') ...[
      const SizedBox(height: 14),
      _Box(
        child: Text('Please pay ${money(o.delivery!.cashDuePence!)} in cash to the driver.', style: const TextStyle(color: Drop.white)),
      ),
    ],
  ];

  /// What was ordered.
  Widget _details(TrackedOrder o) => _Box(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                o.venueName ?? 'Your order',
                style: const TextStyle(color: Drop.white, fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
            Text(
              'No. ${o.number}',
              style: const TextStyle(color: Drop.lime, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final l in o.lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Text(
                  '${l.qty}×  ',
                  style: const TextStyle(color: Drop.softer, fontWeight: FontWeight.w700),
                ),
                Expanded(
                  child: Text(l.name, style: const TextStyle(color: Drop.white)),
                ),
                Text(money(l.each * l.qty), style: const TextStyle(color: Drop.softer)),
              ],
            ),
          ),
        if (o.delivery != null && o.delivery!.feePence > 0)
          Row(
            children: [
              const Expanded(
                child: Text('Delivery fee', style: TextStyle(color: Drop.softer)),
              ),
              Text(money(o.delivery!.feePence), style: const TextStyle(color: Drop.softer)),
            ],
          ),
        const Divider(color: Color(0x22FFFFFF)),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Total',
                style: TextStyle(color: Drop.white, fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              money(o.totalPence),
              style: const TextStyle(color: Drop.white, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text('Give this number if you call the restaurant.', style: TextStyle(color: Drop.soft, fontSize: 12.5)),
      ],
    ),
  );

  /// Live updates for an order still on its way: an offer when the system has
  /// never asked, a quiet line once they are allowed, nothing otherwise. The
  /// line goes by what the server said: allowed is not yet followed.
  List<Widget> _live(TrackedOrder o, PushState push) {
    if (o.finished || o.isDemo) return const [];
    if (push.working) {
      return switch (push.orders[o.publicId]) {
        true => const [SizedBox(height: 14), _LiveLine('Live updates are on for this order.', key: Key('live-on'), on: true)],
        false => const [
          SizedBox(height: 14),
          _LiveLine('We could not turn on live updates yet. This page still updates by itself.', key: Key('live-not-yet'), on: false),
        ],
        // Not asked yet, or an old order that is not followed.
        null => const [],
      };
    }
    // Nothing more to tell once a collection order is ready.
    final nothingToCome = !o.isDelivery && o.status == 'ready';
    if (!push.on || push.permission != PushPermission.ask || nothingToCome || _notNow.contains(o.publicId)) return const [];
    return [
      const SizedBox(height: 18),
      _LiveOffer(order: o, onTurnOn: _turningOn ? null : _turnOn, onNotNow: () => setState(() => _notNow.add(o.publicId))),
    ];
  }
}

class _LiveLine extends StatelessWidget {
  const _LiveLine(this.text, {super.key, required this.on});

  final String text;
  final bool on;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(on ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, size: 17, color: on ? Drop.lime : Drop.soft),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text, style: const TextStyle(color: Drop.soft, fontSize: 13)),
      ),
    ],
  );
}

/// Asked here, where it makes sense, and never at launch.
class _LiveOffer extends StatelessWidget {
  const _LiveOffer({required this.order, required this.onTurnOn, required this.onNotNow});

  final TrackedOrder order;

  /// Null while the system is asking its question.
  final VoidCallback? onTurnOn;
  final VoidCallback onNotNow;

  /// Only what is still to come for this order.
  String get _news {
    final toCome = switch (order.stageKey) {
      'paying' || 'placed' => order.isDelivery ? 'accepted, on its way and delivered' : 'accepted and ready',
      'out' => 'delivered',
      _ => order.isDelivery ? 'on its way and delivered' : 'ready',
    };
    return 'We will tell you when it is $toCome, or if something goes wrong. Never adverts.';
  }

  @override
  Widget build(BuildContext context) => _Box(
    key: const Key('live-offer'),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: const Color(0x1FA5C715), borderRadius: BorderRadius.circular(13)),
          child: const Icon(Icons.notifications_active_outlined, color: Drop.lime, size: 21),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Get live updates on this order',
                style: TextStyle(color: Drop.white, fontWeight: FontWeight.w700, fontSize: 15),
              ),
              const SizedBox(height: 3),
              Text(_news, style: const TextStyle(color: Drop.softer, fontSize: 13.5)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FilledButton(
                    key: const Key('live-turn-on'),
                    onPressed: onTurnOn,
                    style: FilledButton.styleFrom(
                      backgroundColor: Drop.lime,
                      foregroundColor: Drop.ink,
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      textStyle: const TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w800, fontSize: 14.5),
                    ),
                    child: const Text('Turn on'),
                  ),
                  TextButton(
                    key: const Key('live-not-now'),
                    onPressed: onNotNow,
                    style: TextButton.styleFrom(foregroundColor: Drop.softer, minimumSize: const Size(0, 44)),
                    child: const Text('Not now'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The scooter: still at the restaurant, riding while out for delivery,
/// parked when done. Still under "reduce motion".
class _Hero extends StatefulWidget {
  const _Hero({super.key, required this.order});

  final TrackedOrder order;

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final riding = o.isDelivery && o.delivery!.state == 'out';
    final still = MediaQuery.disableAnimationsOf(context);
    if (riding && !still) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else if (_c.isAnimating) {
      _c.stop();
    }
    final done = o.finished && !o.stopped;
    final x = riding ? 0.0 : (done ? 0.6 : -0.6);
    // Room to spare: a taller card, and the light follows the scooter (across a
    // wide box it would otherwise shine beside it).
    final big = Fit.of(context).wide;
    final height = big ? (MediaQuery.sizeOf(context).height * .25).clamp(170.0, 230.0) : 170.0;
    return AnimatedContainer(
      duration: still ? Duration.zero : const Duration(milliseconds: 900),
      curve: Curves.easeInOutCubic,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: big ? Border.all(color: Drop.line) : null,
        gradient: RadialGradient(
          center: big ? Alignment(x * .65, 0) : Alignment.center,
          colors: big ? const [Color(0xFF34420C), Color(0xFF1D2210), Drop.card] : const [Color(0xFF34420C), Color(0xFF141709), Drop.ink],
          stops: const [0, .55, 1],
          radius: 1.1,
        ),
      ),
      child: ExcludeSemantics(
        child: AnimatedAlign(
          duration: still ? Duration.zero : const Duration(milliseconds: 900),
          curve: Curves.easeInOutCubic,
          alignment: Alignment(x, .2),
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, child) => Transform.translate(offset: Offset(0, riding ? -3 * _c.value : 0), child: child),
            child: Opacity(
              opacity: o.stopped ? .35 : 1,
              child: Image.asset('assets/brand/scooter.png', height: height * 120 / 170),
            ),
          ),
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.steps});

  final List<OrderStep> steps;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 0; i < steps.length; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            height: 6,
            decoration: BoxDecoration(
              color: steps[i].done || steps[i].now ? Drop.lime : const Color(0xFF3A3A36),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      ],
    ],
  );
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step});

  final OrderStep step;

  @override
  Widget build(BuildContext context) {
    final t = step.time;
    final when = t == null ? '' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: step.done ? Drop.lime : Colors.transparent,
              border: Border.all(color: step.done || step.now ? Drop.lime : const Color(0xFF5E5E57), width: 2),
            ),
            child: step.done
                ? const Icon(Icons.check_rounded, size: 15, color: Drop.ink)
                : step.now
                ? const Center(
                    child: SizedBox(
                      width: 8,
                      height: 8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: Drop.lime, shape: BoxShape.circle),
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              step.label,
              style: TextStyle(
                color: step.done || step.now ? Drop.white : const Color(0xFF8A8A83),
                fontWeight: step.now ? FontWeight.w800 : FontWeight.w500,
                fontSize: 15,
              ),
            ),
          ),
          if (when.isNotEmpty) Text(when, style: const TextStyle(color: Drop.soft, fontSize: 13)),
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.child, this.warn = false});

  final Widget child;
  final bool warn;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: warn ? const Color(0xFF3A2E08) : Drop.card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Drop.line),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: Drop.white, height: 1.4),
      child: child,
    ),
  );
}
