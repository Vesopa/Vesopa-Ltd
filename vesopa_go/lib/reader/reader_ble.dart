/// Setting a Vesopa Reader up over Bluetooth: find it, connect, give it the
/// venue's Wi-Fi and pair it to this Go device. The reader's set-up service
/// is in vesopa_go/vesopa_reader/README.md: INFO (read, notify), CONFIG
/// (write JSON lines ending "\n", in chunks), NETWORKS (read).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import 'reader_ble_crypto.dart';
import 'package:vesopa_go/l10n/tr.dart';

const readerService = '6e7a0001-0f6b-4b3e-9a4c-5645534f5041';
const _info = '6e7a0002-0f6b-4b3e-9a4c-5645534f5041';
const _config = '6e7a0003-0f6b-4b3e-9a4c-5645534f5041';
const _networks = '6e7a0004-0f6b-4b3e-9a4c-5645534f5041';

/// A reader seen over Bluetooth.
class NearbyReader {
  const NearbyReader(this.deviceId, this.name, this.rssi);
  final String deviceId;
  final String name;
  final int? rssi;
}

/// What the reader says about itself (its INFO).
class ReaderInfo {
  const ReaderInfo(this.raw);
  final Map<String, dynamic> raw;
  String get id => '${raw['id'] ?? ''}';
  String get name => '${raw['name'] ?? 'Vesopa Reader'}';
  String get fw => '${raw['fw'] ?? ''}';

  /// none, connecting, online, failed
  String get wifi => '${raw['wifi'] ?? 'none'}';
  String get ssid => '${raw['ssid'] ?? ''}';
  String? get ip => raw['ip'] as String?;
  int get port => raw['port'] is num ? (raw['port'] as num).toInt() : 8787;
  bool get paired => raw['paired'] == true;
  bool get nfcBoard => raw['pn532'] == true;

  /// This connection's X25519 public key (firmware 0.5.0 and later).
  String? get publicKey => raw['pk'] is String && (raw['pk'] as String).isNotEmpty ? raw['pk'] as String : null;

  /// The reader has taken Go's hello: secrets can go sealed.
  bool get secure => raw['sec'] == true;
}

class WifiNetwork {
  const WifiNetwork(this.ssid, this.rssi, this.open);
  final String ssid;
  final int rssi;
  final bool open;
}

/// Bluetooth to one reader at a time.
class ReaderBle {
  /// Can this device use Bluetooth now? Null when it can, else why not.
  static Future<String?> whyNot() async {
    try {
      final s = await UniversalBle.getBluetoothAvailabilityState();
      switch (s) {
        case AvailabilityState.poweredOn:
          break;
        case AvailabilityState.poweredOff:
          return 'Bluetooth is off. Switch it on to add a reader.';
        case AvailabilityState.unauthorized:
          return 'Vesopa Go is not allowed to use Bluetooth. Allow it in this device\'s Settings.';
        case AvailabilityState.unsupported:
          return 'This device has no Bluetooth.';
        default:
          break;
      }
      await UniversalBle.requestPermissions();
      return null;
    } catch (e) {
      return tr('Vesopa Go needs Bluetooth to find the reader. Allow it in this device\'s Settings.');
    }
  }

  /// Readers advertising nearby, as they appear.
  static Stream<NearbyReader> scan() {
    late StreamController<NearbyReader> out;
    StreamSubscription<BleDevice>? sub;
    out = StreamController<NearbyReader>(
      onListen: () async {
        sub = UniversalBle.scanStream.listen((d) {
          final name = d.name ?? '';
          if (!name.startsWith('Vesopa Reader') && !d.services.map((s) => s.toLowerCase()).contains(readerService)) return;
          out.add(NearbyReader(d.deviceId, name.isEmpty ? 'Vesopa Reader' : name, d.rssi));
        });
        try {
          await UniversalBle.startScan(scanFilter: ScanFilter(withServices: [readerService]));
        } catch (e) {
          out.addError(e);
        }
      },
      onCancel: () async {
        await sub?.cancel();
        try {
          await UniversalBle.stopScan();
        } catch (_) {}
      },
    );
    return out.stream;
  }

  ReaderBle(this.deviceId);
  final String deviceId;
  int _chunk = 20;
  StreamSubscription<Uint8List>? _sub;
  final _infos = StreamController<ReaderInfo>.broadcast();

  /// The reader's INFO each time it changes.
  Stream<ReaderInfo> get infos => _infos.stream;

  Future<void> connect() async {
    await UniversalBle.connect(deviceId, timeout: const Duration(seconds: 20));
    await UniversalBle.discoverServices(deviceId);
    try {
      final mtu = await UniversalBle.requestMtu(deviceId, 185);
      if (mtu > 23) _chunk = mtu - 3;
    } catch (_) {
      // 20-byte chunks then
    }
    _sub = UniversalBle.characteristicValueStream(deviceId, _info).listen((v) {
      final i = _decode(v);
      if (i != null) _infos.add(i);
    });
    try {
      await UniversalBle.subscribeNotifications(deviceId, readerService, _info);
    } catch (e) {
      debugPrint(tr('go.reader: no INFO notifications ({0}); reading instead', [e]));
    }
  }

