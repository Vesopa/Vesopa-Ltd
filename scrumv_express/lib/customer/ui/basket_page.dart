import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../state/basket.dart';
import '../state/customer_state.dart';
import '../state/extras.dart';
import 'checkout_page.dart';
import 'group_page.dart';
import 'item_sheet.dart';
import 'parts.dart';

enum Fulfilment { delivery, collection }

final fulfilmentProvider = NotifierProvider<FulfilmentNotifier, Fulfilment>(FulfilmentNotifier.new);

class FulfilmentNotifier extends Notifier<Fulfilment> {
  @override
  Fulfilment build() => Fulfilment.delivery;
  void set(Fulfilment f) => state = f;
}

/// The basket; or, with [group], the whole group's basket for its host.
class BasketPage extends ConsumerWidget {
  const BasketPage({super.key, this.group = false});
  final bool group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(basketProvider);
    final g = ref.watch(groupProvider);
    final view = group ? g?.view : null;
    final int subtotal = view?.totalMinor ?? ref.watch(basketTotalProvider);
    final int count = view?.count ?? ref.watch(basketCountProvider);
    final menu = ref.watch(menuProvider).value;
    final delivery = ref.watch(deliveryInfoProvider);
    final info = delivery.value;
    final deliveryOk = info != null && info.available;
    final collectionOk = menu != null && menu.venue.collectionOpen && menu.venue.orderingOpen && menu.venue.isOpen;
    var mode = ref.watch(fulfilmentProvider);
    if (mode == Fulfilment.delivery && !deliveryOk && collectionOk) mode = Fulfilment.collection;
    if (mode == Fulfilment.collection && !collectionOk && deliveryOk) mode = Fulfilment.delivery;
    // The server's sums: the offer off the food, then the delivery charge and
    // the minimum worked out on what is left.
    final discount = menu?.venue.offer?.discountFor(subtotal) ?? 0;
    final basket = subtotal - discount;
    final fee = mode == Fulfilment.delivery && info != null ? info.feeFor(basket) : 0;
    final belowMin = mode == Fulfilment.delivery && info != null && basket < info.minOrderMinor;
    final inGroupNotHost = !group && g != null && !g.host;
    final canGo = count > 0 && !inGroupNotHost && ((mode == Fulfilment.delivery && deliveryOk && !belowMin) || (mode == Fulfilment.collection && collectionOk));
    final empty = group ? count == 0 : lines.isEmpty;

