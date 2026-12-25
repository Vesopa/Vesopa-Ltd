// Receipts and refunds (owner's design, 2026-12-24): finding a sale by number,
// table, name, clerk or amount; this device's own day and the other tills' as
// one list; what can still go back; the refund's three steps and the plan they
// make; and every page of it on every size Go runs on.
//
// Also renders the pages to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/receipts_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/receipts.dart';
import 'package:vesopa_go/counter/ui/receipt_print.dart';
import 'package:vesopa_go/counter/ui/receipt_view.dart';
import 'package:vesopa_go/counter/ui/sales_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

final _now = DateTime.now();
DateTime _today(int h, int m) => DateTime(_now.year, _now.month, _now.day, h, m);

const _tapId = '6f1c2b3a-1111-4222-8333-444455556666';

SaleRecord _sale({
  String id = 'mine-208',
  int number = 208,
  DateTime? at,
  String place = 'Table 7',
  String customer = '',
  String clerk = 'Meirion',
  List<SoldLine>? lines,
  int? total,
  List<Paid>? payments,
  List<Refund> refunds = const [],
}) {
  final sold = lines ??
      const [
        SoldLine(name: 'Flat white', category: 'Coffee', quantity: 2, totalMinor: 640, detail: 'Oat milk', parts: 2),
        SoldLine(name: 'Toastie', category: 'Food', quantity: 1, totalMinor: 850, parts: 1),
        SoldLine(name: 'Welsh cakes', category: 'Food', quantity: 1, totalMinor: 970, parts: 1),
      ];
  final sum = sold.fold(0, (n, l) => n + l.totalMinor);
  return SaleRecord(
    id: id,
    number: number,
    at: at ?? _today(0, 21),
    clerk: clerk,
    lines: sold,
    subtotalMinor: sum,
    discountMinor: 0,
    totalMinor: total ?? sum,
    payments: payments ?? [Paid(kind: 'tap', amountMinor: total ?? sum, reference: _tapId)],
    refunds: refunds,
    place: place,
    customer: customer,
  );
}

SaleRecord _small(int number, int minor, {String place = '', String kind = 'cash', String clerk = 'Sian', int items = 1, String customer = '', int minute = 14}) => _sale(
      id: 'mine-$number',
      number: number,
      at: _today(0, minute),
      place: place,
      customer: customer,
      clerk: clerk,
      lines: [SoldLine(name: 'Americano', category: 'Coffee', quantity: items, totalMinor: minor, parts: 1)],
      payments: [Paid(kind: kind, amountMinor: minor, reference: kind == 'cash' ? null : (kind == 'qr' ? 'qr:pi_1' : _tapId))],
    );

/// The back office's answers: another till's two sales today, one yesterday.
class _Api extends TapApi {
  bool down = false;
  final asked = <String>[];
  final posts = <(String, Map<String, Object?>)>[];
  final cardRefunds = <(String, int?)>[];

  @override
  Future<Uint8List> receiptPdf(String id, {bool reprint = false}) async => throw const TapApiError(404, 'No such receipt');

  static const cashId = 'a1b2c3d4-0000-4000-8000-000000000001';
  static const cardId = 'c0ffee00-0000-4000-8000-000000000002';

  /// Refunds the back office has, by sale.
  Map<String, List<Map<String, Object?>>> refunds = {};
  int back(String id) => [for (final r in refunds[id] ?? const []) r['amount_minor']! as int].fold(0, (a, b) => a + b);

  @override
  Future<List<String>> reasons(String action) async => const ['Wrong item', 'Not happy', 'Cold', 'Never came', 'Something else'];

  @override
  Future<List<dynamic>> receipts({required DateTime from, required DateTime to, int limit = 200}) async {
    if (down) throw const TapApiError(0, 'No connection to Vesopa. Check the wifi or mobile data.');
    asked.add('${from.toIso8601String().substring(0, 10)}..${to.toIso8601String().substring(0, 10)} $limit');
    final old = to.isBefore(_today(0, 0).toUtc());
    return old
        ? [
            {'id': 'feedbeef-0000-4000-8000-000000000009', 'table_number': 3, 'total_minor': 1200, 'tax_minor': 0, 'discount_minor': 0, 'closed_at': _today(0, 0).subtract(const Duration(hours: 4)).toUtc().toIso8601String(), 'methods': ['cash'], 'refunded_minor': 0, 'clerk_name': 'Gwen', 'items': 2},
          ]
        : [
            {'id': cardId, 'table_number': 11, 'total_minor': 8810, 'tax_minor': 0, 'discount_minor': 0, 'closed_at': _today(0, 19).toUtc().toIso8601String(), 'methods': ['card'], 'refunded_minor': back(cardId), 'clerk_name': 'Sian', 'terminal': 'Main till', 'items': 9, 'paid_online': false},
            {'id': cashId, 'table_number': null, 'total_minor': 690, 'tax_minor': 0, 'discount_minor': 0, 'closed_at': _today(0, 12).toUtc().toIso8601String(), 'methods': ['cash'], 'refunded_minor': back(cashId), 'clerk_name': 'Sian', 'customer_name': 'Rhys (takeaway)', 'terminal': 'Main till', 'items': 2},
            // This device's own sale, which the journal has too.
            {'id': 'mine-208', 'table_number': 7, 'total_minor': 2460, 'closed_at': _today(0, 21).toUtc().toIso8601String(), 'methods': ['card'], 'refunded_minor': back('mine-208')},
          ];
  }

