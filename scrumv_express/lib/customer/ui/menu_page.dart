import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/dish_photos.dart';
import '../data/models.dart';
import '../state/basket.dart';
import '../state/customer_state.dart';
import '../state/extras.dart';
import 'parts.dart';

/// Reload the menu and drop from the basket anything no longer on it.
Future<void> refreshMenu(BuildContext context, WidgetRef ref) async {
  ref.invalidate(menuProvider);
  ref.invalidate(deliveryInfoProvider);
  try {
    final menu = await ref.read(menuProvider.future);
    final gone = ref.read(basketProvider.notifier).reconcile(menu);
    if (gone.isNotEmpty && context.mounted) {
      showMessage(context, 'No longer available, taken out of your basket: ${gone.join(', ')}.');
    }
  } catch (_) {}
}

// ---------------------------------------------------------------------------
// Smart search: words in any order, a few kinds of dish by what people call
// them, and "under £5".
// ---------------------------------------------------------------------------

const _kinds = <String, List<String>>{
  'veg': ['veggie', 'vegetarian', 'vegan', 'halloumi', 'avocado', 'mushroom', 'beans'],
  'kid': ['kids', 'child', 'children'],
  'drink': ['coke', 'lemonade', 'squash', 'tea', 'coffee', 'latte', 'cappuccino', 'chocolate', 'soda', 'fanta', 'sprite', 'red bull', 'pepper', 'pint', 'can'],
  'sweet': ['pancake', 'cheesecake', 'sponge', 'ice cream', 'teacake', 'chocolate', 'croissant'],
  'chicken': ['chicken', 'nugget', 'wings'],
  'breakfast': ['breakfast', 'egg', 'bacon', 'sausage', 'toast', 'front row', 'hooker', 'scrum half', 'winger'],
};

List<MenuSection> searchMenu(Menu menu, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return menu.sections;
  int? under;
  final price = RegExp(r'(?:under|below|less than|<)\s*£?\s*(\d+(?:\.\d{1,2})?)').firstMatch(q);
  var rest = q;
  if (price != null) {
    under = (double.parse(price.group(1)!) * 100).round();
    rest = q.replaceRange(price.start, price.end, ' ');
  }
  final words = rest.split(RegExp(r'[^a-z0-9£]+')).where((w) => w.length > 1).toList();

  bool matches(MenuSection s, MenuItem i) {
    if (under != null && i.priceMinor > under) return false;
    final hay = [i.name, descriptionOf(i) ?? '', i.diet ?? '', s.name].join(' ').toLowerCase();
    for (final w in words) {
      if (hay.contains(w)) continue;
      final kind = _kinds.entries.where((e) => w.startsWith(e.key) || (w.length > 2 && e.key.startsWith(w)) || e.value.contains(w));
      // Whole words only: "can" is a drink, "American" is not.
      bool has(String v) => RegExp('\\b${RegExp.escape(v)}').hasMatch(hay);
      if (kind.any((e) => e.value.any(has) || has(e.key))) continue;
      return false;
    }
    return true;
  }

  return [for (final s in menu.sections) MenuSection(id: s.id, name: s.name, blurb: s.blurb, items: s.items.where((i) => matches(s, i)).toList())]
      .where((s) => s.items.isNotEmpty)
      .toList();
}

/// The Menu tab: every section, a sticky bar to jump between them, search.
class MenuPage extends ConsumerStatefulWidget {
  const MenuPage({super.key});

  @override
  ConsumerState<MenuPage> createState() => _MenuPageState();
}

