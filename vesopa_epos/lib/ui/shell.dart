import 'licence_panel.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/constants.dart';
import '../data/display_link.dart';
import '../data/swipe_cards.dart';
import '../data/hardware.dart';
import '../data/printer_settings.dart';
import '../data/terminal_sync.dart';
import '../printing/print_drive_connector.dart';
import '../data/lan/lan_link.dart';
import '../data/lan/lan_service.dart';
import '../data/lan/offline_money.dart';
import '../data/app_update.dart';
import '../data/customer_display.dart';
import '../data/dinein_orders.dart' show allergenLabelsProvider;
import '../data/loyalty_schemes.dart' show LoyaltyScheme;
import '../data/local/database.dart';
import '../data/customer_display_control.dart' show clearCustomerCode;
import '../data/device_registry.dart';
import '../data/display_pairing.dart';
import '../data/session_controller.dart';
import '../data/staff_bills.dart';
import '../data/staff_repository.dart' show defaultScreenFor;
import '../data/staff_session.dart';
import '../data/sync_service.dart';
import '../data/terminal_identity.dart';
import '../data/terminal_number.dart';
import 'terminal_picker.dart';
import 'teya_pair_prompt.dart';
import '../payments/teya_provider.dart' show teyaConfigProvider;
import '../data/terminal_service.dart';
import '../data/till_seat.dart';
import '../data/training_mode.dart';
import '../main.dart';
import '../data/update_prefs.dart';
import 'layout.dart';
import 'about_page.dart';
import 'card_actions.dart';
import 'functions_page.dart';
import 'gym_page.dart';
import 'memberships_page.dart';
import 'tickets_page.dart';
import 'logout_dialog.dart';
import 'nav_panel_controller.dart';
import 'pair_request_overlay.dart';
import 'placeholder_page.dart';
import 'products_page.dart';
import 'stock_page.dart';
import 'settings_page.dart';
import 'receipts_page.dart';
import 'recovery_page.dart';
import 'reports_page.dart';
import 'sale_page.dart';
import 'swipe_listener.dart';
import 'tables_page.dart';
import 'theme.dart';
import 'widgets/pos_message.dart';
import 'widgets/nav_rail.dart';
import 'widgets/till_top_bar.dart';
import 'dinein_toasts.dart';
import 'package:drift/drift.dart' show innerJoin, BooleanExpressionOperators;
import 'connected_devices_page.dart' show testPrinter, tillEquipment;
import 'printers_page.dart' show printerSettingsProvider;
import '../payments/dojo_config.dart' show dojoConfigProvider;
import '../printing/printer_transport.dart' show PrinterConfig;
import 'package:intl/intl.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// The till frame: fixed nav rail on the left, the selected page beside it.
class PosShell extends ConsumerStatefulWidget {
  const PosShell({super.key});

  @override
  ConsumerState<PosShell> createState() => _PosShellState();
}

class _PosShellState extends ConsumerState<PosShell> {
  int _index = 0;
  String? _orderId;

  /// No bill with anything on it is on screen: the moment a till may close
  /// for an update.
  bool _betweenSales() {
    if (!mounted) return false;
    final id = _orderId;
    if (id == null) return true;
    return !(ref.read(orderLinesProvider(id)).value?.isNotEmpty ?? false);
  }

  /// Which bill the customer display is following.
  ///
  /// The shell owns the *subscription* because it is the only thing that knows
  /// which bill is in front of the customer — the sale page is rebuilt,
  /// replaced and swapped between orders, and a publisher owned by it would
  /// restart on every one of those. The feed itself is shared (see
  /// `customerDisplayProvider`), because the payment screen writes to it too.
  StreamSubscription<void>? _displayFeed;
  StreamSubscription<String>? _displayMembers;
  PrintDriveConnector? _printDrive;

  /// Says "this till is running" for any customer display on this machine.
  ///
  /// A display cannot ask whether a process is running — there is no supported
  /// way to do that from a sandboxed application — so the till says so, every
  /// few seconds, and the display judges by the timestamp. See
  /// data/display_pairing.dart.
  Timer? _presence;

  /// Asks the back office, every couple of minutes, whether this till has been
  /// signed out from Devices. See data/till_seat.dart.
  Timer? _seatWatch;

  /// Set once the till knows it has been signed out, so the message is said
  /// once and the sign-out is not started twice.
  bool _releasing = false;

  /// Held for [dispose], which cannot `ref.read` a container that may already
  /// have gone.
  String? _presenceDeviceId;
  DisplayPairing? _presencePairing;

  /// Held rather than read through `ref` each time, because [dispose] needs it
  /// and a `ref.read` there is a read against a container that may already have
  /// gone.
  late final CustomerDisplayFeed _display;

  /// Why the till could not open a bill, when it could not.
  ///
  /// This used to be nowhere: [_newOrder] awaited a database write and, if that
  /// threw, simply never set [_orderId] — leaving the shell drawn, the tab bar
  /// drawn, "Online" drawn, and a spinner where the sale buttons go. For ever,
  /// with the exception swallowed. That is the screen a broken migration put in
  /// front of an operator, and there was nothing on it to act on.
  Object? _openFailure;

