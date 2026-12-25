import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/account.dart';
import '../data/local.dart';
import '../data/models.dart';
import '../data/orders.dart';
import 'adaptive.dart';
import 'order_page.dart';

/// The orders placed from this phone, newest first, then the others on the
/// account. In a phone-sized or upright window each opens its live page; in a
/// window with room for two panes it shows beside the list.
class OrdersTab extends ConsumerStatefulWidget {
  const OrdersTab({super.key});

  @override
  ConsumerState<OrdersTab> createState() => _OrdersTabState();
}

class _OrdersTabState extends ConsumerState<OrdersTab> {
  static const double _listWidth = 360;

  /// The order the person picked beside the list, and which order was this
  /// device's newest at the time: once they place another, that one is what
  /// they come here for, so the old pick no longer counts.
  ({String id, String? newest})? _picked;

  /// The pane has been on screen. Until then it is not built, so a phone, or
  /// an iPad still on Home, never fetches an order nobody has asked for.
  bool _paneUsed = false;

  void _open(String id, {required bool split, required String? newest}) {
    if (!split) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OrderPage(publicId: id)));
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _picked = (id: id, newest: newest));
  }

  void _backToList() => setState(() => _picked = null);

  @override
  Widget build(BuildContext context) {
    final orders = ref.watch(myOrdersProvider).value ?? const <MyOrder>[];
    final signedIn = ref.watch(sessionProvider).value?.signedIn ?? false;
    final onAccount = ref.watch(accountOrdersProvider).value ?? const <AccountOrder>[];
    final here = {for (final o in orders) o.publicId};
    // Orders on the account placed from another phone.
    final elsewhere = [
      for (final o in onAccount)
        if (!here.contains(o.publicId)) o,
    ];

    final split = Fit.of(context) == WindowSize.expanded;
    final newest = orders.firstOrNull?.publicId;
    final known = {...here, for (final o in elsewhere) o.publicId};
    final picked = _picked != null && _picked!.newest == newest && known.contains(_picked!.id) ? _picked!.id : null;
    final shown = picked ?? _byDefault(orders, onAccount);
    // Picked beside the list, then the window got narrower: the order stays
    // on screen, alone, with a way back to the list.
    final alone = !split && picked != null;
    final showing = Visibility.of(context);
    if (showing && split) _paneUsed = true;

    return PopScope(
      // Android's back does what "Back to orders" does.
      canPop: !(alone && showing),
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _backToList();
      },
      // The list and the pane are always both here, one hidden when there is
      // no room for it, so a resize never loses where either was scrolled to.
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: split ? _listWidth : null,
            right: split ? null : 0,
            child: Visibility(
              visible: !alone,
              maintainState: true,
              child: FocusTraversalGroup(
                child: _list(orders, elsewhere, signedIn: signedIn, split: split, shown: shown, newest: newest),
              ),
            ),
          ),
          Positioned(
            left: split ? _listWidth : 0,
            top: 0,
            right: 0,
            bottom: 0,
            child: Visibility(
              visible: split || alone,
              maintainState: true,
              child: FocusTraversalGroup(
                child: _pane(shown, alone: alone, split: split),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(
    List<MyOrder> orders,
    List<AccountOrder> elsewhere, {
    required bool signedIn,
    required bool split,
    required String? shown,
    required String? newest,
  }) {
    final wide = Fit.of(context).wide;
    // Under the list: the floating tab bar on a phone, nothing beside the rail.
    final below = wide ? MediaQuery.paddingOf(context).bottom + 32 : 120.0;
    // A window this wide is no phone's.
    final device = wide ? 'device' : 'phone';
    void open(String id) => _open(id, split: split, newest: newest);
    return SafeArea(
      bottom: false,
      right: !split,
      child: LayoutBuilder(
        builder: (context, box) {
          final side = !wide || split ? 20.0 : max(32.0, (box.maxWidth - Fit.form) / 2);
          return ListView(
            padding: EdgeInsets.fromLTRB(side, wide ? 28 : 20, side, below),
            children: [
              Semantics(header: true, child: Text('Orders', style: Drop.display(30))),
              const SizedBox(height: 6),
              Text(
                signedIn ? 'Orders on this $device and on your account.' : 'Orders placed on this $device.',
                style: const TextStyle(color: Drop.soft),
              ),
              const SizedBox(height: 18),
              if (orders.isEmpty && elsewhere.isEmpty)
                const _NoOrders()
              else
                for (final o in orders)
                  _Row(
                    id: o.publicId,
                    selected: split ? o.publicId == shown : null,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(17),
                      onTap: () => open(o.publicId),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(color: const Color(0x1FA5C715), borderRadius: BorderRadius.circular(14)),
                              child: Icon(o.delivery ? Icons.delivery_dining_rounded : Icons.shopping_bag_outlined, color: Drop.lime),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(o.restaurant, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${o.delivery ? 'Delivery' : 'Collection'} · ${o.when} · ${money(o.totalPence)}',
                                    style: const TextStyle(color: Drop.soft, fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded, color: Drop.soft),
                          ],
                        ),
                      ),
                    ),
                  ),
              if (elsewhere.isNotEmpty) ...[
                const SizedBox(height: 14),
                Semantics(
                  header: true,
                  child: const Text(
                    'ON YOUR ACCOUNT',
                    style: TextStyle(color: Drop.soft, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 10),
                for (final o in elsewhere)
                  _Row(
                    id: o.publicId,
                    selected: split ? o.publicId == shown : null,
                    child: ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
                      leading: const Icon(Icons.receipt_long_outlined, color: Drop.lime),
                      title: Text(o.restaurant, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(
                        '${o.placedAt.day}/${o.placedAt.month} · ${money(o.totalPence)} · ${_status(o.status)}',
                        style: const TextStyle(color: Drop.soft, fontSize: 13),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded, color: Drop.soft),
                      onTap: () => open(o.publicId),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _pane(String? shown, {required bool alone, required bool split}) => DecoratedBox(
    decoration: BoxDecoration(
      border: split ? const Border(left: BorderSide(color: Drop.line)) : null,
    ),
    child: SafeArea(
      bottom: false,
      child: Column(
        children: [
          if (alone) _BackToOrders(onTap: _backToList) else const SizedBox.shrink(),
          Expanded(
            child: !_paneUsed
                ? const SizedBox.shrink()
                : shown == null
                ? const _NothingToShow()
                // Another order is another page: it starts afresh.
                : OrderPage(key: ValueKey(shown), publicId: shown, embedded: true),
          ),
        ],
      ),
    ),
  );
}

/// What the pane shows until the person picks an order: the newest that looks
/// under way, else the newest. Only the account knows how an order ended; one
/// placed as a guest counts as under way while it is recent.
String? _byDefault(List<MyOrder> mine, List<AccountOrder> onAccount) {
  final status = {for (final o in onAccount) o.publicId: o.status};
  final all = [
    for (final o in mine) (id: o.publicId, at: o.placedAt),
    for (final o in onAccount)
      if (!mine.any((m) => m.publicId == o.publicId)) (id: o.publicId, at: o.placedAt),
  ]..sort((a, b) => b.at.compareTo(a.at));
  final recent = DateTime.now().subtract(const Duration(hours: 12));
  final underWay = all.where((o) => o.at.isAfter(recent) && !const {'served', 'rejected', 'cancelled'}.contains(status[o.id]));
  return (underWay.firstOrNull ?? all.firstOrNull)?.id;
}

/// One order's card in the list. [selected] marks the one in the pane beside
/// it; null when there is no pane.
class _Row extends StatelessWidget {
  const _Row({required this.id, required this.selected, required this.child});

  final String id;
  final bool? selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final on = selected ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        selected: selected,
        child: Material(
          key: Key('order-$id'),
          color: on ? Color.alphaBlend(const Color(0x24A5C715), Drop.card) : Drop.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: on ? Drop.lime : Drop.line),
          ),
          // Inside the line, not over it.
          child: Padding(padding: const EdgeInsets.all(1), child: child),
        ),
      ),
    );
  }
}

class _NoOrders extends StatelessWidget {
  const _NoOrders();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Drop.card,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Drop.line),
    ),
    child: Column(
      children: [
        Image.asset('assets/brand/scooter.png', height: 90, excludeFromSemantics: true),
        const SizedBox(height: 10),
        Text('No orders yet', style: Drop.display(20)),
        const SizedBox(height: 4),
        const Text(
          'Your orders and their live progress will show here.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Drop.soft),
        ),
      ],
    ),
  );
}

/// The pane with no order to show in it.
class _NothingToShow extends StatelessWidget {
  const _NothingToShow();

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.all(32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: const Column(
          children: [
            Icon(Icons.receipt_long_outlined, size: 40, color: Color(0xFF5E5E57)),
            SizedBox(height: 14),
            Text(
              'The order you choose shows here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Drop.soft, height: 1.4),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Over an order picked beside the list, once there is no room for the list.
class _BackToOrders extends StatelessWidget {
  const _BackToOrders({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // The arrow stands over the left edge of the order under it, which is
    // centred and at most Fit.form wide.
    builder: (context, box) => Container(
      width: double.infinity,
      alignment: Alignment.centerLeft,
      padding: EdgeInsets.fromLTRB(max(20.0, (box.maxWidth - Fit.form) / 2) - 12, 4, 8, 0),
      child: TextButton.icon(
        key: const Key('back-to-orders'),
        onPressed: onTap,
        icon: const Icon(Icons.arrow_back_rounded, size: 20),
        label: const Text('Back to orders'),
        style: TextButton.styleFrom(
          foregroundColor: Drop.white,
          minimumSize: const Size(44, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
    ),
  );
}

String _status(String s) => switch (s) {
  'placed' => 'Sent',
  'accepted' => 'Being made',
  'ready' => 'Ready',
  'served' => 'Done',
  'rejected' => 'Not accepted',
  'cancelled' => 'Cancelled',
  'awaiting_payment' => 'Waiting for payment',
  _ => s,
};
