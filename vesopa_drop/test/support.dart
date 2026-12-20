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
  tester.view.physicalSize = const Size(390, 1600);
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
