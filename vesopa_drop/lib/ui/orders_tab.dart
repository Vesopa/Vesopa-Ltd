import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/local.dart';
import '../data/models.dart';
import 'order_page.dart';

/// The orders placed from this phone, newest first; each opens its live page.
class OrdersTab extends ConsumerWidget {
  const OrdersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(myOrdersProvider).value ?? const [];
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 120),
        children: [
          Semantics(header: true, child: Text('Orders', style: Drop.display(30))),
          const SizedBox(height: 6),
          const Text('Orders placed on this phone.', style: TextStyle(color: Drop.soft)),
          const SizedBox(height: 18),
          if (orders.isEmpty)
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: Drop.card,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Drop.line),
              ),
              child: Column(
                children: [
                  Image.asset('assets/brand/scooter.png', height: 90, excludeFromSemantics: true),
                  const SizedBox(height: 10),
                  Text('No orders yet', style: Drop.display(20)),
                  const SizedBox(height: 4),
                  const Text(
                    'Your orders and their live progress will show here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Drop.soft),
                  ),
                ],
              ),
            )
          else
            for (final o in orders)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: Drop.card,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OrderPage(publicId: o.publicId))),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: Drop.line),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: const Color(0x1FA5C715), borderRadius: BorderRadius.circular(14)),
                            child: Icon(o.delivery ? Icons.delivery_dining_rounded : Icons.shopping_bag_outlined, color: Drop.lime),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(o.restaurant, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                                const SizedBox(height: 2),
                                Text(
                                  '${o.delivery ? 'Delivery' : 'Collection'} · ${o.when} · ${money(o.totalPence)}',
                                  style: const TextStyle(color: Drop.soft, fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, color: Drop.soft),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