  /// Lets the desktop title bar's Settings button open the nav drawer, which is
  /// otherwise only reachable from an AppBar's automatic hamburger.
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    // Once, after an update: what is new, in a few plain lines (Settings,
    // Updates turns it off).
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final notes = await whatsNewToShow();
      if (notes == null || notes.isEmpty || !mounted || !ref.read(updatePrefsProvider).whatsNew) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.auto_awesome, size: 36),
          title: Text(tr('What\'s new in {0}', [VesopaBrand.appVersion])),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final n in notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(padding: EdgeInsets.only(top: 2, right: 8), child: Icon(Icons.check_circle, size: 18)),
                  Expanded(child: Text(tr(n))),
                ]),
              ),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Got it')))],
        ),
      );
    });
    // Which of the venue's terminals this till is, asked once after a sign-in
    // (Nicky, 2026-11-18). After the note above, so the two never overlap.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      while (ModalRoute.of(context)?.isCurrent == false) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (!mounted) return;
      }
      await askTerminalNumberIfNeeded(context, ref);
    });
    // Start syncing only once the terminal knows which venue it belongs to —
    // before sign-in there is no catalogue to pull.
    ref.read(syncServiceProvider).start();
    // And the venue's shared open bills, for the same reason and at the same
    // moment: before sign-in there is no venue whose tables this terminal
    // could be showing. A no-op on a till that is not commissioned for it.
    //
    // Listened to, not read once (2026-11-16, Pontardawe: "can't get the table
    // plan to sync"). A provider nobody listens to is never rebuilt, so the
    // sync that started in the till's first moment kept the placeholder name
    // "Till" for the whole day. Two tills both pushing as "Till" each took the
    // other's tables for its own and never drew them.
    ref.listenManual<void>(billSyncRunnerProvider, (_, _) {});
    _display = ref.read(customerDisplayProvider);
    unawaited(_announceThisMachine());
    unawaited(_readCardRules());
    unawaited(_readGymRules());
    unawaited(_readModules());
    unawaited(_startPresence());
    // Practice bills left from a till switched off mid-training. Cleared before
    // the first bill opens; a failure here costs nothing but a stale practice
    // table, seen only by the next trainee.
    unawaited(
      ref
          .read(orderRepositoryProvider)
          .sweepPracticeBills()
          .then<void>((_) {}, onError: (Object _) {}),
    );
    // Carry on with the bill that was open when the till last closed (an
    // update restart, or a crash), else a new one.
    unawaited(_resumeOrNew());
    // A customer's card at the display counts as one swiped here.
    _displayMembers ??= DisplayLinkHub.instance.memberScans.listen((code) {
      if (mounted) handleSwipedCard(context, ref, SwipedCard(raw: code, number: code), orderId: _orderId);
    });
    _seatWatch = Timer.periodic(
      const Duration(minutes: 2),
      (_) => unawaited(_checkSeat()),
    );
    unawaited(_checkSeat());
  }

  /// Follow a sign-out made from the back office.
  ///
  /// The sales go first: they are sent without the terminal token (they are
  /// keyed by the venue), so a released till can still deliver every one. Only
  /// when none is left does the till go back to the sign-in screen. Until then
  /// it says what it is waiting for, and tries again on the next check.
  Future<void> _checkSeat() async {
    final token = ref.read(sessionProvider).terminalToken;
    if (token == null) return;
    final seat = await checkTillSeat(ref.read(apiBaseProvider), token);
    if (seat.status != SeatStatus.signedOut || !mounted) return;

    final sync = ref.read(syncServiceProvider);
    try {
      await sync.flush();
    } catch (_) {
      // Counted below either way.
    }
    final db = ref.read(databaseProvider);
    final pending = (await db.select(db.outboxEntries).get()).length;
    if (!mounted) return;
    if (pending > 0) {
      if (!_releasing) {
        _releasing = true;
        PosMessenger.error(
          context,
          tr('This till was signed out from the back office. It will sign out as soon as its last {0} sale(s) reach the server.', [pending]),
        );
      }
      return;
    }

    _releasing = true;
    _seatWatch?.cancel();
    await db.delete(db.products).go();
    await db.delete(db.mixMatchProducts).go();
    await db.delete(db.mixMatchDeals).go();
    await ref.read(sessionControllerProvider.notifier).signOut();
  }

  /// Load the venue's card prefixes, then refresh them.
  ///
  /// Stored first and pulled second, so a till with no network starts reading
  /// cards immediately with whatever it had last — and a brand new one starts
  /// with the defaults, which are this venue's real numbers. A reader that only
  /// worked once the broadband was up would be a staff card that cannot unlock
  /// the till at the one moment it matters.
  /// Start saying that this till is here, and keep saying it.
  ///
  /// The heartbeat runs whether or not anybody has signed in: "installed and
  /// running but signed out" is a state the display needs to be able to tell
  /// apart from "not running at all", because the two call for completely
  /// different things from whoever is standing in front of the screen.
  Future<void> _startPresence() async {
    final pairing = ref.read(displayPairingProvider);
    final deviceId = await terminalDeviceId();
    if (!mounted) return;
    _presenceDeviceId = deviceId;
    _presencePairing = pairing;

    Future<void> beat() async {
      final session = ref.read(sessionControllerProvider).value;
      await pairing.announcePresence(
        deviceId: deviceId,
        terminalName: ref.read(terminalNameProvider),
        venueName: session?.venueName ?? '',
        appVersion: VesopaBrand.appVersion,
        signedIn: session?.signedIn ?? false,
      );
    }

    await beat();
    _presence = Timer.periodic(tillPresenceInterval, (_) => unawaited(beat()));
  }

  Future<void> _readCardRules() async {
    final cards = ref.read(cardRepositoryProvider);
    await cards.load();
    if (!mounted) return;
    // The pull is a courtesy. Nothing waits on it and a failure is not reported
    // anywhere: the till carries on with what it had.
    await cards.sync();
    if (!mounted) return;
    // Anything already on screen that is laid out from these rules -- the Swipe
    // cards page, chiefly -- watches this rather than the repository, which
    // mutates in place and so never looks changed. See cardRulesRevisionProvider.
    ref.read(cardRulesRevisionProvider.notifier).bump();
    setState(() {});
  }

  /// The sections this venue's rail carries.
  ///
  /// Read from the gym rules rather than held in state, because they arrive
  /// from the back office some seconds after the till has drawn its first
  /// frame, and can change again while somebody is standing at the till.
  ///
  /// Every use of the list goes through here, including the ones that look up
  /// an index -- see [_sectionLabel] for why that matters.
  List<NavDestination> get _destinations {
    // The Memberships module, from /till/modules. Watched through the
    // revision for the same reason the gym is: the object mutates in place.
    ref.watch(tillModulesRevisionProvider);
    return navDestinationsFor(
      gym: ref.watch(gymRepositoryProvider).settings.enabled,
      members: ref.watch(tillModulesProvider).memberships,
      tickets: ref.watch(tillModulesProvider).events,
    );
  }

  /// The label of whichever section is showing.
  ///
  /// Clamped, and that is not defensive tidiness. `_index` is a position in a
  /// list whose LENGTH changes: a manager switching the gym on adds a row, and
  /// switching it off takes one away underneath a till that is sitting on
  /// About. Without this, that till reads one past the end and crashes.
  String get _sectionLabel {
    final list = _destinations;
    if (list.isEmpty) return tr('Sale');
    return list[_index.clamp(0, list.length - 1)].label;
  }

  /// Load the venue's gym rules, then refresh them.
  ///
  /// Stored first and pulled second, exactly as the card rules are, and for a
  /// sharper version of the same reason: this is a door. A gym that could not
  /// let anybody in until the broadband came up would be a gym that cannot open
  /// at six in the morning, which is when a good half of its members arrive.
  ///
  /// The pull also re-reads the member roster and drains anything that was
  /// queued while the line was down. Nothing waits on any of it.
  Future<void> _readGymRules() async {
    final before = _sectionLabel;
    final gym = ref.read(gymRepositoryProvider);
    await gym.load();
    if (!mounted) return;
    await gym.sync();
    if (!mounted) return;
    // Anything laid out from these rules -- the Gym page, the nav rail, the gym
    // section in Settings -- watches this rather than the repository, which
    // mutates in place and so never looks changed.
    ref.read(gymSettingsRevisionProvider.notifier).bump();

    // Hold the section the operator is actually looking at.
    //
    // Adding or removing Gym shifts every index after it, so a till sitting on
    // Settings would silently become a till sitting on Reports the moment a
    // manager saved the gym switch in the back office. The label is the thing
    // that means something; the index is only where it happens to live.
    final was = before;
    setState(() {
      final now = _destinations.indexWhere((d) => d.label == was);
      if (now >= 0) _index = now;
    });
  }

  /// Load which modules this venue runs, then refresh them.
  ///
  /// Stored first and pulled second, like the gym rules, and holding the
  /// section on screen by its label for the same reason: Members appearing or
  /// going shifts every index after it.
  Future<void> _readModules() async {
    final before = _sectionLabel;
    final modules = ref.read(tillModulesProvider);
    await modules.load();
    if (!mounted) return;
    ref.read(tillModulesRevisionProvider.notifier).bump();
    await modules.sync();
    if (!mounted) return;
    ref.read(tillModulesRevisionProvider.notifier).bump();
    setState(() {
      final now = _destinations.indexWhere((d) => d.label == before);
      if (now >= 0) _index = now;
    });
  }

  /// `modules` is what the back office broadcasts when a manager switches one
  /// on or off; `gym` goes with it when the gym door is the one switched.
  void _watchModules() {
    ref.listen(syncEventsProvider, (_, next) {
      final type = next.value?.type;
      if (type == 'modules' || type == 'gym') unawaited(_readModules());
    });
  }

  /// Re-read the gym rules when the back office changes them.
  ///
  /// `gym` is the event PUT /api/gym/settings broadcasts. Switching the gym on
  /// has to make the section appear on every till in the venue without anybody
  /// restarting one -- and switching it off has to take it away just as
  /// promptly, because a Gym page still sitting there is a page whose every
  /// request now answers 404.
  ///
  /// `cards` as well, because the gym prefix lives on the card settings row and
  /// a manager who changes it there has changed which cards open the door.
  void _watchGymRules() {
    ref.listen(syncEventsProvider, (_, next) {
      final type = next.value?.type;
      if (type == 'gym' || type == 'cards') unawaited(_readGymRules());
    });
  }

  /// Re-read the card rules when the back office changes them.
  ///
  /// The rules were read once, at start-up, and nothing brought them back. That
  /// was survivable while they were only prefixes -- a venue sets those once and
  /// never touches them again -- and stopped being survivable when they grew the
  /// two switches that decide whether the counter is offered a card at all. A
  /// manager turning those off in the back office and walking out to the till to
  /// check would have found them still there, with no way to tell a setting that
  /// had not arrived from one that does not work.
  ///
  /// `cards` is the event PUT /api/cards/settings already broadcasts. The till
  /// was simply not listening to it.
  void _watchCardRules() {
    ref.listen(syncEventsProvider, (_, next) {
      if (next.value?.type == 'cards') unawaited(_readCardRules());
    });
  }

  /// Re-grant every paired display, and tell the back office what is here.
  ///
  /// Runs once, on the first screen the till draws after sign-in.
  ///
  /// The re-grant is what makes a pairing survive this application being
  /// upgraded, reinstalled, or moved between the .exe and the Store: the
  /// relationship is remembered and the *path* is written afresh from wherever
  /// this build actually writes today. See data/display_pairing.dart. A venue
  /// that has paired its display once never has to do it again, and the class of
  /// fault where a screen quietly follows a folder nobody writes to any more
  /// cannot come back.
  ///
  /// The registration is best-effort and unawaited by anything. A till whose
  /// POST does not land sells exactly as it did; the back office's device list
  /// is a day out of date until the next start.
  Future<void> _announceThisMachine() async {
    final session = ref.read(sessionControllerProvider).value;
    // Nothing to do on a till nobody has signed in: a display is registered
    // against a venue, and there is not one yet.
    if (session == null || !session.signedIn) return;

    final office = session.office ?? '';
    final terminalName = ref.read(terminalNameProvider);
    final pairing = ref.read(displayPairingProvider);

    // Customer displays on another computer reach this till through the back
    // office's WebSocket (data/display_link.dart).
    final deviceId = await terminalDeviceId();
    DisplayLinkHub.instance.configureCloud(
      apiBase: ref.read(apiBaseProvider),
      terminalToken: session.terminalToken,
      terminalDevice: deviceId,
      terminalName: terminalName,
    );

    // The venue's local link (2026-10-27): tables, kitchen tickets, displays
    // on other computers and offline balances over the venue's own network.
    unawaited(() async {
      // The till's own name, not the placeholder it has for its first moment.
      var linkName = terminalName;
      try {
        final real = await ref.read(terminalIdentityProvider.future).timeout(const Duration(seconds: 5));
        if (real.trim().isNotEmpty) linkName = real;
      } catch (_) {}
      await LanService.instance.configure(
        apiBase: ref.read(apiBaseProvider),
        token: session.terminalToken,
        deviceId: deviceId,
        name: linkName,
        version: VesopaBrand.appVersion,
        role: 'till',
      );
      await OfflineMoney.instance.configure(
        apiBase: ref.read(apiBaseProvider),
        token: session.terminalToken,
        deviceId: deviceId,
      );

      // For Vesopa support's Connected devices page (2026-11-02).
      final lan = LanService.instance;
      lan.busy = () async {
        final db = ref.read(databaseProvider);
        final selling = await (db.select(db.orderLines).join([
          innerJoin(db.orders, db.orders.id.equalsExp(db.orderLines.orderId)),
        ])
              ..where(db.orders.status.equals('open') & db.orders.heldBy.isNull())
              ..limit(1))
            .get();
        return selling.isNotEmpty;
      };
      // The master's All tills report (2026-11-15): this till's X on request,
      // and its Z -- closed here, printed here on this till's own printer,
      // and never while a sale is open on it.
      lan.onCall('xreport', (data, from) async {
        final x = await ref.read(sessionRepositoryProvider).xReport(
              terminalName: ref.read(terminalTitleProvider),
              staffName: ref.read(servedByProvider),
            );
        return x.toJson();
      });
      lan.onCall('zreport', (data, from) async {
        final check = lan.busy;
        if (check != null && await check()) {
          throw LanUnavailable(tr('A sale is open on {0}. Finish or save it first.', [ref.read(terminalNameProvider)]));
        }
        final by = data is Map ? '${data['by'] ?? ''}'.trim() : '';
        final z = await ref.read(sessionRepositoryProvider).zReport(
              terminalName: ref.read(terminalTitleProvider),
              staffName: by.isEmpty ? ref.read(servedByProvider) : by,
            );
        ref.invalidate(xReportProvider);
        ref.read(lastZReportProvider.notifier).set(z);
        unawaited(printTillReport(ref, z).catchError((Object _) {}));
        return z.toJson();
      });
      lan.extraReport = () async => tillEquipment(
            ref.read(printerSettingsProvider).value?.printers ?? const [],
            ref.read(dojoConfigProvider).value,
          );
      lan.testPrinters = () async => [
            for (final p in ref.read(printerSettingsProvider).value?.printers ?? const <PrinterConfig>[])
              await testPrinter(p),
          ];
    }());

    await pairing.refreshGrants(
      office: office,
      terminalName: terminalName,
      venueName: session.venueName,
    );

    // Take down any customer's code left on the screen by a previous run.
    //
    // The sheet puts the venue's own screen back when it closes, and that
    // covers every graceful exit. It covers nothing else: a till that is killed,
    // crashes, or has its power pulled while a code is up leaves that code on a
    // screen facing the room until somebody notices — and nobody is watching a
    // customer display for faults, which is the whole reason it is worth a write
    // to avoid.
    //
    // A code is a transient thing belonging to one customer at one moment. It
    // never survives a restart on purpose, so clearing it here costs nothing and
    // closes the only hole left.
    await clearCustomerCode();

    final registry = ref.read(deviceRegistryProvider);
    if (!registry.canRegister) return;

    // The hardware report for the back office and admin.vesopa.com, every ten
    // minutes, under the same machine id as the device list.
    final machineId = await terminalDeviceId();
    startTerminalSettingsPush(apiBase: registry.apiBase);
    // Documents sent to this till's printers online (printing/print_drive_connector.dart).
    final store = PrinterSettingsStore();
    _printDrive?.stop();
    _printDrive = PrintDriveConnector(
      apiBase: registry.apiBase,
      token: registry.terminalToken ?? '',
      deviceId: machineId,
      printers: () async => (await store.load()).printers,
    )..start();
    HardwareReporter.start(
      apiBase: registry.apiBase,
      token: registry.terminalToken ?? '',
      deviceId: machineId,
      app: 'till',
      appVersion: VesopaBrand.appVersion,
      deviceName: terminalName,
      localLink: () => LanService.instance.node?.isHub == true
          ? 'main till'
          : LanService.instance.node?.linked == true
              ? 'linked'
              : 'waiting',
    );

    await registry.register(
      describeDevices(
        terminalDeviceId: machineId,
        terminalName: terminalName,
        appVersion: VesopaBrand.appVersion,
        signedInAs: session.email,
        displays: await pairing.paired(),
      ),
    );
  }

  @override
  void dispose() {
    _presence?.cancel();
    _seatWatch?.cancel();
    // Say the till has gone, so a display on this machine stops offering a code
    // the moment the till closes rather than twenty seconds later. Best effort:
    // a till that loses power says nothing, which is why the display judges by
    // the timestamp and not by whether this file exists.
    // Read in _startPresence: `ref` cannot be used here (it threw "Using ref
    // when a widget is about to or has been unmounted", so the display was
    // never told the till had gone).
    final deviceId = _presenceDeviceId;
    final pairing = _presencePairing;
    if (deviceId != null && pairing != null) {
      unawaited(pairing.withdrawPresence(deviceId));
    }
    _displayFeed?.cancel();
    // Put the customer's screen back to adverts rather than leaving the last
    // bill of the night on it.
    //
    // Forced past the thank-you hold: the till is closing, so there is no next
    // sale to replace it and nothing left running to take it down later.
    unawaited(_display.clear(force: true));
    super.dispose();
  }

  /// The line under a member's name on the customer display: their plan,
  /// member number and the day the membership runs to. Null when the bill
  /// has nobody on it, or nothing worth saying about them.
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  Future<String?> _memberDetail(AppDatabase db, Order order) async {
    if (order.customerId == null) return null;
    final parts = <String>[];
    final scheme = LoyaltyScheme.decode(order.customerScheme);
    if (scheme != null && scheme.name.trim().isNotEmpty) parts.add(scheme.name.trim());
    final no = order.customerMemberNo;
    if (no != null && no.toString().trim().isNotEmpty) parts.add('No. ${no.toString().trim()}');
    try {
      final c = await (db.select(db.customers)
            ..where((t) => t.id.equals(order.customerId!)))
          .getSingleOrNull();
      final e = c?.membershipExpiry;
      if (e != null) parts.add(tr('until {0}', ['${e.day} ${tr(_months[e.month - 1])} ${e.year}']));
    } catch (_) {
      // The line is a nicety; a lookup that fails leaves it off.
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Follow [orderId] on the customer display.
  ///
  /// Re-subscribed rather than filtered, so switching to another table stops
  /// publishing the one before it immediately — a customer standing at the
  /// counter must never see the previous table's bill.
  void _followOnDisplay(String? orderId) {
    _displayFeed?.cancel();
    _displayFeed = null;

    if (orderId == null) {
      unawaited(_display.clear());
      return;
    }

    final repo = ref.read(orderRepositoryProvider);
    final db = ref.read(databaseProvider);
    _displayFeed = repo
        .watchOrder(orderId)
        .asyncMap((order) async {
          final lines = await repo.watchLines(orderId).first;
          return snapshotFor(
            lines: lines,
            notifyDisplay: ref.read(tillSettingsProvider).notifyDisplayEnabled,
            // Only the products on this bill, so a large catalogue is not read
            // into memory to draw four lines on a screen that repaints on
            // every tap.
            allergensByPlu: await _allergensFor(
              db,
              lines,
              ref.read(allergenLabelsProvider).value ?? const {},
            ),
            subtotalMinor: order.subtotalMinor,
            discountMinor: order.discountMinor,
            taxMinor: order.taxMinor,
            totalMinor: order.totalMinor,
            // Who is on the bill, for the screen facing them. Both null on
            // most sales, and the display then draws nothing rather than an
            // empty greeting -- see bill_panel.dart.
            //
            // The venue can turn the name off and keep the greeting: a screen
            // that says "Welcome Mrs Protheroe -- 1,240 points" is a sentence
            // the next person in the queue can read from the other side of the
            // counter, and that is their objection to make.
            customerName: ref.read(tillSettingsProvider).customerDisplayShowMember
                ? order.customerName
                : null,
            customerPoints:
                ref.read(tillSettingsProvider).customerDisplayShowMember
                    ? order.customerPoints
                    : null,
            customerDetail:
                ref.read(tillSettingsProvider).customerDisplayShowMember
                    ? await _memberDetail(db, order)
                    : null,
            greeting: ref.read(tillSettingsProvider).customerDisplayGreeting,
          );
        })
        .listen(
          (snapshot) => unawaited(_display.publish(snapshot)),
          // A database stream that ends badly must not take the till's shell
          // down. The display stops updating; the sale carries on.
          onError: (Object _) {},
          cancelOnError: false,
        );
  }

  /// The allergens declared for the products on this bill, PLU by PLU.
  ///
  /// Read from the till's own catalogue rather than from the server, so the
  /// screen facing the customer keeps saying what is in the food on a terminal
  /// whose network has gone. A declaration about food is not something to hide
  /// behind a working connection.
  ///
  /// A row with nothing stored is left out of the map entirely, which the
  /// display reads as "nobody has declared anything" — deliberately not as
  /// "this contains none of the fourteen".
  static Future<Map<int, List<String>>> _allergensFor(
    AppDatabase db,
    List<OrderLine> lines,
    Map<String, String> labels,
  ) async {
    // No words, nothing to draw. A raw code on a screen facing a customer —
    // "tree_nuts" — is worse than a line that is not there, and the display
    // cannot resolve one itself: it has no network by design.
    if (labels.isEmpty) return const {};

    final plus = lines.map((l) => l.pluId).toSet();
    if (plus.isEmpty) return const {};
    try {
      final rows = await (db.select(
        db.products,
      )..where((p) => p.pluId.isIn(plus))).get();
      final out = <int, List<String>>{};
      for (final row in rows) {
        final stored = row.allergens;
        if (stored == null || stored.trim().isEmpty) continue;
        final decoded = jsonDecode(stored);
        if (decoded is! List || decoded.isEmpty) continue;
        final words = [for (final code in decoded) ?labels['$code']];
        if (words.isNotEmpty) out[row.pluId] = words;
      }
      return out;
    } catch (_) {
      // A catalogue read that fails must not stop the customer seeing their
      // bill. They get the bill without the allergen line, which is what every
      // release before this one showed.
      return const {};
    }
  }

  Future<void> _resumeOrNew() async {
    try {
      final id = await ref.read(orderRepositoryProvider).unfinishedOrder();
      if (id != null && mounted) {
        setState(() {
          _orderId = id;
          _openFailure = null;
        });
        _followOnDisplay(id);
        return;
      }
    } catch (_) {
      // Fall through to a new bill.
    }
    await _newOrder();
  }

  Future<void> _newOrder() async {
    try {
      final id = await ref.read(orderRepositoryProvider).openOrder();
      if (!mounted) return;
      setState(() {
        _orderId = id;
        _openFailure = null;
      });
      _followOnDisplay(id);
    } catch (e) {
      // The local database would not answer. Nothing else on this screen can
      // work without it, so say so and offer the repair rather than spin.
      if (mounted) setState(() => _openFailure = e);
    }
  }

  /// The person on the till has changed: signed on over somebody, signed off,
  /// or timed out.
  ///
  /// Nicki, Pontardawe RFC, 2026-10-15: "When someone signs on the till over
  /// someone else the check view must either be what that particular user had
  /// on the check view before signing off or blank. They can NOT sign on and
  /// have someone else's sale in the check view." This used to leave the bill
  /// on screen for whoever came next.
  ///
  /// So a bill with something on it is held for the person who rang it, and
  /// whoever signs on gets the bill they held, or a new one. Who holds what is
  /// kept on the till, so it survives a restart.
  ///
  /// A table's bill counts too (2026-11-06, Carys on Steffi's Table 35: "my
  /// order goes straight to Steffi's"). It used to stay on screen, and the next
  /// person's items went onto a table that was not theirs. It goes back on the
  /// table plan, where anyone can still open it on purpose.
  ///
  /// They run one at a time, see [_staffQueue]: signing off and straight back on
  /// is two of these, and they share the held list.
  Future<void> _staffChanged(int? previous, int? next) async {
    final orders = ref.read(orderRepositoryProvider);
    final held = await _heldBills();
    final onScreen = _orderId;

    final move = await handOverBill(
      orders: orders,
      tables: ref.read(tableRepositoryProvider),
      held: held,
      onScreen: onScreen,
      previous: previous,
      next: next,
    );
    await _saveHeldBills(held);
    if (!mounted) return;

    // Only move off the bill on screen when it belongs to somebody else.
    final target = move.target;
    if (target != null && target != onScreen) {
      await _switchToOrder(target);
    } else if (move.leave) {
      await _newOrder();
    }

    // Nothing held here for them: a sale of theirs open on another till or on
    // Vesopa Go follows them to this one, offered and then taken over, so the
    // same clerk sees the same sale wherever they sign on (owner, 2026-11-07).
    // Never anyone else's: only their own staff id.
    if (target == null && next != null && mounted) {
      final elsewhere = await orders.saleHeldElsewhereFor(next);
      if (elsewhere != null && mounted) {
        final take = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            icon: const Icon(Icons.devices_rounded, size: 36),
            title: Text(tr('Carry on your sale here?')),
            content: Text(
              tr('You have a sale open on {0}: {1}.', [elsewhere.heldBy, NumberFormat.currency(locale: 'en_GB', symbol: '£').format(elsewhere.totalMinor / 100)]),
              textAlign: TextAlign.center,
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Not now'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Bring it here'))),
            ],
          ),
        );
        if (take == true && mounted) {
          try {
            await ref.read(billSyncProvider).claim(elsewhere.id);
            if (mounted) await _switchToOrder(elsewhere.id);
          } catch (e) {
            if (mounted) PosMessenger.error(context, tr('Could not bring the sale over: {0}', [e]));
          }
        }
      }
    }

    // The screen this person starts on, from the back office, else the
    // venue's home screen. Without that second part they stayed on whatever
    // page the last person left up (Pontardawe RFC, 2026-11-06: "I need all
    // staff to default to the draughts page", and 19 of 22 had none of their
    // own).
    if (next != null && mounted) {
      final screen = await defaultScreenFor(next);
      if (!mounted) return;
      final open = ref.read(openScreenProvider.notifier);
      screen != null ? open.open(screen) : open.home();
    }
  }

  /// [_staffChanged] calls, one after another.
  Future<void> _staffQueue = Future<void>.value();

  static const _heldKey = 'staff_held_bills';

  Future<Map<String, String>> _heldBills() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_heldKey);
      final map = raw == null ? null : jsonDecode(raw);
      return map is Map ? {for (final e in map.entries) '${e.key}': '${e.value}'} : <String, String>{};
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> _saveHeldBills(Map<String, String> held) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_heldKey, jsonEncode(held));
    } catch (_) {
      // Not remembered across a restart; nothing worse.
    }
  }

  /// A training account has signed on, or signed off.
  ///
  /// Every part of the till acts on the bill's own flag, not on who is signed
  /// on, so the bill on screen has to change kind with the person:
  ///
  ///  * an empty bill simply becomes the other kind;
  ///  * a trainee signing on over a real bill with something on it is signed
  ///    straight off again -- that bill is a real customer's, and a practice
  ///    sale on it would never reach the back office;
  ///  * a trainee signing off leaves a practice bill behind, which is cleared:
  ///    it was never going to be paid for.
  Future<void> _trainingChanged(bool training) async {
    final id = _orderId;
    if (id == null) return;
    final orders = ref.read(orderRepositoryProvider);
    final order = await orders.orderOnce(id);
    if (order == null || order.training == training || !mounted) return;

    final lines = await orders.linesOnce(id);
    if (lines.isEmpty) {
      await orders.matchTraining(id, training);
      return;
    }

    if (training) {
      ref.read(staffSessionProvider.notifier).signOff();
      if (mounted) {
        PosMessenger.error(
          context,
          tr('Training cannot start on a bill with something on it. Pay or park this bill, then sign on for training.'),
        );
      }
      return;
    }

    await orders.discardPracticeBill(id);
    if (!mounted) return;
    await _newOrder();
    if (mounted) {
      PosMessenger.info(context, tr('Training over: the practice bill was cleared.'));
    }
  }

  /// Sign out. The dialog verifies the password against the live server and
  /// refuses while this terminal still holds sales the server has never seen.
  Future<void> _logout() async {
    final done = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const LogoutDialog(),
    );

    if (done == true) {
      // Give the till licence back, so another machine can be signed in
      // without a manager releasing this one from Devices.
      final token = ref.read(sessionProvider).terminalToken;
      if (token != null) {
        await releaseTillSeat(ref.read(apiBaseProvider), token);
      }

      // Wipe this venue's cached catalogue and deals. Without this, a terminal
      // re-commissioned to another office would open showing the previous
      // office's products.
      final db = ref.read(databaseProvider);
      await db.delete(db.products).go();
      await db.delete(db.mixMatchProducts).go();
      await db.delete(db.mixMatchDeals).go();

      // Clearing the session drops the app back to the sign-in screen, which is
      // what the next person on this terminal should see.
      await ref.read(sessionControllerProvider.notifier).signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Pull the venue's receipt branding down once the till is running, so the
    // first receipt of the day already carries the logo and footer. Watched
    // here rather than at print time: printing must read a cache, never wait
    // on the network.
    ref.watch(brandingRefreshProvider);
    ref.watch(commerceRefreshProvider);

    // Registered here because ref.listen belongs in build(). It is idempotent
    // across rebuilds -- Riverpod replaces the subscription rather than adding
    // a second one.
    _watchCardRules();
    _watchGymRules();
    _watchModules();

    /*
     * A LAPSED LICENCE REPLACES THE SHELL, for the same reason a failure to
     * open a bill does: a till that may not sell cannot do anything the tabs
     * behind it offer either, and leaving them there invites somebody to try.
     *
     * `.value` is null while it loads AND when the server could not be asked,
     * so both of those carry on into the till. Locking has to be something we
     * were TOLD, never something we assumed from silence -- a venue must not
     * lose its till because a licence lookup timed out.
     */
    final licence = ref.watch(licenceProvider).value;
    // A product Vesopa paused locks between sales, never in the middle of
    // one: the bill on screen is a customer at the counter, and it is paid or
    // parked first. Only watched once locked, so a sale does not rebuild this.
    final onScreen = _orderId;
    final midSale = licence != null &&
        licence.locked &&
        licence.held &&
        onScreen != null &&
        (ref.watch(orderLinesProvider(onScreen)).value?.isNotEmpty ?? false);
    if (licence != null && licence.locked && !midSale) {
      return LicenceLockedPage(
        state: licence,
        onRetry: () => ref.invalidate(licenceProvider),
      );
    }

    // The version this till's venue is set to on admin.vesopa.com (Versions),
    // when it is not this one: fetched quietly, then offered as Update now or
    // On next start. Only between sales, never over a bill being rung up --
    // the next licence check asks again. See data/app_update.dart.
    // A till the back office set to Teya, with no card machine paired yet:
    // asked once (ui/teya_pair_prompt.dart).
    ref.listen(teyaConfigProvider, (_, next) {
      unawaited(maybeAskToPairTeya(context, ref, next.value));
    });

    ref.listen(licenceProvider, (_, next) {
      final update = next.value?.update;
      if (update == null) return;
      unawaited(offerUpdate(
        context,
        update: update,
        appName: tr('Vesopa EPOS'),
        builtVersion: VesopaBrand.appVersion,
        ready: _betweenSales,
        // Before an update restarts the till: every unsent sale goes to the
        // server. Open orders are kept on this computer either way.
        beforeRestart: () => ref.read(syncServiceProvider).flush(),
        prefs: ref.read(updatePrefsProvider),
      ));
    });

    // Shown instead of the shell, not inside it: a till that cannot open a bill
    // cannot do anything the tabs offer either.
    if (_openFailure case final failure?) {
      return RecoveryPage(
        failure: failure,
        onRetry: () async {
          setState(() => _openFailure = null);
          await _newOrder();
        },
      );
    }

    // A bill a clerk has just brought with them from another terminal. The
    // shell is the only thing that can change which bill is on screen, and
    // sign-on happens in three places -- see broughtBasketProvider.
    //
    // Cleared before the switch, not after, so a rebuild mid-switch cannot fire
    // it twice.
    ref.listen<String?>(broughtBasketProvider, (_, next) {
      if (next == null) return;
      ref.read(broughtBasketProvider.notifier).taken();
      unawaited(_switchToOrder(next));
    });

    // Somebody else on the till. Their own held sale, or an empty check --
    // never the last person's (Nicki, Pontardawe RFC). See [_staffChanged].
    ref.listen<int?>(staffSessionProvider.select((s) => s.staff?.id), (previous, next) {
      if (previous == next) return;
      _staffQueue = _staffQueue
          .then((_) => _staffChanged(previous, next))
          .catchError((Object _) {});
    });

    // A trainee signing on or off. The bill on screen must be the kind the
    // person in front of it is allowed to ring -- see [_trainingChanged].
    ref.listen<bool>(trainingModeProvider, (previous, next) {
      if (previous == next) return;
      unawaited(_trainingChanged(next));
    });
    final training = ref.watch(trainingModeProvider);

    final orderId = _orderId;

    // Whether the side menu is fixed on screen or opens from the menu key is
    // the operator's choice now — see NavPanelMode. Default (auto) is fixed on
    // a desktop-width screen and tucked away below it.
    final navMode =
        ref.watch(navPanelControllerProvider).value ?? NavPanelMode.auto;
    final pinned = navMode.isPinnedOn(context.layout);

    // There used to be two bars here, one above the other, both saying who was
    // signed on and whether the till was online — and the venue asked for the
    // top one to go. It could only ever go on the Sale screen, because that is
    // the only place a programmed bar drew, and everywhere else it was the only
    // chrome there was: no shift name, no online state, and no way back to the
    // menu when the rail was tucked away.
    //
    // Now there is one bar. [TillTopBar] draws it on every section, with the
    // page selector pinned at its left where no layout can delete it, and the
    // Sale screen fills the middle of it with the venue's own top bar. See that
    // widget for what happened to everything the fixed strip was carrying.
    final saleScreen = _sectionLabel == 'Sale';

    // The drawer, for when the rail is not fixed. A fixed rail costs ~208px of
    // width permanently, on the screen where the product grid and the bill are
    // already competing for room; behind a menu key it costs nothing until it
    // is wanted.
    //
    // Built only when it will be used: a Scaffold with a drawer it never opens
    // still swallows the edge swipe, which on the Sale screen is the gesture
    // that scrolls the category rail.
    // Staff sign-on is offered wherever there is somebody to sign on — that is,
    // wherever the venue has staff with PINs.
    //
    // It used to also require the idle screen's PIN lock to be on, which tied
    // two separate decisions together: a venue can perfectly well want its
    // sales attributed to whoever rang them up without wanting the screen to
    // lock between customers. What the check does still guard is the case with
    // no answer — a till with no staff list, where a Sign On key would open a
    // PIN pad that could never accept a PIN.
    final staffSession = ref.watch(staffSessionProvider);
    final usesSignOn = ref.watch(canSignOnProvider);
    final onSignOff = usesSignOn && staffSession.signedOn
        ? () => ref.read(staffSessionProvider.notifier).signOff()
        : null;
    // The same slot, carrying whichever of the pair currently applies.
    final onSignOn = usesSignOn && !staffSession.signedOn
        ? () => ref.read(staffSessionProvider.notifier).promptSignOn()
        : null;

    final drawer = pinned
        ? null
        : Drawer(
            child: SafeArea(
              child: PosNavRail(
                destinations: _destinations,
                selected: _index,
                onSelect: (i) {
                  setState(() => _index = i);
                  Navigator.of(context).pop();
                },
                onLogout: () {
                  Navigator.of(context).pop();
                  _logout();
                },
              ),
            ),
          );

    // The fixed rail has no drawer to close, so selecting must not pop — that
    // would take the current route off the navigator instead.
    final fixedRail = PosNavRail(
      destinations: _destinations,
      selected: _index,
      onSelect: (i) => setState(() => _index = i),
      onLogout: _logout,
    );

    // The one bar the till wears, around whatever is put in it.
    //
    // A closure built here rather than a method, because everything it needs —
    // whether the rail is pinned, which of the sign-on pair applies — is state
    // this build has already worked out, and a method would have to watch those
    // providers again from inside another widget's build.
    Widget topBarChrome({Widget? body, bool trailing = true}) => TillTopBar(
      section: _destinations[_index.clamp(0, _destinations.length - 1)],
      destinations: _destinations,
      onSelectSection: (i) => setState(() => _index = i),
      // No menu key when the rail is already on screen: a button that opens a
      // copy of what is visible beside it is noise.
      onOpenMenu: pinned ? null : () => _scaffold.currentState?.openDrawer(),
      onSignOn: onSignOn,
      onSignOff: onSignOff,
      body: body,
      trailing: trailing,
    );

    final body = orderId == null
        ? const Center(child: CircularProgressIndicator())
        : _page(orderId, topBarChrome);

    // Drawn by the shell for every section except Sale, which draws its own —
    // it is the only section with a bill on it, and the venue's top bar is
    // allowed to say what that bill comes to. Both go through the same chrome,
    // so the page selector is in the same place on every screen.
    //
    // A phone is a till too. The AppBar this replaces carried a gear, a section
    // name and the same three badges — the same bar in Material's clothing —
    // and having two of those to keep in step is how the dark-bar-on-a-white-
    // page bug got in.
    //
    // Off the Sale screen the venue's own bar is drawn too, with the keys that
    // act on a bill dimmed — see [VenueTopBarBody]. A venue that has arranged
    // their chrome should meet it on Reports and Settings as well, which is the
    // whole of "one bar, everywhere".
    final venueBar = saleScreen ? null : VenueTopBarBody.of(ref);
    final topBar = saleScreen
        ? null
        : topBarChrome(
            trailing: venueBar == null,
            body: venueBar == null || orderId == null
                ? null
                : VenueTopBarBody(
                    bar: venueBar,
                    orderId: orderId,
                    sectionName: _sectionLabel,
                    onSwitchOrder: _switchToOrder,
                    onNavigate: _goTo,
                  ),
          );

    if (context.useCompactNav && !pinned) {
      return _withCounterHardware(
        Scaffold(
          key: _scaffold,
          drawer: drawer,
          body: Column(
            children: [
              LicenceNoticeStrip(state: licence),
              if (training) const TrainingBar(),
              ?topBar,
              Expanded(child: body),
            ],
          ),
        ),
      );
    }

    return _withCounterHardware(
      Scaffold(
        key: _scaffold,
        drawer: drawer,
        body: Column(
          children: [
            LicenceNoticeStrip(state: licence),
            if (training) const TrainingBar(),
            ?topBar,
            Expanded(
              child: pinned
                  ? Row(
                      children: [
                        fixedRail,
                        VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: Theme.of(context).posLine,
                        ),
                        Expanded(child: body),
                      ],
                    )
                  : body,
            ),
          ],
        ),
      ),
    );
  }

  /// Listen for the card reader across the whole till.
  ///
  /// Wrapped around the shell rather than fitted to the sale screen, because a
  /// card is held out whenever a customer feels like holding one out: mid-sale,
  /// on the payment page, with a dialog open, or with the idle lock covering
  /// everything. The listener installs a keyboard handler, so it hears a swipe
  /// even while the lock screen is drawn on top of this — which is exactly the
  /// case a staff card exists for.
  ///
  /// [_orderId] is read inside the callback rather than captured, so a card
  /// swiped after the clerk has switched tables goes on the bill that is
  /// actually on screen.
  /// The till, with a card reader listening and a pairing request able to
  /// interrupt it.
  ///
  /// The order matters. The pairing sheet is *outside* the card listener, so a
  /// card swiped while the sheet is up is still read — a member of staff
  /// signing on to answer the prompt is exactly the sort of thing that happens
  /// on install day.
  Widget _withCounterHardware(Widget child) =>
      // Orders from tables announce themselves over whatever section is open,
      // so the layer wraps the shell rather than sitting on the sale screen.
      // Inside PairRequestOverlay on purpose: a screen asking to be connected
      // is a full-screen prompt somebody is standing in front of, and an order
      // notification must not land on top of it.
      PairRequestOverlay(
        child: DineInToastLayer(child: _hearingCards(child)),
      );

  Widget _hearingCards(Widget child) => SwipeCardListener(
    // Stood down at the gate: a ticket's QR is typed by the same scanner, and
    // its digits belong in the Tickets page's scan box, not in a member
    // lookup. See tickets_page.dart.
    enabled:
        ref.watch(cardRepositoryProvider).settings.enabled &&
        _sectionLabel != 'Tickets',
    onCard: (card) => handleSwipedCard(
      context,
      ref,
      card,
      orderId: _orderId,
      // A scan that turned out to be a product. Handed to the sale screen
      // rather than rung here — see pendingScanProvider — and the till moves
      // there, because a clerk who scanned a bottle from the Reports page
      // wanted it on the bill, not a message about where the bill is.
      onScannedProduct: (product) async {
        ref.read(pendingScanProvider.notifier).found(product);
        final sale = _destinations.indexWhere((d) => d.label == 'Sale');
        if (sale >= 0 && _index != sale && mounted) {
          setState(() => _index = sale);
        }
      },
    ),
    child: child,
  );

  /// Bring a parked bill onto the till and show it on the sale screen. Recalls
  /// it (flips it back to open) so it is no longer counted as a separate booked
  /// table while it is the active bill.
  Future<void> _switchToOrder(String id) async {
    // A bill another terminal is holding is taken over first. This is the one
    // funnel every route to a parked bill goes through -- the table plan, the
    // picker, the open-bills strip and a clerk bringing their own basket with
    // them -- so the check is here rather than in four places that could
    // disagree.
    final order = await ref.read(orderRepositoryProvider).orderOnce(id);

    // A practice bill only in training and a real one only out of it. The
    // table plan already shows only the right kind; this is the funnel every
    // other route comes through, so it is checked here as well.
    if (order != null && order.training != ref.read(trainingModeProvider)) {
      if (mounted) {
        PosMessenger.error(
          context,
          order.training
              ? tr('That is a practice bill from training mode. It can only be opened by a training account.')
              : tr('Not in training mode. That is a real bill: sign off training to open it.'),
        );
      }
      return;
    }

    if (order?.heldBy != null) {
      try {
        await ref.read(billSyncProvider).claim(id);
      } on TerminalUnavailable catch (e) {
        if (mounted) PosMessenger.error(context, e.message);
        return;
      }
    }

    await ref.read(tableRepositoryProvider).recall(id);
    if (!mounted) return;
    setState(() {
      _orderId = id;
      _index = _destinations.indexWhere((d) => d.label == 'Sale');
    });
    _followOnDisplay(id);
  }

  Widget _page(
    String orderId,
    Widget Function({Widget? body, bool trailing}) topBarChrome,
  ) {
    // Routed by label rather than index, so adding a nav item cannot silently
    // shift what each screen points to.
    switch (_sectionLabel) {
      case 'Sale':
        return SalePage(
          orderId: orderId,
          onNewOrder: _newOrder,
          onSwitchOrder: _switchToOrder,
          // The Sale screen is the only section that draws its own top bar,
          // because it is the only one with a bill on it and the venue's bar is
          // allowed to say what that bill comes to. It draws it in the shell's
          // chrome, so the page selector is in the same place on every screen
          // whichever of the two put it there.
          topBarChrome: topBarChrome,
          // So a programmed bar's `go_*` keys can leave the sale screen. The
          // shell owns which section is showing; the bar only names one.
          onNavigate: _goTo,
        );
      case 'Table':
        return TablesPage(currentOrderId: orderId, onRecall: _switchToOrder);
      case 'Gym':
        return const GymPage();
      case 'Members':
        // The bill in front of the clerk, because a join or a renewal puts
        // its fee on it -- and the way back to it, to take the money.
        return MembershipsPage(
          orderId: orderId,
          onGoToSale: () => _goTo('Sale'),
        );
      case 'Tickets':
        return const TicketsPage();
      case 'Receipts':
        return const ReceiptsPage();
      case 'Settings':
        return const SettingsPage();
      case 'Reports':
        return const ReportsPage();
      case 'Product':
        return const ProductsPage();
      case 'Stock':
        return const StockPage();
      case 'Functions':
        return FunctionsPage(
          orderId: orderId,
          onGoToReports: () => _goTo('Reports'),
          onGoToReceipts: () => _goTo('Receipts'),
          onGoToTables: () => _goTo('Table'),
          onGoToSale: () => _goTo('Sale'),
        );
      default:
        return _sectionInfo(_index);
    }
  }

  /// Jump to another nav section by its label, from a button inside a page.
  void _goTo(String label) {
    final i = _destinations.indexWhere((d) => d.label == label);
    if (i != -1) {
      setState(() => _index = i);
    } else if (label == 'Tickets') {
      // A Tickets key programmed on a bar at a venue whose module is off, or
      // on a till that has not heard yet. Said, rather than a dead key.
      PosMessenger.info(
        context,
        tr('Tickets is not switched on for this venue. A manager turns on Events & tickets in the back office under Modules.'),
      );
    }
  }

  /// Sections driven from the back office. Each explains what it does rather
  /// than showing an empty screen.
  Widget _sectionInfo(int index) {
    switch (_destinations[index].label) {
      case 'Product':
        return PlaceholderPage(
          title: tr('Products'),
          icon: Icons.shopping_bag,
          description:
              tr('Your catalogue, synced from the back office and cached on this terminal so it keeps selling with no network. Tap a product on the Sale screen to add it to the bill.'),
          points: [
            tr('Assign products to specific buttons and colours'),
            tr('Products with a picture show the picture on the button'),
            tr('Set prices, VAT rates and stock levels'),
            tr('Route items to a kitchen or bar printer'),
          ],
          action: (tr('Go to Sale'), () => _goTo('Sale')),
        );
      case 'Settings':
        return PlaceholderPage(
          title: tr('Settings'),
          icon: Icons.settings,
          description: tr('Printers, tax rates and terminal configuration.'),
          points: [
            tr('Receipt printer: network (any platform) or serial (desktop only)'),
            tr('Kitchen and bar printer routing'),
            tr('Card terminal and tax rates'),
          ],
        );
      case 'About':
        return const AboutPage();
      default:
        return PlaceholderPage(
          title: _destinations[index].label,
          icon: _destinations[index].icon,
          description: tr('Managed from the Vesopa Back Office.'),
        );
    }
  }
}

