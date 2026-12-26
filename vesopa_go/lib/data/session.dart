/// Where Vesopa Go is, and everything the screens read.
///
/// The phone's life has five phases, and every screen is one of them:
///
///   booting   reading its terminal token from the phone's secure storage
///   welcome   not set up: Sign in with Vesopa, Register a venue, or the demo
///   setup     signed in: choose how this phone is used
///   locked    set up, nobody signed on: PIN, staff card or Face ID
///   ready     a clerk is signed on and serving
///
/// The terminal token is in the Keychain / Keystore (flutter_secure_storage),
/// never in plain preferences: it is what makes this phone a till.
///
/// With Vesopa EPOS, the phone is one terminal among the tills: it pulls the
/// venue's shared open bills every few seconds (a bill another terminal holds
/// shows here as held by it, and must be claimed before it is changed), pushes
/// its own, sends kitchen tickets to the venue's stations, and records the
/// sale when a bill is paid -- the same rows a till writes.
library;

import 'recent_venues.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../counter/data/journal.dart';
import '../counter/data/lite_state.dart' show currentSaleProvider, liteSettingsProvider;
import '../display/data/display_hub.dart';
import '../kitchen/data/providers.dart' show dineInInboxProvider, kitchenSessionProvider, ticketBoardProvider;
import '../payments/payment_service.dart';
import '../payments/stripe_machines.dart';
import '../payments/teya_machine.dart';
import '../payments/teya_sdk_mobile.dart';
import '../ui/tv.dart' show GoDevice;
import 'go_options.dart';
import 'mix_match_types.dart';
import 'lan/lan_link.dart' show LanMessage;
import 'lan/lan_service.dart';
import '../config/constants.dart' show apiBase, goAppVersion;
import '../payments/stripe_tap.dart';
import '../remote/go_remote.dart';
import 'terminal_sync.dart';
import 'screen_set.dart';

export 'go_options.dart';
export 'screen_set.dart';
import 'api.dart';
import 'connection.dart';
import 'demo_venue.dart';
import 'go_push.dart';
import 'models.dart';
import 'outbox.dart';
import 'own_bills.dart';
import 'payloads.dart';
import 'venue_data.dart';
import 'venue_keep.dart';
import 'package:vesopa_go/l10n/tr.dart';

enum Phase { booting, welcome, setup, locked, ready }

/// QR Pay as the back office set it (server qr_pay.js).
/// The card machines this venue can use, and this device's own choice
/// (server tap.js cardMachines; Settings, Card payments, Card Machines tabs).
@immutable
class CardMachines {
  const CardMachines({this.own = '', this.dojo = true, this.teya = false, this.stripe = false, this.known = false});

  /// This device's own provider ('dojo', 'teya' or 'stripe'), '' to follow the venue.
  final String own;
  final bool dojo;
  final bool teya;

  /// Vesopa Pay (Stripe underneath): Vesopa Tap to Pay and the Vesopa Reader.
  final bool stripe;

  /// Whether the server said: an older one does not, and the tabs then show
  /// what the device uses now without offering a change.
  final bool known;

  factory CardMachines.fromJson(Object? raw) {
    if (raw is! Map) return const CardMachines();
    return CardMachines(
      own: '${raw['own'] ?? ''}',
      dojo: raw['dojo'] != false,
      teya: raw['teya'] == true,
      stripe: raw['stripe'] == true,
      known: true,
    );
  }
}

@immutable
class QrPaySettings {
  const QrPaySettings({this.available = false, this.emailLink = true, this.onBill = false, this.environment, this.known = false});
  final bool available;

  /// Whether the server said anything about QR Pay. An older server does
  /// not: then Go asks for the payment and shows the server's own answer,
  /// rather than warning about a key that may well be there.
  final bool known;
  final bool emailLink;
  final bool onBill;

  /// 'live' or 'sandbox': which money the venue's online key takes.
  final String? environment;

  factory QrPaySettings.fromJson(Object? raw) {
    final j = raw is Map ? raw : const {};
    return QrPaySettings(
      available: j['available'] == true,
      emailLink: j['email_link'] != false,
      onBill: j['on_bill'] == true,
      environment: j['environment'] as String?,
      known: raw is Map,
    );
  }
}

/// The venue's Vesopa Go settings from the back office (tips on by default).
@immutable
class TapConfig {
  const TapConfig({
    this.environment = 'sandbox',
    this.tips = true,
    this.tipPercents = const [10, 12.5, 15],
    this.servicePercents = const [0, 10, 12.5],
    this.allowCash = true,
    this.receiptEmail = true,
    this.go = const GoOptions(),
    this.licensed = true,
    this.consolidateLines = true,
    this.idleImageUrl,
    this.idleMessage = 'Touch to begin',
    this.branding = const {},
    this.staffPhotos = const {},
    this.softwareHouseId = '',
    this.resellerId = '',
    this.screens = ScreenSet.empty,
    this.homeScreenId,
    this.topBarScreenId,
    this.bottomBarScreenId,
    this.goLayouts = const {},
    this.productPhotos = const {},
    this.sectionPhotos = const {},
    this.teya = const TeyaSettings(),
    this.tapProvider = 'dojo',
    this.modules,
    this.cashNotes = const [],
    this.fontSlug = '',
    this.qrPay = const QrPaySettings(),
    this.testVenue = false,
    this.joinUrl = '',
    this.country = 'GB',
    this.currency = 'GBP',
    this.lockedPages,
    this.features = const [],
    this.plan,
    this.lockedModes = const {},
    this.cardMachines = const CardMachines(),
  });

  /// The venue's plan (offices.plan): 'tap' for a venue registered through
  /// Vesopa Go, null when the server does not say.
  final String? plan;

  /// Device modes this venue's plan does not allow (server go_plan.js): a
  /// Go-registered venue's `kitchen` and `display`, shown but locked.
  final Set<String> lockedModes;
  bool get goRegistered => plan == 'tap';

  /// A Bangladesh venue's QR starter set (server venue_features.js,
  /// 2026-12-10): the Go pages it has not asked for yet, or null when every
  /// page is open (every UK venue). [features] lists each one to request.
  final Set<String>? lockedPages;
  final List<Map<String, dynamic>> features;
  bool featureOn(String page) => lockedPages == null || !lockedPages!.contains(page);
  final String environment;

  /// The venue's country and currency (server region.js, 2026-12-09). A
  /// Bangladesh venue takes payment by QR Pay through BosheBoshe, in taka:
  /// no Tap to Pay, card machine or Google Pay.
  final String country;
  final String currency;
  bool get bangladesh => country == 'BD';

  /// Bangladesh with Tap to Pay switched on for the venue (Stripe on Vesopa's
  /// account, charged in GBP; owner, 2026-12-13). Otherwise Bangladesh is QR only.
  bool get bdQrOnly => bangladesh && tapProvider != 'stripe';

  /// QR Pay (back office, Card Payments > Online checkout): the customer pays
  /// the bill on their own phone.
  final QrPaySettings qrPay;

  /// A venue that takes no real money (its card machine on Dojo's sandbox, or
  /// a practice copy): Go may take a pretend Tap to Pay where the device has
  /// none, such as an iPad (owner, 2026-11-02).
  final bool testVenue;

  /// Where a customer joins the venue's loyalty scheme on their own phone (its
  /// loyalty app), shown as a code beside the card reader. Empty when the back
  /// office knows of nowhere to join: then no code is shown.
  final String joinUrl;
  final bool tips;
  final List<double> tipPercents;
  final List<double> servicePercents;
  final bool allowCash;
  final bool receiptEmail;

  /// Every Vesopa Go option from the back office.
  final GoOptions go;

  /// Whether the venue has Vesopa Go on its licence. A server too old to say
  /// is taken as yes, so an update to the app never locks a venue out.
  final bool licensed;

  /// The till's own settings Go follows (`/api/till-settings/public`).
  final bool consolidateLines;
  final String? idleImageUrl;
  final String idleMessage;

  /// The venue's receipt as the tills print it (`/api/branding/public`):
  /// address, VAT number, header and footer, which parts show.
  final Map<String, dynamic> branding;

  /// Staff id to photo (back office, Staff > Photo).
  final Map<String, String> staffPhotos;

  /// Dojo's partner ids, shown on the card machine page as the till shows them.
  final String softwareHouseId;
  final String resellerId;

  /// The venue's programmed screens (back office, Screen Programming) and the
  /// till's choice of home screen and bars. No home screen: the built-in
  /// departments and products, as on the till.
  final ScreenSet screens;
  final int? homeScreenId;
  final int? topBarScreenId;
  final int? bottomBarScreenId;

  /// Go's own layouts, `{form: {screenId: buttons}}` (layout_editor.dart).
  final Map<String, Map<String, dynamic>> goLayouts;

  /// The venue's photos beyond the products' own (the online menu's):
  /// PLU to photo, and section name (lower case) to photo (photo_menu.dart).
  final Map<String, String> productPhotos;
  final Map<String, String> sectionPhotos;

  /// Who takes Tap to Pay here: 'dojo', or 'stripe' where the venue chose it.
  final String tapProvider;

  /// The venue's card machines and this device's own choice of one.
  final CardMachines cardMachines;

  /// The venue's Teya card machines, when it takes cards with Teya
  /// (teya_machine.dart); off, it takes them with Dojo.
  final TeyaSettings teya;

  /// The venue's modules that are on (/till/modules), or null when not known
  /// (an older server, or never fetched): then nothing is hidden.
  final Set<String>? modules;
  bool moduleOn(String key) => modules == null || modules!.contains(key);

  /// The venue's banknote keys for the payment page (/till/denominations).
  final List<dynamic> cashNotes;

  /// The venue's lettering (back office, Till settings > Lettering), as the
  /// till letters itself: a slug from /api/till/fonts, empty for the default.
  final String fontSlug;

  /// The venue's own logo (back office, Branding), when it shows one.
  String? get logoUrl {
    final url = '${branding['logo_url'] ?? ''}'.trim();
    final show = branding['show_logo'];
    return url.isEmpty || show == 0 || show == false ? null : url;
  }

  /// The venue's mark for Go's own screens (idle, PIN): the receipt logo,
  /// else whatever logo the venue has anywhere (/api/branding/public's
  /// mark_url, 2026-10-31). Null: none anywhere, and Go's mark is drawn.
  String? get markUrl {
    final own = '${branding['logo_url'] ?? ''}'.trim();
    if (own.isNotEmpty) return own;
    final any = '${branding['mark_url'] ?? ''}'.trim();
    return any.isEmpty ? null : any;
  }

  /// The home screen to draw, or null for the built-in grid.
  TillScreen? get home => screens.surfaceById(homeScreenId, ScreenSurface.sale);

  /// Whether a second tap of the same item raises the quantity.
  bool get stacks => switch (go.stackLines) { 'on' => true, 'off' => false, _ => consolidateLines };

