/// What this device is used for, on a device the back office leaves to choose
/// (owner, 2026-11-03), and the same page again from Settings, to change it.
/// The page itself is ui/pages/device_use.dart.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/session.dart';
import '../nfc/nfc_state.dart';
import '../ui/device_prefs.dart';
import '../ui/pages/device_use.dart';
import 'device_mode.dart';

/// Settings: change what the device is used for. The one in use stays until
/// the button is pressed, so there is always a way back (before, the use was
/// forgotten first, and the device was stuck on the question).
Future<void> openModeChooser(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const ModeChooserPage(change: true)));

class ModeChooserPage extends ConsumerStatefulWidget {
  const ModeChooserPage({super.key, this.change = false});
  final bool change;

  @override
  ConsumerState<ModeChooserPage> createState() => _ModeChooserPageState();
}

class _ModeChooserPageState extends ConsumerState<ModeChooserPage> {
  // Back from Android's NFC settings: ask again, so the Card terminal opens up
  // the moment NFC is switched on.
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: () => ref.invalidate(nfcStateProvider));

  @override
  void initState() {
    super.initState();
    _life;
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  // Kitchen and Customer display locked for a venue registered through
  // Vesopa Go, and the Card terminal disabled on a device without NFC
  // (owner, 2026-12-12).
  @override
  Widget build(BuildContext context) => DeviceUsePicker(
        venue: ref.watch(tapProvider.select((s) => s.venue?.name)) ?? '',
        current: widget.change ? ref.watch(deviceModeProvider.select((s) => s.mode)) : null,
        locked: ref.watch(lockedModesProvider),
        nfc: DeviceMode.available.any((m) => m.needsNfc) ? ref.watch(nfcStateProvider).value : null,
        onOpenNfc: DevicePrefs.openNfcSettings,
        onUse: (u) async {
          final modes = ref.read(deviceModeProvider.notifier);
          if (!widget.change) {
            await modes.choose(u.mode!);
            return null;
          }
          // Told to the back office first; the new screen then opens by itself
          // with nothing of the old one on top (device_mode.dart).
          return modes.switchTo(u.mode!);
        },
        onBack: widget.change ? () => Navigator.of(context).maybePop() : null,
      );
}
