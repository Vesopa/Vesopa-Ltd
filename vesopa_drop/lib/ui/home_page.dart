import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import 'vesopa_mark.dart';

/// Home: where to deliver, search, delivery or collection, the restaurants on
/// Vesopa Drop and their popular dishes, all from the live Vesopa menus.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  String _query = '';
  String? _section;

  void _next(String what) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$what is coming in the next build.')));
  }

  @override
  Widget build(BuildContext context) {
    final restaurants = ref.watch(restaurantsProvider);
    final pad = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        const Positioned(top: -140, right: -120, child: _Glow()),
        RefreshIndicator(
          color: Drop.ink,
          backgroundColor: Drop.lime,
          onRefresh: () => ref.refresh(restaurantsProvider.future),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, pad.top + 14, 20, 0),
                sliver: SliverList.list(
                  children: [
                    _Header(onAddress: () => _next('Choosing your address')),
                    const SizedBox(height: 22),
                    Text('VESOPA DROP', style: Drop.display(13, weight: 600, color: Drop.lime).copyWith(letterSpacing: 2.9)),
                    const SizedBox(height: 6),
                    Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(text: 'Order It. Get It.\n'),
                          TextSpan(
                            text: 'Enjoy It.',
                            style: Drop.display(34, color: Drop.lime, height: 1.05),
                          ),
                        ],
                      ),
                      style: Drop.display(34, height: 1.05),
                    ),
                    const SizedBox(height: 18),
                    _Search(
                      onChanged: (q) => setState(() => _query = q.trim().toLowerCase()),
                      onFilters: () => _next('Filters and sorting'),
                    ),
                    const SizedBox(height: 16),
                    const _ModeToggle(),
                  ],
                ),
              ),
              ...restaurants.when(
                data: (list) => _content(list),
                loading: () => [const SliverToBoxAdapter(child: _Loading())],
                error: (e, _) => [
                  SliverToBoxAdapter(
                    child: _Problem(message: '$e', onRetry: () => ref.invalidate(restaurantsProvider)),
                  ),
                ],
              ),
              SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 110)),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _content(List<Restaurant> all) {
    final sections = <String>{for (final r in all) ...r.sections}.toList();
    bool matches(String s) => _query.isEmpty || s.toLowerCase().contains(_query);
    final shown = [
      for (final r in all)
        if ((_section == null || r.sections.contains(_section)) &&
            (matches(r.name) || r.sections.any(matches) || r.dishes.any((d) => matches(d.name))))
          r,
    ];
    final dishes = <(Restaurant, Dish)>[
      for (final r in shown)
        for (final d in _popular(r))
          if (d.available && (_section == null || d.section == _section) && (matches(d.name) || matches(r.name))) (r, d),
    ];

    // The card rows are fixed-height strips, so they grow with the phone's
    // text size: a picture plus room for the words at that size.
    final text = MediaQuery.textScalerOf(context).scale(1);
    final restaurantRow = 136 + 64 * text;
    final dishRow = 104 + 26 + (52 * text > 48 ? 52 * text : 48.0);

    return [
      if (sections.isNotEmpty)
        SliverToBoxAdapter(
          child: SizedBox(
            height: 18 + 36 * (text < 1.2 ? 1 : text / 1.2),
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              children: [
                _Chip(label: 'All', selected: _section == null, onTap: () => setState(() => _section = null)),
                for (final s in sections)
                  _Chip(label: s, selected: _section == s, onTap: () => setState(() => _section = _section == s ? null : s)),
              ],
            ),
          ),
        ),
      const _Heading('Featured near you'),
      SliverToBoxAdapter(
        child: SizedBox(
          height: restaurantRow,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: [
              for (final r in shown) _RestaurantCard(restaurant: r, onTap: () => _next('${r.name}\'s menu')),
              if (shown.isEmpty) const _Empty('No restaurant matches that yet.'),
              const _NextVenueCard(),
            ],
          ),
        ),
      ),
      if (dishes.isNotEmpty) ...[
        const _Heading('Popular right now'),
        SliverToBoxAdapter(
          child: SizedBox(
            height: dishRow,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: dishes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _DishCard(dish: dishes[i].$2, onAdd: () => _next('Your basket')),
            ),
          ),
        ),
      ],
    ];
  }

  /// The restaurant's own "popular" dishes; with none marked, its dishes
  /// with a photo, so the row is never a wall of blank cards.
  static List<Dish> _popular(Restaurant r) {
    final marked = r.dishes.where((d) => d.popular).toList();
    if (marked.isNotEmpty) return marked.take(8).toList();
    return r.dishes.where((d) => d.hasPhoto).take(8).toList();
  }
}