  ReaderInfo? _decode(Uint8List v) {
    try {
      final j = jsonDecode(utf8.decode(v));
      return j is Map ? ReaderInfo(Map<String, dynamic>.from(j)) : null;
    } catch (_) {
      return null;
    }
  }

  Future<ReaderInfo> info() async {
    final i = _decode(await UniversalBle.read(deviceId, readerService, _info));
    if (i == null) throw StateError(tr('The reader did not say who it is.'));
    return i;
  }

  /// One message to the reader, in chunks it puts back together.
  Future<void> send(Map<String, Object?> msg) async {
    final bytes = utf8.encode('${jsonEncode(msg)}\n');
    for (var i = 0; i < bytes.length; i += _chunk) {
      final end = i + _chunk > bytes.length ? bytes.length : i + _chunk;
      await UniversalBle.write(deviceId, readerService, _config, Uint8List.fromList(bytes.sublist(i, end)));
    }
  }

  ReaderBleCrypto? _crypto;

  /// Whether set-up messages to this reader go encrypted (firmware 0.5.0+).
  bool get encrypted => _crypto != null;

  /// Starts encrypting the set-up. Firmware 0.5.0 and later put a fresh
  /// public key in INFO for every connection; older readers have none, and
  /// then messages go as before. True when encrypted.
  Future<bool> secure() async {
    if (_crypto != null) return true;
    var i = await info();
    if (i.publicKey == null && i.fw.isNotEmpty && _older(i.fw, '0.5.0')) return false;
    // The reader makes its key pair just after the connection: give it a moment.
    if (i.publicKey == null) i = await waitFor((x) => x.publicKey != null, limit: const Duration(seconds: 8));
    final c = await ReaderBleCrypto.start(i.id, i.publicKey!);
    await send(c.hello);
    await waitFor((x) => x.secure, limit: const Duration(seconds: 10));
    _crypto = c;
    return true;
  }

  static bool _older(String fw, String than) {
    List<int> parts(String v) => [for (final p in v.split('.')) int.tryParse(p) ?? 0];
    final a = parts(fw), b = parts(than);
    for (var k = 0; k < 3; k++) {
      final x = k < a.length ? a[k] : 0, y = k < b.length ? b[k] : 0;
      if (x != y) return x < y;
    }
    return false;
  }

  /// A message holding a secret (wifi, pair, forget): sealed when the reader
  /// can open it, else as it is (firmware before 0.5.0). [pairingKey]: this
  /// device's key for a reader it is already paired to, proved inside the
  /// sealed message (firmware 0.6.0), or sent as "auth" to older firmware.
  Future<void> sendSecret(Map<String, Object?> msg, {String? pairingKey}) async {
    final c = _crypto;
    if (c == null) {
      await send({...msg, 'auth': ?pairingKey});
      return;
    }
    await send(await c.seal({...msg, if (pairingKey != null) 'proof': c.proof(pairingKey)}));
  }

  /// The Wi-Fi networks the reader can see, strongest first.
  Future<List<WifiNetwork>> networks() async {
    await send({'op': 'scan'});
    // The reader scans for a few seconds, then says so in its INFO.
    await infos.first.timeout(const Duration(seconds: 10), onTimeout: () => const ReaderInfo({}));
    final raw = utf8.decode(await UniversalBle.read(deviceId, readerService, _networks));
    final j = jsonDecode(raw);
    final list = <WifiNetwork>[
      if (j is List)
        for (final n in j)
          if (n is Map && '${n['ssid'] ?? ''}'.isNotEmpty) WifiNetwork('${n['ssid']}', (n['rssi'] as num?)?.toInt() ?? -100, n['open'] == true),
    ];
    final seen = <String>{};
    list.sort((a, b) => b.rssi.compareTo(a.rssi));
    return [for (final n in list) if (seen.add(n.ssid)) n];
  }

  /// Waits until the reader's INFO passes [test], reading it now and then
  /// too, in case a notification is missed.
  Future<ReaderInfo> waitFor(bool Function(ReaderInfo) test, {Duration limit = const Duration(seconds: 40)}) async {
    final until = DateTime.now().add(limit);
    final done = Completer<ReaderInfo>();
    final sub = infos.listen((i) {
      if (test(i) && !done.isCompleted) done.complete(i);
    });
    try {
      while (!done.isCompleted && DateTime.now().isBefore(until)) {
        try {
          final i = await info();
          if (test(i) && !done.isCompleted) done.complete(i);
        } catch (_) {}
        if (!done.isCompleted) {
          await Future.any([done.future, Future<void>.delayed(const Duration(seconds: 2))]);
        }
      }
      if (!done.isCompleted) throw TimeoutException(tr('The reader did not answer in time.'));
      return await done.future;
    } finally {
      await sub.cancel();
    }
  }

  Future<void> close() async {
    await _sub?.cancel();
    await _infos.close();
    try {
      await UniversalBle.disconnect(deviceId);
    } catch (_) {}
  }
}
