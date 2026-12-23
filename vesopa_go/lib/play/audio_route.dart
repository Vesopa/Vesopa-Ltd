import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The speaker this device itself plays on, and its volume (owner,
/// 2026-12-20: "speaker connection ... Bluetooth speaker can be shown ... sound
/// control and media control cannot be seen").
///
/// iPhone and iPad: Apple's own speaker picker (AirPlay speakers and paired
/// Bluetooth speakers; Apple lets no app pair or list Bluetooth speakers
/// itself), GoAudioRoute in AppDelegate.swift. Android: the system's output
/// switcher (Bluetooth speakers, Cast, the phone), MainActivity.kt.
/// Apple Music plays here; Spotify plays on its own speakers (Speakers list).
@immutable
class AudioRoute {
  const AudioRoute({this.name = '', this.kind = 'device', this.volume});

  /// The speaker's name ('' for the device's own speaker).
  final String name;

  /// 'bluetooth', 'airplay', 'wired' or 'device'.
  final String kind;

  /// 0 to 1, when known.
  final double? volume;

  String label(String device) => switch (kind) {
        'bluetooth' => name.isEmpty ? tr('A Bluetooth speaker') : tr('{0} (Bluetooth)', [name]),
        'airplay' => name.isEmpty ? tr('An AirPlay speaker') : tr('{0} (AirPlay)', [name]),
        'wired' => name.isEmpty ? tr('Headphones or a cable') : name,
        _ => tr('This {0}', [device]),
      };
}

class AudioRoutes {
  AudioRoutes._();

  static const _ios = MethodChannel('com.vesopa.go/audioroute');
  static const _android = MethodChannel('com.vesopa.go/device');

  /// Stands in for the device's own answer in tests.
  @visibleForTesting
  static AudioRoute? debugRoute;

  static bool get supported => debugRoute != null || !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Opens the system's speaker picker. False when it could not.
  static Future<bool> pick() async {
    if (!supported) return false;
    try {
      return await (Platform.isIOS ? _ios.invokeMethod<bool>('pick') : _android.invokeMethod<bool>('pickOutput')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<AudioRoute?> current() async {
    if (!supported) return null;
    if (debugRoute != null) return debugRoute;
    try {
      final r = await (Platform.isIOS ? _ios.invokeMapMethod<String, dynamic>('route') : _android.invokeMapMethod<String, dynamic>('audioRoute'));
      if (r == null) return null;
      return AudioRoute(name: '${r['name'] ?? ''}', kind: '${r['kind'] ?? 'device'}', volume: (r['volume'] as num?)?.toDouble());
    } catch (_) {
      return null;
    }
  }

  /// This device's media volume, 0 to 1.
  static Future<void> setVolume(double v) async {
    if (!supported) return;
    final args = {'volume': v.clamp(0.0, 1.0)};
    try {
      await (Platform.isIOS ? _ios.invokeMethod<bool>('setVolume', args) : _android.invokeMethod<bool>('setMediaVolume', args));
    } catch (_) {}
  }
}
