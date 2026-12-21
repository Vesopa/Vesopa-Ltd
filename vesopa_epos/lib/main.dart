import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show OrderingTerm, OrderingMode;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'l10n/tr.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'config/constants.dart';
import 'data/activity_log.dart';
import 'data/window_guard.dart';
import 'ui/stray_touch_banner.dart';
import 'data/lan/lan_identify.dart';
import 'data/lan/lan_catalogue.dart';
import 'data/lan/lan_service.dart';
import 'data/app_update.dart';
import 'data/bill_sync.dart';
import 'data/fonts.dart';
import 'data/auth_service.dart';
import 'data/branding.dart';
import 'data/staff_drinks.dart';
import 'data/commerce.dart';
import 'data/floor_repository.dart';
import 'data/table_names.dart';
import 'data/kitchen_printing.dart';
import 'data/kitchen_screens.dart';
import 'data/customer_display.dart';
import 'data/card_repository.dart';
import 'data/demo_session.dart';
import 'data/licence.dart';
import 'data/gym.dart';
import 'data/events_api.dart';
import 'data/memberships_api.dart';
import 'data/wallet_passes.dart';
import 'data/device_registry.dart';
import 'data/display_pairing.dart';
import 'data/local/database.dart';
import 'data/loyalty_repository.dart';
import 'data/notifications.dart';
import 'data/session_controller.dart';
import 'data/order_repository.dart';
import 'data/session_repository.dart';
import 'data/staff_repository.dart';
import 'data/startup_repair.dart';
import 'data/staff_session.dart';
import 'data/training_mode.dart';
import 'data/sync_service.dart';
import 'data/terminal_identity.dart';
import 'data/terminal_service.dart';
import 'data/hardware_fingerprint.dart';
import 'data/terminal_relicense.dart';
import 'data/terminal_sync.dart';
import 'data/table_repository.dart';
import 'data/till_settings.dart';
import 'payments/connect_pac.dart';
import 'payments/connect_ws.dart';
import 'payments/card_log.dart';
import 'payments/dojo_config.dart';
import 'payments/dojo_desktop.dart';
import 'payments/teya_provider.dart';
import 'payments/go_terminal_provider.dart';
import 'payments/vesopa_reader_till.dart';
import 'payments/dojo_office_sync.dart';
import 'payments/dojo_native.dart';
import 'payments/payment_provider.dart';
import 'ui/widgets/keyboard_dock.dart' show KeyboardAutoAsk, KeyboardInsets;
import 'ui/idle_screen.dart';
import 'ui/gym_greeting.dart';
import 'ui/shell.dart';
import 'ui/sign_in_page.dart';
import 'ui/recovery_page.dart';
import 'ui/splash_page.dart';
import 'ui/theme.dart';
import 'ui/theme_controller.dart';
import 'data/trusted_roots.dart';
import 'ui/play_overlay.dart' show TillPlayOverlay;

/// Where the server lives. Both resolve from [Api], which reads the single
/// `useLiveServer` switch in `config/constants.dart` — see that file to move
/// the app between the local and live servers.
final apiBaseProvider = Provider<String>((_) => Api.resolvedBase);

final wsUrlProvider = Provider<String>((_) => Api.resolvedWs);

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

/// The feed the customer display application reads.
///
/// One per process, held here rather than by the shell, because two things
/// write to it: the shell publishes the basket as it is rung up, and the
/// payment screen publishes what was paid and what change is owed. A second
/// instance would mean the two overwriting each other's file with their own
/// idea of what the customer should be looking at.
///
/// Everything it does is best-effort and swallowed — see
/// data/customer_display.dart. Nothing here is on the path that takes money.
final customerDisplayProvider = Provider<CustomerDisplayFeed>(
  (_) => CustomerDisplayFeed(),
);

