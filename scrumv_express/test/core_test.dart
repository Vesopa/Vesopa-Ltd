import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scrumv_express/app/config.dart';
import 'package:scrumv_express/core/api.dart';
import 'package:scrumv_express/core/json.dart';
import 'package:scrumv_express/core/money.dart';

void main() {
  group('money', () {
    test('shows pounds', () {
      expect(money(0), '£0.00');
      expect(money(950), '£9.50');
      expect(money(123456), '£1,234.56');
      expect(money(-250), '-£2.50');
    });
    test('reads what people type', () {
      expect(pence('2.5'), 250);
      expect(pence('£2.50'), 250);
      expect(pence('25'), 2500);
      expect(pence('1,000'), 100000);
      expect(pence('abc'), isNull);
      expect(pence('2.555'), isNull);
      expect(pence('-1'), isNull);
    });
  });

  group('json', () {
    test('wrong types become defaults, never crashes', () {
      expect(asInt('12'), 12);
      expect(asInt('12.6'), 13);
      expect(asInt(null, 5), 5);
      expect(asInt(true), 1);
      expect(asBool(1), isTrue);
      expect(asBool('0'), isFalse);
      expect(asStringOrNull('  '), isNull);
      expect(asMaps([{'a': 1}, 'x', 3]).length, 1);
      expect(asMap('nope'), isEmpty);
    });
  });

  group('config', () {
    test('a path from the server is made absolute', () {
      const c = AppConfig(apiBase: 'https://menu.vesopa.com', slug: 'x');
      expect(c.absolute('/o/abc').toString(), 'https://menu.vesopa.com/o/abc');
      expect(c.absolute('https://pay.example/x').toString(), 'https://pay.example/x');
    });
  });

  group('ApiClient', () {
    test("shows the server's own words", () async {
      final api = ApiClient('https://t', client: MockClient((_) async => http.Response('{"error":"That postcode was not found."}', 404)));
      await expectLater(api.get('/x'), throwsA(isA<ApiException>().having((e) => e.message, 'message', 'That postcode was not found.').having((e) => e.status, 'status', 404)));
    });

    test('a page of HTML is a plain sentence, not a crash', () async {
      final api = ApiClient('https://t', client: MockClient((_) async => http.Response('<html>Bad gateway</html>', 502)));
      await expectLater(api.get('/x'), throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('café'))));
    });

    test('a read is tried again once when offline', () async {
      var n = 0;
      final api = ApiClient('https://t', client: MockClient((_) async {
        n++;
        if (n == 1) throw const SocketException('down');
        return http.Response('{"ok":true}', 200);
      }));
      expect(await api.get('/x'), {'ok': true});
      expect(n, 2);
    });

    test('a write is never sent twice', () async {
      var n = 0;
      final api = ApiClient('https://t', client: MockClient((_) async {
        n++;
        throw const SocketException('down');
      }));
      await expectLater(api.post('/order', body: {}), throwsA(isA<ApiException>().having((e) => e.offline, 'offline', isTrue)));
      expect(n, 1);
    });

    test('sends the token and JSON', () async {
      late http.Request seen;
      final api = ApiClient('https://t/', client: MockClient((r) async {
        seen = r;
        return http.Response('[1,2]', 200);
      }));
      final out = await api.post('/a', token: 'tok', body: {'x': 1});
      expect(seen.url.toString(), 'https://t/a');
      expect(seen.headers['Authorization'], 'Bearer tok');
      expect(seen.body, '{"x":1}');
      expect(out['items'], [1, 2]);
    });
  });
}
