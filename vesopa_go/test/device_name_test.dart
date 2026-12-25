// What this device is called: the name its records are kept under, which never
// changes, and the name people read. An iPad used to call itself an iPhone
// (owner, 2026-12-25).
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/tv.dart';

const id = '0b63aa11bb22cc33dd44ee55ff667788';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer box;
  final sent = <(String, Map<String, dynamic>)>[];
  var openBills = <Map<String, Object?>>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent.clear();
    openBills = [];
  });
  tearDown(() async {
    box.dispose();
    debugDefaultTargetPlatformOverride = null;
    GoDevice.debugIpad = null;
    TapSession.web = false;
    await Lang.setMine(null);
  });

  /// This app started on a device with [stored] in its Keychain.
  Future<TapSession> start(Map<String, String> stored) async {
    FlutterSecureStorage.setMockInitialValues(stored);
    final client = MockClient((r) async {
      if (r.body.isNotEmpty) sent.add((r.url.path, jsonDecode(r.body) as Map<String, dynamic>));
      return http.Response(jsonEncode(r.url.path == '/till/open-bills' ? {'rev': 1, 'bills': openBills, 'removed': []} : {}), 200);
    });
    box = ProviderContainer(overrides: [apiProvider.overrideWithValue(TapApi(base: 'https://bo.test', client: client))]);
    box.read(tapProvider);
    for (var i = 0; i < 20 && box.read(tapProvider).phase == Phase.booting; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(box.read(tapProvider).phase, Phase.welcome);
    return box.read(tapProvider.notifier);
  }

  void ipad() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GoDevice.debugIpad = true;
  }

  Future<String?> kept(String key) => const FlutterSecureStorage().read(key: key);

  test('an iPad set up as an iPhone keeps the name its sales are under, and people read iPad', () async {
    ipad();
    final tap = await start({'vesopa_go_device': id});
    expect(tap.deviceId, id);
    expect(tap.terminalName, 'iPhone (Vesopa Go) 0B63');
    expect(tap.terminalLabel, 'iPad (Vesopa Go) 0B63');
    expect(await kept('vesopa_go_device_kind'), 'iPhone');
    // The same the next time it is opened.
    box.dispose();
    final again = await start({'vesopa_go_device': id, 'vesopa_go_device_kind': 'iPhone'});
    expect(again.terminalName, 'iPhone (Vesopa Go) 0B63');
    expect(again.terminalLabel, 'iPad (Vesopa Go) 0B63');
  });

  test('an iPad set up now is an iPad in both, however wide its window is later', () async {
    ipad();
    final tap = await start({});
    final tag = tap.deviceId.substring(0, 4).toUpperCase();
    expect(tap.terminalName, 'iPad (Vesopa Go) $tag');
    expect(tap.terminalLabel, 'iPad (Vesopa Go) $tag');
    expect(await kept('vesopa_go_device_kind'), 'iPad');
    expect(await kept('vesopa_go_device'), tap.deviceId);
    GoDevice.debugIpad = false;
    expect(tap.terminalName, 'iPad (Vesopa Go) $tag', reason: 'kept, not worked out again');
  });

  test('an iPhone and an Android device are named as before', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GoDevice.debugIpad = false;
    final phone = await start({'vesopa_go_device': id});
    expect(phone.terminalName, 'iPhone (Vesopa Go) 0B63');
    expect(phone.terminalLabel, 'iPhone (Vesopa Go) 0B63');
    box.dispose();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final stored in [<String, String>{}, {'vesopa_go_device': id}]) {
      final android = await start(stored);
      final tag = android.deviceId.substring(0, 4).toUpperCase();
      expect(android.terminalName, 'Android (Vesopa Go) $tag');
      expect(android.terminalLabel, 'Android (Vesopa Go) $tag');
      box.dispose();
    }
    box = ProviderContainer();
  });

  test('a browser in Welsh reads Welsh, and its sales stay under one name', () async {
    TapSession.web = true;
    await Lang.load();
    await Lang.setMine('cy');
    final tap = await start({});
    final tag = tap.deviceId.substring(0, 4).toUpperCase();
    expect(tap.terminalLabel, 'Ffôn (Vesopa Go) $tag');
    expect(tap.terminalName, 'Phone (Vesopa Go) $tag');
    await Lang.setMine('en');
    expect(tap.terminalName, 'Phone (Vesopa Go) $tag');

    // One set up before: the name it has been using, whichever language comes next.
    box.dispose();
    await Lang.setMine('cy');
    final old = await start({'vesopa_go_device': id});
    expect(old.terminalName, 'Ffôn (Vesopa Go) 0B63');
    await Lang.setMine('en');
    expect(old.terminalName, 'Ffôn (Vesopa Go) 0B63');
    expect(old.terminalLabel, 'Phone (Vesopa Go) 0B63');
  });

  test('a stored name is read as its label: this device, its reader, another device', () async {
    ipad();
    final tap = await start({'vesopa_go_device': id});
    expect(tap.labelOf('iPhone (Vesopa Go) 0B63'), 'iPad (Vesopa Go) 0B63');
    expect(tap.labelOf('iPhone (Vesopa Go) 0B63 reader'), 'iPad (Vesopa Go) 0B63 reader');
    expect(tap.labelOf('iPhone (Vesopa Go) 51B0'), 'iPhone (Vesopa Go) 51B0');
    expect(tap.labelOf('iPhone (Vesopa Go) 51B0', label: 'iPad (Vesopa Go) 51B0'), 'iPad (Vesopa Go) 51B0');
    expect(tap.labelOf('Bar till', label: ''), 'Bar till');
  });

  test('its open tables and its report go by the stored name, and it says it is a tablet', () async {
    ipad();
    final tap = await start({'vesopa_go_device': id});
    tap.state = const TapState(phase: Phase.locked, venue: Venue(name: 'The Vine', office: 'vine@x.test', mode: VenueMode.connected));
    Map<String, Object?> bill(String billId, String terminal, [String? label]) =>
        {'id': billId, 'terminal': terminal, 'terminal_label': ?label, 'table_number': 7, 'payload': {'lines': []}};
    openBills = [
      bill('mine', 'iPhone (Vesopa Go) 0B63'),
      bill('theirs', 'iPhone (Vesopa Go) 51B0', 'iPad (Vesopa Go) 51B0'),
      bill('till', 'Bar till'),
    ];
    await tap.pullBills();
    final bills = box.read(tapProvider).bills;
    expect(bills.containsKey('mine'), isFalse, reason: 'its own, not held by another till');
    expect(bills['theirs']!.heldBy, 'iPad (Vesopa Go) 51B0');
    expect(bills['till']!.heldBy, 'Bar till');

    // Its window as narrow as an iPhone's.
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.devicePixelRatio = 2;
    view.physicalSize = const Size(640, 2048);
    addTearDown(view.reset);
    await tap.refresh();
    final report = sent.firstWhere((s) => s.$1 == '/api/tap/device').$2;
    expect(report['name'], 'iPhone (Vesopa Go) 0B63');
    expect(report['platform'], 'ios');
    expect(report['form'], 'tablet');
  });
}