/// The venue's swipe-card rules, and issuing a card.
///
/// One per process, because it holds the cached prefixes every swipe is read
/// against — see data/card_repository.dart. Rebuilt when the terminal token
/// changes, which is a sign-in: a till that has just been commissioned should
/// be able to pull its prefixes without being restarted.
final cardRepositoryProvider = Provider<CardRepository>(
  (ref) => CardRepository(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// How many times the card rules have been re-read on this till.
///
/// WHY A COUNTER AND NOT JUST THE REPOSITORY
///
/// [cardRepositoryProvider] hands back one long-lived object and mutates its
/// settings in place, so watching it rebuilds nothing: the value a widget
/// compares against is the same instance it had before. That was invisible
/// while the rules were read once at start-up, and became visible the moment
/// they could change under a screen that was already open -- the Swipe cards
/// page would have gone on showing a button the venue had just switched off.
///
/// So the shell bumps this after every read and anything that lays itself out
/// from the rules watches it. An int changes value, which is the one thing
/// Riverpod needs to push a rebuild through.
final cardRulesRevisionProvider =
    NotifierProvider<CardRulesRevision, int>(CardRulesRevision.new);

class CardRulesRevision extends Notifier<int> {
  @override
  int build() => 0;

  /// The rules have just been re-read. Called by the shell, from one place.
  void bump() => state = state + 1;
}

/// The gym door: this venue's rules, its members, and the queue.
///
/// One long-lived object, like [cardRepositoryProvider] and for the same
/// reason: it holds a cache that is mutated in place, and rebuilding it on
/// every read would throw the roster and the queue away.
final gymRepositoryProvider = Provider<GymRepository>(
  (ref) => GymRepository(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// How many times the gym rules have been re-read on this till.
///
/// The same trick as [cardRulesRevisionProvider], for the same reason: the
/// repository above hands back one object and mutates it, so watching it
/// rebuilds nothing. An int changes value, which is the one thing Riverpod
/// needs to push a rebuild through -- and without it a manager switching the
/// gym off in the back office would leave the Gym page on screen showing a
/// board for a gym that no longer exists.
final gymSettingsRevisionProvider =
    NotifierProvider<GymSettingsRevision, int>(GymSettingsRevision.new);

class GymSettingsRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

/// Which modules this venue runs (`GET /till/modules`), stored and refreshed
/// the way the gym rules are. One long-lived object for the same reason.
final tillModulesProvider = Provider<TillModules>(
  (ref) => TillModules(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// Bumped every time the modules are re-read -- the same trick as
/// [gymSettingsRevisionProvider], so the rail and the Members page notice a
/// module switched on or off without anybody restarting the till.
final tillModulesRevisionProvider =
    NotifierProvider<TillModulesRevision, int>(TillModulesRevision.new);

class TillModulesRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

/// Plans, members and classes, for a venue with the Memberships module. See
/// data/memberships_api.dart.
final membershipsRepositoryProvider = Provider<MembershipsRepository>(
  (ref) => MembershipsRepository(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// The gate for a venue with the Events & tickets module. See
/// data/events_api.dart.
final eventsRepositoryProvider = Provider<EventsRepository>(
  (ref) => EventsRepository(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// The cards a customer carries on their phone.
///
/// Terminal token rather than the public `?office=` routes: this says which
/// cards a named person holds, and knowing a venue's contact email must not be
/// enough to ask.
final walletRepositoryProvider = Provider<WalletRepository>(
  (ref) => WalletRepository(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// The till's end of the customer-display handshake.
///
/// One per process. It reads a machine-wide folder and writes small files into
/// it, so a second instance would be two things racing to grant the same screen
/// — see data/display_pairing.dart.
final displayPairingProvider = Provider<DisplayPairing>(
  (_) => DisplayPairing(),
);

/// Registers this till and its screens with the back office.
///
/// Terminal token rather than the public `?office=` routes: this writes rows
/// saying what hardware a venue has, and knowing a contact email must not be
/// enough to add one. A till commissioned before terminal tokens existed gets a
/// registry that quietly registers nothing, which is the honest behaviour.
final deviceRegistryProvider = Provider<DeviceRegistry>(
  (ref) => DeviceRegistry(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

final orderRepositoryProvider = Provider<OrderRepository>(
  (ref) => OrderRepository(
    ref.watch(databaseProvider),
    // Read at the moment a bill is totalled, not captured now: offers are
    // refreshed when the back office changes them, and a happy hour that
    // starts at five has to start at five on a till that has been on since
    // eleven. See OrderRepository.promotionsAvailable.
    promotions: () => ref.read(promotionsProvider),
    // Whether a training account is signed on, read when a bill is opened --
    // so a bill a trainee opens is a practice bill. See data/training_mode.dart.
    trainingMode: () => ref.read(trainingModeProvider),
    // Whether the practice venue's token has arrived, which decides whether a
    // practice sale is reported to that venue or simply kept on this till.
    inDemoVenue: () => ref.read(inDemoVenueProvider),
  ),
);

final sessionRepositoryProvider = Provider<SessionRepository>(
  (ref) => SessionRepository(ref.watch(databaseProvider)),
);

final kitchenPrintingProvider = Provider<KitchenPrinting>(
  (ref) => KitchenPrinting(ref.watch(databaseProvider)),
);

/// Posts fired tickets to the venue's kitchen screens.
///
/// Built even on a till whose venue has no screens: it costs one object and no
/// network, and it means the decision about whether to *use* it stays in one
/// place — the delivery mode on each station — rather than being spread across
/// a provider that may or may not exist.
final kitchenScreenSenderProvider = Provider<KitchenScreenSender>(
  (ref) => KitchenScreenSender(
    apiBase: ref.watch(apiBaseProvider),
    office: ref.watch(officeProvider),
    terminal: ref.watch(terminalNameProvider),
    // So the back office knows the ticket is this venue's own till (1.16.66).
    terminalToken: ref.watch(sessionProvider).terminalToken,
  ),
);

final tableRepositoryProvider = Provider<TableRepository>((ref) {
  // Watched, not just read: when a trainee signs on or off the repository is
  // rebuilt, and the table plan re-reads with the other set of tables.
  final training = ref.watch(trainingModeProvider);
  return TableRepository(
    ref.watch(databaseProvider),
    ref.watch(orderRepositoryProvider),
    trainingMode: () => training,
  );
});

final loyaltyRepositoryProvider = Provider<LoyaltyRepository>(
  (ref) => LoyaltyRepository(ref.watch(databaseProvider)),
);

/// Signing out: verifies the password against the live server and flushes every
/// offline sale before the session is cleared.
final authServiceProvider = Provider<AuthService>(
  (ref) => AuthService(
    apiBase: ref.watch(apiBaseProvider),
    db: ref.watch(databaseProvider),
    sync: ref.watch(syncServiceProvider),
  ),
);

/// Server-push events, surfaced from the sync service so non-DB providers can
/// refresh when the back office changes.
///
/// Carries a [SyncEvent] rather than the event name on its own so that two
/// pushes of the same kind are two distinct values — Riverpod drops a state
/// change that compares equal to the one before it, which used to swallow every
/// repeat. Listeners want `next.value?.type`.
final syncEventsProvider = StreamProvider<SyncEvent>((ref) {
  return ref.watch(syncServiceProvider).events;
});

/// The floor plan drawn in the back office, cached so it survives going offline.
///
/// Reloads automatically when the back office signals a floor change, so a
/// table added or moved in the office appears on the till without a manual
/// refresh.
final floorPlanProvider = FutureProvider<List<FloorRoom>>((ref) async {
  // A floor (or catalogue) push from the server re-runs this provider.
  ref.listen(syncEventsProvider, (_, next) {
    final type = next.value?.type;
    if (type == 'floor.updated' || type == 'catalogue.updated') {
      ref.invalidateSelf();
    }
  });

  final repo = await ref.watch(floorRepositoryProvider.future);
  return repo.load();
});

/// What a table is called: its own name, "Bar 1" in a venue with rooms, else
/// "Table 1" (data/table_names.dart; Pontardawe RFC, 2026-11-24).
final tableNamerProvider = Provider<String Function(int? number, {int? roomId})>((ref) {
  final rooms = ref.watch(floorPlanProvider).value ?? const <FloorRoom>[];
  return (number, {roomId}) => tableName(rooms, number, roomId: roomId);
});

/// The floor plan repository, which can now write as well as read.
///
/// Split out of floorPlanProvider so the editor reaches the same instance — and
/// the same terminal token — rather than building a second one that would have
/// to be kept in step with this one.
///
/// A FutureProvider because the cache it wraps needs SharedPreferences, which
/// only arrives asynchronously.
final floorRepositoryProvider = FutureProvider<FloorRepository>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  final office = ref.watch(officeProvider);
  return FloorRepository(
    apiBase: ref.watch(apiBaseProvider),
    cache: PrefsFloorCache(prefs, office: office),
    office: office,
    // Reading a plan needs no credential; changing one does. A till that has
    // not been commissioned is simply not offered the editor.
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  );
});

/// The REST client for whichever acquirer this till is configured against.
///
/// Which one is decided by the **base URL**, because Dojo and Paymentsense
/// Connect are two different APIs behind one brand: Connect gives each merchant
/// their own host and drives the PDQ directly, Dojo shares one host and routes
/// by the key. Null until both a key and a URL are present.
({DojoProvider? dojo, ConnectPacProvider? connect})? _cardClients(
  DojoConfig? config, {
  required bool keyed,
}) {
  if (config == null || !config.configured) return null;

  final key = config.apiKey.trim();
  final terminal = config.terminalId.trim();
  final softwareHouse = config.softwareHouseId.trim();
  final reseller = config.resellerId.trim();

  if (config.platform == CardPlatform.connect) {
    // Connect keeps the reader for both routes: a keyed sale is the same
    // terminal transaction with `cardholderNotPresent` set, which sends the PDQ
    // straight to its "Key card number" screen. There is no other card surface
    // on a Connect account, so dropping the TID for the keyed route would leave
    // the button with nothing to talk to.
    return (
      dojo: null,
      connect: ConnectPacProvider(
        baseUrl: config.normalisedBaseUrl,
        apiKey: key,
        terminalId: terminal.isEmpty ? null : terminal,
        softwareHouseId: softwareHouse.isEmpty ? null : softwareHouse,
        installerId: reseller.isEmpty ? null : reseller,
      )
        // The socket is the preferred transport: the reader pushes each prompt
        // as it happens rather than the till polling for it once a second. The
        // provider falls back to REST on its own if this will not open, so a
        // venue is never left unable to take a card.
        ..socket = ConnectSocket(
          baseUrl: config.normalisedBaseUrl,
          apiKey: key,
          softwareHouseId: softwareHouse.isEmpty ? null : softwareHouse,
          installerId: reseller.isEmpty ? null : reseller,
          // Pinged every 20 seconds and opened again by itself after a drop,
          // so a blip of the venue's network does not leave the till sending
          // sales into a dead link (Pontardawe RFC, 2026-11-23).
          autoReconnect: true,
        ),
    );
  }

  return (
    dojo: DojoProvider(
      apiKey: key,
      baseUrl: config.normalisedBaseUrl,
      // A keyed card must never reach for the reader, even on a till that has
      // one paired: a card machine can only take a card that is in the room.
      terminalId: keyed || terminal.isEmpty ? null : terminal,
      // Vesopa's own software house id, on every call (Dojo accreditation):
      // never blank, never the old public placeholder. A blank reseller id is
      // sent as the software house id.
      softwareHouseId: config.effectiveSoftwareHouseId,
      resellerId: config.effectiveResellerId,
    ),
    connect: null,
  );
}

/// **Card** — a card the customer presents. Always the card machine where one
/// is configured, on Android and on Windows alike: that is what integrated
/// payments are for, and it is the only route that takes a chip or a tap.
///
/// Built from the terminal's runtime config ([dojoConfigProvider]) rather than
/// a build-time flag, so a till already installed can have its credentials
/// entered in Settings without a rebuild. Null until they are, so a till
/// without them shows cash only instead of failing at the moment of payment.
///
/// With no reader configured there is nothing to present a card *to*, so this
/// falls back to the same card-entry route as [manualCardProvider] rather than
/// leaving the Card button dead. Settings says plainly which of the two is
/// live.
final dojoProvider = Provider<PaymentProvider?>((ref) {
  // Teya, when the back office has switched this venue's tills to it
  // (payments/teya_provider.dart). Every other venue carries on with Dojo.
  final teya = ref.watch(teyaProvider);
  if (teya != null) return teya;
  final config = ref.watch(dojoConfigProvider).value;
  final clients = _cardClients(config, keyed: false);
  if (clients == null) return null;

  final connect = clients.connect;
  if (connect != null) return connect;

  final rest = clients.dojo!;
  // A reader on the counter drives the sale directly, on every platform.
  if (rest.canUseTerminal) return rest;

  return _keyedFallback(rest, config!);
});

/// **Manual card** — the number is keyed rather than presented, for a chip that
/// will not read, a telephone order, or a card taken from a booking. Recorded
/// separately because it carries different liability from a dipped card.
///
/// Where the keying happens is the acquirer's business, not the till's:
///
///   * Connect — on the PDQ itself, via `cardholderNotPresent`.
///   * Dojo on Android — the native drop-in SDK's own card form
///     (`tech.dojo.pay:uisdk`), in the app.
///   * Dojo on Windows — Dojo publish no desktop card SDK (`Dojo.Net` is a
///     server-side `PaymentIntentsClient` with no UI), so it is the hosted
///     checkout, rendered inside the till by `CardCheckoutPage` rather than
///     handed to a browser.
final manualCardProvider = Provider<PaymentProvider?>((ref) {
  return _manualCard(ref);
});

/// The card machine this till would use without its Vesopa Reader (Dojo, or
/// Teya/Barclaycard where set): offered once when the paired Vesopa Reader
/// cannot be reached (2026-12-17). Null when there is none.
final cardMachineFallbackProvider = Provider<PaymentProvider?>((ref) {
  final teya = ref.watch(teyaMachineProvider);
  if (teya != null) return teya;
  final config = ref.watch(dojoConfigProvider).value;
  final clients = _cardClients(config, keyed: false);
  if (clients == null) return null;
  final connect = clients.connect;
  if (connect != null) return connect;
  final rest = clients.dojo!;
  // Only a real card machine: the keyed fallback is not "the card machine".
  return rest.canUseTerminal ? rest : null;
});

PaymentProvider? _manualCard(Ref ref) {
  // Teya keys a card on the machine itself.
  final teya = ref.watch(teyaProvider);
  if (teya != null) return teya;
  final config = ref.watch(dojoConfigProvider).value;
  final clients = _cardClients(config, keyed: true);
  if (clients == null) return null;

  final connect = clients.connect;
  if (connect != null) return connect;

  return _keyedFallback(clients.dojo!, config!);
}

/// Card entry with no reader involved: the native drop-in on Android, the
/// hosted checkout on desktop. Plain REST polling is deliberately not an
/// option — it presents no card at all, which is what once left the till stuck
/// on "Waiting for the card…".
PaymentProvider _keyedFallback(DojoProvider rest, DojoConfig config) {
  if (Platform.isAndroid) {
    return NativeDojoProvider(
      intents: rest,
      isSandbox: config.isSandboxKey,
      // Google Pay rides along with the drop-in: same sheet, same result code.
      // Passed unconditionally — blank values are how the SDK is told there is
      // no wallet, so there is nothing to branch on here.
      walletMerchantName: config.walletMerchantName.trim(),
      walletMerchantId: config.walletMerchantId.trim(),
      walletGatewayMerchantId: config.walletGatewayMerchantId.trim(),
    );
  }
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    return DesktopDojoProvider(intents: rest);
  }
  return rest;
}

/// Who is signed into this terminal, and which venue it is selling from.
///
/// Usually the venue it was commissioned for. While a training account is
/// signed on and the practice venue's token has arrived, it is that venue
/// instead — so the catalogue, the sync, the kitchen and the dine-in board all
/// work against the practice copy without any of them knowing. See
/// `data/demo_session.dart` for why this is a swapped token and not a flag.
final sessionProvider = Provider<Session>((ref) {
  final live = ref.watch(sessionControllerProvider).value ?? Session.empty;
  final demo = ref.watch(demoSessionProvider).value;
  if (demo == null || demo.office.isEmpty) return live;
  return live.inVenue(
    office: demo.office,
    officeName: demo.officeName,
    terminalToken: demo.token,
  );
});

/// This venue's licence for the till, as the back office sees it.
///
/// Watched rather than fetched once: it follows the session, so a till that
/// signs in somewhere else — or into its venue's practice copy — asks about
/// the right venue without anything having to remember to refresh it.
///
/// Null while it loads and null when the server cannot be asked. Every reader
/// treats null as "carry on": a licence lookup failing must never be why a
/// venue cannot trade.
final licenceProvider = FutureProvider<LicenceState?>((ref) async {
  // Asked again every few minutes while the app runs, so a pause from
  // admin.vesopa.com shows its notice, and locks when its day is up, without
  // anybody restarting anything. `.value` keeps the last answer meanwhile.
  final recheck = Timer(licenceRecheckEvery, ref.invalidateSelf);
  ref.onDispose(recheck.cancel);
  final session = ref.watch(sessionProvider);
  final apiBase = ref.watch(apiBaseProvider);
  final me = await Installation.current(VesopaBrand.appVersion);
  return fetchLicence(
    apiBase: apiBase,
    token: session.terminalToken ?? '',
    headers: me.headers,
  );
});
/// Which venue this terminal belongs to. Comes from the sign-in rather than a
/// build flag, so one APK can be installed in any venue.
final officeProvider = Provider<String>(
  (ref) => ref.watch(sessionProvider).office ?? '',
);

/// What this venue prints on its receipts, owned by the back office.
final brandingRepositoryProvider = Provider<BrandingRepository>(
  (ref) => BrandingRepository(
    apiBase: ref.watch(apiBaseProvider),
    office: ref.watch(officeProvider),
  ),
);

/// The branding a receipt is built from.
///
/// Exposed as the plain [Branding] rather than an AsyncValue: printing must
/// never block on this, so a till that has not loaded it yet prints with
/// defaults instead of waiting or failing.
/// The cash note keys, straight from the local cache so the payment screen
/// renders with no network at all. Synced by [SyncService.pullDenominations].
///
/// Sorted by the order the back office chose, then by value descending, so an
/// office that never set an order still gets the biggest note first.
final cashDenominationsProvider = StreamProvider<List<CashDenomination>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.cashDenominations)
        ..orderBy([
          (d) => OrderingTerm(expression: d.sortOrder),
          (d) => OrderingTerm(
                expression: d.valueMinor,
                mode: OrderingMode.desc,
              ),
        ]))
      .watch();
});

/// Pull the note-key artwork into Flutter's image cache before anybody needs it.
///
/// The note keys are photographs fetched over the network, and they were taking
/// a visible second or two to appear the first time a clerk opened the payment
/// screen — which is the one moment on a till where a picture arriving late
/// actually matters, because the clerk is matching what is in their hand to what
/// is on the screen while a customer waits.
///
/// Nothing is awaited and nothing is reported. A picture that will not load is
/// already handled where it is drawn (see CashNotesPanel, which falls back to
/// the label), and warming the cache is an optimisation — it must never be able
/// to delay the till opening or fail it. `onError` is what makes that true: a
/// precache that throws with no handler takes the error to the zone.
void warmCashNoteImages(
  Iterable<CashDenomination> denominations,
  BuildContext context,
) {
  final urls = <String>{
    for (final d in denominations)
      if (d.imageUrl != null && d.imageUrl!.isNotEmpty) d.imageUrl!,
  };

  for (final url in urls) {
    unawaited(
      precacheImage(NetworkImage(url), context, onError: (_, _) {}),
    );
  }
}

/// Reads whatever branding has already been fetched.
///
/// Deliberately pure: it starts no network work of its own, so reading it on
/// the way to the printer cannot stall a receipt (or, in a test, leave a
/// pending timer behind). [brandingRefreshProvider] does the fetching.
final brandingProvider = Provider<Branding>(
  (ref) => ref.watch(brandingRepositoryProvider).cached ?? const Branding(),
);

/// Keeps branding current in the background.
///
/// Watched once by the shell at startup rather than at print time, and
/// re-fetched when the back office broadcasts a change, so a new footer or
/// logo reaches the tills without anyone restarting a terminal.
final brandingRefreshProvider = FutureProvider<Branding>((ref) async {
  final office = ref.watch(officeProvider);
  // Before sign-in there is no venue to fetch for.
  if (office.isEmpty) return const Branding();

  ref.listen(syncEventsProvider, (_, next) {
    if (next.value?.type == 'branding') ref.invalidateSelf();
  });

  final branding = await ref.watch(brandingRepositoryProvider).load();
  // Publish the freshly cached copy to anything about to print.
  ref.invalidate(brandingProvider);
  return branding;
});

// ---- Idle screen & staff sign-on ------------------------------------------

/// How this venue's terminals behave between sales, owned by the back office.
final tillSettingsRepositoryProvider = Provider<TillSettingsRepository>(
  (ref) => TillSettingsRepository(
    apiBase: ref.watch(apiBaseProvider),
    office: ref.watch(officeProvider),
  ),
);

/// The settings the idle screen is drawn from.
///
/// Pure, like [brandingProvider]: raising the idle screen must never wait on the
/// network, so this reads whatever was last cached and [tillSettingsRefreshProvider]
/// does the fetching.
final tillSettingsProvider = Provider<TillSettings>(
  (ref) =>
      ref.watch(tillSettingsRepositoryProvider).cached ?? TillSettings.defaults,
);

/// Windows toasts, and the two-layer rule about who may raise one.
///
/// One instance, like the API clients, because the back office's policy is
/// pushed onto it — a second instance would be a second, permissive copy that
/// had never heard of the venue's settings. See `data/notifications.dart`.
final notificationsProvider = Provider<AppNotifications>((ref) {
  final notifier = AppNotifications();
  // Re-read whenever the settings row is refetched, which the till already
  // does on a socket push and on a two-minute backstop — so a manager
  // switching notifications off in the back office reaches every terminal in
  // the building without anybody restarting anything.
  notifier.policy = ref.watch(tillSettingsProvider).notify;
  // This terminal's own "Windows notifications" switches (Settings): which
  // kinds it wants at all. Rebuilding here is cheap, the Windows side is set
  // up once per process (data/notifications.dart).
  notifier.windows = ref.watch(windowsNotifyPrefsProvider);
  return notifier;
});

/// How often the till re-reads its settings when nothing has told it to.
///
/// The backstop behind the push below, and the reason a new idle screen now
/// reliably appears. The socket only reaches terminals that are connected at the
/// moment the manager saves — a till on a dropped link, one still booting, one
/// behind a router that ate the frame, gets nothing. Before this, that terminal
/// kept the old picture until somebody restarted it, which is exactly the
/// "adding an idle screen doesn't update on the till" the venue reported.
///
/// Two minutes is chosen against what it costs: one small unauthenticated GET
/// per terminal, against a manager standing at a till waiting to see their
/// change land. Nothing here is on the path of a sale.
const _tillSettingsPoll = Duration(minutes: 2);

/// Keeps the till settings current, and hands the sign-off timer its numbers.
///
/// The `configure` call is the link between the back office and the timer: a
/// manager changing three minutes to five, or switching the PIN off, reaches
/// every terminal without anyone restarting one.
///
/// Three routes in, because one was not enough:
///
///  1. **The push**, for a terminal that is connected — a second or two.
///  2. **The network coming back**, which is the moment a terminal that missed
///     the push is able to ask.
///  3. **The poll**, for everything the first two do not cover.
final tillSettingsRefreshProvider = FutureProvider<TillSettings>((ref) async {
  final office = ref.watch(officeProvider);
  if (office.isEmpty) return TillSettings.defaults;

  ref.listen(syncEventsProvider, (_, next) {
    if (next.value?.type == 'till-settings') ref.invalidateSelf();
  });

  // Offline -> online. Same treatment as the staff list, and for the same
  // reason: a till switched on before the broadband was up otherwise keeps
  // whatever it had.
  ref.listen(syncStatusProvider, (previous, next) {
    final was = previous?.value?.online ?? false;
    final now = next.value?.online ?? false;
    if (!was && now) ref.invalidateSelf();
  });

  final timer = Timer.periodic(_tillSettingsPoll, (_) => ref.invalidateSelf());
  ref.onDispose(timer.cancel);

  final settings = await ref.watch(tillSettingsRepositoryProvider).load();
  ref.invalidate(tillSettingsProvider);

  ref.read(staffSessionProvider.notifier).configure(
        signoffSeconds: settings.signoffSeconds,
        requirePin: settings.idleRequirePin,
      );

  return settings;
});

/// The staff list, and the PIN check that reads it.
final staffRepositoryProvider = Provider<StaffRepository>(
  (ref) => StaffRepository(
    apiBase: ref.watch(apiBaseProvider),
    db: ref.watch(databaseProvider),
    terminalToken: ref.watch(sessionProvider).terminalToken,
  ),
);

/// Who may sign on, straight from the local cache so the PIN pad renders and
/// answers with no network at all.
final staffListProvider = StreamProvider<List<StaffData>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.staff)
        ..orderBy([(s) => OrderingTerm(expression: s.pluid)]))
      .watch();
});

/// Whether this terminal can actually check a PIN.
///
/// False when nobody is cached — either the till was commissioned before the
/// terminal token existed and cannot read the list, or the venue has not added
/// anyone yet. Both cases mean the idle screen must not demand a PIN: a lock with
/// no key is a till that cannot trade, which is a worse fault than an unlocked
/// screen. Everything that raises the lock consults this first.
final canSignOnProvider = Provider<bool>((ref) {
  final staff = ref.watch(staffListProvider).value;
  return staff != null && staff.isNotEmpty;
});

/// Pulls the staff list in the background, and again whenever the back office
/// changes it.
///
/// Failures are deliberately swallowed: the cached list is what signs people on,
/// so a terminal that cannot reach the server carries on working with the staff
/// it already knows about. The PIN pad is what tells the clerk when there is
/// genuinely nobody to sign on as.
final staffSyncProvider = FutureProvider<void>((ref) async {
  final session = ref.watch(sessionProvider);
  if (session.office?.isEmpty ?? true) return;

  // A change made in the back office reaches an *already running* till this way,
  // within a second. The socket only serves terminals that are connected at the
  // time, which is why it is a supplement to SyncService.resync rather than the
  // only route.
  ref.listen(syncEventsProvider, (_, next) {
    if (next.value?.type == 'staff.updated') ref.invalidateSelf();
  });

  // The network coming back is the other moment a stale list gets corrected.
  // Without this, a till switched on before the broadband was up kept whatever
  // it had until something else happened to refresh it.
  ref.listen(syncStatusProvider, (previous, next) {
    final was = previous?.value?.online ?? false;
    final now = next.value?.online ?? false;
    if (!was && now) ref.invalidateSelf();
  });

  try {
    await ref.watch(staffRepositoryProvider).sync();
  } on StaffSyncFailed {
    // Keep whatever is cached.
  }
});

/// Refresh the staff list before the till is handed over, not after.
///
/// Bounded, and deliberately so. Waiting on the network before a till will open
/// is exactly the kind of thing that turns a broadband fault into a venue that
/// cannot trade, so this gives the pull a few seconds and then gets out of the
/// way — the cached list is perfectly good, and [SyncService.resync] will correct
/// it the moment the connection returns.
///
/// The wait is free in practice: the splash animation is already running.
Future<void> refreshStaffBeforeOpening(WidgetRef ref) async {
  try {
    await ref
        .read(staffSyncProvider.future)
        .timeout(const Duration(seconds: 4));
  } catch (_) {
    // Offline, slow, or refused. Open the till anyway.
  }
}

/// Whose name goes on this sale.
///
/// The signed-on member of staff, falling back to the account the terminal was
/// commissioned with. The fallback is what keeps a venue that does not use staff
/// sign-on printing exactly the "Served by" it always has — the feature is
/// additive, and switching it off must not blank a receipt line.
final servedByProvider = Provider<String?>((ref) {
  final staff = ref.watch(staffSessionProvider).name;
  if (staff != null && staff.isNotEmpty) return staff;
  return ref.watch(sessionProvider).name;
});

/// The staff row id for the person on shift, for reports to group by. Null when
/// nobody is signed on — a name can be edited or repeated, an id cannot.
final servedByIdProvider = Provider<int?>(
  (ref) => ref.watch(staffSessionProvider).staff?.id,
);

/// A background image chosen on *this* terminal, overriding the back office's.
///
/// Per-terminal because it is a per-terminal decision — a venue with a screen in
/// the window and one behind the bar may not want the same picture on both. Held
/// as a path rather than a copy of the file: the operator picked a file, and if
/// they move or replace it the till should follow, not keep a stale duplicate.
class IdleImageOverride extends AsyncNotifier<String?> {
  static const _key = 'idle_image_path';

  @override
  Future<String?> build() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key);
  }

  Future<void> set(String? path) async {
    final prefs = await SharedPreferences.getInstance();
    if (path == null || path.isEmpty) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, path);
    }
    state = AsyncData(path);
  }
}

