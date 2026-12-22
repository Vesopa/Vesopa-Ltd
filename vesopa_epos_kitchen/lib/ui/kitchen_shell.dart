import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/dinein_orders.dart';
import '../config/constants.dart' show kitchenAppVersion;
import '../data/app_update.dart' show Installation;
import '../data/kitchen_chime.dart';
import '../data/lan/lan_service.dart';
import '../data/live_link.dart' show kitchenViews;
import '../data/notifications.dart';
import '../data/providers.dart';
import '../data/ticket.dart';
import '../printing/kitchen_print.dart';
import 'completed_board.dart';
import 'counts_board.dart';
import 'stock_board.dart';
import 'info_page.dart';
import 'kitchen_tiles.dart';
import 'open_board.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets/brand_mark.dart';
import 'widgets/dinein_strip.dart';
import 'widgets/password_prompt.dart';
import 'package:vesopa_epos_kitchen/l10n/tr.dart';

/// The chrome, and everything that lives in it.
///
/// One bar across the top and nothing else, exactly as the reference:
///
/// ```
///   ☰      [ 3 Open ] [ Counts ] [ 35 Completed ]      🖨  ⚙  💬  ⏻
/// ```
///
/// The counted tabs carry their number *in the label* rather than in a badge,
/// which is the reference's decision and worth copying: `0 Open` reads as a
/// sentence from across a kitchen, where a badge stuck on a word does not.
///
/// The screen has no room for anything else. Every other surface in this app —
/// settings, the info panel, a ticket's detail — is reached from these four
/// keys or the hamburger, and comes back off the screen when it is finished
/// with. A kitchen board that can be navigated *away* from is a board that will
/// be left somewhere else at the wrong moment.
class KitchenShell extends ConsumerStatefulWidget {
  const KitchenShell({super.key});

  @override
  ConsumerState<KitchenShell> createState() => _KitchenShellState();
}

enum _Tab { open, counts, stock, completed }

class _KitchenShellState extends ConsumerState<KitchenShell> {
  _Tab _tab = _Tab.open;

  /// Flashes the board when an order arrives, so the movement is visible from
  /// the other side of the kitchen even with the sound off.
  bool _flash = false;

  StreamSubscription<({String tab, int? screen})>? _views;

  @override
  void dispose() {
    unawaited(_views?.cancel());
    super.dispose();
  }

  @override
  void initState() {
    super.initState();

    // Wired in `initState` rather than in the notifier so the board has no
    // opinion about how a new ticket is announced — it knows one arrived, and
    // the shell decides what that sounds and looks like.
    ref.read(ticketBoardProvider.notifier).onNewTicket = _announce;
    ref.read(dineInInboxProvider.notifier).onNewOrder = _announceOrder;

    // The till can switch the tab, for a screen nobody touches (2026-10-17).
    _views = kitchenViews.stream.listen((view) {
      if (!mounted) return;
      final mine = ref.read(kitchenSessionProvider).value?.screenId;
      if (view.screen != null && view.screen != mine) return;
      final tab = switch (view.tab) {
        'open' => _Tab.open,
        'counts' => _Tab.counts,
        'stock' => _Tab.stock,
        'completed' => _Tab.completed,
        _ => null,
      };
      if (tab != null) setState(() => _tab = tab);
    });

    // Started after the first frame: `start` reads the session, and a provider
    // read during the build that mounts this widget is a rebuild during a
    // build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _startBoard());
  }

  Future<void> _startBoard() async {
    final session = ref.read(kitchenSessionProvider).value;
    if (session?.office == null) return;
    await ref
        .read(ticketBoardProvider.notifier)
        .start(session!.office!, ref.read(wsUrlProvider));
    // The venue's local link (2026-10-27): tickets straight from the tills,
    // and the other screens' bumps, over the venue's own network.
    unawaited(() async {
      final me = await Installation.current(kitchenAppVersion);
      await LanService.instance.configure(
        apiBase: ref.read(apiBaseProvider),
        token: session.token,
        deviceId: 'kitchen-${me.deviceId}',
        name: me.deviceName.isEmpty ? 'Kitchen screen' : me.deviceName,
        version: kitchenAppVersion,
        role: 'kitchen',
      );
    }());
    ref.read(dineInInboxProvider.notifier).start();
    unawaited(_loadNotifyPolicy(session.office!));
  }

