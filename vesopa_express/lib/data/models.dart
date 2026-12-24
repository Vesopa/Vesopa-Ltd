/// What the back office tells a kiosk, as Dart.
///
/// Parsed defensively throughout: a field missing or of the wrong type reads as
/// its safe default rather than throwing, because a kiosk that cannot parse its
/// menu is a kiosk with a blank screen in front of a queue.
library;

import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

import 'passcode.dart';
import 'package:vesopa_express/l10n/tr.dart';

int _int(Object? v, [int fallback = 0]) =>
    v is num ? v.toInt() : int.tryParse('$v') ?? fallback;

String? _str(Object? v) {
  if (v == null) return null;
  final s = '$v'.trim();
  return s.isEmpty ? null : s;
}

bool _bool(Object? v) => v == true || v == 1 || v == '1' || v == 'true';

Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};

List<Object?> _list(Object? v) => v is List ? v : const [];

/// A `#RRGGBB` from the venue's settings, or [fallback].
Color parseHex(String? hex, Color fallback) {
  final h = (hex ?? '').replaceFirst('#', '');
  if (h.length != 6) return fallback;
  final n = int.tryParse(h, radix: 16);
  return n == null ? fallback : Color(0xFF000000 | n);
}

/// What the kiosk prints at the top and bottom of a ticket, and whether it
/// prints one at all: the venue's own receipt branding, from the back office,
/// so a customer's paper from the kiosk and from the counter agree.
@immutable
class ReceiptFace {
  const ReceiptFace({
    this.mode = 'ask',
    this.venueName,
    this.address = const [],
    this.phone,
    this.vatNumber,
    this.companyNumber,
    this.footer,
    this.footerNote,
  });

  /// always | ask | never. See schema_till_express.sql.
  final String mode;
  final String? venueName;
  final List<String> address;
  final String? phone;
  final String? vatNumber;
  final String? companyNumber;
  final String? footer;
  final String? footerNote;

  bool get always => mode == 'always';
  bool get ask => mode == 'ask';
  bool get never => mode == 'never';

  factory ReceiptFace.fromJson(Object? raw) {
    final j = _map(raw);
    final mode = _str(j['mode']);
    return ReceiptFace(
      mode: const {'always', 'ask', 'never'}.contains(mode) ? mode! : 'ask',
      venueName: _str(j['venue_name']),
      address: [for (final a in _list(j['address'])) ?_str(a)],
      phone: _str(j['phone']),
      vatNumber: _str(j['vat_number']),
      companyNumber: _str(j['company_number']),
      footer: _str(j['footer']),
      footerNote: _str(j['footer_note']),
    );
  }
}

@immutable
class KioskConfig {
  const KioskConfig({
    required this.enabled,
    required this.kioskId,
    required this.kioskName,
    required this.hasCardMachine,
    required this.venueName,
    required this.accent,
    this.hereColour,
    this.logoUrl,
    this.bannerUrl,
    this.exit,
    this.eatIn = true,
    this.takeAway = true,
    this.payCard = false,
    this.payCounter = false,
    this.demo = false,
    this.sandbox = false,
    this.askName = false,
    this.idleSeconds = 60,
    this.welcomeTitle,
    this.welcomeSubtitle,
    this.welcomeImage,
    this.languages = const ['en'],
    this.receipt = const ReceiptFace(),
    this.memberships = false,
  });

  final bool enabled;
  final String kioskId;
  final String kioskName;
  final bool hasCardMachine;
  final String venueName;
  final String? logoUrl;
  final String? bannerUrl;
  final Color accent;

  /// The colour the open category wears on the rail: the venue's page
  /// highlight bar colour from the back office, so the kiosk and the tills
  /// mark "you are here" alike. Null keeps the kiosk's own lime, which is also
  /// what the Vesopa default ("brand") and "the key's own colour" mean here --
  /// a category on the kiosk has no key colour of its own.
  final Color? hereColour;
  final ExitCheck? exit;
  final bool eatIn;
  final bool takeAway;
  final bool payCard;
  final bool payCounter;
  final bool demo;
  final bool sandbox;
  final bool askName;
  final int idleSeconds;
  final String? welcomeTitle;
  final String? welcomeSubtitle;
  final String? welcomeImage;

