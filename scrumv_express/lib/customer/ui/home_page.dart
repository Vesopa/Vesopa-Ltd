import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/dish_photos.dart';
import '../data/models.dart';
import '../state/customer_state.dart';
import '../state/extras.dart';
import 'group_page.dart';
import 'menu_page.dart';
import 'parts.dart';

/// Customer mode's front page.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final menu = ref.watch(menuProvider);
    return menu.when(
      loading: () => const MenuSkeleton(),
      error: (e, _) => ErrorPanel(error: e, onRetry: () => refreshMenu(context, ref)),
      data: (m) => RefreshIndicator(
        color: Brand.red,
        onRefresh: () => refreshMenu(context, ref),
        child: _Home(menu: m),
      ),
    );
  }
}

class _Home extends ConsumerWidget {
  const _Home({required this.menu});
  final Menu menu;

  void toMenu(WidgetRef ref, {int? section, String? search}) {
    if (search != null) ref.read(menuSearchProvider.notifier).set(search);
    if (section != null) {
      ref.read(menuSearchProvider.notifier).set('');
      ref.read(menuJumpProvider.notifier).to(section);
    }
    ref.read(customerTabProvider.notifier).go(1);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(clockProvider)();
    final favourites = ref.watch(favouritesProvider);
    final recent = ref.watch(recentDishesProvider);
    final picks = recommend(menu, now: now, recent: recent, favourites: favourites);
    final clubs = clubFavourites(menu);
    final favItems = [for (final id in favourites) ?menu.item(id)];
    final again = [for (final r in recent) ?menu.item(r.id)].where((i) => i.canOrder).take(10).toList();
    final pickReason = {for (final p in picks) p.item.id: p.reason};

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _Hero(
            menu: menu,
            onSearch: () => toMenu(ref, search: ''),
          ),
        ),
        SliverToBoxAdapter(
          child: Entrance(
            delay: const Duration(milliseconds: 80),
            child: _Promos(
              menu: menu,
              onMenu: (s) => toMenu(ref, section: s),
            ),
          ),
        ),
        SliverToBoxAdapter(child: SectionHeading('Categories', subtitle: 'Tap to jump to it on the menu')),
        SliverToBoxAdapter(
          child: _Categories(
            menu: menu,
            onTap: (s) => toMenu(ref, section: s),
          ),
        ),
        if (clubs.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: SectionHeading(
              clubs.any((i) => i.featured || i.popular) ? 'Popular right now' : 'Club favourites',
              subtitle: 'The plates the pack orders',
              action: 'Full menu',
              onAction: () => toMenu(ref),
            ),
          ),
          SliverToBoxAdapter(
            child: DishRow(
              items: clubs,
              badgeOf: (i) => i.popular
                  ? 'Popular'
                  : i.featured
                  ? 'Featured'
                  : 'Club favourite',
            ),
          ),
        ],
        if (picks.isNotEmpty) ...[
          SliverToBoxAdapter(child: SectionHeading('Picked for you', subtitle: _pickLine(now))),
          SliverToBoxAdapter(
            child: DishRow(items: picks.map((p) => p.item).toList(), badgeOf: (i) => pickReason[i.id]),
          ),
        ],
        if (again.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionHeading('Order again', subtitle: 'What you ordered before')),
          SliverToBoxAdapter(child: DishRow(items: again)),
        ],
        if (favItems.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionHeading('Your favourites', subtitle: 'Tap the heart on any dish to keep it here')),
          SliverToBoxAdapter(child: DishRow(items: favItems)),
        ],
        SliverToBoxAdapter(child: _Together(menu: menu)),
        SliverToBoxAdapter(child: _RewardsTeaser(onTap: () => ref.read(customerTabProvider.notifier).go(3))),
        SliverToBoxAdapter(child: _Visit(venue: menu.venue)),
        const SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 120), child: PoweredBy()),
        ),
      ],
    );
  }

  static String _pickLine(DateTime now) => switch (dayPartOf(now)) {
    DayPart.morning => 'Good morning: breakfast is on',
    DayPart.lunch => 'Lunchtime picks',
    DayPart.evening => 'Something for this evening',
  };
}

