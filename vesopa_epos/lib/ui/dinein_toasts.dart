/// Orders arriving, as notifications that slide in from the side.
///
/// WHY NOT A BADGE
///
/// A badge is a number that waits to be noticed. That is the right shape for
/// "the printer is offline" — a state, true until somebody deals with it — and
/// the wrong shape for an order from a table, which is a *thing that just
/// happened* with somebody sitting down waiting for it. A clerk facing a
/// counter does not scan the top bar between customers, and the badge sat there
/// counting while the food went uncooked.
///
/// So an order announces itself the way the operating system announces
/// anything: it comes in from the edge of the screen, it says what it is, it
/// carries the two buttons that answer it, and it goes away again.
///
/// THEY STACK
///
/// Because a Friday brings three at once. Newest at the top, oldest sliding
/// down, and past [_maxVisible] the rest are a single line saying how many are
/// behind — which opens the full list rather than trying to show it.
///
/// THEY DO NOT TIME OUT
///
/// Deliberately, and this is where they part company with a Windows toast. A
/// notification about an email can afford to disappear; one about food somebody
/// has ordered and is waiting for cannot. It stays until it is accepted,
/// refused, or explicitly put aside — and putting it aside leaves it in the
/// list under Functions rather than throwing it away.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../main.dart' show notificationsProvider, brandingProvider, sessionProvider;
import '../printing/print_service.dart';
import '../printing/receipt_builder.dart';
import 'printers_page.dart' show printerSettingsProvider;
import '../data/dinein_orders.dart';
import '../data/express_orders.dart';
import '../data/kitchen_print_queue.dart';
import '../data/notifications.dart';
import '../data/order_alerts.dart';
import '../data/till_activity_toasts.dart' show tillActivityToastsProvider;
import 'dinein_actions.dart';
import 'dinein_sheet.dart' show showDineInOrders;
import 'theme.dart';
import 'widgets/basket_panel.dart' show money;
import 'package:vesopa_epos/l10n/tr.dart';

/// Wrap the whole till in this, once.
///
/// A Stack rather than an Overlay entry: the toasts belong to the shell, live
/// exactly as long as it does, and never need to outlive a route. An
/// OverlayEntry would need creating, updating and disposing by hand for
/// something that is simply "draw this above the page".
class DineInToastLayer extends ConsumerWidget {
  const DineInToastLayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    /*
     * Auto-accept, if the venue has asked for it.
     *
     * Hooked here rather than inside the toast stack below, and that is the
     * point of putting it in this widget: the stack is not built at all on a
     * terminal whose notifications are set to go somewhere else, and a venue
     * that had turned toasts off would have found auto-accept silently doing
     * nothing.
     *
     * `ref.listen` rather than a timer of its own. The orders list already
     * refreshes on the socket push and on its own thirty-second poll, so
     * following it costs nothing and fires at exactly the two moments an order
     * can appear.
     */
    ref.listen(dineInOrdersProvider, (_, _) {
      unawaited(autoAcceptWaiting(ref));
    });

    // Kiosk tickets for this till's kitchen printers. Here for the same reason
    // as auto-accept: a till set to show no notifications still has printers,
    // and a kitchen that gets no kiosk tickets because somebody turned the
    // cards off is the bug this exists to fix.
    ref.watch(expressKitchenPrinterProvider);
    ref.watch(goKitchenPrinterProvider);

    // Windows notifications for other tills' sales and refunds
    // (data/till_activity_toasts.dart). Here, above the early return below,
    // for the same reason as the printers: a till that hides the order cards
    // may still want to hear that £40 has just been refunded. Does nothing
    // off Windows.
    ref.watch(tillActivityToastsProvider);

    final where = ref.watch(orderAlertsProvider);
    if (!where.showsToasts) return child;

    return Stack(
      children: [
        child,
        const Positioned(
          top: 0,
          right: 0,
          bottom: 0,
          width: 400,
          child: _ToastStack(),
        ),
      ],
    );
  }
}

class _ToastStack extends ConsumerStatefulWidget {
  const _ToastStack();

  @override
  ConsumerState<_ToastStack> createState() => _ToastStackState();
}

