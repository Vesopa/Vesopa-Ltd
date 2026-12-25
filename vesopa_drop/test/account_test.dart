import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'checkout_test.dart' as c;
import 'support.dart';

/// A stand-in for vesopa_server/src/drop_accounts.js, in front of the fake
/// Vesopa online ordering in support.dart.
class FakeAccounts {
  FakeAccounts(this.seen);

  final Seen seen;
  String email = 'rhys@example.co.uk';
  String? name;
  String? phone;
  final addresses = <Map<String, dynamic>>[];
  final linked = <String>[];
  bool deleted = false;
  bool signedOutEverywhere = false;

  http.Client client() {
    final orders = fakeServer(seen: seen);
    return MockClient((req) async {
      if (!req.url.path.startsWith('/api/public/drop/')) {
        // A fresh copy: a request that has been sent once cannot be sent again.
        final copy = http.Request(req.method, req.url)
          ..headers.addAll(req.headers)
          ..bodyBytes = req.bodyBytes;
        return orders.send(copy).then(http.Response.fromStream);
      }
      final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
      seen.requests.add((method: req.method, path: req.url.path, headers: req.headers, body: body));
      http.Response ok(Object j, [int status = 200]) =>
          http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8'});
      final authed = req.headers['authorization'] == 'Bearer tok-1' && !deleted && !signedOutEverywhere;
      Map<String, dynamic> account() => {'email': email, 'name': name, 'phone': phone};
      switch ((req.method, req.url.path)) {
        case ('POST', '/api/public/drop/otp/send'):
          return ok({'ok': true, 'challenge': 'ch-1', 'masked': 'rh•••@example.co.uk'});
        case ('POST', '/api/public/drop/otp/verify'):
          if (body['code'] != '123456') return ok({'error': 'That code is not right, or it has expired.'}, 400);
          return ok({'ok': true, 'token': 'tok-1', 'account': account(), 'is_new': name == null});
      }
      if (!authed) return ok({'error': 'Please sign in again.'}, 401);
      switch ((req.method, req.url.path)) {
        case ('GET', '/api/public/drop/me'):
          return ok({'account': account()});
        case ('POST', '/api/public/drop/me'):
          name = body['name'] as String?;
          phone = body['phone'] as String?;
          return ok({'ok': true, 'account': account()});
        case ('GET', '/api/public/drop/addresses'):
          return ok({'addresses': addresses});
        case ('POST', '/api/public/drop/addresses'):
          addresses.add({'id': addresses.length + 1, ...body});
          return ok({'ok': true}, 201);
        case ('POST', '/api/public/drop/orders/link'):
          linked.add(body['order'] as String);
          return ok({'ok': true});
        case ('GET', '/api/public/drop/orders'):
          return ok({
            'orders': [
              {
                'public_id': 'other-phone-1',
                'status': 'served',
                'total_minor': 1450,
                'placed_at': '2026-12-21T12:00:00Z',
                'venue_name': 'Scrum V Café & Bistro',
              },
            ],
          });
        case ('POST', '/api/public/drop/signout'):
          signedOutEverywhere = true;
          return ok({'ok': true});
        case ('POST', '/api/public/drop/delete'):
          deleted = true;
          return ok({'ok': true});
      }
      if (req.method == 'DELETE' && req.url.path.startsWith('/api/public/drop/addresses/')) {
        addresses.removeWhere((a) => '${a['id']}' == req.url.pathSegments.last);
        return ok({'ok': true});
      }
      return ok({'error': 'Not found'}, 404);
    });
  }
}

Future<void> openAccount(WidgetTester tester, http.Client client) async {
  tallPhone(tester);
  await tester.pumpWidget(c.appWith(client));
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsLabel('Account'));
  await tester.pumpAndSettle();
}

