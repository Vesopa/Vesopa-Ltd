import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../state/basket.dart';
import '../state/customer_state.dart';
import 'checkout_page.dart';
import 'item_sheet.dart';

enum Fulfilment { delivery, collection }

final fulfilmentProvider = NotifierProvider<FulfilmentNotifier, Fulfilment>(FulfilmentNotifier.new);

class FulfilmentNotifier extends Notifier<Fulfilment> {
  @override
  Fulfilment build() => Fulfilment.delivery;
  void set(Fulfilment f) => state = f;
}

class BasketPage extends ConsumerWidget {
  const BasketPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(basketProvider);
    final subtotal = ref.watch(basketTotalProvider);
    final menu = ref.watch(menuProvider).value;
    final delivery = ref.watch(deliveryInfoProvider);
    final info = delivery.value;
    final deliveryOk = info != null && info.available;
    final collectionOk = menu != null && menu.venue.collectionOpen && menu.venue.orderingOpen && menu.venue.isOpen;
    var mode = ref.watch(fulfilmentProvider);
    if (mode == Fulfilment.delivery && !deliveryOk && collectionOk) mode = Fulfilment.collection;
    if (mode == Fulfilment.collection && !collectionOk && deliveryOk) mode = Fulfilment.delivery;
    final fee = mode == Fulfilment.delivery && info != null ? info.feeFor(subtotal) : 0;
    final belowMin = mode == Fulfilment.delivery && info != null && subtotal < info.minOrderMinor;
    final canGo = lines.isNotEmpty && ((mode == Fulfilment.delivery && deliveryOk && !belowMin) || (mode == Fulfilment.collection && collectionOk));

    return Scaffold(
      appBar: AppBar(title: const Text('Your basket')),
      body: lines.isEmpty
          ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Your basket is empty.')))
          : ListView(padding: const EdgeInsets.all(16), children: [
              SegmentedButton<Fulfilment>(
                segments: [
                  ButtonSegment(value: Fulfilment.delivery, icon: const Icon(Icons.delivery_dining_rounded), label: const Text('Delivery'), enabled: deliveryOk),
                  ButtonSegment(value: Fulfilment.collection, icon: const Icon(Icons.storefront_rounded), label: const Text('Collection'), enabled: collectionOk),
                ],
                selected: {mode},
                onSelectionChanged: (s) => ref.read(fulfilmentProvider.notifier).set(s.first),
              ),
              const SizedBox(height: 8),
              if (!deliveryOk && delivery.hasValue)
                Text(info?.reason ?? 'Delivery is not available just now.', style: const TextStyle(color: Colors.black54)),
              if (!collectionOk && !deliveryOk)
                const Padding(padding: EdgeInsets.only(top: 8), child: Text('The café is not taking online orders just now.', style: TextStyle(color: Brand.danger))),
              const SizedBox(height: 12),
              for (var i = 0; i < lines.length; i++) _Line(index: i, line: lines[i]),
              const Divider(height: 32),
              _Row('Subtotal', money(subtotal)),
              if (mode == Fulfilment.delivery && info != null) ...[
                _Row('Delivery', fee == 0 ? 'Free' : money(fee)),
                if (fee > 0 && info.freeOverMinor != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('Free delivery when your order is ${money(info.freeOverMinor!)} or more.', style: const TextStyle(color: Colors.black54)),
                  ),
              ],
              _Row('Estimated total', money(subtotal + fee), bold: true),
              const Text('Offers are taken off and the total confirmed by the café when you order.', style: TextStyle(color: Colors.black54, fontSize: 13)),
              if (belowMin)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('The minimum order for delivery is ${money(info.minOrderMinor)}. Add ${money(info.minOrderMinor - subtotal)} more.',
                      style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600)),
                ),
            ]),
      bottomNavigationBar: lines.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton(
                  onPressed: canGo
                      ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CheckoutPage(fulfilment: mode)))
                      : null,
                  child: Text(mode == Fulfilment.delivery ? 'Go to checkout' : 'Order for collection'),
                ),
              ),
            ),
    );
  }
}

class _Line extends ConsumerWidget {
  const _Line({required this.index, required this.line});
  final int index;
  final BasketLine line;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(line.item.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              if (line.addOns.isNotEmpty) Text(line.addOns.map((a) => a.name).join(', '), style: const TextStyle(color: Colors.black54)),
              if (line.note != null) Text('“${line.note}”', style: const TextStyle(color: Colors.black54, fontStyle: FontStyle.italic)),
              Text(money(line.totalMinor)),
            ]),
          ),
          QtyStepper(value: line.qty, onChanged: (v) => ref.read(basketProvider.notifier).setQty(index, v)),
        ]),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.bold = false});
  final String label;
  final String value;
  final bool bold;
  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: bold ? 18 : 16, fontWeight: bold ? FontWeight.w800 : FontWeight.w500);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [Expanded(child: Text(label, style: style)), Text(value, style: style)]),
    );
  }
}
