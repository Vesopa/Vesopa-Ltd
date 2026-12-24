/// The reader's side of the Vesopa Reader encryption, the mirror of Vesopa
/// Go's lib/reader/reader_ble_crypto.dart and reader_lan_crypto.dart (and of
/// the firmware's ble_crypto.h and lan_crypto.h). Same labels, same aad, same
/// byte layout: Go cannot tell this phone from the ESP32.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';

final _random = Random.secure();
List<int> _bytes(int n) => List<int>.generate(n, (_) => _random.nextInt(256));
final _gcm = DartAesGcm(secretKeyLength: 32);

List<int> _hmac(List<int> key, List<int> data) => hashes.Hmac(hashes.sha256, key).convert(data).bytes;

/// Constant-time compare, as the firmware does.
bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

/// Bluetooth set-up: a fresh X25519 key pair for each connection.
///
/// ```text
///   INFO "pk"  this connection's public key (base64)
///   Go:   {"op":"hello","pk": base64(Go's public key)}
///   key = HMAC-SHA256(shared, "vesopa-reader-ble-v1" | reader pk | Go pk)
///   then {"op":"sealed","n","c"}, aad "vesopa-ble:<reader id>", "seq" going up
/// ```
class BleSession {
  BleSession._(this._pair, this.publicKey);

  static const kdfLabel = 'vesopa-reader-ble-v1';
  static const authLabel = 'vesopa-reader-ble-auth';
  static final _x25519 = DartX25519();

  final SimpleKeyPair _pair;
  final List<int> publicKey;
  List<int>? _goPk;
  SecretKey? _key;
  int _lastSeq = 0;

  static Future<BleSession> start() async {
    final pair = await _x25519.newKeyPairFromSeed(_bytes(32));
    final pk = (await pair.extractPublicKey()).bytes;
    return BleSession._(pair, pk);
  }

  String get publicKeyB64 => base64.encode(publicKey);
  bool get ready => _key != null;

  /// Go's hello. False when it is not a usable key.
  Future<bool> hello(String goPkB64) async {
    try {
      final goPk = base64.decode(goPkB64);
      if (goPk.length != 32) return false;
      final shared = await (await _x25519.sharedSecretKey(
        keyPair: _pair,
        remotePublicKey: SimplePublicKey(goPk, type: KeyPairType.x25519),
      ))
          .extractBytes();
      if (shared.every((b) => b == 0)) return false;
      _goPk = goPk;
      _key = SecretKey(_hmac(shared, [...utf8.encode(kdfLabel), ...publicKey, ...goPk]));
      _lastSeq = 0;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Opens a sealed set-up message. Null when it was not sealed for this
  /// connection, or its "seq" does not go up (a replay).
  Future<Map<String, dynamic>?> open(String readerId, String n, String c) async {
    final key = _key;
    if (key == null) return null;
    try {
      final nonce = base64.decode(n);
      final sealed = base64.decode(c);
      if (nonce.length != 12 || sealed.length < 16) return null;
      final clear = await _gcm.decrypt(
        SecretBox(sealed.sublist(0, sealed.length - 16), nonce: nonce, mac: Mac(sealed.sublist(sealed.length - 16))),
        secretKey: key,
        aad: utf8.encode('vesopa-ble:$readerId'),
      );
      final j = jsonDecode(utf8.decode(clear));
      if (j is! Map) return null;
      final seq = j['seq'] is num ? (j['seq'] as num).toInt() : 0;
      if (seq <= _lastSeq) return null;
      _lastSeq = seq;
      return Map<String, dynamic>.from(j);
    } catch (_) {
      return null;
    }
  }

  /// Go proving it holds [pairingKey], for this connection only.
  bool proofOk(String pairingKey, Object? proof) {
    final goPk = _goPk;
    if (goPk == null || proof is! String || proof.isEmpty) return false;
    try {
      final want = _hmac(utf8.encode(pairingKey), [...utf8.encode(authLabel), ...publicKey, ...goPk]);
      return sameBytes(want, base64.decode(proof));
    } catch (_) {
      return false;
    }
  }
}

/// The Wi-Fi link on port 8787: every request and answer sealed with a key
/// made from the pairing key Go gave over Bluetooth.
///
/// ```text
///   key      = HMAC-SHA256(pairing key, "vesopa-reader-lan-v1")
///   request  aad "vesopa-req:<reader id>", carries "ts" (Unix ms)
///   answer   aad "vesopa-res:<reader id>:<request n>"
/// ```
class LanSealer {
  LanSealer(String pairingKey, this.readerId)
      : _key = SecretKey(_hmac(utf8.encode(pairingKey), utf8.encode('vesopa-reader-lan-v1')));

  final String readerId;
  final SecretKey _key;
  final _seen = <String>[];

  /// Opens a request. Null when another key sealed it, or the nonce was seen
  /// lately (the last 32, as the firmware keeps).
  Future<Map<String, dynamic>?> open(String n, String c) async {
    if (_seen.contains(n)) return null;
    try {
      final nonce = base64.decode(n);
      final sealed = base64.decode(c);
      if (nonce.length != 12 || sealed.length < 16) return null;
      final clear = await _gcm.decrypt(
        SecretBox(sealed.sublist(0, sealed.length - 16), nonce: nonce, mac: Mac(sealed.sublist(sealed.length - 16))),
        secretKey: _key,
        aad: utf8.encode('vesopa-req:$readerId'),
      );
      final j = jsonDecode(utf8.decode(clear));
      if (j is! Map) return null;
      _seen.add(n);
      if (_seen.length > 32) _seen.removeAt(0);
      return Map<String, dynamic>.from(j);
    } catch (_) {
      return null;
    }
  }

  /// A request more than two minutes off this phone's clock is refused.
  static bool fresh(Object? ts, {DateTime? now}) {
    if (ts is! num) return false;
    final diff = ((now ?? DateTime.now()).millisecondsSinceEpoch - ts).abs();
    return diff <= 120000;
  }

  /// Seals [answer] for the request whose nonce was [requestN].
  Future<Map<String, String>> seal(String requestN, String answer) async {
    final nonce = _bytes(12);
    final box = await _gcm.encrypt(
      utf8.encode(answer),
      secretKey: _key,
      nonce: nonce,
      aad: utf8.encode('vesopa-res:$readerId:$requestN'),
    );
    return {'n': base64.encode(nonce), 'c': base64.encode([...box.cipherText, ...box.mac.bytes])};
  }
}
