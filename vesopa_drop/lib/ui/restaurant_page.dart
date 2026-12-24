import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/basket.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import 'basket_page.dart';
import 'dish_sheet.dart';
import 'parts.dart';

void openRestaurant(BuildContext context, String slug) {
  HapticFeedback.selectionClick();
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RestaurantPage(slug: slug)));
}

void openBasket(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BasketPage(), fullscreenDialog: true));

/// One restaurant: its picture, whether it is open, delivery and collection
/// times, and its live menu by section, on white (the approved design).
class RestaurantPage extends ConsumerStatefulWidget {
  const RestaurantPage({super.key, required this.slug});

  final String slug;

  @override
  ConsumerState<RestaurantPage> createState() => _RestaurantPageState();
}

class _RestaurantPageState extends ConsumerState<RestaurantPage> {
  final _keys = <String, GlobalKey>{};
  final _scroll = ScrollController();
  String? _section;
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    // The name shows in the top bar only once the photo has scrolled away.
    _scroll.addListener(() {
      final c = _scroll.hasClients && _scroll.offset > 180;
      if (c != _collapsed) setState(() => _collapsed = c);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jump(String section) {
    HapticFeedback.selectionClick();
    setState(() => _section = section);
    final ctx = _keys[section]?.currentContext;
    if (ctx != null) {
      final reduce = MediaQuery.disableAnimationsOf(context);
      Scrollable.ensureVisible(
        ctx,
        duration: reduce ? Duration.zero : const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      );
    }
  }

  Future<void> _refresh() async {
    final list = await ref.refresh(restaurantsProvider.future);
    final r = list.where((x) => x.slug == widget.slug).firstOrNull;
    if (r == null) return;
    final gone = ref.read(basketProvider.notifier).reconcile(r);
    if (gone.isNotEmpty && mounted) toast(context, 'No longer available, taken out of your basket: ${gone.join(', ')}');
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(restaurantsProvider).value ?? const <Restaurant>[];
    final r = list.where((x) => x.slug == widget.slug).firstOrNull;
    if (r == null) {
      return Scaffold(
        appBar: AppBar(backgroundColor: Drop.ink),
        body: const Center(child: Text('This restaurant is not available right now.')),
      );
    }
    final basket = ref.watch(basketProvider);
    final pad = MediaQuery.paddingOf(context);
    final mode = ref.watch(orderModeProvider);
    final showBar = !basket.isEmpty && basket.slug == r.slug;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Drop.paper,
        body: Theme(
          data: Theme.of(context).copyWith(
            textTheme: Theme.of(context).textTheme.apply(bodyColor: Drop.ink, displayColor: Drop.ink),
          ),
          child: Stack(
            children: [
              RefreshIndicator(
                color: Drop.lime,
                backgroundColor: Drop.ink,
                onRefresh: _refresh,
                child: CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  slivers: [
                    SliverAppBar(
                      expandedHeight: 250,
                      pinned: true,
                      stretch: true,
                      backgroundColor: Drop.paper,
                      surfaceTintColor: Colors.transparent,
                      automaticallyImplyLeading: false,
                      leading: Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: _RoundButton(icon: Icons.arrow_back_rounded, label: 'Back', onTap: () => Navigator.of(context).maybePop()),
                      ),
                      leadingWidth: 64,
                      title: AnimatedOpacity(
                        opacity: _collapsed ? 1 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: Text(
                          r.name,
                          style: const TextStyle(color: Drop.ink, fontWeight: FontWeight.w700, fontSize: 17),
                        ),
                      ),
                      flexibleSpace: FlexibleSpaceBar(
                        stretchModes: const [StretchMode.zoomBackground],
                        background: Hero(
                          tag: 'cover-${r.slug}',
                          child: Picture(asset: r.coverAsset, url: r.coverAsset == null ? r.coverUrl : null, label: r.name, dark: false),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: _Header(
                        restaurant: r,
                        mode: mode,
                        delivers: ref.watch(deliversProvider(r.slug)),
                        deliveryMinutes: ref.watch(deliveryMinutesProvider(r.slug)),
                      ),
                    ),
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _Tabs(
                        sections: r.sections,
                        selected: _section ?? (r.sections.isEmpty ? null : r.sections.first),
                        onTap: _jump,
                        height: 52 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4),
                      ),
                    ),
                    for (final s in r.sections) ...[
                      SliverToBoxAdapter(
                        key: _keys.putIfAbsent(s, GlobalKey.new),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                          child: Semantics(
                            header: true,
                            child: Text(s, style: Drop.display(21, color: Drop.ink)),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverList.separated(
                          itemCount: r.inSection(s).length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final d = r.inSection(s)[i];
                            return _DishRow(
                              dish: d,
                              inBasket: basket.slug == r.slug ? basket.countOf(d.id) : 0,
                              // The basket bar sliding in, with its count, says it was added.
                              onTap: () => showDish(context, r, d),
                            );
                          },
                        ),
                      ),
                    ],
                    SliverToBoxAdapter(child: SizedBox(height: pad.bottom + (showBar ? 110 : 40))),
                  ],
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: pad.bottom + 16,
                child: showBar ? BasketBar(onTap: () => openBasket(context)) : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Center(
    child: Material(
      color: const Color(0xE6FFFFFF),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, color: Drop.ink, semanticLabel: label),
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.restaurant, required this.mode, this.delivers, this.deliveryMinutes});

  final Restaurant restaurant;
  final OrderMode mode;
  final bool? delivers;
  final int? deliveryMinutes;

  @override
  Widget build(BuildContext context) {
    final r = restaurant;
    final open = r.canOrder;
    final hours = r.opens != null && r.closes != null ? '${r.opens}–${r.closes}' : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(color: open ? Drop.lime : const Color(0xFFE7E7E1), borderRadius: BorderRadius.circular(999)),
                child: Text(
                  open ? 'OPEN' : 'CLOSED',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .5,
                    color: open ? Drop.ink : const Color(0xFF3A3A36),
                  ),
                ),
              ),
              Text(
                [?hours, if (r.subtitle.isNotEmpty) r.subtitle].join(' · '),
                style: const TextStyle(fontSize: 13, color: Color(0xFF5E5E57), fontWeight: FontWeight.w500),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(r.name, style: Drop.display(28, color: Drop.ink)),
          if (r.offer != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: Drop.ink, borderRadius: BorderRadius.circular(12)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.local_offer_rounded, size: 16, color: Drop.lime),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      r.offer!.text,
                      style: const TextStyle(color: Drop.lime, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!open) ...[
            const SizedBox(height: 10),
            Text(
              r.opens == null ? 'Closed today. You can still look at the menu.' : 'Opens at ${r.opens}. You can still look at the menu.',
              style: const TextStyle(fontSize: 14, color: Color(0xFF5E5E57)),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              if (delivers != null)
                Expanded(
                  child: _Fact(
                    deliveryMinutes != null ? '$deliveryMinutes min' : 'Not now',
                    'Delivery',
                    on: mode == OrderMode.delivery && delivers == true,
                  ),
                ),
              if (delivers != null) const SizedBox(width: 8),
              if (r.collectionMinutes != null)
                Expanded(child: _Fact('${r.collectionMinutes} min', 'Collection', on: mode == OrderMode.collection)),
              if (r.collectionMinutes != null) const SizedBox(width: 8),
              Expanded(child: _Fact(r.closes == null ? '—' : r.closes!, 'Open until')),
            ],
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.value, this.label, {this.on = false});

  final String value;
  final String label;
  final bool on;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 220),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: on ? Drop.lime : const Color(0xFFE7E7E1), width: on ? 2 : 1),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Drop.ink),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF5E5E57))),
      ],
    ),
  );
}

