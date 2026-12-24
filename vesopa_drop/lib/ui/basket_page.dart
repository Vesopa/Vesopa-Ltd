import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/basket.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import 'checkout_page.dart';
import 'parts.dart';

/// The basket: one restaurant's order, each line with its extras and note,
/// change how many or take it out, delivery or collection, and the subtotal.
class BasketPage extends ConsumerWidget {
  const BasketPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = ref.watch(basketProvider);
    final mode = ref.watch(orderModeProvider);
    final restaurant = (ref.watch(restaurantsProvider).value ?? const <Restaurant>[]).where((r) => r.slug == b.slug).firstOrNull;
    final pad = MediaQuery.paddingOf(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Drop.paper,
        appBar: AppBar(
          backgroundColor: Drop.paper,
          surfaceTintColor: Colors.transparent,
          foregroundColor: Drop.ink,
          leading: IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
          title: Text('Your basket', style: Drop.display(20, color: Drop.ink)),
          actions: [
            if (!b.isEmpty)
              TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      backgroundColor: Drop.paper,
                      title: const Text(
                        'Empty your basket?',
                        style: TextStyle(color: Drop.ink, fontWeight: FontWeight.w700),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('Keep it', style: TextStyle(color: Drop.ink)),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          style: FilledButton.styleFrom(backgroundColor: Drop.ink, foregroundColor: Drop.lime),
                          child: const Text('Empty it'),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) ref.read(basketProvider.notifier).clear();
                },
                child: const Text(
                  'Empty',
                  style: TextStyle(color: Color(0xFF9B1C0C), fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
        body: b.isEmpty
            ? _Empty(onBrowse: () => Navigator.pop(context))
            : DefaultTextStyle.merge(
                style: const TextStyle(color: Drop.ink),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, pad.bottom + 120),
                  children: [
                    Text(
                      b.restaurant ?? '',
                      style: const TextStyle(fontSize: 14, color: Color(0xFF5E5E57), fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    _Mode(
                      mode: mode,
                      restaurant: restaurant,
                      delivers: b.slug == null ? null : ref.watch(deliversProvider(b.slug!)),
                      deliveryMinutes: b.slug == null ? null : ref.watch(deliveryMinutesProvider(b.slug!)),
                      onChanged: (m) => ref.read(orderModeProvider.notifier).set(m),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE7E7E1)),
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < b.lines.length; i++) ...[
                            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16, color: Color(0xFFEDEDE8)),
                            _Line(line: b.lines[i], onQty: (q) => ref.read(basketProvider.notifier).setQty(i, q)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.add_rounded, color: Drop.limeInk),
                        label: const Text(
                          'Add more',
                          style: TextStyle(color: Drop.limeInk, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE7E7E1)),
                      ),
                      child: Column(
                        children: [
                          _Sum('Subtotal', money(b.subtotalPence), bold: true),
                          const SizedBox(height: 8),
                          Text(
                            mode == OrderMode.delivery
                                ? 'Any delivery fee is set by the restaurant and shown at checkout, before you pay.'
                                : 'Collection: no delivery fee.',
                            style: const TextStyle(fontSize: 13, color: Color(0xFF5E5E57), height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        bottomNavigationBar: b.isEmpty
            ? null
            : Container(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + pad.bottom),
                decoration: const BoxDecoration(
                  color: Drop.paper,
                  border: Border(top: BorderSide(color: Color(0xFFE7E7E1))),
                ),
                child: FilledButton(
                  key: const Key('checkout'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CheckoutPage())),
                  style: FilledButton.styleFrom(
                    backgroundColor: Drop.lime,
                    foregroundColor: Drop.ink,
                    minimumSize: const Size(double.infinity, 56),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                  child: Text(
                    'Go to checkout · ${money(b.subtotalPence)}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
      ),
    );
  }
}

class _Mode extends StatelessWidget {
  const _Mode({required this.mode, required this.restaurant, required this.onChanged, this.delivers, this.deliveryMinutes});

  final OrderMode mode;
  final Restaurant? restaurant;
  final ValueChanged<OrderMode> onChanged;
  final bool? delivers;
  final int? deliveryMinutes;

  @override
  Widget build(BuildContext context) {
    Widget tab(OrderMode m, String label, int? minutes) {
      final on = mode == m;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              onChanged(m);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(vertical: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? Drop.ink : Colors.transparent, borderRadius: BorderRadius.circular(12)),
              child: Text(
                minutes == null ? label : '$label · $minutes min',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: on ? Drop.lime : const Color(0xFF3A3A36)),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0xFFEDEDE8), borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          tab(OrderMode.delivery, delivers == false ? 'No delivery now' : 'Delivery', deliveryMinutes),
          tab(OrderMode.collection, 'Collection', restaurant?.collectionMinutes),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.line, required this.onQty});

  final BasketLine line;
  final ValueChanged<int> onQty;

  @override
  Widget build(BuildContext context) {
    final l = line;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Picture(asset: l.dish.photoAsset, url: l.dish.imageUrl, label: l.dish.name, dark: false),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.dish.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                if (l.options.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(l.optionsText, style: const TextStyle(fontSize: 12.5, color: Color(0xFF5E5E57), height: 1.35)),
                ],
                if (l.note != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Note: ${l.note}',
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF5E5E57), fontStyle: FontStyle.italic),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    QtyStepper(value: l.qty, label: l.dish.name, onChanged: onQty),
                    Text(money(l.totalPence), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Sum extends StatelessWidget {
  const _Sum(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final s = TextStyle(fontSize: bold ? 17 : 14, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: Drop.ink);
    return Row(
      children: [
        Expanded(child: Text(label, style: s)),
        Text(value, style: s),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onBrowse});

  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.shopping_bag_outlined, size: 56, color: Drop.limeInk),
          const SizedBox(height: 14),
          Text('Your basket is empty', style: Drop.display(22, color: Drop.ink)),
          const SizedBox(height: 6),
          const Text('Add something tasty from a restaurant.', style: TextStyle(color: Color(0xFF5E5E57))),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: onBrowse,
            style: FilledButton.styleFrom(backgroundColor: Drop.ink, foregroundColor: Drop.lime, minimumSize: const Size(0, 48)),
            child: const Text('Browse restaurants'),
          ),
        ],
      ),
    ),
  );
}
