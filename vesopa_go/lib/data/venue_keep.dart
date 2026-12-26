/// What this device keeps for the venue it is signed in to, besides its sales
/// (outbox.dart, journal.dart) and open bills (own_bills.dart): where its card
/// payments go, the paired reader, the printers, and what its customer display
/// shows and follows.
///
/// All of it stayed with the device when it changed venue: Card still sent
/// payments to the old venue's terminal, and the display went on with the old
/// venue's adverts (2026-12-25). Now it is put away under the venue's name when
/// the device leaves, and is there again when it comes back.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../display/data/display_options.dart';
import '../payments/go_terminal.dart';
import '../reader/vesopa_reader.dart';

class VenueKeep {
  VenueKeep._();

  /// The venue the kept choices are, '' for none. Not there before 2026-12-25.
  static const _marker = 'go_kept_for';
  static const _readerKey = 'go_kept_reader';
  static const _store = FlutterSecureStorage();

  static List<String> get _keys => [
        // Where a card payment goes: another Go, a card machine, a reader, QR.
        'go_card_terminal_id', 'go_card_terminal_name', 'go_card_machine', 'go_stripe_reader', 'go_teya_machine', 'vesopa_lite_card_via',
        'go_receipt_printer', 'go_kitchen_printer', 'go_kitchen_autoprint',
        // The customer display: its sign-in, its till, its words and pictures.
        'go_display_token', 'display.remote_pairing', 'display.local_adverts', 'display.local_adverts_only',
        for (final k in DisplayOptions.keys) 'go_display_$k',
        // The kitchen's: its sign-in, its board and what it has still to send.
        'go_kitchen_session', 'vesopa_kitchen_board', 'vesopa_kitchen_actions',
        // Addresses on the venue's own network.
        'vesopa_lan_manual', 'vesopa_lan_devices',
      ];

  /// This device is [office]'s now ('' when it is signed in nowhere): the
  /// choices of the venue before are put away, and this one's come out. Safe to
  /// call at every start, and after one that was cut short.
  static Future<void> enter(String office) async {
    try {
      final p = await SharedPreferences.getInstance();
      final signedIn = office.isNotEmpty;
      final from = p.getString(_marker) ?? (signedIn ? office : '');
      if (from != office) {
        for (final k in _keys) {
          final v = p.get(k);
          if (v == null) continue;
          // Kept by nobody (the demo): it goes.
          if (from.isNotEmpty) await _put(p, '$k@$from', v);
          await p.remove(k);
        }
        await _putReaderAway(from);
      }
      await p.setString(_marker, office);
      if (signedIn) {
        for (final k in _keys) {
          final v = p.get('$k@$office');
          if (v == null) continue;
          await _put(p, k, v);
          await p.remove('$k@$office');
        }
        await _bringReaderOut(office);
      }
    } catch (_) {
      // No storage: nothing was kept either.
    }
    await GoTerminalChoice.load();
  }

  static Future<void> _put(SharedPreferences p, String key, Object v) => switch (v) {
        bool() => p.setBool(key, v),
        int() => p.setInt(key, v),
        double() => p.setDouble(key, v),
        List() => p.setStringList(key, [for (final x in v) '$x']),
        _ => p.setString(key, '$v'),
      };

  // The paired reader's key is a secret, so it is not with the rest.

  static Future<void> _putReaderAway(String from) async {
    await VesopaReaders.restore();
    final r = VesopaReaders.current;
    if (r == null) return;
    if (from.isNotEmpty) await _store.write(key: '$_readerKey@$from', value: jsonEncode(r.toJson()));
    await VesopaReaders.forget(r.id);
  }

  static Future<void> _bringReaderOut(String office) async {
    final raw = await _store.read(key: '$_readerKey@$office');
    if (raw == null) return;
    await VesopaReaders.save(PairedReader.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map)));
    await _store.delete(key: '$_readerKey@$office');
  }
}
