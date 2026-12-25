/// Signed on: one app for the counter and the table, from a drawer so the sale
/// screen keeps the whole height of a small terminal.
///
///   Sell        the counter: categories, item keys, View Sale / Pay
///   Tables      with Vesopa EPOS tills: the floor, seat, order, send, fire
///   Bills       every open bill and tab, this phone's and the tills', and the
///               receipts: today's, email, refunds
///   Quick sale  a typed amount
///   Receipts    the same receipts, where the venue has no Bills page
///   Reports     the day, and End of day
///   Settings    everything else, card readers and cards included (settings_page.dart)
library;

import 'dart:async';

import 'package:vesopa_go/l10n/tr.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/pages/bill.dart';
import 'package:vesopa_go/ui/pages/tables.dart';
import 'package:vesopa_go/ui/clerk_chip.dart';
import 'package:vesopa_go/ui/go_frame.dart';
import 'package:vesopa_go/ui/pages/customers_page.dart';
import 'package:vesopa_go/ui/pages/module_gates.dart';
import 'package:vesopa_go/ui/product_photo.dart';
import 'package:vesopa_go/ui/tv.dart' show GoDevice;

import '../data/lite_state.dart';
import 'brand.dart';
import 'cash_page.dart';
import 'package:vesopa_go/payments/stripe_tap.dart' show StripeTapToPay;
import 'quick_sale_page.dart';
import 'reports_page.dart';
import 'sales_page.dart';
import 'sell_page.dart';
import 'settings_page.dart';
import '../../ui/tap_to_pay_intro.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart' show VesopaReaders;
import 'package:vesopa_go/remote/remote_page.dart';

export 'settings_page.dart' show SettingsPage;

