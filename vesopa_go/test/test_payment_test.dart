// Test card payments and voids in the books (2026-12-25).
//
// A sale paid with a test card is not money: it is marked, says Test, and is
// left out of the takings, the Z and the member's points, unless the venue is
// a practice one. An item voided after the kitchen has it is in the back
// office's void log, once.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/day_report.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/receipts.dart';
import 'package:vesopa_go/counter/ui/refund_page.dart' show RefundRoute, refundRoutesFor;
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/payloads.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/reader/tap_to_earn.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';

class _Api extends TapApi {
  final sent = <({String path, Map<String, Object?> body})>[];

  /// A connection that takes its time, while it is not done.
  Completer<void>? slow;

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    sent.add((path: path, body: body));
    await slow?.future;
    return const {};
  }

  List<Map<String, Object?>> to(String path) => [for (final s in sent) if (s.path == path) s.body];

  // The Vesopa Reader reads Mo's loyalty card, and the points are given.
  int asked = 0;
  final earned = <({int points, int spendMinor})>[];

  @override
  Future<Map<String, dynamic>> readerJob(String readerId, {required String id, required String kind, int amountMinor = 0, String? purpose, String? prompt}) async {
    asked++;
    return const {};
  }

  @override
  Future<Map<String, dynamic>> readerJobStatus(String readerId, String id) async => const {
        'job': {'state': 'done', 'result': {'status': 'read', 'outcome': 'ok', 'holder': {'kind': 'member', 'id': 'm1'}}},
      };

  @override
  Future<Member> member(String number) async => _mo;

  @override
  Future<double> earnPoints(String customerId, {required int points, required int spendMinor, required String orderId}) async {
    earned.add((points: points, spendMinor: spendMinor));
    return 20;
  }
}

const _burger = Product(id: 'p1', name: 'Burger', priceMinor: 1000, category: 'food', plu: 7, stations: ['kp1']);
const _mo = Member(id: 'm1', name: 'Mo', pointsPerPound: 1, earns: true);
const _sam = Clerk(id: 2, name: 'Sam', pin: '9999');

