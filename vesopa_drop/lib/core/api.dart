import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Something the server refused, or that never reached it, in words a person
/// can act on. `status` is 0 when there was no answer at all.
class ApiException implements Exception {
  const ApiException(this.status, this.message, [this.body = const {}]);

  final int status;
  final String message;
  final Map<String, dynamic> body;

  bool get offline => status == 0;
  bool get unauthorised => status == 401;

  @override
  String toString() => message;
}

/// JSON over HTTPS to the Vesopa server.
///
/// Every reply is decoded once here; the server's own `error` sentence is what
/// the person is shown, never a stack trace or a status code. Reads are tried
/// twice on a network failure; writes never are, so an order cannot be sent
/// twice by the app itself.
class ApiClient {
  ApiClient(this.base, {http.Client? client, this.timeout = const Duration(seconds: 20)}) : _client = client ?? http.Client();

  final String base;
  final Duration timeout;
  final http.Client _client;

  Uri uri(String path, [Map<String, String>? query]) {
    final u = Uri.parse(base.replaceAll(RegExp(r'/+$'), '') + path);
    return query == null || query.isEmpty ? u : u.replace(queryParameters: query);
  }

  Map<String, String> _headers(String? token, {bool body = false}) => {
    'Accept': 'application/json',
    if (body) 'Content-Type': 'application/json',
    if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
  };

  Future<Map<String, dynamic>> get(String path, {String? token, Map<String, String>? query, Map<String, String>? headers}) async {
    ApiException? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _send(() => _client.get(uri(path, query), headers: {..._headers(token), ...?headers}));
      } on ApiException catch (e) {
        if (!e.offline) rethrow;
        last = e;
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
    throw last!;
  }

  Future<Map<String, dynamic>> post(String path, {String? token, Object? body, Map<String, String>? headers}) =>
      _send(() => _client.post(uri(path), headers: {..._headers(token, body: true), ...?headers}, body: jsonEncode(body ?? const {})));

  Future<Map<String, dynamic>> put(String path, {String? token, Object? body}) =>
      _send(() => _client.put(uri(path), headers: _headers(token, body: true), body: jsonEncode(body ?? const {})));

  Future<Map<String, dynamic>> delete(String path, {String? token}) => _send(() => _client.delete(uri(path), headers: _headers(token)));

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() go) async {
    http.Response res;
    try {
      res = await go().timeout(timeout);
    } on TimeoutException {
      throw const ApiException(0, 'The restaurant\'s system took too long to answer. Check your connection and try again.');
    } on IOException {
      // No network, or one that breaks the secure connection, as public Wi-Fi
      // does until its own sign-in page has been filled in (a TlsException).
      throw const ApiException(0, 'No internet connection. Check your connection and try again.');
    } on http.ClientException {
      throw const ApiException(0, 'No internet connection. Check your connection and try again.');
    }
    Object? decoded;
    try {
      decoded = res.body.isEmpty ? const <String, dynamic>{} : jsonDecode(res.body);
    } on FormatException {
      decoded = null;
    }
    final map = decoded is Map<String, dynamic>
        ? decoded
        : decoded is List
        ? <String, dynamic>{'items': decoded}
        : <String, dynamic>{};
    if (res.statusCode >= 200 && res.statusCode < 300) return map;
    final said = map['error'];
    throw ApiException(res.statusCode, said is String && said.trim().isNotEmpty ? said : _fallback(res.statusCode), map);
  }

  static String _fallback(int status) {
    if (status == 401) return 'Please sign in again.';
    if (status == 403) return 'You do not have access to that.';
    if (status == 404) return 'That could not be found.';
    if (status >= 500) return 'Something went wrong at the restaurant\'s end. Please try again in a moment.';
    return 'That did not work. Please try again.';
  }
}
