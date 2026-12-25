import 'models.dart';
import 'pilot.dart';

int _int(Object? v, [int or = 0]) => v is num ? v.toInt() : int.tryParse('$v') ?? or;
int? _intOrNull(Object? v) => v == null ? null : (v is num ? v.toInt() : int.tryParse('$v'));
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
Map<String, dynamic> _map(Object? v) => v is Map<String, dynamic> ? v : const {};
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// A restaurant's delivery terms (`GET /api/public/dinein/venue/:slug/delivery`).
class DeliveryInfo {
  const DeliveryInfo({
    required this.available,
    this.reason,
    this.radiusMiles = 0,
    this.feePence = 0,
    this.freeOverPence,
    this.minOrderPence = 0,
    this.minutes = 45,
    this.payCard = false,
    this.payCash = false,
  });

  factory DeliveryInfo.fromJson(Map<String, dynamic> j) {
    final pay = _map(j['pay']);
    return DeliveryInfo(
      available: j['available'] == true,
      reason: _str(j['reason']),
      radiusMiles: (j['radius_miles'] is num) ? (j['radius_miles'] as num).toDouble() : 0,
      feePence: _int(j['fee_minor']),
      freeOverPence: _intOrNull(j['free_over_minor']),
      minOrderPence: _int(j['min_order_minor']),
      minutes: _int(j['minutes'], 45),
      payCard: pay['card'] == true,
      payCash: pay['cash'] == true,
    );
  }

  final bool available;
  final String? reason;
  final double radiusMiles;
  final int feePence;
  final int? freeOverPence;
  final int minOrderPence;
  final int minutes;
  final bool payCard;
  final bool payCash;

  /// The fee for a basket of this size, as the restaurant's settings say. The
  /// server works it out again when the order is placed.
  int feeFor(int subtotal) => freeOverPence != null && subtotal >= freeOverPence! ? 0 : feePence;
}

class PostcodeCheck {
  const PostcodeCheck({required this.postcode, required this.miles, required this.within});

  factory PostcodeCheck.fromJson(Map<String, dynamic> j) => PostcodeCheck(
    postcode: _str(j['postcode']) ?? '',
    miles: (j['distance_miles'] is num) ? (j['distance_miles'] as num).toDouble() : 0,
    within: j['within'] == true,
  );

  final String postcode;
  final double miles;
  final bool within;
}

class Address {
  const Address({required this.line1, this.line2, this.town, required this.postcode, this.instructions});

  factory Address.fromJson(Map<String, dynamic> j) => Address(
    line1: _str(j['line1']) ?? '',
    line2: _str(j['line2']),
    town: _str(j['town']),
    postcode: _str(j['postcode']) ?? '',
    instructions: _str(j['instructions']),
  );

  final String line1;
  final String? line2;
  final String? town;
  final String postcode;
  final String? instructions;

  String get oneLine => [line1, ?line2, ?town, postcode].where((s) => s.isNotEmpty).join(', ');

  Map<String, dynamic> toJson() => {'line1': line1, 'line2': ?line2, 'town': ?town, 'postcode': postcode, 'instructions': ?instructions};
}

/// What the server answers when an order is placed.
class PlacedOrder {
  const PlacedOrder({required this.publicId, required this.number, required this.totalPence, required this.status, this.payUrl});

  factory PlacedOrder.fromJson(Map<String, dynamic> j) => PlacedOrder(
    publicId: _str(j['public_id']) ?? '',
    number: _int(j['number']),
    totalPence: _int(j['total_minor']),
    status: _str(j['status']) ?? 'placed',
    payUrl: _str(j['pay_url']),
  );

  final String publicId;
  final int number;
  final int totalPence;
  final String status;
  final String? payUrl;
}

/// One step of an order's progress, for the tracker.
class OrderStep {
  const OrderStep(this.label, {this.done = false, this.now = false, this.time});

  final String label;
  final bool done;
  final bool now;
  final DateTime? time;
}

/// An order as the tracker sees it (`GET /api/public/dinein/order/:id`).
class TrackedOrder {
  const TrackedOrder({
    required this.publicId,
    required this.number,
    required this.status,
    required this.totalPence,
    this.statusNote,
    this.etaMinutes,
    this.placedAt,
    this.acceptedAt,
    this.readyAt,
    this.lines = const [],
    this.payUrl,
    this.canPayAtBar = false,
    this.isDemo = false,
    this.delivery,
    this.venueName,
  });