/// Who is on shift, and the key that ends or starts it.
///
/// Lives in the top bar, which is the one piece of chrome on every screen —
/// so Sign On and Sign Off are reachable from the Sale screen, the Tables
/// plan, Reports, Settings and everywhere else without going hunting. That was
/// the point of the request: a shift change happens wherever the person
/// handing over happens to be standing.
///
/// The name and the key are one control rather than two, because they answer
/// the same question. "Am I about to ring this onto my own name?" and "how do
/// I stop being the name?" are the same thought half a second apart, and
/// putting the answer anywhere but next to the name makes it a search.
///
/// Draws nothing when the terminal has nobody to sign on — see the note in the
/// shell's build about why that is the only case still guarded.
/// The amber strip a till wears while a training account is signed on.
///
/// On every screen and above everything else, because the one mistake that
/// matters is somebody taking a real customer's money on a till that will not
/// record it.
class TrainingBar extends StatelessWidget {
  const TrainingBar({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: tr('Training mode'),
    child: Container(
      width: double.infinity,
      color: const Color(0xFFF59E0B),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Text(
        tr('TRAINING MODE  ·  practice sales are not sent to the back office and are not counted on this till'),
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Color(0xFF1F1300),
          fontWeight: FontWeight.w700,
          fontSize: 13,
          letterSpacing: 0.3,
        ),
      ),
    ),
  );
}