final idleImageOverrideProvider =
    AsyncNotifierProvider<IdleImageOverride, String?>(IdleImageOverride.new);

/// Vouchers, gift cards, deposits, loyalty and promotions.
final commerceRepositoryProvider = Provider<CommerceRepository>(
  (ref) => CommerceRepository(
    apiBase: ref.watch(apiBaseProvider),
    office: ref.watch(officeProvider),
    // So the back office can tell this venue's tills from anybody holding the
    // venue's address and a card code. See commerce.js, tillIdentity.
    terminalToken: ref.watch(sessionProvider).terminalToken,
  ),
);

/// Staff drink slips: sending the codes, and redeeming them (data/staff_drinks.dart).
final staffDrinksProvider = Provider<StaffDrinksApi>(
  (ref) => StaffDrinksApi(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionProvider).terminalToken,
  ),
);

/// How this venue takes money. Cached, so the payment screen never waits.
final tenderSettingsProvider = Provider<TenderSettings>(
  (ref) => ref.watch(commerceRepositoryProvider).tenderSettings,
);

/// The offers live right now. Read from cache for the same reason: pricing a
/// basket happens on every tap and must not touch the network.
final promotionsProvider = Provider<List<Promotion>>(
  (ref) => ref.watch(commerceRepositoryProvider).promotions,
);

