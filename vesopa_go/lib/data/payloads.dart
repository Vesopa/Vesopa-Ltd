/// A bill in the shapes the back office already understands, so a phone's
/// bill, ticket and sale are the same rows as a till's:
///
///   open bill   POST /till/open-bills   (vesopa_epos/lib/data/bill_sync.dart)
///   ticket      POST /till/kitchen/tickets (kitchen_screens.dart KitchenTicket)
///   sale        POST /till/orders       (src/sales.js recordSale)
///   void        POST /till/voids        (order_repository.dart voidLines)
library;

import 'dart:math' show max, min;

import 'package:uuid/uuid.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'models.dart';

/// Paid with a test card, so no money came in: Stripe's sandbox on the Vesopa
/// Reader, or the pretend Tap to Pay (pay_page.dart). Only a card payment that
/// says so itself: anything else is money.
bool isTestTender(Tender t) => (t.kind == 'machine' || t.kind == 'tap') && (t.reference ?? '').startsWith('test:');

/// How much of [bill] test cards paid, and never more than it comes to (items
/// can come off after a part of it was paid). Nothing in a [practice] venue,
/// where a pretend payment is meant to count.
int testMinorOf(Bill bill, {bool practice = false}) =>
    practice ? 0 : min(bill.tenders.where(isTestTender).fold(0, (s, t) => s + t.amountMinor), max(0, bill.totalMinor));

/// The whole of [bill] paid with test cards: not a sale at all.
bool isTestSale(Bill bill, {bool practice = false}) => !practice && bill.tenders.isNotEmpty && bill.tenders.every(isTestTender);

/// What the back office's columns hold: one letter more and it refuses the lot.
String _clip(String v, int most) => v.length <= most ? v : '${v.substring(0, most - 3)}...';

/// The lines as the till sends them: a dish, then each chosen modifier as
/// a line of its own at its own price.
List<Map<String, Object?>> _lines(Bill bill) => [
      for (final l in bill.lines) ...[
        {
          'id': l.id,
          'plu_id': l.product.plu,
          'name': l.product.name,
          'quantity': l.quantity,
          'unit_price_minor': l.product.priceMinor,
          'tax_percentage': l.product.taxPercent,
          if (l.note.isNotEmpty) 'note': l.note,
          'added_by': l.addedBy,
          'added_at': l.addedAt?.toUtc().toIso8601String(),
          if (l.sent) 'kitchen_printed_at': (l.addedAt ?? DateTime.now()).toUtc().toIso8601String(),
          if (l.seat > 0) 'seat': l.seat,
        },
        for (final (i, c) in l.choices.indexed)
          {
            'id': '${l.id}-m$i',
            'plu_id': c.plu,
            'name': c.name,
            'quantity': l.quantity,
            'unit_price_minor': c.priceMinor,
            'tax_percentage': l.product.taxPercent,
            'is_modifier': true,
            'parent_line_id': l.id,
          },
      ],
    ];

/// A bill for the venue's shared plan.
Map<String, Object?> openBillPayload(Bill bill, {required String terminal}) => {
      'id': bill.id,
      'terminal': terminal,
      'table_number': bill.tableNumber,
      'room_id': bill.roomId,
      'covers': bill.covers,
      'staff_id': bill.staffId,
      'clerk_name': bill.clerk,
      'status': 'open',
      'total_minor': bill.totalMinor,
      'line_count': bill.lines.length,
      'payload': {
        'id': bill.id,
        'status': 'open',
        'name': bill.name,
        'table_number': bill.tableNumber,
        'room_id': bill.roomId,
        'covers': bill.covers,
        'staff_id': bill.staffId,
        'staff_name': bill.clerk,
        'subtotal_minor': bill.subtotalMinor,
        'total_minor': bill.totalMinor,
        'service_percent': bill.serviceChargePercent,
        'lines': _lines(bill),
        // Whoever takes the table over asks only for what is still owed
        // (vesopa_epos bill_sync.dart reads the same).
        if (bill.tenders.isNotEmpty)
          'payments': [
            for (final t in bill.tenders) {'id': t.id, 'kind': t.kind, 'taken_at': t.at.toUtc().toIso8601String(), ..._payment(t)},
          ],
      },
    };

/// A payment as the till sends one.
Map<String, Object?> _payment(Tender t) => {
      // The till's tender methods: cash, card, giftcard, deposit, points.
      'method': switch (t.kind) {
        'cash' || 'giftcard' || 'deposit' || 'points' || 'voucher' => t.kind,
        _ => 'card',
      },
      'amount_minor': t.amountMinor,
      'gratuity_minor': t.tipMinor,
      'reference': t.reference,
      'entry_mode': switch (t.kind) { 'tap' => 'contactless', 'machine' => 'terminal', 'qr' => 'online', _ => null },
    };

