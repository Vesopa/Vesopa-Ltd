import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:scrumv_express/app/mode.dart';
import 'package:scrumv_express/customer/data/models.dart';
import 'package:scrumv_express/customer/ui/checkout_page.dart';

import 'customer_flow_test.dart' show pumpApp, menuJson, venuePath, openMenuTab, trackerJson;
import 'support/fake_server.dart';

/// The launch review's fixes (2026-12-17): the offer shown is the offer
/// charged, a lost answer cannot place an order twice, and the payment sent is
/// one the café takes.
void main() {
  test('an offer is the server\'s sum: rounded down, nothing under the minimum', () {
    final o = Offer.fromJson({'percent': 10, 'min_spend_minor': 1000, 'label': '10% off'})!;
    expect(o.discountFor(999), 0);
    expect(o.discountFor(1000), 100);
    expect(o.discountFor(1999), 199);
    expect(Offer.fromJson({}), isNull);
    expect(Offer.fromJson({'percent': 0}), isNull);
  });

  test('the payment sent is one the café takes', () {
    DeliveryInfo info(bool card, bool cash) => DeliveryInfo.fromJson({'available': true, 'pay': {'card': card, 'cash': cash}});
    expect(CheckoutPage.payFor(null, info(true, false)), 'card');
    expect(CheckoutPage.payFor('cash', info(true, false)), 'card');
    expect(CheckoutPage.payFor(null, info(false, true)), 'cash');
    expect(CheckoutPage.payFor('card', info(true, true)), 'card');
    expect(CheckoutPage.payFor(null, info(true, true)), 'cash');
  });

  testWidgets('a lost answer is retried with the same key; the offer is shown and charged', (tester) async {
    final server = await pumpApp(tester, mode: AppMode.customer);
    final menu = menuJson();
    (menu['venue'] as Map<String, dynamic>)['offer'] = {'percent': 10, 'min_spend_minor': 0, 'label': 'Launch 10% off'};
    server.on('GET $venuePath', menu);
    server.on('GET $venuePath/delivery', {
      'available': true, 'open': true, 'radius_miles': 5, 'fee_minor': 250, 'min_order_minor': 0, 'minutes': 40, 'pay': {'card': false, 'cash': true},
    });
    server.on('POST $venuePath/delivery/check', {'postcode': 'SA8 4EG', 'distance_m': 800, 'distance_miles': 0.5, 'within': true, 'radius_m': 8047});
    var calls = 0;
    server.handle('POST $venuePath/delivery/order', (r) {
      calls++;
      if (calls == 1) throw http.ClientException('connection reset');
      return FakeServerResponse.json({'public_id': 'pub123', 'number': 42, 'total_minor': 1105, 'status': 'placed'}, status: 201);
    });
    server.handle('GET /api/public/dinein/order/pub123', (r) => FakeServerResponse.json(trackerJson('placed', 'pending')));
    await tester.pumpAndSettle();
    await openMenuTab(tester);
    await tester.tap(find.text('Full breakfast'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View basket'));
    await tester.pumpAndSettle();
    expect(find.text('Launch 10% off'), findsOneWidget);
    expect(find.text('-£0.95'), findsOneWidget);
    expect(find.text('£11.05'), findsOneWidget, reason: '£9.50 - £0.95 + £2.50 delivery');
    await tester.tap(find.text('Go to checkout'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Sam');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone'), '07700 900123');
    await tester.enterText(find.widgetWithText(TextFormField, 'Postcode'), 'sa84eg');
    await tester.enterText(find.widgetWithText(TextFormField, 'House number and street'), '1 Parc Ynysderw');
    await tester.tap(find.textContaining('Place order'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No internet connection'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.tap(find.textContaining('Place order'));
    await tester.pumpAndSettle();
    final sent = server.sent('POST $venuePath/delivery/order');
    expect(sent, hasLength(2));
    final first = sent[0].headers['Idempotency-Key'];
    expect(first, isNotNull);
    expect(first!.length, greaterThan(20));
    expect(sent[1].headers['Idempotency-Key'], first, reason: 'the retry cannot become a second order');
    expect(find.text('ORDER 42'), findsOneWidget);
  });
}
