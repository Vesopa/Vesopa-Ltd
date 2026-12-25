/// Signed in: how this device is used. Beside the venue's tills it can be a
/// till (EPOS), a Vesopa Kitchen screen, a customer display or a card
/// terminal (owner, 2026-11-04: they belong on this first screen, not one
/// step later); without tills, it is a till on its own. A device the back
/// office has set (Devices › Vesopa Go devices) opens in that mode whatever
/// is picked here. The page itself is device_use.dart.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'link_screen_page.dart' show linkedModeKey;

import '../../data/models.dart';
import '../../data/session.dart';
import '../../modes/device_mode.dart';
import '../../nfc/nfc_state.dart';
import '../device_prefs.dart';
import 'device_use.dart';

class SetupPage extends ConsumerStatefulWidget {
  const SetupPage({super.key});
  @override
  ConsumerState<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends ConsumerState<SetupPage> {
  // Back from Android's NFC settings: ask again, so the Card terminal opens up
  // the moment NFC is switched on.
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: () => ref.invalidate(nfcStateProvider));
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _life;
    // Let in by its code (Connect with a code): whoever let it in already
    // said what it is for, and a TV's remote should not have to choose again.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // A venue registered through Vesopa Go: Kitchen and Customer display
      // are shown locked (owner, 2026-12-12).
      unawaited(ref.read(deviceModeProvider.notifier).loadLocks());
      final prefs = await SharedPreferences.getInstance();
      final linked = DeviceMode.parse(prefs.getString(linkedModeKey));
      if (linked == null || !mounted) return;
      await prefs.remove(linkedModeKey);
      await _pick(VenueMode.connected, linked);
    });
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _pick(VenueMode mode, DeviceMode? device) async {
    if (_busy || (device != null && ref.read(lockedModesProvider).contains(device))) return;
    _busy = true;
    try {
      if (device != null) await ref.read(deviceModeProvider.notifier).choose(device);
      await ref.read(tapProvider.notifier).chooseMode(mode);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => DeviceUsePicker(
        venue: ref.watch(tapProvider.select((s) => s.venue?.name)) ?? '',
        withOwn: true,
        locked: ref.watch(lockedModesProvider),
        nfc: DeviceMode.available.any((m) => m.needsNfc) ? ref.watch(nfcStateProvider).value : null,
        onOpenNfc: DevicePrefs.openNfcSettings,
        onUse: (u) async {
          await _pick(u.mode == null ? VenueMode.standalone : VenueMode.connected, u.mode);
          return null;
        },
        onSignOut: () => ref.read(tapProvider.notifier).forgetPhone(),
      );
}