Tender _paid(int minor, String kind, [String? reference, int tip = 0]) =>
    Tender(id: '$kind-$minor', amountMinor: minor, tipMinor: tip, kind: kind, at: DateTime(2026, 12, 25, 12), reference: reference);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Journal.persist = false;
  late _Api api;
  late ProviderContainer box;
  late TapSession tap;

  Future<void> open([String office = 'arms@venue.test']) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    // Read before the first sale, as it is in the app: two things put in the
    // outbox at once then lost the first of them, the sale itself.
    await SharedPreferences.getInstance();
    api = _Api()
      ..token = 'signed in'
      ..office = office;
    box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    tap = box.read(tapProvider.notifier);
    tap.debugLoad(const {'staff': [], 'products': [], 'config': {}},
        venue: Venue(name: 'The Arms', office: office, mode: VenueMode.standalone), clerk: const Clerk(id: 1, name: 'Alex', pin: '1234'));
  }

  /// A £10 sale for a member with a voucher, paid as [tenders] say.
  Future<Bill> sell(List<Tender> tenders) async {
    final id = tap.openTab('Sale').id;
    tap.addLine(id, _burger);
    tap.setMember(id, _mo);
    tap.setVoucher(id, 'V1', 0);
    for (final t in tenders) {
      tap.addTender(id, t);
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
    return box.read(tapProvider).lastClosed!;
  }

  test('a test card alone: marked, no points, and the voucher is not used up', () async {
    await open();
    await sell([_paid(400, 'machine', 'test:pi_1'), _paid(600, 'tap', 'test:2')]);
    final sale = api.to('/till/orders').single;
    expect(sale['training'], isTrue);
    expect(sale['points_earned'], 0);
    expect(api.to('/api/loyalty/points'), isEmpty);
    expect(api.to('/api/vouchers/redeem'), isEmpty);
  });

  test('real money is filed as it always was, and nothing is lost on the way', () async {
    for (final t in [_paid(1000, 'cash'), _paid(1000, 'machine', 'manual:test:1'), _paid(1000, 'tap', 'pi_1'), _paid(1000, 'machine')]) {
      await open();
      await sell([t]);
      final sale = api.to('/till/orders').single;
      expect(sale.containsKey('training'), isFalse, reason: '${t.kind} ${t.reference}');
      expect([sale['total_minor'], sale['discount_minor'], sale['points_earned'], sale['notes']], [1000, 0, 10, null]);
      expect(api.to('/api/loyalty/points').single['points'], 10);
      expect(api.to('/api/vouchers/redeem'), hasLength(1));
    }
  });

  test('all of a sale is kept on the device at once, not as each is sent', () async {
    await open();
    api.slow = Completer();
    await sell([_paid(1000, 'cash')]);
    expect([for (final s in api.sent) s.path], ['/till/orders'], reason: 'the sale is still on its way');
    final kept = jsonDecode((await SharedPreferences.getInstance()).getString('vesopa_go_outbox')!) as List;
    expect([for (final e in kept) (e as Map)['path']], ['/till/orders', '/api/loyalty/points', '/api/vouchers/redeem']);
    api.slow!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect([for (final s in api.sent) s.path], ['/till/orders', '/api/loyalty/points', '/api/vouchers/redeem']);
    expect(jsonDecode((await SharedPreferences.getInstance()).getString('vesopa_go_outbox')!), isEmpty);
  });

  test('part test, part cash: only the cash is money', () async {
    await open();
    final bill = await sell([_paid(400, 'machine', 'test:pi_1', 100), _paid(600, 'cash', null, 50)]);
    final sale = api.to('/till/orders').single;
    expect(sale.containsKey('training'), isFalse);
    expect([sale['subtotal_minor'], sale['discount_minor'], sale['total_minor'], sale['gratuity_minor'], sale['points_earned']], [1000, 400, 600, 50, 6]);
    expect([for (final p in sale['payments'] as List) (p as Map)['method']], ['cash']);
    expect(sale['notes'], 'Test card payment £4.00: no money was taken');
    final earn = api.to('/api/loyalty/points').single;
    expect([earn['points'], earn['spend_minor']], [6, 600]);
    expect(bill.totalMinor, 1000);
  });

  test('items off after a test card paid a part: never less than nothing is filed', () async {
    await open();
    final id = tap.openTab('Sale').id;
    tap.addLine(id, _burger);
    tap.addTender(id, _paid(900, 'machine', 'test:pi_1'));
    tap.setDiscount(id, fixedMinor: 500);
    tap.addTender(id, _paid(1, 'cash'));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final sale = api.to('/till/orders').single;
    expect([sale['total_minor'], sale['discount_minor']], [0, 1000]);
    final kept = box.read(journalProvider.notifier).record(box.read(tapProvider).lastClosed!, categoryNames: const {});
    final r = DayReport.of([kept]);
    expect([kept.takenMinor, r.netMinor, r.grossMinor - r.discountMinor], [0, 0, 0]);
  });

  test('what goes back is only what came in', () async {
    await open();
    final journal = box.read(journalProvider.notifier);
    final all = journal.record(await sell([_paid(1000, 'machine', 'test:pi_1')]), categoryNames: const {});
    expect(refundElsewhere(all), 'Paid with a test card: no money was taken, so there is nothing to give back.');

    // Taken by the version before, which made no mark: known by its reference.
    final before = SaleRecord.fromJson({...all.toJson(), 'pay': const [{'k': 'machine', 'a': 600, 'r': 'test:pi_1'}, {'k': 'tap', 'a': 400, 'r': 'test:2'}]});
    expect(before.isTest, isFalse);
    expect(refundElsewhere(before), 'Paid with a test card: no money was taken, so there is nothing to give back.');
    expect(refundElsewhere(before, practice: true), isNull, reason: 'a pretend payment counts in a practice venue');
    final mixed = SaleRecord.fromJson({...all.toJson(), 'pay': const [{'k': 'machine', 'a': 600, 'r': 'test:pi_1'}, {'k': 'cash', 'a': 400}]});
    expect(refundElsewhere(mixed), isNull);

    // The real card is found behind the test one, for what it paid.
    const real = '0b0f0b9c-6d9e-4c43-9a51-7c1f9f1e0a01';
    final part = journal.record(await sell([_paid(400, 'machine', 'test:pi_1'), _paid(600, 'machine', real)]), categoryNames: const {});
    expect(refundElsewhere(part), isNull);
    expect(part.cardPayment!.reference, real);
    expect(refundRoutesFor(part), contains(RefundRoute.toCard));
    expect([part.refundableMinor, itemsMinor(part, [1]), cardLeft(part), lineValues(part).single], [600, 600, 600, 600]);
  });

  group('a loyalty card tapped after the sale', () {
    Future<void> after(WidgetTester tester, List<Tender> tenders, {String office = 'arms@venue.test'}) async {
      VesopaReaders.paired.value = const [PairedReader(id: 'r1', name: 'Bar', key: 'k')];
      addTearDown(() => VesopaReaders.paired.value = const []);
      final id = await tester.runAsync(() async {
        await open(office);
        final id = tap.openTab('Sale').id;
        tap.addLine(id, _burger);
        for (final t in tenders) {
          tap.addTender(id, t);
        }
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return id;
      });
      await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: MaterialApp(home: Scaffold(body: TapToEarn(orderId: id!, spendMinor: 1000))),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 30));
    }

    testWidgets('earns nothing for a test card, and is not asked for', (tester) async {
      await after(tester, [_paid(1000, 'machine', 'test:pi_1')]);
      expect(find.byType(ListTile), findsNothing);
      expect([api.asked, api.earned], [0, isEmpty]);
    });

    testWidgets('earns on the real money alone', (tester) async {
      await after(tester, [_paid(400, 'machine', 'test:pi_1'), _paid(600, 'cash')]);
      expect(api.earned, [(points: 6, spendMinor: 600)]);
    });

    testWidgets('earns as it did on a real sale', (tester) async {
      await after(tester, [_paid(1000, 'cash')]);
      expect(api.earned, [(points: 10, spendMinor: 1000)]);
    });

    testWidgets('and in a practice venue, where a pretend payment counts', (tester) async {
      await after(tester, [_paid(1000, 'tap', 'test:1')], office: 'demo.1@vesopa.invalid');
      expect(api.earned, [(points: 10, spendMinor: 1000)]);
    });
  });

  test('a practice venue keeps its own sales as they are', () async {
    await open('demo.1@vesopa.invalid');
    final bill = await sell([_paid(1000, 'tap', 'test:1')]);
    final sale = api.to('/till/orders').single;
    expect(sale.containsKey('training'), isFalse);
    expect([sale['total_minor'], sale['points_earned']], [1000, 10]);
    expect(api.to('/api/loyalty/points'), hasLength(1));
    final kept = box.read(journalProvider.notifier).record(bill, categoryNames: const {});
    expect(kept.isTest, isFalse);
    expect(DayReport.of([kept]).netMinor, 1000);
  });

  test('the day, the Z and the receipts leave test cards out, and say Test', () async {
    await open();
    final journal = box.read(journalProvider.notifier);
    for (final t in [
      [_paid(1000, 'cash')],
      [_paid(1000, 'machine', 'test:pi_1', 100)],
      [_paid(400, 'tap', 'test:2'), _paid(600, 'machine', 'pi_2')],
    ]) {
      journal.record(await sell(t), categoryNames: const {});
    }
    final sales = box.read(journalProvider).sales;
    expect([for (final s in sales) receiptTitle(s)], ['Part test · Mo', 'Test · Mo', 'Mo']);
    expect(findReceipts(sales, query: 'mo'), hasLength(3));

    final r = DayReport.of(sales);
    expect([r.sales, r.grossMinor, r.discountMinor, r.netMinor], [2, 2000, 400, 1600]);
    expect([r.cashMinor, r.cardMinor, r.tapMinor, r.machineMinor, r.tipsMinor], [1000, 600, 0, 600, 0]);
    expect(r.testMinor, 1400);
    expect([r.byProduct.single.count, r.byClerk.single.minor, r.byHour.values.single], [2, 1600, 1600]);
    final day = dayFigures(sales);
    expect([day.count, day.takenMinor], [2, 1600]);

    // Kept on the device, the mark is still there after a restart; one from
    // before it was made has none, and counts.
    final again = SaleRecord.fromJson(sales[1].toJson());
    expect(again.isTest, isTrue);
    expect(SaleRecord.fromJson({...sales[1].toJson(), 'pay': const [{'k': 'machine', 'a': 1000, 'r': 'test:pi_1'}]}).isTest, isFalse);

    // Cash given back for a test sale did leave the drawer.
    Refund back(String kind) => Refund(id: kind, amountMinor: 300, kind: kind, reason: '', by: 'Sam', at: DateTime(2026, 12, 25));
    final z = DayReport.of([again.withRefund(back('cash')).withRefund(back('card'))]);
    expect([z.sales, z.netMinor, z.refundCashMinor, z.refundCardMinor, z.cashInDrawerMinor], [0, 0, 300, 0, -300]);
  });

  group('an item voided after the kitchen has it', () {
    Bill fired({int quantity = 3}) {
      final id = tap.openTab('Sale').id;
      tap.addLine(id, _burger);
      tap.changeQuantity(id, box.read(tapProvider).bills[id]!.lines.single.id, quantity - 1);
      tap.send(id);
      return box.read(tapProvider).bills[id]!;
    }

    test('is in the void log once: who, who approved, why, how many and how much', () async {
      await open();
      final bill = fired();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      api.sent.clear();
      tap.voidLine(bill.id, bill.lines.single.id, quantity: 2, reason: 'Kitchen error', approvedBy: _sam);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final v = api.to('/till/voids').single;
      expect([v['office'], v['order_id'], v['clerk_pin'], v['reason'], v['items'], v['scope'], v['amount_minor']],
          ['arms@venue.test', bill.id, '1234', 'Kitchen error', '2x Burger (approved by Sam)', 'item', 2000]);
      expect('${v['id']}'.length, lessThanOrEqualTo(36));
      expect(api.to('/till/kitchen/tickets').single['kind'], 'void');
    });

    test('and not again when the whole bill is closed with its own', () async {
      await open();
      final bill = fired();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      api.sent.clear();
      tap.voidLine(bill.id, bill.lines.single.id, quantity: 3, reason: 'Walked out', approvedBy: _sam, logged: false);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(api.to('/till/voids'), isEmpty);
      expect(api.to('/till/kitchen/tickets'), hasLength(1));
    });

    test('however long it is, it fits what the back office keeps', () {
      final v = voidPayload('b1', id: 'v1', office: 'arms@venue.test', terminal: 'iPhone', reason: 'r' * 400, items: 'i' * 600, scope: 'item', amountMinor: 1);
      expect(['${v['reason']}'.length, '${v['items']}'.length], [255, 500]);
      final by = voidPayload('b1', id: 'v1', office: 'arms@venue.test', terminal: 'iPhone', reason: 'r', items: 'i' * 600, scope: 'sale', amountMinor: 1, approvedBy: 'Sam');
      expect('${by['items']}', hasLength(500));
      expect(by['items'], endsWith('... (approved by Sam)'), reason: 'who approved it is never what is cut');
    });
  });
}