/// Pulls tender settings and promotions in the background, and refreshes them
/// when the back office changes either.
final commerceRefreshProvider = FutureProvider<void>((ref) async {
  final office = ref.watch(officeProvider);
  if (office.isEmpty) return;

  ref.listen(syncEventsProvider, (_, next) {
    const watched = {'promotions', 'tender.settings', 'loyalty', 'vouchers'};
    if (watched.contains(next.value?.type)) ref.invalidateSelf();
  });

  final repo = ref.watch(commerceRepositoryProvider);
  await repo.loadTenderSettings();
  await repo.loadPromotions();
  await repo.loadSchemes();

  // Publish the freshly cached copies to anything about to price a basket.
  ref.invalidate(tenderSettingsProvider);
  ref.invalidate(promotionsProvider);
  ref.invalidate(loyaltySchemesProvider);
});

/// The venue's loyalty schemes, for the question a new customer is asked.
/// Cached with the offers and refreshed when the back office changes them.
final loyaltySchemesProvider = Provider<List<LoyaltyScheme>>(
  (ref) => ref.watch(commerceRepositoryProvider).schemes,
);

/// Which department and group every product is in, for offers that name one
/// ("Happy hour drinks": 20% off the Drinks department). Without it the
/// screens priced every line as if it had neither, and the button's badge sat
/// over a bill charged in full.
final productPlacesProvider = StreamProvider<Map<int, ProductPlace>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.select(db.products).watch().map((rows) => {
        for (final p in rows)
          p.pluId: (department: p.departmentName, group: p.groupName),
      });
});

