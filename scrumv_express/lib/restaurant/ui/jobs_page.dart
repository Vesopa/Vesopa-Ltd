import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/staff_models.dart';
import '../state/staff_state.dart';
import 'common.dart';

/// A driver's deliveries: the ones a manager has given them.
class JobsPage extends ConsumerStatefulWidget {
  const JobsPage({super.key});
  @override
  ConsumerState<JobsPage> createState() => _JobsPageState();
}

class _JobsPageState extends ConsumerState<JobsPage> with WidgetsBindingObserver, Polling<JobsPage> {
  List<StaffOrder>? jobs;
  Object? error;

  @override
  void initState() {
    super.initState();
    startPolling();
  }

  @override
  void dispose() {
    stopPolling();
    super.dispose();
  }

  @override
  Future<void> load() async {
    try {
      final session = ref.read(staffProvider).value;
      final myId = session?.me?.id;
      final list = await ref.read(staffApiProvider).orders(await staffTokenNow(ref));
      if (!mounted) return;
      setState(() {
        jobs = list.where((o) => o.isDelivery && o.delivery!.driverId == myId && ['assigned', 'out'].contains(o.delivery!.state)).toList();
        error = null;
      });
    } catch (e) {
      if (endsSession(e)) {
        await ref.read(staffProvider.notifier).expired();
        return;
      }
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = jobs;
    return Scaffold(
      appBar: AppBar(title: const Text('My deliveries')),
      body: list == null
          ? (error != null ? ErrorPanel(error: error!, onRetry: refreshNow) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: refreshNow,
              child: list.isEmpty
                  ? ListView(children: const [
                      SizedBox(height: 120),
                      Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Nothing to deliver. Jobs the manager gives you appear here.', textAlign: TextAlign.center))),
                    ])
                  : ListView(padding: const EdgeInsets.all(12), children: [
                      if (error != null) Text('Not updating: ${messageOf(error!)}', style: const TextStyle(color: Brand.danger)),
                      for (final o in list) JobCard(order: o, onChanged: refreshNow),
                    ]),
            ),
    );
  }
}

class JobCard extends ConsumerStatefulWidget {
  const JobCard({super.key, required this.order, required this.onChanged});
  final StaffOrder order;
  final Future<void> Function() onChanged;
  @override
  ConsumerState<JobCard> createState() => _JobCardState();
}

class _JobCardState extends ConsumerState<JobCard> {
  bool busy = false;

  Future<void> run(Future<void> Function() f, String done) async {
    setState(() => busy = true);
    final ok = await staffDo(context, ref, f, done: done);
    if (mounted) setState(() => busy = false);
    if (ok) await widget.onChanged();
  }

  Future<void> delivered() async {
    final o = widget.order;
    final due = o.delivery!.cashDueMinor;
    if (due > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Collect ${money(due)} in cash'),
          content: const Text('Only tap Collected once you have the cash in your hand.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not yet')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('Collected ${money(due)}')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await run(() => ref.read(staffApiProvider).delivered(staffToken(ref), o.id, cashCollected: due > 0), 'Delivered.');
  }

  Future<void> failed() async {
    final why = await askReason(context, title: 'Could not deliver?', hint: 'What happened (no answer, wrong address…)', action: 'Tell the café');
    if (why == null) return;
    await run(() => ref.read(staffApiProvider).failed(staffToken(ref), widget.order.id, why), 'The café has been told.');
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final d = o.delivery!;
    final out = d.state == 'out';
    final readyToGo = o.status == 'ready' || o.status == 'served';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('#${o.id} · ${o.name ?? o.label}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
            Text(out ? 'ON THE WAY' : (readyToGo ? 'READY' : 'BEING MADE'),
                style: TextStyle(fontWeight: FontWeight.w800, color: out ? Brand.success : (readyToGo ? Brand.crema : Colors.black54))),
          ]),
          const SizedBox(height: 8),
          Text(d.address ?? d.postcode ?? '', style: const TextStyle(fontSize: 16)),
          if (d.instructions != null) Text(d.instructions!, style: const TextStyle(fontStyle: FontStyle.italic)),
          const SizedBox(height: 6),
          Text(
            d.cashDueMinor > 0 ? 'COLLECT CASH: ${money(d.cashDueMinor)}' : 'Paid already: nothing to collect',
            style: TextStyle(fontWeight: FontWeight.w800, color: d.cashDueMinor > 0 ? Brand.danger : Brand.success),
          ),
          const SizedBox(height: 4),
          Text(o.lines.where((l) => !l.modifier).map((l) => '${l.qty}× ${l.name}').join(', ')),
          const SizedBox(height: 12),
          Row(children: [
            if (o.phone != null)
              Expanded(child: OutlinedButton.icon(onPressed: () => callNumber(context, o.phone!), icon: const Icon(Icons.call_rounded), label: const Text('Call'))),
            if (o.phone != null) const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => openDirections(context, lat: d.lat, lng: d.lng, address: d.address ?? d.postcode ?? ''),
                icon: const Icon(Icons.directions_rounded),
                label: const Text('Directions'),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          if (!out)
            BusyButton(
              busy: busy,
              icon: Icons.inventory_2_outlined,
              // A till may hand food over without marking it ready, so the
              // driver is never held up by a step the kitchen skipped.
              label: 'Picked up: on my way',
              onPressed: () => run(() => ref.read(staffApiProvider).pickup(staffToken(ref), o.id), 'On your way. The customer can see it.'),
            )
          else ...[
            BusyButton(busy: busy, icon: Icons.check_circle_rounded, label: 'Delivered', onPressed: delivered),
            TextButton(onPressed: busy ? null : failed, child: const Text('Could not deliver', style: TextStyle(color: Brand.danger))),
          ],
        ]),
      ),
    );
  }
}
