import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The customer's own receipt online, as a QR on the printed slip and the PDF
/// (owner, 2026-12-10: "publicly access QR for that receipt").
///
/// The back office hands each signed-in till its venue's receipt-link key and
/// its own address (`GET /api/device/terminal`, `receipt_link`). The till signs
/// the receipt number with it, offline too, and the QR opens
/// `<base>/r/<order id>.<signature>` (vesopa_server/src/public_receipt.js),
/// which works the same key out again from the server's secret. The key only
/// ever signs this venue's receipts.
class ReceiptLink {
  ReceiptLink._();

  static const _keyPref = 'receipt_link_key';
  static const _basePref = 'receipt_link_base';

  static String? _key;
  static String? _base;

  /// What was kept from the last time the till was online.
  static Future<void> load([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    _key = p.getString(_keyPref);
    _base = p.getString(_basePref);
  }

  /// Keeps what the back office sent (`receipt_link`), when it is well formed.
  static Future<void> save(SharedPreferences prefs, Object? json) async {
    if (json is! Map) return;
    final key = json['key'];
    final base = json['base'];
    if (key is! String || key.isEmpty || base is! String || !base.startsWith('http')) return;
    final clean = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    await prefs.setString(_keyPref, key);
    await prefs.setString(_basePref, clean);
    _key = key;
    _base = clean;
  }

  /// For tests.
  static void setForTest(String? key, String? base) {
    _key = key;
    _base = base;
  }

  /// The address of this receipt online, or null when this till has not been
  /// given a key yet (then the slip prints as before, with no QR).
  static String? urlFor(String orderId) {
    final key = _key;
    final base = _base;
    if (key == null || base == null || orderId.isEmpty) return null;
    try {
      final secret = base64Url.decode(base64Url.normalize(key));
      final mac = Hmac(sha256, secret).convert(utf8.encode('receipt:$orderId')).bytes.sublist(0, 16);
      final sig = base64Url.encode(mac).replaceAll('=', '');
      return '$base/r/$orderId.$sig';
    } catch (_) {
      return null;
    }
  }
}
