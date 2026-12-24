/// Encryption for Vesopa Go's talk with its Vesopa Reader on the venue's Wi-Fi
/// (owner, 2026-12-08: "must use the secure layer and encryption for card
/// transactions"). Every request and answer on port 8787 is sealed with
/// AES-256-GCM; the reader's side is
/// vesopa_go/vesopa_reader/firmware/vesopa_reader/lan_crypto.h.
///
/// ```text
///   key      = HMAC-SHA256(pairing key, "vesopa-reader-lan-v1")   never sent
///   envelope = {"n": base64(12-byte random nonce), "c": base64(ciphertext + 16-byte tag)}
///   request  aad = "vesopa-req:<reader id>"
///   answer   aad = "vesopa-res:<reader id>:<the request's n>"    one answer, one request
/// ```
///
/// A request carries "ts" (Unix ms); the reader refuses one more than two
/// minutes off, or a nonce it has seen lately. Only a device holding the
/// pairing key can make a request the reader accepts, so the key itself no
/// longer crosses the Wi-Fi.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';

class ReaderLanCrypto {
  ReaderLanCrypto(String pairingKey, this.readerId) : _key = SecretKey(deriveKey(pairingKey));

  static const kdfLabel = 'vesopa-reader-lan-v1';

  /// The AES-256 key both sides derive from the pairing key.
  static List<int> deriveKey(String pairingKey) =>
      hashes.Hmac(hashes.sha256, utf8.encode(pairingKey)).convert(utf8.encode(kdfLabel)).bytes;

  final String readerId;
  final SecretKey _key;

  // Pure Dart: the same on every platform, no native plugin.
  static final _gcm = DartAesGcm(secretKeyLength: 32);
  static final _random = Random.secure();

  /// Seals [message] (with "ts" added) for the reader. The envelope to send,
  /// and its nonce, which [open] needs for the answer.
  Future<({Map<String, String> envelope, String nonce})> seal(Map<String, dynamic> message, {DateTime? now}) async {
    final body = {...message, 'ts': (now ?? DateTime.now()).millisecondsSinceEpoch};
    final nonce = List<int>.generate(12, (_) => _random.nextInt(256));
    final box = await _gcm.encrypt(
      utf8.encode(jsonEncode(body)),
      secretKey: _key,
      nonce: nonce,
      aad: utf8.encode('vesopa-req:$readerId'),
    );
    final n = base64.encode(nonce);
    return (envelope: {'n': n, 'c': base64.encode([...box.cipherText, ...box.mac.bytes])}, nonce: n);
  }

  /// Opens the reader's answer to the request whose nonce was [requestNonce].
  /// Null if it is not sealed with this key for that request.
  Future<Map<String, dynamic>?> open(Object? envelope, String requestNonce) async {
    try {
      if (envelope is! Map) return null;
      final nonce = base64.decode('${envelope['n']}');
      final sealed = base64.decode('${envelope['c']}');
      if (nonce.length != 12 || sealed.length < 16) return null;
      final clear = await _gcm.decrypt(
        SecretBox(sealed.sublist(0, sealed.length - 16), nonce: nonce, mac: Mac(sealed.sublist(sealed.length - 16))),
        secretKey: _key,
        aad: utf8.encode('vesopa-res:$readerId:$requestNonce'),
      );
      final j = jsonDecode(utf8.decode(clear));
      return j is Map ? Map<String, dynamic>.from(j) : null;
    } catch (_) {
      return null;
    }
  }
}
