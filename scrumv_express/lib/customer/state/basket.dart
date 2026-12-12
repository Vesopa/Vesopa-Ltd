import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models.dart';

/// One line of the basket: a dish, how many, its add-ons and a note.
class BasketLine {
  const BasketLine({required this.item, required this.qty, this.addOns = const [], this.note});

  final MenuItem item;
  final int qty;
  final List<AddOnOption> addOns;
  final String? note;

  /// What the line is shown as costing. The server prices the order itself.
  int get eachMinor => item.priceMinor + addOns.fold(0, (a, o) => a + o.priceMinor);
  int get totalMinor => eachMinor * qty;

  /// Two lines are the same line when they would cook the same.
  bool sameAs(BasketLine other) =>
      other.item.id == item.id &&
      (other.note ?? '') == (note ?? '') &&
      _key(other.addOns) == _key(addOns);

  static String _key(List<AddOnOption> o) => (o.map((e) => e.plu).toList()..sort()).join(',');

  BasketLine copyWith({int? qty}) => BasketLine(item: item, qty: qty ?? this.qty, addOns: addOns, note: note);

  /// The shape the server's priceBasket reads (vesopa_server/src/menu_core.js).
  Map<String, dynamic> toJson() => {
        'item_id': item.id,
        'qty': qty,
        if (note != null && note!.isNotEmpty) 'note': note,
        if (addOns.isNotEmpty) 'add_ons': addOns.map((o) => o.plu).toList(),
      };
}

class BasketNotifier extends Notifier<List<BasketLine>> {
  static const maxQty = 99;

  @override
  List<BasketLine> build() => const [];

  void add(BasketLine line) {
    final i = state.indexWhere((l) => l.sameAs(line));
    if (i >= 0) {
      final merged = (state[i].qty + line.qty).clamp(1, maxQty);
      state = [...state]..[i] = state[i].copyWith(qty: merged);
    } else {
      state = [...state, line.copyWith(qty: line.qty.clamp(1, maxQty))];
    }
  }

  void setQty(int index, int qty) {
    if (index < 0 || index >= state.length) return;
    if (qty <= 0) {
      state = [...state]..removeAt(index);
    } else {
      state = [...state]..[index] = state[index].copyWith(qty: qty.clamp(1, maxQty));
    }
  }

  void clear() => state = const [];

  /// Drop dishes the menu no longer offers (sold out since they were added).
  /// Answers the names dropped, so the person can be told.
  List<String> reconcile(Menu menu) {
    final gone = <String>[];
    final kept = <BasketLine>[];
    for (final l in state) {
      final now = menu.item(l.item.id);
      if (now == null || !now.canOrder) {
        gone.add(l.item.name);
      } else {
        kept.add(BasketLine(item: now, qty: l.qty, addOns: l.addOns, note: l.note));
      }
    }
    state = kept;
    return gone;
  }
}

final basketProvider = NotifierProvider<BasketNotifier, List<BasketLine>>(BasketNotifier.new);

final basketTotalProvider = Provider<int>((ref) => ref.watch(basketProvider).fold(0, (a, l) => a + l.totalMinor));
final basketCountProvider = Provider<int>((ref) => ref.watch(basketProvider).fold(0, (a, l) => a + l.qty));

/// Whether a choice of add-ons satisfies each group's minimum and maximum.
/// Null when it does; otherwise what to tell the person.
String? addOnProblem(List<AddOnGroup> groups, Set<int> chosenPlus) {
  for (final g in groups) {
    final n = g.options.where((o) => chosenPlus.contains(o.plu)).length;
    if (n < g.min) return g.min == 1 ? 'Choose ${g.name.toLowerCase()}.' : 'Choose at least ${g.min} for ${g.name}.';
    if (g.max > 0 && n > g.max) return 'Choose up to ${g.max} for ${g.name}.';
  }
  return null;
}