  @override
  Future<Map<String, dynamic>> receipt(String id) async {
    if (down) throw const TapApiError(0, 'No connection to Vesopa. Check the wifi or mobile data.');
    if (id == 'mine-208' && refunds[id] == null) throw const TapApiError(404, 'No such receipt');
    final cash = id == cashId;
    return {
      'order': {'id': id, 'table_number': cash ? null : 11, 'subtotal_minor': cash ? 690 : 8810, 'discount_minor': 0, 'total_minor': cash ? 690 : 8810, 'closed_at': _today(0, cash ? 12 : 19).toUtc().toIso8601String(), 'clerk_name': 'Sian', 'terminal': 'Main till', 'customer_name': cash ? 'Rhys (takeaway)' : null},
      'lines': [
        {'name': 'Latte', 'quantity': '1.00', 'unit_price_minor': 340, 'tax_percentage': '20.00', 'discount_minor': 0, 'is_modifier': 0},
        {'name': 'Oat milk', 'quantity': '1.00', 'unit_price_minor': 30, 'is_modifier': 1},
        {'name': 'Scone', 'quantity': '1.00', 'unit_price_minor': cash ? 320 : 8440, 'is_modifier': 0},
      ],
      'payments': [
        cash ? {'method': 'cash', 'amount_minor': 690} : {'method': 'card', 'amount_minor': 8810, 'entry_mode': 'terminal', 'reference': 'pi_till'},
      ],
      'status': {'methods': [cash ? 'cash' : 'card'], 'refunded_minor': back(id), 'refunds': refunds[id] ?? const []},
    };
  }

  @override
  Future<Map<String, dynamic>> refund(String id, {int? amountMinor, required String approvedBy, required String reason, String attempt = ''}) async {
    cardRefunds.add((id, amountMinor));
    return const {};
  }

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    return const {};
  }
}

