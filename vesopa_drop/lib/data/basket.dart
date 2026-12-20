import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'models.dart';

/// One line of the basket: a dish, how many, its extras and a note.
class BasketLine {
  const BasketLine({required this.dish, required this.qty, this.options = const [], this.note});

  final Dish dish;
  final int qty;
  final List<AddOnOption> options;
  final String? note;

  /// What the line is shown as costing. The server prices the order itself
  /// from the tills' own prices when it is placed.
  int get eachPence => dish.pricePence + options.fold(0, (a, o) => a + o.pricePence);
  int get totalPence => eachPence * qty;

  /// "Extra Bacon, No Toast"
  String get optionsText => options.map((o) => o.name).join(', ');

  /// Two lines are one line when they would be cooked the same.
  bool sameAs(BasketLine o) => o.dish.id == dish.id && (o.note ?? '') == (note ?? '') && _key(o.options) == _key(options);

  static String _key(List<AddOnOption> o) => (o.map((e) => e.plu).toList()..sort()).join(',');

  BasketLine withQty(int q) => BasketLine(dish: dish, qty: q, options: options, note: note);

  /// The shape Vesopa online ordering reads (vesopa_server/src/menu_core.js
  /// priceBasket), the same as Scrum V Express sends.
  Map<String, dynamic> toJson() => {
    'item_id': dish.id,
    'qty': qty,
    if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
    if (options.isNotEmpty) 'add_ons': [for (final o in options) o.plu],
  };
}

/// A basket holds one restaurant's order at a time, as on Deliveroo and Uber
/// Eats: each restaurant cooks and sends its own order.
class Basket {
  const Basket({this.slug, this.restaurant, this.lines = const []});

  final String? slug;
  final String? restaurant;
  final List<BasketLine> lines;

  bool get isEmpty => lines.isEmpty;
  int get count => lines.fold(0, (a, l) => a + l.qty);
  int get subtotalPence => lines.fold(0, (a, l) => a + l.totalPence);
  int countOf(int dishId) => lines.where((l) => l.dish.id == dishId).fold(0, (a, l) => a + l.qty);

  List<Map<String, dynamic>> toJson() => [for (final l in lines) l.toJson()];
}

class BasketNotifier extends Notifier<Basket> {
  static const maxQty = 99;

  @override
  Basket build() => const Basket();

  /// Whether adding from [slug] would replace another restaurant's basket.
  bool wouldReplace(String slug) => !state.isEmpty && state.slug != slug;

  void add(Restaurant r, BasketLine line) {
    final lines = state.slug == r.slug ? [...state.lines] : <BasketLine>[];
    final i = lines.indexWhere((l) => l.sameAs(line));
    if (i >= 0) {
      lines[i] = lines[i].withQty((lines[i].qty + line.qty).clamp(1, maxQty));
    } else {
      lines.add(line.withQty(line.qty.clamp(1, maxQty)));
    }
    state = Basket(slug: r.slug, restaurant: r.name, lines: lines);
  }

  void setQty(int index, int qty) {
    if (index < 0 || index >= state.lines.length) return;
    final lines = [...state.lines];
    if (qty <= 0) {
      lines.removeAt(index);
    } else {
      lines[index] = lines[index].withQty(qty.clamp(1, maxQty));
    }
    state = lines.isEmpty ? const Basket() : Basket(slug: state.slug, restaurant: state.restaurant, lines: lines);
  }

  void clear() => state = const Basket();

  /// Keeps the basket in step with the restaurant's live menu: a dish sold out
  /// or taken off since it was added is dropped, and prices are the menu's
  /// current ones. Answers the names dropped, so the person can be told.
  List<String> reconcile(Restaurant r) {
    if (state.slug != r.slug) return const [];
    final gone = <String>[];
    final kept = <BasketLine>[];
    for (final l in state.lines) {
      final now = r.dish(l.dish.id);
      if (now == null || !now.available) {
        gone.add(l.dish.name);
        continue;
      }
      final plus = {
        for (final g in now.addOns)
          for (final o in g.options) o.plu: o,
      };
      if (l.options.any((o) => !plus.containsKey(o.plu))) {
        gone.add(l.dish.name);
        continue;
      }
      kept.add(BasketLine(dish: now, qty: l.qty, options: [for (final o in l.options) plus[o.plu]!], note: l.note));
    }
    state = kept.isEmpty ? const Basket() : Basket(slug: r.slug, restaurant: r.name, lines: kept);
    return gone;
  }
}

final basketProvider = NotifierProvider<BasketNotifier, Basket>(BasketNotifier.new);

/// Whether a choice of extras keeps every group's minimum and maximum. Null
/// when it does; otherwise what to tell the person.
String? optionsProblem(List<AddOnGroup> groups, Set<int> chosen) {
  for (final g in groups) {
    final n = g.options.where((o) => chosen.contains(o.plu)).length;
    if (n < g.min) return g.min == 1 ? 'Choose one from ${g.name}.' : 'Choose at least ${g.min} from ${g.name}.';
    if (g.max > 0 && n > g.max) return 'Choose up to ${g.max} from ${g.name}.';
  }
  return null;
}