/// Which department every product is in, for a loyalty scheme's discount on
/// some departments only. Read from the till's own catalogue, so it works with
/// the network down.
final productDepartmentsProvider = StreamProvider<Map<int, String?>>((ref) {
  final db = ref.watch(databaseProvider);
  return db
      .select(db.products)
      .watch()
      .map((rows) => {for (final p in rows) p.pluId: p.departmentName});
});

// ---------------------------------------------------------------------------
// Terminals that know about each other
// ---------------------------------------------------------------------------

/// The till's half of the shared-terminal routes: open bills, clerk sessions
/// and the time clock.
///
/// Authorised with the terminal token, so a venue's tables and its shift list
/// are not reachable by guessing a contact email. A till commissioned before
/// that token existed gets a service with `canShare` false, works exactly as it
/// always did, and says so where it matters.
final terminalServiceProvider = Provider<TerminalService>(
  (ref) => TerminalService(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionProvider).terminalToken,
    terminalName: ref.watch(terminalNameProvider),
  ),
);

/// Shares this terminal's open bills with the venue, and mirrors the venue's
/// back into this terminal's own tables.
///
/// Started by [billSyncRunnerProvider] rather than here, because a Provider
/// that starts timers when it is first *read* is one that behaves differently
/// depending on which screen the till happens to open on.
final billSyncProvider = Provider<BillSync>((ref) {
  final sync = BillSync(
    ref.watch(databaseProvider),
    ref.watch(terminalServiceProvider),
  );
  ref.onDispose(sync.dispose);
  return sync;
});

/// Runs the bill sync for the life of the app, and pulls the moment the server
/// says something has changed.
///
/// The socket is the mechanism; the ten-second poll inside [BillSync] is only
/// the backstop for a terminal whose socket has quietly died.
final billSyncRunnerProvider = Provider<void>((ref) {
  // Not before the till knows its own name: bills pushed under the
  // placeholder would be held by a terminal that does not exist.
  if (ref.watch(terminalIdentityProvider).isLoading) return;
  final sync = ref.watch(billSyncProvider);
  ref.listen(syncEventsProvider, (_, next) {
    if (next.value?.type == 'open-bills.updated') unawaited(sync.pull());
    // A Vesopa admin's test or action, from the back office.
    if (next.value?.type == 'lan.command') unawaited(LanService.instance.pollCommands());
    // The back office moved a till to (or off) a Vesopa Go card terminal.
    if (next.value?.type == 'go-terminal.links') unawaited(ref.read(goTerminalChoiceProvider.notifier).refresh());
    // This till's Vesopa Reader paired or unpaired (here, or in the back office).
    if (next.value?.type == 'vesopa-reader.till' || next.value?.type == 'go-terminal.links') {
      unawaited(ref.read(vesopaReaderProvider.notifier).refresh());
    }
  });
  sync.start();
});

