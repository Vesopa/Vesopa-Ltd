/// The cards the sim can "tap": The Vesopa Kitchen's own (from the Vesopa
/// server, GET /api/reader/test-cards with the reader token Go gave it), the
/// tester's own numbers, and pretend bank cards for test payments.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum CardKind { loyalty, membership, gym, gift, staff, other }

CardKind kindOf(String s) => CardKind.values.firstWhere((k) => k.name == s, orElse: () => CardKind.other);

String kindLabel(CardKind k) => switch (k) {
      CardKind.loyalty => 'Loyalty',
      CardKind.membership => 'Membership',
      CardKind.gym => 'Gym',
      CardKind.gift => 'Gift card',
      CardKind.staff => 'Staff',
      CardKind.other => 'Card',
    };

final _uidShape = RegExp(r'^(?:[0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$');

/// Whether [s] is shaped like a tag id (4, 7 or 10 bytes in hex): only then
/// does the Vesopa server pass it on (vesopa_reader.js cardOf).
bool uidShaped(String s) => _uidShape.hasMatch(s.toUpperCase());

class TestCard {
  const TestCard({
    required this.kind,
    required this.number,
    this.name,
    this.points,
    this.balanceMinor,
    this.currency = 'GBP',
    this.status,
    this.expires,
    this.mine = false,
  });

  factory TestCard.fromJson(Map<String, dynamic> j, {bool mine = false}) => TestCard(
        kind: kindOf('${j['kind'] ?? 'other'}'),
        number: '${j['number'] ?? ''}',
        name: j['name'] as String?,
        points: j['points'] is num ? j['points'] as num : null,
        balanceMinor: j['balance_minor'] is num ? (j['balance_minor'] as num).toInt() : null,
        currency: '${j['currency'] ?? 'GBP'}',
        status: j['status'] as String?,
        expires: j['expires'] as String?,
        mine: mine,
      );

  final CardKind kind;
  final String number;
  final String? name;
  final num? points;
  final int? balanceMinor;
  final String currency;
  final String? status;
  final String? expires;

  /// Typed in on this phone, not from the venue.
  final bool mine;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'number': number,
        'name': ?name,
        'points': ?points,
        'balance_minor': ?balanceMinor,
        'currency': currency,
        'status': ?status,
        'expires': ?expires,
      };

  /// What the reader says the tag's id is, for an identify tap (who is it?).
  /// The number itself when it is shaped like a tag id (a staff card's swipe
  /// number of 8 digits is matched by the server as it is); else a steady
  /// 7-byte id made from the number, the same on every tap, so the card can be
  /// linked once in Go (Member sheet, Tap member card, Link) and found after.
  String get uid {
    final n = number.toUpperCase();
    if (uidShaped(n)) return n;
    final h = hashes.sha256.convert(utf8.encode('vesopa-sim:$number')).bytes;
    return ['04', for (final b in h.take(6)) b.toRadixString(16).padLeft(2, '0')].join().toUpperCase();
  }

  /// Whether a read job through the Vesopa server can carry the number itself.
  bool get numberPassesServer => uidShaped(number);

  String get subtitle {
    final parts = <String>[
      kindLabel(kind),
      if (name != null && name!.isNotEmpty) name!,
      if (points != null) '${points! % 1 == 0 ? points!.toInt() : points} pts',
      if (balanceMinor != null) money(balanceMinor!, currency),
      if (status != null && status != 'active') status!,
      if (expires != null) 'to $expires',
    ];
    return parts.join(' · ');
  }
}

String money(int minor, [String currency = 'GBP']) {
  final sign = switch (currency) { 'GBP' => '£', 'EUR' => '€', 'USD' => r'$', _ => '$currency ' };
  return '$sign${(minor / 100).toStringAsFixed(2)}';
}

/// A pretend bank card for a TEST payment. Only what the real reader may say:
/// scheme, last four, expiry, wallet; never a whole number.
class BankCard {
  const BankCard(this.title, {required this.scheme, required this.last4, required this.expiry, this.wallet = false, this.label, this.declines = false});
  final String title;
  final String scheme;
  final String last4;
  final String expiry;
  final bool wallet;
  final String? label;
  final bool declines;