class _MenuPageState extends ConsumerState<MenuPage> {
  late final search = TextEditingController(text: ref.read(menuSearchProvider));
  final scroll = ScrollController();
  final keys = <int, GlobalKey>{};
  int? current;

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  void jump(int sectionId) {
    setState(() => current = sectionId);
    final ctx = keys[sectionId]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(menuSearchProvider, (_, q) {
      if (search.text != q) search.text = q;
    });
    ref.listen<int?>(menuJumpProvider, (_, id) {
      if (id == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        jump(id);
        ref.read(menuJumpProvider.notifier).to(null);
      });
    });
    final menu = ref.watch(menuProvider);
    final query = ref.watch(menuSearchProvider);
    return menu.when(
      loading: () => const MenuSkeleton(),
      error: (e, _) => ErrorPanel(error: e, onRetry: () => refreshMenu(context, ref)),
      data: (m) {
        final sections = searchMenu(m, query);
        for (final s in m.sections) {
          keys.putIfAbsent(s.id, GlobalKey.new);
        }
        final pending = ref.read(menuJumpProvider);
        if (pending != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            jump(pending);
            ref.read(menuJumpProvider.notifier).to(null);
          });
        }
        return RefreshIndicator(
          color: Brand.red,
          onRefresh: () => refreshMenu(context, ref),
          child: CustomScrollView(
            controller: scroll,
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor: Brand.black,
                toolbarHeight: 64,
                titleSpacing: 20,
                title: Text('THE MENU', style: displayStyle(26, color: Brand.white, spacing: 1.2)),
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(118),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: TextField(
                          controller: search,
                          onChanged: ref.read(menuSearchProvider.notifier).set,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            isDense: true,
                            prefixIcon: const Icon(Icons.search_rounded),
                            hintText: 'Search: burger, veggie, under £5',
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () {
                                      search.clear();
                                      ref.read(menuSearchProvider.notifier).set('');
                                    },
                                  ),
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 46,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                          children: [
                            for (final s in m.sections)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(s.name),
                                  selected: current == s.id,
                                  onSelected: query.isNotEmpty ? null : (_) => jump(s.id),
                                  backgroundColor: Brand.black,
                                  selectedColor: Brand.red,
                                  side: BorderSide(color: Brand.white.withValues(alpha: 0.35)),
                                  showCheckmark: false,
                                  labelStyle: const TextStyle(color: Brand.white, fontWeight: FontWeight.w700),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!m.venue.orderingOpen || !m.venue.isOpen) SliverToBoxAdapter(child: ClosedBanner(venue: m.venue)),
              if (sections.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.search_off_rounded,
                    title: 'Nothing found',
                    text: 'Nothing on the menu matches "$query". Try another word, like "burger" or "breakfast".',
                    action: 'Show the whole menu',
                    onAction: () {
                      search.clear();
                      ref.read(menuSearchProvider.notifier).set('');
                    },
                  ),
                )
              else
                for (final s in sections) ...[
                  SliverToBoxAdapter(
                    key: query.isEmpty ? keys[s.id] : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 26, 20, 12),
                      child: Row(
                        children: [
                          Container(
                            width: 6,
                            height: 26,
                            decoration: BoxDecoration(color: Brand.red, borderRadius: BorderRadius.circular(3)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Semantics(header: true, child: Text(s.name.toUpperCase(), style: displayStyle(24, spacing: 0.8))),
                          ),
                          Text(
                            '${s.items.length}',
                            style: const TextStyle(color: Brand.grey, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverList.separated(
                    itemCount: s.items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: DishTile(item: s.items[i]),
                    ),
                  ),
                ],
              const SliverToBoxAdapter(
                child: Padding(padding: EdgeInsets.fromLTRB(16, 32, 16, 120), child: PoweredBy()),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The café is not taking orders: when it opens again.
class ClosedBanner extends StatelessWidget {
  const ClosedBanner({super.key, required this.venue});
  final Venue venue;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Brand.black, borderRadius: BorderRadius.circular(Brand.radius)),
    child: Row(
      children: [
        const Icon(Icons.nightlight_round, color: Brand.red),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            venue.closedMessage ?? (venue.opensAt != null ? 'Closed now. We open ${venue.opensAt}.' : 'Not taking online orders just now.'),
            style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

/// One dish in the menu list: photo, name, what is in it, price, add.
class DishTile extends StatelessWidget {
  const DishTile({super.key, required this.item});
  final MenuItem item;

  @override
  Widget build(BuildContext context) {
    final unavailable = !item.canOrder;
    final description = descriptionOf(item);
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final side = narrow ? 92.0 : 112.0;
    return Pressable(
      label: '${item.name}, ${money(item.priceMinor)}${unavailable ? ', sold out' : ''}',
      onTap: unavailable ? null : () => openDish(context, item),
      child: Container(
        decoration: BoxDecoration(color: Brand.white, borderRadius: BorderRadius.circular(Brand.radius), boxShadow: Brand.shadow),
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: side,
              height: side,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Opacity(
                      opacity: unavailable ? 0.45 : 1,
                      child: DishImage(item: item, radius: 16),
                    ),
                  ),
                  if (item.popular || item.featured)
                    const Positioned(left: 6, top: 6, child: Icon(Icons.local_fire_department_rounded, color: Brand.red, size: 22)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: ExcludeSemantics(
                            child: Text(item.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, height: 1.2)),
                          ),
                        ),
                      ),
                      FavouriteButton(item: item, size: 20, filledBackground: false),
                    ],
                  ),
                  if (description != null)
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Brand.grey, fontSize: 13.5, height: 1.35),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ExcludeSemantics(
                              child: Text(money(item.priceMinor), style: displayStyle(19, color: Brand.red)),
                            ),
                            if (unavailable) const Badge2('Sold out', dark: true) else if (item.left != null) Badge2('Only ${item.left} left'),
                          ],
                        ),
                      ),
                      if (!unavailable) AddButton(item: item, size: 38),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