class _ToastStackState extends ConsumerState<_ToastStack> {
  /// The orders somebody has put aside on this terminal.
  ///
  /// Terminal-local and not remembered across a restart, on purpose: putting a
  /// notification aside means "I have seen it, stop showing me" and not "this
  /// order is dealt with". The order is still waiting, still in the list, and
  /// still on the till next door.
  final _setAside = <int>{};

  /// How many stay on screen before the rest become a single line.
  static const _maxVisible = 3;

  /// Orders being acted on, so a second press cannot start a second accept.
  final _busy = <int>{};

  /// Every order this terminal has already announced.
  ///
  /// So the chime sounds once, when an order arrives, and not again on every
  /// thirty-second refresh that finds it still sitting there. Kept for the life
  /// of the shell, which is the life of the till.
  final _announced = <int>{};

  /// Re-chimes while an order is still waiting, when "keep sounding" is on.
  Timer? _insistent;

  /// The same three, for kiosk orders. Their ids are another table's, so they
  /// are kept apart from the dine-in ones rather than mixed into one set.
  final _expressSetAside = <int>{};
  final _expressBusy = <int>{};
  final _expressAnnounced = <int>{};
  bool _expressRead = false;

  /// Announce kiosk orders that have just been paid, once each.
  void _chimeForNewExpress(List<ExpressOrder> orders) {
    final fresh = [
      for (final order in orders)
        if (order.isPaid && !_expressAnnounced.contains(order.id)) order,
    ];
    final first = !_expressRead;
    _expressRead = true;
    _expressAnnounced.addAll(fresh.map((o) => o.id));
    // Not on the first read after a restart, for the same reason as above.
    if (fresh.isEmpty || first) return;

    final notifications = ref.read(notificationsProvider)
      ..local = NotifyLocal(
        enabled: ref.read(orderAlertsProvider) != OrderAlerts.off,
        sound: ref.read(orderChimeProvider),
      );
    final newest = fresh.last;
    unawaited(
      notifications.show(
        NotifyKind.expressOrder,
        // "New order · Kiosk 42 · £12.50", as the back office words it.
        title: tr('New order · Kiosk {0} · {1}', [newest.number, money(newest.totalMinor)]),
        body: fresh.length > 1
            ? tr('{0} kiosk orders paid', [fresh.length])
            : '${newest.orderTypeLabel} · ${newest.itemCount} '
                  '${newest.itemCount == 1 ? 'item' : 'items'}',
      ),
    );

    if (!ref.read(orderChimeProvider)) return;
    unawaited(SystemSound.play(SystemSoundType.alert));
  }

  /// Make the noise, once, for anything new.
  ///
  /// The system alert rather than a sound of our own: it is what this machine
  /// already uses for everything else, the venue has already set its volume in
  /// Windows, and it needs no audio package and no asset to ship.
  void _chimeForNew(List<DineInOrder> waiting) {
    final fresh = [
      for (final order in waiting)
        if (!_announced.contains(order.id)) order.id,
    ];
    if (fresh.isEmpty) return;

    final first = _announced.isEmpty;
    _announced.addAll(fresh);

    // Not on the first read after a restart. A till started at nine in the
    // morning with four orders already waiting should not open with four
    // chimes, none of which just happened.
    if (first) return;

    // A Windows toast as well as the card that slid in.
    //
    // Not instead of: the card carries Accept and Cancel and does not go away,
    // which is what somebody looking at the till needs. The toast is for the
    // clerk who has this window minimised behind a stock count or the back
    // office — the only one of the two that reaches somebody who is not
    // looking at the till. Whether it appears at all is the back office's
    // decision AND this terminal's; see data/notifications.dart.
    final notifications = ref.read(notificationsProvider)
      ..local = NotifyLocal(
        enabled: ref.read(orderAlertsProvider) != OrderAlerts.off,
        sound: ref.read(orderChimeProvider),
      );
    final newest = waiting.firstWhere((o) => fresh.contains(o.id));
    unawaited(
      notifications.show(
        NotifyKind.dineInOrder,
        // "New order · Table 3 · £12.50", as the back office words it.
        title: newest.tableLabel.isEmpty
            ? tr('New order · {0}', [money(newest.totalMinor)])
            : tr('New order · {0} · {1}', [newest.tableLabel, money(newest.totalMinor)]),
        body: fresh.length > 1
            ? tr('{0} orders waiting to be accepted', [fresh.length])
            : '${newest.itemCount} '
                  '${newest.itemCount == 1 ? 'item' : 'items'}',
      ),
    );

    // Print a slip for each genuinely new order, when the venue wants paper.
    if (ref.read(orderArrivalPrintProvider)) {
      for (final order in waiting) {
        if (fresh.contains(order.id)) unawaited(_printArrival(order));
      }
    }

    if (!ref.read(orderChimeProvider)) return;
    _beep();

    // Keep sounding every 18 seconds until nothing is waiting, when the venue
    // asked for it — for a kitchen that cannot watch the till.
    if (ref.read(orderChimeRepeatProvider)) {
      _insistent?.cancel();
      _insistent = Timer.periodic(const Duration(seconds: 18), (t) {
        final stillWaiting = (ref.read(dineInOrdersProvider).value ?? const <DineInOrder>[])
            .any((o) => o.isWaiting && !_setAside.contains(o.id));
        if (!stillWaiting || !ref.read(orderChimeProvider) || !ref.read(orderChimeRepeatProvider)) {
          t.cancel();
          return;
        }
        _beep();
      });
    }
  }

