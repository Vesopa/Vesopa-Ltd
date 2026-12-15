import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_epos/payments/teya_provider.dart';
import 'package:vesopa_epos/payments/teya_receipt.dart';
import 'package:vesopa_epos/payments/teya_sdk.dart';

void main() {
  group('Teya pairing config', () {
    final json = {
      'enabled': false,
      'venue_teya': true,
      'environment': 'sandbox',
      'device_id': 'dev-1',
      'sdk': {
        'mode': 'pairing',
        'client_id': 'id',
        'client_secret': 'secret',
        'production': false,
        'windows': {'version': '1.10.0', 'url': 'https://cdn.teya.com/x.zip', 'thumbprint': 'abc'},
      },
      'sdk_link': {'state': 'paired', 'terminal_id': 't1', 'terminal_name': 'Bar', 'serial_number': 'S1'},
    };

    test('pairing mode is read and the SDK runs on Windows even with a store connected', () {
      final c = TeyaConfig.fromJson({...json, 'enabled': true});
      expect(c.sdk!.pairing, isTrue);
      expect(c.sdk!.thumbprint, 'ABC');
      expect(c.useSdk, Platform.isWindows);
      expect(c.venueTeya, isTrue);
      expect(c.deviceId, 'dev-1');
      expect(c.sdkLink!.paired, isTrue);
      expect(c.sdkLink!.terminalName, 'Bar');
    });

    test('a sign-in SDK block keeps the old rule: only without a connected store', () {
      final sdk = {...(json['sdk'] as Map), 'mode': 'login'};
      final c = TeyaConfig.fromJson({...json, 'enabled': true, 'sdk': sdk});
      expect(c.sdk!.pairing, isFalse);
      expect(c.useSdk, isFalse);
    });

    test('an unpaired link is not paired', () {
      expect(TeyaSdkLink.fromJson({'state': 'unpaired'})!.paired, isFalse);
      expect(TeyaSdkLink.fromJson({'state': 'paired'})!.paired, isFalse);
      expect(TeyaSdkLink.fromJson(null), isNull);
    });

    test('no sdk block when the secret is missing', () {
      final sdk = {...(json['sdk'] as Map), 'client_secret': ''};
      expect(TeyaSdkInfo.fromJson(sdk), isNull);
    });
  });

  group('Teya card machine receipt', () {
    const venue = TeyaReceiptVenue(
      name: 'The Vesopa Kitchen',
      addressLines: ['1 High Street', '', 'Swansea SA1 1AA'],
      phone: '01792 000000',
      vatNumber: 'GB123456789',
      companyNumber: '01234567',
      footer: 'See you soon',
    );

    List<Map<String, dynamic>> build({int items = 2, TeyaReceiptInfo? card}) => teyaReceiptRows(
          venue: venue,
          heading: 'CUSTOMER RECEIPT',
          at: DateTime(2026, 12, 11, 14, 5),
          lines: [for (var i = 0; i < items; i++) TeyaReceiptLine('Item $i', 1, 250)],
          subtotalMinor: 500,
          vatMinor: 83,
          totalMinor: 600,
          tipMinor: 100,
          card: card,
          reference: 'tr_123',
          outcome: 'APPROVED',
          clerk: 'Sam',
          tillName: 'Till 1',
        );

    Iterable<String> texts(List<Map<String, dynamic>> rows) sync* {
      for (final r in rows) {
        if (r['rowType'] == 'item') {
          final e = r['item'] as Map;
          if (e['elementType'] == 'text') yield e['text'] as String;
        } else if (r['rowType'] == 'items') {
          for (final e in r['items'] as List) {
            yield (e as Map)['text'] as String;
          }
        } else if (r['rowType'] == 'table') {
          for (final row in r['rows'] as List) {
            for (final c in (row as Map)['cells'] as List) {
              yield (c as Map)['text'] as String;
            }
          }
        }
      }
    }

    // Teya's printCustomTemplate shape (docs.teya.com/epos-sdk/poslink/windows/
    // print-receipts and api-reference): rowType on rows, elementType on
    // elements, plain Text (text, bold, align) in table cells and headers.
    void expectTeyaShape(List<Map<String, dynamic>> rows) {
      const rowTypes = {'item', 'items', 'spacer', 'divider', 'table'};
      const textKeys = {'text', 'bold', 'align'};
      void element(Object? e) {
        final m = e as Map;
        expect(m.containsKey('type'), isFalse, reason: 'Teya reads elementType, not type: $m');
        switch (m['elementType']) {
          case 'text':
            expect(m['text'], isA<String>());
            expect(m.keys.toSet().difference({'elementType', ...textKeys}), isEmpty, reason: '$m');
          case 'image':
            expect(m['imageFullPath'], isA<String>());
          case 'qrCode':
            expect(m['url'], isA<String>());
          default:
            fail('unknown elementType: $m');
        }
      }

      void plainText(Object? t) {
        final m = t as Map;
        expect(m['text'], isA<String>());
        expect(m.keys.toSet().difference(textKeys), isEmpty, reason: 'a table cell is plain Text: $m');
      }

      for (final r in rows) {
        expect(r.containsKey('type'), isFalse, reason: 'Teya reads rowType, not type: $r');
        expect(rowTypes, contains(r['rowType']), reason: '$r');
        switch (r['rowType']) {
          case 'item':
            element(r['item']);
          case 'items':
            final items = r['items'] as List;
            expect(items.length, inInclusiveRange(1, 10));
            items.forEach(element);
          case 'table':
            final headers = r['headerCells'] as List;
            expect(headers.length, inInclusiveRange(1, 10));
            for (final h in headers) {
              plainText((h as Map)['element']);
              expect(h['weight'], isA<double>());
            }
            for (final row in r['rows'] as List) {
              final cells = (row as Map)['cells'] as List;
              expect(cells.length, headers.length);
              cells.forEach(plainText);
            }
        }
      }
    }

    test("matches Teya's printCustomTemplate JSON", () {
      final rows = build(card: const TeyaReceiptInfo(cardType: 'visa', cardLast4: '4242', authCode: 'A1', lines: ['MID 1']));
      expectTeyaShape(rows);
      final withLogo = teyaReceiptRows(
        venue: const TeyaReceiptVenue(name: 'V', logoPath: r'C:\logo.png'),
        heading: 'REFUND',
        at: DateTime(2026, 12, 14),
        totalMinor: -500,
      );
      expectTeyaShape(withLogo);
      expect(withLogo.first, {
        'rowType': 'item',
        'item': {'elementType': 'image', 'imageFullPath': r'C:\logo.png', 'align': 'CENTER'},
      });
      // Item names reach the table cells.
      expect(texts(rows), containsAll(['Item 0', 'Item 1', '£2.50']));
    });

    test('carries the venue, the sale, the card and Vesopa', () {
      final rows = build(card: const TeyaReceiptInfo(cardType: 'visa', cardLast4: '4242', authCode: 'A1', lines: ['MID 1', 'TID 2']));
      final t = texts(rows).toList();
      expect(t, containsAll(['The Vesopa Kitchen', '1 High Street', 'Swansea SA1 1AA', 'Tel 01792 000000',
        'VAT No. GB123456789', 'Company No. 01234567', 'CUSTOMER RECEIPT', 'Served by Sam', 'TOTAL', '£6.00',
        'Tip', '£1.00', 'VISA', '**** 4242', 'A1', 'tr_123', 'MID 1', 'TID 2', 'See you soon', vesopaReceiptBrand]));
      expect(t.any((x) => x.contains(vesopaReceiptCompany)), isTrue);
      // Teya: text is never empty.
      expect(t.every((x) => x.trim().isNotEmpty), isTrue);
      // The items table has as many cells per row as headers.
      final table = rows.firstWhere((r) => r['rowType'] == 'table');
      final headers = (table['headerCells'] as List).length;
      for (final r in table['rows'] as List) {
        expect(((r as Map)['cells'] as List).length, headers);
      }
    });

    test('stays within Teya limits: 150 rows, 250 KB', () {
      final rows = build(items: 400, card: TeyaReceiptInfo(lines: [for (var i = 0; i < 100; i++) 'line $i']));
      expect(rows.length, lessThanOrEqualTo(150));
      expect(utf8.encode(jsonEncode({'rows': rows})).length, lessThan(250 * 1024));
      final table = rows.firstWhere((r) => r['rowType'] == 'table');
      expect((table['rows'] as List).length, lessThanOrEqualTo(90));
    });

    test('receipt text from Teya is split into lines either way it comes', () {
      expect(teyaReceiptLines('A\r\nB\nC'), ['A', 'B', 'C']);
      expect(teyaReceiptLines(['x', 'y']), ['x', 'y']);
      expect(teyaReceiptLines(null), isEmpty);
    });
  });
}
