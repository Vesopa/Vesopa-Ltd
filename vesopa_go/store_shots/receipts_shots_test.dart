// Pictures of the receipts: the list and its paper on an iPad either way up and
// on a phone, with a week of sales since the last End of day; and the back
// office's own PDF beside the drawing that stands in for it.
//
//   FLUTTER_ROOT=<sdk> flutter test store_shots/receipts_shots_test.dart
//
// The PDF is the real one: vesopa_server's receipt_pdf.js, by node, turned into
// a picture by pdftoppm. Without those two the stand-in is shown throughout.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/receipt_paper.dart';
import 'package:vesopa_go/counter/ui/receipt_view.dart';
import 'package:vesopa_go/counter/ui/sales_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/theme.dart';

import 'shots.dart';

const _branding = {
  'venue_name': 'The Vesopa Kitchen',
  'address_line1': '12 Wind Street',
  'city': 'Swansea',
  'postcode': 'SA1 1DP',
  'phone': '01792 000000',
  'website': 'vesopakitchen.example',
  'vat_number': 'GB000000000',
  'footer_message': 'Diolch! Thank you.',
  'footer_note': 'Open every day from nine',
};

final _now = DateTime.now();
DateTime _at(int daysAgo, int h, int m) => DateTime(_now.year, _now.month, _now.day - daysAgo, h, m);

const _menu = [
  ('Flat white', 320, 'Coffee', 20.0),
  ('Toastie', 850, 'Food', 20.0),
  ('Welsh cakes', 325, 'Food', 0.0),
  ('Pint of Carling', 520, 'Bar', 20.0),
  ('Fish and chips', 1450, 'Food', 20.0),
];

SaleRecord _sale(int number, DateTime at, {String place = '', String customer = '', String kind = 'tap', String clerk = 'Meirion Hughes', List<(int, int)> items = const [(0, 2), (1, 1)], int off = 0, List<Refund> refunds = const []}) {
  final lines = [
    for (final (i, q) in items)
      SoldLine(name: _menu[i].$1, category: _menu[i].$3, quantity: q, totalMinor: _menu[i].$2 * q, detail: i == 0 ? 'Oat milk' : '', taxPercent: _menu[i].$4, parts: i == 0 ? 2 : 1),
  ];
  final sum = lines.fold(0, (n, l) => n + l.totalMinor);
  return SaleRecord(
    id: '${(0x1d5f6700 + number).toRadixString(16)}-aaaa-4bbb-8ccc-1234567890ab',
    number: number,
    at: at,
    clerk: clerk,
    lines: lines,
    subtotalMinor: sum,
    discountMinor: off,
    totalMinor: sum - off,
    payments: [Paid(kind: kind, amountMinor: sum - off, reference: kind == 'cash' ? null : '6f1c2b3a-1111-4222-8333-444455556666')],
    refunds: refunds,
    place: place,
    customer: customer,
  );
}

List<SaleRecord> get _week => [
      _sale(47, _at(0, 0, 41), place: 'Table 7', items: const [(0, 2), (1, 1), (2, 3)], refunds: [
        Refund(id: 'r', amountMinor: 640, kind: 'card', reason: 'Wrong item: 2× Flat white', by: 'Meirion Hughes', at: _at(0, 0, 55), lines: const {0: 2}),
      ]),
      _sale(46, _at(0, 0, 32), kind: 'cash', clerk: 'Sian Rees', items: const [(3, 2)]),
      _sale(45, _at(0, 0, 18), place: 'Table 2', kind: 'qr', items: const [(4, 4), (3, 3)], off: 500),
      _sale(44, _at(1, 21, 14), place: 'Table 11', items: const [(4, 2), (3, 2)]),
      _sale(43, _at(1, 18, 2), customer: 'Rhys (takeaway)', clerk: 'Sian Rees', items: const [(1, 2)]),
      _sale(42, _at(1, 12, 30), kind: 'cash', items: const [(0, 1), (2, 1)]),
      _sale(41, _at(4, 19, 47), place: 'Table 4', items: const [(4, 5)]),
      _sale(40, _at(4, 13, 5), kind: 'cash', clerk: 'Sian Rees', items: const [(0, 3)]),
      _sale(39, _at(6, 20, 20), place: 'Table 9', items: const [(3, 6)]),
    ];

