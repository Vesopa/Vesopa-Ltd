/// Signed on: one app for the counter and the table, from a drawer so the sale
/// screen keeps the whole height of a small terminal.
///
///   Sell        the counter: categories, item keys, View Sale / Pay
///   Tables      with Vesopa EPOS tills: the floor, seat, order, send, fire
///   Bills       every open bill and tab, this phone's and the tills'
///   Quick sale  a typed amount
///   Sales       today's receipts, email, refunds
///   Reports     the day, and End of day
///   Card payments  today's card payments and their refunds, staff cards
///   Settings
library;

import 'package:vesopa_go/l10n/tr.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../payments/go_terminal.dart';
import '../../ui/pages/link_screen_page.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/recent_venues.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/pages/bill.dart';
import 'package:vesopa_go/ui/pages/tables.dart';
import 'package:vesopa_go/ui/clerk_chip.dart';
import 'package:vesopa_go/ui/accent.dart';
import 'package:vesopa_go/ui/appearance.dart';
import 'package:vesopa_go/ui/device_prefs.dart';
import 'package:vesopa_go/ui/go_frame.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/pages/cards_page.dart';
import 'package:vesopa_go/ui/pages/card_machine_page.dart' show TeyaMachinesPage;
import 'package:vesopa_go/ui/pages/licences_page.dart';
import 'package:vesopa_go/ui/pages/customers_page.dart';
import 'package:vesopa_go/ui/pages/module_gates.dart';
import 'package:vesopa_go/ui/product_photo.dart';
import 'package:vesopa_go/ui/sounds.dart';

