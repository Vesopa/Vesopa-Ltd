/// This phone's own NFC, standing in for the reader's PN532: a tag, a plastic
/// member card or a phone held to the back of the Android is read for its id,
/// named the way the firmware names it (techOf in vesopa_reader.ino).
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';

import 'reader.dart';

class PhoneNfc {
  PhoneNfc(this.reader);
  final SimReader reader;
  bool _on = false;

  static String hex(Uint8List b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

  /// Starts listening. Null when it is listening; else why not.
  Future<String?> start() async {
    if (_on) return null;
    try {
      final a = await NfcManager.instance.checkAvailability();
      if (a != NfcAvailability.enabled) {
        reader.phoneNfc = false;
        reader.touchInfo();
        return a == NfcAvailability.disabled ? 'NFC is off: switch it on in Android settings for real taps.' : 'This phone has no NFC: use the pretend taps.';
      }
      await NfcManager.instance.startSession(
        pollingOptions: {NfcPollingOption.iso14443, NfcPollingOption.iso15693},
        noPlatformSoundsAndroid: false,
        onDiscovered: _found,
      );
      _on = true;
      reader.phoneNfc = true;
      reader.touchInfo();
      return null;
    } catch (e) {
      reader.phoneNfc = false;
      reader.touchInfo();
      return 'NFC did not start: $e';
    }
  }

  Future<void> stop() async {
    if (!_on) return;
    _on = false;
    try {
      await NfcManager.instance.stopSession();
    } catch (_) {}
  }

  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastId = '';

  Future<void> _found(NfcTag tag) async {
    final t = NfcTagAndroid.from(tag);
    if (t == null) return;
    final id = hex(t.id);
    // The same card held a moment is one tap (the firmware waits 2-3 s too).
    final now = DateTime.now();
    if (id == _lastId && now.difference(_last) < const Duration(seconds: 3)) return;
    _last = now;
    _lastId = id;
    final techs = t.techList.map((s) => s.split('.').last).toSet();
    // A phone or watch: a 4-byte random id starting 08, and it answers as ISO-DEP.
    final phone = t.id.length == 4 && t.id.first == 0x08;
    final String tech;
    if (phone) {
      tech = 'phone';
    } else if (techs.contains('MifareClassic')) {
      tech = 'classic';
    } else if (techs.contains('IsoDep')) {
      tech = 'isodep';
    } else if (techs.contains('MifareUltralight')) {
      tech = 'ntag';
    } else {
      tech = 'tag';
    }
    reader.log('NFC tap on the phone: $tech (${t.id.length}-byte id)');
    final why = reader.realTap(id, phone: phone, tech: tech);
    if (why != null) reader.note('NFC tap: $tech $id', detail: why, ok: false);
  }
}