  factory TrackedOrder.fromJson(Map<String, dynamic> j) {
    final pay = _map(j['pay']);
    final d = j['delivery'] is Map<String, dynamic> ? j['delivery'] as Map<String, dynamic> : null;
    final venue = _map(j['venue']);
    return TrackedOrder(
      publicId: _str(j['public_id']) ?? '',
      number: _int(j['number']),
      status: _str(j['status']) ?? 'placed',
      statusNote: _str(j['status_note']),
      totalPence: _int(j['total_minor']),
      etaMinutes: _intOrNull(j['eta_minutes']),
      placedAt: _time(j['placed_at']),
      acceptedAt: _time(j['accepted_at']),
      readyAt: _time(j['ready_at']),
      lines: [
        for (final l in (j['lines'] is List ? j['lines'] as List : const []))
          if (l is Map<String, dynamic>) (name: _str(l['name']) ?? '', qty: _int(l['qty'], 1), each: _int(l['unit_price_minor'])),
      ],
      payUrl: _str(pay['url']),
      canPayAtBar: pay['can_pay_at_bar'] == true,
      isDemo: j['is_demo'] == true,
      delivery: d == null
          ? null
          : (
              state: _str(d['state']) ?? 'waiting',
              driver: _str(d['driver']),
              feePence: _int(d['fee_minor']),
              outAt: _time(d['out_at']),
              deliveredAt: _time(d['delivered_at']),
              cashDuePence: _intOrNull(d['cash_due_minor']),
            ),
      // What the app calls it everywhere else, and the server in a notification.
      venueName: pilotVenues[venue['slug']]?.name ?? _str(venue['name']) ?? _str(j['venue_name']),
    );
  }

  final String publicId;
  final int number;
  final String status;
  final String? statusNote;
  final int totalPence;
  final int? etaMinutes;
  final DateTime? placedAt;
  final DateTime? acceptedAt;
  final DateTime? readyAt;
  final List<({String name, int qty, int each})> lines;
  final String? payUrl;
  final bool canPayAtBar;
  final bool isDemo;
  final ({String state, String? driver, int feePence, DateTime? outAt, DateTime? deliveredAt, int? cashDuePence})? delivery;
  final String? venueName;

  bool get isDelivery => delivery != null;
  bool get awaitingPayment => status == 'awaiting_payment';
  bool get stopped => status == 'rejected' || status == 'cancelled';
  bool get finished => stopped || (isDelivery ? delivery!.state == 'delivered' : status == 'served');

  /// The steps, as the customer would say them.
  List<OrderStep> get steps {
    const order = ['placed', 'accepted', 'ready', 'served'];
    final at = order.indexOf(status);
    bool past(int i) => at >= i;
    if (isDelivery) {
      const ds = ['waiting', 'assigned', 'out', 'delivered'];
      final d = ds.indexOf(delivery!.state);
      final out = d >= 2;
      final delivered = d >= 3;
      return [
        OrderStep('Order sent to the restaurant', done: past(0) || out, now: at == 0 && !out, time: placedAt),
        OrderStep('Accepted by the kitchen', done: past(1) || out, now: at == 1 && !out, time: acceptedAt),
        OrderStep('Ready for the driver', done: past(2) || out, now: at == 2 && !out),
        OrderStep(
          delivery!.driver == null ? 'On the way' : 'On the way with ${delivery!.driver}',
          done: delivered,
          now: out && !delivered,
          time: delivery!.outAt,
        ),
        OrderStep('Delivered', done: delivered, time: delivery!.deliveredAt),
      ];
    }
    return [
      OrderStep('Order sent to the restaurant', done: past(0), now: at == 0, time: placedAt),
      OrderStep('Accepted by the kitchen', done: past(1), now: at == 1, time: acceptedAt),
      OrderStep('Ready to collect', done: past(2), now: at == 2),
      OrderStep('Collected', done: past(3)),
    ];
  }

  /// One line on top of the tracker.
  String get headline {
    if (awaitingPayment) return 'Waiting for payment';
    if (status == 'rejected') return 'The restaurant could not take this order';
    if (status == 'cancelled') return 'Order cancelled';
    if (isDelivery) {
      switch (delivery!.state) {
        case 'delivered':
          return 'Delivered. Enjoy!';
        case 'out':
          return 'On its way to you';
        case 'failed':
          return 'The driver could not deliver';
      }
    }
    return switch (status) {
      'accepted' => 'Being prepared',
      'ready' => isDelivery ? 'Ready, waiting for the driver' : 'Ready to collect',
      // The kitchen has finished with a delivery, but no driver has left yet.
      'served' => isDelivery ? 'Ready, waiting for the driver' : 'Collected. Enjoy!',
      _ => 'Sent to the restaurant',
    };
  }

