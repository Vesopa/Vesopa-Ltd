/// Which notifications this device gets (owner, 2026-12-25: kitchen orders came
/// up on the iPad used as the EPOS). They follow what the device runs as, and
/// each has a switch in Settings (lib/ui/notification_settings.dart).
///
/// The server keeps the same table (vesopa_server/src/go_notices.js) and does
/// the choosing. The switches are kept here and go to it with this phone's token
/// (go_push.dart); here they also hold back what an older server still sends.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../modes/device_mode.dart';
import 'models.dart' show VenueMode;
import 'session.dart';

class GoNotify {
  GoNotify._();

  /// What each mode is told. A customer display and a card terminal face the
  /// customer: nothing.
  static const byMode = <DeviceMode, List<String>>{
    DeviceMode.epos: ['sales', 'refunds', 'orders', 'offline', 'daily'],
    DeviceMode.kitchen: [kitchen],
    DeviceMode.display: [],
    DeviceMode.terminal: [],
  };

  static const kitchen = 'kitchen';

  /// The TV this very device put a screen on: in any mode, and only here.
  static const tv = 'tv';

  static final kinds = [for (final k in byMode.values) ...k, tv];

  /// Every switch, on or off. Kitchen orders wait to be switched on (owner,
  /// 2026-12-25: "I should enable that notification option from the setting").
  static final choices = ValueNotifier<Map<String, bool>>({for (final k in kinds) k: k != kitchen});

  static bool on(String kind) => choices.value[kind] ?? true;

  static String _key(String kind) => 'go_notify_$kind';

  /// The choices this device kept. Read again each time: Firebase's background
  /// isolate has its own copy.
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final kept = {for (final k in kinds) k: p.getBool(_key(k)) ?? k != kitchen};
      if (!mapEquals(kept, choices.value)) choices.value = kept;
    } catch (_) {}
  }

  static Future<void> set(String kind, bool on) async {
    choices.value = {...choices.value, kind: on};
    try {
      await (await SharedPreferences.getInstance()).setBool(_key(kind), on);
    } catch (_) {}
  }

  /// Whether a device running as [mode] (null: not known yet) is told of
  /// [kind]. A kind this Go does not know is the EPOS's.
  static bool wanted(String kind, DeviceMode? mode) {
    if (mode == null) return false;
    final mine = kind == tv || byMode[mode]!.contains(kind) || (mode == DeviceMode.epos && !kinds.contains(kind));
    return mine && on(kind);
  }
}

/// What this device runs as, for its notifications: the EPOS at a venue with no
/// tills and in the demo, and null until it is known.
final notifyModeProvider = Provider<DeviceMode?>((ref) {
  final beside = ref.watch(tapProvider.select((s) => !s.demo && s.venue?.mode == VenueMode.connected));
  if (!beside) return DeviceMode.epos;
  final m = ref.watch(deviceModeProvider);
  return m.loaded ? m.mode : null;
});

/// The switches, for the pages that show them.
final notifyChoicesProvider = Provider<Map<String, bool>>((ref) {
  GoNotify.choices.addListener(ref.invalidateSelf);
  ref.onDispose(() => GoNotify.choices.removeListener(ref.invalidateSelf));
  return GoNotify.choices.value;
});
