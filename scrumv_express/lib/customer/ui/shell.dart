import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../state/basket.dart';
import '../state/extras.dart';
import 'account_page.dart';
import 'basket_page.dart';
import 'home_page.dart';
import 'menu_page.dart';
import 'orders_tab.dart';
import 'rewards_page.dart';
import 'track_page.dart';

/// Customer mode: Home, Menu, Orders, Rewards and Account along the bottom,
/// the basket floating above them, and alerts as orders move on.
class CustomerShell extends ConsumerStatefulWidget {
  const CustomerShell({super.key, this.onSwitchMode});
  final VoidCallback? onSwitchMode;

  @override
  ConsumerState<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends ConsumerState<CustomerShell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(orderWatchProvider.notifier).pause(state != AppLifecycleState.resumed);
  }

  static const _tabs = [
    (icon: Icons.home_outlined, on: Icons.home_rounded, label: 'Home'),
    (icon: Icons.restaurant_menu_outlined, on: Icons.restaurant_menu_rounded, label: 'Menu'),
    (icon: Icons.receipt_long_outlined, on: Icons.receipt_long_rounded, label: 'Orders'),
    (icon: Icons.loyalty_outlined, on: Icons.loyalty_rounded, label: 'Rewards'),
    (icon: Icons.person_outline_rounded, on: Icons.person_rounded, label: 'Account'),
  ];

  Widget _page(int i) => switch (i) {
    0 => const HomePage(),
    1 => const MenuPage(),
    2 => const OrdersTab(),
    3 => const RewardsPage(),
    _ => AccountPage(onSwitchMode: widget.onSwitchMode),
  };

  void _alert(OrderAlert a) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentMaterialBanner()
      ..showMaterialBanner(
        MaterialBanner(
          backgroundColor: Brand.black,
          leading: const CircleAvatar(
            backgroundColor: Brand.red,
            child: Icon(Icons.notifications_active_rounded, color: Brand.white),
          ),
          content: Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  a.title,
                  style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w800, fontSize: 15),
                ),
                Text(a.body, style: TextStyle(color: Brand.white.withValues(alpha: 0.85))),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                messenger.hideCurrentMaterialBanner();
                ref.read(orderWatchProvider.notifier).dismiss();
              },
              child: const Text('Dismiss', style: TextStyle(color: Brand.white)),
            ),
            TextButton(
              onPressed: () {
                messenger.hideCurrentMaterialBanner();
                ref.read(orderWatchProvider.notifier).dismiss();
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrackPage(publicId: a.publicId)));
              },
              child: const Text('View'),
            ),
          ],
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(customerTabProvider);
    final count = ref.watch(basketCountProvider);
    final total = ref.watch(basketTotalProvider);
    final group = ref.watch(groupProvider);
    ref.listen<OrderAlert?>(orderWatchProvider, (_, a) {
      if (a != null) _alert(a);
    });
    final showBasket = count > 0 && tab < 2;
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) ref.read(customerTabProvider.notifier).go(0);
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
                child: KeyedSubtree(key: ValueKey(tab), child: _page(tab)),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: AnimatedSlide(
                offset: showBasket ? Offset.zero : const Offset(0, 1.6),
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutBack,
                child: AnimatedOpacity(
                  opacity: showBasket ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: IgnorePointer(
                    ignoring: !showBasket,
                    child: _BasketBar(
                      count: count,
                      total: total,
                      group: group?.code,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => BasketPage(group: group?.host ?? false))),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: [BoxShadow(color: Brand.black.withValues(alpha: 0.06), blurRadius: 16, offset: const Offset(0, -4))],
          ),
          child: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) {
              HapticFeedback.selectionClick();
              ref.read(customerTabProvider.notifier).go(i);
            },
            destinations: [for (final t in _tabs) NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.on), label: t.label)],
          ),
        ),
      ),
    );
  }
}

class _BasketBar extends StatelessWidget {
  const _BasketBar({required this.count, required this.total, required this.onTap, this.group});
  final int count;
  final int total;
  final String? group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Brand.red,
    elevation: 8,
    shadowColor: Brand.red.withValues(alpha: 0.5),
    shape: const StadiumBorder(),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 20, 10),
        child: Row(
          children: [
            TweenAnimationBuilder<double>(
              key: ValueKey(count),
              tween: Tween(begin: 1.35, end: 1),
              duration: const Duration(milliseconds: 380),
              curve: Curves.elasticOut,
              builder: (_, s, child) => Transform.scale(scale: s, child: child),
              child: CircleAvatar(
                radius: 17,
                backgroundColor: Brand.white,
                child: Text(
                  '$count',
                  style: const TextStyle(color: Brand.red, fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                group == null ? 'View basket' : 'Group $group · View basket',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
            Text(money(total), style: displayStyle(19, color: Brand.white)),
          ],
        ),
      ),
    ),
  );
}
