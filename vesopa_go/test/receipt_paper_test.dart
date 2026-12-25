// The receipt as the back office draws it (owner, 2026-12-25: the same receipt
// everywhere): its PDF on the screen and out of the printer, and Go's own
// drawing of it wherever that cannot be had.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/day_report.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/receipts.dart';
import 'package:vesopa_go/counter/ui/receipt_paper.dart';
import 'package:vesopa_go/counter/ui/receipt_print.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/theme.dart';

const _id = '1d5f6761-aaaa-4bbb-8ccc-1234567890ab';
final _at = DateTime(2026, 12, 10, 14, 18);

SaleRecord _sale({DateTime? at, List<Refund> refunds = const [], int off = 0, bool fromServer = false}) => SaleRecord(
      id: _id,
      number: fromServer ? 0 : 47,
      at: at ?? _at,
      clerk: 'Meirion Hughes',
      lines: const [
        SoldLine(name: 'Flat white', category: 'Coffee', quantity: 2, totalMinor: 640, detail: 'Oat milk · Extra hot', taxPercent: 20, parts: 2),
        SoldLine(name: 'Toastie', category: 'Food', quantity: 1, totalMinor: 850, taxPercent: 20, parts: 1),
        SoldLine(name: 'Welsh cakes', category: 'Food', quantity: 1, totalMinor: 125000, parts: 1),
      ],
      subtotalMinor: 126490,
      discountMinor: off,
      totalMinor: 126490 - off,
      payments: [Paid(kind: 'machine', amountMinor: 126490 - off, tipMinor: 200)],
      refunds: refunds,
      place: 'Table 7',
      fromServer: fromServer,
    );

final _refund = Refund(id: 'r', amountMinor: 640, kind: 'card', reason: 'Wrong item: 2× Flat white', by: 'Sian Rees', at: _at.add(const Duration(hours: 1)));

/// Just enough of a PDF: what Go reads of one is its page's size.
Uint8List _pdf() => Uint8List.fromList('%PDF-1.3 /MediaBox [0 0 226.77 400] %%EOF'.codeUnits);

/// White, with a black band at [rows].
PdfRaster _raster(int w, int h, {bool Function(int y)? ink}) {
  final p = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  for (var y = 0; y < h; y++) {
    if (ink?.call(y) ?? false) {
      for (var x = w ~/ 4; x < w ~/ 2; x++) {
        p.fillRange((y * w + x) * 4, (y * w + x) * 4 + 3, 0);
      }
    }
  }
  return PdfRaster(w, h, p);
}

class _Pictures extends PdfPictures {
  _Pictures({this.able = true, this.size = (113, 200), this.stuck = false});
  final bool able;
  final (int, int) size;

  /// The plugin that never answers.
  final bool stuck;
  final dpis = <double>[];
  @override
  Future<bool> can() async => able;
  @override
  Future<PdfRaster?> page(Uint8List pdf, double dpi) async {
    dpis.add(dpi);
    if (stuck) return Completer<PdfRaster?>().future;
    return _raster(size.$1, size.$2);
  }
}

class _Api extends TapApi {
  int status = 200;
  final asked = <String>[];

  /// Receipts whose PDF takes until this is done.
  final slow = <String, Completer<void>>{};

  /// What the back office says of the sale itself; null when it has none.
  int? refunded;

  @override
  Future<Uint8List> receiptPdf(String id, {bool reprint = false}) async {
    asked.add('$id${reprint ? ' reprint' : ''}');
    await slow[id]?.future;
    if (status != 200) throw TapApiError(status, 'no');
    return _pdf();
  }

  @override
  Future<Map<String, dynamic>> receipt(String id) async {
    if (refunded == null) throw const TapApiError(404, 'No such receipt');
    return {
      'order': {'id': id, 'total_minor': 126490, 'closed_at': _at.toUtc().toIso8601String()},
      'status': {'refunded_minor': refunded},
    };
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(tester.takeException(), isNull);
  }

