/// This device's NFC for the screens that offer the Card terminal (the mode
/// where the device itself is the card reader; owner, 2026-12-12): no NFC,
/// the choice is shown disabled with the reason; NFC switched off, it says so
/// and offers Android's NFC settings. Asked again when the app comes back to
/// the front, so switching NFC on in Settings is seen at once.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/device_prefs.dart';

final nfcStateProvider = FutureProvider.autoDispose<NfcState>((ref) => nfcState());

/// Whether the Card terminal may be chosen with [nfc]: not on a device with
/// no NFC, nor with NFC switched off (switch it on first). While it is being
/// checked ([nfc] null), or when the check itself failed, it may: the
/// terminal page says so again if a card cannot be tapped.
bool terminalAllowed(NfcState? nfc) => nfc == null || nfc == NfcState.on || nfc == NfcState.unknown;
