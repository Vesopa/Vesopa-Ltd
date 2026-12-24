import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/models.dart';
import '../state/customer_state.dart';
import '../state/extras.dart';

/// Where an order has got to, read from the café every few seconds until
/// nothing more will happen to it.
class TrackPage extends ConsumerStatefulWidget {
  const TrackPage({super.key, required this.publicId, this.every = const Duration(seconds: 8), this.justPlaced = false});
  final String publicId;
  final Duration every;

  /// Straight from checkout: say thank you first.
  final bool justPlaced;

  @override
  ConsumerState<TrackPage> createState() => _TrackPageState();
}

class _TrackPageState extends ConsumerState<TrackPage> with WidgetsBindingObserver {
  TrackedOrder? order;
  Object? error;
  Timer? timer;
  bool cancelling = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  /// Back from the card payment page: ask straight away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  // Which read is the latest: a resume during a read must not leave two
  // timers re-arming themselves.
  int generation = 0;

  Future<void> load() async {
    timer?.cancel();
    final mine = ++generation;
    try {
      final o = await ref.read(customerApiProvider).track(widget.publicId);
      if (!mounted || mine != generation) return;
      ref.read(orderWatchProvider.notifier).seen(o);
      setState(() {
        order = o;
        error = null;
      });
      if (o.finished) return;
    } on ApiException catch (e) {
      if (!mounted || mine != generation) return;
      setState(() => error = e);
    }
    if (mounted && mine == generation) timer = Timer(widget.every, load);
  }

  Future<void> payNow() async {
    final url = order?.payUrl;
    if (url == null) return;
    await launchUrl(ref.read(configProvider).absolute(url), mode: LaunchMode.inAppBrowserView);
  }

  Future<void> cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: const Text('You can cancel until the café accepts it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancel order')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => cancelling = true);
    try {
      await ref.read(customerApiProvider).cancel(widget.publicId);
      await load();
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => cancelling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = order;
    return Scaffold(
      appBar: AppBar(title: Text(o == null ? 'YOUR ORDER' : 'ORDER ${o.number}')),
      body: o == null
          ? (error != null ? ErrorPanel(error: error!, onRetry: load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              color: Brand.red,
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (widget.justPlaced) const _Thanks(),
                  if (o.isDemo)
                    const Card(
                      child: Padding(padding: EdgeInsets.all(12), child: Text('This was a test payment: no food will be made.')),
                    ),
                  _Status(order: o),
                  const SizedBox(height: 14),
                  if (o.status == 'awaiting_payment' && o.payUrl != null)
                    FilledButton.icon(onPressed: payNow, icon: const Icon(Icons.lock_rounded), label: const Text('Finish paying')),
                  if (o.status == 'placed' || o.status == 'awaiting_payment')
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: OutlinedButton(onPressed: cancelling ? null : cancel, child: const Text('Cancel order')),
                    ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Brand.white, borderRadius: BorderRadius.circular(Brand.radius), boxShadow: Brand.shadow),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('WHAT YOU ORDERED', style: displayStyle(17)),
                        const SizedBox(height: 10),
                        for (final l in o.lines)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(child: Text('${l.qty} × ${l.name}')),
                                Text(money(l.unitMinor * l.qty)),
                              ],
                            ),
                          ),
                        const Divider(height: 20),
                        Row(
                          children: [
                            Expanded(child: Text('TOTAL', style: displayStyle(19))),
                            Text(money(o.totalMinor), style: displayStyle(19, color: Brand.red)),
                          ],
                        ),
                        if (o.delivery != null && o.delivery!.cashDueMinor > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text('Pay ${money(o.delivery!.cashDueMinor)} in cash to the driver.', style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  const PoweredBy(),
                ],
              ),
            ),
    );
  }
}

