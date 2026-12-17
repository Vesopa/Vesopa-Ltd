import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/staff_models.dart';
import '../state/staff_state.dart';
import 'common.dart';

/// Every live order at the venue (QR tables, collection and delivery), the
/// same list the tills show. Accepting here is the till's own accept.
class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key});
  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> with WidgetsBindingObserver, Polling<OrdersPage> {
  List<StaffOrder>? orders;
  Object? error;
  bool history = false;
  Set<int> seenNew = {};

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
    // Live or Today, as it was when this read was sent: a switch while it was
    // out must not have the old list land under the new heading.
    final asked = history;
    try {
      final list = await ref.read(staffApiProvider).orders(await staffTokenNow(ref), history: asked);
      if (!mounted || asked != history) return;
      // A new order arriving while the page is open: a buzz for the counter.
      final fresh = list.where((o) => o.status == 'placed').map((o) => o.id).toSet();
      if (orders != null && !history && fresh.difference(seenNew).isNotEmpty) {
        HapticFeedback.heavyImpact();
        SystemSound.play(SystemSoundType.alert);
      }
      seenNew = fresh;
      setState(() {
        orders = list;
        error = null;
      });
    } catch (e) {
      if (endsSession(e)) {
        await ref.read(staffProvider.notifier).expired();
        return;
      }
      if (mounted && asked == history) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = orders;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Orders'),
        actions: [
          SegmentedButton<bool>(
            showSelectedIcon: false,
            style: onDarkSegments,
            segments: const [ButtonSegment(value: false, label: Text('Live')), ButtonSegment(value: true, label: Text('Today'))],
            selected: {history},
            onSelectionChanged: (s) {
              setState(() {
                history = s.first;
                orders = null;
              });
              refreshNow();
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: list == null
          ? (error != null ? ErrorPanel(error: error!, onRetry: refreshNow) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: refreshNow,
              child: list.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 120),
                      Center(child: Text(history ? 'No orders in the last day.' : 'No orders waiting. New ones appear here by themselves.')),
                    ])
                  : ListView(padding: const EdgeInsets.all(12), children: [
                      if (error != null)
                        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Not updating: ${messageOf(error!)}', style: const TextStyle(color: Brand.danger))),
                      for (final o in _sorted(list)) OrderCard(order: o, onTap: () => _open(o)),
                    ]),
            ),
    );
  }

  List<StaffOrder> _sorted(List<StaffOrder> list) {
    const rank = {'placed': 0, 'accepted': 1, 'ready': 2, 'served': 3};
    final copy = [...list];
    copy.sort((a, b) {
      final r = (rank[a.status] ?? 9).compareTo(rank[b.status] ?? 9);
      return r != 0 ? r : (a.placedAt ?? DateTime(0)).compareTo(b.placedAt ?? DateTime(0));
    });
    return history ? copy.reversed.toList() : copy;
  }

  Future<void> _open(StaffOrder o) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => OrderSheet(order: o, manage: true),
    );
    refreshNow();
  }
}

String statusWord(StaffOrder o) {
  final d = o.delivery;
  if (d != null && (o.status == 'ready' || o.status == 'served' || o.status == 'accepted')) {
    switch (d.state) {
      case 'assigned':
        return o.status == 'accepted' ? 'Making · ${d.driverName ?? 'driver'} to take' : 'Ready · ${d.driverName ?? 'driver'} to take';
      case 'out':
        return 'Out with ${d.driverName ?? 'driver'}';
      case 'delivered':
        return 'Delivered';
      case 'failed':
        return 'Delivery problem';
    }
  }
  return switch (o.status) {
    'awaiting_payment' => 'Waiting for card payment',
    'placed' => 'NEW',
    'accepted' => 'Making',
    'ready' => o.isDelivery ? 'Ready · needs a driver' : 'Ready',
    'served' => 'Done',
    'rejected' => 'Rejected',
    'cancelled' => 'Cancelled',
    _ => o.status,
  };
}