  /// The languages to offer, by code, the first the default. The server
  /// decides: Welsh is written but hidden until a Welsh speaker has checked it,
  /// and bringing it back is a server change, not a kiosk release.
  final List<String> languages;
  final ReceiptFace receipt;

  /// Join and renew a membership here. The server says so only for a venue
  /// with the Memberships module on and a kiosk that can take the money.
  final bool memberships;

  /// Whether there is a language to switch to. The button is only drawn then.
  bool get multilingual => languages.length > 1;

  /// Whether this kiosk has any way at all to take an order right now.
  bool get canTakeOrders => enabled && (eatIn || takeAway) && (payCard || payCounter || demo);

  factory KioskConfig.fromJson(Map<String, dynamic> j) {
    final kiosk = _map(j['kiosk']);
    final venue = _map(j['venue']);
    final types = _map(j['order_types']);
    final pay = _map(j['payments']);
    final welcome = _map(j['welcome']);
    return KioskConfig(
      enabled: _bool(j['enabled']),
      kioskId: _str(kiosk['id']) ?? '',
      kioskName: _str(kiosk['name']) ?? tr('Kiosk'),
      hasCardMachine: _bool(kiosk['has_card_machine']),
      venueName: _str(venue['name']) ?? '',
      logoUrl: _str(venue['logo_url']),
      bannerUrl: _str(venue['banner_url']),
      accent: parseHex(_str(venue['accent']), const Color(0xFFA5C715)),
      hereColour: _hereColour(j['highlight']),
      exit: ExitCheck.fromJson(j['exit']),
      eatIn: types.isEmpty ? true : _bool(types['eat_in']),
      takeAway: types.isEmpty ? true : _bool(types['take_away']),
      payCard: _bool(pay['card']),
      payCounter: _bool(pay['counter']),
      demo: _bool(pay['demo']),
      sandbox: _bool(pay['sandbox']),
      askName: _bool(j['ask_name']),
      idleSeconds: _int(j['idle_seconds'], 60).clamp(20, 600),
      welcomeTitle: _str(welcome['title']),
      welcomeSubtitle: _str(welcome['subtitle']),
      welcomeImage: _str(welcome['image_url']),
      languages: _languages(j['languages']),
      receipt: ReceiptFace.fromJson(j['receipt']),
      memberships: _bool(j['memberships']),
    );
  }
}

/// The rail colour from the venue's page highlight, or null for the kiosk's
/// own lime. Only a colour the manager picked counts; "brand", "key", a
/// highlight switched off and a server from before this all keep the lime,
/// because a kiosk with no visible "you are here" is harder to use.
Color? _hereColour(Object? raw) {
  final bar = _str(_map(raw)['bar']);
  if (bar == null || !bar.startsWith('#')) return null;
  const none = Color(0x00000000);
  final colour = parseHex(bar, none);
  return colour == none ? null : colour;
}

/// The languages this kiosk knows, in the server's order. A server from before
/// this was sent offers English only -- which is also what a kiosk should do
/// with an answer it cannot read.
List<String> _languages(Object? raw) {
  final known = [
    for (final l in _list(raw))
      if (const {'en', 'cy'}.contains('$l')) '$l',
  ];
  return known.isEmpty ? const ['en'] : known;
}

@immutable
class AddOnOption {
  const AddOnOption({
    required this.pluId,
    required this.name,
    required this.priceMinor,
    this.allergens = const [],
    this.imageUrl,
  });

  final int pluId;
  final String name;
  final int priceMinor;
  final List<String> allergens;

  /// A picture, when the venue has one for this answer -- sent for a meal's
  /// answers, where the step is a grid of cards rather than a row of chips.
  final String? imageUrl;

  factory AddOnOption.fromJson(Map<String, dynamic> j) => AddOnOption(
    pluId: _int(j['plu_id']),
    name: _str(j['name']) ?? '',
    priceMinor: _int(j['price_minor']),
    allergens: [for (final a in _list(j['allergens'])) '$a'],
    imageUrl: _str(j['image_url']),
  );
}