/// Whether the table plan on screen is the whole venue's, and whether it is
/// current. Drawn on the Tables page: a plan that has gone stale must say so
/// rather than let a clerk conclude a party has left.
final billSyncStatusProvider = StreamProvider<BillSyncStatus>((ref) {
  final sync = ref.watch(billSyncProvider);
  return sync.status;
});

/// A bill a clerk has just brought with them from another terminal.
///
/// Set by [signOnHere] and consumed by the shell, which is the only thing that
/// can actually change which bill is on screen. A provider rather than a
/// callback because sign-on happens in three places — the idle screen's PIN
/// pad, the Sign On sheet, and the Functions page — and threading one callback
/// through all three would be three chances to forget it.
///
/// Cleared by the shell the moment it acts on it, so a bill is never brought
/// twice.
class BroughtBasket extends Notifier<String?> {
  @override
  String? build() => null;

  void offer(String orderId) => state = orderId;

  void taken() => state = null;
}

final broughtBasketProvider = NotifierProvider<BroughtBasket, String?>(
  BroughtBasket.new,
);

/// Who is on the clock, refreshed when any terminal punches in or out.
final clockStateProvider = FutureProvider<ClockState>((ref) async {
  ref.listen(syncEventsProvider, (_, next) {
    if (next.value?.type == 'clock.changed') ref.invalidateSelf();
  });
  return await ref.watch(terminalServiceProvider).pullClock() ??
      ClockState.empty;
});

final syncServiceProvider = Provider<SyncService>((ref) {
  final sync = SyncService(
    ref.watch(databaseProvider),
    apiBase: ref.watch(apiBaseProvider),
    wsUrl: ref.watch(wsUrlProvider),
    office: ref.watch(officeProvider),
  );

  // Staff rides on the same catch-up as the catalogue: startup, every reconnect,
  // and the 30-second backstop. Read lazily inside the callback rather than
  // captured now, so a terminal that signs in later picks up its token without
  // this service being rebuilt.
  sync.pullStaff = () => ref.read(staffRepositoryProvider).sync();

  // The menu, prices, screens and staff from the main till when the back
  // office cannot be reached, and again when the main till has newer ones.
  LanCatalogue.instance
    ..start()
    ..onNewer = (keys) async {
      await sync.resync();
      if (keys.contains('modifiers')) sync.emit('modifiers');
    };

  // Which machine this is, read at send time for the same reason as above: the
  // name is a preference that resolves asynchronously and can be changed by a
  // manager, so it is asked for when a sale actually goes out.
  sync.terminalName = () => ref.read(terminalNameProvider);

  // The till's terminal token on every queued sale, void, event and wastage
  // (1.16.66), read at send time for the same reason.
  sync.terminalToken = () => ref.read(sessionProvider).terminalToken;

  // Kitchen tickets that could not be posted when they fired ride on the same
  // catch-up. Read lazily for the same reason as above.
  // What waited for the internet: kitchen tickets and staff drink slips.
  sync.flushKitchen = () async {
    await ref.read(kitchenScreenSenderProvider).flush();
    await ref.read(staffDrinksProvider).flush();
  };

  ref.onDispose(sync.dispose);
  return sync;
});

/// Live online/offline + backlog state for the till's status badge. Seeded with
/// the service's current status so the badge is correct the instant it mounts,
/// before the first stream event arrives.
final syncStatusProvider = StreamProvider<SyncStatus>((ref) {
  final sync = ref.watch(syncServiceProvider);
  return sync.status;
});

/// Desktop tills run as a kiosk: full screen, and with no way to close or
/// minimise the window from the title bar.
///
/// A till that can be minimised is a till that can be minimised *by a customer
/// leaning over the counter*, and a closed till stops taking money until
/// someone finds the shortcut to reopen it. Staff still get out through Sign
/// out, which is the route that ends a session properly.
///
/// Mobile is untouched — Android and iOS have no window chrome to hide, and
/// window_manager does not support them.
Future<void> _lockWindowToKiosk() async {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return;

  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      // `hidden` drops the whole bar on macOS. On Windows the buttons are
      // disabled individually below, which keeps the window draggable.
      titleBarStyle: TitleBarStyle.hidden,
      fullScreen: true,
    ),
    () async {
      await windowManager.setClosable(false);
      await windowManager.setMinimizable(false);
      await windowManager.setFullScreen(true);
      await windowManager.show();
      await windowManager.focus();
    },
  );
}

/// What the repair on the way up found, so the UI can say so.
///
/// Overridden in [main] before anything reads it. The default is "nothing was
/// wrong", which is what a test that does not care about start-up gets.
final startupRepairProvider = Provider<StartupRepair>((ref) => StartupRepair.ok);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before any request: see data/trusted_roots.dart.
  trustOurServerRoots();

  // A Store copy moved to our installer hands its data over here, before
  // anything opens local storage (data/app_update.dart, Handover).
  await Handover.adopt(tr('Vesopa EPOS Limited\\Vesopa EPOS'));

  // BEFORE anything reads local storage, and before the window is even shown.
  //
  // A till that lost power mid-write is left with a truncated preferences file,
  // and every read of it throws from then on. That used to leave the app
  // spinning on black for ever, in a window it will not let anybody close, with
  // no cure but deleting a folder in AppData by hand. Repairing it here fixes
  // it for every provider at once, because they all reach for the same
  // SharedPreferences singleton.
  //
  // It never touches the sales database. See startup_repair.dart for why that
  // rule is not negotiable.
  final repair = await repairStorageIfNeeded();

  // An update somebody chose to take "On next start" runs now, before
  // anything else opens (data/app_update.dart). Returns at once otherwise.
  await Updater.applyPending(VesopaBrand.appVersion);

  // The activity log: taps, screens, sign-ins and errors, to a local file and
  // to the back office's Activity Log. See data/activity_log.dart.
  ActivityLog.instance
    ..configure(app: 'epos', appVersion: VesopaBrand.appVersion, apiBase: Api.base)
    ..installErrorHandlers();
  unawaited(terminalDeviceId().then((id) => ActivityLog.instance.deviceId = id).catchError((_) => ''));

  // Every card sale, refund and check, approved or not, to the back office's
  // Card payments page. See payments/card_log.dart.
  CardLog.instance.apiBase = Api.base;

  // This terminal's settings from the back office, before any provider reads
  // them, so a reinstall starts with its printers (data/terminal_sync.dart).
  String? fingerprint;
  try {
    fingerprint = await HardwareFingerprint.get().timeout(const Duration(seconds: 5));
  } catch (_) {
    // No fingerprint: this till signs in the ordinary way if it has to.
  }
  await relicenseIfNeeded(apiBase: Api.base, fingerprint: fingerprint, version: VesopaBrand.appVersion);
  await restoreTerminalSettings(apiBase: Api.base, version: VesopaBrand.appVersion, fingerprint: fingerprint);

  await _lockWindowToKiosk();
  // Every text box opens the till's keyboard, not only the ones built for it
  // (Pontardawe RFC, 2026-11-24: Settings and custom text had none).
  KeyboardAutoAsk.install();
  // English or Welsh before the first frame (l10n/tr.dart).
  await Lang.load();
  runApp(
    ProviderScope(
      overrides: [startupRepairProvider.overrideWithValue(repair)],
      child: const VesopaEposApp(),
    ),
  );
}

class VesopaEposApp extends ConsumerStatefulWidget {
  const VesopaEposApp({super.key});

  @override
  ConsumerState<VesopaEposApp> createState() => _VesopaEposAppState();
}