  /// Read what the back office says this venue's machines may interrupt people
  /// about, and register with Windows.
  ///
  /// Failures are swallowed on purpose. A screen that cannot reach the
  /// settings row keeps the built-in defaults — which are "on" — because a
  /// kitchen screen that says nothing when an order arrives is the fault this
  /// exists to fix, and a network blip must not be what causes it.
  Future<void> _loadNotifyPolicy(String office) async {
    final notifications = ref.read(notificationsProvider);
    await notifications.init();
    try {
      final row = await ref.read(kitchenApiProvider).tillSettings(office);
      notifications.policy = NotifyPolicy.fromSettings(row);
    } catch (_) {
      // Keep the defaults.
    }
    final session = ref.read(kitchenSessionProvider).value;
    if (session != null) {
      notifications.local = NotifyLocal(
        enabled: session.notify,
        sound: session.sound,
      );
    }
  }

  /// A QR order nobody has picked up. Announced the same way a ticket is —
  /// the flash and the venue's own alert — plus a Windows toast, because the
  /// board may be on a second monitor or behind another window while somebody
  /// is doing paperwork, and this one is a customer waiting for an answer.
  void _announceOrder(DineInOrder order) {
    if (!mounted) return;
    unawaited(
      ref
          .read(notificationsProvider)
          .show(
            NotifyKind.dineInOrder,
            title: tr('Order from {0}', [order.tableLabel]),
            body:
                '${order.itemCount} '
                '${order.itemCount == 1 ? 'item' : 'items'} · '
                '£${(order.totalMinor / 100).toStringAsFixed(2)}'
                '${order.customerName == null ? '' : ' · ${order.customerName}'}',
          ),
    );
    _flashAndChime();
  }

  void _announce(Ticket ticket) {
    if (!mounted) return;

    unawaited(
      ref
          .read(notificationsProvider)
          .show(
            NotifyKind.kitchenTicket,
            title: ticket.tableNumber == null
                ? tr('New order')
                : tr('Table {0}', [ticket.tableNumber]),
            body: tr('{0} {1} to the pass', [ticket.lines.length, ticket.lines.length == 1 ? 'item' : 'items']),
          ),
    );

    // The system alert, not a bundled sound file: a kitchen is loud and the
    // noise that gets heard is the one the venue has already set the volume
    // for. Three quick beeps rather than one, so a busy kitchen hears an order
    // come through (Meirion, 2026-10-23).
    if (ref.read(kitchenSessionProvider).value?.sound ?? true) _beep();

    _flashAndChime(chime: false);
  }

  /// The flash on the board, and optionally the venue's own alert sound.
  /// Three quick beeps, which carries across a kitchen in a way one does not.
  ///
  /// The app's own chime since 2026-10-26 (see data/kitchen_chime.dart): the
  /// Windows alert it used to ring is silent on a PC set to "No sounds".
  void _beep() {
    if (mounted) unawaited(KitchenChime.play());
  }

