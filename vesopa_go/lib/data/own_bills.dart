/// The open bills this device holds, kept on it: they lived in memory only, so
/// after Go was closed or updated a table it had open looked free on it while
/// the tills showed it as held (2026-12-25).
///
/// Everything on a bill is kept, also what the venue's shared plan does not
/// carry: what was paid on it, the member, a discount, courses held back. One
/// list for each venue, so a device that changes venue leaves its tables there.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// What the back office has been told of one bill.
class BillMark {
  BillMark({this.rev, this.unsent = true, this.claimedAt});

  /// The number the back office gave its last save here; null: it has none.
  int? rev;

  /// Changed since: what is here is newer than what is there.
  bool unsent;

  /// When this device took it over from another till.
  DateTime? claimedAt;
}

class OwnBills {
  OwnBills(this.office);

  /// The venue they are open at, '' for none.
  final String office;
  final bills = <String, Bill>{};
  final marks = <String, BillMark>{};

  /// Bills paid or closed here, and whether the back office took that: one it
  /// did not hear of is still on the plan as ours, and must not come back.
  final closed = <String, bool>{};
  static const _keepClosed = 200;

  String get _key => 'vesopa_go_bills@$office';
  String? _last;
  Future<void> _written = Future.value();

  static Future<OwnBills> load(String office) async {
    final own = OwnBills(office);
    try {
      final raw = (await SharedPreferences.getInstance()).getString(own._key);
      if (raw == null) return own;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in j['bills'] as List) {
        try {
          final m = Map<String, dynamic>.from(e as Map);
          final bill = billFromJson(Map<String, dynamic>.from(m['bill'] as Map));
          if (_walkedAway(bill)) continue;
          own.bills[bill.id] = bill;
          own.marks[bill.id] = BillMark(
            rev: (m['rev'] as num?)?.toInt(),
            unsent: m['unsent'] == true,
            claimedAt: DateTime.tryParse('${m['claimed'] ?? ''}'),
          );
        } catch (_) {
          // One that will not read must not cost the others.
        }
      }
      own.closed.addAll({for (final e in (j['closed'] as Map).entries) '${e.key}': e.value == true});
      own._last = raw;
    } catch (_) {}
    return own;
  }

  /// A counter sale left on the screen before the device was put away for the
  /// night, with nothing paid on it: not for the next day's first customer.
  /// Beside tills it is still on the venue's plan, and comes back from there.
  static bool _walkedAway(Bill b) =>
      b.tableId == null && b.tenders.isEmpty && b.openedAt != null && DateTime.now().difference(b.openedAt!) > const Duration(hours: 12);

  /// Keep [now], the bills this device holds. Written only when it changed;
  /// done once it is on the device.
  Future<void> save(Iterable<Bill> now) {
    bills
      ..clear()
      // A sale nobody has rung anything on yet is not worth coming back to.
      ..addAll({for (final b in now) if (b.tableId != null || b.lines.isNotEmpty || b.tenders.isNotEmpty) b.id: b});
    marks.removeWhere((id, _) => !bills.containsKey(id));
    while (closed.length > _keepClosed) {
      closed.remove(closed.keys.first);
    }
    final raw = jsonEncode({
      'bills': [
        for (final b in bills.values)
          {
            'bill': billToJson(b),
            'rev': ?marks[b.id]?.rev,
            if (marks[b.id]?.unsent ?? true) 'unsent': true,
            'claimed': ?marks[b.id]?.claimedAt?.toIso8601String(),
          },
      ],
      'closed': closed,
    });
    if (raw == _last) return _written;
    _last = raw;
    return _written = _write(raw);
  }

  Future<void> _write(String raw) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, raw);
    } catch (_) {
      // a full or locked store: the bill is still in memory and on the plan
    }
  }
}

Map<String, Object?> billToJson(Bill b) => {
      'id': b.id,
      'name': b.name,
      'table': ?b.tableId,
      'no': ?b.tableNumber,
      'room': ?b.roomId,
      'covers': b.covers,
      'lines': [
        for (final l in b.lines)
          {
            'id': l.id,
            'product': _productToJson(l.product),
            'qty': l.quantity,
            if (l.choices.isNotEmpty) 'choices': [for (final c in l.choices) {'name': c.name, 'price': c.priceMinor, 'plu': ?c.plu}],
            if (l.note.isNotEmpty) 'note': l.note,
            if (l.seat > 0) 'seat': l.seat,
            if (l.sent) 'sent': true,
            if (l.held) 'held': true,
            if (l.paidQuantity > 0) 'paid': l.paidQuantity,
            'by': l.addedBy,
            'at': ?l.addedAt?.toIso8601String(),
          },
      ],
      'tenders': [
        for (final t in b.tenders)
          {
            'id': t.id, 'amount': t.amountMinor, 'tip': t.tipMinor, 'kind': t.kind, 'at': t.at.toIso8601String(), 'clerk': t.clerk, 'ref': ?t.reference,
            if (t.items.isNotEmpty) 'items': t.items,
            'back': ?t.back?.toJson(),
          },
      ],
      'voids': [
        for (final v in b.voids)
          {'name': v.name, 'qty': v.quantity, 'amount': v.amountMinor, 'reason': v.reason, 'by': v.by, 'approved': v.approvedBy},
      ],
      'tickets': b.tickets,
      'clerk': b.clerk,
      'staff': ?b.staffId,
      'service': b.serviceChargePercent,
      'opened': ?b.openedAt?.toIso8601String(),
      if (b.member != null) 'member': _memberToJson(b.member!),
      'voucher': ?b.voucherCode,
      'voucher_minor': b.voucherMinor,
      'discount': b.discountPercent,
      'discount_minor': b.discountFixedMinor,
      'discount_why': b.discountReason,
    };

