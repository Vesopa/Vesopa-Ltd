import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_drop/core/api.dart';

/// What the person is told when nothing came back from the server.
void main() {
  for (final (what, error) in <(String, Object)>[
    ('no network', const SocketException('Failed host lookup')),
    ('the connection dropped', http.ClientException('Connection closed before full header was received')),
    (
      'public Wi-Fi in the way of the secure connection',
      const HandshakeException('Handshake error in client', OSError('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate')),
    ),
    ('a secure connection broken off', const TlsException('Connection terminated during handshake')),
  ]) {
    test('$what: a plain sentence; a read is tried twice, an order never', () async {
      var asked = 0;
      final api = ApiClient(
        'https://menu.vesopa.com',
        client: MockClient((_) async {
          asked++;
          throw error;
        }),
      );
      final plain = throwsA(
        isA<ApiException>()
            .having((e) => e.offline, 'offline', isTrue)
            .having((e) => '$e', 'words', 'No internet connection. Check your connection and try again.'),
      );
      await expectLater(api.get('/menu'), plain);
      expect(asked, 2);
      await expectLater(api.post('/order'), plain);
      expect(asked, 3);
    });
  }
}
