/// Google Wallet Smart Tap on Android: Vesopa Go reads a member's Wallet card
/// by NFC, like a certified Smart Tap reader (owner, 2026-12-20: "smarttap
/// means Google wallet tap would be used here").
///
/// The protocol and its crypto live in android/.../smarttap/SmartTapSession.java
/// (from Google's Apache-2.0 sample terminal, tested by tool/smarttap/check.sh);
/// this sends its APDUs to the phone. The reader key is Vesopa Software Ltd's
/// (Google Pay & Wallet Console, Smart Tap, version 1, Collector ID 55414480),
/// fetched from the back office (GET /api/go/smart-tap) and kept in the
/// device's secure storage. What a tap returns is the card's
/// smartTapRedemptionValue: the card number, as in its QR.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nfc_manager/nfc_manager_android.dart';

import '../data/api.dart';

class SmartTap {
  SmartTap._();

  static const _ch = MethodChannel('com.vesopa.go/smarttap');
  static const _store = FlutterSecureStorage();
  static const _storeKey = 'vesopa_go_smart_tap';

  static Map<String, dynamic>? _config;
  static bool _loaded = false;

  /// Asks the back office for the reader key, quietly: no key, no Smart Tap.
  static Future<void> refresh(TapApi api) async {
    if (!Platform.isAndroid) return;
    try {
      final c = await api.smartTapConfig();
      if (c['enabled'] == true && c['key'] is String) {
        _config = c;
        await _store.write(key: _storeKey, value: jsonEncode(c));
      } else if (c['enabled'] == false) {
        _config = null;
        await _store.delete(key: _storeKey);
      }
      _loaded = true;
    } catch (_) {
      // Offline: the kept key still works.
    }
  }

  static Future<Map<String, dynamic>?> _configNow() async {
    if (_config != null || _loaded) return _config;
    _loaded = true;
    try {
      final s = await _store.read(key: _storeKey);
      if (s != null) _config = jsonDecode(s) as Map<String, dynamic>;
    } catch (_) {}
    return _config;
  }

  /// The card number from a Google Wallet phone, or null when [iso] is not
  /// one, or this device has no reader key.
  static Future<String?> read(IsoDepAndroid iso) async {
    if (!Platform.isAndroid) return null;
    final c = await _configNow();
    if (c == null) return null;
    try {
      final cmd = (await _ch.invokeMapMethod<String, Uint8List>('commands'))!;
      // A Google Wallet phone lists Smart Tap in its OSE answer; anything
      // else (a card, a fob, the club app) is left to the other readers.
      final ose = await iso.transceive(cmd['selectOse']!);
      if (await _ch.invokeMethod<bool>('oseListsSmartTap', {'answer': ose}) != true) return null;
      try {
        await iso.setTimeout(3000);
      } catch (_) {}
      final select = await iso.transceive(cmd['selectSmartTap']!);
      final negotiate = await _ch.invokeMethod<Uint8List>('negotiate', {
        'answer': select,
        'key': base64Decode(c['key'] as String),
        'keyVersion': (c['keyVersion'] as num?) ?? 1,
        'collectorId': c['collectorId'] as num,
      });
      final get = await _ch.invokeMethod<Uint8List>('getData', {'answer': await iso.transceive(negotiate!)});
      final answers = <Uint8List>[await iso.transceive(get!)];
      for (var i = 0; i < 4 && await _ch.invokeMethod<bool>('hasMore', {'answer': answers.last}) == true; i++) {
        answers.add(await iso.transceive(cmd['getAdditional']!));
      }
      final value = await _ch.invokeMethod<String>('value', {'answers': answers});
      return (value == null || value.trim().isEmpty) ? null : value.trim();
    } catch (_) {
      await _ch.invokeMethod<void>('reset').catchError((_) {});
      return null;
    }
  }
}