/// The real PDF of [s], made and turned into a picture before the page asks.
class _Made {
  _Made(this.pdf, this.picture);
  final Uint8List pdf;
  final PdfRaster picture;
}

Future<_Made?> _make(SaleRecord s, {bool reprint = false}) async {
  if (!File('../vesopa_server/node_modules/pdfkit/package.json').existsSync()) return null;
  final dir = Directory.systemTemp.createTempSync('go-receipt');
  try {
    final body = {
      'order': {
        'id': s.id,
        'closed_at': s.at.toUtc().toIso8601String(),
        'table_number': s.place.startsWith('Table ') ? s.place.substring(6) : null,
        'clerk_name': s.clerk,
        'customer_name': s.customer,
        'total_minor': s.totalMinor,
        'discount_minor': s.discountMinor,
      },
      'lines': [
        for (final l in s.lines) ...[
          {'name': l.name, 'quantity': l.quantity, 'unit_price_minor': l.totalMinor ~/ l.quantity, 'tax_percentage': l.taxPercent},
          if (l.detail.isNotEmpty) {'name': l.detail, 'quantity': l.quantity, 'unit_price_minor': 0, 'tax_percentage': l.taxPercent, 'is_modifier': 1},
        ],
      ],
      'payments': [for (final p in s.payments) {'method': p.kind == 'cash' ? 'cash' : 'card', 'amount_minor': p.amountMinor}],
      'status': {
        'status': s.refundedMinor == 0 ? 'paid' : (s.refundableMinor > 0 ? 'part_refunded' : 'refunded'),
        'refunded_minor': s.refundedMinor,
        'refunds': [for (final r in s.refunds) {'amount_minor': r.amountMinor, 'at': r.at.toUtc().toIso8601String(), 'reason': r.reason, 'staff_name': r.by}],
      },
    };
    File('${dir.path}/r.json').writeAsStringSync(jsonEncode({'r': body, 'b': _branding}));
    final node = await Process.run('node', [
      '-e',
      "const f=require('fs');const {r,b}=JSON.parse(f.readFileSync(process.argv[1]+'/r.json'));"
          "require('../vesopa_server/src/receipt_pdf').receiptPdf(r,'',{branding:b,reprint:$reprint,logo:null}).then(p=>f.writeFileSync(process.argv[1]+'/r.pdf',p))",
      dir.path,
    ]);
    if (node.exitCode != 0) throw StateError('${node.stderr}');
    final ppm = await Process.run('pdftoppm', ['-png', '-singlefile', '-r', '362', '${dir.path}/r.pdf', '${dir.path}/r']);
    if (ppm.exitCode != 0) throw StateError('${ppm.stderr}');
    final codec = await ui.instantiateImageCodec(File('${dir.path}/r.png').readAsBytesSync());
    final image = (await codec.getNextFrame()).image;
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    return _Made(File('${dir.path}/r.pdf').readAsBytesSync(), PdfRaster(image.width, image.height, bytes.buffer.asUint8List()));
  } on ProcessException {
    return null; // no node or no pdftoppm here
  } finally {
    dir.deleteSync(recursive: true);
  }
}

class _Pictures extends PdfPictures {
  const _Pictures(this.made);
  final Map<String, _Made> made;
  @override
  Future<bool> can() async => true;
  @override
  Future<PdfRaster?> page(Uint8List pdf, double dpi) async => made.values.where((m) => identical(m.pdf, pdf)).firstOrNull?.picture;
}

class _Api extends TapApi {
  _Api(this.made);
  final Map<String, _Made> made;

  @override
  Future<List<dynamic>> receipts({required DateTime from, required DateTime to, int limit = 200}) async => [
        for (final (id, minor, at, who, n) in [
          ('c0ffee00-0000-4000-8000-000000000002', 8810, _at(0, 0, 39), 'Sian Rees', 9),
          ('a1b2c3d4-0000-4000-8000-000000000001', 690, _at(0, 0, 12), 'Gwen Price', 2),
        ])
          {'id': id, 'table_number': n == 9 ? 12 : null, 'total_minor': minor, 'closed_at': at.toUtc().toIso8601String(), 'methods': [n == 9 ? 'card' : 'cash'], 'refunded_minor': 0, 'clerk_name': who, 'terminal': 'Main till', 'items': n},
      ];