class OrderCard extends StatelessWidget {
  const OrderCard({super.key, required this.order, required this.onTap});
  final StaffOrder order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final o = order;
    final isNew = o.status == 'placed';
    final problem = o.delivery?.state == 'failed';
    return Card(
      color: isNew ? Brand.red : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: problem ? const BorderSide(color: Brand.danger, width: 2) : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: isNew ? Brand.cream : null),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(
                  o.isDelivery ? Icons.delivery_dining_rounded : (o.kind == 'table' ? Icons.table_restaurant_rounded : Icons.shopping_bag_outlined),
                  color: isNew ? Brand.white : Brand.red,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text('#${o.id} · ${o.label}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                Text(money(o.totalMinor), style: const TextStyle(fontWeight: FontWeight.w800)),
              ]),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: Text(statusWord(o),
                      style: TextStyle(fontWeight: FontWeight.w700, color: problem ? Brand.danger : (isNew ? Brand.white : Brand.red))),
                ),
                Text(ago(o.placedAt), style: const TextStyle(fontSize: 12)),
              ]),
              const SizedBox(height: 4),
              Text(
                o.lines.where((l) => !l.modifier).map((l) => '${l.qty}× ${l.name}').join(', '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (o.isDelivery)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    [o.delivery!.postcode, o.delivery!.miles, if (o.delivery!.cashDueMinor > 0) 'Cash ${money(o.delivery!.cashDueMinor)}' else if (o.paidOnline) 'Paid']
                        .whereType<String>()
                        .where((s) => s.isNotEmpty)
                        .join(' · '),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One order in full, with what can be done to it now.
class OrderSheet extends ConsumerStatefulWidget {
  const OrderSheet({super.key, required this.order, required this.manage});
  final StaffOrder order;
  final bool manage;
  @override
  ConsumerState<OrderSheet> createState() => _OrderSheetState();
}

class _OrderSheetState extends ConsumerState<OrderSheet> {
  bool busy = false;

  Future<void> act(Future<void> Function() f, String done) async {
    setState(() => busy = true);
    final ok = await staffDo(context, ref, f, done: done);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.pop(context);
  }

  Future<void> reject() async {
    final o = widget.order;
    final api = ref.read(staffApiProvider);
    if (o.paidOnline) {
      final why = await askReason(context, title: 'Cancel and refund?', hint: 'Why, for the customer', action: 'Refund ${money(o.paidMinor)}');
      if (why == null) return;
      await act(() => api.refund(staffToken(ref), o.id, why), 'Refunded and cancelled.');
    } else {
      final why = await askReason(context, title: 'Reject this order?', hint: 'Why, for the customer (optional)', action: 'Reject', required: false);
      if (why == null) return;
      await act(() => api.move(staffToken(ref), o.id, 'rejected', note: why.isEmpty ? null : why), 'Order rejected.');
    }
  }

  Future<void> assign() async {
    final o = widget.order;
    final api = ref.read(staffApiProvider);
    List<Driver> drivers;
    try {
      drivers = await api.drivers(staffToken(ref));
    } catch (e) {
      if (mounted) showMessage(context, messageOf(e), error: true);
      return;
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<(int?,)>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Who is taking it?', style: TextStyle(fontWeight: FontWeight.w800))),
          if (drivers.isEmpty)
            const ListTile(title: Text('Nobody here can take deliveries yet. Give a staff member the Driver role in the back office (Users).')),
          for (final d in drivers)
            ListTile(
              leading: Icon(d.id == o.delivery?.driverId ? Icons.check_circle_rounded : Icons.person_outline_rounded),
              title: Text(d.name),
              subtitle: Text([if (d.role != null) d.role!, d.active == 0 ? 'free' : '${d.active} on now'].join(' · ')),
              onTap: () => Navigator.pop(c, (d.id,)),
            ),
          if (o.delivery?.driverId != null)
            ListTile(leading: const Icon(Icons.person_off_outlined), title: const Text('Take it off them'), onTap: () => Navigator.pop(c, (null,))),
        ]),
      ),
    );
    if (picked == null) return;
    await act(() => api.assign(staffToken(ref), o.id, picked.$1), picked.$1 == null ? 'Driver taken off.' : 'Driver told.');
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final d = o.delivery;
    final api = ref.read(staffApiProvider);
    final token = staffToken(ref);
    final title = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800);
    final canAssign = d != null && (o.status == 'accepted' || o.status == 'ready' || o.status == 'served') && (d.state == 'waiting' || d.state == 'assigned' || d.state == 'failed');
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.all(20), children: [
        Text('#${o.id} · ${o.label}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        Text('${statusWord(o)} · ${ago(o.placedAt)}${o.onTillBill ? ' · on a till bill' : ''}'),
        const SizedBox(height: 12),
        if (o.name != null || o.phone != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_outline_rounded),
            title: Text(o.name ?? 'Customer'),
            subtitle: o.phone == null ? null : Text(o.phone!),
            trailing: o.phone == null ? null : IconButton(tooltip: 'Call', icon: const Icon(Icons.call_rounded), onPressed: () => callNumber(context, o.phone!)),
          ),
        if (d != null) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.place_outlined),
            title: Text(d.address ?? d.postcode ?? ''),
            subtitle: Text([d.miles, if (d.instructions != null) d.instructions!].where((s) => s.isNotEmpty).join(' · ')),
            trailing: IconButton(
              tooltip: 'Directions',
              icon: const Icon(Icons.directions_rounded),
              onPressed: () => openDirections(context, lat: d.lat, lng: d.lng, address: d.address ?? d.postcode ?? ''),
            ),
          ),
          Text(d.cashDueMinor > 0 ? 'Cash on delivery: ${money(d.cashDueMinor)}${d.cashCollected ? ' (collected)' : ''}' : (o.paidOnline ? 'Paid online by card' : 'Paying by card online'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          if (d.state == 'failed' && d.note != null) Text('Driver said: ${d.note}', style: const TextStyle(color: Brand.danger)),
          const SizedBox(height: 8),
        ],
        if (o.note != null) Text(o.note!, style: const TextStyle(fontStyle: FontStyle.italic)),
        const Divider(height: 24),
        Text('Items', style: title),
        for (final l in o.lines)
          Padding(
            padding: EdgeInsets.only(left: l.modifier ? 20 : 0, top: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${l.modifier ? '+ ' : '${l.qty} × '}${l.name}', style: TextStyle(fontWeight: l.modifier ? FontWeight.w400 : FontWeight.w600)),
                  if (l.note != null) Text(l.note!, style: const TextStyle(fontStyle: FontStyle.italic)),
                  if (l.allergens.isNotEmpty) Text('Contains: ${l.allergens.join(', ')}', style: const TextStyle(fontSize: 12, color: Brand.danger)),
                ]),
              ),
              Text(money(l.unitMinor * l.qty)),
            ]),
          ),
        const Divider(height: 24),
        Row(children: [Expanded(child: Text('Total', style: title)), Text(money(o.totalMinor), style: title)]),
        const SizedBox(height: 20),
        if (widget.manage) ...[
          if (o.status == 'placed') ...[
            BusyButton(busy: busy, icon: Icons.check_rounded, label: 'Accept', onPressed: () => act(() => api.move(token, o.id, 'accepted'), 'Accepted. The till rings it up and the kitchen gets the ticket.')),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: busy ? null : reject, child: Text(o.paidOnline ? 'Cancel and refund' : 'Reject')),
          ],
          if (o.status == 'accepted') ...[
            BusyButton(busy: busy, icon: Icons.room_service_outlined, label: 'Mark ready', onPressed: () => act(() => api.move(token, o.id, 'ready'), 'Marked ready.')),
            const SizedBox(height: 8),
          ],
          // A collection order is finished when it is handed over; a delivery
          // is finished by its driver.
          if (!o.isDelivery && (o.status == 'accepted' || o.status == 'ready')) ...[
            OutlinedButton.icon(
              onPressed: busy ? null : () => act(() => api.move(token, o.id, 'served'), 'Collected. Order finished.'),
              icon: const Icon(Icons.done_all_rounded),
              label: const Text('Collected'),
            ),
            const SizedBox(height: 8),
          ],
          if (canAssign) ...[
            OutlinedButton.icon(
              onPressed: busy ? null : assign,
              icon: const Icon(Icons.delivery_dining_rounded),
              label: Text(d.driverName == null ? 'Assign a driver' : 'Change driver (${d.driverName})'),
            ),
            const SizedBox(height: 8),
          ],
          if (o.status == 'accepted' && o.paidOnline)
            TextButton(onPressed: busy ? null : reject, child: const Text('Cancel and refund', style: TextStyle(color: Brand.danger))),
        ],
        if (!o.onTillBill && (o.status == 'accepted' || o.status == 'ready'))
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Not on a till bill yet: ring it up on a till (it shows there with a Ring up button) so it goes to the kitchen and the takings.', style: TextStyle(fontSize: 12)),
          ),
      ]),
    );
  }
}