class _Glow extends StatelessWidget {
  const _Glow();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: SizedBox(
      width: 340,
      height: 340,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [Color(0x47A5C715), Color(0x00A5C715)], stops: [0, .7]),
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.onAddress});

  final VoidCallback onAddress;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          button: true,
          label: 'Deliver to: set your address',
          child: InkWell(
            onTap: onAddress,
            borderRadius: BorderRadius.circular(12),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Deliver to',
                    style: TextStyle(fontSize: 12, color: Drop.soft, fontWeight: FontWeight.w500),
                  ),
                  SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Set your address',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                      SizedBox(width: 6),
                      Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: Drop.lime),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(color: Color(0x40A5C715), blurRadius: 20, offset: Offset(0, 6))],
        ),
        child: const VesopaMark(width: 28),
      ),
    ],
  );
}

class _Search extends StatelessWidget {
  const _Search({required this.onChanged, required this.onFilters});

  final ValueChanged<String> onChanged;
  final VoidCallback onFilters;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: TextField(
          key: const Key('search'),
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 15),
          cursorColor: Drop.lime,
          decoration: InputDecoration(
            hintText: 'Search dishes or restaurants',
            hintStyle: const TextStyle(color: Drop.soft),
            prefixIcon: const Icon(Icons.search_rounded, color: Drop.soft),
            filled: true,
            fillColor: const Color(0x12FFFFFF),
            contentPadding: const EdgeInsets.symmetric(vertical: 15),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0x1AFFFFFF)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0x1AFFFFFF)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Drop.lime),
            ),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Material(
        color: Drop.lime,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onFilters,
          borderRadius: BorderRadius.circular(16),
          child: const SizedBox(
            width: 50,
            height: 50,
            child: Icon(Icons.tune_rounded, color: Drop.ink, semanticLabel: 'Filters'),
          ),
        ),
      ),
    ],
  );
}

class _ModeToggle extends ConsumerWidget {
  const _ModeToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(orderModeProvider);
    Widget tab(OrderMode m, String label) {
      final on = mode == m;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              ref.read(orderModeProvider.notifier).set(m);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? Drop.white : Colors.transparent, borderRadius: BorderRadius.circular(11)),
              child: Text(
                label,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? Drop.ink : Drop.softer),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0x0FFFFFFF), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [tab(OrderMode.delivery, 'Delivery'), tab(OrderMode.collection, 'Collection')]),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Drop.lime : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? Drop.lime : const Color(0x24FFFFFF)),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: selected ? Drop.ink : const Color(0xFFE6E6E0)),
          ),
        ),
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
    sliver: SliverToBoxAdapter(
      child: Semantics(header: true, child: Text(text, style: Drop.display(20, weight: 600))),
    ),
  );
}

class _Picture extends StatelessWidget {
  const _Picture({this.asset, this.url, required this.label});

  final String? asset;
  final String? url;
  final String label;

  @override
  Widget build(BuildContext context) {
    final fallback = _Drawn(label: label);
    if (asset != null) {
      return Image.asset(asset!, fit: BoxFit.cover, semanticLabel: label, errorBuilder: (_, _, _) => fallback);
    }
    if (url != null) {
      return Image.network(url!, fit: BoxFit.cover, semanticLabel: label, errorBuilder: (_, _, _) => fallback);
    }
    return fallback;
  }
}

