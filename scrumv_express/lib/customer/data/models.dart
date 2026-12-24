import '../../core/json.dart';

class Venue {
  const Venue({
    required this.slug,
    required this.name,
    this.tagline,
    this.phone,
    this.address,
    this.notice,
    required this.orderingOpen,
    required this.collectionOpen,
    required this.isOpen,
    this.closedMessage,
    this.opensAt,
    required this.collectionMinutes,
    this.todayOpen,
    this.todayClose,
    this.hoursEnforced = false,
    this.offer,
  });

  final String slug;
  final String name;
  final String? tagline;
  final String? phone;
  final String? address;
  final String? notice;
  final bool orderingOpen;
  final bool collectionOpen;
  final bool isOpen;
  final String? closedMessage;
  final String? opensAt;
  final int collectionMinutes;

  /// Today's opening hours ("09:00", "23:00"), when the venue keeps them.
  final String? todayOpen;
  final String? todayClose;
  final bool hoursEnforced;

  /// The venue's percentage off, when it runs one: the server takes it off
  /// every order, so the basket and checkout must show the same figure.
  final Offer? offer;

  factory Venue.fromJson(Map<String, dynamic> j) {
    final schedule = asMap(j['schedule']);
    final next = asMap(schedule['next']);
    final enforced = asBool(schedule['enforced']);
    final today = asMap(schedule['today']);
    final todayShut = asBool(today['closed']);
    return Venue(
      slug: asString(j['slug']),
      name: asString(j['name'], 'Scrum V Café'),
      tagline: asStringOrNull(j['tagline']),
      phone: asStringOrNull(j['phone']),
      address: asStringOrNull(j['address']),
      notice: asStringOrNull(j['notice']),
      orderingOpen: asBool(j['ordering_open']),
      collectionOpen: asBool(j['collection_open']),
      isOpen: !enforced || asBool(schedule['open']),
      closedMessage: asStringOrNull(j['closed_message']),
      opensAt: next.isEmpty ? null : '${asBool(next['today']) ? 'today' : asString(next['day'])} at ${asString(next['at'])}',
      collectionMinutes: asInt(j['collection_minutes'], 25),
      todayOpen: todayShut ? null : asStringOrNull(today['open']),
      todayClose: todayShut ? null : asStringOrNull(today['close']),
      hoursEnforced: enforced,
      offer: Offer.fromJson(asMap(j['offer'])),
    );
  }
}

/// A percentage off a basket over a minimum spend
/// (vesopa_server/src/dinein.js offerOf / discountFor).
class Offer {
  const Offer({required this.percent, required this.minSpendMinor, this.label});
  final int percent;
  final int minSpendMinor;
  final String? label;

  /// Null when there is no offer: no percent, or nothing sent.
  static Offer? fromJson(Map<String, dynamic> j) {
    final percent = asInt(j['percent']).clamp(0, 90);
    if (percent == 0) return null;
    return Offer(percent: percent, minSpendMinor: asInt(j['min_spend_minor']).clamp(0, 1 << 31), label: asStringOrNull(j['label']));
  }

  /// Exactly the server's sum: rounded down to the penny, and nothing below
  /// the minimum spend.
  int discountFor(int subtotalMinor) => subtotalMinor < minSpendMinor ? 0 : (subtotalMinor * percent) ~/ 100;
}

class AddOnOption {
  const AddOnOption({required this.plu, required this.name, required this.priceMinor});
  final int plu;
  final String name;
  final int priceMinor;
  factory AddOnOption.fromJson(Map<String, dynamic> j) => AddOnOption(plu: asInt(j['plu_id']), name: asString(j['name']), priceMinor: asInt(j['price_minor']));
}

class AddOnGroup {
  const AddOnGroup({required this.id, required this.name, required this.min, required this.max, required this.options});
  final int id;
  final String name;
  final int min;

  /// 0 means no limit.
  final int max;
  final List<AddOnOption> options;
  factory AddOnGroup.fromJson(Map<String, dynamic> j) => AddOnGroup(
    id: asInt(j['id']),
    name: asString(j['name']),
    min: asInt(j['min_select']),
    max: asInt(j['max_select']),
    options: asMaps(j['options']).map(AddOnOption.fromJson).toList(),
  );
}

class MenuItem {
  const MenuItem({
    required this.id,
    required this.name,
    this.description,
    this.imageUrl,
    required this.priceMinor,
    required this.available,
    required this.outOfStock,
    this.left,
    this.diet,
    this.calories,
    this.allergens = const [],
    this.allergensDeclared = false,
    this.addOns = const [],
    this.popular = false,
    this.featured = false,
  });

  final int id;
  final String name;
  final String? description;
  final String? imageUrl;
  final int priceMinor;
  final bool available;
  final bool outOfStock;
  final int? left;
  final String? diet;
  final int? calories;
  final List<String> allergens;
  final bool allergensDeclared;
  final List<AddOnGroup> addOns;
  final bool popular;
  final bool featured;

