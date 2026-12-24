/// A customer as the till's Customer key finds them (`/till/customers`), and
/// their last visits (`/till/customers/:id/visits`, vesopa_server
/// customer_visits.js).
library;

import 'package:flutter/foundation.dart';
import 'package:vesopa_go/l10n/tr.dart';

import 'models.dart';

/// Which customers the list shows. Every customer is in exactly one of
/// members, no card and ended.
enum CustomerShow {
  all(''),
  members('members'),
  noCard('no_card'),
  ended('ended');

  const CustomerShow(this.wire);

  /// What the server calls it (`show=`).
  final String wire;

  bool holds(GoCustomer c) => switch (this) {
        all => true,
        members => !c.expired && c.hasCard,
        noCard => !c.expired && !c.hasCard,
        ended => c.expired,
      };
}

/// One customer as `/till/customers` answers.
@immutable
class GoCustomer {
  const GoCustomer({
    required this.id,
    required this.name,
    this.phone,
    this.email,
    this.memberNumber,
    this.cardNumber,
    this.points = 0,
    this.schemeName,
    this.photo,
    this.expiry,
    this.discount = '',
    this.marketing,
  });
  final String id;
  final String name;
  final String? phone;
  final String? email;

  /// The number people read (00001); the card itself holds more (999800001).
  final String? memberNumber;
  final String? cardNumber;
  final int points;
  final String? schemeName;
  final String? photo;

  /// The last day of their membership; null when it has none.
  final DateTime? expiry;
  final String discount;

  /// Whether they said yes to offers; null from a back office that does not say.
  final bool? marketing;

  /// The number to show for them, if they have any.
  String? get number => memberNumber ?? cardNumber;
  bool get hasCard => number != null;

  /// What their QR holds: the card's whole number, else their id, exactly as
  /// their Wallet card and the Loyalty app show. Never the short member
  /// number: no card is filed under it, so scanning it finds nobody
  /// (vesopa_server commerce.js, /loyalty/card).
  String get code => cardNumber ?? id;

  /// What the back office finds their loyalty account by: their id, which it
  /// takes in place of a card number, else the card.
  String get lookup => _uuid.hasMatch(id) ? id : code;
  static final _uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);

  bool get expired {
    final e = expiry;
    if (e == null) return false;
    final now = DateTime.now();
    return e.isBefore(DateTime(now.year, now.month, now.day));
  }

  GoCustomer withDetails({required String name, required String phone, required String email}) => GoCustomer(
        id: id,
        name: name,
        phone: phone.isEmpty ? null : phone,
        email: email.isEmpty ? null : email,
        memberNumber: memberNumber,
        cardNumber: cardNumber,
        points: points,
        schemeName: schemeName,
        photo: photo,
        expiry: expiry,
        discount: discount,
        marketing: marketing,
      );

  factory GoCustomer.fromJson(Map<String, dynamic> j) {
    final type = j['discount_type'] as String? ?? 'none';
    // The server's DECIMAL columns arrive as text ("0.00000"): read either.
    num n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
    String? words(Object? v) => '${v ?? ''}'.trim().isEmpty ? null : '$v'.trim();
    final value = n(j['discount_value']).toInt();
    final expiry = '${j['membership_expiry'] ?? ''}';
    final marketing = j['marketing_opt_in'];
    return GoCustomer(
      id: '${j['id']}',
      name: j['name'] as String? ?? '',
      phone: words(j['phone']),
      email: words(j['email']),
      memberNumber: words(j['member_number']),
      cardNumber: words(j['card_number']),
      points: n(j['points_balance']).floor(),
      schemeName: words(j['scheme_name']),
      photo: words(j['photo_url']),
      expiry: expiry.length >= 10 ? DateTime.tryParse(expiry.substring(0, 10)) : null,
      discount: switch (type) {
        'percent' when value > 0 => tr('{0} off', ['$value%']),
        'amount' when value > 0 => tr('{0} off', [money(value)]),
        _ => '',
      },
      marketing: marketing == null ? null : marketing == true || n(marketing) == 1,
    );
  }
}

/// One sale they were on.
@immutable
class GoVisit {
  const GoVisit({required this.id, required this.at, this.table, this.totalMinor = 0, this.items = const [], this.moreItems = 0});
  final String id;
  final DateTime at;
  final int? table;
  final int totalMinor;

  /// "2 Flat white", "Toastie"...
  final List<String> items;
  final int moreItems;

  /// "Flat white, Toastie and 2 more".
  String get had {
    if (items.isEmpty) return tr('Sale');
    final names = items.join(', ');
    return moreItems > 0 ? tr('{0} and {1} more', [names, moreItems]) : names;
  }

  /// A sale records its table and nothing about taking away, so one with no
  /// table is the counter's.
  String get where => table == null ? tr('Counter') : tr('Table {0}', [table]);

  static GoVisit? fromJson(Map<String, dynamic> j) {
    final at = DateTime.tryParse('${j['closed_at'] ?? ''}');
    if (at == null) return null;
    return GoVisit(
      id: '${j['id']}',
      at: at.toLocal(),
      table: (j['table_number'] as num?)?.toInt(),
      totalMinor: (j['total_minor'] as num?)?.toInt() ?? 0,
      items: [
        for (final i in (j['items'] as List? ?? const []).cast<Map>()) '${_count(i['quantity'] as num? ?? 1)}${i['name']}',
      ],
      moreItems: (j['more_items'] as num?)?.toInt() ?? 0,
    );
  }

  /// "2 " before more than one, and nothing before one; a weighed 0.5 says so.
  static String _count(num q) => q == 1 ? '' : '${q == q.roundToDouble() ? q.toInt() : q} ';
}

/// Their last visits, newest first, and the one thing they usually have.
@immutable
class GoVisits {
  const GoVisits(this.list, {this.usual});
  final List<GoVisit> list;
  final String? usual;

  factory GoVisits.fromJson(Map<String, dynamic> j) => GoVisits(
        [for (final v in (j['visits'] as List? ?? const [])) ?GoVisit.fromJson(Map<String, dynamic>.from(v as Map))],
        usual: j['usual'] as String?,
      );
}

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// "March 2027".
String monthAndYear(DateTime d) => '${tr(_months[d.month - 1])} ${d.year}';

/// "Today 18:21", "Yesterday 12:05", "17 December", "9 May 2025".
String visitDay(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final days = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  final time = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  if (days == 0) return '${tr('Today')} $time';
  if (days == 1) return '${tr('Yesterday')} $time';
  return '${at.day} ${tr(_months[at.month - 1])}${at.year == n.year ? '' : ' ${at.year}'}';
}

/// "1,240".
String grouped(int n) => '$n'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