/// So a start-up notice has somewhere to be shown from.
final _rootNavigator = GlobalKey<NavigatorState>();

class _VesopaEposAppState extends ConsumerState<VesopaEposApp> {
  bool _splashDone = false;

  /// The database notice is shown once, not on every rebuild.
  bool _announcedRepair = false;

  /// So the recovery below runs once, not on every rebuild.
  bool _recommissioning = false;

  /// A terminal whose stored session predates the terminal token cannot read its
  /// staff list, so staff sign-on can never work on it. Rather than explain that
  /// on a screen the operator then has to act on, the till clears the session and
  /// shows the sign-in page: signing in is the fix, so ask for the sign-in.
  ///
  /// Only the session is cleared. The local database — the outbox of sales not yet
  /// pushed, parked bills, the cached catalogue — is deliberately left alone: the
  /// outbox is the only copy of that money, and wiping it to tidy up a token
  /// would destroy takings. Signing back into the same office picks all of it up
  /// and flushes the outbox on the next sync.
  void _recommissionIfNeeded(Session session) {
    if (_recommissioning) return;
    if (!session.signedIn || session.commissioned) return;

    _recommissioning = true;
    // After the frame: this is called from build, and signOut moves provider
    // state.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ref.read(sessionControllerProvider.notifier).signOut();
    });
  }

  /// Tell the venue when the till started with an empty sales file.
  ///
  /// Never silent. The terminal repaired itself and is selling again, which is
  /// the right outcome — but a sale that was waiting to be sent and could not
  /// be read is money the venue has to know about, and the file is kept so
  /// somebody can try to get it back. Saying nothing here would be choosing to
  /// let a shortfall be discovered at a month end instead.
  void _announceRepairOnce() {
    if (_announcedRepair || !_splashDone) return;
    final moved = ref.read(startupRepairProvider).databaseMovedTo;
    if (moved == null) return;

    _announcedRepair = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _rootNavigator.currentContext;
      if (context == null) return;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(tr('This till started with an empty sales file')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Its own copy of recent sales could not be read, so the till has started a new one and is ready to sell.\n\nAny sale on this terminal that had not yet reached the back office may have been in the old file. Sales the back office already has are safe. The old file has been kept, not deleted — send this path to support before anybody clears it:'),
                ),
                const SizedBox(height: 10),
                SelectableText(
                  moved,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('I have noted this')),
            ),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _announceRepairOnce();

    // Dark until the stored preference loads, so the app never flashes white
    // on startup before settling into the operator's actual choice.
    final mode = ref.watch(themeControllerProvider).value ?? ThemeMode.dark;
    final session = ref.watch(sessionControllerProvider);

    // Warm the note-key pictures. Listened for here, at the root, because this
    // widget is alive from launch — so the first emission of the cached set
    // lands while the splash is still animating and the images are decoded
    // before the till has even opened, which is what the venue asked for.
    //
    // It is a listen rather than a one-shot at startup because the set moves:
    // the first sync of a new terminal, and any artwork changed in the back
    // office afterwards, both arrive as a fresh emission here and get the same
    // treatment.
    ref.listen(cashDenominationsProvider, (_, next) {
      final rows = next.value;
      if (rows != null && rows.isNotEmpty) warmCashNoteImages(rows, context);
    });

    final current = session.value;
    if (current != null) _recommissionIfNeeded(current);

    final venueFont = ref.watch(venueFontFamilyProvider);

    // The venue's card settings from the back office, kept in step.
    ref.watch(dojoOfficeSyncProvider);
    ref.watch(teyaSdkWarmupProvider);
    ref.watch(teyaRemoteCommandsProvider);

    // The activity log sends with the terminal's own token, read at send time.
    final activityToken = current?.terminalToken;
    ActivityLog.instance.token = () => activityToken;
    CardLog.instance.token = () => activityToken;
    unawaited(CardLog.instance.flush());

    // The venue's language, as the back office has it (Settings, Language can
    // override it on this till).
    if (activityToken != null && activityToken.isNotEmpty) {
      Lang.refreshVenue(() async {
        final r = await http.get(Uri.parse('${Api.base}/api/tap/language'),
            headers: {'Authorization': 'Bearer $activityToken', 'Accept': 'application/json'}).timeout(const Duration(seconds: 10));
        return r.statusCode == 200 ? jsonDecode(r.body) as Map<String, dynamic> : <String, dynamic>{};
      });
    }

    // A change of language rebuilds every page, in the new one (l10n/tr.dart).
    return ValueListenableBuilder<String>(
      valueListenable: Lang.current,
      builder: (context, lang, _) => MaterialApp(
      key: ValueKey('lang-$lang'),
      locale: Lang.locale,
      supportedLocales: const [Locale('en', 'GB'), Locale('cy')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: tr('VesopaEPOS'),
      navigatorKey: _rootNavigator,
      debugShowCheckedModeBanner: false,
      navigatorObservers: [ActivityLog.instance.observer],
      // The till's own keyboard tells the pages it is there, as a phone's does,
      // so a dialog moves up above it (keyboard_dock.dart).
      // Vesopa Play's now-playing bar over every screen (ui/play_overlay.dart).
      builder: (context, child) => KeyboardInsets(child: ActivityLog.instance.wrap(LanIdentifyBanner(child: TillPlayOverlay(navigator: _rootNavigator, child: child ?? const SizedBox.shrink())))),
      // The venue's font, if it has chosen one and this terminal has it on
      // disk. Null until the list has loaded, which is the honest answer: the
      // alternative is lettering the whole till in the app's own typeface and
      // then swapping the lot a second later, in front of a customer.
      theme: buildPosTheme(Brightness.light, fontFamily: venueFont),
      darkTheme: buildPosTheme(Brightness.dark, fontFamily: venueFont),
      themeMode: mode,
      home: !_splashDone
          // The splash is held until the staff list has had its chance to
          // refresh, so the till opens on current names and PINs rather than on
          // whatever it had when it was last switched off. Bounded, so a till
          // with no network still opens — see refreshStaffBeforeOpening.
          ? SplashPage(
              onDone: () async {
                await refreshStaffBeforeOpening(ref);
                if (mounted) setState(() => _splashDone = true);
                _announceRepairOnce();
              },
            )
          : switch (session) {
              // Not commissioned yet, or signed out: ask who this is. The till
              // cannot sell before it knows which venue's catalogue to load.
              AsyncData(value: final s) when !s.signedIn => const SignInPage(),
              // Holds a session but no terminal token: _recommissionIfNeeded is
              // clearing it, so show the sign-in it is about to land on rather
              // than a flash of the till.
              AsyncData(value: final s) when !s.commissioned =>
                const SignInPage(),
              AsyncData() => const _LockedTill(child: PosShell()),
              // Loading *and* error used to land here together, on a bare
              // spinner — so a session that could not be read showed exactly
              // what a session still loading shows, for ever. They are told
              // apart now, and even the loading case is given a deadline.
              _ => _StartingUp(session: session),
            },
    ));
  }
}

/// The wait before the till opens, with a way out of it.
///
/// A start-up that takes longer than [_patience] is not slow, it is stuck:
/// everything on this path is local. So the till tries the repair itself, once,
/// and shows [RecoveryPage] if that does not free it. The old behaviour — spin
/// for ever and say nothing — is the bug this exists to remove.
class _StartingUp extends ConsumerStatefulWidget {
  const _StartingUp({required this.session});

  final AsyncValue<Session> session;

  @override
  ConsumerState<_StartingUp> createState() => _StartingUpState();
}

class _StartingUpState extends ConsumerState<_StartingUp> {
  /// Generous, because a cold Windows till on a spinning disk is genuinely slow
  /// on the first launch after an update — and mean enough that nobody stands
  /// in front of a dead screen wondering.
  static const _patience = Duration(seconds: 12);