class _Tabs extends SliverPersistentHeaderDelegate {
  _Tabs({required this.sections, required this.selected, required this.onTap, required this.height});

  final List<String> sections;
  final String? selected;
  final ValueChanged<String> onTap;
  final double height;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Container(
    color: Drop.paper,
    child: Column(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final s in sections)
                Semantics(
                  selected: s == selected,
                  button: true,
                  child: InkWell(
                    onTap: () => onTap(s),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: s == selected ? Drop.lime : Colors.transparent, width: 3)),
                      ),
                      child: Text(
                        s,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: s == selected ? FontWeight.w700 : FontWeight.w500,
                          color: s == selected ? Drop.ink : const Color(0xFF5E5E57),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFFE7E7E1)),
      ],
    ),
  );

  @override
  bool shouldRebuild(covariant _Tabs old) => old.selected != selected || old.sections != sections || old.height != height;
}

class _DishRow extends StatelessWidget {
  const _DishRow({required this.dish, required this.inBasket, required this.onTap});

  final Dish dish;
  final int inBasket;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = dish;
    final out = !d.available;
    return Opacity(
      opacity: out ? .55 : 1,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: inBasket > 0 ? Drop.lime : const Color(0xFFE7E7E1), width: inBasket > 0 ? 2 : 1),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4, right: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (inBasket > 0)
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(color: Drop.lime, borderRadius: BorderRadius.circular(999)),
                                child: Text(
                                  '$inBasket×',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Drop.ink),
                                ),
                              ),
                            Flexible(
                              child: Text(
                                d.name,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Drop.ink),
                              ),
                            ),
                          ],
                        ),
                        if (d.description != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            d.description!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, height: 1.35, color: Color(0xFF5E5E57)),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          out ? 'Sold out' : money(d.pricePence),
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: out ? const Color(0xFF9B1C0C) : Drop.ink),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: 96,
                  height: 84,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Picture(asset: d.photoAsset, url: d.imageUrl, label: d.name, dark: false),
                      ),
                      if (!out)
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(color: Drop.ink, borderRadius: BorderRadius.circular(10)),
                            child: Icon(Icons.add_rounded, size: 20, color: Drop.lime, semanticLabel: 'Add ${d.name}'),
                          ),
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
