import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../data/dish_photos.dart';
import '../data/models.dart';
import '../state/basket.dart';
import 'parts.dart';

/// A dish: its photo, what is in it, its choices, how many, and a note for
/// the kitchen.
class ItemSheet extends ConsumerStatefulWidget {
  const ItemSheet({super.key, required this.item});
  final MenuItem item;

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

  int get each => widget.item.priceMinor + widget.item.addOns.expand((g) => g.options).where((o) => chosen.contains(o.plu)).fold(0, (a, o) => a + o.priceMinor);

  void toggle(AddOnGroup g, AddOnOption o) {
    HapticFeedback.selectionClick();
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
      HapticFeedback.heavyImpact();
      setState(() => problem = p);
      return;
    }
    HapticFeedback.mediumImpact();
    final addOns = widget.item.addOns.expand((g) => g.options).where((o) => chosen.contains(o.plu)).toList();
    final typed = note.text.trim();
    ref
        .read(basketProvider.notifier)
        .add(BasketLine(item: widget.item, qty: qty, addOns: addOns, note: typed.isEmpty ? null : typed.substring(0, typed.length.clamp(0, 200))));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final photo = photoFor(item);
    final description = descriptionOf(item);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(
        children: [
          Expanded(
            child: ListView(
              controller: scroll,
              padding: EdgeInsets.zero,
              children: [
                Stack(
                  children: [
                    AspectRatio(
                      aspectRatio: 4 / 3,
                      child: DishImage(item: item, radius: 28),
                    ),
                    Positioned(
                      top: 10,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          width: 44,
                          height: 5,
                          decoration: BoxDecoration(color: Brand.black.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                    ),
                    Positioned(right: 14, top: 18, child: FavouriteButton(item: item)),
                    Positioned(
                      left: 14,
                      top: 18,
                      child: Material(
                        color: Brand.white.withValues(alpha: 0.94),
                        shape: const CircleBorder(),
                        child: IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(context).pop(false)),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (photo?.pictured != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(photo!.pictured!, style: const TextStyle(color: Brand.grey, fontSize: 12.5)),
                        ),
                      Text(item.name.toUpperCase(), style: displayStyle(28)),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(money(item.priceMinor), style: displayStyle(24, color: Brand.red)),
                          const SizedBox(width: 10),
                          if (item.left != null) Badge2('Only ${item.left} left'),
                        ],
                      ),
                      if (description != null) ...[
                        const SizedBox(height: 12),
                        Text(description, style: const TextStyle(fontSize: 16, height: 1.45, color: Brand.ink)),
                      ],
                      if (item.diet != null || item.calories != null) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (item.diet != null) Badge2(item.diet!, dark: true, icon: Icons.eco_outlined),
                            if (item.calories != null) Badge2('${item.calories} kcal', dark: true),
                          ],
                        ),
                      ],
                      const SizedBox(height: 16),
                      _Allergens(item: item),
                      for (final g in item.addOns) ...[
                        const SizedBox(height: 22),
                        Row(
                          children: [
                            Expanded(child: Text(g.name.toUpperCase(), style: displayStyle(18))),
                            if (g.min > 0)
                              const Badge2('Required')
                            else
                              Text(
                                g.max > 1 ? 'Up to ${g.max}' : 'Optional',
                                style: const TextStyle(color: Brand.grey, fontWeight: FontWeight.w600),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final o in g.options)
                              FilterChip(
                                selected: chosen.contains(o.plu),
                                onSelected: (_) => toggle(g, o),
                                showCheckmark: true,
                                label: Text(o.priceMinor > 0 ? '${o.name}  +${money(o.priceMinor)}' : o.name),
                                labelStyle: TextStyle(fontWeight: FontWeight.w600, color: chosen.contains(o.plu) ? Brand.white : Brand.black),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 22),
                      TextField(
                        controller: note,
                        maxLength: 200,
                        decoration: const InputDecoration(
                          labelText: 'Note for the kitchen (optional)',
                          hintText: 'e.g. no onions',
                          prefixIcon: Icon(Icons.edit_note_rounded),
                        ),
                      ),
                      if (problem != null)
                        Container(
                          margin: const EdgeInsets.only(top: 4),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: Brand.redWash, borderRadius: BorderRadius.circular(14)),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline_rounded, color: Brand.red),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  problem!,
                                  style: const TextStyle(color: Brand.redDeep, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: Brand.white,
              boxShadow: [BoxShadow(color: Brand.black.withValues(alpha: 0.08), blurRadius: 16, offset: const Offset(0, -4))],
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    _Stepper(value: qty, onChanged: (v) => setState(() => qty = v)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: add,
                        child: FittedBox(fit: BoxFit.scaleDown, child: Text('Add ${qty > 1 ? '$qty ' : ''}· ${money(each * qty)}')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Allergens extends StatelessWidget {
  const _Allergens({required this.item});
  final MenuItem item;
  @override
  Widget build(BuildContext context) {
    // An empty list is never shown as "no allergens": on the live menu every
    // dish marked as checked has an empty list, the Front Row's toast and eggs
    // included, so it means the list was not filled in.
    final text = !item.allergensDeclared || item.allergens.isEmpty
        ? 'Allergen information has not been added for this dish. Please call the café before ordering if you have an allergy.'
        : 'Contains: ${item.allergens.join(', ')}.';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Brand.soft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Brand.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, size: 20, color: Brand.red),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(height: 1.4))),
        ],
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.onChanged, this.min = 1, this.compact = false});
  final int value;
  final int min;
  final bool compact;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      border: Border.all(color: Brand.black, width: 1.6),
      borderRadius: BorderRadius.circular(40),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: value == 1 && min == 0 ? 'Remove' : 'One fewer',
          visualDensity: compact ? VisualDensity.compact : null,
          onPressed: value > min
              ? () {
                  HapticFeedback.selectionClick();
                  onChanged(value - 1);
                }
              : null,
          icon: Icon(value == 1 && min == 0 ? Icons.delete_outline_rounded : Icons.remove_rounded),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
          child: Text('$value', key: ValueKey(value), style: displayStyle(19), semanticsLabel: 'Quantity $value'),
        ),
        IconButton(
          tooltip: 'One more',
          visualDensity: compact ? VisualDensity.compact : null,
          onPressed: value < BasketNotifier.maxQty
              ? () {
                  HapticFeedback.selectionClick();
                  onChanged(value + 1);
                }
              : null,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    ),
  );
}

/// The same stepper, for the basket: down to nothing removes the line.
class QtyStepper extends StatelessWidget {
  const QtyStepper({super.key, required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => _Stepper(value: value, onChanged: onChanged, min: 0, compact: true);
}