  /// Can go straight into the basket: nothing has to be chosen first.
  bool get quickAdd => canOrder && addOns.every((g) => g.min == 0);

  bool get canOrder => available && !outOfStock;

  factory MenuItem.fromJson(Map<String, dynamic> j) => MenuItem(
    id: asInt(j['id']),
    name: asString(j['name']),
    description: asStringOrNull(j['description']),
    imageUrl: asStringOrNull(j['image_url']),
    priceMinor: asInt(j['price_minor']),
    available: asBool(j['available']),
    outOfStock: asBool(j['out_of_stock']),
    left: asIntOrNull(j['left']),
    diet: asStringOrNull(j['diet']),
    calories: asIntOrNull(j['calories']),
    allergens: (j['allergens'] is List ? (j['allergens'] as List) : const []).map((e) => e.toString()).toList(),
    allergensDeclared: asBool(j['allergens_declared']),
    addOns: asMaps(j['add_ons']).map(AddOnGroup.fromJson).toList(),
    popular: asBool(j['popular']),
    featured: asBool(j['featured']),
  );
}

class MenuSection {
  const MenuSection({required this.id, required this.name, this.blurb, required this.items});
  final int id;
  final String name;
  final String? blurb;
  final List<MenuItem> items;
  factory MenuSection.fromJson(Map<String, dynamic> j) =>
      MenuSection(id: asInt(j['id']), name: asString(j['name']), blurb: asStringOrNull(j['blurb']), items: asMaps(j['items']).map(MenuItem.fromJson).toList());
}

class Menu {
  const Menu({required this.venue, required this.sections});
  final Venue venue;
  final List<MenuSection> sections;

  MenuItem? item(int id) {
    for (final s in sections) {
      for (final i in s.items) {
        if (i.id == id) return i;
      }
    }
    return null;
  }

  factory Menu.fromJson(Map<String, dynamic> j) =>
      Menu(venue: Venue.fromJson(asMap(j['venue'])), sections: asMaps(j['sections']).map(MenuSection.fromJson).where((s) => s.items.isNotEmpty).toList());
}

class DeliveryInfo {
  const DeliveryInfo({
    required this.available,
    this.reason,
    required this.radiusMiles,
    required this.feeMinor,
    this.freeOverMinor,
    required this.minOrderMinor,
    required this.minutes,
    required this.payCard,
    required this.payCash,
  });

  final bool available;
  final String? reason;
  final double radiusMiles;
  final int feeMinor;
  final int? freeOverMinor;
  final int minOrderMinor;
  final int minutes;
  final bool payCard;
  final bool payCash;

  /// The fee for a basket worth [basketMinor] (the server decides; this is the
  /// same rule, for showing before the order is sent).
  int feeFor(int basketMinor) {
    if (freeOverMinor != null && basketMinor >= freeOverMinor!) return 0;
    return feeMinor;
  }

  factory DeliveryInfo.fromJson(Map<String, dynamic> j) {
    final pay = asMap(j['pay']);
    return DeliveryInfo(
      available: asBool(j['available']),
      reason: asStringOrNull(j['reason']),
      radiusMiles: asDouble(j['radius_miles']) ?? 0,
      feeMinor: asInt(j['fee_minor']),
      freeOverMinor: asIntOrNull(j['free_over_minor']),
      minOrderMinor: asInt(j['min_order_minor']),
      minutes: asInt(j['minutes'], 45),
      payCard: asBool(pay['card']),
      payCash: asBool(pay['cash']),
    );
  }
}

class PostcodeCheck {
  const PostcodeCheck({required this.postcode, required this.miles, required this.within});
  final String postcode;
  final double miles;
  final bool within;
  factory PostcodeCheck.fromJson(Map<String, dynamic> j) =>
      PostcodeCheck(postcode: asString(j['postcode']), miles: asDouble(j['distance_miles']) ?? 0, within: asBool(j['within']));
}

class Address {
  const Address({this.id, this.label, required this.line1, this.line2, this.town, required this.postcode, this.instructions});
  final int? id;
  final String? label;
  final String line1;
  final String? line2;
  final String? town;
  final String postcode;
  final String? instructions;

  String get oneLine => [line1, line2, town, postcode].where((s) => s != null && s.isNotEmpty).join(', ');

  Map<String, dynamic> toJson() => {
    if (label != null) 'label': label,
    'line1': line1,
    if (line2 != null) 'line2': line2,
    if (town != null) 'town': town,
    'postcode': postcode,
    if (instructions != null) 'instructions': instructions,
  };