  @override
  void dispose() {
    _insistent?.cancel();
    super.dispose();
  }

  /// The alert noise: three quick beeps, which carries across a kitchen in a
  /// way the single system beep did not (Pontardawe RFC, 2026-10-22).
  void _beep() {
    for (var i = 0; i < 3; i++) {
      Future<void>.delayed(Duration(milliseconds: 220 * i), () {
        unawaited(SystemSound.play(SystemSoundType.alert));
      });
    }
  }

  /// Print a short arrival slip for [order], best effort.
  Future<void> _printArrival(DineInOrder order) async {
    try {
      final printers = await ref.read(printerSettingsProvider.future);
      if (printers.receiptPrinter == null) return;
      final branding = ref.read(brandingProvider);
      final service = PrintService(
        await ReceiptBuilder.create(paperWidthMm: printers.receiptWidthMm),
        PrinterSetup(
          printers: printers,
          shopName: branding.venueName.isNotEmpty
              ? branding.venueName
              : ref.read(sessionProvider).venueName,
          footer: branding.footerMessage,
          logo: null,
        ),
      );
      await service.printDineInArrival(
        where: order.isKioskCounter
            ? tr('Counter order')
            : (order.tableLabel.isEmpty ? tr('A table') : order.tableLabel),
        items: [
          for (final line in order.dishes) (qty: line.qty, name: line.name),
        ],
        totalMinor: order.totalMinor,
        note: order.note,
        customer: order.customerName,
        collection: order.kioskNumber?.toString(),
        at: order.placedAt,
      );
    } catch (_) {
      // A printer that will not print must never hold up the chime or the card.
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders =
        ref.watch(dineInOrdersProvider).value ?? const <DineInOrder>[];
    final waiting = [
      for (final order in orders)
        if (order.isWaiting && !_setAside.contains(order.id)) order,
    ]..sort((a, b) => b.placedAt.compareTo(a.placedAt));

    _chimeForNew(waiting);

    final feed = ref.watch(expressOrdersProvider).value ?? ExpressFeed.none;
    _chimeForNewExpress(feed.announced);
    final kiosk = [
      for (final order in feed.announced)
        if (!_expressSetAside.contains(order.id)) order,
    ]..sort((a, b) => b.paidAt.compareTo(a.paidAt));

    if (waiting.isEmpty && kiosk.isEmpty) return const SizedBox.shrink();

    // Dine-in first: those are waiting on somebody to press Accept before any
    // food is cooked, where a kiosk order is already paid and in the kitchen.
    final shown = waiting.take(_maxVisible).toList();
    final shownKiosk = kiosk.take(_maxVisible - shown.length).toList();
    final hidden = waiting.length - shown.length;
    final hiddenKiosk = kiosk.length - shownKiosk.length;

    return SafeArea(
      child: Padding(
        // Clear of the top bar. Starting at the very top put the first
        // notification over Sign Off and the page selector — the two controls a
        // clerk needs *while* deciding what to do about the order it is
        // covering. 84 clears a two-row programmed bar; on a section with the
        // plain 46px bar the notifications simply hang a little lower, which
        // nobody minds.
        padding: const EdgeInsets.fromLTRB(12, 84, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final order in shown)
              _Toast(
                key: ValueKey(order.id),
                order: order,
                busy: _busy.contains(order.id),
                onAccept: () => unawaited(_accept(order)),
                onRefuse: () => unawaited(_refuse(order)),
                onSetAside: () => setState(() => _setAside.add(order.id)),
              ),
            for (final order in shownKiosk)
              ExpressToast(
                key: ValueKey('express-${order.id}'),
                order: order,
                busy: _expressBusy.contains(order.id),
                onMove: (action) => unawaited(_moveExpress(order, action)),
                onSetAside: () =>
                    setState(() => _expressSetAside.add(order.id)),
              ),
            if (hidden > 0) _MoreLine(count: hidden),
            if (hiddenKiosk > 0) _MoreKioskLine(count: hiddenKiosk),
          ],
        ),
      ),
    );
  }

  Future<void> _accept(DineInOrder order) async {
    if (_busy.contains(order.id)) return;
    setState(() => _busy.add(order.id));
    try {
      await acceptAndSay(context, ref, order);
    } finally {
      if (mounted) setState(() => _busy.remove(order.id));
    }
  }

  Future<void> _moveExpress(ExpressOrder order, String action) async {
    if (_expressBusy.contains(order.id)) return;
    setState(() => _expressBusy.add(order.id));
    try {
      final ok = await ref
          .read(expressOrdersProvider.notifier)
          .move(order.id, action);
      if (!ok && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              tr('Order {0} had already moved on, or the server could not be reached.', [order.number]),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _expressBusy.remove(order.id));
    }
  }

  Future<void> _refuse(DineInOrder order) async {
    if (_busy.contains(order.id)) return;
    setState(() => _busy.add(order.id));
    try {
      await refuseWithReason(context, ref, order);
    } finally {
      if (mounted) setState(() => _busy.remove(order.id));
    }
  }
}

