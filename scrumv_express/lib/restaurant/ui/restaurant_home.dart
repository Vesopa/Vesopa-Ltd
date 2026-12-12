import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets.dart';
import '../state/staff_state.dart';
import 'jobs_page.dart';
import 'menu_stock_page.dart';
import 'orders_page.dart';
import 'sales_page.dart';
import 'settings_page.dart';
import 'signin_page.dart';

/// Restaurant mode: signed out, the Vesopa sign-in; signed in, the tabs this
/// person's role allows.
class RestaurantMode extends ConsumerWidget {
  const RestaurantMode({super.key, required this.onSwitchMode});
  final VoidCallback onSwitchMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(staffProvider);
    return session.when(
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: ErrorPanel(error: e, onRetry: () => ref.invalidate(staffProvider))),
      data: (s) => s.signedIn ? RestaurantHome(onSwitchMode: onSwitchMode) : StaffSignInPage(onSwitchMode: onSwitchMode),
    );
  }
}

class _Tab {
  const _Tab(this.label, this.icon, this.page);
  final String label;
  final IconData icon;
  final Widget page;
}

class RestaurantHome extends ConsumerStatefulWidget {
  const RestaurantHome({super.key, required this.onSwitchMode});
  final VoidCallback onSwitchMode;
  @override
  ConsumerState<RestaurantHome> createState() => _RestaurantHomeState();
}

class _RestaurantHomeState extends ConsumerState<RestaurantHome> {
  int index = 0;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(staffProvider).value!.me!;
    final tabs = <_Tab>[
      if (me.manage) const _Tab('Orders', Icons.receipt_long_rounded, OrdersPage()),
      if (me.drive) const _Tab('My deliveries', Icons.delivery_dining_rounded, JobsPage()),
      if (me.manage) const _Tab('Menu & stock', Icons.inventory_2_outlined, MenuStockPage()),
      if (me.manage) const _Tab('Sales', Icons.bar_chart_rounded, SalesPage()),
      if (me.manage) const _Tab('Settings', Icons.tune_rounded, SettingsPage()),
    ];
    if (!me.manage) {
      // A driver's only screen, with their way out.
      return Scaffold(
        body: tabs.single.page,
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(child: Text(me.name, overflow: TextOverflow.ellipsis)),
              TextButton(onPressed: widget.onSwitchMode, child: const Text('Order food')),
              TextButton(onPressed: () => ref.read(staffProvider.notifier).signOut(), child: const Text('Sign out')),
            ]),
          ),
        ),
      );
    }
    final i = index.clamp(0, tabs.length - 1);
    return Scaffold(
      // Only the tab on screen is built, so only it asks the server.
      body: KeyedSubtree(key: ValueKey(tabs[i].label), child: tabs[i].page),
      bottomNavigationBar: NavigationBar(
        selectedIndex: i,
        onDestinationSelected: (v) => setState(() => index = v),
        destinations: [for (final t in tabs) NavigationDestination(icon: Icon(t.icon), label: t.label)],
      ),
    );
  }
}
