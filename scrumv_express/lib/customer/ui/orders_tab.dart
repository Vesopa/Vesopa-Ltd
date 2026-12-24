import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../state/customer_state.dart';
import '../state/extras.dart';
import 'parts.dart';
import 'track_page.dart';

/// One order in the list, from the account or from this phone.
class OrderSummary {
  const OrderSummary({required this.publicId, required this.number, required this.status, required this.totalMinor, this.placedAt, this.label});
  final String publicId;
  final int number;
  final String status;
  final int totalMinor;
  final DateTime? placedAt;
  final String? label;
  bool get active => ['placed', 'awaiting_payment', 'accepted', 'ready'].contains(status);
}

/// The account's orders when signed in, else the ones placed on this phone.
final myOrdersProvider = FutureProvider.autoDispose<List<OrderSummary>>((ref) async {
  final acct = await ref.watch(accountProvider.future);
  final api = ref.read(customerApiProvider);
  if (acct.signedIn) {
    final list = await api.orders(acct.token!);
    return [
      for (final o in list)
        OrderSummary(publicId: o.publicId, number: o.number, status: o.status, totalMinor: o.totalMinor, placedAt: o.placedAt, label: o.label),
    ];
  }
  final ids = await ContactMemory.recentOrders();
  final out = <OrderSummary>[];
  for (final id in ids.take(10)) {
    try {
      final o = await api.track(id);
      final status = o.delivery != null && o.delivery!.state == 'delivered' ? 'served' : o.status;
      out.add(OrderSummary(publicId: id, number: o.number, status: status, totalMinor: o.totalMinor, placedAt: o.placedAt));
    } catch (_) {}
  }
  return out;
});

String statusWords(String s) => switch (s) {
  'placed' => 'Sent to the café',
  'awaiting_payment' => 'Waiting for payment',
  'accepted' => 'Being made',
  'ready' => 'Ready',
  'served' => 'Done',
  'rejected' => 'Not accepted',
  'cancelled' => 'Cancelled',
  _ => s,
};

class OrdersTab extends ConsumerWidget {
  const OrdersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(myOrdersProvider);
    // A status alert means something moved: read the list again.
    ref.listen(orderWatchProvider, (_, a) {
      if (a != null) ref.invalidate(myOrdersProvider);
    });
    return Scaffold(
      appBar: AppBar(title: const Text('YOUR ORDERS')),
      body: orders.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(myOrdersProvider)),
        data: (list) => RefreshIndicator(
          color: Brand.red,
          onRefresh: () async => ref.invalidate(myOrdersProvider),
          child: list.isEmpty
              ? ListView(
                  children: [
                    SizedBox(
                      height: 480,
                      child: EmptyState(
                        icon: Icons.receipt_long_rounded,
                        title: 'No orders yet',
                        text: 'When you order, you can follow it here: accepted, being made, ready or on its way.',
                        action: 'Order food',
                        onAction: () => ref.read(customerTabProvider.notifier).go(1),
                      ),
                    ),
                  ],
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                  children: [
                    if (list.any((o) => o.active)) ...[
                      const SectionHeading('In progress'),
                      for (final o in list.where((o) => o.active)) _OrderTile(order: o, active: true),
                    ],
                    if (list.any((o) => !o.active)) ...[const SectionHeading('Earlier'), for (final o in list.where((o) => !o.active)) _OrderTile(order: o)],
                  ],
                ),
        ),
      ),
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.order, this.active = false});
  final OrderSummary order;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final fg = active ? Brand.white : Brand.black;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Pressable(
        label: 'Order ${order.number}, ${statusWords(order.status)}, ${money(order.totalMinor)}',
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrackPage(publicId: order.publicId))),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: active ? Brand.red : Brand.white, borderRadius: BorderRadius.circular(Brand.radius), boxShadow: Brand.shadow),
          child: ExcludeSemantics(
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: active ? Brand.white : Brand.soft, shape: BoxShape.circle),
                  child: Icon(active ? Icons.soup_kitchen_rounded : Icons.receipt_long_rounded, color: Brand.red),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Order ${order.number} · ${money(order.totalMinor)}',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: fg),
                      ),
                      Text(
                        statusWords(order.status),
                        style: TextStyle(color: active ? Brand.white : Brand.grey, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: fg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
