import '../../core/json.dart';

/// Who is signed in to Restaurant mode, and what they may do now.
class StaffMe {
  const StaffMe({required this.id, required this.name, required this.email, required this.venueName, required this.manage, required this.drive});
  final int id;
  final String name;
  final String email;
  final String venueName;
  final bool manage;
  final bool drive;

  factory StaffMe.fromJson(Map<String, dynamic> j) {
    final can = asMap(j['can']);
    return StaffMe(
      id: asInt(j['id']),
      name: asString(j['name'], asString(j['email'])),
      email: asString(j['email']),
      venueName: asString(asMap(j['venue'])['name']),
      manage: asBool(can['manage']),
      drive: asBool(can['drive']),
    );
  }
}

class Site {
  const Site(this.id, this.name);
  final int id;
  final String name;
  factory Site.fromJson(Map<String, dynamic> j) => Site(asInt(j['id'] ?? j['office_id']), asString(j['name'] ?? j['office_name'], 'Venue'));
}

/// The answer to signing in: a session, or a choice of venue first.
class SignInResult {
  const SignInResult.done(this.token, this.me)
      : sites = const [],
        pickToken = null;
  const SignInResult.choose(this.sites, this.pickToken)
      : token = null,
        me = null;
  final String? token;
  final StaffMe? me;
  final List<Site> sites;
  final String? pickToken;
  bool get needsSite => token == null;
}

class StaffLine {
  const StaffLine({required this.name, required this.qty, required this.unitMinor, this.note, required this.modifier, required this.allergens});
  final String name;
  final int qty;
  final int unitMinor;
  final String? note;
  final bool modifier;
  final List<String> allergens;
  factory StaffLine.fromJson(Map<String, dynamic> j) => StaffLine(
        name: asString(j['name']),
        qty: asInt(j['qty'], 1),
        unitMinor: asInt(j['unit_price_minor']),
        note: asStringOrNull(j['note']),
        modifier: asBool(j['is_modifier']),
        allergens: (j['allergens'] is List) ? (j['allergens'] as List).map((e) => e.toString()).toList() : const [],
      );
}

class StaffDelivery {
  const StaffDelivery({
    required this.state,
    this.address,
    this.postcode,
    this.lat,
    this.lng,
    this.distanceM,
    this.feeMinor = 0,
    this.instructions,
    this.driverId,
    this.driverName,
    this.cashDueMinor = 0,
    this.cashCollected = false,
    this.note,
  });
  final String state; // waiting, assigned, out, delivered, failed
  final String? address;
  final String? postcode;
  final double? lat;
  final double? lng;
  final int? distanceM;
  final int feeMinor;
  final String? instructions;
  final int? driverId;
  final String? driverName;
  final int cashDueMinor;
  final bool cashCollected;
  final String? note;

  factory StaffDelivery.fromJson(Map<String, dynamic> j) => StaffDelivery(
        state: asString(j['state'], 'waiting'),
        address: asStringOrNull(j['address']),
        postcode: asStringOrNull(j['postcode']),
        lat: asDouble(j['lat']),
        lng: asDouble(j['lng']),
        distanceM: asIntOrNull(j['distance_m']),
        feeMinor: asInt(j['fee_minor']),
        instructions: asStringOrNull(j['instructions']),
        driverId: asIntOrNull(j['driver_id']),
        driverName: asStringOrNull(j['driver_name']),
        cashDueMinor: asInt(j['cash_due_minor']),
        cashCollected: asBool(j['cash_collected']),
        note: asStringOrNull(j['note']),
      );

  String get miles => distanceM == null ? '' : '${(distanceM! / 1609.344).toStringAsFixed(1)} mi';
}