/// "Make it a meal": one size of the meal a dish offers.
///
/// A product of its own in the catalogue -- "Cheeseburger Meal" at the meal
/// price -- whose questions are the steps the kiosk walks through. The kiosk
/// only ever shows the price; the server charges what the catalogue says.
@immutable
class Meal {
  const Meal({
    required this.pluId,
    required this.name,
    required this.priceMinor,
    this.label,
    this.imageUrl,
    this.allergens = const [],
    this.steps = const [],
  });

  final int pluId;
  final String name;
  final int priceMinor;

  /// "Regular", "Large" -- null when the dish offers one meal.
  final String? label;
  final String? imageUrl;
  final List<String> allergens;
  final List<AddOnGroup> steps;

  factory Meal.fromJson(Map<String, dynamic> j) => Meal(
    pluId: _int(j['plu_id']),
    name: _str(j['name']) ?? '',
    priceMinor: _int(j['price_minor']),
    label: _str(j['label']),
    imageUrl: _str(j['image_url']),
    allergens: [for (final a in _list(j['allergens'])) '$a'],
    steps: [
      for (final g in _list(j['steps'])) AddOnGroup.fromJson(_map(g)),
    ].where((g) => g.options.isNotEmpty).toList(),
  );
}

@immutable
class AddOnGroup {
  const AddOnGroup({
    required this.id,
    required this.name,
    required this.min,
    required this.max,
    required this.options,
  });

  final int id;
  final String name;
  final int min;
  final int max;
  final List<AddOnOption> options;

  bool get single => max == 1;

  factory AddOnGroup.fromJson(Map<String, dynamic> j) {
    final options = [
      for (final o in _list(j['options'])) AddOnOption.fromJson(_map(o)),
    ];
    final max = _int(j['max_select'], 1).clamp(1, options.isEmpty ? 1 : options.length);
    return AddOnGroup(
      id: _int(j['id']),
      name: _str(j['name']) ?? '',
      min: _int(j['min_select']).clamp(0, max),
      max: max,
      options: options,
    );
  }
}

@immutable
class MenuItem {
  const MenuItem({
    required this.id,
    required this.pluId,
    required this.name,
    required this.priceMinor,
    this.description,
    this.imageUrl,
    this.available = true,
    this.outOfStock = false,
    this.left,
    this.popular = false,
    this.featured = false,
    this.diet,
    this.allergens = const [],
    this.allergensDeclared = false,
    this.addOns = const [],
    this.meals = const [],
  });

  final int id;
  final int pluId;
  final String name;
  final int priceMinor;
  final String? description;
  final String? imageUrl;
  final bool available;

  /// Off because the stock ran out (the back office's stock ledger, counting a
  /// half from its keg and a recipe from its scarcest ingredient), rather than
  /// switched off by hand. Either way [available] is false.
  final bool outOfStock;

  /// How many are left, when the server thinks few enough to say so; null
  /// when plenty, or when nobody counts it. The kiosk never offers more.
  final int? left;
  final bool popular;
  final bool featured;
  final String? diet;
  final List<String> allergens;
  final bool allergensDeclared;
  final List<AddOnGroup> addOns;

  /// The meals this dish offers, in the venue's order. Empty for most dishes.
  final List<Meal> meals;

  /// The cheapest way to have it as a meal: what "from £16.50" says.
  int? get mealFromMinor =>
      meals.isEmpty ? null : meals.map((m) => m.priceMinor).reduce((a, b) => a < b ? a : b);

  factory MenuItem.fromJson(Map<String, dynamic> j) => MenuItem(
    id: _int(j['id']),
    pluId: _int(j['plu_id']),
    name: _str(j['name']) ?? '',
    priceMinor: _int(j['price_minor']),
    description: _str(j['description']),
    imageUrl: _str(j['image_url']),
    available: j['available'] == null ? true : _bool(j['available']),
    outOfStock: _bool(j['out_of_stock']),
    left: j['left'] == null ? null : _int(j['left']),
    popular: _bool(j['popular']),
    featured: _bool(j['featured']),
    diet: _str(j['diet']),
    allergens: [for (final a in _list(j['allergens'])) '$a'],
    allergensDeclared: _bool(j['allergens_declared']),
    addOns: [
      for (final g in _list(j['add_ons'])) AddOnGroup.fromJson(_map(g)),
    ].where((g) => g.options.isNotEmpty).toList(),
    meals: [for (final m in _list(j['meals'])) Meal.fromJson(_map(m))],
  );
}