class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});
  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  /// A phone on its side (iPhone or Android): the header folds away behind
  /// a small tab at the top so the work has the whole screen; a tap brings
  /// it back, its own arrow puts it away (owner, 2026-11-26).
  bool _headerOpen = false;
  // Apple: configure again each time the app becomes frontmost.
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: () {
    if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    final pay = ref.read(paymentsProvider);
    if (pay is StripeTapToPay && !GoDevice.isIpad) pay.prepare();
  });

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _life;
    // This device's Vesopa Reader, from its own storage only, so a card can be
    // tapped on it before anybody has opened Pay or Settings.
    if (!ref.read(tapProvider).demo) VesopaReaders.restore();
    // Tap to Pay on iPhone, readied as the app opens (Apple's guidance), so
    // the first customer is not kept waiting on "Getting ready".
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
      final s = ref.read(tapProvider);
      final pay = ref.read(paymentsProvider);
      if (pay is StripeTapToPay && cardVia(ref.read(liteSettingsProvider), s.config, tablet: GoDevice.isIpad) == 'tap') {
        // Apple 3.1 / 3.2: the introduction, once, for everyone who takes
        // payments, then ready for the first customer.
        unawaited(() async {
          if (!GoDevice.isIpad && !s.demo) await maybeShowTapToPayIntro(context, ref);
          await pay.prepare();
        }());
      }
    });
  }

  bool _hasBills(TapState s) => s.venue?.mode != VenueMode.standalone && s.config.featureOn('tables');

  /// The pages this venue uses: tables and shared bills only beside tills.
  List<(IconData, String, Widget Function())> _pagesFor(TapState s) => [
        (Icons.point_of_sale_rounded, tr('Sell'), () => const SellPage()),
        // A Bangladesh venue has only what it asked Vesopa for (QR starter set).
        if (_hasBills(s)) ...[
          (Icons.table_restaurant_rounded, tr('Tables'), () => const TablesPage()),
          (Icons.receipt_rounded, tr('Bills'), () => const BillsPage()),
        ],
        if (s.config.featureOn('customers'))
          (Icons.people_alt_rounded, tr('Customers'), () => const CustomersPage()),
        (Icons.payments_rounded, tr('Cash & stock'), () => const CashPage()),
        // The venue's choice (back office): every clerk, managers, or not on Go.
        // Only what the venue has switched on (back office, Modules), and
        // the venue's choice of who may use it on Go.
        if (s.config.moduleOn('memberships') && s.config.featureOn('memberships') && s.config.go.membershipsAccess != 'off')
          (Icons.card_membership_rounded, tr('Memberships'), () => const MembershipsGate()),
        if (s.config.moduleOn('events') && s.config.featureOn('events') && s.config.go.eventsAccess != 'off')
          (Icons.confirmation_number_rounded, tr('Events & tickets'), () => const EventsGate()),
        // The receipts, where there is no Bills page holding them already.
        if (!_hasBills(s)) (Icons.receipt_long_rounded, tr('Receipts'), () => const SalesPage()),
        (Icons.insights_rounded, tr('Reports'), () => const ReportsPage()),
        (Icons.settings_rounded, tr('Settings'), () => const SettingsPage()),
      ];

  Future<void> _offerClerkSale(String id) async {
    ref.read(clerkSaleOfferProvider.notifier).clear();
    final bill = ref.read(tapProvider).bills[id];
    if (bill == null || !mounted) return;
    final take = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.devices_rounded, size: 36),
        title: Text(tr('Carry on your sale here?')),
        content: Text(tr('You have a sale open on {0}: {1}.', [bill.heldBy, money(bill.dueMinor)]), textAlign: TextAlign.center),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Not now'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Bring it here'))),
        ],
      ),
    );
    if (take != true || !mounted) return;
    if (await ref.read(tapProvider.notifier).claim(id)) {
      ref.read(currentSaleProvider.notifier).show(id);
      ref.read(shellPageProvider.notifier).go(0);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ref.read(tapProvider).message ?? tr('Could not bring the sale over.'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    // New menu from the back office: its photos into the cache now.
    ref.listen(tapProvider.select((s) => s.products), (_, products) => warmPhotos(context, products));
    // The clerk's own sale, open on another till or device: offered here at
    // sign-on, then taken over (owner, 2026-11-07). Only ever their own.
    ref.listen(clerkSaleOfferProvider, (_, id) => id == null ? null : _offerClerkSale(id));
    final pages = _pagesFor(s);
    final i = ref.watch(shellPageProvider).clamp(0, pages.length - 1);
    final page = pages[i].$3();
    final size = MediaQuery.sizeOf(context);
    final side = size.shortestSide < 600 && size.width > size.height && size.height < 560;
    final folded = side && !_headerOpen;
    final body = !side
        ? page
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (folded) _HeaderTab(onTap: () => setState(() => _headerOpen = true)),
            Expanded(child: page),
          ]);
    return Scaffold(
      appBar: folded
          ? null
          : AppBar(
        titleSpacing: 0,
        // These have their name as their own large heading (design, 2026-12-24).
        title: i == 0 ? const GoLockup(size: 22) : page is CustomersPage || page is SalesPage || page is ReportsPage ? null : Text(pages[i].$2),
        actions: [
          if (s.demo) Padding(padding: EdgeInsets.only(right: 4), child: Chip(label: Text(tr('Demo')), visualDensity: VisualDensity.compact)),
          // Quick sale on the sale screen itself (owner, 2026-10-28).
          if (i == 0)
            IconButton(
              tooltip: tr('Quick sale'),
              icon: const Icon(Icons.dialpad_rounded),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (c) => Scaffold(
                  appBar: AppBar(title: Text(tr('Quick sale'))),
                  body: QuickSalePage(onAdded: () => Navigator.of(c).pop()),
                ),
              )),
            ),
          const StatusChips(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: const ClerkChip(),
          ),
          if (side)
            IconButton(
              tooltip: tr('Hide the header'),
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              onPressed: () => setState(() => _headerOpen = false),
            ),
        ],
      ),
      drawer: NavigationDrawer(
        selectedIndex: i,
        onDestinationSelected: (i) {
          Navigator.pop(context);
          ref.read(shellPageProvider.notifier).go(i);
        },
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(24, 20, 16, 4), child: const GoWordmark(size: 18)),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 4, 16, 16),
            child: Text(s.venue?.name ?? '', style: Theme.of(context).textTheme.bodySmall),
          ),
          for (final p in pages) NavigationDrawerDestination(icon: Icon(p.$1), label: Text(p.$2)),
        ],
      ),
      body: body,
      // "Connected · Kitchen TV · Local", while this phone controls screens.
      bottomNavigationBar: const ConnectedScreensBar(),
    );
  }
}

/// The folded header of a phone on its side: a slim pull tab at the top,
/// clear of the notch, that brings the header back.
class _HeaderTab extends StatelessWidget {
  const _HeaderTab({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 22,
        child: Center(
          child: Material(
            color: scheme.surfaceContainerHighest,
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(11)),
            child: InkWell(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(11)),
              onTap: onTap,
              child: Semantics(
                button: true,
                label: tr('Show the header'),
                excludeSemantics: true,
                child: const SizedBox(width: 96, height: 22, child: Icon(Icons.keyboard_arrow_down_rounded, size: 20)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