class StaffOrder {
  const StaffOrder({
    required this.id,
    required this.publicId,
    required this.label,
    required this.kind,
    required this.status,
    this.statusNote,
    this.name,
    this.phone,
    this.note,
    required this.totalMinor,
    this.payStatus,
    this.paidMinor = 0,
    this.placedAt,
    this.etaMinutes,
    required this.onTillBill,
    this.delivery,
    required this.lines,
  });
  final int id;
  final String publicId;
  final String label;
  final String kind; // delivery, collection, table
  final String status;
  final String? statusNote;
  final String? name;
  final String? phone;
  final String? note;
  final int totalMinor;
  final String? payStatus;
  final int paidMinor;
  final DateTime? placedAt;
  final int? etaMinutes;
  final bool onTillBill;
  final StaffDelivery? delivery;
  final List<StaffLine> lines;

  bool get isDelivery => kind == 'delivery' && delivery != null;
  bool get paidOnline => paidMinor > 0 || payStatus == 'paid';

  factory StaffOrder.fromJson(Map<String, dynamic> j) => StaffOrder(
        id: asInt(j['id']),
        publicId: asString(j['public_id']),
        label: asString(j['label'], 'Order ${asInt(j['id'])}'),
        kind: asString(j['kind'], 'collection'),
        status: asString(j['status']),
        statusNote: asStringOrNull(j['status_note']),
        name: asStringOrNull(j['name']),
        phone: asStringOrNull(j['phone']),
        note: asStringOrNull(j['note']),
        totalMinor: asInt(j['total_minor']),
        payStatus: asStringOrNull(j['pay_status']),
        paidMinor: asInt(j['paid_minor']),
        placedAt: asTime(j['placed_at']),
        etaMinutes: asIntOrNull(j['eta_minutes']),
        onTillBill: asBool(j['on_till_bill']),
        delivery: j['delivery'] is Map ? StaffDelivery.fromJson(asMap(j['delivery'])) : null,
        lines: asMaps(j['lines']).map(StaffLine.fromJson).toList(),
      );
}

class Driver {
  const Driver({required this.id, required this.name, this.role, required this.active});
  final int id;
  final String name;
  final String? role;
  final int active;
  factory Driver.fromJson(Map<String, dynamic> j) =>
      Driver(id: asInt(j['id']), name: asString(j['name']), role: asStringOrNull(j['role']), active: asInt(j['active']));
}

class FeeProduct {
  const FeeProduct(this.plu, this.name, this.priceMinor);
  final int plu;
  final String name;
  final int priceMinor;
  factory FeeProduct.fromJson(Map<String, dynamic> j) => FeeProduct(asInt(j['plu']), asString(j['name']), asInt(j['price_minor']));
}

class DeliverySettings {
  const DeliverySettings({
    required this.venueName,
    this.postcode,
    required this.located,
    required this.published,
    required this.orderingOpen,
    required this.collectionOpen,
    required this.deliveryOpen,
    required this.radiusMiles,
    this.feeProduct,
    this.freeOverMinor,
    required this.minOrderMinor,
    required this.minutes,
    required this.payCard,
    required this.payCash,
    required this.cardReady,
  });
  final String venueName;
  final String? postcode;
  final bool located;
  final bool published;
  final bool orderingOpen;
  final bool collectionOpen;
  final bool deliveryOpen;
  final double radiusMiles;
  final FeeProduct? feeProduct;
  final int? freeOverMinor;
  final int minOrderMinor;
  final int minutes;
  final bool payCard;
  final bool payCash;
  final bool cardReady;

  factory DeliverySettings.fromJson(Map<String, dynamic> j) {
    final venue = asMap(j['venue']);
    return DeliverySettings(
      venueName: asString(venue['name']),
      postcode: asStringOrNull(venue['postcode']),
      located: asBool(venue['located']),
      published: asBool(venue['published']),
      orderingOpen: asBool(j['ordering_open']),
      collectionOpen: asBool(j['collection_open']),
      deliveryOpen: asBool(j['delivery_open']),
      radiusMiles: asDouble(j['radius_miles']) ?? 3,
      feeProduct: j['fee_product'] is Map ? FeeProduct.fromJson(asMap(j['fee_product'])) : null,
      freeOverMinor: asIntOrNull(j['free_over_minor']),
      minOrderMinor: asInt(j['min_order_minor']),
      minutes: asInt(j['minutes'], 45),
      payCard: asBool(j['pay_card']),
      payCash: asBool(j['pay_cash']),
      cardReady: asBool(j['card_ready']),
    );
  }
}

