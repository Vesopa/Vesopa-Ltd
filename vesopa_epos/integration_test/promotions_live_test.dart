// Promotions on the till, run on a real Windows machine against The Vesopa
// Kitchen's LIVE back office: its real offers, its real mix & match deals and
// its real catalogue, pulled through the till's own sync code.
//
//     flutter test integration_test/promotions_live_test.dart -d windows \
//       --dart-define=VESOPA_EMAIL=… --dart-define=VESOPA_PASSWORD=…
//
// Read-only on the venue: it signs in, reads, rings items into an in-memory
// database and checks what the till charges and what it would send. Nothing
// is written to the back office and no sale is uploaded.

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_epos/data/commerce.dart';
import 'package:vesopa_epos/data/local/database.dart';
import 'package:vesopa_epos/data/order_repository.dart';
import 'package:vesopa_epos/data/pricing_engine.dart';
import 'package:vesopa_epos/data/sync_service.dart';

const email = String.fromEnvironment('VESOPA_EMAIL');
const password = String.fromEnvironment('VESOPA_PASSWORD');
const base = 'https://backoffice.vesopaepos.com';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late String terminalToken;
  late AppDatabase db;
  late CommerceRepository commerce;
  late List<Product> catalogue;

  setUpAll(() async {
    if (email.isEmpty || password.isEmpty) {
      fail('Supply an account: --dart-define=VESOPA_EMAIL=… '
          '--dart-define=VESOPA_PASSWORD=…');
    }
    SharedPreferences.setMockInitialValues({});
    final res = await http.post(
      Uri.parse('$base/api/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password, 'terminal': true}),
    );
    expect(res.statusCode, 200, reason: 'could not sign in: ${res.body}');
    terminalToken =
        (jsonDecode(res.body) as Map<String, dynamic>)['terminalToken'] as String;

    db = AppDatabase.forTesting(NativeDatabase.memory());
    final sync = SyncService(
      db,
      apiBase: base,
      wsUrl: 'wss://backoffice.vesopaepos.com',
      office: email,
    );
    await sync.pullCatalogue();
    await sync.pullDeals();
    catalogue = await db.select(db.products).get();

    commerce = CommerceRepository(
      apiBase: base,
      office: email,
      terminalToken: terminalToken,
    );
    await commerce.loadPromotions();
  });

  tearDownAll(() => db.close());

  Product product(String name) =>
      catalogue.firstWhere((p) => p.name == name && !p.isModifier);

  Promotion promo(String name) =>
      commerce.promotions.firstWhere((p) => p.name == name);

  test('the real offers and catalogue arrived', () {
    // ignore: avoid_print
    print('LIVE: ${catalogue.length} products, '
        '${commerce.promotions.length} offers: '
        '${commerce.promotions.map((p) => '${p.name} [${p.scope}]').join(', ')}');
    expect(catalogue, isNotEmpty);
    expect(commerce.promotions.map((p) => p.name), contains('Happy hour drinks'));
    expect(product('Coca-Cola').departmentName, 'Drinks');
  });

  // The Kitchen's own happy hour: 20% off the Drinks department, 17:00-19:00.
  // Its badge shows on the Coca-Cola button; the bill used to charge in full.
  test('happy hour takes 20% off Coca-Cola on the real bill', () async {
    final happyHour = promo('Happy hour drinks');
    final at1730 = DateTime(2026, 12, 8, 17, 30);
    final engine = PricingEngine(promotions: [happyHour], now: at1730);
    final cola = product('Coca-Cola');
    expect(
      engine.badgeFor(
        pluid: cola.pluId,
        department: cola.departmentName,
        group: cola.groupName,
      )?.badgeText,
      '20% OFF',
      reason: 'the button shows the offer',
    );

    final repo = OrderRepository(
      db,
      promotions: () => [happyHour],
      now: () => at1730,
    );
    final id = await repo.openOrder();
    await repo.addLine(id, cola, qty: 2);
    final order = await repo.watchOrder(id).first;
    // ignore: avoid_print
    print('LIVE: 2 x Coca-Cola at 17:30 -> subtotal ${order.subtotalMinor}, '
        'total ${order.totalMinor}');
    expect(order.subtotalMinor, cola.priceMinor * 2);
    expect(order.totalMinor, (cola.priceMinor * 2 * 0.8).round());

    // At 19:00 it is over for anything rung now; the two rung at 17:30 keep
    // their happy-hour price (owner, 2026-12-08: keep the price rung at).
    final late = OrderRepository(
      db,
      promotions: () => [happyHour],
      now: () => DateTime(2026, 12, 8, 19, 0),
    );
    await late.addLine(id, cola, consolidate: false);
    expect((await late.watchOrder(id).first).totalMinor,
        (cola.priceMinor * 2 * 0.8).round() + cola.priceMinor);
  });

  // Every offer and deal the Kitchen runs, on one basket, through the same
  // path the sale screen, the Pay key and the upload use.
  test('a full basket with every live offer and deal agrees everywhere',
      () async {
    final at1730 = DateTime(2026, 12, 8, 17, 30);
    final repo = OrderRepository(
      db,
      promotions: () => commerce.promotions,
      now: () => at1730,
    );
    final id = await repo.openOrder();
    await repo.addLine(id, product('Coca-Cola'), qty: 2);
    await repo.addLine(id, product('Mojito'));
    await repo.addLine(id, product('Espresso Martini'));
    await repo.addLine(id, product('Chips'), qty: 3);

    final order = await repo.watchOrder(id).first;
    final lines = await repo.linesOnce(id);
    final deals = await repo.dealsOn(id);
    final totals = PricingEngine(promotions: commerce.promotions, now: at1730)
        .price(
      OrderRepository.pricedLines(
          lines, await repo.placesOf(lines.map((l) => l.pluId))),
      dealMinor: deals.totalSavingMinor,
    );
    // ignore: avoid_print
    print('LIVE basket: gross ${totals.grossMinor}, offers ${totals.promoMinor} '
        '(${totals.appliedPromotions.join(', ')}), deals ${totals.dealMinor} '
        '(${deals.deals.map((d) => '${d.name} x${d.times}').join(', ')}), '
        'total ${totals.totalMinor}; stored total ${order.totalMinor}');
    expect(order.totalMinor, totals.totalMinor,
        reason: 'the Pay key and the check panel must agree');
    expect(totals.promoMinor, greaterThan(0));

    await repo.settle(id, 'cash', order.totalMinor);
    final entry = (await db.select(db.outboxEntries).get())
        .lastWhere((e) => e.entity == 'order');
    final sent = (jsonDecode(entry.payload)['lines'] as List)
        .cast<Map<String, dynamic>>();
    final colaLine = sent.firstWhere((l) => l['name'] == 'Coca-Cola');
    // ignore: avoid_print
    print('LIVE upload Coca-Cola line: discount ${colaLine['discount_minor']} '
        '"${colaLine['promotion_name']}"');
    expect(colaLine['promotion_name'], 'Happy hour drinks');
    expect(colaLine['discount_minor'], greaterThan(0));
  });
}