import '../data/lite_state.dart';
import 'brand.dart';
import 'payment_tabs.dart';
import 'cash_page.dart';
import 'dojo_checklist_page.dart';
import 'package:vesopa_go/payments/stripe_tap.dart' show StripeTapToPay;
import 'stripe_checklist_page.dart';
import '../../modes/device_mode.dart';
import '../../display/data/display_hub.dart';
import 'quick_sale_page.dart';
import 'printer_scan.dart';
import 'receipt_print.dart';
import 'reports_page.dart';
import 'sales_page.dart';
import 'sell_page.dart';
import '../../ui/apple_tap_guide.dart';
import '../../ui/tap_to_pay_intro.dart';
import '../../ui/tap_to_pay_mark.dart';
import '../../ui/app_version.dart';
import '../../ui/gateway_mark.dart';
import 'package:vesopa_go/remote/remote_page.dart';
import '../../ui/pages/play_page.dart';
import '../../ui/pages/connection_page.dart';
import 'package:vesopa_go/ui/pages/vesopa_reader_page.dart' show VesopaReaderPage;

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
    if (pay is StripeTapToPay && MediaQuery.sizeOf(context).shortestSide < 600) pay.prepare();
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
    // Tap to Pay on iPhone, readied as the app opens (Apple's guidance), so
    // the first customer is not kept waiting on "Getting ready".
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
      final s = ref.read(tapProvider);
      final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
      final pay = ref.read(paymentsProvider);
      if (pay is StripeTapToPay && cardVia(ref.read(liteSettingsProvider), s.config, tablet: tablet) == 'tap') {
        pay.prepare();
        // Apple 3.1 / 3.2: the introduction, once, for everyone who takes payments.
        if (!tablet && !s.demo) maybeShowTapToPayIntro(context, ref);
      }
    });
  }

  /// The pages this venue uses: tables and shared bills only beside tills.
  List<(IconData, String, Widget Function())> _pagesFor(TapState s) => [
        (Icons.point_of_sale_rounded, tr('Sell'), () => const SellPage()),
        // A Bangladesh venue has only what it asked Vesopa for (QR starter set).
        if (s.venue?.mode != VenueMode.standalone && s.config.featureOn('tables')) ...[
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
        (Icons.receipt_long_rounded, tr('Sales'), () => const SalesPage()),
        (Icons.insights_rounded, tr('Reports'), () => const ReportsPage()),
        // Every card in one place: payment, staff, membership, gift.
        (Icons.credit_card_rounded, tr('Cards'), () => const CardsPage()),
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
        // Customers has its name as its own large heading (design, 2026-12-24).
        title: i == 0 ? const GoLockup(size: 22) : page is CustomersPage ? null : Text(pages[i].$2),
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

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

/// Settings, grouped and short, the way iOS lays its own out (owner,
/// 2026-10-28: "too much text in the settings").
class _SettingsPageState extends ConsumerState<SettingsPage> {
  String? _nfc;
  bool? _battery;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final nfc = await nfcProblem();
    final battery = await DevicePrefs.batteryUnrestricted();
    if (mounted) {
      setState(() {
        _nfc = nfc;
        _battery = battery;
      });
    }
  }

  Widget _group(String title, List<Widget> rows) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Text(title.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 0.6, color: context.goMuted)),
          ),
          Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: rows)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(liteSettingsProvider);
    final s = ref.watch(tapProvider);
    final store = ref.read(liteSettingsProvider.notifier);
    final t = Theme.of(context).textTheme;
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final via = cardVia(settings, s.config, tablet: tablet);
    final stripe = ref.watch(cardGatewayProvider) == CardGateway.stripe;
    final stripeStatus = ref.watch(stripeStatusProvider).value;
    final android = defaultTargetPlatform == TargetPlatform.android;
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      // At the top (owner, 2026-12-20): the TV remote, Vesopa Play and the
      // network, which staff look for first; card things stay under Cards.
      // First in Settings, on every device (owner, 2026-12-21: "where is the
      // language switch each device?"). Iaith is the Welsh word, for whoever
      // cannot read the English heading.
      _group('${tr('Language')} · Iaith', [
        // English or Cymraeg on this device; Venue follows the back office
        // (owner, 2026-12-20). The languages' own names are never translated.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: '', label: Text(tr('Venue'))),
              for (final e in languageNames.entries) ButtonSegment(value: e.key, label: Text(e.value)),
            ],
            selected: {Lang.mine ?? ''},
            onSelectionChanged: (v) => Lang.setMine(v.first.isEmpty ? null : v.first),
          ),
        ),
      ]),
      _group(tr('TVs, music and network'), [
        if (!s.demo) ...[
          ListTile(
            leading: const Icon(Icons.settings_remote_rounded),
            title: Text(tr('Control a screen or TV')),
            subtitle: Text(tr('This device as the remote for a kitchen TV or customer display')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScreensRemotePage())),
          ),
          ListTile(
            leading: const Icon(Icons.qr_code_scanner_rounded),
            title: Text(tr('Connect a screen or TV')),
            subtitle: Text(tr('Scan the code a new screen shows')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => connectScreen(context, ref),
          ),
        ],
        ListTile(
          leading: const Icon(Icons.queue_music_rounded),
          title: Text(tr('Vesopa Play (Music)')),
          subtitle: Text(tr('Spotify and Apple Music: the music and the speaker')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlayPage())),
        ),
        ListTile(
          leading: const Icon(Icons.router_rounded),
          title: Text(tr('Network and hardware')),
          subtitle: Text(tr('Wi-Fi, the back office, the venue network, the card reader and printer')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConnectionPage())),
        ),
      ]),
      _group(tr('Sale'), [
        SwitchListTile(title: Text(tr('Allergen alerts')), value: settings.allergenAlerts, onChanged: (v) => store.set(allergenAlerts: v)),
        SwitchListTile(
          title: Text(tr('Sounds')),
          value: !GoSounds.muted,
          onChanged: (v) async {
            await GoSounds.setMuted(!v);
            setState(() {});
            if (v) GoSounds.play(s.config.go, GoSound.approved);
          },
        ),
      ]),
      if (s.config.bangladesh)
        _group(tr('Payments'), [
          ListTile(
            leading: const Icon(Icons.qr_code_2_rounded),
            title: Text(tr('QR Pay with BosheBoshe')),
            subtitle: Text(s.config.qrPay.environment == 'live'
                ? tr('Live: customers scan the bill\'s QR and pay with bKash, Nagad, Rocket or a card')
                : tr('Practice until Vesopa approves the venue: nothing is charged')),
          ),
        ])
      else
      _group(tr('Card payments'), [
        if (ref.watch(cardGatewayProvider) != null)
          ListTile(title: Text(tr('Payment gateway')), trailing: GatewayBadge(label: '')),
        if (stripe)
          ListTile(
            dense: true,
            title: Text(tr('Vesopa Pay · {0}', [stripeStatus == null ? 'checking' : stripeStatus.live ? tr('Live') : tr('Test mode')])),
            subtitle: Text(stripeStatus == null ? tr('Chosen by the venue in the back office') : (stripeStatus.ready ? tr('Account ready to take cards') : tr('Account not ready to take cards'))),
          ),
        if (stripe && tapToPayHere(context) && defaultTargetPlatform == TargetPlatform.iOS)
          ListTile(
            leading: const TapToPayMark(size: 24),
            title: Text(tr('How to use Tap to Pay on iPhone')),
            subtitle: Text(tr('Apple\'s own introduction')),
            onTap: () => showAppleTapGuide(context),
          ),
        // Owner, 2026-12-17: start Tap to Pay again from nothing when it is stuck.
        // Never on an iPad, which has none (2026-12-24).
        if (stripe && tapToPayHere(context))
          ListTile(
            leading: const Icon(Icons.restart_alt_rounded),
            title: Text(tr('Reset Tap to Pay')),
            subtitle: Text(tr('Sets Vesopa Tap to Pay up again on this device, if it keeps failing')),
            onTap: () async {
              // On an iPhone with its introduction, Apple's own screens and a timer.
              if (defaultTargetPlatform == TargetPlatform.iOS) return showTapToPayIntro(context, reset: true);
              final messenger = ScaffoldMessenger.of(context);
              messenger.showSnackBar(SnackBar(content: Text(tr('Resetting Tap to Pay…'))));
              final why = await StripeTapToPay(ref.read(apiProvider)).reset();
              messenger.hideCurrentSnackBar();
              messenger.showSnackBar(SnackBar(
                content: Text(why == null ? tr('Tap to Pay is set up again and ready.') : tr('Tap to Pay could not start: {0}', [why])),
              ));
            },
          ),
        // Tap to Pay | Card Machines | QR Pay, and Teya | Dojo | Vesopa Reader
        // under Card Machines: chosen on the device (owner, 2026-12-20).
        const PaymentTabs(),
        // Teya's machine on this device: pair, unpair, test.
        if (s.config.teya.any && !stripe && via == 'machine')
          ListTile(
            leading: const Icon(Icons.point_of_sale_rounded),
            title: Text(tr('Teya card machine')),
            subtitle: Text(s.config.teya.mobileSdk
                ? tr('Paired with this device by a code. Pair, unpair, test')
                : tr('Chosen on the Card machine page')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => Scaffold(appBar: AppBar(title: Text(tr('Teya'))), body: const TeyaMachinesPage()))),
          ),
        // Tap to Pay needs NFC: when it is off or missing, say so and why.
        if (via == 'tap' && _nfc != null && !(stripe && stripeStatus?.live != true))
          ListTile(
            leading: const Icon(Icons.warning_amber_rounded, color: Tp.amber),
            title: Text(tr('Tap to Pay is unavailable')),
            subtitle: Text(_nfc!),
            trailing: android
                ? TextButton(onPressed: () => DevicePrefs.openNfcSettings().then((_) => _check()), child: Text(tr('NFC settings')))
                : TextButton(onPressed: () => DevicePrefs.openSystemSettings('app').then((_) => _check()), child: Text(tr('Settings'))),
          ),
        if (!stripe && !s.config.teya.any && s.config.softwareHouseId.isNotEmpty)
          ListTile(
            dense: true,
            title: Text(tr('Dojo · {0}', [s.config.environment == 'live' ? tr('Live') : tr('Sandbox')])),
            subtitle: Text(tr('Software house {0} · Reseller {1}', [s.config.softwareHouseId, s.config.resellerId])),
          ),
        // Stripe's cases on the sandbox's test reader (2026-11-07).
        if (stripe && stripeStatus?.live != true && (s.clerk?.can(TillPermission.refund) ?? false))
          ListTile(
            leading: const Icon(Icons.fact_check_rounded),
            title: Text(tr('Stripe checklist')),
            subtitle: Text(tr('Approved, declined, no funds, expired, cancelled: run each on the test reader')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StripeChecklistPage())),
          ),
        // Dojo's accreditation cases, run from this device (owner, 2026-11-03).
        // Vesopa Reader (ESP32 + PN532): set up over Bluetooth, used over Wi-Fi; test payments.
        if (!s.demo)
          ListTile(
            leading: const Icon(Icons.contactless_rounded),
            title: Text(tr('Vesopa Reader Connect')),
            subtitle: Text(tr('Add a Vesopa Reader over Bluetooth and take test payments on it')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VesopaReaderPage())),
          ),
        if (!stripe && !s.config.teya.any && (s.clerk?.can(TillPermission.refund) ?? false))
          ListTile(
            leading: const Icon(Icons.fact_check_rounded),
            title: Text(tr('Dojo checklist')),
            subtitle: Text(tr('Every accreditation case: run it here and share the report')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DojoChecklistPage())),
          ),
      ]),
      // Customer displays following this device: a Go device or a Windows
      // display shows a code; connect it here (display/data/display_hub.dart).
      if (s.venue?.mode == VenueMode.connected && !s.demo)
        _group(tr('Screens and TVs'), [
          ListTile(
            leading: const Icon(Icons.qr_code_scanner_rounded),
            title: Text(tr('Connect a screen or TV')),
            subtitle: Text(tr('Scan the code a new screen shows to add it as a display, a kitchen screen, a till or a card terminal.')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => connectScreen(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.settings_remote_rounded),
            title: Text(tr('Control a screen or TV')),
            subtitle: Text(tr('Use this device as the remote for a kitchen TV or customer display: arrows, OK, adverts and settings.')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScreensRemotePage())),
          ),
          ListTile(
            leading: const Icon(Icons.contactless_rounded),
            title: Text(tr('Send card payments to a card terminal')),
            subtitle: Text(GoTerminalChoice.current == null
                ? tr('Another device running Vesopa Go as a Card terminal takes the tap.')
                : tr('Card payments go to {0}.', [GoTerminalChoice.current!.name])),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const GoTerminalPickPage()));
              if (mounted) setState(() {});
            },
          ),
        ]),
      if (s.venue?.mode == VenueMode.connected && !s.demo)
        _group(tr('Customer displays'), [
          StreamBuilder<void>(
            stream: GoDisplayHub.instance.changes,
            builder: (context, _) {
              final hub = GoDisplayHub.instance;
              return Column(children: [
                if (hub.paired.isNotEmpty)
                  SwitchListTile(
                    secondary: const Icon(Icons.lock_rounded),
                    title: Text(tr('Lock customer touch')),
                    subtitle: Text(tr('Customers cannot touch the display.')),
                    value: hub.touchLocked,
                    onChanged: (v) {
                      hub.setTouchLocked(v);
                      setState(() {});
                    },
                  ),
                for (final d in hub.paired)
                  ListTile(
                    leading: Icon(Icons.connected_tv_rounded, color: d.online ? Tp.lime : null),
                    title: Text(d.name),
                    subtitle: Text(d.online ? tr('Showing this device\'s sales') : tr('Connected, switched off just now')),
                    trailing: TextButton(
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: Text(tr('Disconnect {0}?', [d.name])),
                            content: Text(tr('It stops showing this device\'s sales. A TV leaves the venue and shows its QR code again, ready to be connected.')),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Disconnect'))),
                            ],
                          ),
                        );
                        if (ok == true) hub.unpair(d.device);
                      },
                      child: Text(tr('Disconnect')),
                    ),
                  ),
                for (final r in hub.requests)
                  ListTile(
                    leading: const Icon(Icons.add_to_queue_rounded),
                    title: Text(tr('{0} · code {1}', [r.name, r.code])),
                    subtitle: Text(tr('Waiting to be connected. Check the code matches the display.')),
                    trailing: FilledButton(onPressed: () => hub.accept(r.device), child: Text(tr('Connect'))),
                  ),
                if (hub.paired.isEmpty && hub.requests.isEmpty)
                  ListTile(
                    leading: const Icon(Icons.connected_tv_rounded),
                    title: Text(tr('No customer display yet')),
                    subtitle: Text(hub.connected
                        ? tr('Open Vesopa Go on another device as a Customer display (or the Windows display app). Its code appears here.')
                        : tr('Reaching the back office…')),
                  ),
              ]);
            },
          ),
        ]),
      // EPOS, Kitchen or Customer display (owner, 2026-11-03): the back
      // office's choice, else the device's, changed here by a manager.
      if (s.venue?.mode == VenueMode.connected && !s.demo)
        _group(tr('This device'), [
          Consumer(builder: (context, ref, _) {
            final m = ref.watch(deviceModeProvider);
            final manager = s.clerk?.can(TillPermission.isManager) ?? false;
            final noScreens = ref.watch(lockedModesProvider).containsAll({DeviceMode.kitchen, DeviceMode.display});
            return ListTile(
              leading: Icon(m.mode?.icon ?? Icons.point_of_sale_rounded),
              title: Text(tr('Runs as {0}', [m.mode?.label ?? DeviceMode.epos.label])),
              subtitle: Text(m.fixed
                  ? tr('Set in the back office (Devices)')
                  : manager
                      ? noScreens
                          ? tr('Use this device as a card terminal instead. Kitchen and customer display need a till plan.')
                          : tr('Use this device as Vesopa Kitchen or a customer display instead')
                      : tr('A manager can change this')),
              trailing: m.fixed ? const Icon(Icons.lock_rounded) : const Icon(Icons.chevron_right_rounded),
              onTap: m.fixed || !manager ? null : () => ref.read(deviceModeProvider.notifier).forget(),
            );
          }),
        ]),

      _group(tr('Printing'), const [_ReceiptPrinterTile()]),
      _group(tr('Appearance'), [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_rounded), label: Text(tr('Day'))),
              ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_rounded), label: Text(tr('Night'))),
              ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_rounded), label: Text(tr('System'))),
            ],
            selected: {ref.watch(appearanceProvider)},
            onSelectionChanged: (v) => ref.read(appearanceProvider.notifier).set(v.first),
          ),
        ),
        const _AccentPicker(),
        const _MarkRadiusTile(),
      ]),
      _group(tr('This device'), [
        SwitchListTile(
          title: Text(tr('Keep the screen on')),
          value: DevicePrefs.keepAwake,
          onChanged: (v) => DevicePrefs.set(awake: v).then((_) => setState(() {})),
        ),
        SwitchListTile(
          title: Text(tr('Full screen')),
          value: DevicePrefs.fullScreen,
          onChanged: (v) => DevicePrefs.set(full: v).then((_) => setState(() {})),
        ),
        // The idle screen on this device: the venue's picture filling it or
        // shown whole, and what goes over it.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(tr('Idle screen'), style: Theme.of(context).textTheme.titleSmall),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: true, icon: Icon(Icons.fullscreen_rounded), label: Text(tr('Fill the screen'))),
              ButtonSegment(value: false, icon: Icon(Icons.fit_screen_rounded), label: Text(tr('Whole picture'))),
            ],
            selected: {DevicePrefs.idleFill},
            onSelectionChanged: (v) => DevicePrefs.setIdle(fill: v.first).then((_) => setState(() {})),
          ),
        ),
        SwitchListTile(
          title: Text(tr('Logo, name and clock')),
          value: DevicePrefs.idleTop,
          onChanged: (v) => DevicePrefs.setIdle(top: v).then((_) => setState(() {})),
        ),
        SwitchListTile(
          title: Text(tr('The venue\'s message')),
          subtitle: Text(tr('Back office, Till settings, Idle screen')),
          value: DevicePrefs.idleMessage,
          onChanged: (v) => DevicePrefs.setIdle(message: v).then((_) => setState(() {})),
        ),
        SwitchListTile(
          title: Text(tr('Darken the picture')),
          subtitle: Text(tr('So the words read on any picture')),
          value: DevicePrefs.idleShade,
          onChanged: (v) => DevicePrefs.setIdle(shade: v).then((_) => setState(() {})),
        ),
        // Both platforms (owner, 2026-12-20): Android's battery saving, or
        // Background App Refresh on iPhone and iPad (in Go's own Settings page).
        ListTile(
          title: Text(tr('Battery saving')),
          subtitle: Text(android
              ? (_battery == true ? tr('Off for Vesopa Go') : tr('On: Android may stop Vesopa Go in the background'))
              : tr('Keep Background App Refresh on for Vesopa Go, so orders and music keep up when it is not on screen')),
          trailing: Icon(android && _battery == true ? Icons.check_circle_rounded : Icons.chevron_right_rounded, color: android && _battery == true ? Tp.green : null),
          onTap: () => (android ? DevicePrefs.openBatterySettings() : DevicePrefs.openSystemSettings('app')).then((_) => _check()),
        ),
      ]),
      _group(tr('About'), [
        ListTile(
          leading: const Icon(Icons.gavel_rounded),
          title: Text(tr('Licences')),
          subtitle: Text(tr('Open-source licences, this device\'s Vesopa licence, payment certifications, terms and privacy')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LicencesPage())),
        ),
      ]),
      _group(tr('Venue'), [
        // The venue's own logo (the club crest at Pontardawe RFC), Go's mark
        // when it has none.
        ListTile(
          leading: const SizedBox(width: 48, height: 48, child: Center(child: VenueMark(height: 44, maxWidth: 48))),
          title: Text(s.venue?.name ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(s.demo ? tr('Demo: nothing is real') : tr('Signed in on this device')),
        ),
        ListTile(
          leading: const Icon(Icons.sync_rounded),
          title: Text(tr('Refresh the menu and staff')),
          onTap: s.demo ? null : () => ref.read(tapProvider.notifier).refresh(),
        ),
        if (!s.demo)
          ListTile(
            leading: const Icon(Icons.switch_account_rounded),
            title: Text(tr('Switch venue or account')),
            subtitle: Text(tr('Sign in to another venue or with another Vesopa account')),
            onTap: () async {
              if (s.pendingSync > 0) {
                // Never switch away from sales the back office has not had yet.
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(tr('{0} sales are still waiting to send. Switch once they have.', [s.pendingSync])),
                ));
                return;
              }
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text(tr('Switch venue or account?')),
                  content: Text('This device signs out of ${s.venue?.name ?? 'this venue'} and gives its licence back. '
                      'Then choose the Vesopa account and venue to sign in to.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Switch'))),
                  ],
                ),
              );
              if (ok != true) return;
              RecentVenues.switchOnOpen = true;
              await ref.read(tapProvider.notifier).forgetPhone();
            },
          ),
        ListTile(
          leading: const Icon(Icons.logout_rounded, color: Tp.danger),
          title: Text(s.demo ? tr('Leave the demo') : tr('Forget this device')),
          onTap: () async {
            final ok = s.demo ||
                await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: Text(tr('Forget this device?')),
                        content: Text(s.pendingSync > 0
                            ? tr('{0} sales have not reached the back office yet. They will be lost.', [s.pendingSync])
                            : tr('It will need signing in again to take sales.')),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Forget it'))),
                        ],
                      ),
                    ) ==
                    true;
            if (ok) await ref.read(tapProvider.notifier).forgetPhone();
          },
        ),
      ]),
      const SizedBox(height: 16),
      Center(child: Text('$appName · ${ref.read(tapProvider.notifier).terminalName}', style: t.bodySmall)),
      const AppVersionLine(),
    ]);
  }
}

