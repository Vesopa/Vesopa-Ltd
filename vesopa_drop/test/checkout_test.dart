import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_drop/core/api.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/data/models.dart';
import 'package:vesopa_drop/data/orders.dart';
import 'package:vesopa_drop/main.dart';

import 'ordering_test.dart' as o;
import 'support.dart';

Widget appWith(http.Client client) => ProviderScope(
  overrides: [
    configProvider.overrideWithValue(config),
    apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: client)),
  ],
  child: const VesopaDropApp(),
);

/// Chicken Curry with chips (£11.95) into the basket, then to checkout.
Future<void> toCheckout(WidgetTester tester, http.Client client) async {
  tallPhone(tester);
  await tester.pumpWidget(appWith(client));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Scrum V Café & Bistro'));
  await tester.pumpAndSettle();
  await o.openDish(tester, 'Lunch', 'Chicken Curry');
  await tester.tap(find.text('Chips').last);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('add')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('basket-bar')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('checkout')));
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester, {String postcode = 'sa84eg'}) async {
  await tester.enterText(find.byKey(const Key('name')), 'Rhys Evans');
  await tester.enterText(find.byKey(const Key('phone')), '07700 900123');
  await tester.enterText(find.byKey(const Key('line1')), '12 Herbert Street');
  await tester.enterText(find.byKey(const Key('postcode')), postcode);
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pumpAndSettle();
}

