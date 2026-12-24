// Settings, Switch venue (2026-12-23): another venue on the same Vesopa
// account, or a test venue, behind a manager's PIN the back office checks
// (vesopa_server/src/go_venues.js).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/data/terminal_sync.dart';
import 'package:vesopa_go/ui/pages/switch_venue.dart';

const _live = 'arms@venue.test';
const _test = 'demo.1@vesopa.invalid';

SaleRecord _sale(String id) => SaleRecord(
    id: id, number: 1, at: DateTime(2026, 12, 23, 12), clerk: 'Mo', lines: const [], subtotalMinor: 500, discountMinor: 0, totalMinor: 500, payments: const []);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const store = FlutterSecureStorage();

  setUp(() {
    Journal.persist = true;
    SharedPreferences.setMockInitialValues({'vesopa_lan_key': '{"key":"the live venue"}'});
    FlutterSecureStorage.setMockInitialValues({
      'vesopa_go_token': 'live-token',
      'vesopa_go_device': 'phone-1',
      'vesopa_go_venue': jsonEncode(const Venue(name: 'The Arms', office: _live, mode: VenueMode.connected).toJson()),
    });
  });
  tearDown(() => Journal.persist = false);

  testWidgets('a wrong PIN, then a manager\'s, into the test venue and back; the day\'s sales never mix', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    var here = _live;
    final sent = <(String, String, Map<String, dynamic>)>[];
    final client = MockClient((req) async {
      final auth = req.headers['Authorization'] ?? '';
      final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
      http.Response json(Object j, [int status = 200]) => http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8'});
      if (req.url.path == '/till/venues/unlock') {
        if (body['pin'] != '1111') return json({'error': 'That is not a manager\'s PIN at The Arms.'}, 403);
        return json({
          'pass': 'pass-1',
          'venues': [
            {'id': 1, 'name': 'The Arms', 'current': here == _live, 'test': {'ready': here != _live, 'current': here == _test}},
            {'id': 2, 'name': 'The Inn', 'current': false, 'test': {'ready': false, 'current': false}},
          ],
        });
      }
      if (req.url.path == '/till/venues/switch') {
        sent.add((req.url.path, auth, body));
        here = body['test'] == true ? _test : _live;
        return json({
          'terminalToken': here == _test ? 'test-token' : 'live-token-2',
          'user': {'officeEmail': here, 'officeName': here == _test ? 'The Arms — Demo' : 'The Arms'},
        });
      }
      if (req.url.path.endsWith('/till/staff')) {
        return json([
          if (auth == 'Bearer test-token') {'id': 9, 'name': 'Trainee', 'pin': '1234'} else {'id': 1, 'name': 'Mo', 'pin': '1111'},
        ]);
      }
      return http.Response('{}', 200);
    });

    final container = ProviderContainer(overrides: [apiProvider.overrideWithValue(TapApi(base: 'https://x', client: client))]);
    addTearDown(container.dispose);
    container.listen(journalProvider, (_, _) {});
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (_, child) => TestVenueFrame(child: child!),
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Column(children: [
              Text('home ${ref.watch(tapProvider).venue?.name}'),
              const PinHint(),
              const TestVenueExit(),
              TextButton(onPressed: () => openSwitchVenue(context, ref), child: const Text('settings row')),
            ]),
          ),
        ),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 350));
      }
    }

    Future<void> unlock(String pin) async {
      await tester.enterText(find.byKey(const ValueKey('switch-venue-pin')), pin);
      await tester.tap(find.text('Continue'));
      await settle();
    }

    await settle();
    expect(find.text('home The Arms'), findsOneWidget);
    expect(find.byKey(const ValueKey('test-venue-strip')), findsNothing);
    expect(find.textContaining('Training PINs'), findsNothing);
    container.read(journalProvider.notifier).state = JournalState(sales: [_sale('real')], loaded: true);

    // A real sale is in the day; now the manager moves the phone.
    await tester.tap(find.text('settings row'));
    await settle();
    await unlock('2222');
    expect(find.text('That is not a manager\'s PIN at The Arms.'), findsOneWidget);
    expect(find.text('The Inn'), findsNothing, reason: 'no list before the PIN');
    await unlock('1111');
    expect(find.text('The Inn'), findsOneWidget);
    expect(find.text('This device is here now'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('venue-1')));
    await settle();
    expect(find.byType(AlertDialog), findsNothing, reason: 'it is here already');

    await tester.tap(find.byKey(const ValueKey('venue-1-test')));
    await settle();
    await tester.tap(find.text('Switch'));
    await settle();
    expect(sent.single.$2, 'Bearer live-token');
    expect(sent.single.$3, containsPair('pass', 'pass-1'));
    expect(sent.single.$3, containsPair('venue', 1));
    expect(sent.single.$3, containsPair('test', true));
    expect(sent.single.$3, containsPair('device_id', 'phone-1'));

    var s = container.read(tapProvider);
    expect(s.phase, Phase.locked);
    expect(s.venue!.test, isTrue);
    expect(s.venue!.mode, VenueMode.connected);
    expect(s.staff.map((c) => c.name), ['Trainee']);
    expect(find.byKey(const ValueKey('test-venue-strip')), findsOneWidget);
    expect(find.text('Training PINs: Trainee 1234'), findsOneWidget);
    expect(await store.read(key: 'vesopa_go_token'), 'test-token');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vesopa_lan_key'), isNull, reason: 'the live venue\'s link key is forgotten');
    expect(container.read(journalProvider).sales, isEmpty, reason: 'the real day is not shown while practising');

    // A practice sale, then back to work.
    container.read(journalProvider.notifier).state = JournalState(sales: [_sale('practice')], loaded: true);
    await tester.tap(find.text('Switch venue'));
    await settle();
    await unlock('1111');
    await tester.tap(find.byKey(const ValueKey('venue-1')));
    await settle();
    await tester.tap(find.text('Switch'));
    await settle();
    s = container.read(tapProvider);
    expect(s.venue!.test, isFalse);
    expect(s.staff.map((c) => c.name), ['Mo']);
    expect(find.byKey(const ValueKey('test-venue-strip')), findsNothing);
    expect(container.read(journalProvider).sales.map((x) => x.id), ['real'], reason: 'the practice sale is not in the real day');
    expect(await store.read(key: 'vesopa_go_token'), 'live-token-2');
    stopTerminalSettingsPush();
  });

  testWidgets('sales still waiting to send keep the device where it is', (tester) async {
    SharedPreferences.setMockInitialValues({
      'vesopa_go_outbox': jsonEncode([{'path': '/till/orders', 'body': {'id': 'x'}, 'at': DateTime.now().toIso8601String()}]),
    });
    final client = MockClient((req) async => req.url.path == '/till/orders' ? http.Response('{}', 500) : http.Response('{}', 200));
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(TapApi(base: 'https://x', client: client))],
      child: MaterialApp(
        home: Consumer(builder: (context, ref, _) {
          ref.watch(tapProvider);
          return Scaffold(body: TextButton(onPressed: () => openSwitchVenue(context, ref), child: const Text('settings row')));
        }),
      ),
    ));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.tap(find.text('settings row'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(SwitchVenuePage), findsNothing);
    expect(find.textContaining('still waiting to send'), findsOneWidget);
    stopTerminalSettingsPush();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  test('only the reserved address is a test venue', () {
    Venue at(String office) => Venue(name: 'x', office: office, mode: VenueMode.connected);
    expect(at(_test).test, isTrue);
    expect(at('demo@vesopa.com').test, isFalse);
    expect(at('vesopa.invalid@venue.test').test, isFalse);
  });
}
