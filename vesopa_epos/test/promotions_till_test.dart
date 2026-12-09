/// Promotions on the till, checked against The Vesopa Kitchen's real offers
/// (backoffice.vesopaepos.com/api/promotions/public, 2026-12-08):
///
///  * "Happy hour drinks": 20% off the Drinks DEPARTMENT, 17:00-19:00.
///  * "Weekday lunch 10%": 10% off the whole sale.
///  * Mix & match "2 Cocktails for £16", "3 Pints for £10" ...
///
/// Each group below is one bug found by debugging the till signed in as the
/// Kitchen's manager. See docs/TASKS-2026-12-08-epos-promotions.md.
library;

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_epos/data/commerce.dart';
import 'package:vesopa_epos/data/local/database.dart';
import 'package:vesopa_epos/data/mix_match_engine.dart';
import 'package:vesopa_epos/data/order_repository.dart';
import 'package:vesopa_epos/data/pricing_engine.dart';

// A Friday at 17:30: inside the Kitchen's happy hour.
final happyHourFriday = DateTime(2026, 12, 4, 17, 30);

const happyHour = Promotion(
  id: 1,
  name: 'Happy hour drinks',
  kind: 'percent',
  value: 200,
  scope: 'department',
  scopeValue: 'Drinks',
  startTime: '17:00:00',
  endTime: '19:00:00',
  badgeText: '20% OFF',
  priority: 10,
);

const softDrinksGroup = Promotion(
  id: 2,
  name: 'Soft drinks 50p off',
  kind: 'amount',
  value: 50,
  scope: 'group',
  scopeValue: 'Soft Drinks',
);

const cola = Product(
  pluId: 100,
  name: 'Coca-Cola',
  priceMinor: 250,
  taxPercentage: 20,
  stockQuantity: 0,
  printToReceipt: true,
  renewsMembership: false,
  isModifier: false,
  departmentName: 'Drinks',
  groupName: 'Soft Drinks',
);

const burger = Product(
  pluId: 150,
  name: 'Burger',
  priceMinor: 1200,
  taxPercentage: 20,
  stockQuantity: 0,
  printToReceipt: true,
  renewsMembership: false,
  isModifier: false,
  departmentName: 'Mains',
  groupName: 'Food',
);

