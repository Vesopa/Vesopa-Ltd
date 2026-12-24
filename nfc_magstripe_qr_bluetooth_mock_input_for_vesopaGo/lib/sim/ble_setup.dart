/// The reader's Bluetooth set-up service, as the firmware's setupBle():
///
///   service  6e7a0001-0f6b-4b3e-9a4c-5645534f5041
///   INFO     …0002  read, notify   the reader's state as JSON (with "pk", "sec")
///   CONFIG   …0003  write          JSON lines ending "\n", in chunks
///   NETWORKS …0004  read           the Wi-Fi networks it can see
///
/// Vesopa Go finds it by the service id (Cards › Vesopa Reader Connect › Add).
/// Android's advert has room for the 128-bit service id or the name, not both,
/// so the advert carries the id and Go shows "Vesopa Reader".
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ble_peripheral/ble_peripheral.dart';
import 'package:network_info_plus/network_info_plus.dart';

import 'reader.dart';
import 'reader_crypto.dart';

const svcUuid = '6e7a0001-0f6b-4b3e-9a4c-5645534f5041';
const infoUuid = '6e7a0002-0f6b-4b3e-9a4c-5645534f5041';
const configUuid = '6e7a0003-0f6b-4b3e-9a4c-5645534f5041';
const networksUuid = '6e7a0004-0f6b-4b3e-9a4c-5645534f5041';

class BleSetup {
  BleSetup(this.reader);
  final SimReader reader;

  BleSession? _session;
  final _buffer = <int>[];
  Uint8List _info = Uint8List(0);
  Uint8List _networks = Uint8List.fromList(utf8.encode('[]'));
  StreamSubscription<void>? _infoSub;
  bool _started = false;

  Future<String?> start() async {
    if (_started) return null;
    try {
      if (!await BlePeripheral.isSupported()) return 'This phone cannot act as a Bluetooth reader (no BLE peripheral mode).';
      await BlePeripheral.initialize();
      BlePeripheral.setAdvertisingStatusUpdateCallback((advertising, error) {
        reader.bleAdvertising = advertising;
        reader.bleError = error;
        reader.touchInfo();
      });
      BlePeripheral.setConnectionStateChangeCallback(_onConnection);
      BlePeripheral.setReadRequestCallback(_onRead);
      BlePeripheral.setWriteRequestCallback(_onWrite);
      await BlePeripheral.addService(BleService(uuid: svcUuid, primary: true, characteristics: [
        BleCharacteristic(
          uuid: infoUuid,
          properties: [CharacteristicProperties.read.index, CharacteristicProperties.notify.index],
          permissions: [AttributePermissions.readable.index],
        ),
        BleCharacteristic(
          uuid: configUuid,
          properties: [CharacteristicProperties.write.index, CharacteristicProperties.writeWithoutResponse.index],
          permissions: [AttributePermissions.writeable.index],
        ),
        BleCharacteristic(
          uuid: networksUuid,
          properties: [CharacteristicProperties.read.index],
          permissions: [AttributePermissions.readable.index],
        ),
      ]));
      _refreshInfo(notify: false);
      _infoSub = reader.infoChanged.stream.listen((_) => _refreshInfo());
      await BlePeripheral.startAdvertising(services: [svcUuid]);
      _started = true;
      reader.log('Bluetooth set-up on: Vesopa Go can add this reader (Cards › Vesopa Reader Connect)');
      return null;
    } catch (e) {
      reader.bleError = '$e';
      reader.touchInfo();
      return 'Bluetooth did not start: $e';
    }
  }

  Future<void> stop() async {
    await _infoSub?.cancel();
    try {
      await BlePeripheral.stopAdvertising();
    } catch (_) {}
    _started = false;
  }

  void _onConnection(String deviceId, bool connected) {
    reader.bleClients = (reader.bleClients + (connected ? 1 : -1)).clamp(0, 9);
    _buffer.clear();
    if (connected) {
      // A fresh X25519 key pair for this connection, as newConnection() does.
      BleSession.start().then((s) {
        _session = s;
        reader.log('a phone connected over Bluetooth');
        _refreshInfo();
      });
    } else {
      _session = null;
      reader.log('the phone let go of Bluetooth');
      _refreshInfo(notify: false);
      // Android stops advertising on a connection; start again for the next phone.
      unawaited(BlePeripheral.startAdvertising(services: [svcUuid]).catchError((_) {}));
    }
  }

