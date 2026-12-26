// Changing venue leaves nothing of the old one behind (2026-12-25): its sales
// go to it or wait for it, its day and Z are its own, its card choices and
// customer display are put away, and its tables are not on the new floor.
import 'dart:convert';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/data/terminal_sync.dart';
import 'package:vesopa_go/payments/go_terminal.dart';
import 'package:vesopa_go/payments/stripe_machines.dart';
import 'package:vesopa_go/payments/teya_machine.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';
import 'package:vesopa_go/ui/pages/card_machine_page.dart';
import 'package:vesopa_go/ui/pages/stripe_reader_page.dart';

const _arms = 'arms@venue.test', _inn = 'inn@venue.test';
const _names = {_arms: 'The Arms', _inn: 'The Inn'};

Map<String, dynamic> _signedIn(String office) => {
      'terminalToken': 'token $office',
      'user': {'officeEmail': office, 'officeName': _names[office]},
    };

/// The back office: every sale is filed under whoever is signed in.
class _Server {
  bool down = false;

  /// It cannot store a sale, whatever it is.
  bool stuck = false;
  final filed = <String>[];
  final asked = <String>[];
  late final api = TapApi(base: 'https://x', client: MockClient(_answer));

  Future<http.Response> _answer(http.Request req) async {
    if (down) throw http.ClientException('no connection');
    final office = (req.headers['Authorization'] ?? '').replaceFirst('Bearer token ', '');
    http.Response json(Object j) => http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json'});
    asked.add('${req.method} ${req.url} $office');
    if (req.url.path == '/till/orders') {
      if (stuck) return http.Response('{}', 500);
      filed.add('${(jsonDecode(req.body) as Map)['id']} at ${_names[office]}');
      return json({});
    }
    if (req.url.path.endsWith('/till/staff')) return json([{'id': 1, 'name': office == _arms ? 'Mo' : 'Ed', 'pin': '1111'}]);
    if (req.url.path == '/till/open-bills' && req.method == 'GET') return json({'rev': office == _arms ? 90 : 5, 'bills': <Object>[], 'removed': <Object>[]});
    return json({});
  }
}

/// A Keychain that will not open ([locked], an iPhone nobody has unlocked), or
/// not take what is written under [full].
class _Keychain extends TestFlutterSecureStoragePlatform {
  _Keychain(super.data);
  bool locked = false;
  String? full;

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async =>
      locked ? throw Exception('not while it is locked') : super.read(key: key, options: options);

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async =>
      locked || key == full ? throw Exception('not now') : super.write(key: key, value: value, options: options);
}