void main() {
  group('a department or group offer reaches the bill', () {
    late AppDatabase db;
    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.into(db.products).insert(cola);
      await db.into(db.products).insert(burger);
    });
    tearDown(() => db.close());

    // The button showed "20% OFF" and the bill charged the full £2.50: the
    // lines were priced with no department, so `covers` never matched.
    test('the stored total takes the happy hour off a Drinks item', () async {
      final repo = OrderRepository(
        db,
        promotions: () => const [happyHour],
        now: () => happyHourFriday,
      );
      final id = await repo.openOrder();
      await repo.addLine(id, cola, qty: 2);
      await repo.addLine(id, burger);

      final order = await repo.watchOrder(id).first;
      expect(order.subtotalMinor, 1700);
      // 20% of £5.00 of cola; the burger is not a drink.
      expect(order.totalMinor, 1700 - 100);
    });

    // Owner, 2026-12-08: "Keep the price rung at".
    test('a drink rung in happy hour keeps its price when paid after it',
        () async {
      var clock = DateTime(2026, 12, 4, 18, 50);
      final repo = OrderRepository(
        db,
        promotions: () => const [happyHour],
        now: () => clock,
      );
      final id = await repo.openOrder();
      await repo.addLine(id, cola, qty: 2);
      clock = DateTime(2026, 12, 4, 19, 10);
      await repo.recalculate(id);
      expect((await repo.watchOrder(id).first).totalMinor, 400);

      // One rung after 19:00 is full price, on the same bill.
      await repo.addLine(id, cola, consolidate: false);
      expect((await repo.watchOrder(id).first).totalMinor, 400 + 250);
    });

    test('a group offer comes off too', () async {
      final repo = OrderRepository(db, promotions: () => const [softDrinksGroup]);
      final id = await repo.openOrder();
      await repo.addLine(id, cola, qty: 3);
      final order = await repo.watchOrder(id).first;
      expect(order.totalMinor, 750 - 150);
    });

    test('the lines the screens price carry department and group', () async {
      final repo = OrderRepository(db);
      final id = await repo.openOrder();
      await repo.addLine(id, cola);
      final lines = await repo.linesOnce(id);
      final places = await repo.placesOf(lines.map((l) => l.pluId));
      final priced = OrderRepository.pricedLines(lines, places);
      expect(priced.single.department, 'Drinks');
      expect(priced.single.group, 'Soft Drinks');
    });

    // The back office's Promotions chart reads epos_order_lines.promotion_name
    // and discount_minor; the till never sent either, so it was always empty.
    test('the sale sent to the back office names the offer on each line',
        () async {
      final repo = OrderRepository(
        db,
        promotions: () => const [happyHour],
        now: () => happyHourFriday,
      );
      final id = await repo.openOrder();
      await repo.addLine(id, cola, qty: 2);
      await repo.addLine(id, burger);
      final order = await repo.watchOrder(id).first;
      await repo.settle(id, 'cash', order.totalMinor);

      final entry = (await db.select(db.outboxEntries).get())
          .singleWhere((e) => e.entity == 'order');
      final lines = (jsonDecode(entry.payload)['lines'] as List)
          .cast<Map<String, dynamic>>();
      final colaLine = lines.singleWhere((l) => l['plu_id'] == 100);
      expect(colaLine['discount_minor'], 100);
      expect(colaLine['promotion_id'], 1);
      expect(colaLine['promotion_name'], 'Happy hour drinks');
      final burgerLine = lines.singleWhere((l) => l['plu_id'] == 150);
      expect(burgerLine['discount_minor'], 0);
      expect(burgerLine['promotion_name'], isNull);
    });
  });

  group('when an offer is on', () {
    test('a happy hour ending at 19:00 is over at 19:00', () {
      expect(happyHour.activeAt(DateTime(2026, 12, 4, 18, 59)), isTrue);
      expect(happyHour.activeAt(DateTime(2026, 12, 4, 19, 0)), isFalse);
      expect(happyHour.activeAt(DateTime(2026, 12, 4, 17, 0)), isTrue);
    });

    // A Friday-only late bar, 22:00-02:00. At 01:00 on Saturday it is still
    // Friday night's offer; the mask said Saturday was off, so it stopped at
    // midnight.
    test('an overnight window belongs to the day it started', () {
      const lateBar = Promotion(
        id: 3,
        name: 'Late bar',
        kind: 'percent',
        value: 100,
        scope: 'order',
        daysOfWeek: '0000100',
        startTime: '22:00',
        endTime: '02:00',
      );
      expect(lateBar.activeAt(DateTime(2026, 12, 4, 23, 0)), isTrue); // Fri
      expect(lateBar.activeAt(DateTime(2026, 12, 5, 1, 0)), isTrue); // Sat 1am
      expect(lateBar.activeAt(DateTime(2026, 12, 5, 23, 0)), isFalse); // Sat
      expect(lateBar.activeAt(DateTime(2026, 12, 4, 1, 0)), isFalse); // Fri 1am
    });

    // The till keeps the list it fetched; one left on overnight kept
    // yesterday's last-day offer.
    test('an offer past its end date stops on a till that was left on', () {
      final p = Promotion.fromJson({
        'id': 4,
        'name': 'Christmas week',
        'kind': 'percent',
        'value': 100,
        'scope': 'order',
        'starts_on': '2026-12-20T00:00:00.000Z',
        'ends_on': '2026-12-27T00:00:00.000Z',
      });
      expect(p.activeAt(DateTime(2026, 12, 19, 12)), isFalse);
      expect(p.activeAt(DateTime(2026, 12, 20, 12)), isTrue);
      expect(p.activeAt(DateTime(2026, 12, 27, 23, 59)), isTrue);
      expect(p.activeAt(DateTime(2026, 12, 28, 0, 1)), isFalse);
    });
  });

  group('whole-sale offers', () {
    PricedLine item(int unit) => PricedLine(
          id: 'a',
          pluid: 1,
          name: 'Item',
          quantity: 1,
          unitPriceMinor: unit,
        );

    // Two stacking 10% offers on £100 are £10 then £9, not £10 and £10.
    test('a second stacking percentage is taken from what is left', () {
      const a = Promotion(
          id: 1, name: 'A', kind: 'percent', value: 100, scope: 'order',
          stackable: true, priority: 2);
      const b = Promotion(
          id: 2, name: 'B', kind: 'percent', value: 100, scope: 'order',
          stackable: true, priority: 1);
      final t = const PricingEngine(promotions: [a, b])
          .price([item(10000)], dealMinor: 0);
      expect(t.promoMinor, 1900);
      expect(t.totalMinor, 8100);
    });

    // "Can combine with other offers" unticked means it does not combine.
    test('an offer that does not stack is not added to one that does', () {
      const a = Promotion(
          id: 1, name: 'A', kind: 'percent', value: 100, scope: 'order',
          stackable: true, priority: 2);
      const b = Promotion(
          id: 2, name: 'B', kind: 'amount', value: 500, scope: 'order',
          priority: 1);
      final t = const PricingEngine(promotions: [a, b])
          .price([item(10000)], dealMinor: 0);
      expect(t.promoMinor, 1000);
      expect(t.appliedPromotions, ['A']);
    });
  });

  group('mix & match', () {
    const twoFor16 = MixMatchDeal(
      id: 1,
      name: '2 Cocktails for £16',
      triggerQty: 2,
      dealPriceMinor: 1600,
      active: true,
    );
    const threeFor10 = MixMatchDeal(
      id: 2,
      name: '3 for £10',
      triggerQty: 3,
      dealPriceMinor: 1000,
      active: true,
    );
    OrderLine line(int plu, int unit, double qty) => OrderLine(
          id: 'l$plu',
          orderId: 'o',
          pluId: plu,
          name: 'P$plu',
          quantity: qty,
          unitPriceMinor: unit,
          taxPercentage: 20,
          lineDiscountMinor: 0,
        );

    // Both deals cover the same three £6 items. "3 for £10" saves £8; "2 for
    // £16" saves nothing on them (2 x £6 = £12 < £16). Sorted by deal price,
    // the £16 deal went first, did not fire, then "3 for £10" did: fine. But
    // with 2 for £11 (saves £1) before 3 for £10 (saves £8) on 3 items, the
    // weaker deal ate two of them and the customer lost £7.
    test('the deal that saves the customer most goes first', () {
      const twoFor11 = MixMatchDeal(
        id: 3,
        name: '2 for £11',
        triggerQty: 2,
        dealPriceMinor: 1100,
        active: true,
      );
      final engine = MixMatchEngine(
        const [twoFor11, threeFor10],
        const {
          3: {1},
          2: {1},
        },
      );
      final r = engine.apply([line(1, 600, 3)]);
      expect(r.totalSavingMinor, 800);
      expect(r.deals.single.name, '3 for £10');
    });

    test('an item already on a line offer is not discounted again by a deal',
        () {
      final engine = MixMatchEngine(const [twoFor16], const {
        1: {139, 140},
      });
      final r = engine.apply(
        [line(139, 950, 1), line(140, 1050, 1)],
        excludePlus: const {139},
      );
      expect(r.totalSavingMinor, 0);
    });
  });

  group('offers kept for offline', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    // Fetched into memory only: a till that started without the internet
    // charged full price all through happy hour, though its deals (cached in
    // the database) still worked.
    test('a till that starts offline still has the last offers', () async {
      final online = CommerceRepository(
        apiBase: 'https://example.test',
        office: 'manager@vesopa.co.uk',
        client: MockClient((_) async => http.Response(
            jsonEncode([
              {
                'id': 1,
                'name': 'Happy hour drinks',
                'kind': 'percent',
                'value': 200,
                'scope': 'department',
                'scope_value': 'Drinks',
              }
            ]),
            200)),
      );
      expect((await online.loadPromotions()).single.name, 'Happy hour drinks');

      final offline = CommerceRepository(
        apiBase: 'https://example.test',
        office: 'manager@vesopa.co.uk',
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      expect((await offline.loadPromotions()).single.name, 'Happy hour drinks');
    });
  });
}