  /// Which stage this is, in the words the server (drop_push.js), this app and
  /// the phone's own live card share. Decided in the same order as [headline].
  String get stageKey {
    if (awaitingPayment) return 'paying';
    if (stopped) return status;
    if (isDelivery && const {'delivered', 'out', 'failed'}.contains(delivery!.state)) return delivery!.state;
    return switch (status) {
      'accepted' => 'accepted',
      'ready' => isDelivery ? 'packed' : 'ready',
      'served' => isDelivery ? 'packed' : 'served',
      _ => 'placed',
    };
  }

  /// The line under [headline] in a notification and on the live card.
  String get detail => detailAt(venueName);

  /// The same with the restaurant's name from elsewhere: the tracker leaves out
  /// one that is only set in the back office, and the server does not.
  String detailAt(String? name) {
    final venue = name ?? 'the restaurant';
    final starting = name ?? 'The restaurant';
    return switch (stageKey) {
      'paying' => '$starting gets your order once you have paid.',
      'accepted' => '$starting is making your order.',
      'ready' => 'Order $number is ready at $venue.',
      'packed' => 'Order $number is packed at $venue.',
      'out' => delivery!.driver == null ? 'Your driver is on the way.' : '${delivery!.driver} is bringing your order.',
      'delivered' || 'served' => 'Thank you for ordering from $venue.',
      'failed' => 'Please call $venue about order $number.',
      // On one line, as the server sends it.
      'rejected' || 'cancelled' => statusNote?.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ') ?? 'Please call $venue if you need help.',
      _ => 'Waiting for $venue to accept it.',
    };
  }

  /// How many steps there are: a delivery has the driver's on top.
  int get stages => isDelivery ? 5 : 4;

  /// How many of [stages] are reached. A stopped order keeps the last one it
  /// got to, as far as its own times tell.
  int get stage => switch (stageKey) {
    'paying' => 0,
    'accepted' => 2,
    'ready' || 'packed' => 3,
    'out' || 'served' || 'failed' => 4,
    'delivered' => 5,
    'rejected' || 'cancelled' =>
      delivery?.outAt != null
          ? 4
          : readyAt != null
          ? 3
          : acceptedAt != null
          ? 2
          : 1,
    _ => 1,
  };

  /// `active`, `done`, `problem` or `stopped`: how the live card is coloured,
  /// and whether it stays.
  String get liveState => stopped
      ? 'stopped'
      : finished
      ? 'done'
      : stageKey == 'failed'
      ? 'problem'
      : 'active';
}

/// An order this phone placed, kept so it can be found again.
class MyOrder {
  const MyOrder({
    required this.publicId,
    required this.slug,
    required this.restaurant,
    required this.placedAt,
    required this.totalPence,
    required this.delivery,
  });

  factory MyOrder.fromJson(Map<String, dynamic> j) => MyOrder(
    publicId: _str(j['id']) ?? '',
    slug: _str(j['slug']) ?? '',
    restaurant: _str(j['restaurant']) ?? '',
    placedAt: _time(j['at']) ?? DateTime.now(),
    totalPence: _int(j['total']),
    delivery: j['delivery'] == true,
  );

  final String publicId;
  final String slug;
  final String restaurant;
  final DateTime placedAt;
  final int totalPence;
  final bool delivery;

  Map<String, dynamic> toJson() => {
    'id': publicId,
    'slug': slug,
    'restaurant': restaurant,
    'at': placedAt.toUtc().toIso8601String(),
    'total': totalPence,
    'delivery': delivery,
  };

  String get when =>
      '${placedAt.day}/${placedAt.month} ${placedAt.hour.toString().padLeft(2, '0')}:${placedAt.minute.toString().padLeft(2, '0')}';

  String get summary => '$restaurant · ${money(totalPence)}';
}

/// "SA8 4EG": a UK postcode, tidied. Null when it does not look like one.
String? tidyPostcode(String raw) {
  final s = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (!RegExp(r'^[A-Z]{1,2}[0-9][A-Z0-9]?[0-9][A-Z]{2}$').hasMatch(s)) return null;
  return '${s.substring(0, s.length - 3)} ${s.substring(s.length - 3)}';
}
