/// Encryption for setting a Vesopa Reader up over Bluetooth (firmware 0.5.0,
/// Vesopa Go 1.2.81). The Wi-Fi password and the pairing key used to cross
/// Bluetooth as plain JSON; now they go sealed with AES-256-GCM under a key
/// made fresh for each connection with X25519. The reader's side is
/// vesopa_go/vesopa_reader/firmware/vesopa_reader/ble_crypto.h.
///
///   reader INFO "pk": its X25519 public key for this connection (base64)
///   Go:   {"op":"hello","pk": base64(Go's X25519 public key)}       plain
///   key = HMAC-SHA256(shared secret, "vesopa-reader-ble-v1" | reader pk | Go pk)
///   then: {"op":"sealed","n": base64(12-byte nonce),"c": base64(ciphertext + tag)}
///         aad "vesopa-ble:<reader id>", inside the message with "seq" 1, 2, 3...
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';

class ReaderBleCrypto {
  ReaderBleCrypto._(this.readerId, this.hello, this._key);

  static const kdfLabel = 'vesopa-reader-ble-v1';
  static final _x25519 = DartX25519();
  static final _gcm = DartAesGcm(secretKeyLength: 32);
  static final _random = Random.secure();

  final String readerId;

  /// The plain message that gives the reader Go's public key.
  final Map<String, String> hello;
  final SecretKey _key;
  int _seq = 0;

  /// The session key from the shared secret and both public keys.
  static List<int> deriveKey(List<int> shared, List<int> readerPk, List<int> goPk) =>
      hashes.Hmac(hashes.sha256, shared).convert([...utf8.encode(kdfLabel), ...readerPk, ...goPk]).bytes;

  /// Starts encryption with a reader whose INFO gave [readerPkB64]. Throws
  /// [FormatException] if that is not a 32-byte key.
  static Future<ReaderBleCrypto> start(String readerId, String readerPkB64, {List<int>? seed}) async {
    final readerPk = base64.decode(readerPkB64);
    if (readerPk.length != 32) throw const FormatException('The reader\'s key is not 32 bytes.');
    final pair = await _x25519.newKeyPairFromSeed(seed ?? List<int>.generate(32, (_) => _random.nextInt(256)));
    final goPk = (await pair.extractPublicKey()).bytes;
    final shared = await (await _x25519.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(readerPk, type: KeyPairType.x25519),
    ))
        .extractBytes();
    if (shared.every((b) => b == 0)) throw const FormatException('The reader\'s key is not usable.');
    return ReaderBleCrypto._(
      readerId,
      {'op': 'hello', 'pk': base64.encode(goPk)},
      SecretKey(deriveKey(shared, readerPk, goPk)),
    );
  }

  /// [message] sealed for the reader, with the next "seq".
  Future<Map<String, String>> seal(Map<String, Object?> message, {List<int>? nonce}) async {
    _seq++;
    final n = nonce ?? List<int>.generate(12, (_) => _random.nextInt(256));
    final box = await _gcm.encrypt(
      utf8.encode(jsonEncode({...message, 'seq': _seq})),
      secretKey: _key,
      nonce: n,
      aad: utf8.encode('vesopa-ble:$readerId'),
    );
    return {'op': 'sealed', 'n': base64.encode(n), 'c': base64.encode([...box.cipherText, ...box.mac.bytes])};
  }
}