/// The accent this device wears: a row of swatches under Day and Night. The
/// key to press next (Send, Pay, Tap) takes the chosen colour; table states
/// keep theirs.
class _AccentPicker extends ConsumerWidget {
  const _AccentPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(accentProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      // Centred, title and swatches alike, each row of colours in the middle
      // of the page at any width (owner, 2026-11-26: "colors in the settings
      // are not center").
      child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Text(tr('Colour'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(current.name, textAlign: TextAlign.center, style: TextStyle(color: context.goMuted)),
        const SizedBox(height: 10),
        const SizedBox(width: double.infinity, child: AccentSwatches(alignment: WrapAlignment.center)),
      ]),
    );
  }
}

/// The corner radius of the venue's logo beside its name on the idle and PIN
/// screens, 4 to 9 points (owner, 2026-12-12). A venue setting (back office,
/// Vesopa Go options > Look), so every device follows it; a manager changes
/// it here too. Others see it, with who can change it.
class _MarkRadiusTile extends ConsumerStatefulWidget {
  const _MarkRadiusTile();

  @override
  ConsumerState<_MarkRadiusTile> createState() => _MarkRadiusTileState();
}

class _MarkRadiusTileState extends ConsumerState<_MarkRadiusTile> {
  /// While dragging and saving, else the venue's.
  double? _value;
  bool _saving = false;