  Timer? _deadline;
  bool _stuck = false;
  bool _triedRepair = false;

  @override
  void initState() {
    super.initState();
    _deadline = Timer(_patience, _giveUpWaiting);
  }

  @override
  void dispose() {
    _deadline?.cancel();
    super.dispose();
  }

  /// One silent repair, then ask. The operator is only involved if the till
  /// could not sort itself out — which is the whole request.
  Future<void> _giveUpWaiting() async {
    if (!mounted || _triedRepair) return;
    _triedRepair = true;

    await repairStorageIfNeeded();
    if (!mounted) return;

    ref.invalidate(sessionControllerProvider);
    // A second, shorter grace period: if the repair worked, the session
    // rebuilds in milliseconds and this widget is gone before it fires.
    _deadline = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _stuck = true);
    });
  }

  Future<void> _retry() async {
    ref.invalidate(sessionControllerProvider);
    if (!mounted) return;
    setState(() {
      _stuck = false;
      _triedRepair = false;
    });
    _deadline?.cancel();
    _deadline = Timer(_patience, _giveUpWaiting);
  }

  @override
  Widget build(BuildContext context) {
    final failure = widget.session.error ?? ref.watch(startupRepairProvider).failure;

    // An error is not a wait. Shown at once rather than after the deadline:
    // there is nothing left to wait for.
    if (failure != null || _stuck) {
      return RecoveryPage(
        onRetry: _retry,
        failure: failure,
        stuck: failure == null,
      );
    }
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

/// The till, with the idle screen over the top of it when it is up.
///
/// Wrapping the shell rather than living inside it, for two reasons:
///
///  * The idle screen has to cover *everything*, dialogs and sheets included. A
///    lock that a half-open payment dialog painted over would not be a lock.
///  * The shell keeps its state while the screen is up. Whoever signs back on
///    returns to the same bill, the same category, the same scroll position —
///    the till was covered, not restarted.
/// Whether the idle screen is up, for [WindowGuard].
bool _idleShowing = false;

class _LockedTill extends ConsumerWidget {
  const _LockedTill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Start the background pulls that feed this. Watched here rather than in the
    // shell so the settings are loaded and the timer configured before the first
    // sale can complete.
    ref.watch(tillSettingsRefreshProvider);
    ref.watch(staffSyncProvider);

    final settings = ref.watch(tillSettingsProvider);
    final staffSession = ref.watch(staffSessionProvider);

    // A venue with the idle screen switched off never sees any of this, and the
    // pointer listener below costs it nothing.
    //
    // The second clause is what covers a till that has just been switched on:
    // nobody has signed on yet, so a venue that wants a PIN gets the idle screen
    // rather than an open till. Where the venue does *not* want a PIN there is
    // nothing to unlock with, so the till simply opens.
    //
    // canSignOn is the guard against locking a terminal shut. A till with no
    // staff cached — commissioned before the terminal token existed, or at a
    // venue that has not added anyone — cannot answer a PIN, so it is never held
    // behind one at startup. The screensaver still appears after a sale, and the
    // pad it opens carries its own way out.
    final canSignOn = ref.watch(canSignOnProvider);
    final showIdle = settings.idleEnabled &&
        (staffSession.idle ||
            (settings.idleRequirePin && canSignOn && !staffSession.signedOn));

    // While the idle screen is up, nothing else may sit over the till or keep
    // it disabled behind a hidden dialog (data/window_guard.dart).
    _idleShowing = showIdle;
    WindowGuard.start(() => _idleShowing);

    return Listener(
      // Any pointer down anywhere is activity. `behavior: deferToChild` would
      // miss taps that the child handles, which is most of them — this has to see
      // the event on the way past, not compete for it.
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        StrayTouchBanner.lastTillTouch = DateTime.now();
        ref.read(staffSessionProvider.notifier).touch();
      },
      onPointerSignal: (_) => ref.read(staffSessionProvider.notifier).touch(),
      child: Stack(
        children: [
          child,
          // The idle screen does not blink in and out. It comes down over the
          // till like a shutter and goes back up off it, which is what makes
          // "the till locked" and "the till opened" read as events rather than
          // as a repaint. [_IdleShutter] owns that movement, and keeps the
          // screen mounted for as long as it takes to leave.
          _IdleShutter(
            showing: showIdle,
            builder: (_) => IdleScreen(settings: settings),
          ),
          // Above the shutter, deliberately.
          //
          // An unmanned gym till spends its whole life locked: nobody is signed
          // on to it and the screensaver is down. That is the state the door has
          // to work in, so a greeting painted underneath the lock would be the
          // one screen this feature exists to draw and the one screen nobody
          // ever sees.
          //
          // It draws nothing at all when the door has nothing to say, and it
          // passes every touch straight through -- see ui/gym_greeting.dart.
          GymGreetingLayer(apiBase: ref.watch(apiBaseProvider)),
          // Above everything: touches reaching the customer display instead
          // of this till (ui/stray_touch_banner.dart).
          const StrayTouchBanner(),
        ],
      ),
    );
  }
}

/// The idle screen's entrance and exit: down from the top, and back up to it.
///
/// This exists because `if (showIdle) IdleScreen(...)` cannot animate away — by
/// the time the flag is false the widget is already gone, so an exit has nothing
/// left to run on. Holding the screen here keeps it mounted through the whole
/// closing move and only then lets it go, which is also what resets it: the
/// state (and with it any half-typed PIN) is disposed when the shutter finishes
/// lifting, never while it is still on screen.
class _IdleShutter extends StatefulWidget {
  const _IdleShutter({required this.showing, required this.builder});

  final bool showing;
  final WidgetBuilder builder;

  @override
  State<_IdleShutter> createState() => _IdleShutterState();
}

class _IdleShutterState extends State<_IdleShutter>
    with SingleTickerProviderStateMixin {
  /// Slower coming down than going up, on purpose. The lock is the till taking
  /// itself away and can afford to be seen doing it; the unlock is answering
  /// someone who has just typed their PIN and is waiting, so it gets out of the
  /// way. Equal timings made the unlock feel like a delay.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    reverseDuration: const Duration(milliseconds: 320),
    // A till that starts up locked is locked, not caught mid-close.
    value: widget.showing ? 1 : 0,
  );

  /// Decelerating in and accelerating out, so the shutter lands rather than
  /// stops, and leaves rather than drifts.
  late final Animation<double> _slide = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(covariant _IdleShutter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showing != oldWidget.showing) {
      if (widget.showing) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _slide,
      builder: (context, _) {
        // Fully up and out of the way: nothing in the tree, so the till below is
        // untouched by a lock that is not happening. This is also what disposes
        // the idle screen's state, so the next lock opens a clean one.
        if (_controller.isDismissed) return const SizedBox.shrink();

        // Off the top by its own height at 0, flush at 1. Unpositioned, exactly
        // as the screen was before: SlideTransition is a transform and passes
        // the stack's constraints straight through, so the shutter still covers
        // everything.
        return FractionalTranslation(
          translation: Offset(0, _slide.value - 1),
          // The leading edge, and the only thing on this screen that is not
          // black: a lime rule riding the bottom of the shutter as it travels.
          // It reads as the brand closing the till rather than the display
          // failing, which on a shop floor is the difference that matters. It
          // fades out as the shutter seats, so the screen at rest is the
          // venue's picture and nothing else.
          child: Stack(
            children: [
              widget.builder(context),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Opacity(
                    // Gone by the time it lands. Held at full while travelling
                    // so the edge is legible for the whole move.
                    opacity: (1 - _slide.value).clamp(0.0, 1.0),
                    child: Container(
                      height: 3,
                      decoration: const BoxDecoration(
                        color: Pos.brand,
                        boxShadow: [
                          BoxShadow(color: Pos.brand, blurRadius: 18, spreadRadius: 1),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