Future<void> signIn(WidgetTester tester, {String code = '123456'}) async {
  await tester.tap(find.byKey(const Key('account-signin')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('signin-email')), 'Rhys@example.co.uk');
  await tester.tap(find.byKey(const Key('signin-go')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('signin-code')), code);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('sign in with an emailed code; the token stays on the phone', (tester) async {
    final seen = Seen();
    final f = FakeAccounts(seen);
    await openAccount(tester, f.client());
    expect(find.text('One account.\nEvery restaurant.'), findsOneWidget);
    await signIn(tester);
    expect(find.text('rhys@example.co.uk'), findsOneWidget);
    expect(find.text('Add your name'), findsOneWidget);
    expect(seen.bodiesTo('/api/public/drop/otp/send').single['email'], 'Rhys@example.co.uk');
    final p = await SharedPreferences.getInstance();
    expect(p.getString('drop_token'), 'tok-1');
  });

  testWidgets('a wrong code says so and stays on the code step', (tester) async {
    final f = FakeAccounts(Seen());
    await openAccount(tester, f.client());
    await signIn(tester, code: '000000');
    expect(find.text('That code is not right, or it has expired.'), findsOneWidget);
    expect(find.byKey(const Key('signin-code')), findsOneWidget);
  });

  testWidgets('details and a saved address are kept on the account', (tester) async {
    final f = FakeAccounts(Seen());
    await openAccount(tester, f.client());
    await signIn(tester);
    await tester.tap(find.text('Add your name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('acc-name')), 'Rhys Evans');
    await tester.enterText(find.byKey(const Key('acc-phone')), '07700 900123');
    await tester.tap(find.byKey(const Key('form-save')));
    await tester.pumpAndSettle();
    expect(f.name, 'Rhys Evans');
    expect(find.text('Rhys Evans'), findsWidgets);

    await tester.tap(find.byKey(const Key('add-address')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('addr-line1')), '12 Herbert Street');
    await tester.enterText(find.byKey(const Key('addr-postcode')), 'SA8 4EG');
    await tester.tap(find.byKey(const Key('form-save')));
    await tester.pumpAndSettle();
    expect(f.addresses.single['line1'], '12 Herbert Street');
    expect(find.textContaining('12 Herbert Street, SA8 4EG'), findsOneWidget);
  });

  testWidgets('signed in: checkout fills in from the account, a saved address is one tap, and the order joins the account', (tester) async {
    final seen = Seen();
    final f = FakeAccounts(seen)
      ..name = 'Rhys Evans'
      ..phone = '07700 900123'
      ..addresses.add({'id': 7, 'label': 'Home', 'line1': '12 Herbert Street', 'postcode': 'SA8 4EG'});
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    await c.toCheckout(tester, f.client());
    expect(find.text('Rhys Evans'), findsOneWidget);
    expect(find.text('07700 900123'), findsOneWidget);
    await tester.tap(find.byKey(const Key('saved-7')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('12 Herbert Street'), findsOneWidget);
    await tester.tap(find.text('Cash to the driver'));
    await tester.pumpAndSettle();
    await c.place(tester);
    final order = seen.bodiesTo('/api/public/dinein/venue/pontardawe-rfc/delivery/order').single;
    expect(order['name'], 'Rhys Evans');
    expect((order['address'] as Map)['line1'], '12 Herbert Street');
    expect(f.linked, ['abc123']);
  });

  testWidgets('a guest sees a sign-in offer at checkout and can still order', (tester) async {
    final seen = Seen();
    final f = FakeAccounts(seen);
    await c.toCheckout(tester, f.client());
    expect(find.textContaining('Have a Vesopa Drop account?'), findsOneWidget);
    await c.fill(tester);
    await tester.tap(find.text('Cash to the driver'));
    await tester.pumpAndSettle();
    await c.place(tester);
    expect(seen.bodiesTo('/api/public/dinein/venue/pontardawe-rfc/delivery/order'), hasLength(1));
    expect(f.linked, isEmpty);
  });

  testWidgets('orders from another phone show under "On your account"', (tester) async {
    final f = FakeAccounts(Seen());
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    tallPhone(tester);
    await tester.pumpWidget(c.appWith(f.client()));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Orders'));
    await tester.pumpAndSettle();
    expect(find.text('ON YOUR ACCOUNT'), findsOneWidget);
    expect(find.text('Scrum V Café & Bistro'), findsOneWidget);
    expect(find.textContaining('£14.50 · Done'), findsOneWidget);
  });

  testWidgets('signed out elsewhere: the app is a guest again, without an error', (tester) async {
    final f = FakeAccounts(Seen())..signedOutEverywhere = true;
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    await openAccount(tester, f.client());
    expect(find.byKey(const Key('account-signin')), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('drop_token'), isNull);
  });

  testWidgets('delete the account, after a clear warning', (tester) async {
    final f = FakeAccounts(Seen());
    SharedPreferences.setMockInitialValues({
      'drop_token': 'tok-1',
      'drop_details': '{"name":"Rhys Evans","phone":"07700 900123","address":{"line1":"12 Herbert Street","postcode":"SA8 4EG"}}',
    });
    await openAccount(tester, f.client());
    await tester.scrollUntilVisible(find.byKey(const Key('delete-account')), 200);
    await tester.tap(find.byKey(const Key('delete-account')));
    await tester.pumpAndSettle();
    expect(find.text('Delete your account?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-delete')));
    await tester.pumpAndSettle();
    expect(f.deleted, isTrue);
    expect(find.byKey(const Key('account-signin')), findsOneWidget);
    // What the phone kept for the next checkout goes with it.
    expect((await SharedPreferences.getInstance()).getString('drop_details'), isNull);
  });

  testWidgets('sign out on this phone keeps the account', (tester) async {
    final f = FakeAccounts(Seen());
    SharedPreferences.setMockInitialValues({'drop_token': 'tok-1'});
    await openAccount(tester, f.client());
    await tester.scrollUntilVisible(find.byKey(const Key('signout')), 200);
    await tester.tap(find.byKey(const Key('signout')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account-signin')), findsOneWidget);
    expect(f.deleted, isFalse);
    expect(f.signedOutEverywhere, isFalse);
  });
}
