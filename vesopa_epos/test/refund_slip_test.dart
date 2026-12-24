// Refund receipts (Teya certification, 2026-12-14): "Merchant prints refund via
// ePOS. Receipt printed from ePOS with refund success or fail state."
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_epos/payments/teya_receipt.dart';
import 'package:vesopa_epos/printing/receipt_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<String> slip({required String outcome, String? reference}) async {
    final builder = await ReceiptBuilder.create(paperWidthMm: 80);
    final bytes = builder.refundSlip(
      shopName: 'The Vesopa Kitchen',
      lines: const [(name: 'Lemonade', quantity: 1, minor: null)],
      totalMinor: 230,
      method: 'Card (Teya)',
      outcome: outcome,
      reference: reference,
      receiptRef: '070afb37',
      reason: 'Item returned',
      staff: 'Muzahid Islam',
      tillName: 'VesopaDeveloper',
      at: DateTime(2026, 12, 15, 0, 30),
    );
    return latin1.decode(bytes, allowInvalid: true);
  }

  test('an approved refund says so, with its reference, items and amount', () async {
    final text = await slip(outcome: 'REFUND APPROVED', reference: 'tr_01a278d3');
    for (final want in ['REFUND', 'Lemonade', 'REFUNDED', '2.30', 'Card (Teya)', 'tr_01a278d3',
      'REFUND APPROVED', '070afb37', 'Item returned', 'Muzahid Islam', 'VesopaDeveloper', '15/12/2026 00:30']) {
      expect(text, contains(want));
    }
  });

  test('a refund that did not go through says it was not taken', () async {
    final text = await slip(outcome: 'REFUND NOT TAKEN: Card declined');
    expect(text, contains('REFUND NOT TAKEN: Card declined'));
    expect(text, isNot(contains('REFUND APPROVED')));
  });

  test('on the card machine: a REFUND receipt in Teya\'s format with the outcome', () {
    final rows = teyaReceiptRows(
      venue: const TeyaReceiptVenue(name: 'The Vesopa Kitchen', footer: 'Reason: Item returned'),
      heading: 'REFUND',
      at: DateTime(2026, 12, 15),
      totalMinor: -230,
      reference: 'tr_01a278d3',
      outcome: 'REFUND APPROVED',
    );
    final text = jsonEncode(rows);
    expect(text, contains('"REFUND"'));
    expect(text, contains('-£2.30'));
    expect(text, contains('REFUND APPROVED'));
    expect(text, contains('tr_01a278d3'));
    expect(rows.every((r) => r.containsKey('rowType')), isTrue);
  });
}