  @override
  Future<Map<String, dynamic>> receipt(String id) async {
    if (made.isEmpty) throw const TapApiError(404, 'No such receipt'); // not sent yet
    final s = _week.firstWhere((s) => s.id == id, orElse: () => throw const TapApiError(404, 'No such receipt'));
    return {
      'order': {'id': id, 'total_minor': s.totalMinor, 'closed_at': s.at.toUtc().toIso8601String()},
      'lines': const [],
      'payments': const [],
      'status': {
        'refunded_minor': s.refundedMinor,
        'refunds': [for (final r in s.refunds) {'id': r.id, 'amount_minor': r.amountMinor, 'at': r.at.toUtc().toIso8601String(), 'reason': r.reason, 'staff_name': r.by}],
      },
    };
  }

  @override
  Future<Uint8List> receiptPdf(String id, {bool reprint = false}) async => made[id]?.pdf ?? (throw const TapApiError(404, 'No such receipt'));
}

void main() {
  final made = <String, _Made>{};
  setUpAll(() async {
    await loadShotFonts();
    // The receipt's own letters, by their usual stand-in on this machine.
    final loader = FontLoader('Helvetica');
    for (final f in ['Regular', 'Bold', 'Italic']) {
      final file = File('/usr/share/fonts/truetype/liberation/LiberationSans-$f.ttf');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await loader.load();
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  Future<void> make(WidgetTester tester) => tester.runAsync(() async {
        for (final s in _week.take(3)) {
          final m = made[s.id] ?? await _make(s);
          if (m != null) made[s.id] = m;
        }
      });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(tester.takeException(), isNull);
  }

  Future<ProviderContainer> open(WidgetTester tester, Size size, {Brightness b = Brightness.dark, Widget? page, List<SaleRecord>? sales, bool pdf = true}) async {
    await make(tester);
    shotSize(tester, size);
    final box = ProviderContainer(overrides: [
      apiProvider.overrideWithValue(_Api(pdf ? made : const {})),
      pdfPicturesProvider.overrideWithValue(_Pictures(made)),
    ]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad(const {
      'config': {'branding': _branding},
    }, venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Meirion', pin: '1234'));
    // ignore: invalid_use_of_protected_member
    box.read(journalProvider.notifier).state = JournalState(loaded: true, sales: sales ?? _week, dayStarted: _at(6, 9, 0));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: Tp.theme(b),
        home: page ?? Scaffold(appBar: AppBar(title: const Text('Sales')), body: const SalesPage()),
      ),
    ));
    await settle(tester);
    return box;
  }

  testWidgets('iPad on its side', (tester) async {
    await open(tester, ipad);
    await shot(tester, 'receipts-ipad-dark');
    await tester.drag(find.byKey(const ValueKey('receipts')), const Offset(0, -330));
    await settle(tester);
    await shot(tester, 'receipts-ipad-dark-older');
  });

  testWidgets('iPad on its side, light, only today', (tester) async {
    await open(tester, ipad, b: Brightness.light, sales: _week.take(3).toList());
    await shot(tester, 'receipts-ipad-light');
  });

  testWidgets('iPad upright', (tester) async {
    await open(tester, ipadUp);
    await shot(tester, 'receipts-ipad-upright');
  });

  testWidgets('a sale not sent yet: the stand-in', (tester) async {
    await open(tester, ipad, pdf: false);
    await shot(tester, 'receipts-ipad-stand-in');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('phone', (tester) async {
    await open(tester, phone);
    await shot(tester, 'receipts-phone');
    await tester.tap(find.byKey(const ValueKey('receipt-47')));
    await settle(tester);
    await settle(tester);
    await shot(tester, 'receipts-phone-one');
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    await tester.tap(find.text('See it as printed').last);
    await settle(tester);
    await settle(tester);
    await shot(tester, 'receipts-phone-paper');
  });

  // The two together, for the eye: the same sections in the same places.
  testWidgets('the PDF beside its stand-in', (tester) async {
    await open(
      tester,
      ipadUp,
      page: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final sale in [_week.first])
              for (final w in [ReceiptPaper(sale: sale), ReceiptView(sale: sale)]) Expanded(child: Padding(padding: const EdgeInsets.all(8), child: w)),
          ]),
        ),
      ),
    );
    await shot(tester, 'receipts-pdf-and-stand-in');
  });
}