Future<void> _rest() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;
  late ProviderContainer box;
  TapSession session() => box.read(tapProvider.notifier);
  TapState s() => box.read(tapProvider);

  ProviderContainer open() {
    final c = ProviderContainer(overrides: [apiProvider.overrideWithValue(server.api)]);
    addTearDown(c.dispose);
    // As main.dart does.
    c.listen(journalProvider, (_, _) {});
    c.listen(tapProvider.select((x) => x.lastClosed), (_, closed) {
      if (closed != null) c.read(journalProvider.notifier).recordOnce(closed, categoryNames: const {});
    });
    c.read(tapProvider);
    return c;
  }

  Future<void> signIn(String office) async {
    await session().commissioned(_signedIn(office));
    await session().chooseMode(VenueMode.connected);
    session().signOn(s().staff.single);
    await _rest();
  }

  /// A sale of £5, paid in cash.
  String sell() {
    final bill = session().openTab('Sale');
    session().addLine(bill.id, const Product(id: 'p', name: 'Becks', priceMinor: 500, category: 'beer'));
    session().addTender(bill.id, Tender(id: 't${bill.id}', amountMinor: 500, kind: 'cash', at: DateTime.now()));
    return bill.id;
  }

  List<String> day() => [for (final x in box.read(journalProvider).sales) x.id];

  setUp(() async {
    Journal.persist = true;
    VesopaReaders.debugReset();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    server = _Server();
    box = open();
    await _rest();
  });
  tearDown(() {
    Journal.persist = false;
    stopTerminalSettingsPush();
  });

  test('signed out with sales waiting: never filed at the next venue, sent once back at their own', () async {
    await signIn(_arms);
    server.down = true;
    final sale = sell();
    await _rest();
    expect(s().pendingSync, 1);
    expect(await session().sendWaiting(), 1);
    await session().forgetPhone();
    expect(s().phase, Phase.welcome);

    server.down = false;
    await signIn(_inn);
    expect(server.filed, isEmpty);
    expect(s().pendingSync, 0, reason: 'nothing of the Inn\'s waits');
    final here = sell();
    await _rest();
    expect(server.filed, ['$here at The Inn']);

    await session().forgetPhone();
    await signIn(_arms);
    expect(server.filed, ['$here at The Inn', '$sale at The Arms']);
  });

  test('with a connection the sales go before the sign-out', () async {
    await signIn(_arms);
    server.down = true;
    final sale = sell();
    await _rest();
    server.down = false;
    await session().forgetPhone();
    expect(server.filed, ['$sale at The Arms']);
  });

  test('the day and the Z of each venue are its own, over a sign-out and a restart', () async {
    await signIn(_arms);
    final sale = sell();
    await _rest();
    expect(day(), [sale]);
    await session().forgetPhone();
    await signIn(_inn);
    expect(day(), isEmpty);
    final here = sell();
    await _rest();
    await session().forgetPhone();

    // The demo's practice sales are nobody's.
    session().startDemo();
    await _rest();
    expect(day(), isEmpty);
    await session().forgetPhone();

    box.dispose();
    box = open();
    await _rest();
    await signIn(_arms);
    expect(day(), [sale]);
    await session().moved(_signedIn(_inn));
    expect(day(), [here]);
  });

  test('the next venue starts with its own tables, menu and place in the bills', () async {
    await signIn(_arms);
    session().openTable(const TableInfo(id: 't7', number: 7, name: 'Table 7', area: 'Bar', x: 0, y: 0, seats: 4));
    await session().pullBills();
    expect(server.asked.last, contains('since=90'));
    server.asked.clear();
    await session().forgetPhone();
    expect((await SharedPreferences.getInstance()).getString('vesopa_go_venue_cache'), isNull, reason: 'the old venue\'s menu and staff');

    await signIn(_inn);
    expect(s().bills, isEmpty);
    expect(server.asked.where((x) => x.contains('/till/open-bills?')).first, 'GET https://x/till/open-bills?since=0 $_inn');
    await session().forgetPhone();
    await signIn(_arms);
    expect(s().billsForTable('t7'), hasLength(1), reason: 'still open at its own venue');
  });

  test('card choices and the customer display are put away with the venue, and are back with it', () async {
    await signIn(_arms);
    await GoTerminalChoice.set(const GoTerminalChoice('phone-9', 'Bar phone'));
    await setDeviceMachine('dojo-1');
    await setDeviceStripeReader('tmr_1');
    await setDeviceTeyaMachine('teya-1');
    await box.read(liteSettingsProvider.notifier).set(cardVia: 'qr', allergenAlerts: false);
    await VesopaReaders.save(const PairedReader(id: 'r1', name: 'Bar reader', key: 'k'));
    StripeMachines.usable.value = true;
    StripeMachines.environment = 'sandbox';
    final p = await SharedPreferences.getInstance();
    await p.setString('go_display_token', 'arms display');
    await p.setString('display.remote_pairing', '{"terminal":"t"}');
    await p.setString('go_display_welcome_text', 'Welcome to The Arms');
    await p.setString('display.local_adverts', '[]');

    Future<List<Object?>> kept() async {
      await _rest();
      return [
        GoTerminalChoice.current?.name, await deviceMachine(), await deviceStripeReader(), await deviceTeyaMachine(), //
        box.read(liteSettingsProvider).cardVia, VesopaReaders.current?.name,
        for (final k in ['go_display_token', 'display.remote_pairing', 'go_display_welcome_text', 'display.local_adverts']) p.getString(k),
      ];
    }

    box.read(liteSettingsProvider);
    final arms = await kept();
    expect(arms, ['Bar phone', 'dojo-1', 'tmr_1', 'teya-1', 'qr', 'Bar reader', 'arms display', '{"terminal":"t"}', 'Welcome to The Arms', '[]']);
    final none = [null, null, null, null, '', null, null, null, null, null];

    await session().moved(_signedIn(_inn));
    expect(await kept(), none);
    expect(StripeMachines.usable.value, isNull);
    expect(StripeMachines.environment, isNull);
    expect(box.read(liteSettingsProvider).allergenAlerts, isFalse, reason: 'how the device is used is not a venue\'s');
    await GoTerminalChoice.set(const GoTerminalChoice('phone-2', 'Inn phone'));

    await session().moved(_signedIn(_arms));
    expect(await kept(), arms);
    await session().forgetPhone();
    expect(await kept(), none, reason: 'the demo has none of it either');

    // Closed and opened in between.
    box.dispose();
    box = open();
    await _rest();
    await signIn(_inn);
    expect((await kept()).first, 'Inn phone');
    await session().forgetPhone();
    await signIn(_arms);
    expect(await kept(), arms);
  });

  test('what an older version kept is the venue signed in at the first start', () async {
    box.dispose();
    SharedPreferences.setMockInitialValues({
      'go_card_terminal_id': 'phone-9',
      'go_card_terminal_name': 'Bar phone',
      'vesopa_go_outbox': jsonEncode([{'path': '/till/other', 'body': {'id': 'x'}, 'at': DateTime.now().toIso8601String()}]),
    });
    FlutterSecureStorage.setMockInitialValues({
      'vesopa_go_token': 'token $_arms',
      'vesopa_go_device': 'phone-1',
      'vesopa_go_venue': jsonEncode(const Venue(name: 'The Arms', office: _arms, mode: VenueMode.connected).toJson()),
    });
    server.down = true;
    box = open();
    await _rest();
    expect(GoTerminalChoice.current?.name, 'Bar phone');
    expect(s().pendingSync, 1);
    server.down = false;
    await session().moved(_signedIn(_inn));
    await _rest();
    expect(GoTerminalChoice.current, isNull);
    expect(server.asked.where((x) => x.contains('/till/other')), isEmpty);
  });

  test('an answer asked for at the old venue is not the new one\'s', () async {
    await signIn(_arms);
    final late = session().refresh();
    final bills = session().pullBills();
    await session().moved(_signedIn(_inn));
    await Future.wait([late, bills]);
    expect(s().staff.single.name, 'Ed');
    server.asked.clear();
    await session().pullBills();
    expect(server.asked.last, contains('since=0'));
  });

  test('woken by a notification while the iPhone is locked: not signed out, and its choices stay', () async {
    await signIn(_arms);
    SharedPreferences.setMockInitialValues({'go_receipt_printer': '10.0.0.9'}); // as the version before kept it
    final keychain = _Keychain({
      for (final k in ['vesopa_go_token', 'vesopa_go_venue', 'vesopa_go_device']) k: (await const FlutterSecureStorage().read(key: k))!,
    })..locked = true;
    FlutterSecureStoragePlatform.instance = keychain;
    final app = TestWidgetsFlutterBinding.instance;
    for (final x in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      app.handleAppLifecycleStateChanged(x);
    }
    box = open();
    await _rest();
    expect(s().phase, Phase.booting);

    keychain.locked = false;
    for (final x in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      app.handleAppLifecycleStateChanged(x);
    }
    await _rest();
    expect((s().phase, s().venue?.office), (Phase.locked, _arms));
    expect((await SharedPreferences.getInstance()).getString('go_receipt_printer'), '10.0.0.9');
  });

  test('a store that will not open with Go in front: to the first screen, as before', () async {
    FlutterSecureStoragePlatform.instance = _Keychain({})..locked = true;
    box = open();
    await _rest();
    expect(s().phase, Phase.welcome);
  });

  test('a move cut short never leaves one venue\'s sign-in under the other\'s name', () async {
    await signIn(_arms);
    server.down = true;
    final sale = sell();
    await _rest();
    server.down = false;
    final keychain = _Keychain({
      for (final k in ['vesopa_go_token', 'vesopa_go_venue', 'vesopa_go_device']) k: (await const FlutterSecureStorage().read(key: k))!,
    })..full = 'vesopa_go_venue';
    FlutterSecureStoragePlatform.instance = keychain;
    server.stuck = true; // the sale is still waiting as the device goes
    await session().moved(_signedIn(_inn));
    server.stuck = false;
    box = open(); // started again
    await _rest();
    expect(server.filed, isNot(contains('$sale at The Inn')));
    expect(s().phase, Phase.welcome);
  });

  test('a sale the back office cannot store keeps no device in a test venue', () async {
    const practice = 'demo.1@vesopa.invalid';
    await signIn(_arms);
    server.stuck = true;
    sell();
    await _rest();
    expect(await session().cannotMove(), contains('waiting to send'));
    await session().forgetPhone();
    await session().commissioned(_signedIn(practice));
    await session().chooseMode(VenueMode.connected);
    session().signOn(s().staff.single);
    sell();
    await _rest();
    expect(s().pendingSync, 1);
    expect(await session().cannotMove(), isNull);
  });
}