  void _flashAndChime({bool chime = true}) {
    if (!mounted) return;
    if (chime && (ref.read(kitchenSessionProvider).value?.sound ?? true)) {
      _beep();
    }
    setState(() => _flash = true);
    Future.delayed(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _flash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final skin = Kds.of(context);
    final board = ref.watch(ticketBoardProvider);
    final session = ref.watch(kitchenSessionProvider).value;
    final profile = session?.screen;
    if (session == null || profile == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final openCount = board.open(profile).length;
    final doneCount = board.completed(profile).length;

    return Scaffold(
      drawer: _Drawer(onPick: (tab) => setState(() => _tab = tab)),
      body: SafeArea(
        child: Column(
          children: [
            _Header(
              tab: _tab,
              openCount: openCount,
              completedCount: doneCount,
              onTab: (tab) => setState(() => _tab = tab),
              onPrint: () => printTickets(
                context,
                tickets: _tab == _Tab.completed
                    ? board.completed(profile)
                    : board.open(profile),
                profile: profile,
                labelFor: session.labelFor,
                venueName: session.officeName,
                heading: _tab == _Tab.completed
                    ? tr('Completed orders')
                    : tr('Kitchen board'),
              ),
              onSettings: () => showKitchenSettings(context),
              onInfo: () => showKitchenInfo(context),
              onSignOut: () => _confirmSignOut(context),
              // Bigger and smaller orders, on the screen itself (Pontardawe
              // RFC, 2026-10-29: "some chefs struggle with their eyesight").
              // The same per-screen size as Ctrl + / Ctrl -, kept on this
              // machine; fewer, larger cards fit across as it grows.
              onBigger: () => ref.read(kitchenSessionProvider.notifier).nudgeZoom(1),
              onSmaller: () => ref.read(kitchenSessionProvider.notifier).nudgeZoom(-1),
            ),

            // A persistent bar, not a toast.
            //
            // A toast that a chef missed is worse than no warning at all: it
            // leaves them believing a board that has stopped moving. This
            // stays up for exactly as long as the problem does.
            if (!board.online) const _OfflineBar(),

            // Kitchen widgets (2026-10-17): off unless the venue turns them
            // on, from the till or the back office. See kitchen_tiles.dart.
            KitchenTileStrip(
              tiles: session.branding.tiles,
              note: session.branding.note,
              open: board.open(profile),
              completed: board.completed(profile),
              profile: profile,
              now: board.now,
            ),

            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                color: _flash ? skin.selectedTrack : skin.canvas,
                child: switch (_tab) {
                  // The waiting QR orders sit above the tickets, and only on
                  // the open board: the Counts and Completed tabs are about
                  // work that has already been accepted.
                  _Tab.open => const Column(
                    children: [DineInStrip(), Expanded(child: OpenBoard())],
                  ),
                  _Tab.counts => const CountsBoard(),
                  _Tab.stock => const StockBoard(),
                  _Tab.completed => const CompletedBoard(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sign out, behind the screen's own password.
  ///
  /// A confirmation dialog alone was not enough. This is the only irreversible
  /// key on the header, it sits inches from the one that prints, and the two
  /// taps it used to cost are two taps a sleeve can make on its own — after
  /// which the board stops showing orders until somebody who knows the venue's
  /// office email *and* the kitchen password walks in, which at half past seven
  /// on a Saturday is nobody.
  ///
  /// The password is the same one that signed the screen in, so anybody
  /// entitled to sign it out already has it, and nobody else is delayed by
  /// having to find it.
  Future<void> _confirmSignOut(BuildContext context) async {
    final password = await askForKitchenPassword(
      context,
      ref,
      icon: Icons.logout,
      tone: Kds.late,
      title: tr('Sign this screen out?'),
      explanation:
          tr('Enter the kitchen password to sign out. The board will stop showing orders until somebody signs it back in with the venue’s office email and this login. Orders already sent are not lost — they will be here when it is.'),
      confirmLabel: tr('Sign out'),
      allowVesopa: true,
    );

    if (password != null) {
      await ref.read(kitchenSessionProvider.notifier).signOut();
    }
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.tab,
    required this.openCount,
    required this.completedCount,
    required this.onTab,
    required this.onPrint,
    required this.onSettings,
    required this.onInfo,
    required this.onSignOut,
    required this.onBigger,
    required this.onSmaller,
  });

  final VoidCallback onBigger;
  final VoidCallback onSmaller;

  final _Tab tab;
  final int openCount;
  final int completedCount;
  final ValueChanged<_Tab> onTab;
  final VoidCallback onPrint;
  final VoidCallback onSettings;
  final VoidCallback onInfo;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final skin = Kds.of(context);
    return Container(
      height: 58,
      color: skin.card,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu),
              tooltip: tr('Menu'),
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),

          Expanded(
            child: Center(
              child: _Segments(
                tab: tab,
                openCount: openCount,
                completedCount: completedCount,
                onTab: onTab,
              ),
            ),
          ),

          IconButton(
            icon: const Icon(Icons.text_decrease),
            tooltip: tr('Smaller orders'),
            onPressed: onSmaller,
          ),
          IconButton(
            icon: const Icon(Icons.text_increase),
            tooltip: tr('Bigger orders'),
            onPressed: onBigger,
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: const Icon(Icons.print_outlined),
            tooltip: tr('Print what is on this board'),
            onPressed: onPrint,
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: tr('This screen'),
            onPressed: onSettings,
          ),
          IconButton(
            icon: const Icon(Icons.chat_bubble_outline),
            tooltip: tr('About this screen, and support'),
            onPressed: onInfo,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: tr('Sign out'),
            onPressed: onSignOut,
          ),
        ],
      ),
    );
  }
}

/// The segmented control, drawn by hand.
///
/// Material's `SegmentedButton` would do the job and would not look like the
/// reference: it insists on an equal width per segment and on a check mark
/// against the selected one, and here the labels are three very different
/// lengths and the count *is* the state. Fifty lines is cheaper than fighting
/// it.
class _Segments extends StatelessWidget {
  const _Segments({
    required this.tab,
    required this.openCount,
    required this.completedCount,
    required this.onTab,
  });

  final _Tab tab;
  final int openCount;
  final int completedCount;
  final ValueChanged<_Tab> onTab;

  @override
  Widget build(BuildContext context) {
    final skin = Kds.of(context);
    return Container(
      decoration: BoxDecoration(
        color: skin.selectedTrack,
        borderRadius: BorderRadius.circular(9),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Segment(
            label: tr('{0} Open', [openCount]),
            selected: tab == _Tab.open,
            onTap: () => onTab(_Tab.open),
          ),
          _Segment(
            label: tr('Counts'),
            selected: tab == _Tab.counts,
            onTap: () => onTab(_Tab.counts),
          ),
          // What can still be made, Sold out and wastage (2026-09-27).
          _Segment(
            label: tr('Stock'),
            selected: tab == _Tab.stock,
            onTap: () => onTab(_Tab.stock),
          ),
          _Segment(
            label: tr('{0} Completed', [completedCount]),
            selected: tab == _Tab.completed,
            onTap: () => onTab(_Tab.completed),
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final skin = Kds.of(context);
    return Material(
      color: selected ? Kds.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : skin.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _OfflineBar extends ConsumerWidget {
  const _OfflineBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(ticketBoardProvider);

    return Container(
      width: double.infinity,
      color: Kds.offline,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, size: 18, color: Colors.white),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              board.queuedActions > 0
                  ? tr('Not connected to the back office. New orders will not appear, and {0} {1} made here will be sent when the link comes back.', [board.queuedActions, board.queuedActions == 1 ? 'change' : 'changes'])
                  : tr('Not connected to the back office. What is on this board is still what was ordered, but new orders will not appear until the link comes back.'),
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
            ),
          ),
          TextButton(
            onPressed: () => ref.read(ticketBoardProvider.notifier).refresh(),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: Text(tr('Try now')),
          ),
        ],
      ),
    );
  }
}

/// The hamburger.
///
/// What is behind it and what is not is the whole design of it: the four keys
/// on the right of the header are the ones somebody reaches for mid-service,
/// and everything in here is something they do once a shift or once a month.
class _Drawer extends ConsumerWidget {
  const _Drawer({required this.onPick});

  final ValueChanged<_Tab> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(kitchenSessionProvider).value;
    final board = ref.watch(ticketBoardProvider);
    if (session == null) return const Drawer(child: SizedBox.shrink());

    final profile = session.screen;

    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Container(
              color: Kds.chromeHeader,
              padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // The mark sits on the drawer's near-black header, which
                      // is the colour it was drawn for — so it needs no plate
                      // behind it here.
                      const BrandMark(size: 34),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          profile.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    session.officeName ?? session.office ?? '',
                    style: const TextStyle(
                      color: Color(0xFFB9BFCB),
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        board.online ? Icons.cloud_done : Icons.cloud_off,
                        size: 15,
                        color: board.online ? Kds.brand : Kds.warn,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        board.online ? tr('Connected') : tr('Not connected'),
                        style: TextStyle(
                          color: board.online ? Kds.brand : Kds.warn,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            ListTile(
              leading: const Icon(Icons.receipt_long),
              title: Text(tr('Open orders')),
              trailing: Text('${board.open(profile).length}'),
              onTap: () {
                onPick(_Tab.open);
                Navigator.of(context).pop();
              },
            ),
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(tr('Counts')),
              subtitle: Text(tr('Everything outstanding, added up')),
              onTap: () {
                onPick(_Tab.counts);
                Navigator.of(context).pop();
              },
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: Text(tr('Completed')),
              trailing: Text('${board.completed(profile).length}'),
              onTap: () {
                onPick(_Tab.completed);
                Navigator.of(context).pop();
              },
            ),

            const Divider(),

            ListTile(
              leading: const Icon(Icons.refresh),
              title: Text(tr('Refresh the board')),
              subtitle: Text(
                board.lastUpdated == null
                    ? tr('Never updated')
                    : tr('Updated {0}', [_ago(DateTime.now().difference(board.lastUpdated!))]),
              ),
              onTap: () {
                ref.read(ticketBoardProvider.notifier).refresh();
                Navigator.of(context).pop();
              },
            ),
            ListTile(
              leading: Icon(
                session.sound ? Icons.volume_up : Icons.volume_off,
              ),
              title: Text(
                session.sound ? tr('Chime is on') : tr('Chime is off'),
              ),
              subtitle: Text(tr('For new orders arriving')),
              onTap: () => ref
                  .read(kitchenSessionProvider.notifier)
                  .setSound(!session.sound),
            ),
            ListTile(
              leading: const Icon(Icons.tv_outlined),
              title: Text(tr('This screen')),
              subtitle: Text(
                profile.stations.isEmpty
                    ? tr('Watching every station')
                    : tr('Watching {0}', [profile.stations.map(session.labelFor).join(', ')]),
              ),
              onTap: () {
                Navigator.of(context).pop();
                showKitchenSettings(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline),
              title: Text(tr('About & support')),
              onTap: () {
                Navigator.of(context).pop();
                showKitchenInfo(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _ago(Duration d) {
    if (d.inSeconds < 10) return tr('just now');
    if (d.inSeconds < 60) return tr('{0}s ago', [d.inSeconds]);
    if (d.inMinutes < 60) return tr('{0}m ago', [d.inMinutes]);
    return tr('{0}h ago', [d.inHours]);
  }
}