  Map<String, Object> get json => {
        'scheme': scheme,
        'last4': last4,
        'expiry': expiry,
        if (wallet) 'wallet': true,
        'label': ?label,
      };
}

const bankCards = [
  BankCard('Visa •••• 0119', scheme: 'visa', last4: '0119', expiry: '12/29'),
  BankCard('Mastercard •••• 4444', scheme: 'mastercard', last4: '4444', expiry: '08/28'),
  BankCard('Google Pay (Visa •••• 4242)', scheme: 'visa', last4: '4242', expiry: '11/30', wallet: true, label: 'Google Pay'),
  BankCard('Apple Pay (Mastercard •••• 5100)', scheme: 'mastercard', last4: '5100', expiry: '03/29', wallet: true, label: 'Apple Pay'),
  BankCard('Amex •••• 0005', scheme: 'amex', last4: '0005', expiry: '06/27'),
  BankCard('Declined card (Visa •••• 0002)', scheme: 'visa', last4: '0002', expiry: '01/28', declines: true),
];

/// The venue's cards and the tester's own.
class CardBook {
  CardBook._();

  static const _mineKey = 'sim_my_cards';
  static const _venueKey = 'sim_venue_cards';

  static List<TestCard> venue = const [];
  static List<TestCard> mine = const [];
  static String? venueName;
  static Map<String, String> prefixes = const {};

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    mine = _decode(p.getString(_mineKey), mine: true);
    final raw = p.getString(_venueKey);
    if (raw != null) _takeVenue(jsonDecode(raw));
  }

  static List<TestCard> _decode(String? raw, {bool mine = false}) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [for (final c in jsonDecode(raw) as List) if (c is Map) TestCard.fromJson(Map<String, dynamic>.from(c), mine: mine)];
    } catch (_) {
      return const [];
    }
  }

  static void _takeVenue(Object? j) {
    if (j is! Map) return;
    venueName = j['venue'] as String?;
    prefixes = {
      if (j['prefixes'] is Map)
        for (final e in (j['prefixes'] as Map).entries) '${e.key}': '${e.value ?? ''}',
    };
    venue = [
      if (j['cards'] is List)
        for (final c in j['cards'] as List) if (c is Map) TestCard.fromJson(Map<String, dynamic>.from(c)),
    ];
  }

  /// The venue's cards from the Vesopa server. Null when it worked, else why not.
  static Future<String?> refresh(String server, String token) async {
    try {
      final res = await http
          .get(Uri.parse('$server/api/reader/test-cards'), headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      final j = res.body.isEmpty ? null : jsonDecode(res.body);
      if (res.statusCode != 200) {
        if (res.statusCode == 404) return 'The Vesopa server does not have the test card list yet (it needs the latest server update).';
        return j is Map && j['error'] is String ? j['error'] as String : 'The Vesopa server said ${res.statusCode}.';
      }
      _takeVenue(j);
      final p = await SharedPreferences.getInstance();
      await p.setString(_venueKey, res.body);
      return null;
    } catch (e) {
      return 'Could not reach the Vesopa server ($e).';
    }
  }

  static Future<void> addMine(TestCard c) async {
    mine = [c, ...mine.where((m) => m.number != c.number)];
    await _saveMine();
  }

  static Future<void> removeMine(String number) async {
    mine = [for (final m in mine) if (m.number != number) m];
    await _saveMine();
  }

  static Future<void> _saveMine() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_mineKey, jsonEncode([for (final m in mine) m.toJson()]));
  }

  /// The kind a number's prefix names in this venue (staff 9999, loyalty
  /// 9998, gift 9878 by default).
  static CardKind guess(String number) {
    final p = {'clerk': '9999', 'loyalty': '9998', 'gift': '9878', ...prefixes};
    bool has(String k) => (p[k] ?? '').isNotEmpty && number.startsWith(p[k]!);
    if (has('gym')) return CardKind.gym;
    if (has('membership')) return CardKind.membership;
    if (has('clerk')) return CardKind.staff;
    if (has('gift')) return CardKind.gift;
    if (has('loyalty')) return CardKind.loyalty;
    return CardKind.other;
  }
}