/// A dish or restaurant with no picture: its initial on lime, never another
/// dish's photo.
class _Drawn extends StatelessWidget {
  const _Drawn({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    color: const Color(0xFF22231C),
    alignment: Alignment.center,
    child: Text(
      label.isEmpty ? '·' : label.characters.first.toUpperCase(),
      style: Drop.display(34, color: Drop.lime),
      semanticsLabel: label,
    ),
  );
}

class _RestaurantCard extends ConsumerWidget {
  const _RestaurantCard({required this.restaurant, required this.onTap});

  final Restaurant restaurant;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = restaurant;
    final mode = ref.watch(orderModeProvider);
    final minutes = mode == OrderMode.delivery ? r.deliveryMinutes : r.collectionMinutes;
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Material(
        color: Drop.card,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: 272,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Drop.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 136,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _Picture(asset: r.coverAsset, url: r.coverAsset == null ? r.coverUrl : null, label: r.name),
                      if (!r.canOrder)
                        Container(
                          color: const Color(0xB30B0B0A),
                          alignment: Alignment.center,
                          child: Text(
                            r.opens == null ? 'Closed today' : 'Closed · opens ${r.opens}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                      if (r.canOrder && minutes != null) Positioned(right: 10, bottom: 10, child: _Pill('$minutes min', dark: true)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 11, 14, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [r.cuisines, r.subtitle].where((s) => s.isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: Drop.soft),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.dark = false});

  final String text;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: dark ? const Color(0xC70B0B0A) : Drop.lime, borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: dark ? Drop.white : Drop.ink),
    ),
  );
}

class _NextVenueCard extends StatelessWidget {
  const _NextVenueCard();

  @override
  Widget build(BuildContext context) => Container(
    width: 196,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: const Color(0x73A5C715), width: 1.5),
    ),
    // With very large text the words shrink to fit rather than spill out.
    child: const FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 162,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded, color: Drop.lime, size: 30),
            SizedBox(height: 8),
            Text(
              'More restaurants soon',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 4),
            Text(
              'Restaurants on Vesopa EPOS join here',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Drop.soft, height: 1.4),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DishCard extends StatelessWidget {
  const _DishCard({required this.dish, required this.onAdd});

  final Dish dish;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Container(
    width: 164,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Drop.card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Drop.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 104,
          width: double.infinity,
          child: _Picture(asset: dish.photoAsset, url: dish.imageUrl, label: dish.name),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dish.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      money(dish.pricePence),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Drop.lime),
                    ),
                  ],
                ),
              ),
              Material(
                color: Drop.lime,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onAdd();
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(Icons.add_rounded, color: Drop.ink, semanticLabel: 'Add ${dish.name}'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: 220,
    margin: const EdgeInsets.only(right: 12),
    alignment: Alignment.center,
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Drop.soft),
    ),
  );
}

/// Shapes where the restaurants will be, while the live menus load.
class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading restaurants',
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 34, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _bone(160, 22),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(flex: 3, child: _bone(double.infinity, 190)),
              const SizedBox(width: 12),
              Expanded(child: _bone(double.infinity, 190)),
            ],
          ),
        ],
      ),
    ),
  );

  static Widget _bone(double w, double h) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(color: const Color(0x0FFFFFFF), borderRadius: BorderRadius.circular(18)),
  );
}

class _Problem extends StatelessWidget {
  const _Problem({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 32, 20, 0),
    child: Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Drop.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Drop.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('We couldn\'t load the restaurants', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(message, style: const TextStyle(color: Drop.softer, height: 1.4)),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onRetry,
            style: FilledButton.styleFrom(
              backgroundColor: Drop.lime,
              foregroundColor: Drop.ink,
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: const Text('Try again', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    ),
  );
}