  Future<void> _save(double v) async {
    final s = ref.read(tapProvider);
    final clerk = s.clerk;
    if (clerk == null) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(apiProvider).setMarkRadius(v, clerkId: clerk.id, pin: clerk.pin);
      await ref.read(tapProvider.notifier).refresh();
      messenger.showSnackBar(SnackBar(content: Text(tr('Logo corners: {0} px on every device of the venue.', [v.round()]))));
    } on TapApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _value = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final venue = s.config.go.markRadius;
    final v = _value ?? venue;
    final manager = !s.demo && (s.clerk?.can(TillPermission.isManager) ?? false);
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(children: [
        SizedBox(width: 48, height: 48, child: Center(child: VenueMark(key: const ValueKey('radius-preview'), height: 44, maxWidth: 48, radius: v))),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Logo corners · {0} px', [v.round()]), style: t.titleSmall),
            Text(manager ? tr('On the idle and PIN screens, every device of the venue') : tr('A manager can change this'),
                style: t.bodySmall?.copyWith(color: context.goMuted)),
            Slider(
              key: const ValueKey('mark-radius'),
              value: v,
              min: 4,
              max: 9,
              divisions: 5,
              label: tr('{0} px', [v.round()]),
              onChanged: manager && !_saving ? (x) => setState(() => _value = x) : null,
              onChangeEnd: manager && !_saving ? (x) => x == venue ? setState(() => _value = null) : _save(x) : null,
            ),
          ]),
        ),
      ]),
    );
  }
}