/// One notification.
class _Toast extends StatefulWidget {
  const _Toast({
    super.key,
    required this.order,
    required this.busy,
    required this.onAccept,
    required this.onRefuse,
    required this.onSetAside,
  });

  final DineInOrder order;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onRefuse;
  final VoidCallback onSetAside;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..forward();

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final order = widget.order;
    final waited = DateTime.now().difference(order.placedAt);
    final late = waited.inMinutes >= 5;

    final slide = CurvedAnimation(parent: _in, curve: Curves.easeOutCubic);

    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1.05, 0),
        end: Offset.zero,
      ).animate(slide),
      child: FadeTransition(
        opacity: slide,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            elevation: 10,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            color: theme.colorScheme.surfaceContainerHighest,
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: theme.posLine),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The strip that says what kind of thing this is, the way an
                  // operating system's notification names the application it
                  // came from.
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                    color: late ? Pos.red : Pos.brandDeep,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.qr_code_2,
                          size: 16,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('Order from a table'),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        Text(
                          _waited(waited),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        // Put aside, not dismissed. The order stays in the list
                        // — this only stops it sitting over the sale screen.
                        IconButton(
                          tooltip: tr('Put aside'),
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onSetAside,
                          icon: const Icon(
                            Icons.close,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                order.tableLabel.isEmpty
                                    ? tr('A table')
                                    : order.tableLabel,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              money(order.totalMinor),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        if (order.customerName != null)
                          Text(
                            order.customerName!,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        const SizedBox(height: 8),

                        // Three lines, then a count. A toast is a summons, not
                        // the bill — the whole order is one tap away and the
                        // point of this is to be readable at a glance.
                        for (final line in order.lines.take(3))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: Text(
                              '${line.qty} × ${line.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5),
                            ),
                          ),
                        if (order.lines.length > 3)
                          Text(
                            tr('and {0} more', [order.lines.length - 3]),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        if (order.note != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.sticky_note_2_outlined,
                                size: 14,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  order.note!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],

                        const SizedBox(height: 12),
                        if (widget.busy)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 6),
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          )
                        else
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: widget.onRefuse,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Pos.red,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                  ),
                                  child: Text(widget.order.isPaidOnline ? tr('Cancel & refund') : tr('Cannot take it')),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: widget.onAccept,
                                  icon: const Icon(Icons.check, size: 18),
                                  label: Text(tr('Accept')),
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _waited(Duration age) {
    if (age.inMinutes < 1) return tr('just now');
    if (age.inMinutes < 60) return tr('{0} min', [age.inMinutes]);
    return '${age.inHours} h';
  }
}

