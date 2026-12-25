import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_drop/app/config.dart';
import 'package:vesopa_drop/core/api.dart';
import 'package:vesopa_drop/data/drop_api.dart';
import 'package:vesopa_drop/main.dart';

/// The live pontardawe-rfc menu as Vesopa served it (copied from Scrum V
/// Express's store snapshot): real dishes, real prices.
final fixture = jsonDecode(File('test/fixtures/pontardawe-rfc.json').readAsStringSync()) as Map<String, dynamic>;

const config = AppConfig(apiBase: 'https://menu.vesopa.com', venues: ['pontardawe-rfc']);

/// An iPhone-sized screen, tall enough that the whole home page is built.
void tallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget app({required MockClient client}) => ProviderScope(
  overrides: [
    configProvider.overrideWithValue(config),
    apiClientProvider.overrideWithValue(ApiClient(config.apiBase, client: client)),
  ],
  child: const VesopaDropApp(),
);

MockClient serving(Map<String, dynamic> menu, {List<String>? seen}) => MockClient((req) async {
  seen?.add(req.url.path);
  if (req.url.path == '/api/public/dinein/venue/pontardawe-rfc') return http.Response(jsonEncode(menu), 200);
  return http.Response('{"error":"Not found"}', 404);
});

Map<String, dynamic> openMenu() {
  final m = jsonDecode(jsonEncode(fixture)) as Map<String, dynamic>;
  final schedule = (m['venue'] as Map)['schedule'] as Map;
  schedule['open'] = true;
  return m;
}

/// Every request the fake server saw: method, path, headers, JSON body.
class Seen {
  final requests = <({String method, String path, Map<String, String> headers, Map<String, dynamic> body})>[];
  Iterable<Map<String, dynamic>> bodiesTo(String path) => requests.where((r) => r.path == path).map((r) => r.body);
}

/// A stand-in for Vesopa online ordering, answering as its routes do
/// (vesopa_server/src/dinein.js and delivery.js): only a delivery can be paid
/// by card, and a collection's answer never has a payment page.
MockClient fakeServer({
  required Seen seen,
  Map<String, dynamic>? delivery,
  bool within = true,
  http.Response Function(Map<String, dynamic> body)? onOrder,
  Map<String, dynamic>? tracked,
  Map<String, dynamic>? menu,
}) => MockClient((req) async {
  final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
  seen.requests.add((method: req.method, path: req.url.path, headers: req.headers, body: body));
  const v = '/api/public/dinein/venue/pontardawe-rfc';
  http.Response ok(Object j, [int status = 200]) =>
      http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8'});
  switch (req.url.path) {
    case v:
      return ok(menu ?? openMenu());
    case '$v/delivery':
      return ok(
        delivery ??
            {
              'available': true,
              'radius_miles': 3,
              'fee_minor': 250,
              'free_over_minor': 3000,
              'min_order_minor': 1000,
              'minutes': 40,
              'pay': {'card': true, 'cash': true},
            },
      );
    case '$v/delivery/check':
      return ok({'postcode': body['postcode'], 'distance_miles': within ? 1.2 : 7.8, 'within': within});
    case '$v/delivery/order':
      if (onOrder != null) return onOrder(body);
      final card = body['pay'] == 'card';
      return ok({
        'ok': true,
        'public_id': 'abc123',
        'number': 1042,
        'total_minor': 2395,
        'status': card ? 'awaiting_payment' : 'placed',
        'pay_url': card ? '/api/public/dinein/order/abc123/pay' : null,
      }, 201);
    case '$v/order':
      if (onOrder != null) return onOrder(body);
      return ok({'ok': true, 'public_id': 'abc123', 'number': 1042, 'total_minor': 2395, 'status': 'placed', 'ready_in_minutes': 20}, 201);
    case '/api/public/dinein/order/abc123':
      return ok(
        tracked ??
            {
              'public_id': 'abc123',
              'number': 1042,
              'status': 'placed',
              'total_minor': 2395,
              'eta_minutes': 40,
              'placed_at': '2026-12-20T12:00:00Z',
              'lines': [
                {'name': 'Chicken Curry', 'qty': 1, 'unit_price_minor': 1195},
              ],
              'venue': {'slug': 'pontardawe-rfc', 'name': 'Scrum V Café & Bistro'},
              'delivery': {'state': 'waiting', 'fee_minor': 250},
            },
      );
  }
  return http.Response('{"error":"Not found"}', 404);
});