class StaffMenuItem {
  const StaffMenuItem({required this.id, required this.plu, required this.name, required this.priceMinor, required this.available});
  final int id;
  final int plu;
  final String name;
  final int priceMinor;
  final bool available;
  factory StaffMenuItem.fromJson(Map<String, dynamic> j) => StaffMenuItem(
      id: asInt(j['id']), plu: asInt(j['plu']), name: asString(j['name']), priceMinor: asInt(j['price_minor']), available: asBool(j['available']));
  StaffMenuItem withAvailable(bool v) => StaffMenuItem(id: id, plu: plu, name: name, priceMinor: priceMinor, available: v);
  StaffMenuItem withPrice(int minor) => StaffMenuItem(id: id, plu: plu, name: name, priceMinor: minor, available: available);
}

/// Someone at the venue and what they may do in Restaurant mode, from their
/// back-office role (changed in the back office, not here).
class TeamMember {
  const TeamMember({required this.id, required this.name, required this.role, required this.manage, required this.drive, required this.you});
  final int id;
  final String name;
  final String role;
  final bool manage;
  final bool drive;
  final bool you;
  factory TeamMember.fromJson(Map<String, dynamic> j) => TeamMember(
      id: asInt(j['id']), name: asString(j['name']), role: asString(j['role']), manage: asBool(j['manage']), drive: asBool(j['drive']), you: asBool(j['you']));
}

class StaffMenuSection {
  const StaffMenuSection(this.id, this.name, this.items);
  final int id;
  final String name;
  final List<StaffMenuItem> items;
  factory StaffMenuSection.fromJson(Map<String, dynamic> j) =>
      StaffMenuSection(asInt(j['id']), asString(j['name']), asMaps(j['items']).map(StaffMenuItem.fromJson).toList());
}

/// One product's stock, from the back office's Stock page.
class StockRow {
  const StockRow({required this.plu, required this.name, this.department, required this.display, required this.low, required this.onMenu, required this.soldOut, this.quantity});
  final int plu;
  final String name;
  final String? department;
  final String display;
  final bool low;
  final bool onMenu;
  final bool soldOut;
  final double? quantity;
  factory StockRow.fromJson(Map<String, dynamic> j) => StockRow(
        plu: asInt(j['pluid']),
        name: asString(j['product_name']),
        department: asStringOrNull(j['department_name']),
        display: asString(j['stock_display']),
        low: asBool(j['low']),
        onMenu: asBool(j['on_menu']),
        soldOut: asBool(j['sold_out']),
        quantity: asDouble(j['stock_quantity']),
      );
}

/// Takings for a window, from the back office's dashboard.
class Sales {
  const Sales({required this.count, required this.grossMinor, required this.averageMinor, required this.previousGrossMinor, required this.tenders, required this.top});
  final int count;
  final int grossMinor;
  final int averageMinor;
  final int previousGrossMinor;
  final List<(String, int, int)> tenders; // method, count, total
  final List<(String, int, int)> top; // name, qty, gross
  factory Sales.fromJson(Map<String, dynamic> j) {
    final t = asMap(j['totals']);
    return Sales(
      count: asInt(t['sales']),
      grossMinor: asInt(t['gross_minor']),
      averageMinor: asInt(t['average_minor']),
      previousGrossMinor: asInt(asMap(j['previous'])['gross_minor']),
      tenders: asMaps(j['tenders']).map((m) => (asString(m['method'], 'Other'), asInt(m['count']), asInt(m['total_minor']))).toList(),
      top: asMaps(j['top_products']).map((m) => (asString(m['name']), asInt(m['qty']), asInt(m['gross_minor']))).toList(),
    );
  }
}