/// The red top of Home: the café's name in its own type, open or not, and
/// the search box.
class _Hero extends ConsumerWidget {
  const _Hero({required this.menu, required this.onSearch});
  final Menu menu;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = menu.venue;
    final delivery = ref.watch(deliveryInfoProvider).value;
    final account = ref.watch(accountProvider).value;
    final name = account?.account?.name?.split(' ').first;
    final part = dayPartOf(ref.watch(clockProvider)());
    final hello = switch (part) {
      DayPart.morning => 'Good morning',
      DayPart.lunch => 'Good afternoon',
      DayPart.evening => 'Good evening',
    };
    final open = v.orderingOpen && v.isOpen;
    final narrow = MediaQuery.sizeOf(context).width < 380;
    return Container(
      decoration: const BoxDecoration(
        color: Brand.red,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
      ),
      child: Stack(
        children: [
          Positioned(right: -40, top: -30, child: Icon(Icons.sports_rugby_rounded, size: 220, color: Brand.white.withValues(alpha: 0.08))),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${name == null || name.isEmpty ? hello : '$hello, $name'}!',
                              style: TextStyle(color: Brand.white.withValues(alpha: 0.9), fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Semantics(
                              header: true,
                              label: 'Scrum V Café and Bistro',
                              child: ExcludeSemantics(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Scrum V',
                                      style: TextStyle(fontFamily: Brand.script, fontSize: narrow ? 40 : 48, color: Brand.white, height: 1.05),
                                    ),
                                    Text('CAFÉ & BISTRO', style: displayStyle(narrow ? 18 : 22, color: Brand.black, spacing: 3)),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Hero(
                        tag: 'scrumv-cup',
                        child: ExcludeSemantics(child: Image.asset('assets/brand/cup.webp', width: narrow ? 84 : 112)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _Pill(
                        icon: open ? Icons.circle : Icons.nightlight_round,
                        text: open
                            ? (v.hoursEnforced && v.todayClose != null ? 'Open now · until ${v.todayClose}' : 'Open for orders')
                            : (v.opensAt != null ? 'Closed · opens ${v.opensAt}' : 'Not taking orders'),
                        dark: true,
                      ),
                      if (delivery != null && delivery.available) _Pill(icon: Icons.delivery_dining_rounded, text: 'Delivery ~${delivery.minutes} min'),
                      if (v.collectionOpen) _Pill(icon: Icons.storefront_rounded, text: 'Collect ~${v.collectionMinutes} min'),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    button: true,
                    label: 'Search the menu',
                    child: Material(
                      color: Brand.white,
                      borderRadius: BorderRadius.circular(40),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(40),
                        onTap: onSearch,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 18, vertical: 15),
                          child: ExcludeSemantics(
                            child: Row(
                              children: [
                                Icon(Icons.search_rounded, color: Brand.black),
                                SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Hungry? Search the menu',
                                    style: TextStyle(color: Brand.grey, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                Icon(Icons.tune_rounded, color: Brand.red),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, this.dark = false});
  final IconData icon;
  final String text;
  final bool dark;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: dark ? Brand.black : Brand.white.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(40),
      border: dark ? null : Border.all(color: Brand.white.withValues(alpha: 0.5)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: icon == Icons.circle ? 9 : 16, color: icon == Icons.circle ? Brand.red : Brand.white),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}

/// What is on: only true things (the café's own settings and dishes).
class _Promo {
  const _Promo({
    required this.badge,
    required this.title,
    required this.text,
    required this.action,
    this.item,
    this.icon,
    required this.onTap,
    this.dark = false,
  });
  final String badge;
  final String title;
  final String text;
  final String action;
  final MenuItem? item;
  final IconData? icon;
  final VoidCallback onTap;
  final bool dark;
}

class _Promos extends ConsumerStatefulWidget {
  const _Promos({required this.menu, required this.onMenu});
  final Menu menu;
  final ValueChanged<int> onMenu;
  @override
  ConsumerState<_Promos> createState() => _PromosState();
}

class _PromosState extends ConsumerState<_Promos> {
  final page = PageController(viewportFraction: 0.9);
  int index = 0;

  @override
  void dispose() {
    page.dispose();
    super.dispose();
  }

  MenuItem? byName(String n) {
    for (final s in widget.menu.sections) {
      for (final i in s.items) {
        if (i.name.trim().toLowerCase() == n && i.canOrder) return i;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final delivery = ref.watch(deliveryInfoProvider).value;
    final frontRow = byName('the front row');
    final burger = byName('dbl bacon cheese burger') ?? byName('dbl cheese burger');
    final breakfast = widget.menu.sections.where((s) => s.name.toLowerCase().contains('breakfast')).firstOrNull;
    final lunch = widget.menu.sections.where((s) => s.name.toLowerCase().contains('lunch')).firstOrNull;
    final promos = <_Promo>[
      if (frontRow != null)
        _Promo(
          badge: 'Named for the pack',
          title: 'The Front Row',
          text: 'The biggest breakfast in the clubhouse. ${money(frontRow.priceMinor)}',
          action: 'Order it',
          item: frontRow,
          onTap: () => openDish(context, frontRow),
        ),
      if (delivery != null && delivery.available && delivery.freeOverMinor != null && delivery.feeMinor > 0)
        _Promo(
          badge: 'Free delivery',
          title: 'Free over ${money(delivery.freeOverMinor!)}',
          text: 'Delivered by the café\'s own drivers within ${delivery.radiusMiles} miles.',
          action: 'Start an order',
          icon: Icons.delivery_dining_rounded,
          dark: true,
          onTap: () => widget.onMenu(breakfast?.id ?? widget.menu.sections.first.id),
        ),
      _Promo(
        badge: 'New',
        title: 'Order together',
        text: 'Share a code, everyone adds their own food, one order to the kitchen.',
        action: 'Start a group',
        icon: Icons.groups_rounded,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GroupPage())),
      ),
      if (burger != null)
        _Promo(
          badge: 'Lunch',
          title: burger.name,
          text: descriptionOf(burger) ?? 'Off the grill.',
          action: 'See lunch',
          item: burger,
          dark: true,
          onTap: () => widget.onMenu(lunch?.id ?? widget.menu.sections.first.id),
        ),
      _Promo(
        badge: 'Club members',
        title: 'Your card, in your pocket',
        text: 'For the club\'s members: your points, and your card for the till.',
        action: 'Open rewards',
        icon: Icons.loyalty_rounded,
        onTap: () => ref.read(customerTabProvider.notifier).go(3),
      ),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
    return Column(
      children: [
        const SizedBox(height: 18),
        SizedBox(
          height: 188 + 50 * (scale - 1),
          child: PageView.builder(
            controller: page,
            padEnds: false,
            itemCount: promos.length,
            onPageChanged: (i) => setState(() => index = i),
            itemBuilder: (_, i) => Padding(
              padding: EdgeInsets.only(left: i == 0 ? 16 : 6, right: 6),
              child: _PromoCard(promo: promos[i]),
            ),
          ),
        ),
        const SizedBox(height: 10),
        ExcludeSemantics(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < promos.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == index ? 22 : 7,
                  height: 7,
                  decoration: BoxDecoration(color: i == index ? Brand.red : Brand.line, borderRadius: BorderRadius.circular(4)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PromoCard extends StatelessWidget {
  const _PromoCard({required this.promo});
  final _Promo promo;
  @override
  Widget build(BuildContext context) {
    final p = promo;
    final fg = Brand.white;
    return Pressable(
      label: '${p.title}. ${p.text}. ${p.action}',
      onTap: p.onTap,
      child: Container(
        decoration: BoxDecoration(color: p.dark ? Brand.black : Brand.red, borderRadius: BorderRadius.circular(24), boxShadow: Brand.shadow),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              flex: 11,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 8, 16),
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Badge2(p.badge, light: !p.dark, dark: false),
                      const SizedBox(height: 8),
                      Text(
                        p.title.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: displayStyle(22, color: fg),
                      ),
                      const SizedBox(height: 4),
                      Flexible(
                        child: Text(
                          p.text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg.withValues(alpha: 0.88), fontSize: 13, height: 1.3),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              p.action,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: fg, fontWeight: FontWeight.w800, decoration: TextDecoration.underline, decorationColor: fg),
                            ),
                          ),
                          Icon(Icons.arrow_forward_rounded, color: fg, size: 18),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 9,
              child: p.item != null
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(0, 14, 14, 14),
                      child: DishImage(item: p.item!, radius: 18),
                    )
                  : Center(
                      child: Container(
                        width: 92,
                        height: 92,
                        decoration: BoxDecoration(color: Brand.white.withValues(alpha: 0.14), shape: BoxShape.circle),
                        child: Icon(p.icon, size: 50, color: Brand.white),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The sections, each with a photo from it.
class _Categories extends StatelessWidget {
  const _Categories({required this.menu, required this.onTap});
  final Menu menu;
  final ValueChanged<int> onTap;

  static IconData _icon(String name) {
    final n = name.toLowerCase();
    if (n.contains('drink') && n.contains('hot')) return Icons.coffee_rounded;
    if (n.contains('drink')) return Icons.local_drink_rounded;
    if (n.contains('dessert')) return Icons.icecream_rounded;
    if (n.contains('snack')) return Icons.cookie_rounded;
    if (n.contains('carvery')) return Icons.restaurant_rounded;
    if (n.contains('kid')) return Icons.child_care_rounded;
    if (n.contains('breakfast')) return Icons.egg_alt_rounded;
    return Icons.lunch_dining_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    return SizedBox(
      height: 118 + 26 * (scale - 1),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: menu.sections.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, i) {
          final s = menu.sections[i];
          final withPhoto = s.items.where((x) => photoFor(x) != null || x.imageUrl != null).firstOrNull;
          return Pressable(
            label: '${s.name}, ${s.items.length} dishes',
            onTap: () => onTap(s.id),
            child: SizedBox(
              width: 80,
              child: Column(
                children: [
                  Container(
                    width: 78,
                    height: 78,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: withPhoto == null ? Brand.black : Brand.white,
                      border: Border.all(color: Brand.red, width: 2.5),
                      boxShadow: Brand.shadow,
                    ),
                    padding: const EdgeInsets.all(3),
                    child: ClipOval(
                      child: withPhoto != null ? DishImage(item: withPhoto, radius: 0) : Icon(_icon(s.name), color: Brand.white, size: 34),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ExcludeSemantics(
                    child: Text(
                      s.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Group orders and collecting at a set time.
class _Together extends ConsumerWidget {
  const _Together({required this.menu});
  final Menu menu;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = ref.watch(groupProvider);
    Widget tile({required IconData icon, required String title, required String text, required VoidCallback onTap, bool red = false}) => Expanded(
      child: Pressable(
        label: '$title. $text',
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: red ? Brand.red : Brand.white,
            borderRadius: BorderRadius.circular(Brand.radius),
            border: red ? null : Border.all(color: Brand.black, width: 1.6),
          ),
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: red ? Brand.white : Brand.red, size: 30),
                const SizedBox(height: 10),
                Text(title.toUpperCase(), style: displayStyle(18, color: red ? Brand.white : Brand.black)),
                const SizedBox(height: 4),
                Text(text, style: TextStyle(color: red ? Brand.white.withValues(alpha: 0.9) : Brand.grey, fontSize: 13, height: 1.3)),
              ],
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            tile(
              icon: Icons.groups_rounded,
              title: group == null ? 'Order together' : 'Your group',
              text: group == null ? 'One basket for the whole table, from everyone\'s phone.' : 'Code ${group.code}. Tap to see who has added what.',
              red: true,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GroupPage())),
            ),
            const SizedBox(width: 12),
            tile(
              icon: Icons.schedule_rounded,
              title: 'Collect later',
              text: menu.venue.collectionOpen ? 'Choose your collection time at checkout.' : 'Collection is not available just now.',
              onTap: () => ref.read(customerTabProvider.notifier).go(1),
            ),
          ],
        ),
      ),
    );
  }
}

class _RewardsTeaser extends ConsumerWidget {
  const _RewardsTeaser({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(loyaltyProvider).value?.card;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Pressable(
        label: card != null ? 'Your rewards: ${card.points} points' : 'Club rewards for members',
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: Brand.black, borderRadius: BorderRadius.circular(Brand.radius)),
          child: ExcludeSemantics(
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(color: Brand.red, shape: BoxShape.circle),
                  child: const Icon(Icons.loyalty_rounded, color: Brand.white),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(card != null ? '${card.points} POINTS' : 'CLUB REWARDS', style: displayStyle(20, color: Brand.white)),
                      const SizedBox(height: 2),
                      Text(
                        card != null
                            ? 'Worth ${money(card.pointsValueMinor)}. Show your card at the till.'
                            : 'Members collect points on every visit. Sign in with your email.',
                        style: TextStyle(color: Brand.white.withValues(alpha: 0.8), fontSize: 13),
                      ),
                    ],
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
}

/// Where the café is and how to reach it.
class _Visit extends StatelessWidget {
  const _Visit({required this.venue});
  final Venue venue;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 26, 16, 16),
    child: Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Brand.white, borderRadius: BorderRadius.circular(Brand.radius), boxShadow: Brand.shadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('VISIT THE CLUBHOUSE', style: displayStyle(18)),
          const SizedBox(height: 10),
          if (venue.address != null) _line(Icons.place_outlined, venue.address!),
          if (venue.hoursEnforced && venue.todayOpen != null) _line(Icons.schedule_rounded, 'Today ${venue.todayOpen} to ${venue.todayClose}'),
          if (venue.phone != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              // Wraps at large text sizes, unlike a button's one-line label.
              child: Semantics(
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(40),
                  onTap: () => launchUrl(Uri(scheme: 'tel', path: venue.phone!.replaceAll(' ', ''))),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(40),
                      border: Border.all(color: Brand.black, width: 1.6),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.call_rounded, size: 20, color: Brand.red),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('Call ${venue.phone}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _line(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: Brand.red),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
      ],
    ),
  );
}