  factory TapConfig.fromJson(Map<String, dynamic> j) {
    final region = j['region'] is Map ? Map<String, dynamic>.from(j['region'] as Map) : const <String, dynamic>{};
    final currency = '${region['currency'] ?? 'GBP'}';
    // Every price Go shows follows the venue's currency.
    setMoneyCurrency(currency);
    final till = j['till'] is Map ? Map<String, dynamic>.from(j['till'] as Map) : const <String, dynamic>{};
    // This device's own screen saver (back office, Vesopa Go > Screens),
    // else the venue's idle picture.
    final own = '${j['device_idle'] ?? ''}'.trim();
    final idle = own.isNotEmpty ? own : '${till['idle_image_url'] ?? ''}'.trim();
    List<double> nums(Object? v, List<double> d) =>
        v is List ? [for (final n in v) (n as num).toDouble()] : d;
    return TapConfig(
      environment: j['environment'] as String? ?? 'sandbox',
      tips: j['tips'] as bool? ?? true,
      tipPercents: nums(j['tip_percents'], const [10, 12.5, 15]),
      servicePercents: nums(j['service_percents'], const [0, 10, 12.5]),
      allowCash: j['allow_cash'] as bool? ?? true,
      receiptEmail: j['receipt_email'] as bool? ?? true,
      go: GoOptions.fromJson(j['go']),
      licensed: j['go_licensed'] as bool? ?? true,
      // The till's rule: absent is on (tap Carling three times, the bill says 3 Carling).
      consolidateLines: switch (till['consolidate_lines']) { null => true, final v => v == true || v == 1 || v == '1' || v == 'true' },
      idleImageUrl: idle.isEmpty ? null : idle,
      idleMessage: till['idle_message'] as String? ?? tr('Touch to begin'),
      branding: j['branding'] is Map ? Map<String, dynamic>.from(j['branding'] as Map) : const {},
      staffPhotos: j['photos'] is Map ? {for (final e in (j['photos'] as Map).entries) '${e.key}': '${e.value}'} : const {},
      softwareHouseId: '${j['software_house_id'] ?? ''}',
      resellerId: '${j['reseller_id'] ?? ''}',
      screens: j['screens'] is List ? ScreenSet.fromJson({'screens': j['screens']}) : ScreenSet.empty,
      homeScreenId: (till['home_screen_id'] as num?)?.toInt(),
      topBarScreenId: (till['top_bar_screen_id'] as num?)?.toInt(),
      bottomBarScreenId: (till['bottom_bar_screen_id'] as num?)?.toInt(),
      productPhotos: {for (final e in ((j['menu_photos'] as Map?)?['products'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'},
      sectionPhotos: {for (final e in ((j['menu_photos'] as Map?)?['sections'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'},
      teya: TeyaSettings.fromJson(j['teya']),
      tapProvider: '${j['tap_provider'] ?? 'dojo'}',
      cardMachines: CardMachines.fromJson(j['card_machines']),
      modules: j['modules'] is List ? {for (final m in j['modules'] as List) '$m'} : null,
      cashNotes: j['notes'] is List ? j['notes'] as List : const [],
      fontSlug: '${till['font_family'] ?? ''}'.trim(),
      qrPay: QrPaySettings.fromJson(j['qr_pay']),
      testVenue: j['test_venue'] == true,
      joinUrl: '${j['join_url'] ?? ''}'.trim(),
      plan: j['plan'] is String ? j['plan'] as String : null,
      lockedModes: j['locked_modes'] is List ? {for (final m in j['locked_modes'] as List) '$m'} : const {},
      country: '${region['country'] ?? 'GB'}',
      currency: currency,
      lockedPages: region['features'] is Map && (region['features'] as Map)['locked_go'] is List
          ? {for (final p in (region['features'] as Map)['locked_go'] as List) '$p'}
          : null,
      features: region['features'] is Map && (region['features'] as Map)['features'] is List
          ? [for (final f in (region['features'] as Map)['features'] as List) if (f is Map) Map<String, dynamic>.from(f)]
          : const [],
      goLayouts: {
        for (final form in const ['tablet', 'phone'])
          if (j['layouts'] is Map && (j['layouts'] as Map)[form] is Map) form: Map<String, dynamic>.from((j['layouts'] as Map)[form] as Map),
      },
    );
  }
}

/// A card payment taken here today, for a receipt or a refund.
@immutable
class RecentPayment {
  const RecentPayment({required this.paymentId, required this.billId, required this.billName, required this.amountMinor, required this.tipMinor, required this.at, required this.clerk, this.refundedMinor = 0});
  final String paymentId;
  final String billId;
  final String billName;
  final int amountMinor;
  final int tipMinor;
  final DateTime at;
  final String clerk;
  final int refundedMinor;
  int get totalMinor => amountMinor + tipMinor;
}

@immutable
class TapState {
  const TapState({
    required this.phase,
    this.venue,
    this.demo = false,
    this.clerk,
    this.lastClerk,
    this.staff = const [],
    this.categories = const [],
    this.products = const [],
    this.tables = const [],
    this.bills = const {},
    this.config = const TapConfig(),
    this.recent = const [],
    this.alerts = const [],
    this.online = true,
    this.sharing = false,
    this.pendingSync = 0,
    this.message,
    this.lastClosed,
  });

  final Phase phase;
  final Venue? venue;
  final bool demo;
  final Clerk? clerk;

  /// Who last signed on here: Face ID brings back only them.
  final Clerk? lastClerk;
  final List<Clerk> staff;
  final List<MenuCategory> categories;
  final List<Product> products;
  final List<TableInfo> tables;

  /// Open bills by id: this phone's and (connected) every other terminal's.
  final Map<String, Bill> bills;
  final TapConfig config;
  final List<RecentPayment> recent;

  /// "Table 4: food ready", newest first, until the clerk clears them.
  final List<String> alerts;
  final bool online;

  /// True once the venue's shared bills have been read: the floor is the whole room.
  final bool sharing;

  /// Sales and tickets waiting to reach the back office.
  final int pendingSync;
  final String? message;

  /// The last bill paid in full: the counter's day journal and reports read
  /// it, whichever screen took the payment.
  final Bill? lastClosed;

  Bill? billForTable(String tableId) {
    for (final b in bills.values) {
      if (b.tableId == tableId) return b;
    }
    return null;
  }

  /// Every order open at a table: one per person or group when they asked for
  /// their own (owner, 2026-11-07: "A's order, B's order"), oldest first.
  List<Bill> billsForTable(String tableId) =>
      [for (final b in bills.values) if (b.tableId == tableId) b]..sort((a, b) => a.id.compareTo(b.id));

  TableState tableState(String tableId) {
    final b = billForTable(tableId);
    if (b == null) return TableState.free;
    if (b.lines.isEmpty) return TableState.seated;
    if (b.dueMinor <= 0) return TableState.paid;
    if (b.paidMinor > 0) return TableState.bill;
    if (b.lines.any((l) => l.sent && l.product.course >= 2)) return TableState.mains;
    return TableState.ordered;
  }

  TapState copyWith({
    Phase? phase,
    Venue? venue,
    bool? demo,
    Clerk? clerk,
    bool clearClerk = false,
    Clerk? lastClerk,
    List<Clerk>? staff,
    List<MenuCategory>? categories,
    List<Product>? products,
    List<TableInfo>? tables,
    Map<String, Bill>? bills,
    TapConfig? config,
    List<RecentPayment>? recent,
    List<String>? alerts,
    bool? online,
    bool? sharing,
    int? pendingSync,
    String? message,
    Bill? lastClosed,
  }) =>
      TapState(
        phase: phase ?? this.phase,
        venue: venue ?? this.venue,
        demo: demo ?? this.demo,
        clerk: clearClerk ? null : (clerk ?? this.clerk),
        lastClerk: lastClerk ?? this.lastClerk,
        staff: staff ?? this.staff,
        categories: categories ?? this.categories,
        products: products ?? this.products,
        tables: tables ?? this.tables,
        bills: bills ?? this.bills,
        config: config ?? this.config,
        recent: recent ?? this.recent,
        alerts: alerts ?? this.alerts,
        online: online ?? this.online,
        sharing: sharing ?? this.sharing,
        pendingSync: pendingSync ?? this.pendingSync,
        message: message,
        lastClosed: lastClosed ?? this.lastClosed,
      );
}

final apiProvider = Provider<TapApi>((ref) => TapApi());

final paymentsProvider = Provider<PaymentService>((ref) {
  final demo = ref.watch(tapProvider.select((s) => s.demo));
  if (demo) return DemoPayments();
  // Bangladesh: QR Pay through BosheBoshe only, no Stripe, Dojo or Teya.
  if (ref.watch(tapProvider.select((s) => s.config.bdQrOnly))) return QrOnlyPayments();
  // Stripe where the venue or this device chose it (Who takes the cards, Terminals).
  if (ref.watch(tapProvider.select((s) => s.config.tapProvider)) == 'stripe') {
    return StripeTapToPay(ref.watch(apiProvider));
  }
  // A Teya venue (back office, Card Payments) pays on its Teya machines.
  final teya = ref.watch(tapProvider.select((s) => s.config.teya));
  // Teya's own SDK on this phone or tablet, paired with its machine by a code
  // (teya_sdk_mobile.dart, 2026-12-17), where the venue may use it; the back
  // office's machine otherwise.
  if (teya.mobileSdk && !GoDevice.isTv) {
    final session = ref.read(tapProvider.notifier);
    // Started now, so a refund works before this device's first Teya sale.
    unawaited(session.teyaStart().then((_) {}, onError: (Object _) {}));
    return TeyaMobilePayments(teya.sdk!, instanceId: session.deviceId, currency: ref.read(tapProvider).config.currency);
  }
  if (teya.enabled) return TeyaCardMachine(ref.watch(apiProvider), teya, tillName: ref.read(tapProvider.notifier).terminalName);
  return DojoCardMachine(ref.watch(apiProvider));
});

final tapProvider = NotifierProvider<TapSession, TapState>(TapSession.new);

/// A bill id to offer the clerk who has just signed on: their own sale, open
/// elsewhere. Null when there is nothing to offer.
final clerkSaleOfferProvider = NotifierProvider<ClerkSaleOffer, String?>(ClerkSaleOffer.new);

class ClerkSaleOffer extends Notifier<String?> {
  @override
  String? build() => null;
  void offer(String? billId) => state = billId;
  void clear() => state = null;
}

/// A QR Pay payment made from a printed bill's code, waiting to go on its
/// bill (the pay page takes it as a tender the next time the bill is open,
/// or at once when it is).
@immutable
class QrBillPayment {
  const QrBillPayment({required this.id, required this.billRef, required this.intentId, required this.amountMinor});
  final String id;
  final String billRef;
  final String intentId;
  final int amountMinor;
}

/// Bill id to the QR payments made from its printed code.
final qrBillPaymentsProvider = NotifierProvider<QrBillPayments, Map<String, List<QrBillPayment>>>(QrBillPayments.new);

class QrBillPayments extends Notifier<Map<String, List<QrBillPayment>>> {
  @override
  Map<String, List<QrBillPayment>> build() => const {};

  void add(QrBillPayment p) {
    final now = [...?state[p.billRef]];
    if (now.any((x) => x.id == p.id)) return;
    state = {...state, p.billRef: [...now, p]};
  }

  /// Taken onto the bill: forgotten.
  void taken(String billRef, String id) {
    final left = [for (final x in state[billRef] ?? const <QrBillPayment>[]) if (x.id != id) x];
    state = {...state, billRef: left};
  }
}

/// What Continue with Vesopa answered when the login runs several sites.
class SiteChoice {
  const SiteChoice({required this.pickToken, required this.sites});
  final String pickToken;
  final List<Map<String, dynamic>> sites;
}

/// Vesopa Play said something moved: 'player', 'screens', 'settings' or
/// 'orders'. Heard on the live connection; the Play pages read again.
final playNudge = ValueNotifier<({int n, String what})>((n: 0, what: ''));
void playMoved(String what) => playNudge.value = (n: playNudge.value.n + 1, what: what);

class TapSession extends Notifier<TapState> {
  static const _store = FlutterSecureStorage();
  static const _tokenKey = 'vesopa_go_token';
  static const _venueKey = 'vesopa_go_venue';
  static const _deviceKey = 'vesopa_go_device';
  static const _kindKey = 'vesopa_go_device_kind';
  static const _cacheKey = 'vesopa_go_venue_cache';
  final _uuid = const Uuid();

  Timer? _billTimer;
  Timer? _kitchenTimer;
  int _cursor = 0;
  String _deviceId = '';
  String _kind = '';
  final _readyTickets = <String>{};
  late final Outbox _outbox = Outbox(ref.read(apiProvider));

  /// This device's own open bills, as it keeps them (own_bills.dart).
  OwnBills _own = OwnBills('');

  /// Those from before a restart, until the venue's plan has been read: till
  /// then nobody is told of a change to one, as another till may have it now.
  final _unchecked = <String>{};

  /// Goes up when the device leaves a venue: an answer asked for before is the
  /// old venue's.
  int _visit = 0;

  /// The app this session runs in, as terminals and the back office name it.
  /// Set by main.dart.
  static String product = 'Vesopa Go';

  /// Set while this device runs as a customer display, which joins the
  /// venue's local link as a display (lib/display): the till side stays off it.
  static bool lanHeldByDisplay = false;

  /// In a browser. Set by tests.
  @visibleForTesting
  static bool web = kIsWeb;

  /// What this device is, never translated: it goes into [terminalName].
  static String get _madeAs => web ? 'Phone' : (GoDevice.isIpad ? 'iPad' : (_ios ? 'iPhone' : 'Android'));
  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  String get _tag => _deviceId.isEmpty ? '' : ' ${_deviceId.substring(0, 4).toUpperCase()}';

  /// The key this device's records are kept under: "iPhone (Vesopa Go) 3F2A".
  /// Sales, open bills, voids, its site and its given name are found by it, so
  /// it never changes on a device that has one. An iPad set up before Go knew
  /// it from an iPhone keeps "iPhone": people read [terminalLabel].
  String get terminalName => '${_kind.isEmpty ? _madeAs : _kind} ($product)$_tag';

  /// What people read: "iPad (Vesopa Go) 3F2A" on every iPad. Never stored with
  /// a record or compared; that is [terminalName].
  String get terminalLabel => '${tr(_madeAs)} ($product)$_tag';

  /// The label for a stored terminal name: this device's own, with whatever
  /// follows it ("... reader"), or for another device the [label] the back
  /// office gives, else its name as it is.
  String labelOf(String name, {String? label}) {
    if (_deviceId.isNotEmpty && name.startsWith(terminalName)) return terminalLabel + name.substring(terminalName.length);
    return label == null || label.isEmpty ? name : label;
  }

  String get deviceId => _deviceId;

  /// What the back office lists for this device: its screen in points and
  /// pixels as it lays out now, its kind, and the app's version.
  Map<String, Object?> _deviceReport() {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final ratio = view.devicePixelRatio;
    final size = view.physicalSize / ratio;
    return {
      'device_id': 'go-$_deviceId',
      'name': terminalName,
      'platform': _ios ? 'ios' : 'android',
      // The back office reads an Apple tablet as an iPad: an iPad in a narrow
      // split window is still one, and an iPhone with a wide screen is not.
      'form': (_ios && !web ? GoDevice.isIpad : size.shortestSide >= 600) ? 'tablet' : 'phone',
      'width_pt': size.width.round(),
      'height_pt': size.height.round(),
      'pixel_ratio': double.parse(ratio.toStringAsFixed(2)),
      'app_version': goAppVersion,
    };
  }

  @override
  TapState build() {
    ref.onDispose(() {
      _stopTimers();
      _life?.dispose();
    });
    // Whether the back office answers is known in one place (connection.dart).
    ref.listen(connectionProvider.select((c) => c.down), (_, down) => state = state.copyWith(online: !down, message: state.message));
    ref.listen(connectionProvider.select((c) => c.backs), (_, _) => unawaited(_readAgain()));
    listenSelf((was, now) {
      if (!identical(was?.bills, now.bills)) _keepBills();
    });
    unawaited(_boot());
    return const TapState(phase: Phase.booting);
  }

  /// An Android phone's own id, which a reinstall does not change, so the
  /// same phone keeps the same Go licence (owner, 2026-10-30: nine seats were
  /// a few test phones reinstalled). Hashed: the raw id never leaves the phone.
  /// Null elsewhere: the iPhone's Keychain already survives a reinstall.
  static Future<String?> _phoneId() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final id = await const MethodChannel('com.vesopa.go/device').invokeMethod<String>('androidId');
      if (id == null || id.isEmpty) return null;
      return sha256.convert(utf8.encode('vesopa-go:$id')).toString().substring(0, 32);
    } catch (_) {
      return null;
    }
  }

  Future<void> _boot() async {
    String? token;
    String? venue;
    try {
      token = await _store.read(key: _tokenKey);
      venue = await _store.read(key: _venueKey);
      // The id first: a word that will not read must not cost the device its id.
      _deviceId = await _store.read(key: _deviceKey) ?? '';
      _kind = await _store.read(key: _kindKey) ?? '';
      if (_deviceId.isEmpty) {
        _kind = _madeAs;
        _deviceId = await _phoneId() ?? _uuid.v4().replaceAll('-', '');
        // One after the other. A browser makes the key it locks these with on
        // its first write: two at once make two keys, and one value never
        // opens again.
        await _store.write(key: _kindKey, value: _kind);
        await _store.write(key: _deviceKey, value: _deviceId);
      } else if (_kind.isEmpty) {
        // Set up before the word was kept: the one its records already have.
        _kind = web ? tr('Phone') : (_ios ? 'iPhone' : tr('Android'));
        await _store.write(key: _kindKey, value: _kind);
      }
    } catch (_) {
      // An iPhone that a notification woke while it was locked cannot read them
      // until it is unlocked: not signed out, so read again once Go is opened.
      if (await _onceOpened()) return ref.mounted ? _boot() : null;
      // a phone restored from a backup can lose its Keychain items: set up again
    }
    if (!ref.mounted) return;
    if (_deviceId.isEmpty) _deviceId = _uuid.v4().replaceAll('-', '');
    if (token == null || venue == null) {
      await VenueKeep.enter('');
      if (!ref.mounted) return;
      // Not over a day opened meanwhile, as tests do.
      if (state.phase == Phase.booting) await ref.read(journalProvider.notifier).toVenue('');
      if (!ref.mounted) return;
      state = state.copyWith(phase: Phase.welcome);
      return;
    }
    final v = Venue.fromJson(jsonDecode(venue) as Map<String, dynamic>);
    final api = ref.read(apiProvider)
      ..token = token
      ..office = v.office;
    api.office = v.office;
    final bills = await _enterVenue(v.office);
    if (!ref.mounted) return;
    state = state.copyWith(phase: Phase.locked, venue: v, bills: bills);
    // This device's settings from the back office (data/terminal_sync.dart).
    await restoreTerminalSettings(apiBase: api.base, version: goAppVersion);
    startTerminalSettingsPush(apiBase: api.base);
    await _loadCache();
    await refresh();
  }

  /// Started out of sight: waits until Go is opened. False when it already is.
  Future<bool> _onceOpened() async {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return false;
    final opened = Completer<void>();
    final life = AppLifecycleListener(onResume: opened.complete);
    await opened.future;
    life.dispose();
    return true;
  }

  /// Try everything with the demo venue: no back office, pretend payments.
  /// Another app on this session can bring a demo venue of its own.
  void startDemo({
    Venue venue = demoVenue,
    List<Clerk> staff = demoClerks,
    List<MenuCategory> categories = demoCategories,
    List<Product> products = demoProducts,
    List<TableInfo>? tables,
  }) {
    _stopTimers();
    state = TapState(
      phase: Phase.locked,
      venue: venue,
      demo: true,
      staff: staff,
      categories: categories,
      products: products,
      tables: tables ?? demoTables,
    );
    unawaited(ref.read(journalProvider.notifier).toVenue(venue.office));
  }

  /// After Continue with Vesopa or Register: keep only the terminal token.
  /// Returns a [SiteChoice] when the login runs several sites.
  Future<SiteChoice?> commissioned(Map<String, dynamic> answer) async {
    if (answer['choose_site'] == true) {
      return SiteChoice(
        pickToken: answer['pick_token'] as String,
        sites: [for (final s in answer['sites'] as List? ?? const []) Map<String, dynamic>.from(s as Map)],
      );
    }
    final token = (answer['terminalToken'] ?? answer['token']) as String?;
    final user = Map<String, dynamic>.from(answer['user'] as Map? ?? const {});
    final office = (user['officeEmail'] ?? user['office_email'] ?? '') as String;
    if (token == null || office.isEmpty) throw TapApiError(0, tr('Vesopa did not sign this phone in.'));
    final api = ref.read(apiProvider)
      ..token = token
      ..office = office;
    api.office = office;
    await _store.write(key: _tokenKey, value: token);
    final bills = await _enterVenue(office);
    state = state.copyWith(
      phase: Phase.setup,
      bills: bills,
      venue: Venue(name: (user['officeName'] ?? user['office_name'] ?? tr('Your venue')) as String, office: office, mode: VenueMode.connected),
    );
    return null;
  }

  Future<void> chooseMode(VenueMode mode) async {
    final v = state.venue!;
    final venue = Venue(name: v.name, office: v.office, mode: mode, site: v.site);
    try {
      await _store.write(key: _venueKey, value: jsonEncode(venue.toJson()));
    } catch (_) {}
    state = state.copyWith(phase: Phase.locked, venue: venue);
    await refresh();
  }

  // ---- The venue's data ------------------------------------------------------------

  /// Staff, menu, floor and settings from the back office; the last good copy
  /// is kept so a phone that starts with no signal still knows its venue.
  /// True while the venue's menu, staff and settings are being fetched: the
  /// PIN screen's sync mark (owner, 2026-10-31).
  final syncing = ValueNotifier<bool>(false);

  // ---- Teya's SDK on this device (teya_sdk_mobile.dart, 2026-12-17) --------

  /// Start Teya with the venue's credentials, and route Teya refunds through it.
  Future<TeyaPairing?> teyaStart() async {
    final teya = state.config.teya;
    if (!teya.mobileSdk) {
      TapApi.teyaSdkRefund = null;
      return null;
    }
    final pairing = await TeyaMobileSdk.instance.start(teya.sdk!, instanceId: deviceId);
    TapApi.teyaSdkRefund = (paymentId, amount) async {
      final r = await TeyaMobileSdk.instance.refund(paymentId, amount, currency: state.config.currency);
      if (!r.ok) throw TapApiError(r.sure ? 409 : 0, r.message);
      return {'ok': true, 'refund_id': r.refundId, 'message': r.message};
    };
    return pairing;
  }

  /// Teya's pairing screen (a code to type on the card machine), then tell
  /// the back office which machine this device is now paired with.
  Future<TeyaPairResult?> teyaPair() async {
    if (await teyaStart() == null && !state.config.teya.mobileSdk) return null;
    unawaited(_teyaReport('pairing'));
    final r = await TeyaMobileSdk.instance.pair();
    await _teyaReport(r.ok && (r.pairing?.paired ?? false) ? 'paired' : (r.reason == 'UserCanceled' ? 'unpaired' : 'error'),
        pairing: r.pairing, note: r.ok ? null : (r.message ?? r.reason));
    return r;
  }

  /// Forget the card machine; the next payment needs pairing again.
  Future<void> teyaUnpair() async {
    if (await teyaStart() == null && !state.config.teya.mobileSdk) return;
    await TeyaMobileSdk.instance.unpair();
    await _teyaReport('unpaired');
  }

  Future<void> _teyaReport(String linkState, {TeyaPairing? pairing, String? note}) async {
    try {
      await ref.read(apiProvider).teyaSdkLink(
            state: linkState,
            pairing: pairing?.toServer(),
            note: note,
            sdkVersion: 'teya-mobile 1.10.0 ${TeyaMobileSdk.platformName}',
          );
    } catch (_) {
      // The back office catches up on the next pairing; the payment does not wait.
    }
  }

  Future<void> refresh() async {
    if (state.demo) return;
    final api = ref.read(apiProvider);
    final visit = _visit;
    syncing.value = true;
    try {
      final results = await Future.wait([
        api.staff(),
        api.products(),
        api.modifiers().catchError((Object _) => <String, dynamic>{}),
        api.screens().catchError((Object _) => <dynamic>[]),
        api.floor().catchError((Object _) => <dynamic>[]),
        api.tapConfig().catchError((Object _) => <String, dynamic>{}),
        api.tillSettings().catchError((Object _) => <String, dynamic>{}),
        api.branding().catchError((Object _) => <String, dynamic>{}),
        api.staffPhotos().catchError((Object _) => <String, dynamic>{}),
        api.layouts('tablet').catchError((Object _) => <String, dynamic>{}),
        api.layouts('phone').catchError((Object _) => <String, dynamic>{}),
        api.deals().catchError((Object _) => <dynamic>[]),
        api.photos().catchError((Object _) => <String, dynamic>{}),
        api.teyaConfig().catchError((Object _) => <String, dynamic>{}),
        api.modules().catchError((Object _) => <String, dynamic>{}),
        api.cashNotes().catchError((Object _) => <dynamic>[]),
        api.reportDevice(_deviceReport()).catchError((Object _) => null),
      ]);
      if (visit != _visit) return;
      final raw = {
        'staff': [for (final c in results[0] as List<Clerk>) {'id': c.id, 'name': c.name, 'pin': c.pin, 'swipe_card': c.card, 'permission_group': c.group, 'perms': c.permissions}],
        'products': results[1],
        'deals': results[11],
        'modifiers': results[2],
        'screens': results[3],
        'floor': results[4],
        'config': {...results[5] as Map<String, dynamic>, 'till': results[6], 'branding': results[7], 'photos': (results[8] as Map)['photos'], 'layouts': {'tablet': (results[9] as Map)['layouts'], 'phone': (results[10] as Map)['layouts']}, 'menu_photos': results[12], 'teya': results[13], 'modules': (results[14] as Map)['on'], 'notes': results[15], 'device_idle': results[16]},
      };
      _apply(raw);
      try {
        await (await SharedPreferences.getInstance()).setString(_cacheKey, jsonEncode(raw));
      } catch (_) {}
    } on TapApiError catch (e) {
      state = state.copyWith(message: e.message);
    } finally {
      syncing.value = false;
    }
    await _flushOutbox();
  }

  /// The connection is back: what waited goes first, then the bills, the menu
  /// and the live connection, without a button (connection.dart).
  Future<void> _readAgain() async {
    if (state.demo || ref.read(apiProvider).token == null) return;
    await _flushOutbox();
    if (!ref.mounted) return;
    if (_billTimer != null) {
      _dropLive();
      _connectLive();
      unawaited(pullBills());
    }
    await refresh();
  }

  Future<void> _loadCache() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_cacheKey);
      if (raw != null) _apply(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
  }

  void _apply(Map<String, dynamic> raw) {
    // The venue's mix & match, as the till reads /till/deals.
    final deals = <MixMatchDeal>[];
    final members = <int, Set<int>>{};
    for (final d in raw['deals'] as List? ?? const []) {
      final m = Map<String, dynamic>.from(d as Map);
      final id = (m['id'] as num?)?.toInt();
      if (id == null) continue;
      deals.add(MixMatchDeal(
        id: id,
        name: '${m['name'] ?? ''}',
        triggerQty: (m['trigger_qty'] as num?)?.toInt() ?? 2,
        dealPriceMinor: (m['deal_price_minor'] as num?)?.toInt() ?? 0,
        active: m['active'] == null || m['active'] == true || m['active'] == 1,
      ));
      members[id] = {for (final p in m['plu_ids'] as List? ?? const []) (p as num).toInt()};
    }
    Bill.deals = MixMatchEngine(deals, members);
    final menu = menuFrom(
      products: raw['products'] as List? ?? const [],
      modifiers: raw['modifiers'] as Map<String, dynamic>?,
      screens: raw['screens'] as List?,
    );
    VenueMenu.current = menu.groups;
    state = state.copyWith(
      staff: [for (final s in raw['staff'] as List? ?? const []) Clerk.fromJson(Map<String, dynamic>.from(s as Map))],
      categories: menu.categories,
      products: menu.products,
      tables: tablesFrom(raw['floor'] as List? ?? const []),
      config: TapConfig.fromJson({...Map<String, dynamic>.from(raw['config'] as Map? ?? const {}), 'screens': raw['screens']}),
    );
  }

  // ---- Clerks --------------------------------------------------------------------

  /// A venue's real data, as [refresh] gathers it, signed on as [clerk] with
  /// no timers or network: for checking screens against a real venue
  /// (The Vesopa Kitchen) in tests and screenshots.
  @visibleForTesting
  void debugLoad(Map<String, dynamic> raw, {required Venue venue, required Clerk clerk}) {
    ref.read(apiProvider).office = venue.office;
    state = TapState(phase: Phase.ready, venue: venue, clerk: clerk, lastClerk: clerk);
    _apply(raw);
  }

  void signOn(Clerk clerk) {
    state = state.copyWith(phase: Phase.ready, clerk: clerk, lastClerk: clerk);
    _startTimers();
    // The clerk's own sale follows them (owner, 2026-11-07: "my same clerk
    // opening the till should show the same data always"): an unpaid sale of
    // theirs open on another till or device is offered here at once.
    final theirs = clerkSaleElsewhere(clerk);
    ref.read(clerkSaleOfferProvider.notifier).offer(theirs?.id);
  }

  /// [clerk]'s newest unpaid sale (not a table: a table is on the plan for
  /// everyone) that is open on another till or device, if any.
  Bill? clerkSaleElsewhere(Clerk clerk) {
    final mine = [
      for (final b in state.bills.values)
        if (b.heldBy != null &&
            b.tableId == null &&
            b.lines.isNotEmpty &&
            b.paidMinor == 0 &&
            (b.staffId == clerk.id || (b.staffId == null && b.clerk == clerk.name)))
          b,
    ];
    if (mine.isEmpty) return null;
    mine.sort((a, b) => (b.openedAt ?? DateTime(0)).compareTo(a.openedAt ?? DateTime(0)));
    return mine.first;
  }

  void lock() {
    _stopTimers();
    state = state.copyWith(phase: Phase.locked, clearClerk: true);
  }

  /// Whoever this PIN belongs to, if they may approve [permission] (the
  /// till's rule: they hold the key, or they are a manager).
  Clerk? managerByPin(String pin, [TillPermission permission = TillPermission.isManager]) {
    for (final c in state.staff) {
      if (c.pin == pin && pin.isNotEmpty && c.canApprove(permission)) return c;
    }
    return null;
  }

  /// Why this device cannot change venue just now, or null when it can.
  Future<String?> cannotMove() async {
    final left = await sendWaiting();
    // Nothing in a test venue is real: a sale it cannot send keeps nobody there.
    if (state.venue?.test ?? false) return null;
    if (left > 0) {
      // Never leave sales behind that the back office has not had yet.
      return tr('{0} sales are still waiting to send. Switch once they have.', [left]);
    }
    // Beside tills, an open bill is in the back office for the others to
    // finish. On its own, this device is the only place it is.
    if (!_connected && state.bills.values.any((b) => b.heldBy == null && b.lines.isNotEmpty)) {
      return tr('There is an unpaid bill on this device. Finish it first.');
    }
    return null;
  }

  /// Moved to another venue, or to a test venue, by a manager (Settings,
  /// Switch venue): [answer] is the back office's, with the new token. Nothing
  /// of the old venue stays: its bills, menu, staff, live connection and the
  /// key to its local link all go before the new one's are read.
  Future<void> moved(Map<String, dynamic> answer) async {
    final token = answer['terminalToken'] as String?;
    final user = Map<String, dynamic>.from(answer['user'] as Map? ?? const {});
    final office = '${user['officeEmail'] ?? ''}';
    if (token == null || office.isEmpty) throw TapApiError(0, tr('Vesopa did not sign this phone in.'));
    final api = ref.read(apiProvider);
    final venue = Venue(name: '${user['officeName'] ?? tr('Your venue')}', office: office, mode: state.venue?.mode ?? VenueMode.connected);
    await _leaveVenue(api); // with the old token, while it is still set
    try {
      // The old venue's name goes first: cut short between the two, this device
      // must never start with one venue's sign-in under the other's name.
      await _store.delete(key: _venueKey);
      await _store.write(key: _tokenKey, value: token);
      await _store.write(key: _venueKey, value: jsonEncode(venue.toJson()));
    } catch (_) {}
    final bills = await _enterVenue(office);
    api
      ..token = token
      ..office = office;
    state = TapState(phase: Phase.locked, venue: venue, bills: bills);
    startTerminalSettingsPush(apiBase: api.base);
    await refresh();
  }

  /// One more try at what waits to be sent, before this device leaves its
  /// venue: after that only a sign-in there can send it (outbox.dart). Answers
  /// how many are left.
  Future<int> sendWaiting() async {
    if (state.demo) return 0;
    try {
      await _flushOutbox().timeout(const Duration(seconds: 8));
    } catch (_) {} // still trying, or it failed: they are kept either way
    return _outbox.pending();
  }

  /// Nothing of the venue this device leaves goes on: its live connection, its
  /// notifications, the key to its local link, its menu and what was read of
  /// its bills. What the device keeps for it is put away by [_enterVenue] and
  /// [forgetPhone].
  Future<void> _leaveVenue(TapApi api) async {
    _visit++;
    _stopTimers();
    _menuSoon?.cancel();
    await GoPush.signedOut(api);
    await LanService.instance.leaveVenue();
    await leaveTerminalSettings();
    GoDisplayHub.instance.leaveVenue();
    StripeMachines.usable.value = null;
    StripeMachines.environment = null;
    TapApi.teyaSdkRefund = null;
    try {
      await (await SharedPreferences.getInstance()).remove(_cacheKey);
    } catch (_) {}
    _cursor = 0;
    _readyTickets.clear();
    _partPaid.clear();
    _unheard.clear();
    ref.invalidate(qrBillPaymentsProvider);
    ref.invalidate(clerkSaleOfferProvider);
  }

  /// What this device keeps for [office] comes out: its choices, its day, what
  /// it still has to send and the bills it held, which are the answer.
  Future<Map<String, Bill>> _enterVenue(String office) async {
    await VenueKeep.enter(office);
    if (!ref.mounted) return const {};
    _readKeptAgain();
    await _outbox.adopt(office);
    if (!ref.mounted) return const {};
    await ref.read(journalProvider.notifier).toVenue(office);
    final own = await OwnBills.load(office);
    if (!ref.mounted) return const {};
    _own = own;
    _unchecked
      ..clear()
      ..addAll(own.bills.keys);
    _claimedAt
      ..clear()
      ..addAll({for (final e in own.marks.entries) e.key: ?e.value.claimedAt});
    // The sale that was being rung up goes back on the sale screen: a device
    // with no page of open bills has no other way to it.
    final sales = [for (final b in own.bills.values) if (b.tableId == null && SaleRecord.customerName(b.name).isEmpty) b]
      ..sort((a, b) => (b.openedAt ?? DateTime(0)).compareTo(a.openedAt ?? DateTime(0)));
    final sale = ref.read(currentSaleProvider.notifier);
    sales.isEmpty ? sale.finished() : sale.show(sales.first.id);
    return Map.of(own.bills);
  }

  /// Whoever has read what [VenueKeep] changed reads it again.
  void _readKeptAgain() {
    ref.invalidate(liteSettingsProvider);
    ref.read(liteSettingsProvider); // at once: Card may be pressed before a screen watches it
    ref.invalidate(kitchenSessionProvider);
    ref.invalidate(ticketBoardProvider);
    ref.invalidate(dineInInboxProvider);
  }

  /// Signed out of the venue. Its sales go first, while this sign-in can still
  /// send them; what cannot go, its day and its open bills stay on the device
  /// for when it signs in there again.
  Future<void> forgetPhone() async {
    _stopTimers();
    // Kept for the welcome screen's "Sign in again" (recent_venues.dart).
    final venue = state.venue;
    if (!state.demo && venue != null) await RecentVenues.remember(venue.name, state.config.markUrl);
    final api = ref.read(apiProvider);
    if (!state.demo) {
      if (api.token != null) await sendWaiting();
      await _leaveVenue(api);
      // Give the licence back, while the token still works. Best effort:
      // offline, the seat frees itself after 30 days (till_seats.js).
      if (api.token != null) {
        try {
          await api.releaseOwnSeat();
        } catch (_) {}
      }
      await VenueKeep.enter('');
      _readKeptAgain();
    }
    try {
      await _store.delete(key: _venueKey); // first, as in [moved]
      await _store.delete(key: _tokenKey);
    } catch (_) {}
    api
      ..token = null
      ..office = null;
    state = const TapState(phase: Phase.welcome);
  }

  // ---- Live with the tills ---------------------------------------------------------

  bool get _connected => !state.demo && state.venue?.mode == VenueMode.connected;

  void _startTimers() {
    _stopTimers();
    if (state.demo) return;
    if (_connected) unawaited(pullBills());
    _connectLive();
    if (_connected) unawaited(_joinLan());
    // The safety net under the live connection: slow while the socket is up,
    // every few seconds when it is not.
    _billTimer = Timer.periodic(const Duration(seconds: 5), (t) {
      if (_connected && (_live == null || t.tick % 6 == 0)) unawaited(pullBills());
    });
    _kitchenTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_checkKitchen());
      unawaited(_flushOutbox());
    });
  }

  void _stopTimers() {
    _billTimer?.cancel();
    _kitchenTimer?.cancel();
    _billTimer = null;
    _kitchenTimer = null;
    _liveRetry?.cancel();
    _liveRetry = null;
    _liveSub?.cancel();
    _liveSub = null;
    _live?.sink.close();
    _live = null;
  }

  // ---- The live connection ---------------------------------------------------------
  //
  // A tablet that slept or changed Wi-Fi is left holding a socket that says
  // nothing and never closes, and showed old things until it was restarted
  // (owner, 2026-12-23: "why websockets in live not updating"). So the socket is
  // pinged, and made again when the app comes back to the front.
  //
  // The back office's /ws (vesopa_server/src/server.js): subscribed to this
  // venue, it nudges the moment a till changes a bill (open-bills.updated), a
  // kitchen ticket moves, or the menu, screens, staff or floor change. A nudge
  // carries no data: what it names is read over HTTP, with this phone's token,
  // as before. So a dropped socket costs only speed; the timers still run.

  WebSocketChannel? _live;
  StreamSubscription<dynamic>? _liveSub;
  Timer? _liveRetry;
  Timer? _menuSoon;
  int _liveFailures = 0;

  /// Whether the live connection is up (for the status in the app bar).
  bool get live => _live != null;

  AppLifecycleListener? _life;
  DateTime? _awaySince;
  DateTime? _liveLostAt;

  void _backInFront() {
    final since = _awaySince;
    _awaySince = null;
    if (since == null || _billTimer == null || DateTime.now().difference(since).inSeconds < 20) return;
    _liveLostAt ??= since;
    _dropLive();
    _connectLive();
    if (_connected) unawaited(pullBills());
  }

  void _dropLive() {
    _liveRetry?.cancel();
    _liveRetry = null;
    unawaited(_liveSub?.cancel());
    _liveSub = null;
    _live?.sink.close();
    _live = null;
  }

  /// Live again: whatever was said meanwhile was missed.
  void _liveAgain() {
    _liveFailures = 0;
    final lost = _liveLostAt;
    _liveLostAt = null;
    if (lost == null) return;
    playMoved('screens');
    if (DateTime.now().difference(lost).inMinutes >= 2) unawaited(refresh());
  }

  static const _menuNudges = {'catalogue.updated', 'staff.updated', 'screens', 'floor.updated', 'till-settings', 'dojo-settings'};

  void _connectLive() {
    final office = state.venue?.office;
    if (state.demo || office == null || office.isEmpty || _live != null) return;
    final base = Uri.parse(ref.read(apiProvider).base);
    final uri = base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', path: '/ws');
    try {
      _life ??= AppLifecycleListener(onHide: () => _awaySince ??= DateTime.now(), onResume: _backInFront);
      final ch = kIsWeb ? WebSocketChannel.connect(uri) : IOWebSocketChannel.connect(uri, pingInterval: const Duration(seconds: 20), connectTimeout: const Duration(seconds: 10));
      _live = ch;
      ch.sink.add(jsonEncode({'type': 'subscribe', 'office': office}));
      _liveSub = ch.stream.listen(_onLive, onDone: () { if (_live == ch) _liveLost(); }, onError: (Object _) { if (_live == ch) _liveLost(); }, cancelOnError: true);
      ch.ready.then((_) { if (_live == ch) _liveAgain(); }, onError: (Object _) { if (_live == ch) _liveLost(); });
    } catch (_) {
      _liveLost();
    }
  }

  /// Messages heard on the live connection, and when the last came (the
  /// Network and hardware page).
  int liveHeard = 0;
  DateTime? liveHeardAt;

  /// Told of the card terminal's messages (go-terminal.*) while this device
  /// is a card terminal: it says hello at once instead of at the next beat.
  void Function(Map<String, dynamic> msg)? terminalNudge;

  void _onLive(dynamic raw) {
    liveHeard++;
    liveHeardAt = DateTime.now();
    Map<String, dynamic> msg;
    try {
      msg = Map<String, dynamic>.from(jsonDecode(raw is String ? raw : utf8.decode(raw as List<int>)) as Map);
    } catch (_) {
      return;
    }
    final type = '${msg['type'] ?? ''}';
    if (type == 'go-terminal.pairing' || type == 'go-terminal.request' || type == 'go-terminal.links') {
      // The card terminal page (lib/modes/terminal_mode_page.dart): a till
      // pairing with it, or sending it an amount. It checks the device id.
      terminalNudge?.call(msg);
      return;
    }
    if (type == 'go.remote') {
      // A key pressed on this screen from Vesopa Go on a phone or tablet.
      // The same key may come over the venue's own network first (go_remote.dart).
      if ('${msg['device_id'] ?? ''}' == deviceId) GoRemote.receive(msg, via: 'live');
      return;
    }
    if (type == 'qrpay.updated') {
      // A printed bill's QR code paid: found and put on its bill.
      final id = '${msg['id'] ?? ''}';
      if (msg['status'] == 'paid' && id.startsWith('bill-')) unawaited(_qrBillPaid(id));
    } else if (type == 'open-bills.updated') {
      unawaited(pullBills());
    } else if (type == 'teya-pair' || type == 'teya-unpair') {
      // The back office's Pair / Unpair for this device (Card Payments, Teya).
      final mine = state.config.teya.deviceId;
      if (mine != null && '${msg['device_id'] ?? ''}' == mine) {
        unawaited(type == 'teya-pair' ? teyaPair() : teyaUnpair());
      }
    } else if (type == 'teya-settings') {
      unawaited(refresh());
    } else if (type == 'play:changed') {
      playMoved('${msg['what'] ?? ''}');
    } else if (type.startsWith('kitchen')) {
      playMoved('orders');
      unawaited(_checkKitchen());
    } else if (_menuNudges.contains(type)) {
      // A back-office edit sends several at once: one refresh for all of them.
      _menuSoon?.cancel();
      _menuSoon = Timer(const Duration(seconds: 2), () => unawaited(refresh()));
    }
  }

  Future<void> _qrBillPaid(String id) async {
    try {
      final p = await ref.read(apiProvider).qrStatus(id);
      final bill = '${p['bill_ref'] ?? ''}';
      if (p['status'] != 'paid' || bill.isEmpty) return;
      ref.read(qrBillPaymentsProvider.notifier).add(QrBillPayment(
            id: id,
            billRef: bill,
            intentId: '${p['intent_id'] ?? id}',
            amountMinor: (p['amount_minor'] as num?)?.toInt() ?? 0,
          ));
      state = state.copyWith(message: tr('A bill was paid by QR: {0}. Open it to close it.', [money((p['amount_minor'] as num?)?.toInt() ?? 0)]));
    } catch (_) {}
  }

  void _liveLost() {
    _liveSub?.cancel();
    _liveSub = null;
    _live = null;
    if (_billTimer == null) return; // signed off: no reconnecting
    _liveLostAt ??= DateTime.now();
    _liveFailures++;
    final wait = Duration(seconds: (2 << _liveFailures.clamp(0, 5)).clamp(4, 60));
    _liveRetry?.cancel();
    _liveRetry = Timer(wait, _connectLive);
  }

  /// The venue's shared bills: every other terminal's, mirrored here as held by it.
  Future<void> pullBills() async {
    if (!_connected) return;
    final visit = _visit;
    final whole = _cursor == 0; // as Go starts: every bill on the plan
    try {
      final feed = await ref.read(apiProvider).openBills(since: _cursor);
      final sold = whole ? {...await _outbox.sales(), ...await _paidAlready(feed)} : const <String>{};
      if (visit != _visit) return;
      final bills = Map.of(state.bills);
      for (final b in feed['bills'] as List? ?? const []) {
        final row = Map<String, dynamic>.from(b as Map);
        if (row['terminal'] == terminalName) {
          _ownRow(row, bills, sold: sold, whole: whole);
          continue;
        }
        // After a restart the plan knows better than this device whose it is.
        if (!_unchecked.contains(row['id']) && _staleForUs(row)) continue;
        _mirror(row, bills);
      }
      for (final g in feed['removed'] as List? ?? const []) {
        final id = (g as Map)['id'] as String?;
        if (id != null && bills[id]?.heldBy != null) bills.remove(id);
      }
      final again = {if (whole) ..._checkKept(feed, bills), ..._unheard};
      _unheard.clear();
      _cursor = (feed['rev'] as num?)?.toInt() ?? _cursor;
      state = state.copyWith(bills: bills, sharing: true);
      again.forEach(_shareAgain);
      [for (final e in _own.closed.entries) if (!e.value) e.key].forEach(_retire);
    } on TapApiError {
      // the next pull has it
    }
  }

  /// Of the bills on the plan as ours that this device knows nothing of, those
  /// that were paid: an older version told the plan only once, and with no
  /// connection just then the bill stayed on it.
  Future<Set<String>> _paidAlready(Map<String, dynamic> feed) async {
    final ids = [
      for (final b in (feed['bills'] as List? ?? const []).whereType<Map<dynamic, dynamic>>())
        if (b['terminal'] == terminalName && !state.bills.containsKey(b['id']) && !_own.closed.containsKey(b['id'])) '${b['id']}',
    ];
    final paid = await Future.wait([
      for (final id in ids)
        ref.read(apiProvider).receipt(id).then((r) => r['order'] != null, onError: (Object e) {
          // No answer, or not now: the plan is read again. No such receipt: it is open.
          if (e is TapApiError && e.status != 404 && e.status != 500) throw e;
          return false;
        }),
    ]);
    return {for (final (i, id) in ids.indexed) if (paid[i]) id};
  }

  /// A bill on the venue's plan under this device's own name. What is open here
  /// is as new as it gets, but as Go starts ([whole]) the plan may have one
  /// this device has not: it is ours again, unless it was paid or closed here
  /// and the plan never heard.
  void _ownRow(Map<String, dynamic> row, Map<String, Bill> bills, {required Set<String> sold, required bool whole}) {
    final id = '${row['id']}';
    final rev = (row['rev'] as num?)?.toInt();
    final here = bills[id];
    if (here == null) {
      if (_own.closed.containsKey(id) || sold.contains(id) || (whole && ref.read(journalProvider).sales.any((s) => s.id == id))) {
        _retire(id);
      } else if (whole) {
        final ours = _billFromFeed(row, ours: true);
        if (ours == null) return;
        bills[id] = ours;
        _own.marks[id] = BillMark(rev: rev, unsent: false);
      }
      return;
    }
    // Kept from before the restart. Normally the newer of the two; if keeping
    // it failed, the plan's lines are, and what was paid is only known here.
    final mark = _own.marks[id];
    if (!_unchecked.contains(id) || mark == null || mark.unsent || rev == null || rev <= (mark.rev ?? 0)) return;
    final newer = _billFromFeed(row, ours: true);
    if (newer == null) return;
    final had = {for (final l in here.lines) l.id: l};
    bills[id] = here.copyWith(
      covers: newer.covers,
      lines: [for (final l in newer.lines) had[l.id]?.copyWith(quantity: l.quantity, sent: l.sent) ?? l],
    );
    mark.rev = rev;
  }

  /// The bills kept from before the restart against the whole plan: one paid or
  /// closed elsewhere since goes, and one the plan has an older copy of, or has
  /// never had, is named in the answer.
  List<String> _checkKept(Map<String, dynamic> feed, Map<String, Bill> bills) {
    final there = {for (final b in feed['bills'] as List? ?? const []) '${(b as Map)['id']}'};
    final removed = {for (final g in feed['removed'] as List? ?? const []) '${(g as Map)['id']}'};
    final again = <String>[];
    for (final id in _unchecked) {
      final bill = bills[id];
      if (bill == null || bill.heldBy != null) continue; // paid here meanwhile, or another till has it
      final mark = _own.marks[id];
      if (!there.contains(id) && (removed.contains(id) || mark?.rev != null)) {
        bills.remove(id);
        if (bill.paidMinor > 0) {
          final said = tr('{0} was closed on another device. {1} had been paid on it here.', [bill.name, money(bill.paidMinor)]);
          state = state.copyWith(alerts: [said, ...state.alerts]); // stays up until somebody presses OK
        }
      } else if (mark?.unsent ?? true) {
        again.add(id);
      }
    }
    _unchecked.clear();
    return again;
  }

  /// Bills of ours whose last change did not reach the back office. It goes
  /// again once the plan has been read: until then a till taking one over would
  /// get it without what was added here, and another may have it already.
  final _unheard = <String>{};

  void _shareAgain(String id) {
    final bill = state.bills[id];
    if (bill != null) _put(bill);
  }

  /// A bill another terminal has, as it is there. One this device had goes to
  /// it; money taken here that its copy does not have is said, or the customer
  /// would be asked for it again.
  void _mirror(Map<String, dynamic> row, Map<String, Bill> bills) {
    final theirs = _billFromFeed(row);
    if (theirs == null) return;
    final here = bills[theirs.id];
    bills[theirs.id] = theirs;
    if (here == null || here.heldBy != null || here.tenders.isEmpty) return;
    // The payments go with the bill, but not that one of them may have gone back.
    final asked = here.tenders.where((t) => t.back != null).fold(0, (s, t) => s + t.totalMinor);
    if (asked > 0) {
      final said = tr('{0} is on {1} now. {2} of it was to go back, and we do not know yet if it did: check it before more is taken there.', [here.name, theirs.heldBy, money(asked)]);
      state = state.copyWith(alerts: [said, ...state.alerts]);
    }
    final there = {for (final x in (row['payload'] as Map)['payments'] as List? ?? const []) '${(x as Map)['id']}'};
    final missing = here.tenders.where((t) => !there.contains(t.id)).fold(0, (s, t) => s + t.amountMinor);
    if (missing > 0) _sayPaidHere(theirs, missing);
  }

  void _sayPaidHere(Bill bill, int minor) {
    final said = tr('{0} is on {1} now. {2} paid on it here is not on its bill there.', [bill.name, bill.heldBy, money(minor)]);
    state = state.copyWith(alerts: [said, ...state.alerts]); // stays up until somebody presses OK
  }

  /// What this device holds, kept on it.
  Future<void> _keepBills() async {
    final office = state.venue?.office;
    if (state.demo || office == null || office != _own.office) return;
    await _own.save([for (final b in state.bills.values) if (b.heldBy == null) b]);
  }

  /// The back office has [bill] as it was sent.
  void _taken(Bill bill, Map<String, dynamic> answer) {
    final rev = (answer['rev'] as num?)?.toInt();
    final mark = _own.marks[bill.id];
    if (rev == null || mark == null) return;
    mark.rev = rev;
    if (identical(state.bills[bill.id], bill)) {
      mark.unsent = false;
      _unheard.remove(bill.id);
    }
    _keepBills();
  }

  final _retiring = <String>{};

  /// Off the venue's plan: paid, closed or moved. One the back office does not
  /// hear of is told again when the plan is next read, also after a restart.
  void _retire(String id, {String reason = 'settled'}) {
    if (!_retiring.add(id)) return;
    final own = _own;
    own.closed[id] = false;
    _keepBills();
    unawaited(ref.read(apiProvider).retireBill(id, reason: reason).then((_) => true, onError: (Object e) => e is TapApiError && e.status >= 400 && e.status < 500 && e.status != 401).then((told) {
      _retiring.remove(id);
      own.closed[id] = told;
      _keepBills();
    }));
  }

  // ---- The venue's local link (vesopa_epos lib/data/lan, the till's own) --------
  //
  // Bills straight from the tills over the venue's network, in the shape the
  // tills publish them ('bills', the open-bills feed's rows), and this device's
  // own bills to them: milliseconds rather than the next poll, and still there
  // when the internet is not. The tills' local addresses come from the back
  // office with the venue key (/api/lan/key), which is also how an iPhone finds
  // them: iOS does not let an app broadcast without Apple's multicast
  // entitlement (applied for).

  bool _lanJoined = false;

  Future<void> _joinLan() async {
    if (lanHeldByDisplay) return;
    final token = ref.read(apiProvider).token;
    if (token == null || token.isEmpty || _deviceId.isEmpty) return;
    try {
      await LanService.instance.configure(
        apiBase: apiBase,
        token: token,
        deviceId: 'go-$_deviceId',
        name: terminalLabel,
        version: 'go',
        role: 'go',
      );
      if (_lanJoined) return;
      _lanJoined = true;
      LanService.instance.subscribe('bills', _onLanBill);
    } catch (_) {
      // The local link is the fast path; the back office is still there.
    }
  }

  void _onLanBill(LanMessage m) {
    final id = m.key;
    if (id == null) return;
    final d = m.data;
    final bills = Map.of(state.bills);
    if (d == null) {
      if (bills[id]?.heldBy != null) bills.remove(id);
    } else if (d is Map) {
      final row = {...Map<String, dynamic>.from(d), 'id': id};
      if (row['terminal'] == terminalName) return;
      if (_staleForUs(row)) return;
      _mirror(row, bills);
    }
    state = state.copyWith(bills: bills, sharing: true);
  }

  /// When this device took each bill over.
  final Map<String, DateTime> _claimedAt = {};

  /// A copy of a bill this device has taken over, from the till that had it
  /// before: older than the takeover, so it must not replace what has been
  /// added here since (owner, 2026-11-07: "taking over an order ... adding
  /// items to that specific order is not working"). A later takeover by
  /// somebody else (claimed_at after ours) does replace it.
  bool _staleForUs(Map<String, dynamic> row) {
    final id = '${row['id'] ?? ''}';
    final ours = _claimedAt[id];
    final local = state.bills[id];
    if (ours == null || local == null || local.heldBy != null) return false;
    final theirs = DateTime.tryParse('${row['claimed_at'] ?? ''}');
    return theirs == null || !theirs.isAfter(ours.add(const Duration(seconds: 2)));
  }

  /// Bills of another till with something paid on them already. What was paid
  /// does not come across, so finished here they would be charged in full.
  final Set<String> _partPaid = {};

  /// One a Go device wrote ([openBillPayload]) has the choices on its lines and
  /// what was taken off it. [ours]: this device's own, with what was paid on it.
  Bill? _billFromFeed(Map<String, dynamic> row, {bool ours = false}) {
    final p = row['payload'];
    if (p is! Map) return null;
    final payload = Map<String, dynamic>.from(p);
    final go = payload.containsKey('service_percent');
    final paid = [for (final x in payload['payments'] as List? ?? const []) ((x as Map)['amount_minor'] as num?) ?? 0].fold<num>(0, (a, b) => a + b);
    paid > 0 ? _partPaid.add('${row['id']}') : _partPaid.remove('${row['id']}');
    final number = (row['table_number'] as num?)?.toInt();
    final table = number == null ? null : state.tables.where((t) => t.number == number).firstOrNull;
    final lines = <BillLine>[];
    final choices = <String, List<Choice>>{};
    if (go) {
      for (final m in (payload['lines'] as List? ?? const []).whereType<Map<dynamic, dynamic>>()) {
        if (m['is_modifier'] == true) (choices['${m['parent_line_id']}'] ??= []).add(Choice('${m['name']}', (m['unit_price_minor'] as num?)?.toInt() ?? 0, (m['plu_id'] as num?)?.toInt()));
      }
    }
    for (final l in payload['lines'] as List? ?? const []) {
      final m = Map<String, dynamic>.from(l as Map);
      if (m['is_modifier'] == true) continue;
      final plu = (m['plu_id'] as num?)?.toInt();
      final price = (m['unit_price_minor'] as num?)?.toInt();
      final known = plu == null ? null : state.products.where((x) => x.plu == plu).firstOrNull;
      lines.add(BillLine(
        id: '${m['id']}',
        // At the price it was sold at there, whatever the menu here says.
        product: known?.at(price ?? known.priceMinor) ?? Product(id: 'plu$plu', plu: plu, name: '${m['name']}', priceMinor: price ?? 0, category: ''),
        quantity: (m['quantity'] as num?)?.toInt() ?? 1,
        choices: choices['${m['id']}'] ?? const [],
        seat: go ? (m['seat'] as num?)?.toInt() ?? 0 : 0,
        note: '${m['notes'] ?? m['note'] ?? ''}',
        sent: m['kitchen_printed_at'] != null,
        addedBy: '${m['added_by'] ?? ''}',
      ));
    }
    final bill = Bill(
      id: '${row['id']}',
      name: table?.name ?? (payload['name'] as String? ?? (number == null ? 'Tab' : 'Table $number')),
      tableId: table?.id,
      tableNumber: number,
      roomId: (row['room_id'] as num?)?.toInt(),
      covers: (row['covers'] as num?)?.toInt() ?? 0,
      lines: lines,
      tenders: [
        if (ours)
          for (final t in (payload['payments'] as List? ?? const []).whereType<Map<dynamic, dynamic>>())
            Tender(
              id: '${t['id']}',
              amountMinor: (t['amount_minor'] as num?)?.toInt() ?? 0,
              tipMinor: (t['gratuity_minor'] as num?)?.toInt() ?? 0,
              kind: '${t['kind'] ?? (t['method'] == 'card' ? 'machine' : t['method'])}',
              at: DateTime.tryParse('${t['taken_at']}')?.toLocal() ?? DateTime.now(),
              reference: t['reference'] as String?,
            ),
      ],
      heldBy: ours ? null : labelOf('${row['terminal'] ?? 'another till'}', label: row['terminal_label'] as String?),
      clerk: '${row['clerk_name'] ?? ''}',
      staffId: (row['staff_id'] as num?)?.toInt(),
      serviceChargePercent: go ? (payload['service_percent'] as num?)?.toDouble() ?? 0 : 0,
    );
    final total = (payload['total_minor'] as num?)?.toInt();
    if (!go || total == null) return bill;
    // A discount, a voucher or a member's price is on the plan only as a total.
    final off = bill.subtotalMinor - bill.discountMinor - (total / (1 + bill.serviceChargePercent / 100)).round();
    return off > 0 ? bill.copyWith(discountFixedMinor: off) : bill;
  }

  /// Take over a bill another terminal is holding.
  Future<bool> claim(String billId) async {
    final bill = state.bills[billId];
    if (bill == null || bill.heldBy == null) return true;
    if (state.demo) {
      _put(bill.copyWith(clearHeldBy: true));
      return true;
    }
    if (_partPaid.contains(billId)) {
      state = state.copyWith(message: tr('Part of this bill is paid on {0}. Take the rest there.', [bill.heldBy!]));
      return false;
    }
    try {
      final visit = _visit;
      final there = await ref.read(apiProvider).claimBill(billId, terminalName);
      if (visit != _visit) return false;
      _claimedAt[billId] = DateTime.now().toUtc();
      _own.marks[billId] = BillMark(claimedAt: _claimedAt[billId]);
      // As it stands there now: the copy here may be from before its last item.
      _put((_billFromFeed({'id': billId, ...there}, ours: true) ?? bill).copyWith(clearHeldBy: true));
      return true;
    } on TapApiError catch (e) {
      state = state.copyWith(message: e.message);
      return false;
    }
  }

  /// Tickets this phone sent that every station has finished: "food ready".
  Future<void> _checkKitchen() async {
    final mine = {for (final b in state.bills.values) for (final t in b.tickets) t: b.name};
    if (mine.isEmpty) return;
    try {
      final board = await ref.read(apiProvider).kitchenBoard();
      final alerts = <String>[];
      for (final t in board['tickets'] as List? ?? const []) {
        final ticket = Map<String, dynamic>.from(t as Map);
        final id = '${ticket['id']}';
        if (!mine.containsKey(id) || _readyTickets.contains(id)) continue;
        final stations = ticket['stations'] as List? ?? const [];
        if (stations.isNotEmpty && stations.every((s) => (s as Map)['status'] == 'done')) {
          _readyTickets.add(id);
          alerts.add('${mine[id]}: food ready to take out');
        }
      }
      if (alerts.isNotEmpty) state = state.copyWith(alerts: [...alerts, ...state.alerts].take(10).toList());
    } on TapApiError {
      // the next check will see it
    }
  }

  void clearAlerts() => state = state.copyWith(alerts: const []);

  Future<void> _flushOutbox() async {
    if (state.demo) return;
    await _outbox.flush();
    final left = await _outbox.pending();
    if (ref.mounted) state = state.copyWith(pendingSync: left);
  }

  // ---- Bills -------------------------------------------------------------------------

  Bill openTable(TableInfo table, {int covers = 0, bool another = false, String who = ''}) {
    final had = state.billForTable(table.id);
    if (had != null && !another) return had;
    final bill = Bill(
      id: _uuid.v4(),
      // A second order at a table is named for whose it is: "Table 3 · Carys".
      name: another && who.trim().isNotEmpty ? '${table.name} · ${who.trim()}' : table.name,
      tableId: table.id,
      tableNumber: table.number,
      roomId: table.roomId,
      covers: covers,
      clerk: state.clerk?.name ?? '',
      staffId: state.clerk?.id,
      openedAt: DateTime.now(),
    );
    _put(bill);
    return bill;
  }

  /// The sale on the screen goes to [table], as the till does when a table is
  /// picked mid-sale (owner, 2026-11-03: the items "vanished" and had to be
  /// rung up again). An empty table takes the sale itself, same id, so the
  /// tills see one bill change rather than one close and another open; a
  /// table already open gets the sale's lines added and the sale goes.
  /// Answers the table's bill, or null when there was nothing to move.
  Bill? moveSaleToTable(String saleId, TableInfo table, {int covers = 0}) {
    final sale = state.bills[saleId];
    if (sale == null || sale.tableId != null || sale.lines.isEmpty || sale.paidMinor > 0) return null;
    final had = state.billForTable(table.id);
    if (had == null) {
      final bill = Bill(
        id: sale.id,
        name: table.name,
        tableId: table.id,
        tableNumber: table.number,
        roomId: table.roomId,
        covers: covers,
        lines: sale.lines,
        voids: sale.voids,
        tickets: sale.tickets,
        clerk: sale.clerk,
        staffId: sale.staffId,
        serviceChargePercent: sale.serviceChargePercent,
        openedAt: sale.openedAt,
        member: sale.member,
        voucherCode: sale.voucherCode,
        voucherMinor: sale.voucherMinor,
        discountPercent: sale.discountPercent,
        discountFixedMinor: sale.discountFixedMinor,
        discountReason: sale.discountReason,
      );
      _put(bill);
      return bill;
    }
    final merged = had.copyWith(
      lines: [...had.lines, ...sale.lines],
      voids: [...had.voids, ...sale.voids],
      tickets: [...had.tickets, ...sale.tickets],
      member: had.member ?? sale.member,
    );
    _put(merged);
    state = state.copyWith(bills: Map.of(state.bills)..remove(saleId));
    if (_connected) _retire(saleId, reason: 'moved');
    return merged;
  }

  Bill openTab(String name) {
    final bill = Bill(id: _uuid.v4(), name: name, clerk: state.clerk?.name ?? '', staffId: state.clerk?.id, openedAt: DateTime.now());
    _put(bill, share: false);
    return bill;
  }

  /// Puts [product] on the bill and answers the id of the line it went on.
  String addLine(String billId, Product product, {List<Choice> choices = const [], String note = '', int seat = 0, bool hold = false}) {
    final bill = state.bills[billId]!;
    // The till's "consolidate lines" (or Go's own override): the same item,
    // with the same choices and note, not yet sent, goes up by one.
    if (state.config.stacks) {
      final i = bill.lines.lastIndexWhere((l) => l.sameAs(product, choices: choices, note: note, seat: seat, held: hold));
      if (i >= 0) {
        final lines = [...bill.lines];
        lines[i] = lines[i].copyWith(quantity: lines[i].quantity + 1);
        _put(bill.copyWith(lines: lines));
        return lines[i].id;
      }
    }
    final id = _uuid.v4();
    _put(bill.copyWith(lines: [
      ...bill.lines,
      BillLine(
        id: id,
        product: product,
        choices: choices,
        note: note,
        seat: seat,
        held: hold,
        addedBy: state.clerk?.name ?? '',
        addedAt: DateTime.now(),
      ),
    ]));
    return id;
  }

  /// A note on an unsent line (No ice, Well done...), for the kitchen ticket.
  void setNote(String billId, String lineId, String note) {
    final bill = state.bills[billId]!;
    _put(bill.copyWith(lines: [for (final l in bill.lines) l.id == lineId && !l.sent ? l.copyWith(note: note.trim()) : l]));
  }

  void changeQuantity(String billId, String lineId, int delta) {
    final bill = state.bills[billId]!;
    if (delta < 0 && lockedOnline(bill)) return;
    final lines = <BillLine>[];
    for (final l in bill.lines) {
      if (l.id != lineId) {
        lines.add(l);
        continue;
      }
      // A sent line goes only through a void with a reason (the till's rule).
      if (l.sent && delta < 0) {
        lines.add(l);
        continue;
      }
      final q = l.quantity + delta;
      if (q > 0) lines.add(l.copyWith(quantity: q));
    }
    _put(bill.copyWith(lines: lines));
  }

  /// How many are at the table (the till's Covers key).
  void setCovers(String billId, int covers) {
    final bill = state.bills[billId];
    if (bill != null) _put(bill.copyWith(covers: covers.clamp(0, 99)));
  }

  /// A modifier key's choice onto a line not yet sent (MIXERS ? on the till).
  void addChoice(String billId, String lineId, Choice choice) {
    final bill = state.bills[billId];
    if (bill == null) return;
    _put(bill.copyWith(lines: [
      for (final l in bill.lines) l.id == lineId && !l.sent ? l.copyWith(choices: [...l.choices, choice]) : l,
    ]));
  }

  /// Take [quantity] of a SENT line off, with a reason and a manager's approval.
  /// A Bangladesh bill part paid by QR Pay: only Vesopa can take from it.
  bool lockedOnline(Bill bill) => state.config.bangladesh && bill.paidOnline;

  /// [logged] is false when the whole bill's own void says it already.
  void voidLine(String billId, String lineId, {required int quantity, required String reason, required Clerk approvedBy, bool logged = true}) {
    final bill = state.bills[billId]!;
    if (lockedOnline(bill)) return;
    final line = bill.lines.firstWhere((l) => l.id == lineId);
    final q = quantity.clamp(1, line.unpaidQuantity);
    final record = VoidRecord(
      name: line.product.name,
      quantity: q,
      amountMinor: line.unitMinor * q,
      reason: reason,
      by: state.clerk?.name ?? '',
      approvedBy: approvedBy.name,
    );
    final lines = [
      for (final l in bill.lines)
        if (l.id != lineId) l else if (l.quantity - q > 0) l.copyWith(quantity: l.quantity - q),
    ];
    _put(bill.copyWith(lines: lines, voids: [...bill.voids, record]));
    final ticket = kitchenTicket(bill, [line.copyWith(quantity: q, note: tr('VOID: {0}', [reason]))],
        id: _uuid.v4(), office: state.venue?.office ?? '', kind: 'void', terminal: terminalName);
    if (state.demo) return;
    unawaited(_file([
      if (ticket != null) ('/till/kitchen/tickets', ticket),
      if (logged)
        ('/till/voids', voidPayload(bill.id,
            id: _uuid.v4(), office: state.venue?.office, terminal: terminalName, by: state.clerk, approvedBy: approvedBy.name,
            reason: reason, items: '${q}x ${line.product.name}', scope: 'item', amountMinor: record.amountMinor)),
    ]));
  }

  /// Send what is new (not held) to the kitchen and bar. Returns how many lines went.
  int send(String billId) => _sendWhere(billId, (l) => !l.sent && !l.held);

  /// Fire the held course: mains away.
  int fire(String billId) => _sendWhere(billId, (l) => !l.sent && l.held);

  int _sendWhere(String billId, bool Function(BillLine) which) {
    final bill = state.bills[billId]!;
    final going = bill.lines.where(which).toList();
    if (going.isEmpty) return 0;
    final ticketId = _uuid.v4();
    final ticket = kitchenTicket(bill, going, id: ticketId, office: state.venue?.office ?? '', terminal: terminalName,
        roomName: bill.tableId == null ? null : state.tables.where((t) => t.id == bill.tableId).firstOrNull?.area);
    final ids = {for (final l in going) l.id};
    _put(bill.copyWith(
      lines: [for (final l in bill.lines) ids.contains(l.id) ? l.copyWith(sent: true, held: false) : l],
      tickets: ticket == null ? bill.tickets : [...bill.tickets, ticketId],
    ));
    if (ticket != null && !state.demo) unawaited(_outbox.add('/till/kitchen/tickets', ticket).then((_) => _flushOutbox()));
    return going.length;
  }

  /// A discount on the whole sale: [percent] off, or [fixedMinor] pence off
  /// (zero both to take it off again).
  void setDiscount(String billId, {double percent = 0, int fixedMinor = 0, String reason = ''}) =>
      _put(state.bills[billId]!.copyWith(discountPercent: percent, discountFixedMinor: fixedMinor, discountReason: reason));

  /// An unpaid bill thrown away before anything was taken or sent: a counter
  /// sale the customer walked away from.
  void discard(String billId) {
    final bill = state.bills[billId];
    if (bill == null || bill.paidMinor > 0 || bill.lines.any((l) => l.sent)) return;
    state = state.copyWith(bills: Map.of(state.bills)..remove(billId));
    if (_connected && bill.heldBy == null) _retire(billId, reason: 'cancelled');
  }

  /// Something for the back office that is not a sale (a refund for the Z),
  /// kept on the phone until the server takes it.
  Future<void> queue(String path, Map<String, Object?> body) async {
    if (state.demo) return;
    await _outbox.add(path, body);
    await _flushOutbox();
  }

  /// Into the outbox together, in this order, before any of them is sent: on a
  /// poor connection sending takes up to 20 seconds, in which the app can be closed.
  Future<void> _file(List<(String, Map<String, Object?>)> posts) async {
    await Future.wait([for (final (path, body) in posts) _outbox.add(path, body)]);
    await _flushOutbox();
  }

  void setServiceCharge(String billId, double percent) =>
      _put(state.bills[billId]!.copyWith(serviceChargePercent: percent));

  /// A Loyalty member on the bill (their discount applies at once), or off it.
  void setMember(String billId, Member? member) =>
      _put(member == null ? state.bills[billId]!.copyWith(clearMember: true) : state.bills[billId]!.copyWith(member: member));

  /// A voucher the back office accepted, for [minor] off.
  void setVoucher(String billId, String code, int minor) =>
      _put(state.bills[billId]!.copyWith(voucherCode: code, voucherMinor: minor));

  /// A payment the server confirmed. A bill paid in full is closed: the sale
  /// goes to the back office (through the outbox) and off the shared plan.
  void addTender(String billId, Tender tender, {Map<String, int> items = const {}}) {
    final bill = state.bills[billId]!;
    final lines = [
      for (final l in bill.lines)
        items.containsKey(l.id) ? l.copyWith(paidQuantity: l.paidQuantity + items[l.id]!) : l,
    ];
    final next = bill.copyWith(lines: lines, tenders: [...bill.tenders, items.isEmpty ? tender : tender.copyWith(items: items)]);
    if (tender.kind != 'cash') {
      state = state.copyWith(recent: [
        RecentPayment(paymentId: tender.id, billId: bill.id, billName: bill.name, amountMinor: tender.amountMinor,
            tipMinor: tender.tipMinor, at: tender.at, clerk: tender.clerk),
        ...state.recent,
      ].take(50).toList());
    }
    if (next.dueMinor <= 0) {
      final bills = Map.of(state.bills)..remove(billId);
      state = state.copyWith(bills: bills, lastClosed: next);
      if (!state.demo) {
        final practice = state.venue?.test ?? false;
        final sale = salePayload(next, office: state.venue?.office ?? '', terminal: terminalName, clerkPin: null, practice: practice);
        // The member's points, credited now the bill is paid (Go filed them on the sale and
        // never credited them; owner 2026-12-08, Vesopa Reader loyalty). One earn per sale:
        // the server refuses a second (409, dropped by the outbox).
        final member = next.member;
        final spent = earningMinor(next, practice: practice);
        final earned = member?.pointsFor(spent) ?? 0;
        // A test card's sale earns nothing and uses nothing up: no money came in.
        final test = isTestSale(next, practice: practice);
        unawaited(_file([
          ('/till/orders', sale),
          if (!test && member != null && earned > 0)
            ('/api/loyalty/points', {
              'office': state.venue?.office, 'customer_id': member.id, 'kind': 'earn', 'points': earned,
              'spend_minor': spent, 'order_id': next.id,
            }),
          // The voucher is used up only now that the bill is paid, as on the till.
          if (!test && next.voucherCode != null)
            ('/api/vouchers/redeem', {'id': next.voucherCode, 'office': state.venue?.office, 'code': next.voucherCode}),
        ]));
        if (_connected) _retire(billId);
      }
    } else {
      _put(next);
      // Another terminal took it over while the customer paid here.
      if (bill.heldBy != null) _sayPaidHere(bill, tender.amountMinor);
    }
  }

  /// A payment on an open bill is asked to go back, or is known not to have
  /// ([back] is null): on this device before anything is sent.
  Future<void> givingBack(String billId, String tenderId, GivingBack? back) async {
    final bill = state.bills[billId];
    if (bill == null) return;
    state = state.copyWith(bills: {
      ...state.bills,
      billId: bill.copyWith(tenders: [for (final t in bill.tenders) t.id == tenderId ? t.goingBack(back) : t]),
    });
    // Trouble writing it down never stops the money.
    await _keepBills().timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  /// [tender] went back for certain: off its bill, and what it paid for of a
  /// split by item is to pay again.
  ///
  /// It is no refund to the reports: takings, drawer and Z have a bill's
  /// payments only once it closes, so this one was never in them. The void log
  /// says who did it, with the amount in words: nothing was taken off a bill.
  Future<void> givenBack(String billId, Tender tender, GivingBack back, {required String how}) async {
    if (!state.demo) {
      // Before it is off the bill, so it is never written nowhere: told again,
      // the log takes the same id once.
      await _outbox.keep('/till/voids', voidPayload(billId,
          id: back.id, office: state.venue?.office, terminal: terminalName, by: state.clerk, approvedBy: back.by,
          reason: tr('Payment given back: {0}', [back.reason]), items: '$how ${money(tender.totalMinor)}', scope: 'item', amountMinor: 0, givenBackMinor: tender.totalMinor))
          .timeout(const Duration(seconds: 2), onTimeout: () {});
      unawaited(_flushOutbox());
    }
    final bill = state.bills[billId];
    if (bill != null && bill.heldBy != null) {
      // Taken over while the money went back: only the bill there can say so.
      final said = tr('{0} is on {1} now. {2} was given back here: check that it is not still paid there.', [bill.name, bill.heldBy, money(tender.totalMinor)]);
      state = state.copyWith(alerts: [said, ...state.alerts]); // stays up until somebody presses OK
      return;
    }
    if (bill == null || !bill.tenders.any((t) => t.id == tender.id)) return;
    final rest = [for (final t in bill.tenders) if (t.id != tender.id) t];
    _put(bill.copyWith(
      tenders: rest,
      // With no payment left nothing is paid, also where an older version did
      // not say which items it was for.
      lines: [
        for (final l in bill.lines)
          l.copyWith(paidQuantity: rest.isEmpty ? 0 : (l.paidQuantity - (tender.items[l.id] ?? 0)).clamp(0, l.quantity)),
      ],
      voids: [
        ...bill.voids,
        VoidRecord(name: how, quantity: 0, amountMinor: tender.totalMinor, reason: back.reason, by: state.clerk?.name ?? '', approvedBy: back.by),
      ],
    ));
    refunded(tender.id, tender.totalMinor);
  }

  /// A refund the server made, recorded against today's payment.
  void refunded(String paymentId, int refundedMinor) {
    state = state.copyWith(recent: [
      for (final r in state.recent)
        r.paymentId == paymentId
            ? RecentPayment(paymentId: r.paymentId, billId: r.billId, billName: r.billName, amountMinor: r.amountMinor,
                tipMinor: r.tipMinor, at: r.at, clerk: r.clerk, refundedMinor: refundedMinor)
            : r,
    ]);
  }

  void _put(Bill bill, {bool share = true}) {
    if (bill.heldBy == null) {
      (_own.marks[bill.id] ??= BillMark()).unsent = true;
      _own.closed.remove(bill.id);
    }
    state = state.copyWith(bills: {...state.bills, bill.id: bill});
    if (share && _connected && bill.heldBy == null && !_unchecked.contains(bill.id)) {
      // On the venue's shared plan at once: the tills see this table now,
      // over the venue's network first and the back office as well.
      final payload = openBillPayload(bill, terminal: terminalName);
      if (_lanJoined) {
        try {
          LanService.instance.publish('bills', {
            ...payload,
            // As the back office's feed says it, for the other Go devices.
            if (terminalLabel != terminalName) 'terminal_label': terminalLabel,
            'changed_at': LanService.instance.now(),
          }, key: bill.id);
        } catch (_) {}
      }
      unawaited(ref.read(apiProvider).saveBill(payload).then((r) => _taken(bill, r), onError: (Object _) => _unheard.add(bill.id)));
    }
  }
}
