import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scrumv_express/core/api.dart';

/// A stand-in for the Vesopa server in tests: answers by "METHOD /path" and
/// keeps every request so a test can check what the app sent.
class FakeServer {
  final routes = <String, http.Response Function(http.Request)>{};
  final requests = <http.Request>[];

  void on(String key, Object body, {int status = 200}) {
    routes[key] = (_) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});
  }

  void handle(String key, http.Response Function(http.Request) f) => routes[key] = f;

  List<http.Request> sent(String key) => requests.where((r) => '${r.method} ${r.url.path}' == key).toList();

  Map<String, dynamic> lastBody(String key) => jsonDecode(sent(key).last.body) as Map<String, dynamic>;

  late final client = MockClient((req) async {
    requests.add(req);
    final f = routes['${req.method} ${req.url.path}'];
    if (f == null) return http.Response(jsonEncode({'error': 'No route ${req.method} ${req.url.path}'}), 404);
    return f(req);
  });

  ApiClient api() => ApiClient('https://test.invalid', client: client);
}

class FakeServerResponse {
  static http.Response json(Object body, {int status = 200}) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});
}