/// What is behind the ones on screen.
class _MoreLine extends StatelessWidget {
  const _MoreLine({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Material(
    elevation: 6,
    borderRadius: BorderRadius.circular(10),
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => unawaited(showDineInOrders(context)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.expand_more, size: 18),
            const SizedBox(width: 8),
            Text(
              count == 1 ? tr('1 more waiting') : tr('{0} more waiting', [count]),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    ),
  );
}

/// How many kiosk cards are behind the ones on screen. Not a button: the
/// collection board and the back office are the list of kiosk orders, and a
/// card put aside comes back only if the till restarts.
class _MoreKioskLine extends StatelessWidget {
  const _MoreKioskLine({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Material(
    elevation: 6,
    borderRadius: BorderRadius.circular(10),
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Text(
        count == 1 ? tr('1 more kiosk order') : tr('{0} more kiosk orders', [count]),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
  );
}

/// One kiosk order: its number, how it is eaten, and the one button that moves
/// it along the collection board.
///
/// Paid means the kitchen has it, so the button is Ready. Ready means the
/// number is up on the board, so the button is Collected, which takes it off.
/// A kiosk order needs no Accept: the customer has already paid.
class ExpressToast extends StatefulWidget {
  const ExpressToast({
    super.key,
    required this.order,
    required this.busy,
    required this.onMove,
    required this.onSetAside,
  });

  final ExpressOrder order;
  final bool busy;
  final ValueChanged<String> onMove;
  final VoidCallback onSetAside;

  @override
  State<ExpressToast> createState() => _ExpressToastState();
}

class _ExpressToastState extends State<ExpressToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..forward();

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final order = widget.order;
    final slide = CurvedAnimation(parent: _in, curve: Curves.easeOutCubic);

    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1.05, 0),
        end: Offset.zero,
      ).animate(slide),
      child: FadeTransition(
        opacity: slide,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            elevation: 10,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            color: theme.colorScheme.surfaceContainerHighest,
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: theme.posLine),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                    color: order.isReady ? Pos.green : Pos.brandDeep,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.touch_app_outlined,
                          size: 16,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            order.isReady
                                ? tr('Kiosk order ready for collection')
                                : tr('Kiosk order paid'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: tr('Put aside'),
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onSetAside,
                          icon: const Icon(
                            Icons.close,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text(
                              '${order.number}',
                              style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                [
                                  order.orderTypeLabel,
                                  ?order.customerName,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              money(order.totalMinor),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        for (final line in order.dishes.take(3))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: Text(
                              '${line.qty} × ${line.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5),
                            ),
                          ),
                        if (order.dishes.length > 3)
                          Text(
                            tr('and {0} more', [order.dishes.length - 3]),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        const SizedBox(height: 12),
                        if (widget.busy)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 6),
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          )
                        else if (order.isPaid)
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => widget.onMove('collected'),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                  ),
                                  child: Text(tr('Collected')),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () => widget.onMove('ready'),
                                  icon: const Icon(Icons.check, size: 18),
                                  label: Text(tr('Ready')),
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        else
                          FilledButton.icon(
                            onPressed: () => widget.onMove('collected'),
                            icon: const Icon(Icons.done_all, size: 18),
                            label: Text(tr('Collected')),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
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
      ),
    );
  }
}