class StaffChip extends ConsumerWidget {
  const StaffChip({
    super.key,
    required this.onSignOn,
    required this.onSignOff,
    this.compact = false,
  });

  /// Exactly one of these is non-null when sign-on is available: whichever of
  /// the pair currently applies. Both null means this terminal has no staff
  /// list, and the chip draws nothing.
  final VoidCallback? onSignOn;
  final VoidCallback? onSignOff;

  /// The app-bar variant, which has less width to spend.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (onSignOn == null && onSignOff == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final signedOn = onSignOff != null;
    final name = ref.watch(staffSessionProvider).name;

    // Signed on: the name, then a quiet Sign Off. Signed off: one lime key,
    // because at that moment starting a shift is the only thing the terminal
    // is for and it should look like the way forward.
    return Padding(
      padding: EdgeInsets.only(right: compact ? 4 : 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (signedOn && name != null) ...[
            Icon(
              Icons.how_to_reg_outlined,
              size: 15,
              color: theme.posBrandOnChrome,
            ),
            const SizedBox(width: 6),
            // Bounded so a long name cannot push the sync badge off a narrow
            // bar — the badge is the one thing here that must never vanish.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? 90 : 160),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.posOnChrome,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          _ShiftKey(
            label: signedOn ? tr('Sign Off') : tr('Sign On'),
            icon: signedOn ? Icons.logout : Icons.login,
            // Sign Off is a quiet outline: it is pressed a handful of times a
            // shift and must not compete with the section it sits beside.
            filled: !signedOn,
            compact: compact,
            onTap: onSignOff ?? onSignOn!,
          ),
        ],
      ),
    );
  }
}