/// The kitchen ticket for [lines] (the ones being sent now), or null when
/// none of them is made at a station.
Map<String, Object?>? kitchenTicket(Bill bill, List<BillLine> lines, {required String id, required String office, String? roomName, String kind = 'sale', String? terminal}) {
  final out = <Map<String, Object?>>[];
  for (final l in lines) {
    if (l.product.stations.isEmpty) continue;
    out.add({
      'id': l.id,
      'quantity': l.quantity,
      'name': l.product.name + (l.seat > 0 ? ' (seat ${l.seat})' : ''),
      if (l.product.plu != null) 'plu_id': l.product.plu,
      if (l.note.isNotEmpty) 'note': l.note,
      'stations': l.product.stations.join(','),
    });
    for (final (i, c) in l.choices.indexed) {
      // A UUID made from the line and the choice: the same every time it is
      // sent, and 36 characters, as the kitchen's column holds ("<id>-m0"
      // was 39, and lost the whole ticket, 2026-11-02).
      out.add({'id': const Uuid().v5(Namespace.oid.value, '${l.id}-m$i'), 'quantity': l.quantity, 'name': c.name, 'is_modifier': true, 'stations': l.product.stations.join(',')});
    }
  }
  if (out.isEmpty) return null;
  return {
    'id': id,
    'office': office,
    'order_id': bill.id,
    'kind': kind,
    // A phone has no kitchen printer: this asks a till to print it (kitchen_prints.js).
    'source': 'go',
    'placed_at': DateTime.now().toUtc().toIso8601String(),
    if (bill.tableNumber != null) 'table_number': bill.tableNumber,
    'room_name': ?roomName,
    'staff_name': bill.clerk,
    if (bill.covers > 0) 'covers': bill.covers,
    'note': bill.tableNumber == null ? bill.name : null,
    // This device's name, so the kitchens for its site get it (2026-11-04).
    'terminal': ?terminal,
    'lines': out,
  };
}

/// A void for the back office's void log, as the till records one: whose it was
/// (their PIN, which the log finds the name by), who approved it, why, what and
/// how much.
Map<String, Object?> voidPayload(String orderId,
        {required String id, required String? office, required String terminal, required String reason, required String items, required String scope, required int amountMinor, int givenBackMinor = 0, Clerk? by, String approvedBy = ''}) =>
    {
      'id': id,
      'office': office,
      'order_id': orderId,
      if (by != null && by.pin.isNotEmpty) 'clerk_pin': by.pin,
      'reason': _clip(reason, 255),
      // A long bill is cut short in its items, never in who approved it.
      'items': approvedBy.isEmpty ? _clip(items, 500) : tr('{0} (approved by {1})', [_clip(items, 500 - tr('{0} (approved by {1})', ['', approvedBy]).length), approvedBy]),
      'scope': scope,
      'amount_minor': amountMinor,
      // A payment given back takes nothing off the bill: the money, for the notice.
      if (givenBackMinor > 0) 'given_back_minor': givenBackMinor,
      'voided_at': DateTime.now().toUtc().toIso8601String(),
      'terminal': terminal,
    };

/// The finished sale, once every penny is in.
///
/// One paid with a test card is marked as training, which every back office
/// takes and files nowhere (training.js). Where a test card paid a part, that
/// part comes off like a discount, so the takings are the money that came in.
Map<String, Object?> salePayload(Bill bill, {required String office, required String terminal, String? clerkPin, bool practice = false}) {
  final test = isTestSale(bill, practice: practice);
  final off = test ? 0 : testMinorOf(bill, practice: practice);
  final tenders = off > 0 ? [for (final t in bill.tenders) if (!isTestTender(t)) t] : bill.tenders;
  final tips = tenders.fold(0, (s, t) => s + t.tipMinor);
  final notes = [
    if (off > 0) tr('Test card payment {0}: no money was taken', [money(off)]),
    for (final v in bill.voids) '$v',
  ].join('\n');
  return {
    'id': bill.id,
    if (test) 'training': true,
    'email': office,
    'terminal': terminal,
    'table_number': bill.tableNumber,
    'room_id': bill.roomId,
    'covers': bill.covers > 0 ? bill.covers : null,
    'clerk_pin': clerkPin,
    'clerk_name': bill.clerk,
    'staff_id': bill.staffId,
    'customer_name': bill.member?.name ?? (bill.tableNumber == null ? bill.name : null),
    'customer_id': bill.member?.id,
    // The member's points, by the till's own rule, on what they actually spent.
    'points_earned': test ? 0 : bill.member?.pointsFor(earningMinor(bill, practice: practice)) ?? 0,
    'voucher_code': bill.voucherCode,
    'voucher_minor': bill.voucherMinor,
    'subtotal_minor': bill.subtotalMinor,
    // The voucher has its own field; this is the deals', the member's and the
    // clerk's: what the till files as discount (everything taken off but the voucher).
    'discount_minor': (bill.dealMinor + bill.memberDiscountMinor + bill.manualDiscountMinor).clamp(0, bill.subtotalMinor) + off,
    if (bill.discountReason.isNotEmpty) 'discount_reason': bill.discountReason,
    'tax_minor': 0,
    'service_minor': bill.serviceMinor,
    'total_minor': bill.totalMinor - off,
    'gratuity_minor': tips,
    'notes': notes.isEmpty ? null : _clip(notes, 500),
    'closed_at': DateTime.now().toUtc().toIso8601String(),
    'lines': _lines(bill),
    'payments': [for (final t in tenders) _payment(t)],
  };
}

/// What of [bill] earns points: what was really paid, less the service.
int earningMinor(Bill bill, {bool practice = false}) {
  final spent = bill.totalMinor - bill.serviceMinor - testMinorOf(bill, practice: practice);
  return spent < 0 ? 0 : spent;
}