Future<void> place(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('place')));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('checkout rules', () {
    test('postcodes are tidied, and nonsense refused', () {
      expect(tidyPostcode('sa84eg'), 'SA8 4EG');
      expect(tidyPostcode(' SW1A 1aa '), 'SW1A 1AA');
      expect(tidyPostcode('hello'), isNull);
    });

    test('a restaurant offer is taken off as the server does: over the minimum spend, rounded down', () {
      final o = Offer.fromJson({'percent': 10, 'min_spend_minor': 2000, 'label': null})!;
      expect(o.discountFor(1999), 0);
      expect(o.discountFor(2395), 239);
      expect(o.text, '10% off over £20.00');
      expect(Offer.fromJson({'percent': 0}), isNull);
      expect(Offer.fromJson(null), isNull);
    });

    test('the delivery fee follows the restaurant\'s free-over amount', () {
      final i = DeliveryInfo.fromJson({'available': true, 'fee_minor': 250, 'free_over_minor': 3000});
      expect(i.feeFor(2999), 250);
      expect(i.feeFor(3000), 0);
    });

    test('a delivery on its way names the driver; delivered finishes it', () {
      TrackedOrder t(String status, String state) => TrackedOrder.fromJson({
        'public_id': 'x',
        'number': 1,
        'status': status,
        'total_minor': 100,
        'delivery': {'state': state, 'driver': 'Sam'},
      });
      final out = t('ready', 'out');
      expect(out.headline, 'On its way to you');
      expect(out.steps.map((s) => s.label), contains('On the way with Sam'));
      expect(out.steps.where((s) => s.now).single.label, 'On the way with Sam');
      expect(out.finished, isFalse);
      expect(t('served', 'delivered').finished, isTrue);
      expect(t('rejected', 'waiting').headline, 'The restaurant could not take this order');
    });
  });

  testWidgets('a guest delivery order goes to the restaurant, once, and can be tracked', (tester) async {
    final seen = Seen();
    await toCheckout(tester, fakeServer(seen: seen));
    expect(find.textContaining('Delivers within 3 miles'), findsOneWidget);
    await fill(tester);
    expect(find.text('Delivers to you · 1.2 miles away'), findsOneWidget);
    expect(seen.bodiesTo('/api/public/dinein/venue/pontardawe-rfc/delivery/check').last, {'postcode': 'SA8 4EG'});
    expect(find.text('£2.50'), findsOneWidget); // under £30, so the fee applies
    expect(find.text('£14.45'), findsOneWidget);
    await tester.tap(find.text('Cash to the driver'));
    await tester.pumpAndSettle();
    expect(find.text('Place order · £14.45'), findsOneWidget);
    await place(tester);

    final sent = seen.requests.where((r) => r.path.endsWith('/delivery/order')).toList();
    expect(sent, hasLength(1));
    expect(sent.single.headers['Idempotency-Key'], hasLength(32));
    expect(sent.single.body, {
      'name': 'Rhys Evans',
      'phone': '07700 900123',
      'address': {'line1': '12 Herbert Street', 'postcode': 'SA8 4EG'},
      'pay': 'cash',
      'lines': [
        {
          'item_id': sent.single.body['lines'][0]['item_id'],
          'qty': 1,
          'add_ons': [253],
        },
      ],
    });
    expect(find.text('Order 1042'), findsOneWidget);
    expect(find.text('Sent to the restaurant'), findsOneWidget);
    expect(find.text('Order sent to the restaurant'), findsOneWidget);

    // back home: the basket is empty and the order is under Orders
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('basket-bar')), findsNothing);
    await tester.tap(find.bySemanticsLabel('Orders'));
    await tester.pumpAndSettle();
    expect(find.text('Scrum V Café & Bistro'), findsWidgets);
    expect(find.textContaining('Delivery ·'), findsOneWidget);
  });

  testWidgets('missing details are named before anything is sent', (tester) async {
    final seen = Seen();
    await toCheckout(tester, fakeServer(seen: seen));
    await place(tester);
    expect(find.text('Please add your name.'), findsOneWidget);
    expect(seen.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('outside the delivery area: refused, with collection offered', (tester) async {
    final seen = Seen();
    await toCheckout(tester, fakeServer(seen: seen, within: false));
    await fill(tester, postcode: 'CF10 1AA');
    expect(find.textContaining('Outside the delivery area'), findsOneWidget);
    await tester.tap(find.text('Cash to the driver'));
    await place(tester);
    expect(find.text('That postcode is outside this restaurant\'s delivery area.'), findsOneWidget);
    expect(seen.requests.where((r) => r.path.endsWith('/delivery/order')), isEmpty);
  });

  testWidgets('the server\'s refusal is shown, and a retry is the same order', (tester) async {
    final seen = Seen();
    var first = true;
    await toCheckout(
      tester,
      fakeServer(
        seen: seen,
        onOrder: (_) {
          if (first) {
            first = false;
            return http.Response('{"error":"The kitchen is very busy. Please try again in a minute."}', 503);
          }
          return http.Response('{"public_id":"abc123","number":1042,"total_minor":1445,"status":"placed"}', 200);
        },
      ),
    );
    await fill(tester);
    await tester.tap(find.text('Cash to the driver'));
    await place(tester);
    expect(find.text('The kitchen is very busy. Please try again in a minute.'), findsOneWidget);
    await place(tester);
    final keys = seen.requests.where((r) => r.path.endsWith('/delivery/order')).map((r) => r.headers['Idempotency-Key']).toList();
    expect(keys, hasLength(2));
    expect(keys[0], keys[1]);
    expect(find.text('Order 1042'), findsOneWidget);
  });

  /// A total and what is to be paid, on the button.
  List<String> onButton(WidgetTester tester) => [
    for (final t in tester.widgetList<Text>(find.descendant(of: find.byKey(const Key('place')), matching: find.byType(Text)))) t.data!,
  ];

  testWidgets('a delivery paid by card: the payment page, and Pay on the order until it is paid', (tester) async {
    final seen = Seen();
    await toCheckout(
      tester,
      fakeServer(
        seen: seen,
        tracked: {
          'public_id': 'abc123',
          'number': 1042,
          'status': 'awaiting_payment',
          'total_minor': 1445,
          'lines': [],
          'pay': {'url': '/api/public/dinein/order/abc123/pay', 'state': 'created', 'can_pay_at_bar': true},
          'delivery': {'state': 'waiting', 'fee_minor': 250},
        },
      ),
    );
    await fill(tester);
    await tester.tap(find.text('Pay now by card'));
    await tester.pumpAndSettle();
    expect(onButton(tester), ['Pay £14.45 and order']);
    await place(tester);
    expect(seen.bodiesTo('/api/public/dinein/venue/pontardawe-rfc/delivery/order').single['pay'], 'card');
    expect(find.text('Waiting for payment'), findsOneWidget);
    expect(find.byKey(const Key('pay')), findsOneWidget);
  });

  // The server's route for a collection never opens a payment page, whatever
  // the restaurant has switched on for its tables and deliveries.
  for (final (how, required) in [('takes cards online', false), ('takes only cards online', true)]) {
    testWidgets('a collection is paid for when it is collected, also where the restaurant $how', (tester) async {
      final menu = openMenu();
      (menu['venue'] as Map)
        ..['online_pay'] = true
        ..['online_pay_required'] = required;
      final seen = Seen();
      await toCheckout(
        tester,
        fakeServer(
          seen: seen,
          menu: menu,
          tracked: {
            'public_id': 'abc123',
            'number': 1042,
            'status': 'placed',
            'total_minor': 1195,
            'lines': [],
            'pay': null,
            'delivery': null,
          },
        ),
      );
      // Chosen for a delivery first: it does not come along.
      await tester.tap(find.text('Pay now by card'));
      await tester.pumpAndSettle();
      expect(onButton(tester).single, startsWith('Pay £'));

      await tester.tap(find.text('Collection').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('line1')), findsNothing);
      expect(find.text('Pay now by card'), findsNothing);
      expect(onButton(tester), ['Place order · £11.95', 'Pay when you collect']);
      await tester.tap(find.text('Delivery').last);
      await tester.pumpAndSettle();
      expect(onButton(tester).single, startsWith('Pay £'));
      await tester.tap(find.text('Collection').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('name')), 'Rhys');
      await tester.enterText(find.byKey(const Key('phone')), '07700900123');
      await place(tester);
      final sent = seen.bodiesTo('/api/public/dinein/venue/pontardawe-rfc/order').single;
      expect(sent.keys, unorderedEquals(['name', 'phone', 'lines']));
      expect(find.text('Sent to the restaurant'), findsOneWidget);
      expect(find.byKey(const Key('pay')), findsNothing);
    });
  }

  testWidgets('no restaurant delivers right now: the app starts on collection, and delivery says why', (tester) async {
    final seen = Seen();
    await toCheckout(tester, fakeServer(seen: seen, delivery: {'available': false, 'reason': 'Delivery is off for now.'}));
    // Never offered as if it could be delivered.
    expect(find.byKey(const Key('line1')), findsNothing);
    expect(onButton(tester).last, 'Pay when you collect');
    await tester.tap(find.text('Delivery').first);
    await tester.pumpAndSettle();
    expect(find.text('Delivery is off for now.'), findsOneWidget);
    await tester.tap(find.text('Collect instead'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('line1')), findsNothing);
  });

  testWidgets('a restaurant that does not deliver says so on its card and its page', (tester) async {
    tallPhone(tester);
    await tester.pumpWidget(appWith(fakeServer(seen: Seen(), delivery: {'available': false})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delivery').first);
    await tester.pumpAndSettle();
    expect(find.text('Collection only'), findsOneWidget);
    await tester.tap(find.text('Scrum V Café & Bistro').first);
    await tester.pumpAndSettle();
    expect(find.text('Not now'), findsOneWidget);
  });

  testWidgets('a restaurant offer shows on the menu and comes off before the delivery fee', (tester) async {
    final menu = openMenu();
    (menu['venue'] as Map)['offer'] = {'percent': 10, 'min_spend_minor': 1000, 'label': null};
    final seen = Seen();
    await toCheckout(tester, fakeServer(seen: seen, menu: menu));
    // £11.95 − 10% (£1.19) = £10.76, still under £30, so the £2.50 fee applies: £13.26
    expect(find.text('10% off over £10.00'), findsOneWidget);
    expect(find.text('−£1.19'), findsOneWidget);
    expect(find.text('£13.26'), findsOneWidget);
  });
}