  void _refreshInfo({bool notify = true}) {
    final s = _session;
    _info = Uint8List.fromList(utf8.encode(jsonEncode(reader.info(pk: s?.publicKeyB64, sec: s?.ready ?? false))));
    // Reads are answered from _info; a notify also goes to a subscribed phone.
    if (!notify || !_started) return;
    unawaited(BlePeripheral.updateCharacteristic(characteristicId: infoUuid, value: _info).catchError((_) {}));
  }

  ReadRequestResult? _onRead(String deviceId, String characteristicId, int offset, Uint8List? value) {
    final id = characteristicId.toLowerCase();
    final all = id == infoUuid ? _info : (id == networksUuid ? _networks : null);
    if (all == null) return null;
    // A long read comes in parts: the rest from [offset].
    final part = offset >= all.length ? Uint8List(0) : Uint8List.sublistView(all, offset);
    return ReadRequestResult(value: part, offset: offset);
  }

  WriteRequestResult? _onWrite(String deviceId, String characteristicId, int offset, Uint8List? value) {
    if (characteristicId.toLowerCase() != configUuid || value == null) return null;
    _buffer.addAll(value);
    if (_buffer.length > 2048) _buffer.clear();
    int nl;
    while ((nl = _buffer.indexOf(10)) >= 0) {
      final line = utf8.decode(_buffer.sublist(0, nl), allowMalformed: true);
      _buffer.removeRange(0, nl + 1);
      unawaited(_handle(line));
    }
    return null;
  }

  /// One set-up message: the firmware's handleConfig().
  Future<void> _handle(String msg) async {
    Map<String, dynamic> d;
    try {
      final j = jsonDecode(msg);
      if (j is! Map) throw const FormatException();
      d = Map<String, dynamic>.from(j);
    } catch (_) {
      reader.log('Bluetooth set-up message not understood (${msg.length} bytes): refused');
      return;
    }
    var op = '${d['op'] ?? ''}';
    if (op == 'scan') {
      await _scan();
      return;
    }
    final s = _session;
    if (op == 'hello') {
      final ok = s != null && await s.hello('${d['pk'] ?? ''}');
      reader.log(ok ? 'Bluetooth set-up encrypted' : 'Bluetooth hello refused: not a key');
      _refreshInfo();
      return;
    }
    if (op == 'sealed') {
      final inner = s == null ? null : await s.open(reader.readerId, '${d['n'] ?? ''}', '${d['c'] ?? ''}');
      if (inner == null) {
        reader.log('Bluetooth set-up refused: not sealed for this connection, or replayed');
        return;
      }
      d = inner;
      op = '${d['op'] ?? ''}';
      reader.log('encrypted set-up message: $op');
    } else if (op == 'wifi' || op == 'pair' || op == 'forget') {
      reader.log('set-up refused: not encrypted (update Vesopa Go to 1.2.81 or later)');
      _refreshInfo();
      return;
    }
    // Once paired, only the Go device holding the key may change it: proved, never sent.
    if (reader.localKey.isNotEmpty && !(s?.proofOk(reader.localKey, d['proof']) ?? false)) {
      reader.log('set-up refused: paired to another device (press Forget pairing on the sim to reset)');
      reader.note('Refused a set-up from another Go device', detail: 'This sim is paired already. Forget the pairing to add it to another device.', ok: false);
      _refreshInfo();
      return;
    }
    switch (op) {
      case 'wifi':
        await reader.joinWifi('${d['ssid'] ?? ''}');
      case 'pair':
        await reader.pair(token: '${d['token'] ?? ''}', lkey: '${d['lkey'] ?? ''}', name: d['name'] as String?, newServer: d['server'] as String?);
      case 'forget':
        await reader.forget();
    }
    _refreshInfo();
  }

  /// The networks "seen": this phone's own Wi-Fi when Android tells us its name.
  Future<void> _scan() async {
    String? name;
    try {
      name = await NetworkInfo().getWifiName();
    } catch (_) {}
    name = name?.replaceAll('"', '');
    final list = [
      {'ssid': (name == null || name.isEmpty || name == '<unknown ssid>') ? 'This phone\'s Wi-Fi' : name, 'rssi': -40, 'open': false},
    ];
    _networks = Uint8List.fromList(utf8.encode(jsonEncode(list)));
    reader.log('Wi-Fi scan: ${list.first['ssid']}');
    _refreshInfo();
  }
}
