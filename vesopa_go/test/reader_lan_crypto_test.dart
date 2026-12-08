// Vesopa Reader on the Wi-Fi (lib/reader/reader_lan_crypto.dart): what Go
// seals only its own reader opens, an answer fits one request only, and the
// key is the one the firmware derives (lan_crypto.h).
import 'dart:convert';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/reader/reader_lan_crypto.dart';

/// The reader's side, as lan_crypto.h does it.
class FakeReader {
  FakeReader(String pairingKey, this.id) : key = SecretKey(ReaderLanCrypto.deriveKey(pairingKey));
  final String id;
  final SecretKey key;
  final gcm = DartAesGcm(secretKeyLength: 32);

  Future<Map<String, dynamic>?> openRequest(Map<String, String> env) async {
    try {
      final c = base64.decode(env['c']!);
      final clear = await gcm.decrypt(
        SecretBox(c.sublist(0, c.length - 16), nonce: base64.decode(env['n']!), mac: Mac(c.sublist(c.length - 16))),
        secretKey: key,
        aad: utf8.encode('vesopa-req:$id'),
      );
      return Map<String, dynamic>.from(jsonDecode(utf8.decode(clear)) as Map);
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  Future<Map<String, String>> answer(String requestNonce, Map<String, dynamic> body) async {
    final nonce = List<int>.generate(12, (i) => i * 7);
    final box = await gcm.encrypt(utf8.encode(jsonEncode(body)), secretKey: key, nonce: nonce, aad: utf8.encode('vesopa-res:$id:$requestNonce'));
    return {'n': base64.encode(nonce), 'c': base64.encode([...box.cipherText, ...box.mac.bytes])};
  }
}

void main() {
  test('the key is HMAC-SHA256(pairing key, "vesopa-reader-lan-v1"), as the firmware makes it', () {
    // python3 -c "import hmac,hashlib;print(hmac.new(b'bench-lan-key-6f1d2c',b'vesopa-reader-lan-v1',hashlib.sha256).hexdigest())"
    final k = ReaderLanCrypto.deriveKey('bench-lan-key-6f1d2c');
    expect(k.map((b) => b.toRadixString(16).padLeft(2, '0')).join(), _knownKey);
  });

  test('a sealed request opens only with the pairing key, and carries the time', () async {
    final go = ReaderLanCrypto('pair-key-1', 'VR-A1B2C3');
    final s = await go.seal({'op': 'job', 'id': 'job-0001', 'kind': 'pay', 'amount_minor': 250}, now: DateTime.utc(2026, 12, 8));
    expect(s.envelope.keys, unorderedEquals(['n', 'c']));
    expect(jsonEncode(s.envelope), isNot(contains('job-0001')));

    final mine = await FakeReader('pair-key-1', 'VR-A1B2C3').openRequest(s.envelope);
    expect(mine, {'op': 'job', 'id': 'job-0001', 'kind': 'pay', 'amount_minor': 250, 'ts': DateTime.utc(2026, 12, 8).millisecondsSinceEpoch});
    expect(await FakeReader('another-key', 'VR-A1B2C3').openRequest(s.envelope), isNull);
    expect(await FakeReader('pair-key-1', 'VR-ZZZZZZ').openRequest(s.envelope), isNull);
  });

  test("the reader's answer opens for the request it answers, and no other", () async {
    final go = ReaderLanCrypto('pair-key-1', 'VR-A1B2C3');
    final reader = FakeReader('pair-key-1', 'VR-A1B2C3');
    final first = await go.seal({'op': 'status', 'id': 'job-0001'});
    final second = await go.seal({'op': 'status', 'id': 'job-0001'});
    final answer = await reader.answer(first.nonce, {'state': 'done', 'result': {'status': 'approved', 'card': {'scheme': 'visa', 'last4': '4242'}}});

    expect((await go.open(answer, first.nonce))?['state'], 'done');
    expect(await go.open(answer, second.nonce), isNull);
    expect(await ReaderLanCrypto('another-key', 'VR-A1B2C3').open(answer, first.nonce), isNull);
    final c = base64.decode(answer['c']!)..[0] ^= 1;
    expect(await go.open({'n': answer['n'], 'c': base64.encode(c)}, first.nonce), isNull);
    expect(await go.open({'error': 'plain'}, first.nonce), isNull);
  });

  test('every request has its own nonce', () async {
    final go = ReaderLanCrypto('pair-key-1', 'VR-A1B2C3');
    final nonces = {for (var i = 0; i < 50; i++) (await go.seal({'op': 'ping'})).nonce};
    expect(nonces, hasLength(50));
  });
}

const _knownKey = 'd99d2884a5465039813f61c1fd16134cee0c9ec9c1cc2cfee91d655c80c0151a';
