// Vesopa Reader Bluetooth set-up encryption (lib/reader/reader_ble_crypto.dart):
// Go's side matches the firmware's (ble_crypto.h). The expected values were
// made independently with Python's `cryptography` (X25519, AES-GCM) from the
// same fixed keys and nonce.
import 'dart:convert';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/reader/reader_ble_crypto.dart';

const readerId = 'VR-68B340';
final readerSeed = List<int>.generate(32, (i) => i + 1);
final goSeed = List<int>.generate(32, (i) => i + 101);
const readerPk = 'B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9/AsrhtHHw=';
const goPk = 'VxR2nRFr92Q2rnS8eT0sMK0ZA8WaxSc4BcfiaYtBDDY=';
const sessionKeyHex = '57a21a26aa7e740f609bfed7e96e2adb3e202030fbec3c3ac879583dc970ee6a';
const sealedWifi = 'EVrQXUSVx32f4ix8WBfF3/CIPys7Sl3TbJ2vt5AJ/r7CiOzStCB32vrf05eUd/8+c3bAmiEwJ9ENAiQUc7VF3DRudjEP4A==';

List<int> unhex(String h) => [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];

/// The reader's side, as ble_crypto.h does it.
Future<Map<String, dynamic>?> readerOpens(Map<String, String> sealed, List<int> key, {String id = readerId}) async {
  try {
    final c = base64.decode(sealed['c']!);
    final clear = await DartAesGcm(secretKeyLength: 32).decrypt(
      SecretBox(c.sublist(0, c.length - 16), nonce: base64.decode(sealed['n']!), mac: Mac(c.sublist(c.length - 16))),
      secretKey: SecretKey(key),
      aad: utf8.encode('vesopa-ble:$id'),
    );
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(clear)) as Map);
  } on SecretBoxAuthenticationError {
    return null;
  }
}

void main() {
  test('the reader\'s public key from its seed is the X25519 one', () async {
    final pair = await DartX25519().newKeyPairFromSeed(readerSeed);
    expect(base64.encode((await pair.extractPublicKey()).bytes), readerPk);
  });

  test('hello carries Go\'s public key; the session key is the firmware\'s', () async {
    final c = await ReaderBleCrypto.start(readerId, readerPk, seed: goSeed);
    expect(c.hello, {'op': 'hello', 'pk': goPk});
    final shared = await (await DartX25519().sharedSecretKey(
      keyPair: await DartX25519().newKeyPairFromSeed(readerSeed),
      remotePublicKey: SimplePublicKey(base64.decode(goPk), type: KeyPairType.x25519),
    ))
        .extractBytes();
    expect(ReaderBleCrypto.deriveKey(shared, base64.decode(readerPk), base64.decode(goPk)), unhex(sessionKeyHex));
  });

  test('a sealed wifi message is byte for byte the reference one, with seq 1', () async {
    final c = await ReaderBleCrypto.start(readerId, readerPk, seed: goSeed);
    final s = await c.seal({'op': 'wifi', 'ssid': 'Kitchen', 'pass': 's3cret'}, nonce: List<int>.generate(12, (i) => i));
    expect(s['op'], 'sealed');
    expect(s['c'], sealedWifi);
    expect(jsonEncode(s), isNot(contains('s3cret')));
  });

  test('seq goes up; only this reader with this key opens it', () async {
    final c = await ReaderBleCrypto.start(readerId, readerPk, seed: goSeed);
    final key = unhex(sessionKeyHex);
    final a = await c.seal({'op': 'wifi', 'ssid': 'x', 'pass': 'y'});
    final b = await c.seal({'op': 'pair', 'token': 't', 'lkey': 'k'});
    expect((await readerOpens(a, key))!['seq'], 1);
    expect((await readerOpens(b, key))!['seq'], 2);
    expect(a['n'], isNot(b['n']));
    expect(await readerOpens(a, key, id: 'VR-000000'), isNull);
    expect(await readerOpens(a, List<int>.filled(32, 7)), isNull);
    final tampered = base64.decode(a['c']!)..[0] ^= 1;
    expect(await readerOpens({...a, 'c': base64.encode(tampered)}, key), isNull);
  });

  test('a paired device proves its pairing key for this connection only (firmware 0.6.0)', () async {
    final c = await ReaderBleCrypto.start(readerId, readerPk, seed: goSeed);
    expect(c.proof('pairing-key-123'), '1hnXzIljeMwH+L2NBifMn7rysta1wMTQKmSrTh5Bh+c=');
    expect(c.proof('another-key'), isNot(c.proof('pairing-key-123')));
    final other = await ReaderBleCrypto.start(readerId, readerPk);
    expect(other.proof('pairing-key-123'), isNot(c.proof('pairing-key-123')));
    final s = await c.seal({'op': 'wifi', 'ssid': 'x', 'pass': 'y', 'proof': c.proof('pairing-key-123')});
    expect(jsonEncode(s), isNot(contains('pairing-key-123')));
  });

  test('a new connection gives a new key', () async {
    final a = await ReaderBleCrypto.start(readerId, readerPk);
    final b = await ReaderBleCrypto.start(readerId, readerPk);
    expect(a.hello['pk'], isNot(b.hello['pk']));
  });

  test('a reader key that is not 32 bytes, or all zeros, is refused', () async {
    expect(() => ReaderBleCrypto.start(readerId, base64.encode([1, 2, 3])), throwsFormatException);
    expect(() => ReaderBleCrypto.start(readerId, base64.encode(List<int>.filled(32, 0))), throwsFormatException);
  });
}
