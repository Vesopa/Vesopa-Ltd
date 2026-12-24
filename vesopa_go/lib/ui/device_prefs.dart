/// This device's own settings (owner, 2026-10-28): the screen stays on, the
/// app runs full screen, Android leaves it out of battery saving, and NFC's
/// state is told plainly when a feature needs it.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:nfc_manager/nfc_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:vesopa_go/l10n/tr.dart';

class DevicePrefs {
  DevicePrefs._();

  static const _awakeKey = 'go_keep_awake';
  static const _fullKey = 'go_full_screen';
  static const _channel = MethodChannel('com.vesopa.go/device');

  static bool keepAwake = true;
  static bool fullScreen = true;

  // The idle screen on this device (owner, 2026-10-31: "hide the top and
  // bottom and expand ... a proper idle screen, customised in the settings").
  // A new key, 2026-11-02: the old one was saved as "fill" whenever any idle
  // switch changed, so phones cropped the picture nobody asked to crop.
  static const _idleFillKey = 'go_idle_fill_2';
  static const _idleTopKey = 'go_idle_top';
  static const _idleMessageKey = 'go_idle_message';
  static const _idleShadeKey = 'go_idle_shade';

  /// The picture fills the screen (cropped at the edges) rather than shown
  /// whole on bands of its own colour. Whole unless chosen (owner, 2026-11-02:
  /// the picture cropped on an iPhone's idle and PIN screens).
  static bool idleFill = false;

  /// The venue's logo, name and the clock along the top.
  static bool idleTop = true;

  /// The venue's message ("Touch to begin").
  static bool idleMessage = true;

  /// A shade over the picture so the words read on any picture.
  static bool idleShade = true;

  /// Read the choices and apply them; called once at start.
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      keepAwake = p.getBool(_awakeKey) ?? true;
      fullScreen = p.getBool(_fullKey) ?? true;
      idleFill = p.getBool(_idleFillKey) ?? false;
      idleTop = p.getBool(_idleTopKey) ?? true;
      idleMessage = p.getBool(_idleMessageKey) ?? true;
      idleShade = p.getBool(_idleShadeKey) ?? true;
    } catch (_) {}
    await apply();
  }

  static Future<void> setIdle({bool? fill, bool? top, bool? message, bool? shade}) async {
    idleFill = fill ?? idleFill;
    idleTop = top ?? idleTop;
    idleMessage = message ?? idleMessage;
    idleShade = shade ?? idleShade;
    try {
      final p = await SharedPreferences.getInstance();
      // Only what was changed: an untouched choice keeps following the default.
      if (fill != null) await p.setBool(_idleFillKey, idleFill);
      if (top != null) await p.setBool(_idleTopKey, idleTop);
      if (message != null) await p.setBool(_idleMessageKey, idleMessage);
      if (shade != null) await p.setBool(_idleShadeKey, idleShade);
    } catch (_) {}
  }

  static Future<void> apply() async {
    if (kIsWeb) return;
    try {
      await WakelockPlus.toggle(enable: keepAwake);
    } catch (_) {}
    try {
      await SystemChrome.setEnabledSystemUIMode(fullScreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    } catch (_) {}
  }

  static Future<void> set({bool? awake, bool? full}) async {
    keepAwake = awake ?? keepAwake;
    fullScreen = full ?? fullScreen;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_awakeKey, keepAwake);
      await p.setBool(_fullKey, fullScreen);
    } catch (_) {}
    await apply();
  }

  /// Android: whether the system leaves the app running in the background.
  static Future<bool?> batteryUnrestricted() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
    } catch (_) {
      return null;
    }
  }

  /// Android's battery optimisation list, where Vesopa Go can be set to
  /// "Not optimised".
  static Future<void> openBatterySettings() async {
    try {
      await _channel.invokeMethod<void>('openBatterySettings');
    } catch (_) {}
  }

  /// The system's settings for Wi-Fi ([what] 'wifi') or Bluetooth ('bluetooth'):
  /// Android opens that page; iPhone and iPad open Vesopa Go's page in
  /// Settings (Apple lets an app open no other).
  static Future<void> openSystemSettings(String what) async {
    if (kIsWeb) return;
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>(what == 'bluetooth' ? 'openBluetoothSettings' : 'openWifiSettings');
      } else {
        await openAppSettings();
      }
    } catch (_) {}
  }

  /// Android's NFC settings, to switch NFC on.
  static Future<void> openNfcSettings() async {
    try {
      await _channel.invokeMethod<void>('openNfcSettings');
    } catch (_) {}
  }
}

/// NFC on this device: there and on, there but switched off, not there at
/// all, or not known (the check failed).
enum NfcState {
  on,
  off,
  none,
  unknown;

  /// Whether cards can be tapped on this device now.
  bool get ready => this == NfcState.on;

  /// The reason, in words a clerk can act on; null when it is on.
  String? get problem => switch (this) {
        NfcState.on => null,
        NfcState.off => tr('NFC is switched off. Switch it on in the device\'s settings to tap cards here.'),
        NfcState.none => tr('This device has no NFC, so cards cannot be tapped on it.'),
        NfcState.unknown => tr('NFC could not be checked on this device.'),
      };

  /// Whether Go can open the settings page where NFC is switched on: Android
  /// only. An iPhone's NFC has no switch; an iPad has none at all.
  bool get canOpenSettings => this == NfcState.off && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
}

/// This device's NFC, as the NFC plugin (nfc_manager) reports it.
Future<NfcState> nfcState() async {
  if (kIsWeb) return NfcState.none;
  try {
    return switch (await NfcManager.instance.checkAvailability()) {
      NfcAvailability.enabled => NfcState.on,
      NfcAvailability.disabled => NfcState.off,
      NfcAvailability.unsupported => NfcState.none,
    };
  } catch (_) {
    return NfcState.unknown;
  }
}

/// NFC on this device, in words a clerk can act on; null when it is on.
Future<String?> nfcProblem() async => (await nfcState()).problem;