Future<void> _fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File(f);
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  final material = '$root/bin/cache/artifacts/material_fonts';
  await load('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf', '$material/Roboto-Black.ttf']);
  await load('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  // The Vesopa Kitchen's own lettering, wider than Roboto.
  await load('Rubik', [for (final w in ['400', '700']) '../vesopa_server/public/assets/fonts/rubik/rubik-$w.ttf']);
  // The receipt's fixed-width face on this PC, for the pictures.
  await load('Menlo', ['C:/Windows/Fonts/consola.ttf', 'C:/Windows/Fonts/consolab.ttf']);
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String? dir, String name) async {
  if (dir == null) return;
  await tester.pump(const Duration(milliseconds: 300));
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  final dir = Platform.environment['SHOTS'];
  setUpAll(_fonts);
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  group('Finding a receipt', () {
    final all = [
      _sale(refunds: [Refund(id: 'r', amountMinor: 640, kind: 'card', reason: 'Wrong item', by: 'Meirion', at: _now)]),
      _small(207, 320),
      _small(206, 6175, place: 'Table 2', kind: 'qr', items: 7),
      _small(205, 1840, customer: 'Rhys (takeaway)', kind: 'tap', clerk: 'Meirion'),
      _small(204, 2075, place: 'Table 17', kind: 'giftcard'),
    ];
    List<int> found(String q, [ReceiptFilter f = ReceiptFilter.all]) => [for (final s in findReceipts(all, filter: f, query: q)) s.number];

    test('by number, table, name, clerk and amount', () {
      expect(found(''), [208, 207, 206, 205, 204]);
      expect(found('207'), [207]);
      expect(found('table 7'), [208], reason: 'and not Table 17');
      expect(found('TABLE 2'), [206]);
      expect(found('rhys'), [205]);
      expect(found('counter'), [207]);
      expect(found('mei'), [208, 205], reason: 'the clerk');
      expect(found('24.60'), [208]);
      expect(found('£24.6'), [208]);
      expect(found('61'), [206], reason: 'whole pounds, any pence');
      expect(found('nobody'), isEmpty);
    });

    test('the filters: a QR payment is a card, a gift card is neither', () {
      expect(found('', ReceiptFilter.card), [208, 206, 205]);
      expect(found('', ReceiptFilter.cash), [207]);
      expect(found('', ReceiptFilter.refunded), [208]);
      expect(found('mei', ReceiptFilter.refunded), [208]);
    });

    test('by the number on the paper too', () {
      final s = _sale(id: _tapId, number: 12);
      expect(paperNumber(_tapId), '6F1C2B3A');
      expect(findReceipts([s], query: '6f1c'), hasLength(1));
      expect(findReceipts([s], query: '12'), hasLength(1));
      expect(findReceipts([s], query: '7f1c'), isEmpty);
    });

    test('a day at a time, and since when there has been no End of day', () {
      SaleRecord on(int daysAgo, int number) => _sale(id: 'd$number', number: number, at: DateTime(_now.year, _now.month, _now.day - daysAgo, 20, 5));
      final week = [_small(9, 320), on(1, 8), on(1, 7), on(6, 6)];
      final days = byDay(week);
      expect([for (final d in days) d.sales.length], [1, 2, 1]);
      expect(dayName(days[0].day), 'Today');
      expect(dayName(days[1].day), 'Yesterday');
      expect(dayName(DateTime(_now.year, 12, 19)), anyOf('Today', 'Yesterday', endsWith('day 19 December')));
      expect(dayWords(DateTime(2020, 2, 29)), 'Saturday 29 February 2020');
      expect(noEndOfDaySince(JournalState(sales: week)), week.last.at, reason: 'never run: the first sale kept');
      final run = DateTime(_now.year, _now.month, _now.day - 7, 23);
      expect(noEndOfDaySince(JournalState(sales: week, dayStarted: run)), run);
      expect(noEndOfDaySince(JournalState(sales: [week.first], dayStarted: run)), isNull);
      expect(noEndOfDaySince(const JournalState()), isNull);
    });

    test('the day: how many, taken, and back beside it', () {
      final day = dayFigures(all);
      expect((day.count, day.takenMinor, day.backMinor), (5, 2460 + 320 + 6175 + 1840 + 2075, 640));
      expect(moneyLong(128460), '£1,284.60');
      expect(moneyLong(99999), '£999.99');
      expect(moneyLong(123456789), '£1,234,567.89');
    });
  });

  group("This device's day and the back office's", () {
    Map<String, dynamic> row(String id, int minor, {int back = 0, int minute = 5}) => {'id': id, 'total_minor': minor, 'closed_at': _today(1, minute).toUtc().toIso8601String(), 'methods': ['card'], 'refunded_minor': back};

    test('one list, newest first, each sale once, and this device wins', () {
      final mine = [_sale(at: _today(1, 21)), _sale(id: 'x', number: 1, at: _today(1, 2))];
      final all = mergeReceipts(mine, [saleFromRow(row('mine-208', 1)), saleFromRow(row('other', 690))]);
      expect([for (final s in all) s.id], ['mine-208', 'other', 'x']);
      expect(all.first.totalMinor, 2460, reason: 'its own copy, not the row');
      expect(all.first.fromServer, isFalse);
      expect(all[1].fromServer, isTrue);
      expect(all[1].label, 'OTHER');
    });

    test('a refund given on another till counts here, once', () {
      final mine = _sale(refunds: [Refund(id: 'r1', amountMinor: 320, kind: 'card', reason: 'Cold: 1× Flat white', by: 'Sian', at: _today(1, 30))]);
      // The row says £8.50 more went back than this device knows of.
      expect(mergeReceipts([mine], [saleFromRow(row('mine-208', 2460, back: 1170))]).single.refundableMinor, 2460 - 1170);
      // The whole receipt says which refunds: r1 is this device's own.
      final whole = saleFromServer({
        'order': {'id': 'mine-208', 'total_minor': 2460, 'closed_at': _today(1, 21).toUtc().toIso8601String()},
        'lines': [
          {'name': 'Flat white', 'quantity': 2, 'unit_price_minor': 320},
          {'name': 'Oat milk', 'quantity': 2, 'unit_price_minor': 0, 'is_modifier': 1},
          {'name': 'Toastie', 'quantity': 1, 'unit_price_minor': 850},
          {'name': 'Welsh cakes', 'quantity': 1, 'unit_price_minor': 970},
        ],
        'payments': const [],
        'status': {
          'refunded_minor': 1170,
          'refunds': [
            {'id': 'r1', 'amount_minor': 320, 'at': _today(1, 30).toUtc().toIso8601String(), 'reason': 'Cold: 1× Flat white', 'note': 'Receipt 208 (toCard)'},
            {'id': 'r2', 'amount_minor': 850, 'at': _today(1, 40).toUtc().toIso8601String(), 'reason': 'Never came', 'staff_name': 'Gwen', 'note': 'Receipt x · Toastie', 'line_nos': [2]},
          ],
        },
      });
      final now = mergeSale(mine, whole);
      expect([for (final r in now.refunds) r.id], ['r1', 'r2']);
      expect(now.refundedMinor, 1170);
      expect(now.number, 208);
      expect(itemsLeft(now), [1, 0, 1], reason: 'one coffee here, the toastie there');
    });

    test('a refund given here is counted before the back office has it', () {
      final given = {'other': [Refund(id: 'g', amountMinor: 200, kind: 'cash', reason: 'Cold', by: 'Sian', at: _now)]};
      expect(mergeReceipts(const [], [saleFromRow(row('other', 690))], given: given).single.refundedMinor, 200);
      expect(mergeReceipts(const [], [saleFromRow(row('other', 690, back: 200))], given: given).single.refundedMinor, 200, reason: 'and not twice once it has');
    });

    test('a receipt from the back office reads as one of our own', () async {
      final s = (await fetchReceipt(_Api(), _Api.cashId))!;
      expect([for (final l in s.lines) (l.name, l.detail, l.quantity, l.totalMinor, l.parts)], [('Latte', 'Oat milk', 1, 370, 2), ('Scone', '', 1, 320, 1)]);
      expect(s.label, 'A1B2C3D4', reason: 'as its PDF and the till print it');
      expect(receiptTitle(s), 'Rhys (takeaway)');
      expect(s.payments.single.kind, 'cash');
      expect(s.at, _today(0, 12), reason: 'in the time of day here');
      expect(await fetchReceipt(_Api(), 'mine-208'), isNull, reason: 'not sent yet');
      expect(SaleRecord.customerName('Sale 3'), '');
      expect(SaleRecord.customerName('Quick sale'), '');
    });

    test('the journal keeps which lines went back, and refunds on other sales past End of day', () async {
      Journal.persist = true;
      final box = ProviderContainer();
      addTearDown(box.dispose);
      final j = box.read(journalProvider.notifier);
      final bill = Bill(
        id: 'b1',
        name: 'Rhys (takeaway)',
        lines: const [BillLine(id: 'l', product: Product(id: 'p', name: 'Becks', priceMinor: 380, category: 'b'), choices: [Choice('Lime')], quantity: 2)],
        tenders: [Tender(id: 't', amountMinor: 760, kind: 'cash', at: DateTime(2026))],
      );
      j.record(bill, categoryNames: const {});
      expect(box.read(journalProvider).sales.single.customer, 'Rhys (takeaway)');
      expect(box.read(journalProvider).sales.single.lines.single.parts, 2);
      j.addRefund('b1', Refund(id: 'r1', amountMinor: 380, kind: 'cash', reason: 'Cold: 1× Becks', by: 'Sam', at: _now, lines: const {0: 1}));
      j.addRefund('elsewhere', Refund(id: 'r2', amountMinor: 100, kind: 'cash', reason: 'Cold', by: 'Sam', at: _now));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final again = ProviderContainer();
      addTearDown(again.dispose);
      again.read(journalProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final kept = again.read(journalProvider);
      expect(itemsLeft(kept.sales.single), [1]);
      expect(kept.given['elsewhere']!.single.amountMinor, 100);
      again.read(journalProvider.notifier).endOfDay(
            summary: ZSummary(number: 1, from: _now, to: _now, sales: 1, netMinor: 760, cashMinor: 760, cardMinor: 0, refundsMinor: 380, by: 'Sam'),
          );
      expect(again.read(journalProvider).given['b1']!.single.id, 'r1', reason: 'the sale opens again from the back office');
    });
  });

  group('What can still go back', () {
    Refund refund(int minor, {Map<int, int> lines = const {}, String kind = 'card', String reason = 'Cold'}) => Refund(id: '$minor$lines', amountMinor: minor, kind: kind, reason: reason, by: 'Sam', at: _now, lines: lines);

    test('items already back are not there to give again', () {
      expect(itemsLeft(_sale(refunds: [refund(320, lines: {0: 1})])), [1, 1, 1]);
      expect(itemsLeft(_sale(refunds: [refund(1170, reason: 'Cold: 1× Flat white, 1× Toastie')])), [1, 0, 1], reason: 'read from the words of an older refund');
      expect(refund(1, reason: 'Cold: 1× Flat white, 1× Toastie').why, 'Cold');
      expect(refund(1, reason: 'Allergy: nuts').why, 'Allergy: nuts');
    });

    test('items at what was really paid, and never more than is left', () {
      final s = _sale();
      expect(itemsMinor(s, [2, 0, 0]), 640);
      expect(itemsMinor(s, [2, 1, 1]), 2460);
      expect(itemsMinor(s, [0, 0, 0]), 0);
      // 10% off the bill comes off each item, and all of them make the total.
      final off = _sale(total: 2214);
      expect(lineValues(off).fold(0, (a, b) => a + b), 2214);
      expect(itemsMinor(off, [2, 0, 0]), 576);
      expect(itemsMinor(off, [2, 1, 1]), 2214);
      // £20 went back as an amount: only £4.60 is left for any item.
      expect(itemsMinor(_sale(refunds: [refund(2000)]), [0, 1, 0]), 460);
      // A line of three at £10.00: its parts make the whole, to the penny.
      final three = _sale(lines: const [SoldLine(name: 'Set', category: '', quantity: 3, totalMinor: 1000, parts: 1), SoldLine(name: 'Tea', category: '', quantity: 1, totalMinor: 200, parts: 1)]);
      final first = itemsMinor(three, [1, 0]);
      final rest = itemsMinor(three.withRefund(refund(first, lines: {0: 1})), [2, 0]);
      expect(first + rest, 1000);
    });

    test("the back office's own line numbers, for lines that went back whole", () {
      expect(lineNumbers(_sale(), {0: 2}), [0, 1], reason: 'the coffee and its oat milk');
      expect(lineNumbers(_sale(), {0: 1, 2: 1}), [3], reason: 'half the coffees is not the line');
      expect(lineNumbers(_sale(lines: const [SoldLine(name: 'x', category: '', quantity: 1, totalMinor: 1)]), {0: 1}), isEmpty);
    });

    test('where a receipt from another till can be refunded', () async {
      final api = _Api();
      final cash = (await fetchReceipt(api, _Api.cashId))!;
      final card = (await fetchReceipt(api, _Api.cardId))!;
      expect(refundElsewhere(_sale(payments: const [Paid(kind: 'points', amountMinor: 1)])), isNull, reason: "this device's own go back as they always have");
      expect(refundElsewhere(cash), isNull);
      expect(refundElsewhere(card), 'Paid by card on Main till. Refund it there.', reason: "a till's own Dojo payment");
      expect(refundElsewhere(card, thisDevice: 'Main till'), contains("card company's own account"));
      expect(goRefunds(_tapId), isTrue);
      expect(goRefunds('teya:gw_1'), isTrue);
      expect(goRefunds('pi_3QabcDEF12345678'), isTrue, reason: 'one Stripe account for the venue');
      for (final r in [null, '', 'pi_1', 'qr:pi_1', 'manual:x', 'goterm:pi_1', 'teya:']) {
        expect(goRefunds(r), isFalse, reason: '$r');
      }
    });

    test('the routes: no card to go back to for QR, points or a card typed in by hand', () {
      List<RefundRoute> of(String kind, String? r) => refundRoutesFor(_sale(payments: [Paid(kind: kind, amountMinor: 1, reference: r)]));
      expect(refundRoutesFor(null), [RefundRoute.machine, RefundRoute.cash]);
      expect(of('tap', _tapId), RefundRoute.values);
      expect(of('machine', 'teya:1'), RefundRoute.values);
      // A Stripe venue has no machine that gives any amount to any card.
      expect(refundRoutesFor(_sale(payments: const [Paid(kind: 'tap', amountMinor: 1, reference: 'pi_3QabcDEF12345678')]), machine: false), [RefundRoute.toCard, RefundRoute.cash]);
      expect(refundRoutesFor(null, machine: false), [RefundRoute.cash]);
      for (final (kind, r) in [('cash', null), ('machine', 'manual:1'), ('machine', 'test:1'), ('qr', 'qr:pi'), ('points', 'points'), ('giftcard', 'giftcard')]) {
        expect(of(kind, r), [RefundRoute.machine, RefundRoute.cash], reason: kind);
      }
    });

    test('a plan is refused once the money, or the item, has gone back', () {
      const plan = RefundPlan(amountMinor: 850, reason: 'Cold', route: RefundRoute.cash, lines: {1: 1});
      expect(refundRefusal(_sale(), plan), isNull);
      expect(refundRefusal(_sale(refunds: [refund(2000)]), plan), 'Only £4.60 can still go back on this receipt.');
      expect(refundRefusal(_sale(refunds: [refund(850, lines: {1: 1})]), plan), 'Toastie has already been refunded.');
      expect(refundRefusal(_sale(refunds: [refund(2460)]), plan), 'This receipt has already been refunded in full.');
    });

    test('what has gone back is on the printed copy too', () async {
      final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_Api())]);
      addTearDown(box.dispose);
      box.read(tapProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20)); // its start, done
      box.read(tapProvider.notifier).debugLoad(const {'config': {}}, venue: _venue, clerk: _clerk);
      final text = receiptText(_sale(refunds: [refund(640, reason: 'Cold: 2× Flat white')]), box.read(tapProvider));
      expect(text, contains('Receipt MINE208'), reason: 'the number the till and the back office print');
      expect(text, contains('PART REFUNDED'));
      expect(text, contains('Sam, Cold: 2x Flat white'));
      expect(text, contains('-£6.40'));
    });
  });

  // ---- On the screen ---------------------------------------------------------------

  Future<(_Api, ProviderContainer)> open(WidgetTester tester, Size size, GlobalKey key,
      {Brightness b = Brightness.light, double text = 1, String font = 'Rubik', _Api? fake, List<SaleRecord>? sales, Widget? page}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final api = fake ?? _Api();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad(const {
      'config': {
        'branding': {'venue_name': 'The Vesopa Kitchen', 'footer_message': 'Diolch! Thank you.'},
      },
    }, venue: _venue, clerk: _clerk);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    box.read(journalProvider.notifier).state = JournalState(
      loaded: true,
      sales: sales ??
          [
            _sale(refunds: [Refund(id: 'r', amountMinor: 640, kind: 'card', reason: 'Wrong item: 2× Flat white', by: 'Meirion', at: _today(0, 35), lines: const {0: 2})]),
            _small(207, 320, minute: 18),
            _small(206, 6175, place: 'Table 2', kind: 'qr', items: 7, minute: 17),
            _small(205, 1840, customer: 'Rhys (takeaway)', kind: 'tap', clerk: 'Meirion', items: 3, minute: 16),
            _small(204, 690, items: 2, minute: 10),
            _small(203, 4215, place: 'Table 4', kind: 'machine', items: 5, minute: 9),
          ],
    );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tp.theme(b, font: font),
          // As the counter's menu opens it.
          home: page ?? Scaffold(appBar: AppBar(title: Text(tr('Sales'))), body: const SalesPage()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return (api, box);
  }

  Future<void> press(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    // Down the list as a person does: a row further on is not built yet.
    for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
      await tester.drag(find.byKey(const ValueKey('receipts')), const Offset(0, -80));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  const ipad = Size(1180, 876);
  const phone = Size(393, 852);

  group('The list', () {
    testWidgets('an iPad has the chosen receipt beside it; search and filters', (tester) async {
      final key = GlobalKey();
      final (api, _) = await open(tester, ipad, key);
      expect(tester.takeException(), isNull);
      expect(api.asked.single, endsWith(' 1000'));
      // 6 here, 2 more on the other till; the one both have is once.
      expect(find.text('8 receipts', findRichText: true), findsOneWidget);
      expect(find.text('£6.40 back', findRichText: true), findsOneWidget);
      expect(find.byType(ReceiptView), findsOneWidget);
      expect(find.text('£6.40 back to the card'), findsOneWidget);
      expect(find.text('£18.20 can still go back.'), findsOneWidget);
      expect(find.text('This device · Meirion', findRichText: true), findsNothing);
      await _shot(tester, key, dir, 'receipts-ipad-light');

      await press(tester, 'receipt-207');
      expect(find.text('Paid £3.20 in cash'), findsOneWidget);
      await press(tester, 'filter-cash');
      expect(find.byKey(const ValueKey('receipt-208')), findsNothing);
      expect(find.byKey(const ValueKey('receipt-A1B2C3D4')), findsOneWidget);
      await press(tester, 'filter-refunded');
      expect(find.byKey(const ValueKey('receipt-208')), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-207')), findsNothing);
      await press(tester, 'filter-all');
      await tester.enterText(find.byKey(const ValueKey('receipts-search')), 'table 11');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('receipt-C0FFEE00')), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-208')), findsNothing);
      // A card the till's own Dojo took: no Refund, and where instead.
      expect(find.text('Paid by card on Main till. Refund it there.'), findsOneWidget);
      expect(find.byKey(const ValueKey('refund')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('receipts-search')), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No receipt like that'), findsOneWidget);
    });

    testWidgets('sales from before midnight are under their own day; the figures are today\'s', (tester) async {
      DateTime ago(int days, int h) => DateTime(_now.year, _now.month, _now.day - days, h, 5);
      await open(tester, phone, GlobalKey(), sales: [
        _small(9, 320, minute: 20),
        _sale(id: 'old-8', number: 8, at: ago(1, 21), clerk: 'Meirion Hughes'),
        _sale(id: 'old-7', number: 7, at: ago(1, 13)),
        _sale(id: 'old-6', number: 6, at: ago(5, 13)),
      ]);
      // One here and the other till's three today; the old ones are not in it.
      expect(find.text('4 receipts', findRichText: true), findsOneWidget);
      expect(find.text('End of day has not been run since ${dayWords(ago(5, 13))}.'), findsOneWidget);
      expect(find.text('Today'), findsNWidgets(2), reason: 'the day key and the heading');
      await tester.scrollUntilVisible(find.byKey(const ValueKey('receipt-8')), 80, scrollable: find.descendant(of: find.byKey(const ValueKey('receipts')), matching: find.byType(Scrollable)));
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('2 receipts · £49.20'), findsOneWidget);
      expect(find.text('8 · 21:05 · 4 items · Meirion'), findsOneWidget, reason: 'the time only, and the first name');
      await tester.scrollUntilVisible(find.byKey(const ValueKey('receipt-6')), 80, scrollable: find.descendant(of: find.byKey(const ValueKey('receipts')), matching: find.byType(Scrollable)));
      expect(find.text('1 receipt · £24.60'), findsOneWidget);
    });

    testWidgets('search and filters with days: a heading has only what was found, the figures stay today\'s', (tester) async {
      DateTime ago(int days, int h) => DateTime(_now.year, _now.month, _now.day - days, h, 5);
      await open(tester, ipad, GlobalKey(), sales: [
        _small(9, 320, minute: 20),
        _sale(id: 'old-8', number: 8, at: ago(1, 23), place: 'Table 21', refunds: [Refund(id: 'r', amountMinor: 640, kind: 'card', reason: 'Cold', by: 'Meirion', at: ago(0, 0))]),
        _sale(id: 'old-7', number: 7, at: ago(1, 13), place: 'Table 21'),
      ]);
      String heading(DateTime d) => 'day-${d.year}-${d.month}-${d.day}';
      expect(find.byKey(ValueKey(heading(_now))), findsOneWidget);
      await press(tester, 'filter-refunded');
      expect(find.byKey(ValueKey(heading(_now))), findsNothing, reason: 'nothing of today\'s went back');
      expect(find.byKey(ValueKey(heading(ago(1, 1)))), findsOneWidget);
      expect(find.text('1 receipt · £24.60'), findsOneWidget);
      expect(find.text('4 receipts', findRichText: true), findsOneWidget);
      expect(find.text('£6.40 back', findRichText: true), findsNothing, reason: 'it went back on yesterday\'s sale');
      await press(tester, 'filter-all');
      await tester.enterText(find.byKey(const ValueKey('receipts-search')), 'table 21');
      await tester.pumpAndSettle();
      expect(find.text('2 receipts · £49.20'), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-9')), findsNothing);
      // Picked from the menu, the day is every till's and needs no heading.
      await tester.enterText(find.byKey(const ValueKey('receipts-search')), '');
      await press(tester, 'receipts-day');
      await press(tester, 'day-yesterday');
      expect(find.byKey(ValueKey(heading(ago(1, 1)))), findsNothing);
      expect(find.text('3 receipts', findRichText: true), findsOneWidget);
      expect(find.text('£6.40 back', findRichText: true), findsOneWidget);
      expect(find.textContaining('End of day has not been run'), findsNothing);
    });

    testWidgets('day headings and the quiet line fit, with letters twice the size', (tester) async {
      final old = DateTime(_now.year, _now.month, _now.day - 6, 13);
      for (final size in const [Size(320, 568), Size(844, 390), Size(810, 1080), Size(1080, 810)]) {
        await open(tester, size, GlobalKey(), text: 2, sales: [_small(9, 320), _sale(id: 'old-8', number: 8, at: old, total: 1234567)]);
        expect(tester.takeException(), isNull, reason: '$size');
        await press(tester, 'receipt-8');
        expect(tester.takeException(), isNull, reason: '$size');
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      }
    });

    testWidgets('a refund on another till shows on the open receipt too, when the list is asked for again', (tester) async {
      final (api, _) = await open(tester, ipad, GlobalKey());
      await press(tester, 'receipt-207');
      await press(tester, 'receipt-A1B2C3D4');
      expect(find.text('£2.00 refunded'), findsNothing);
      api.refunds[_Api.cashId] = [
        {'id': 'x', 'amount_minor': 200, 'reason': 'Cold', 'staff_name': 'Sian', 'note': 'Receipt A1B2C3D4 (cash)', 'at': _today(0, 40).toUtc().toIso8601String()},
      ];
      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(find.text('-£2.00'), findsWidgets);
      expect(find.text('£2.00 back in cash'), findsOneWidget, reason: 'the receipt beside the list says so as well');
    });

    test('the day before, by the calendar, with its own total', () {
      // Half past midnight on the night after the clocks go forward: 24 hours
      // earlier is two days ago by the calendar.
      expect(dayBefore(DateTime(2026, 3, 30, 0, 30)), DateTime(2026, 3, 29));
      expect(dayBefore(DateTime(2027, 1, 1, 0, 5)), DateTime(2026, 12, 31));
      SaleRecord at(DateTime d) => _sale(id: '$d', at: d);
      final days = byDay([at(DateTime(2026, 12, 25)), at(DateTime(2026, 12, 24, 23, 59, 59)), at(DateTime(2026, 12, 24)), at(DateTime(2026, 12, 23, 23, 59))]);
      expect([for (final d in days) (d.day.day, d.sales.length)], [(25, 1), (24, 2), (23, 1)]);
    });

    testWidgets('yesterday comes from the back office, and opens like any other', (tester) async {
      final key = GlobalKey();
      final (api, _) = await open(tester, phone, key);
      await press(tester, 'receipts-day');
      await press(tester, 'day-yesterday');
      expect(api.asked.length, 2);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('1 receipt', findRichText: true), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-208')), findsNothing);
      await press(tester, 'receipt-FEEDBEEF');
      expect(find.text('Receipt FEEDBEEF'), findsOneWidget);
      expect(find.text('Scone'), findsOneWidget);
    });

    testWidgets('with no connection this device\'s own sales are still there', (tester) async {
      final key = GlobalKey();
      final api = _Api()..down = true;
      await open(tester, phone, key, fake: api);
      expect(find.byKey(const ValueKey('receipt-208')), findsOneWidget);
      expect(find.text('No connection: only the sales of this device are here.'), findsOneWidget);
      await _shot(tester, key, dir, 'receipts-phone-offline');
      api.down = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('No connection: only the sales of this device are here.'), findsNothing);
      expect(find.byKey(const ValueKey('receipt-A1B2C3D4')), findsOneWidget);
    });

    testWidgets('a phone: the list, then one receipt, then the paper', (tester) async {
      final key = GlobalKey();
      await open(tester, phone, key);
      await _shot(tester, key, dir, 'receipts-phone');
      await press(tester, 'receipt-208');
      expect(find.text('Receipt 208'), findsOneWidget);
      expect(find.text('Today 00:21'), findsOneWidget);
      expect(find.text('4 items · Meirion'), findsOneWidget);
      expect(find.text('£6.40 refunded'), findsOneWidget);
      expect(find.byTooltip('Print again'), findsOneWidget);
      expect(find.byTooltip('Email it'), findsOneWidget);
      await _shot(tester, key, dir, 'receipt-phone');
      await press(tester, 'receipt-paper');
      expect(find.byType(ReceiptView), findsOneWidget);
      await _shot(tester, key, dir, 'receipt-phone-paper');
    });
  });

  group('The refund', () {
    Future<List<RefundPlan>> sheet(WidgetTester tester, GlobalKey key, {SaleRecord? sale, bool cashOnly = false, Size size = phone, Brightness b = Brightness.light, double text = 1}) async {
      final plans = <RefundPlan>[];
      await open(
        tester,
        size,
        key,
        b: b,
        text: text,
        page: RefundSheet(
          sale: sale,
          reasons: const ['Wrong item', 'Not happy', 'Cold', 'Never came', 'Something else'],
          manager: 'Meirion',
          cashOnly: cashOnly,
          run: (_, plan) async {
            plans.add(plan);
            return Refund(id: 'r', amountMinor: plan.amountMinor, kind: 'card', reason: plan.reason, by: 'Meirion', at: _now, lines: plan.lines);
          },
        ),
      );
      return plans;
    }

    testWidgets('by item: what, how and why, done', (tester) async {
      final key = GlobalKey();
      final plans = await sheet(tester, key, sale: _sale());
      expect(find.text('Refund receipt 208'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('refund-next'))).onPressed, isNull, reason: 'nothing chosen yet');
      await press(tester, 'refund-more-0');
      await press(tester, 'refund-more-0');
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('refund-more-0'))).onPressed, isNull, reason: 'two were sold');
      expect(find.text('£3.20 each · 2 sold'), findsOneWidget);
      expect(find.text('2 items'), findsOneWidget);
      expect(find.text('Up to £24.60 can go back.'), findsOneWidget);
      await _shot(tester, key, dir, 'refund-1');
      await press(tester, 'refund-next');
      expect(find.text('To the same card'), findsOneWidget);
      expect(find.text('£6.40 to the card that paid. Meirion approves it.'), findsOneWidget);
      await _shot(tester, key, dir, 'refund-2');
      await tester.tap(find.text('Cold'));
      await tester.pumpAndSettle();
      expect(find.text('Refund £6.40'), findsOneWidget);
      await press(tester, 'refund-go');
      final plan = plans.single;
      expect((plan.amountMinor, plan.route, plan.reason, plan.items), (640, RefundRoute.toCard, 'Cold', '2× Flat white'));
      expect(plan.lines, {0: 2});
      expect(find.text('£6.40 refunded'), findsOneWidget);
      expect(find.text('Back to the card that paid'), findsOneWidget);
      expect(find.text('2 Flat white · Cold'), findsOneWidget);
      for (final k in ['refund-print', 'refund-email', 'refund-done']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget);
      }
      await _shot(tester, key, dir, 'refund-3');
    });

    testWidgets('everything that is left, in cash; Back goes back a step', (tester) async {
      final key = GlobalKey();
      final plans = await sheet(tester, key,
          sale: _sale(refunds: [Refund(id: 'r', amountMinor: 640, kind: 'cash', reason: 'Cold', by: 'Sam', at: _now, lines: const {0: 2})]));
      expect(find.byKey(const ValueKey('refund-more-0')), findsNothing, reason: 'the coffees have gone back');
      expect(find.textContaining('already back'), findsOneWidget);
      await _shot(tester, key, dir, 'refund-1-some-back');
      await press(tester, 'refund-everything');
      expect(find.text('£18.20'), findsOneWidget);
      await press(tester, 'refund-next');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('What is coming back?'), findsOneWidget);
      await press(tester, 'refund-next');
      await press(tester, 'refund-route-cash');
      expect(find.text('£18.20 from the drawer. Meirion approves it.'), findsOneWidget);
      await press(tester, 'refund-go');
      expect((plans.single.amountMinor, plans.single.route, plans.single.items), (1820, RefundRoute.cash, ''));
      expect(plans.single.lines, {1: 1, 2: 1});
      expect(find.text('Everything · Wrong item'), findsOneWidget);
    });

    testWidgets('an amount over what is left is refused', (tester) async {
      final key = GlobalKey();
      final plans = await sheet(tester, key, sale: _sale());
      bool next() => tester.widget<FilledButton>(find.byKey(const ValueKey('refund-next'))).onPressed != null;
      await press(tester, 'refund-amount');
      final field = find.byKey(const ValueKey('refund-minor'));
      expect(next(), isFalse);
      await tester.enterText(field, '24.61');
      await tester.pumpAndSettle();
      expect(find.text('Only £24.60 can go back.'), findsOneWidget);
      expect(next(), isFalse);
      await tester.enterText(field, '5,50');
      await tester.pumpAndSettle();
      expect(next(), isTrue);
      await press(tester, 'refund-next');
      await press(tester, 'refund-route-machine');
      await press(tester, 'refund-go');
      expect((plans.single.amountMinor, plans.single.route, plans.single.lines), (550, RefundRoute.machine, const <int, int>{}));
    });

    testWidgets('no receipt starts at an amount, on the machine or in cash', (tester) async {
      final key = GlobalKey();
      final plans = await sheet(tester, key);
      expect(find.text('Refund without a receipt'), findsOneWidget);
      expect(find.byKey(const ValueKey('refund-items')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('refund-minor')), '12');
      await tester.pumpAndSettle();
      await press(tester, 'refund-next');
      expect(find.byKey(const ValueKey('refund-route-toCard')), findsNothing);
      expect(find.byKey(const ValueKey('refund-route-machine')), findsOneWidget);
      await press(tester, 'refund-go');
      expect((plans.single.amountMinor, plans.single.route), (1200, RefundRoute.cash));
      expect(find.byKey(const ValueKey('refund-email')), findsNothing, reason: 'no sale to email');
    });

    testWidgets('a Bangladesh venue gives cash only; a split bill caps the card', (tester) async {
      final key = GlobalKey();
      await sheet(tester, key, cashOnly: true);
      await tester.enterText(find.byKey(const ValueKey('refund-minor')), '12');
      await tester.pumpAndSettle();
      await press(tester, 'refund-next');
      expect(find.byKey(const ValueKey('refund-route-machine')), findsNothing);
      expect(find.byKey(const ValueKey('refund-route-cash')), findsOneWidget);

      final split = _sale(payments: const [Paid(kind: 'cash', amountMinor: 1460), Paid(kind: 'tap', amountMinor: 1000, reference: _tapId)]);
      final plans = await sheet(tester, GlobalKey(), sale: split);
      await press(tester, 'refund-everything');
      await press(tester, 'refund-next');
      expect(find.text('Only £10.00 can go back to this card'), findsOneWidget);
      await press(tester, 'refund-route-toCard');
      await press(tester, 'refund-go');
      expect(plans.single.route, isNot(RefundRoute.toCard));
    });

    testWidgets('on an iPad, for real: the card, the record, and not offered again', (tester) async {
      final key = GlobalKey();
      final (api, box) = await open(tester, ipad, key, sales: [_sale()]);
      await press(tester, 'refund');
      expect(find.byType(Dialog), findsOneWidget);
      await press(tester, 'refund-more-0');
      await press(tester, 'refund-more-0');
      await _shot(tester, key, dir, 'refund-ipad');
      await press(tester, 'refund-next');
      await press(tester, 'refund-go');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(api.cardRefunds, [(_tapId, 640)]);
      final (path, body) = api.posts.single;
      expect(path, '/till/events');
      expect(body, containsPair('kind', 'refund'));
      expect(body, containsPair('order_id', 'mine-208'));
      expect(body, containsPair('amount_minor', 640));
      expect(body, containsPair('reason', 'Wrong item: 2× Flat white'));
      expect(body, containsPair('staff_name', 'Meirion'));
      expect(body, containsPair('line_nos', [0, 1]));
      await press(tester, 'refund-done');
      expect(box.read(journalProvider).sales.single.refundedMinor, 640);
      expect(find.text('£18.20 can still go back.'), findsOneWidget);
      await press(tester, 'refund');
      expect(find.byKey(const ValueKey('refund-more-0')), findsNothing);
      expect(find.byKey(const ValueKey('refund-more-1')), findsOneWidget);
    });

    testWidgets('cash on another till\'s receipt: recorded against it, and kept here', (tester) async {
      final (api, box) = await open(tester, phone, GlobalKey());
      await press(tester, 'receipt-A1B2C3D4');
      await press(tester, 'refund');
      await press(tester, 'refund-more-1');
      await press(tester, 'refund-next');
      expect(find.byKey(const ValueKey('refund-route-toCard')), findsNothing);
      await press(tester, 'refund-go');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(find.text('Give it to the customer from the drawer'), findsOneWidget);
      expect(api.posts.single.$2, containsPair('order_id', _Api.cashId));
      expect(api.posts.single.$2, containsPair('line_nos', [2]));
      expect(box.read(journalProvider).given[_Api.cashId]!.single.amountMinor, 320);
      await press(tester, 'refund-done');
      expect(find.text('£3.70 can still go back.'), findsOneWidget, reason: 'before the back office says so');
    });

    testWidgets('given back on another till in the meantime: refused, nothing moves', (tester) async {
      final (api, _) = await open(tester, phone, GlobalKey());
      await press(tester, 'receipt-A1B2C3D4');
      await press(tester, 'refund');
      await press(tester, 'refund-everything');
      await press(tester, 'refund-next');
      api.refunds[_Api.cashId] = [
        {'id': 'theirs', 'amount_minor': 690, 'at': _now.toUtc().toIso8601String(), 'reason': 'Cold'},
      ];
      await press(tester, 'refund-go');
      expect(find.text('This receipt has already been refunded in full.'), findsOneWidget);
      expect(find.text('Refund £6.90'), findsOneWidget, reason: 'still on the step');
      expect(api.posts, isEmpty);

      // And with no connection, another till's receipt is not refunded blind.
      api
        ..refunds = {}
        ..down = true;
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await press(tester, 'refund-go');
      expect(find.textContaining('The refund did not go through'), findsOneWidget);
      expect(api.posts, isEmpty);
    });
  });

  // ---- Nothing overflows ----------------------------------------------------------------

  final long = _sale(
    place: 'Function room upstairs, table 12',
    clerk: 'Gwenllian Rhydderch-Jones',
    lines: const [
      SoldLine(name: 'Flat white with an extra shot', category: 'Coffee', quantity: 12, totalMinor: 4640, detail: 'Oat milk · Large · Extra hot please', parts: 2),
      SoldLine(name: 'Halloumi and roasted pepper toastie', category: 'Food', quantity: 1, totalMinor: 850, parts: 1),
      SoldLine(name: 'Welsh cakes', category: 'Food', quantity: 1, totalMinor: 125970, parts: 1),
    ],
    refunds: [Refund(id: 'r', amountMinor: 850, kind: 'card', reason: 'The kitchen made the wrong one: 1× Halloumi and roasted pepper toastie', by: 'Gwenllian Rhydderch-Jones', at: _today(0, 35), lines: const {1: 1})],
  );
  for (final (name, size) in const [
    ('small phone', Size(320, 568)),
    ('phone', Size(393, 852)),
    ('phone lying down', Size(852, 393)),
    ('small phone lying down', Size(568, 320)),
    ('iPad upright', Size(820, 1180)),
    ('iPad mini upright', Size(744, 1133)),
    ('iPad', Size(1024, 768)),
    ('large iPad', Size(1366, 1024)),
  ]) {
    for (final (text, b) in const [(1.0, Brightness.dark), (1.6, Brightness.light)]) {
      testWidgets('fits a $name, letters at $text, ${b.name}', (tester) async {
        final key = GlobalKey();
        final file = 'fit-${name.replaceAll(' ', '-')}-$text';
        final fake = _Api()..down = text > 1; // with its quiet line
        await open(tester, size, key, b: b, text: text, fake: fake, sales: [long, _small(207, 320), _small(206, 6175, place: 'Table 2', kind: 'qr', items: 7)]);
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, '$file-list');
        final beside = find.byKey(const ValueKey('pane-mine-208')).evaluate().isNotEmpty;
        expect(beside, size.width >= 700 && size.height >= 700, reason: 'beside the list on an iPad only');
        if (!beside) {
          await press(tester, 'receipt-208');
          await tester.drag(find.byType(ListView).last, const Offset(0, -900));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, '$file-receipt');
        await press(tester, 'refund');
        await press(tester, 'refund-more-0');
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, '$file-refund-1');
        await press(tester, 'refund-amount');
        await tester.enterText(find.byKey(const ValueKey('refund-minor')), '99999999');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await press(tester, 'refund-items');
        await press(tester, 'refund-next');
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, '$file-refund-2');
        await press(tester, 'refund-route-cash');
        await press(tester, 'refund-go');
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('refund-done')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, '$file-refund-3');
      });
    }
  }

  testWidgets('in Welsh, and the keys are big enough to press', (tester) async {
    await tester.runAsync(() async {
      await Lang.load();
      await Lang.setMine('cy');
    });
    addTearDown(() => Lang.setMine(null));
    final key = GlobalKey();
    await open(tester, phone, key, b: Brightness.dark);
    expect(find.text('Derbynebau'), findsOneWidget);
    expect(find.text('8 derbynneb', findRichText: true), findsOneWidget);
    await _shot(tester, key, dir, 'receipts-phone-welsh-dark');
    await press(tester, 'receipt-208');
    await _shot(tester, key, dir, 'receipt-phone-welsh-dark');
    for (final k in ['refund', 'receipt-print', 'receipt-email', 'receipt-paper', 'receipt-more']) {
      expect(tester.getSize(find.byKey(ValueKey(k))).height, greaterThanOrEqualTo(48), reason: k);
    }
    await press(tester, 'refund');
    for (final k in ['refund-items', 'refund-amount', 'refund-more-1', 'refund-fewer-1', 'refund-next']) {
      expect(tester.getSize(find.byKey(ValueKey(k))).height, greaterThanOrEqualTo(48), reason: k);
    }
    expect(tester.takeException(), isNull);
  });
}

const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
