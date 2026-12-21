/// After sign-in, on a device the back office leaves to choose: EPOS, Vesopa
/// Kitchen or Customer display (owner, 2026-11-03).
///
/// Laid out the way Apple's setup screens are: a large title that says what
/// is being decided, one sentence under it, and the choices as big, plainly
/// labelled cards (three across where there is room, a list on a phone),
/// each a single tap with a light haptic. Nothing is hidden behind a menu,
/// and the words say it can be changed later, so the choice is not a worry.
library;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/session.dart';
import '../nfc/nfc_state.dart';
import '../ui/device_prefs.dart';
import '../ui/pages/setup.dart' show AnimatedModeChooser;
import 'device_mode.dart';

import 'package:vesopa_go/i18n/i18n.dart';
class ModeChooserPage extends ConsumerStatefulWidget {
  const ModeChooserPage({super.key});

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

  // Drawn as the setup page is (ui/pages/setup.dart): each mode's motion
  // picture, drifting glows, the cards rising in turn (owner, 2026-11-17).
  // Kitchen and Customer display locked for a venue registered through
  // Vesopa Go, and the Card terminal disabled on a device without NFC
  // (owner, 2026-12-12).
  @override
  Widget build(BuildContext context) {
    final venue = ref.watch(tapProvider.select((s) => s.venue?.name)) ?? 'your venue';
    final offersTerminal = DeviceMode.available.any((m) => m.needsNfc);
    return AnimatedModeChooser(
      venue: venue,
      locked: ref.watch(lockedModesProvider),
      nfc: offersTerminal ? ref.watch(nfcStateProvider).value : null,
      onOpenNfc: DevicePrefs.openNfcSettings,
      onChoose: (m) => ref.read(deviceModeProvider.notifier).choose(m),
    );
  }
}
