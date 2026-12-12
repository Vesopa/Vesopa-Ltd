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

/// Where an order has got to, read from the café every few seconds until
/// nothing more will happen to it.
class TrackPage extends ConsumerStatefulWidget {
  const TrackPage({super.key, required this.publicId, this.every = const Duration(seconds: 8)});
  final String publicId;
  final Duration every;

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

  Future<void> load() async {
    timer?.cancel();
    try {
      final o = await ref.read(customerApiProvider).track(widget.publicId);
      if (!mounted) return;
      setState(() {
        order = o;
        error = null;
      });
      if (o.finished) return;
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => error = e);
    }
    if (mounted) timer = Timer(widget.every, load);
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
      appBar: AppBar(title: Text(o == null ? 'Your order' : 'Order ${o.number}')),
      body: o == null
          ? (error != null ? ErrorPanel(error: error!, onRetry: load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                if (o.isDemo)
                  const Card(child: Padding(padding: EdgeInsets.all(12), child: Text('This was a test payment: no food will be made.'))),
                _Status(order: o),
                const SizedBox(height: 16),
                if (o.status == 'awaiting_payment' && o.payUrl != null)
                  FilledButton.icon(onPressed: payNow, icon: const Icon(Icons.lock_rounded), label: const Text('Finish paying')),
                if (o.status == 'placed' || o.status == 'awaiting_payment')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(onPressed: cancelling ? null : cancel, child: const Text('Cancel order')),
                  ),
                const SizedBox(height: 16),
                Text('What you ordered', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                for (final l in o.lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(children: [Expanded(child: Text('${l.qty} × ${l.name}')), Text(money(l.unitMinor * l.qty))]),
                  ),
                const Divider(),
                Row(children: [
                  const Expanded(child: Text('Total', style: TextStyle(fontWeight: FontWeight.w800))),
                  Text(money(o.totalMinor), style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
                if (o.delivery != null && o.delivery!.cashDueMinor > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('Pay ${money(o.delivery!.cashDueMinor)} in cash to the driver.', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(height: 24),
                const PoweredBy(),
              ]),
            ),
    );
  }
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
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o.status == 'cancelled' ? 'Order cancelled' : 'The café could not take this order',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Brand.danger)),
            if (o.statusNote != null) ...[const SizedBox(height: 8), Text(o.statusNote!)],
          ]),
        ),
      );
    }
    final steps = d == null
        ? const ['Order sent', 'Accepted', 'Ready to collect', 'Collected']
        : const ['Order sent', 'Being made', 'On the way', 'Delivered'];
    final int at;
    if (o.status == 'awaiting_payment') {
      at = -1;
    } else if (d == null) {
      at = switch (o.status) { 'accepted' => 1, 'ready' => 2, 'served' => 3, _ => 0 };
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(liveRegion: true, child: Text(headline, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
          if (o.statusNote != null && at < 3) ...[const SizedBox(height: 6), Text(o.statusNote!)],
          if (d?.state == 'failed' && d?.note != null) ...[
            const SizedBox(height: 6),
            Text('Delivery problem: ${d!.note}. The café will call you.', style: const TextStyle(color: Brand.danger)),
          ],
          const SizedBox(height: 16),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Icon(i <= at ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: i <= at ? Brand.success : Colors.black26),
                const SizedBox(width: 10),
                Text(steps[i], style: TextStyle(fontWeight: i == at ? FontWeight.w800 : FontWeight.w500)),
              ]),
            ),
        ]),
      ),
    );
  }
}
