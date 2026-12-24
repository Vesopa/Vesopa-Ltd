import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/theme.dart';
import '../core/api.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import '../data/orders.dart';

/// One order, live: what stage it is at, from the restaurant's own screens,
/// checked every 10 seconds while it is open.
class OrderPage extends ConsumerStatefulWidget {
  const OrderPage({super.key, required this.publicId, this.openPay});

  final String publicId;

  /// Just placed and to be paid by card: the payment page opens at once.
  final String? openPay;

  @override
  ConsumerState<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends ConsumerState<OrderPage> {
  TrackedOrder? _order;
  String? _error;
  Timer? _timer;
  String? _lastHeadline;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.openPay != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(widget.openPay!));
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_order == null || !_order!.finished) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final o = await ref.read(dropApiProvider).track(widget.publicId);
      if (!mounted) return;
      if (_lastHeadline != null && _lastHeadline != o.headline) HapticFeedback.mediumImpact();
      _lastHeadline = o.headline;
      setState(() {
        _order = o;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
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
    final o = _order;
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Drop.ink,
      appBar: AppBar(
        backgroundColor: Drop.ink,
        foregroundColor: Drop.white,
        surfaceTintColor: Colors.transparent,
        title: Text(o == null ? 'Your order' : 'Order ${o.number}', style: Drop.display(19)),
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
                padding: EdgeInsets.fromLTRB(20, 8, 20, pad.bottom + 32),
                children: [
                  _Hero(order: o),
                  const SizedBox(height: 18),
                  Semantics(liveRegion: true, child: Text(o.headline, style: Drop.display(28, height: 1.1))),
                  if (o.statusNote != null) ...[
                    const SizedBox(height: 6),
                    Text(o.statusNote!, style: const TextStyle(color: Drop.softer, height: 1.4)),
                  ],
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
                      child: Text(
                        'Please pay ${money(o.delivery!.cashDuePence!)} in cash to the driver.',
                        style: const TextStyle(color: Drop.white),
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  _Box(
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
                  ),
                ],
              ),
            ),
    );
  }
}

/// The scooter: still at the restaurant, riding while out for delivery,
/// parked when done. Still under "reduce motion".
class _Hero extends StatefulWidget {
  const _Hero({required this.order});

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
    return Container(
      height: 170,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const RadialGradient(colors: [Color(0xFF34420C), Color(0xFF141709), Drop.ink], stops: [0, .55, 1], radius: 1.1),
      ),
      child: ExcludeSemantics(
        child: AnimatedAlign(
          duration: still ? Duration.zero : const Duration(milliseconds: 900),
          curve: Curves.easeInOutCubic,
          alignment: Alignment(x, .2),
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, child) => Transform.translate(offset: Offset(0, riding ? -3 * _c.value : 0), child: child),
            child: Opacity(opacity: o.stopped ? .35 : 1, child: Image.asset('assets/brand/scooter.png', height: 120)),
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
  const _Box({required this.child, this.warn = false});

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