class _ReceiptPrinterTile extends StatefulWidget {
  const _ReceiptPrinterTile();
  @override
  State<_ReceiptPrinterTile> createState() => _ReceiptPrinterTileState();
}

class _ReceiptPrinterTileState extends State<_ReceiptPrinterTile> {
  String _target = '';

  @override
  void initState() {
    super.initState();
    receiptPrinter().then((v) => mounted ? setState(() => _target = v) : null);
  }

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(Icons.print_rounded),
        title: Text(tr('Receipt printer')),
        subtitle: Text(_target.isEmpty ? tr('None: AirPrint or Android printing, if the venue allows it') : tr('Network printer at {0}', [_target])),
        // Find it on the Wi-Fi, as the till's printers page does.
        trailing: kIsWeb
            ? null
            : OutlinedButton.icon(
                onPressed: () async {
                  final ip = await pickPrinter(context);
                  if (ip == null) return;
                  await setReceiptPrinter(ip);
                  if (mounted) setState(() => _target = ip);
                },
                icon: const Icon(Icons.wifi_find_rounded),
                label: Text(tr('Scan')),
              ),
        onTap: () async {
          final ctl = TextEditingController(text: _target);
          final v = await showDialog<String>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(tr('Receipt printer')),
              content: TextField(
                controller: ctl,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: tr('IP address'), hintText: tr('192.168.1.50 or 192.168.1.50:9100'), helperText: tr('Empty for none')),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
                FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(tr('Save'))),
              ],
            ),
          );
          if (v == null) return;
          await setReceiptPrinter(v);
          if (mounted) setState(() => _target = v);
        },
      );
}