    return Scaffold(
      appBar: AppBar(title: Text(group ? 'GROUP BASKET' : 'YOUR BASKET')),
      body: empty
          ? EmptyState(
              icon: Icons.shopping_bag_outlined,
              title: 'Your basket is empty',
              text: 'Find something good on the menu: breakfasts, burgers, the carvery and more.',
              action: 'Browse the menu',
              onAction: () {
                Navigator.of(context).popUntil((r) => r.isFirst);
                ref.read(customerTabProvider.notifier).go(1);
              },
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                if (g != null && !group)
                  _GroupNote(
                    code: g.code,
                    host: g.host,
                    onOpen: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GroupPage())),
                  ),
                _Card(
                  children: [
                    Text('HOW DO YOU WANT IT?', style: displayStyle(16)),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<Fulfilment>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: Fulfilment.delivery,
                            icon: const Icon(Icons.delivery_dining_rounded),
                            label: const Text('Delivery'),
                            enabled: deliveryOk,
                          ),
                          ButtonSegment(
                            value: Fulfilment.collection,
                            icon: const Icon(Icons.storefront_rounded),
                            label: const Text('Collection'),
                            enabled: collectionOk,
                          ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (s) => ref.read(fulfilmentProvider.notifier).set(s.first),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (mode == Fulfilment.delivery && info != null && deliveryOk)
                      Text('About ${info.minutes} min · delivered by the café\'s own drivers', style: const TextStyle(color: Brand.grey))
                    else if (mode == Fulfilment.collection && menu != null)
                      Text('Ready in about ${menu.venue.collectionMinutes} min, or choose a time at checkout', style: const TextStyle(color: Brand.grey)),
                    if (!deliveryOk && delivery.hasValue)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(info?.reason ?? 'Delivery is not available just now.', style: const TextStyle(color: Brand.grey)),
                      ),
                    if (!collectionOk && !deliveryOk)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'The café is not taking online orders just now.',
                          style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                if (view != null)
                  _Card(
                    children: [
                      for (final m in view.members.where((m) => m.lines.isNotEmpty)) ...[
                        Text(m.name.toUpperCase(), style: displayStyle(16, color: Brand.red)),
                        for (final l in m.lines)
                          Padding(
                            padding: EdgeInsets.only(top: 4, left: l.isModifier ? 16 : 0),
                            child: Row(
                              children: [
                                Expanded(child: Text(l.isModifier ? '+ ${l.name}' : '${l.qty} × ${l.name}')),
                                if (l.unitMinor > 0) Text(money(l.unitMinor * l.qty)),
                              ],
                            ),
                          ),
                        const SizedBox(height: 12),
                      ],
                    ],
                  )
                else
                  _Card(
                    children: [
                      for (var i = 0; i < lines.length; i++) ...[if (i > 0) const Divider(height: 24), _Line(index: i, line: lines[i])],
                    ],
                  ),
                const SizedBox(height: 14),
                _Card(
                  children: [
                    _Row('Subtotal', money(subtotal)),
                    if (discount > 0) _Row(menu?.venue.offer?.label ?? '${menu?.venue.offer?.percent}% off', '-${money(discount)}'),
                    if (mode == Fulfilment.delivery && info != null) ...[
                      _Row('Delivery', fee == 0 ? 'Free' : money(fee)),
                      if (fee > 0 && info.freeOverMinor != null) _FreeDelivery(subtotal: basket, freeOver: info.freeOverMinor!),
                    ],
                    const Divider(height: 22),
                    _Row('Estimated total', money(basket + fee), bold: true),
                    const SizedBox(height: 4),
                    const Text('Offers are taken off and the total confirmed by the café when you order.', style: TextStyle(color: Brand.grey, fontSize: 12.5)),
                    if (belowMin)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          'The minimum order for delivery is ${money(info.minOrderMinor)}. Add ${money(info.minOrderMinor - basket)} more.',
                          style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                ),
              ],
            ),
      bottomNavigationBar: empty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: inGroupNotHost
                    ? OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GroupPage())),
                        icon: const Icon(Icons.groups_rounded),
                        label: const Text('In the group: the host checks out'),
                      )
                    : FilledButton(
                        onPressed: canGo
                            ? () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => CheckoutPage(fulfilment: mode, group: group || (g?.host ?? false)),
                                ),
                              )
                            : null,
                        child: Text(mode == Fulfilment.delivery ? 'Go to checkout' : 'Order for collection'),
                      ),
              ),
            ),
    );
  }
}

class _GroupNote extends StatelessWidget {
  const _GroupNote({required this.code, required this.host, required this.onOpen});
  final String code;
  final bool host;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Material(
      color: Brand.red,
      borderRadius: BorderRadius.circular(Brand.radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(Brand.radius),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Icon(Icons.groups_rounded, color: Brand.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  host ? 'Group $code: checking out sends everyone\'s food.' : 'Group $code: this basket is your part of it.',
                  style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w700),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Brand.white),
            ],
          ),
        ),
      ),
    ),
  );
}

/// How far from free delivery, as a bar that fills.
class _FreeDelivery extends StatelessWidget {
  const _FreeDelivery({required this.subtotal, required this.freeOver});
  final int subtotal;
  final int freeOver;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6, top: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Add ${money(freeOver - subtotal)} more for free delivery (free over ${money(freeOver)}).',
          style: const TextStyle(color: Brand.red, fontWeight: FontWeight.w700, fontSize: 13),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: (subtotal / freeOver).clamp(0, 1).toDouble()),
            duration: const Duration(milliseconds: 500),
            builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 7, backgroundColor: Brand.soft, color: Brand.red),
          ),
        ),
      ],
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Brand.white, borderRadius: BorderRadius.circular(Brand.radius), boxShadow: Brand.shadow),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );
}

class _Line extends ConsumerWidget {
  const _Line({required this.index, required this.line});
  final int index;
  final BasketLine line;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 60, height: 60, child: DishImage(item: line.item, radius: 14)),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(line.item.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
            if (line.addOns.isNotEmpty) Text(line.addOns.map((a) => a.name).join(', '), style: const TextStyle(color: Brand.grey, fontSize: 13)),
            if (line.note != null)
              Text(
                '“${line.note}”',
                style: const TextStyle(color: Brand.grey, fontStyle: FontStyle.italic, fontSize: 13),
              ),
            const SizedBox(height: 4),
            Text(money(line.totalMinor), style: displayStyle(16, color: Brand.red)),
          ],
        ),
      ),
      QtyStepper(value: line.qty, onChanged: (v) => ref.read(basketProvider.notifier).setQty(index, v)),
    ],
  );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.bold = false});
  final String label;
  final String value;
  final bool bold;
  @override
  Widget build(BuildContext context) {
    final style = bold ? displayStyle(21) : const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(child: Text(bold ? label.toUpperCase() : label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}