  Future<ProviderContainer> open(WidgetTester tester, _Api api, {SaleRecord? sale, PdfPictures? pictures, Size size = const Size(390, 844), double text = 1, bool demo = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final box = ProviderContainer(overrides: [
      apiProvider.overrideWithValue(api),
      if (pictures != null) pdfPicturesProvider.overrideWithValue(pictures),
    ]);
    addTearDown(box.dispose);
    if (demo) {
      box.read(tapProvider.notifier).startDemo();
    } else {
      box.read(tapProvider.notifier).debugLoad(const {
        'config': {
          'branding': {'venue_name': 'The Vesopa Kitchen', 'phone': '01792 000000', 'company_number': '01234567'},
        },
      }, venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Meirion', pin: '1234'));
    }
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(Brightness.dark), home: Scaffold(body: SingleChildScrollView(child: ReceiptPaper(sale: sale ?? _sale())))),
    ));
    await settle(tester);
    return box;
  }

  final drawn = find.byKey(const ValueKey('receipt-drawn'));
  final paper = find.byKey(const ValueKey('receipt-pdf'));
  const waiting = 'The full receipt shows when this sale reaches the back office.';

  group('On the screen', () {
    testWidgets("the back office's own, in its own proportions, and fetched once", (tester) async {
      final api = _Api();
      final pictures = _Pictures();
      final box = await open(tester, api, pictures: pictures);
      expect(paper, findsOneWidget);
      expect(drawn, findsNothing);
      expect(find.text(waiting), findsNothing);
      final size = tester.getSize(find.byType(RawImage));
      expect(size.width / size.height, closeTo(113 / 200, 0.01));
      expect(pictures.dpis.single, greaterThan(200), reason: 'sharp enough to look closely at');

      // Pressed, it opens on a page of its own, already there.
      await tester.tap(find.byKey(const ValueKey('receipt-larger')));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(paper, findsOneWidget);
      expect(tester.getSize(find.byType(RawImage)).width, 358);

      // Away from it and back: no second asking.
      await tester.pumpWidget(UncontrolledProviderScope(container: box, child: const SizedBox()));
      await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp(home: Scaffold(body: ReceiptPaper(sale: _sale())))));
      await tester.pump();
      expect(paper, findsOneWidget, reason: 'at once, with no fade');
      expect(api.asked, [_id]);
    });

    testWidgets('not there yet: the drawing here, a quiet line, and Try again', (tester) async {
      final api = _Api()..status = 404;
      await open(tester, api, pictures: _Pictures());
      expect(drawn, findsOneWidget);
      expect(find.text(waiting), findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('receipt-paper-again'))).height, greaterThanOrEqualTo(48));
      api.status = 200;
      await tester.ensureVisible(find.byKey(const ValueKey('receipt-paper-again')));
      await tester.tap(find.byKey(const ValueKey('receipt-paper-again')));
      await settle(tester);
      expect(paper, findsOneWidget);
      expect(find.text(waiting), findsNothing);
    });

    testWidgets('a sale just made here is asked for once more by itself', (tester) async {
      final api = _Api()..status = 404;
      await open(tester, api, pictures: _Pictures(), sale: _sale(at: DateTime.now()));
      expect(api.asked, hasLength(1));
      api.status = 200;
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(paper, findsOneWidget);
      expect(api.asked, hasLength(2));
    });

    testWidgets('and only once', (tester) async {
      final api = _Api()..status = 404;
      await open(tester, api, pictures: _Pictures(), sale: _sale(at: DateTime.now()));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 5));
        await settle(tester);
      }
      expect(api.asked, hasLength(2));
      expect(find.text(waiting), findsOneWidget);
    });

    testWidgets('no connection says so; an older back office says nothing', (tester) async {
      await open(tester, _Api()..status = 0, pictures: _Pictures());
      expect(find.text('The full receipt shows when there is a connection.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await open(tester, _Api()..status = 404, pictures: _Pictures(), sale: _sale(fromServer: true));
      expect(drawn, findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-paper-again')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('no PDF reader on the platform, as in a test: no asking, no error', (tester) async {
      final api = _Api();
      await open(tester, api); // the real plugin, which is not here
      expect(drawn, findsOneWidget);
      expect(api.asked, isEmpty);
      expect(find.byKey(const ValueKey('receipt-paper-again')), findsNothing);
    });

    testWidgets('the demo has no back office: only the drawing', (tester) async {
      final api = _Api();
      await open(tester, api, pictures: _Pictures(), demo: true);
      expect(drawn, findsOneWidget);
      expect(api.asked, isEmpty);
      expect(find.byKey(const ValueKey('receipt-paper-again')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('a refund waits for the paper that has it on', (tester) async {
      final api = _Api()..refunded = 0;
      final sale = _sale(refunds: [_refund]);
      final box = await open(tester, api, pictures: _Pictures(), sale: sale);
      expect(drawn, findsOneWidget);
      expect(api.asked, isEmpty, reason: 'it would say nothing had gone back');
      expect(find.text('*** PART REFUNDED ***'), findsOneWidget);
      expect(find.text('Refund 15:18'), findsOneWidget);
      expect(find.text('S. Rees · Wrong item: 2× Flat white'), findsOneWidget);
      api.refunded = 640;
      box.invalidate(serverReceiptProvider(_id)); // as the refund itself does
      await settle(tester);
      expect(paper, findsOneWidget);
    });

    // A sale here, by its id alone.
    SaleRecord other(String id) => SaleRecord(
        id: id, number: 1, at: _at, clerk: '', lines: const [], subtotalMinor: 500, discountMinor: 0, totalMinor: 500, payments: const [Paid(kind: 'cash', amountMinor: 500)]);

    Future<void> show(WidgetTester tester, ProviderContainer box, Widget child) async {
      await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)))));
      await settle(tester);
    }

    testWidgets('quickly down the list: a late answer never shows on another receipt', (tester) async {
      final api = _Api()..slow['a'] = Completer();
      final pictures = _Pictures();
      final box = await open(tester, api, pictures: pictures, sale: other('a'));
      expect(drawn, findsOneWidget);
      await show(tester, box, ReceiptPaper(sale: other('b')));
      expect(paper, findsOneWidget);
      final b = tester.widget<RawImage>(find.byType(RawImage)).image;
      api.slow['a']!.complete();
      await settle(tester);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, same(b));
      expect(pictures.dpis, hasLength(1), reason: 'no picture is made of the one passed by');
      // And back to it: its PDF was kept, so it is not fetched again.
      await show(tester, box, ReceiptPaper(sale: other('a')));
      expect(paper, findsOneWidget);
      expect(api.asked, ['a', 'b']);
    });

    testWidgets('pictures are let go of: past the most kept, and with the venue', (tester) async {
      final box = await open(tester, _Api(), pictures: _Pictures(size: (2000, 3000)), sale: other('a'));
      PaperPicture of(String id) => box.read(receiptPaperProvider((id: id, refundedMinor: 0, dpr: 1))).value!;
      final a = of('a');
      final one = GlobalKey();
      // Two more beside it, 24 MB each: the first has no place in the cache now.
      await show(tester, box, Column(key: one, children: [ReceiptPaper(sale: other('a')), ReceiptPaper(sale: other('b')), ReceiptPaper(sale: other('c'))]));
      expect(a.gone, isFalse, reason: 'it is on the screen');
      final (b, c) = (of('b'), of('c'));
      await show(tester, box, const SizedBox());
      expect([a.gone, b.gone, c.gone], [true, false, false]);
      await show(tester, box, ReceiptPaper(sale: other('a')));
      expect(paper, findsOneWidget, reason: 'made again from its kept PDF');
      expect(of('a'), isNot(same(a)));

      box.read(tapProvider.notifier).debugLoad(const {'config': {}}, venue: const Venue(name: 'Another', office: 'another@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Meirion', pin: '1234'));
      await settle(tester);
      expect([b.gone, c.gone], [true, true]);
      expect(paper, findsOneWidget);
      await show(tester, box, const SizedBox());
    });

    testWidgets("a refund on another till's sale, still on its way: says so, and shows when the outbox has sent it", (tester) async {
      final api = _Api()..refunded = 0;
      final box = await open(tester, api, pictures: _Pictures(), sale: _sale(refunds: [_refund], fromServer: true));
      expect(drawn, findsOneWidget);
      expect(find.text('The full receipt shows when the refund reaches the back office.'), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-paper-again')), findsOneWidget);
      // Two things are waiting: the first to go is not this one.
      void waiting(int n) {
        final tap = box.read(tapProvider.notifier);
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        tap.state = tap.state.copyWith(pendingSync: n);
      }

      waiting(2);
      await settle(tester);
      waiting(1);
      await settle(tester);
      expect(drawn, findsOneWidget);
      api.refunded = 640;
      waiting(0);
      await settle(tester);
      expect(paper, findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-paper-again')), findsNothing);
    });

    testWidgets('gone from the screen before it was asked for again: nothing happens', (tester) async {
      final api = _Api()..status = 404;
      await open(tester, api, pictures: _Pictures(), sale: _sale(at: DateTime.now()));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
      expect(api.asked, hasLength(1));
    });

    testWidgets('the drawing has the PDF\'s sections and words, on the smallest phone with large letters', (tester) async {
      await open(tester, _Api()..status = 404, pictures: _Pictures(), sale: _sale(off: 1000), size: const Size(320, 568), text: 2);
      for (final words in [
        'THE VESOPA KITCHEN', 'Tel 01792 000000', 'Date', 'Thu 10 Dec 2026', 'Time', '14:18', 'Table', '7', 'Served by', 'Meirion Hughes', //
        'Flat white', '@ £3.20 each', '+ Oat milk', '* Extra hot', 'Subtotal', '£1,264.90', 'Discount', '-£10.00', 'TOTAL', 'Card', 'Tip', //
        'VAT ANALYSIS', '20%', '£12.41', '£2.49', 'Thank you for your custom', 'Receipt 1D5F6761', 'Co. No 01234567', 'Powered by VESOPA EPOS',
      ]) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      expect(find.text('£1,254.90'), findsNWidgets(2), reason: 'the total and the card');
    });
  });

  group('Printed', () {
    test('as text, in the same order; a copy is marked as one', () async {
      final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_Api())]);
      addTearDown(box.dispose);
      box.read(tapProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20)); // its start, done
      box.read(tapProvider.notifier).debugLoad(const {'config': {}}, venue: const Venue(name: 'The Vesopa Kitchen', office: 'k@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Meirion', pin: '1234'));
      final s = box.read(tapProvider);
      final text = [for (final l in receiptLines(_sale(off: 1000, refunds: [_refund]), s, reprint: true)) l.text()];
      expect(text.every((l) => l.length <= 42), isTrue);
      var at = -1;
      for (final words in [
        'THE VESOPA KITCHEN', '*** REPRINT ***', 'Date ', 'Time ', 'Table ', 'Served by ', '2 Flat white', '@ £3.20 each', '+ Oat milk', '* Extra hot', //
        '1 Toastie', 'Subtotal', 'Discount', 'TOTAL', 'Card ', 'Tip ', '*** PART REFUNDED ***', 'Refund 15:18', 'S. Rees, Wrong item: 2x Flat white', //
        'VAT ANALYSIS', 'Rate ', '20%', 'Thank you for your custom', 'Receipt 1D5F6761', 'Powered by VESOPA EPOS',
      ]) {
        final next = text.indexWhere((l) => l.contains(words), at + 1);
        expect(next, greaterThan(at), reason: '$words, after ${at < 0 ? 'the top' : text[at]}\n${text.join('\n')}');
        at = next;
      }
      expect([for (final l in receiptLines(_sale(), s)) l.left], isNot(contains(contains('REPRINT'))));
      expect([for (final l in receiptLines(_sale(), s)) l.left], isNot(contains('TEST PAYMENT: NO MONEY WAS TAKEN')));

      // Paid with a test card: said on the paper, on its payment and on the Z.
      final test = SaleRecord.fromJson({..._sale().toJson(), 'pay': const [{'k': 'machine', 'a': 500, 'r': 'test:pi_1', 'x': true}]});
      expect([for (final l in receiptLines(test, s)) l.left], containsAll(['TEST PAYMENT: NO MONEY WAS TAKEN', 'Test card']));
      expect([for (final l in reportLines(DayReport.of([test]), s, title: 'X report')) l.text()], contains(allOf(startsWith('Test payments (not counted)'), endsWith('£5.00'))));
    });

    test("the back office's PDF: the first copy plain, another marked, none when it cannot be had", () async {
      final api = _Api();
      expect(await officePaper(api, _Pictures(), _sale(), reprint: false), isNotNull);
      expect(await officePaper(api, _Pictures(), _sale(), reprint: true), isNotNull);
      expect(api.asked, [_id, '$_id reprint']);
      expect(await officePaper(api, _Pictures(able: false), _sale(), reprint: true), isNull);
      api.status = 404;
      expect(await officePaper(api, _Pictures(), _sale(), reprint: true), isNull);
      api.status = 0;
      expect(await officePaper(api, _Pictures(), _sale(), reprint: true), isNull);
      // A refund the back office has not got is not printed without it.
      api
        ..status = 200
        ..refunded = 0
        ..asked.clear();
      expect(await officePaper(api, _Pictures(), _sale(refunds: [_refund]), reprint: true), isNull);
      expect(api.asked, isEmpty);
    });

    testWidgets('a plugin that never answers does not hold the printing up', (tester) async {
      Object? got = 'waiting';
      unawaited(officePaper(_Api(), _Pictures(stuck: true), _sale(), reprint: true).then((p) => got = p));
      await tester.pump(const Duration(seconds: 8));
      expect(got, isNull);
    });

    test('as it came on its own roll; made to fit on another, and on A4 at its own size', () async {
      final pdf = _pdf();
      final size = pdfPageSize(pdf);
      expect((size.width, size.height), (226.77, 400));
      expect(pdfPageSize(Uint8List(0)).width, closeTo(226.77, 0.01));
      final p = OfficePaper(pdf, size, _raster(226, 400, ink: (y) => y % 20 > 8));
      expect(await p.on(PdfPageFormat.roll80), same(pdf));
      final narrow = await p.on(PdfPageFormat.roll57);
      expect(pdfPageSize(narrow).width, closeTo(PdfPageFormat.roll57.width, 0.5));
      final a4 = await p.on(PdfPageFormat.a4);
      expect(pdfPageSize(a4).width, closeTo(PdfPageFormat.a4.width, 0.5));
      // Three feet of receipt: more pages, not a strip.
      final long = await OfficePaper(pdf, const Size(226.77, 2600), _raster(226, 2600, ink: (y) => y % 20 > 8)).on(PdfPageFormat.a4);
      expect('/Type/Page'.allMatches(String.fromCharCodes(long)).length, greaterThan('/Type/Page'.allMatches(String.fromCharCodes(a4)).length));
    });

    test('cut between the lines of writing, with none lost', () {
      final p = _raster(40, 505, ink: (y) => y % 20 > 8);
      final cut = OfficePaper.strips(p, 50);
      expect(cut.first.$1, 0);
      expect(cut.last.$2, 505);
      for (var i = 1; i < cut.length; i++) {
        expect(cut[i].$1, cut[i - 1].$2);
        expect(cut[i].$1 % 20, lessThanOrEqualTo(8), reason: 'a blank row');
      }
    });
  });
}