/// One key on the top bar, in the two weights [StaffChip] uses.
class _ShiftKey extends StatelessWidget {
  const _ShiftKey({
    required this.label,
    required this.icon,
    required this.filled,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool filled;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // On the lime fill the ink must be the dark one — see Pos.onBrand. On the
    // outline it follows the bar, which is white in Night and near-black in
    // Day.
    final ink = filled ? Pos.onBrand : theme.posOnChrome;

    return Material(
      color: filled ? Pos.brand : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          height: 32,
          padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: filled
                ? null
                : Border.all(color: theme.posOnChrome.withValues(alpha: 0.28)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: ink),
              // The label is dropped on a narrow app bar, where the two icons
              // are distinct enough on their own and the room is better spent
              // on the section title.
              if (!compact) ...[
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    color: ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Online/offline + backlog indicator, driven by [syncStatusProvider].
///
/// Green when the terminal is live with the back office and nothing is queued;
/// amber while a backlog is draining; grey/red when offline. It reassures the
/// clerk that a sale rung up offline is safely queued and will sync, rather
/// than leaving them guessing whether the till is talking to the server.
class SyncStatusBadge extends ConsumerWidget {
  const SyncStatusBadge({super.key, this.compact = false});

  /// The slim variant for the desktop title bar; the app bar uses the fuller
  /// one with a label.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Fall back to the service's current snapshot until the first stream event,
    // so the badge is never blank.
    final status =
        ref.watch(syncStatusProvider).value ??
        ref.watch(syncServiceProvider).currentStatus;

    final (color, label, icon) = switch (status) {
      SyncStatus(online: false) => (
        Pos.red,
        status.hasBacklog ? tr('Offline · {0}', [status.pending]) : tr('Offline'),
        Icons.cloud_off,
      ),
      SyncStatus(hasBacklog: true) => (
        Pos.amber,
        tr('Syncing {0}', [status.pending]),
        Icons.cloud_sync,
      ),
      _ => (Pos.green, tr('Online'), Icons.cloud_done),
    };

    // The compact variant sits on the title bar, which is no longer always
    // dark — white here would be white-on-near-white in Day.
    final foreground = compact ? Theme.of(context).posOnChrome : color;

    return Tooltip(
      message: switch (status) {
        SyncStatus(online: false) when status.hasBacklog =>
          tr('{0} sale(s) queued — will sync when back online.', [status.pending]),
        SyncStatus(online: false) =>
          tr('Working offline. Sales are saved locally.'),
        SyncStatus(hasBacklog: true) =>
          tr('Sending {0} queued sale(s) to the back office.', [status.pending]),
        _ => tr('Live with the back office. All sales synced.'),
      },
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 10,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          color: compact ? null : color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: compact ? 13 : 16, color: foreground),
            SizedBox(width: compact ? 5 : 7),
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: compact ? 11 : 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