@immutable
class MenuSection {
  const MenuSection({
    required this.id,
    required this.name,
    required this.items,
    this.blurb,
    this.imageUrl,
  });

  final int id;
  final String name;
  final String? blurb;
  final String? imageUrl;
  final List<MenuItem> items;

  factory MenuSection.fromJson(Map<String, dynamic> j) => MenuSection(
    id: _int(j['id']),
    name: _str(j['name']) ?? '',
    blurb: _str(j['blurb']),
    imageUrl: _str(j['image_url']),
    items: [for (final i in _list(j['items'])) MenuItem.fromJson(_map(i))],
  );
}

@immutable
class KioskMenu {
  const KioskMenu({required this.sections, this.upsell = const []});

  final List<MenuSection> sections;
  final List<int> upsell;

  static const empty = KioskMenu(sections: []);

  bool get isEmpty => sections.every((s) => s.items.isEmpty);

  Iterable<MenuItem> get items => sections.expand((s) => s.items);

  List<MenuItem> get popular => items.where((i) => i.popular && i.available).toList();

  MenuItem? itemById(int id) {
    for (final i in items) {
      if (i.id == id) return i;
    }
    return null;
  }

  factory KioskMenu.fromJson(Map<String, dynamic> j) => KioskMenu(
    sections: [
      for (final s in _list(j['sections'])) MenuSection.fromJson(_map(s)),
    ].where((s) => s.items.isNotEmpty).toList(),
    upsell: [for (final u in _list(j['upsell'])) _int(u)],
  );
}

/// Where a payment has got to, in the kiosk's own words. See paymentStage in
/// vesopa_server/src/express_kiosk.js, which decides it.
enum PayStage {
  starting,
  presentCard,
  processing,
  declined,
  uncertain,
  unavailable,
  paid,
  cancelled,
  counter,
  demo;

  static PayStage parse(String? raw) => switch (raw) {
    'present_card' => presentCard,
    'processing' => processing,
    'declined' => declined,
    'uncertain' => uncertain,
    'unavailable' => unavailable,
    'paid' => paid,
    'cancelled' => cancelled,
    'counter' => counter,
    'demo' => demo,
    _ => starting,
  };

  /// A verdict the customer has to act on.
  bool get needsAnswer => this == declined || this == uncertain || this == unavailable;

  /// The order is finished, one way or another, from the kiosk's side.
  bool get finished => this == paid || this == counter || this == demo;
}

@immutable
class OrderLineView {
  const OrderLineView({
    required this.name,
    required this.qty,
    required this.unitMinor,
    required this.isModifier,
  });

  final String name;
  final int qty;
  final int unitMinor;
  final bool isModifier;

  factory OrderLineView.fromJson(Map<String, dynamic> j) => OrderLineView(
    name: _str(j['name']) ?? '',
    qty: _int(j['qty'], 1),
    unitMinor: _int(j['unit']),
    isModifier: _bool(j['isModifier']),
  );
}

@immutable
class OrderView {
  const OrderView({
    required this.publicId,
    required this.number,
    required this.status,
    required this.stage,
    required this.totalMinor,
    this.orderType = 'take_away',
    this.payment = 'card',
    this.customerName,
    this.taxMinor = 0,
    this.message,
    this.lines = const [],
    this.membership,
  });

  final String publicId;
  final int number;
  final String status;
  final PayStage stage;
  final int totalMinor;
  final String orderType;
  final String payment;
  final String? customerName;
  final int taxMinor;
  final String? message;
  final List<OrderLineView> lines;

  /// What a membership order is for and how it went; null on a food order.
  final MembershipOutcome? membership;