  factory Address.fromJson(Map<String, dynamic> j) => Address(
    id: asIntOrNull(j['id']),
    label: asStringOrNull(j['label']),
    line1: asString(j['line1']),
    line2: asStringOrNull(j['line2']),
    town: asStringOrNull(j['town']),
    postcode: asString(j['postcode']),
    instructions: asStringOrNull(j['instructions']),
  );
}

/// What the server answered when an order was placed.
class PlacedOrder {
  const PlacedOrder({
    required this.publicId,
    required this.number,
    required this.totalMinor,
    required this.status,
    this.payUrl,
    this.feeMinor = 0,
    this.discountMinor = 0,
  });
  final String publicId;
  final int number;
  final int totalMinor;
  final String status;
  final String? payUrl;
  final int feeMinor;
  final int discountMinor;
  factory PlacedOrder.fromJson(Map<String, dynamic> j) => PlacedOrder(
    publicId: asString(j['public_id']),
    number: asInt(j['number']),
    totalMinor: asInt(j['total_minor']),
    status: asString(j['status']),
    payUrl: asStringOrNull(j['pay_url']),
    feeMinor: asInt(j['delivery_fee_minor']),
    discountMinor: asInt(j['discount_minor']),
  );
}

class TrackedLine {
  const TrackedLine({required this.name, required this.qty, required this.unitMinor});
  final String name;
  final int qty;
  final int unitMinor;
}

class TrackedDelivery {
  const TrackedDelivery({required this.state, this.postcode, required this.feeMinor, this.driver, required this.cashDueMinor, this.note, this.deliveredAt});
  final String state;
  final String? postcode;
  final int feeMinor;
  final String? driver;
  final int cashDueMinor;
  final String? note;
  final DateTime? deliveredAt;
}

/// An order as its tracker shows it.
class TrackedOrder {
  const TrackedOrder({
    required this.publicId,
    required this.number,
    required this.status,
    this.statusNote,
    required this.totalMinor,
    this.etaMinutes,
    this.placedAt,
    this.acceptedAt,
    this.payUrl,
    this.payStatus,
    required this.lines,
    this.delivery,
    required this.isDemo,
  });

  final String publicId;
  final int number;
  final String status;
  final String? statusNote;
  final int totalMinor;
  final int? etaMinutes;
  final DateTime? placedAt;
  final DateTime? acceptedAt;
  final String? payUrl;
  final String? payStatus;
  final List<TrackedLine> lines;
  final TrackedDelivery? delivery;
  final bool isDemo;

  /// Nothing more will happen to it: stop asking.
  bool get finished {
    if (status == 'rejected' || status == 'cancelled') return true;
    if (delivery != null) return delivery!.state == 'delivered';
    return status == 'served';
  }

  factory TrackedOrder.fromJson(Map<String, dynamic> j) {
    final d = asMap(j['delivery']);
    final pay = asMap(j['pay']);
    return TrackedOrder(
      publicId: asString(j['public_id']),
      number: asInt(j['number']),
      status: asString(j['status']),
      statusNote: asStringOrNull(j['status_note']),
      totalMinor: asInt(j['total_minor']),
      etaMinutes: asIntOrNull(j['eta_minutes']),
      placedAt: asTime(j['placed_at']),
      acceptedAt: asTime(j['accepted_at']),
      payUrl: asStringOrNull(pay['url']),
      payStatus: asStringOrNull(j['pay_status']),
      isDemo: asBool(j['is_demo']),
      lines: asMaps(j['lines']).map((l) => TrackedLine(name: asString(l['name']), qty: asInt(l['qty'], 1), unitMinor: asInt(l['unit_price_minor']))).toList(),
      delivery: d.isEmpty
          ? null
          : TrackedDelivery(
              state: asString(d['state'], 'waiting'),
              postcode: asStringOrNull(d['postcode']),
              feeMinor: asInt(d['fee_minor']),
              driver: asStringOrNull(d['driver']),
              cashDueMinor: asInt(d['cash_due_minor']),
              note: asStringOrNull(d['note']),
              deliveredAt: asTime(d['delivered_at']),
            ),
    );
  }
}

class PastOrder {
  const PastOrder({required this.publicId, required this.number, required this.label, required this.status, required this.totalMinor, this.placedAt});
  final String publicId;
  final int number;
  final String label;
  final String status;
  final int totalMinor;
  final DateTime? placedAt;
  factory PastOrder.fromJson(Map<String, dynamic> j) => PastOrder(
    publicId: asString(j['public_id']),
    number: asInt(j['number']),
    label: asString(j['table_label']),
    status: asString(j['status']),
    totalMinor: asInt(j['total_minor']),
    placedAt: asTime(j['placed_at']),
  );
}

class Account {
  const Account({this.email, this.name, this.phone});
  final String? email;
  final String? name;
  final String? phone;
  factory Account.fromJson(Map<String, dynamic> j) =>
      Account(email: asStringOrNull(j['email']), name: asStringOrNull(j['name']), phone: asStringOrNull(j['phone']));
}
