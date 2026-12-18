import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether this device can be held to a contactless reader: an Android phone
/// with NFC, or an iPhone (whose Wallet card taps). Not an iPad, the web or
/// Windows, which have none (owner, 2026-12-18: "No nfc enabled device then
/// never show that tap icon").
///
/// Asked once and kept: the answer does not change while the app runs.
class DeviceTap {
  DeviceTap._();

  static Future<bool>? _can;

  static Future<bool> can() => _can ??= _ask();

  static Future<bool> _ask() async {
    if (kIsWeb) return false;
    try {
      switch (defaultTargetPlatform) {
        case TargetPlatform.iOS:
          return await const MethodChannel('vesopa_loyalty/wallet').invokeMethod<bool>('nfc') ?? false;
        case TargetPlatform.android:
          return await const MethodChannel('vesopa_loyalty/auth').invokeMethod<bool>('nfc') ?? false;
        default:
          return false;
      }
    } catch (_) {
      return false;
    }
  }

  /// For tests.
  @visibleForTesting
  static void debugSet(bool? value) => _can = value == null ? null : Future.value(value);
}