  bool get isMembership => orderType == 'membership';

  factory OrderView.fromJson(Map<String, dynamic> j) => OrderView(
    publicId: _str(j['public_id']) ?? '',
    number: _int(j['number']),
    status: _str(j['status']) ?? '',
    stage: PayStage.parse(_str(j['stage'])),
    totalMinor: _int(j['total_minor']),
    orderType: _str(j['order_type']) ?? 'take_away',
    payment: _str(j['payment']) ?? 'card',
    customerName: _str(j['customer_name']),
    taxMinor: _int(j['tax_minor']),
    message: _str(j['message']),
    lines: [for (final l in _list(j['lines'])) OrderLineView.fromJson(_map(l))],
    membership: j['membership'] is Map ? MembershipOutcome.fromJson(_map(j['membership'])) : null,
  );
}

// ---------------------------------------------------------------------------
// Memberships
// ---------------------------------------------------------------------------

/// A plan somebody can join here, with what joining costs -- the server's
/// sum, never the kiosk's.
@immutable
class MembershipPlan {
  const MembershipPlan({
    required this.id,
    required this.name,
    required this.feeMinor,
    required this.joinMinor,
    this.joiningFeeMinor = 0,
    this.termMonths = 12,
    this.description,
  });

  final int id;
  final String name;
  final String? description;
  final int feeMinor;
  final int joiningFeeMinor;
  final int joinMinor;
  final int termMonths;

  factory MembershipPlan.fromJson(Map<String, dynamic> j) {
    final fee = _int(j['fee_minor']);
    final joining = _int(j['joining_fee_minor']);
    return MembershipPlan(
      id: _int(j['id']),
      name: _str(j['name']) ?? '',
      description: _str(j['description']),
      feeMinor: fee,
      joiningFeeMinor: joining,
      joinMinor: _int(j['join_minor'], fee + joining),
      termMonths: _int(j['term_months'], 12),
    );
  }
}

/// A member the kiosk found: as much as a screen in a public room may say,
/// and the token that renews them.
@immutable
class MemberFound {
  const MemberFound({
    required this.token,
    required this.canRenew,
    this.firstName,
    this.planName,
    this.state = 'active',
    this.expiry,
    this.renewMinor,
    this.reason,
  });

  final String token;
  final String? firstName;
  final String? planName;
  final String state;

  /// `yyyy-mm-dd`, the server's day.
  final String? expiry;
  final int? renewMinor;
  final bool canRenew;
  final String? reason;

  factory MemberFound.fromJson(Map<String, dynamic> j) => MemberFound(
    token: _str(j['member_token']) ?? '',
    firstName: _str(j['first_name']),
    planName: _str(j['plan_name']),
    state: _str(j['state']) ?? 'active',
    expiry: _str(j['expiry']),
    renewMinor: j['renew_minor'] == null ? null : _int(j['renew_minor']),
    canRenew: _bool(j['can_renew']),
    reason: _str(j['reason']),
  );
}

/// How a paid membership order went.
@immutable
class MembershipOutcome {
  const MembershipOutcome({
    required this.kind,
    this.planName,
    this.firstName,
    this.applied = false,
    this.expiry,
    this.memberNumber,
    this.failed = false,
  });

  /// `join` or `renew`.
  final String kind;
  final String? planName;
  final String? firstName;
  final bool applied;
  final String? expiry;
  final String? memberNumber;
  final bool failed;

  bool get joining => kind == 'join';

  factory MembershipOutcome.fromJson(Map<String, dynamic> j) => MembershipOutcome(
    kind: _str(j['kind']) == 'join' ? 'join' : 'renew',
    planName: _str(j['plan_name']),
    firstName: _str(j['first_name']),
    applied: _bool(j['applied']),
    expiry: _str(j['expiry']),
    memberNumber: _str(j['member_number']),
    failed: _bool(j['failed']),
  );
}

/// `2026-11-04` as `04/11/2026`: the way a UK customer reads a date, and the
/// same in English and Welsh.
String readableDate(String? ymd) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(ymd ?? '');
  if (m == null) return ymd ?? '';
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}