Bill billFromJson(Map<String, dynamic> j) {
  Iterable<Map<String, dynamic>> all(String key) => [for (final e in j[key] as List? ?? const []) Map<String, dynamic>.from(e as Map)];
  return Bill(
    id: '${j['id']}',
    name: '${j['name']}',
    tableId: j['table'] as String?,
    tableNumber: _int(j['no']),
    roomId: _int(j['room']),
    covers: _int(j['covers']) ?? 0,
    lines: [
      for (final l in all('lines'))
        BillLine(
          id: '${l['id']}',
          product: _productFromJson(Map<String, dynamic>.from(l['product'] as Map)),
          quantity: _int(l['qty']) ?? 1,
          choices: [for (final c in l['choices'] as List? ?? const []) Choice('${(c as Map)['name']}', _int(c['price']) ?? 0, _int(c['plu']))],
          note: '${l['note'] ?? ''}',
          seat: _int(l['seat']) ?? 0,
          sent: l['sent'] == true,
          held: l['held'] == true,
          paidQuantity: _int(l['paid']) ?? 0,
          addedBy: '${l['by'] ?? ''}',
          addedAt: DateTime.tryParse('${l['at'] ?? ''}'),
        ),
    ],
    tenders: [
      for (final t in all('tenders'))
        Tender(
          id: '${t['id']}',
          amountMinor: _int(t['amount'])!,
          tipMinor: _int(t['tip']) ?? 0,
          kind: '${t['kind']}',
          at: DateTime.parse('${t['at']}'),
          clerk: '${t['clerk'] ?? ''}',
          reference: t['ref'] as String?,
          items: {for (final e in (t['items'] as Map? ?? const {}).entries) '${e.key}': _int(e.value) ?? 0},
          back: t['back'] is Map ? GivingBack.fromJson(Map<String, dynamic>.from(t['back'] as Map)) : null,
        ),
    ],
    voids: [
      for (final v in all('voids'))
        VoidRecord(name: '${v['name']}', quantity: _int(v['qty']) ?? 1, amountMinor: _int(v['amount']) ?? 0, reason: '${v['reason']}', by: '${v['by']}', approvedBy: '${v['approved']}'),
    ],
    tickets: [for (final t in j['tickets'] as List? ?? const []) '$t'],
    clerk: '${j['clerk'] ?? ''}',
    staffId: _int(j['staff']),
    serviceChargePercent: (j['service'] as num?)?.toDouble() ?? 0,
    openedAt: DateTime.tryParse('${j['opened'] ?? ''}'),
    member: j['member'] is Map ? Member.fromJson(Map<String, dynamic>.from(j['member'] as Map)) : null,
    voucherCode: j['voucher'] as String?,
    voucherMinor: _int(j['voucher_minor']) ?? 0,
    discountPercent: (j['discount'] as num?)?.toDouble() ?? 0,
    discountFixedMinor: _int(j['discount_minor']) ?? 0,
    discountReason: '${j['discount_why'] ?? ''}',
  );
}

int? _int(Object? v) => (v as num?)?.toInt();

/// As it was sold: the price on the bill stays, whatever the menu says since.
Map<String, Object?> _productToJson(Product p) => {
      'id': p.id,
      'name': p.name,
      'price': p.priceMinor,
      'category': p.category,
      if (p.allergens.isNotEmpty) 'allergens': p.allergens,
      'plu': ?p.plu,
      'tax': p.taxPercent,
      if (p.stations.isNotEmpty) 'stations': p.stations,
      if (p.course > 0) 'course': p.course,
      if (p.imageUrl.isNotEmpty) 'image': p.imageUrl,
    };

Product _productFromJson(Map<String, dynamic> j) => Product(
      id: '${j['id']}',
      name: '${j['name']}',
      priceMinor: _int(j['price']) ?? 0,
      category: '${j['category'] ?? ''}',
      allergens: [for (final a in j['allergens'] as List? ?? const []) '$a'],
      plu: _int(j['plu']),
      taxPercent: (j['tax'] as num?)?.toDouble() ?? 0,
      stations: [for (final s in j['stations'] as List? ?? const []) '$s'],
      course: _int(j['course']) ?? 0,
      imageUrl: '${j['image'] ?? ''}',
    );

/// In the back office's own words, for [Member.fromJson].
Map<String, Object?> _memberToJson(Member m) => {
      'id': m.id,
      'name': m.name,
      'member_number': m.number,
      'card_number': m.cardNumber,
      'points_balance': m.pointsBalance,
      'discount_type': m.discountType,
      'discount_value': m.discountValue,
      'tier_multiplier': m.multiplier,
      'membership_expiry': ?m.expiry?.toIso8601String(),
      'scheme_name': m.schemeName,
      'photo_url': m.photo,
      'settings': {
        'earn_points': m.earns,
        'points_per_pound': m.pointsPerPound,
        'min_spend_minor': m.minSpendMinor,
        'point_value_minor': m.pointValueMinor,
        if (m.stamps > 0) ...{'earn_mode': 'stamps', 'stamps_per_visit': m.stamps},
      },
    };