/// "Order sent": a tick that draws itself, once.
class _Thanks extends StatelessWidget {
  const _Thanks();
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0, end: 1),
    duration: const Duration(milliseconds: 700),
    curve: Curves.elasticOut,
    builder: (_, v, child) => Transform.scale(
      scale: 0.6 + 0.4 * v,
      child: Opacity(opacity: v.clamp(0, 1).toDouble(), child: child),
    ),
    child: Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(color: Brand.red, shape: BoxShape.circle),
            child: const Icon(Icons.check_rounded, color: Brand.white, size: 30),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text('THANK YOU! YOUR ORDER IS IN.', style: displayStyle(20))),
        ],
      ),
    ),
  );
}

/// The steps an order goes through, and which it is on.
class _Status extends StatelessWidget {
  const _Status({required this.order});
  final TrackedOrder order;

  @override
  Widget build(BuildContext context) {
    final o = order;
    final d = o.delivery;
    if (o.status == 'rejected' || o.status == 'cancelled') {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Brand.black, borderRadius: BorderRadius.circular(Brand.radius)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(o.status == 'cancelled' ? 'Order cancelled' : 'The café could not take this order', style: displayStyle(22, color: Brand.white)),
            if (o.statusNote != null) ...[const SizedBox(height: 8), Text(o.statusNote!, style: const TextStyle(color: Brand.white))],
          ],
        ),
      );
    }
    final steps = d == null ? const ['Order sent', 'Accepted', 'Ready to collect', 'Collected'] : const ['Order sent', 'Being made', 'On the way', 'Delivered'];
    final icons = d == null
        ? const [Icons.receipt_long_rounded, Icons.soup_kitchen_rounded, Icons.storefront_rounded, Icons.celebration_rounded]
        : const [Icons.receipt_long_rounded, Icons.soup_kitchen_rounded, Icons.delivery_dining_rounded, Icons.celebration_rounded];
    final int at;
    if (o.status == 'awaiting_payment') {
      at = -1;
    } else if (d == null) {
      at = switch (o.status) {
        'accepted' => 1,
        'ready' => 2,
        'served' => 3,
        _ => 0,
      };
    } else {
      at = d.state == 'delivered'
          ? 3
          : d.state == 'out'
          ? 2
          : o.status == 'placed'
          ? 0
          : 1;
    }
    final headline = at == -1
        ? 'Waiting for your payment'
        : d == null
        ? ['The café has your order', 'Accepted: being made', 'Ready to collect', 'Collected. Enjoy!'][at]
        : [
            'The café has your order',
            'Being made${o.etaMinutes != null ? ', about ${o.etaMinutes} min' : ''}',
            '${d.driver ?? 'Your driver'} is on the way',
            'Delivered. Enjoy!',
          ][at];
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Brand.red, borderRadius: BorderRadius.circular(24), boxShadow: Brand.shadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 400),
                transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                child: Container(
                  key: ValueKey(at),
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(color: Brand.white, shape: BoxShape.circle),
                  child: Icon(at < 0 ? Icons.lock_clock_rounded : icons[at], color: Brand.red, size: 30),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(headline, style: displayStyle(23, color: Brand.white)),
                ),
              ),
            ],
          ),
          if (o.statusNote != null && at < 3) ...[const SizedBox(height: 10), Text(o.statusNote!, style: const TextStyle(color: Brand.white))],
          if (d?.state == 'failed' && d?.note != null) ...[
            const SizedBox(height: 8),
            Text(
              'Delivery problem: ${d!.note}. The café will call you.',
              style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 16),
          ExcludeSemantics(
            child: Row(
              children: [
                for (var i = 0; i < steps.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: i <= at ? 1 : 0),
                      duration: const Duration(milliseconds: 600),
                      builder: (_, v, _) => ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(value: v, minHeight: 6, color: Brand.white, backgroundColor: Brand.white.withValues(alpha: 0.28)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Icon(
                    i <= at ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: i <= at ? Brand.white : Brand.white.withValues(alpha: 0.5),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    steps[i],
                    style: TextStyle(color: Brand.white, fontWeight: i == at ? FontWeight.w800 : FontWeight.w500),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
