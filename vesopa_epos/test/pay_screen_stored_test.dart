/// The Pay screen stores what it changes (bug hunt 2026-12-10, ids 12, 13,
/// 14, 73): its discount and service charge go on the bill before any tender
/// is written, a bill is closed and queued once, the service charge reaches
/// the back office, VAT on a whole-bill offer is what was charged, and the
/// points spent are the ones the bill actually used.
library;

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_epos/data/commerce.dart';
import 'package:vesopa_epos/data/local/database.dart';
import 'package:vesopa_epos/data/order_repository.dart';
import 'package:vesopa_epos/data/pricing_engine.dart';

void main() {
  late AppDatabase db;
  late OrderRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = OrderRepository(db);
  });

  tearDown(() => db.close());

  // £10.00 at 20% VAT.
  const meal = Product(
    pluId: 1,
    name: 'Meal',
    priceMinor: 1000,
    taxPercentage: 20,
    stockQuantity: 0,
    printToReceipt: true,
    renewsMembership: false,
    isModifier: false,
  );

  Future<List<Map<String, dynamic>>> queued() async => [
        for (final e in await db.select(db.outboxEntries).get())
          if (e.entity == 'order') jsonDecode(e.payload) as Map<String, dynamic>,
      ];

  group('a discount keyed on the Pay screen (id 12)', () {
    test('is stored, so the discounted payment closes and queues the bill', () async {
      final id = await repo.openOrder();
      await repo.addLine(id, meal);
      await repo.addLine(id, meal);
      // What _applyManualDiscount now does: £5 off a £20 bill.
      await repo.applyDiscount(id, 500);
      await repo.settle(id, 'card', 1500);

      final order = await repo.orderOnce(id);
      expect(order!.status, 'closed');
      expect(order.totalMinor, 1500);
      final sent = await queued();
      expect(sent, hasLength(1));
      expect(sent.single['total_minor'], 1500);
    });

    test('storePayScreen writes only what changed, and nothing on a closed bill', () async {
      final id = await repo.openOrder();
      await repo.addLine(id, meal);
      await repo.storePayScreen(id, manualDiscountMinor: 200, gratuityBp: 0);
      expect((await repo.orderOnce(id))!.totalMinor, 800);
      // Untouched on the screen: the bill's own discount stands.
      await repo.storePayScreen(id, gratuityBp: 0);
      expect((await repo.orderOnce(id))!.manualDiscountMinor, 200);
      await repo.settle(id, 'cash', 800);
      await repo.storePayScreen(id, manualDiscountMinor: 0, gratuityBp: 1000);
      expect((await repo.orderOnce(id))!.totalMinor, 800, reason: 'a closed bill is not repriced');
    });
  });

  group('a service charge added on the Pay screen (id 13)', () {
    test('is in the stored total, and the sale is queued once with every payment', () async {
      final id = await repo.openOrder();
      await repo.addLine(id, meal);
      await repo.addLine(id, meal);
      await repo.setGratuity(id, 125); // 12.5% on £20.00 (tenths of a percent)
      final order = (await repo.orderOnce(id))!;
      expect(order.totalMinor, 2250);
      expect(order.discountMinor, 0, reason: 'the service charge is not a negative discount');
      expect(order.taxMinor, 333, reason: 'no VAT on the service charge');

      // The finding's case: card £10, card £10, cash £2.50, as one settle.
      final closed = await repo.settleAll(id, const [
        TenderRecord(method: 'card', amountMinor: 1000),
        TenderRecord(method: 'card', amountMinor: 1000),
        TenderRecord(method: 'cash', amountMinor: 250),
      ]);
      expect(closed, isTrue);
      final sent = await queued();
      expect(sent, hasLength(1), reason: 'queued once');
      expect((sent.single['payments'] as List), hasLength(3), reason: 'with the £2.50 cash');
      expect(sent.single['total_minor'], 2250);
      expect(sent.single['service_minor'], 250);
      expect(sent.single['gratuity_bp'], 125);
      expect(sent.single.containsKey('gratuity_minor'), isFalse,
          reason: 'not also sent as a gratuity, or the report would count it twice');
    });

    test('a payment after the bill closed is never queued again', () async {
      final id = await repo.openOrder();
      await repo.addLine(id, meal);
      await repo.settle(id, 'card', 1000);
      await repo.settle(id, 'cash', 100);
      expect(await queued(), hasLength(1));
    });

    test('a bill with no service charge sends none', () async {
      final id = await repo.openOrder();
      await repo.addLine(id, meal);
      await repo.settle(id, 'cash', 1000);
      expect((await queued()).single.containsKey('service_minor'), isFalse);
    });
  });

  group('VAT on a whole-bill offer (id 14)', () {
    PricedLine line(int price, {double tax = 20, String id = 'l1'}) => PricedLine(
          id: id,
          pluid: 1,
          name: 'Thing',
          quantity: 1,
          unitPriceMinor: price,
          taxPercentage: tax,
        );
    const tenOffBill = Promotion(
      id: 1,
      name: '10% off the bill',
      kind: 'percent',
      value: 100, // tenths of a percent
      scope: 'order',
    );

    test('is worked out on what was charged', () {
      final totals = const PricingEngine(promotions: [tenOffBill]).price(
        [line(10000)],
        dealMinor: 0,
      );
      expect(totals.totalMinor, 9000);
      expect(totals.taxMinor, 1500);
    });

    test('and with a manual discount on top, shares both', () {
      final totals = const PricingEngine(promotions: [tenOffBill]).price(
        [line(10000)],
        dealMinor: 0,
        manualDiscountMinor: 500,
      );
      expect(totals.totalMinor, 8500);
      expect(totals.taxMinor, 1417); // 8500 - 8500/1.2
    });

    test('a zero-rated line takes its share, so the taxed line is not over-reduced', () {
      final totals = const PricingEngine(promotions: [tenOffBill]).price(
        [line(5000), line(5000, tax: 0, id: 'l2')],
        dealMinor: 0,
      );
      expect(totals.totalMinor, 9000);
      expect(totals.taxMinor, 750); // 4500 at 20%
    });
  });

  group('points spent when the bill clamps them (id 73)', () {
    test('are the share of the points for the money they took off', () {
      expect(redeemedPointsFor(500, valueMinor: 500, offMinor: 200), 200);
      expect(redeemedPointsFor(500, valueMinor: 500, offMinor: 500), 500);
      expect(redeemedPointsFor(333.33333, valueMinor: 1000, offMinor: 250), 83.33333);
      expect(redeemedPointsFor(500, valueMinor: 500, offMinor: 0), 0);
    });
  });
}
