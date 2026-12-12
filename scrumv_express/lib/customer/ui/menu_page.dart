import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/models.dart';
import '../state/basket.dart';
import '../state/customer_state.dart';
import 'account_page.dart';
import 'basket_page.dart';
import 'item_sheet.dart';

/// Customer mode's home: the café's menu, and the basket.
class MenuPage extends ConsumerStatefulWidget {
  const MenuPage({super.key, this.onSwitchMode});
  final VoidCallback? onSwitchMode;

  @override
  ConsumerState<MenuPage> createState() => _MenuPageState();
}

class _MenuPageState extends ConsumerState<MenuPage> {
  String query = '';

  Future<void> refresh() async {
    ref.invalidate(menuProvider);
    ref.invalidate(deliveryInfoProvider);
    try {
      final menu = await ref.read(menuProvider.future);
      final gone = ref.read(basketProvider.notifier).reconcile(menu);
      if (gone.isNotEmpty && mounted) {
        showMessage(context, 'No longer available, taken out of your basket: ${gone.join(', ')}.');
      }
    } catch (_) {}
  }

  String? imageOf(MenuItem i) => i.imageUrl == null ? null : ref.read(configProvider).absolute(i.imageUrl!).toString();

  Future<void> open(MenuItem item) async {
    if (!item.canOrder) return;
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      builder: (_) => ItemSheet(item: item, imageUrl: imageOf(item)),
    );
    if (added == true && mounted) showMessage(context, '${item.name} added to your basket.');
  }

  @override
  Widget build(BuildContext context) {
    final menu = ref.watch(menuProvider);
    final count = ref.watch(basketCountProvider);
    final total = ref.watch(basketTotalProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scrum V Express'),
        actions: [
          IconButton(
            tooltip: 'Your account and orders',
            icon: const Icon(Icons.person_outline_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountPage())),
          ),
          if (widget.onSwitchMode != null)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (_) => widget.onSwitchMode!(),
              itemBuilder: (_) => const [PopupMenuItem(value: 'staff', child: Text('Café team sign-in'))],
            ),
        ],
      ),
      body: menu.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorPanel(error: e, onRetry: refresh),
        data: (m) => RefreshIndicator(
          onRefresh: refresh,
          child: _MenuList(
            menu: m,
            query: query,
            onQuery: (q) => setState(() => query = q),
            onOpen: open,
            imageOf: imageOf,
          ),
        ),
      ),
      bottomNavigationBar: count == 0
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BasketPage())),
                  child: Row(children: [
                    CircleAvatar(radius: 13, backgroundColor: Brand.cream, child: Text('$count', style: const TextStyle(color: Brand.black, fontSize: 13, fontWeight: FontWeight.w700))),
                    const SizedBox(width: 12),
                    const Expanded(child: Text('View basket')),
                    Text(money(total)),
                  ]),
                ),
              ),
            ),
    );
  }
}

class _MenuList extends ConsumerWidget {
  const _MenuList({required this.menu, required this.query, required this.onQuery, required this.onOpen, required this.imageOf});
  final Menu menu;
  final String query;
  final ValueChanged<String> onQuery;
  final ValueChanged<MenuItem> onOpen;
  final String? Function(MenuItem) imageOf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = query.trim().toLowerCase();
    final sections = menu.sections
        .map((s) => MenuSection(
              id: s.id,
              name: s.name,
              blurb: s.blurb,
              items: q.isEmpty ? s.items : s.items.where((i) => i.name.toLowerCase().contains(q) || (i.description ?? '').toLowerCase().contains(q)).toList(),
            ))
        .where((s) => s.items.isNotEmpty)
        .toList();
    final delivery = ref.watch(deliveryInfoProvider);
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(child: _Header(venue: menu.venue, delivery: delivery.value)),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            onChanged: onQuery,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search the menu', isDense: true),
          ),
        ),
      ),
      if (sections.isEmpty)
        const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('Nothing on the menu matches that.')))
      else
        for (final s in sections) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Semantics(header: true, child: Text(s.name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            ),
          ),
          SliverList.separated(
            itemCount: s.items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _ItemTile(item: s.items[i], image: imageOf(s.items[i]), onTap: () => onOpen(s.items[i])),
            ),
          ),
        ],
      const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.fromLTRB(16, 28, 16, 24), child: PoweredBy())),
    ]);
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.venue, this.delivery});
  final Venue venue;
  final DeliveryInfo? delivery;

  @override
  Widget build(BuildContext context) {
    final closed = !venue.orderingOpen || !venue.isOpen;
    return Container(
      color: Brand.black,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Scrum V Café & Bistro', style: TextStyle(color: Brand.cream, fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              closed
                  ? (venue.closedMessage ?? (venue.opensAt != null ? 'Closed now. Opens ${venue.opensAt}.' : 'Not taking orders just now.'))
                  : delivery != null && delivery!.available
                      ? 'Delivery in about ${delivery!.minutes} min · collection in about ${venue.collectionMinutes} min'
                      : venue.collectionOpen
                          ? 'Collection in about ${venue.collectionMinutes} min'
                          : 'Order online',
              style: TextStyle(color: Brand.cream.withValues(alpha: 0.85)),
            ),
            if (delivery != null && delivery!.available) ...[
              const SizedBox(height: 6),
              Text(
                'Delivery ${delivery!.feeMinor == 0 ? 'free' : money(delivery!.feeMinor)}'
                '${delivery!.freeOverMinor != null && delivery!.feeMinor > 0 ? ', free over ${money(delivery!.freeOverMinor!)}' : ''}'
                ' · within ${delivery!.radiusMiles} miles',
                style: const TextStyle(color: Brand.latte, fontWeight: FontWeight.w600),
              ),
            ],
            if (venue.notice != null) ...[
              const SizedBox(height: 8),
              Text(venue.notice!, style: const TextStyle(color: Brand.cream)),
            ],
            if (venue.phone != null) ...[
              const SizedBox(height: 8),
              // Wraps at large text sizes, unlike a button's one-line label.
              Semantics(
                button: true,
                child: InkWell(
                  onTap: () => launchUrl(Uri(scheme: 'tel', path: venue.phone!.replaceAll(' ', ''))),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      const Icon(Icons.call_rounded, size: 18, color: Brand.cream),
                      const SizedBox(width: 6),
                      Expanded(child: Text('Call ${venue.phone}', style: const TextStyle(color: Brand.cream, fontWeight: FontWeight.w600))),
                    ]),
                  ),
                ),
              ),
            ],
          ]),
        ),
        const SizedBox(width: 12),
        ExcludeSemantics(child: Image.asset('assets/brand/cup.webp', width: MediaQuery.sizeOf(context).width < 380 ? 76 : 110)),
      ]),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.image, required this.onTap});
  final MenuItem item;
  final String? image;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final unavailable = !item.canOrder;
    return Opacity(
      opacity: unavailable ? 0.55 : 1,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: unavailable ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(item.name, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  if (item.description != null) ...[
                    const SizedBox(height: 4),
                    Text(item.description!, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodyMedium?.copyWith(color: Colors.black54)),
                  ],
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(money(item.priceMinor), style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    if (unavailable)
                      const Text('Sold out', style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))
                    else if (item.left != null)
                      Text('Only ${item.left} left', style: const TextStyle(color: Brand.crema, fontWeight: FontWeight.w600)),
                  ]),
                ]),
              ),
              if (image != null) ...[
                const SizedBox(width: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(image!, width: 88, height: 88, fit: BoxFit.cover,
                      semanticLabel: item.name, errorBuilder: (_, _, _) => const SizedBox(width: 88, height: 88)),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
