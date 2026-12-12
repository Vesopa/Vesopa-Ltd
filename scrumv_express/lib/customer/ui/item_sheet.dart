import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../data/models.dart';
import '../state/basket.dart';

/// A dish: what is in it, its add-ons, how many, and a note for the kitchen.
class ItemSheet extends ConsumerStatefulWidget {
  const ItemSheet({super.key, required this.item, this.imageUrl});
  final MenuItem item;
  final String? imageUrl;

  @override
  ConsumerState<ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends ConsumerState<ItemSheet> {
  int qty = 1;
  final chosen = <int>{};
  final note = TextEditingController();
  String? problem;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  int get each =>
      widget.item.priceMinor +
      widget.item.addOns.expand((g) => g.options).where((o) => chosen.contains(o.plu)).fold(0, (a, o) => a + o.priceMinor);

  void toggle(AddOnGroup g, AddOnOption o) {
    setState(() {
      problem = null;
      if (chosen.contains(o.plu)) {
        chosen.remove(o.plu);
        return;
      }
      if (g.max == 1) {
        for (final other in g.options) {
          chosen.remove(other.plu);
        }
      } else if (g.max > 0 && g.options.where((x) => chosen.contains(x.plu)).length >= g.max) {
        problem = 'Choose up to ${g.max} for ${g.name}.';
        return;
      }
      chosen.add(o.plu);
    });
  }

  void add() {
    final p = addOnProblem(widget.item.addOns, chosen);
    if (p != null) {
      setState(() => problem = p);
      return;
    }
    final addOns = widget.item.addOns.expand((g) => g.options).where((o) => chosen.contains(o.plu)).toList();
    ref.read(basketProvider.notifier).add(BasketLine(
          item: widget.item,
          qty: qty,
          addOns: addOns,
          note: note.text.trim().isEmpty ? null : note.text.trim().substring(0, note.text.trim().length.clamp(0, 200)),
        ));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final text = Theme.of(context).textTheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(children: [
        Expanded(
          child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
            Center(
              child: Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 12), decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(2))),
            ),
            if (widget.imageUrl != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 10,
                  child: Image.network(widget.imageUrl!, fit: BoxFit.cover, errorBuilder: (_, _, _) => const ColoredBox(color: Brand.cream)),
                ),
              ),
            const SizedBox(height: 12),
            Text(item.name, style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(money(item.priceMinor), style: text.titleMedium?.copyWith(color: Brand.crema, fontWeight: FontWeight.w600)),
            if (item.description != null) ...[const SizedBox(height: 8), Text(item.description!, style: text.bodyLarge)],
            if (item.diet != null || item.calories != null) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                if (item.diet != null) Chip(label: Text(item.diet!), visualDensity: VisualDensity.compact),
                if (item.calories != null) Chip(label: Text('${item.calories} kcal'), visualDensity: VisualDensity.compact),
              ]),
            ],
            const SizedBox(height: 12),
            _Allergens(item: item),
            for (final g in item.addOns) ...[
              const SizedBox(height: 16),
              Text(
                g.name + (g.min > 0 ? ' (required)' : g.max > 1 ? ' (up to ${g.max})' : ''),
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              for (final o in g.options)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: chosen.contains(o.plu),
                  onChanged: (_) => toggle(g, o),
                  title: Text(o.name),
                  secondary: o.priceMinor > 0 ? Text('+${money(o.priceMinor)}') : null,
                  controlAffinity: ListTileControlAffinity.leading,
                ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: note,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Note for the kitchen (optional)', hintText: 'e.g. no onions'),
            ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(problem!, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600)),
              ),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              _Stepper(value: qty, onChanged: (v) => setState(() => qty = v)),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: add,
                  child: Text('Add ${qty > 1 ? '$qty ' : ''}· ${money(each * qty)}'),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Allergens extends StatelessWidget {
  const _Allergens({required this.item});
  final MenuItem item;
  @override
  Widget build(BuildContext context) {
    final text = !item.allergensDeclared
        ? 'Allergen information has not been added for this dish. Please call the café before ordering if you have an allergy.'
        : item.allergens.isEmpty
            ? 'Contains none of the 14 major allergens.'
            : 'Contains: ${item.allergens.join(', ')}.';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Brand.cream, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.info_outline_rounded, size: 20, color: Brand.crema),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ]),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.onChanged, this.min = 1});
  final int value;
  final int min;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(14)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: 'One fewer',
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_rounded),
          ),
          Text('$value', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700), semanticsLabel: 'Quantity $value'),
          IconButton(
            tooltip: 'One more',
            onPressed: value < BasketNotifier.maxQty ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_rounded),
          ),
        ]),
      );
}

/// The same stepper, for the basket.
class QtyStepper extends StatelessWidget {
  const QtyStepper({super.key, required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => _Stepper(value: value, onChanged: onChanged, min: 0);
}
