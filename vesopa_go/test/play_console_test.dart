// Vesopa Play's Venue Console (owner chose design C, 2026-12-20): a sidebar
// on iPad and TV, tabs on phones; the console with the song, the live
// speakers and the Echo Show screens; the Spotify seek bar that stays where
// it was dropped.
//
// Also renders the console to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/play_console_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/play/cast.dart';
import 'package:vesopa_go/play/play_state.dart';
import 'package:vesopa_go/ui/pages/play_alexa.dart';
import 'package:vesopa_go/ui/pages/play_page.dart';
import 'package:vesopa_go/ui/pages/play_screens.dart';
import 'package:vesopa_go/ui/theme.dart';

class _FakeApi extends TapApi {
  int spotifyProgress = 30000;
  final seeks = <int>[];
  final posts = <(String, Map<String, Object?>)>[];
  bool alexaConnected = true;
  final reads = <String>[];
  final moves = <Object?>[];
  bool partyAwake = false;
  List<Map<String, dynamic>> tills = const [];
  List<Map<String, dynamic>> moreEchos = const [];

  @override
  Future<Map<String, dynamic>> getJson(String path) async {
    reads.add(path);
    if (path.startsWith('/till/play/status')) {
      return {
        'enabled': true,
        'configured': {'spotify': true, 'apple': true},
        'spotify': {'connected': true, 'account': 'Meirion Davies', 'premium': true},
        'apple': {'connected': false},
      };
    }
    if (path.startsWith('/till/play/spotify/player')) {
      return {
        'playing': true,
        'progress_ms': spotifyProgress,
        'item': {'id': 't1', 'name': 'Late Service', 'artists': ['The Night Kitchen'], 'duration_ms': 191000},
        'device': {'id': 'd1', 'name': 'Basement Echo Pop', 'volume': 49, 'supports_volume': true},
      };
    }
    if (path.startsWith('/till/play/spotify/devices')) {
      return {
        'devices': [
          {'id': 'd1', 'name': 'Basement Echo Pop', 'type': 'speaker', 'active': true, 'volume': 49},
          {'id': 'd2', 'name': 'Bar Echo Show', 'type': 'speaker'},
          {'id': partyAwake ? 'd3-new' : 'd3', 'name': 'Party Time', 'type': 'speaker', 'asleep': !partyAwake},
        ],
      };
    }
    if (path.startsWith('/till/play/spotify/playlists')) return {'items': const []};
    if (path.startsWith('/till/play/spotify/saved')) return {'saved': {'t1': false}};
    if (path.startsWith('/till/play/alexa')) {
      return {
        'configured': true,
        'accounts': [if (alexaConnected) {'id': 5, 'linked_by': 'Meirion', 'linked_at': '2026-12-22T10:00:00.000Z'}],
        'settings': {'look': 'vesopa', 'motion': true, 'adverts': true, 'sounds': true, 'locked': false},
        'venue_look': {'accent': '#E8A33D', 'logo': null},
        'devices': [
          {'id': 'e1', 'name': 'Kitchen Echo Show 15', 'role': 'kitchen', 'last_seen': DateTime.now().toUtc().toIso8601String()},
          {'id': 'e2', 'name': 'Counter Echo Show 8', 'role': 'customer'},
          ...moreEchos,
        ],
        'tills': tills,
        'screens': {
          'kitchen': {'title': 'Orders · 3 live', 'line1': '#12 Table 4 · 2 mains', 'line2': 'Say "order 12 is ready"'},
          'customer': {'title': 'Your order', 'line1': 'Flat white, Toastie', 'line2': 'Total £8.40 · #13 ready'},
        },
      };
    }
    if (path.startsWith('/api/display/adverts')) return {'adverts': const []};
    throw TapApiError(404, 'not faked: $path');
  }

  @override
  Future<Map<String, dynamic>> put(String path, Map<String, Object?> body) async {
    if (path.endsWith('/transfer')) {
      moves.add(body['device_id']);
      if (body['device_id'] == 'd3') throw TapApiError(404, 'That speaker is asleep.');
    }
    if (path.endsWith('/seek')) seeks.add(body['position_ms']! as int);
    return const {};
  }

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    if (path.endsWith('/alexa/connect')) return const {'app': 'https://alexa.amazon.com/spa/skill-account-linking-consent?state=S9', 'web': 'https://www.amazon.com/ap/oa?state=S9', 'state': 'S9'};
    if (path.endsWith('/alexa/finish')) return {'connected': body['code'] != null};
    if (path.endsWith('/cast/token')) return {'token': 'T'};
    if (path.endsWith('/authorize')) return {'url': 'https://layla.amazon.com/api/skill/link/M1?code=c&state=${body['state']}&source=app'};
    return const {};
  }
}

const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);

Future<void> _fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File('$root/bin/cache/artifacts/material_fonts/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String? dir, String name) async {
  if (dir == null) return;
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pump();
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Takes the page down and stops Vesopa Play's polling, so no timer is left.
Future<void> _close(WidgetTester tester, ProviderContainer box) async {
  await tester.pumpWidget(const SizedBox());
  box.dispose();
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  final dir = Platform.environment['SHOTS'];
  setUpAll(() async {
    if (dir != null) await _fonts();
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  Future<(_FakeApi, ProviderContainer)> open(WidgetTester tester, Size size, Brightness b, GlobalKey key) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}}, venue: _venue, clerk: _clerk);
    final t = Tp.theme(b);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(theme: dir == null ? t : t.copyWith(textTheme: t.textTheme.apply(fontFamily: 'Roboto')), home: const PlayPage()),
      ),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    return (api, box);
  }

  for (final b in Brightness.values) {
    testWidgets('iPad: the sidebar and the console (${b.name})', (tester) async {
      final key = GlobalKey();
      final (_, box) = await open(tester, const Size(1194, 834), b, key);
      expect(tester.takeException(), isNull);
      // The sidebar, not tabs.
      expect(find.byType(TabBar), findsNothing);
      for (final name in ['Now playing', 'Spotify', 'Apple Music', 'Speakers', 'Kitchen Display', 'Customer Display']) {
        expect(find.text(name), findsWidgets, reason: name);
      }
      expect(find.text('Tonight at The Vesopa Kitchen'), findsOneWidget);
      expect(find.text('Late Service'), findsWidgets);
      expect(find.text('Echo Show screens'), findsOneWidget);
      expect(find.text('Flat white, Toastie'), findsOneWidget);
      expect(find.text('Bar Echo Show'), findsOneWidget);
      await _shot(tester, key, dir, 'play-ipad-${b.name}');

      // Kitchen Display: the big Echo Show card and what to say.
      await tester.tap(find.text('Kitchen Display').first);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('What to say'), findsOneWidget);
      expect(find.text('Kitchen Echo Show 15'), findsOneWidget);
      await _shot(tester, key, dir, 'play-ipad-kitchen-${b.name}');
      await _close(tester, box);
    });
  }

  testWidgets('phone: the same parts as tabs', (tester) async {
    final key = GlobalKey();
    final (_, box) = await open(tester, const Size(390, 844), Brightness.light, key);
    expect(tester.takeException(), isNull);
    expect(find.byType(TabBar), findsOneWidget);
    expect(find.text('Tonight at The Vesopa Kitchen'), findsOneWidget);
    await _shot(tester, key, dir, 'play-phone');
    await _close(tester, box);
  });

  for (final (name, size, b) in [('ipad', const Size(1194, 834), Brightness.light), ('phone', const Size(390, 844), Brightness.dark)]) {
    testWidgets('Alexa: accounts, Echos, the look, movement ($name)', (tester) async {
      SharedPreferences.setMockInitialValues({'play.section': 'alexa'});
      final key = GlobalKey();
      final (api, box) = await open(tester, size, b, key);
      if (dir != null) {
        await tester.runAsync(() async {
          for (final a in ['assets/brand/go_mark.png', 'assets/play/alexa-logo.png']) {
            await precacheImage(AssetImage(a), key.currentContext!);
          }
        });
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
      expect(find.text('Alexa is connected'), findsOneWidget);
      expect(find.text('Kitchen Echo Show 15'), findsOneWidget);
      expect(find.text('On now'), findsOneWidget, reason: 'only the Echo seen just now');
      await _shot(tester, key, dir, 'alexa-$name');
      final page = find.byType(Scrollable).last;
      Future<void> tap(Finder f) async {
        await tester.scrollUntilVisible(f, 200, scrollable: find.descendant(of: find.byType(AlexaSection), matching: find.byType(Scrollable)).first);
        await tester.ensureVisible(f);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(f);
        await tester.pump(const Duration(milliseconds: 400));
      }

      expect(page, findsOneWidget);
      await tap(find.byKey(const ValueKey('alexa-look-venue')));
      expect(api.posts.last.$1, '/till/play/alexa/settings');
      expect(api.posts.last.$2, {'look': 'venue'});
      await tap(find.byKey(const ValueKey('alexa-motion')));
      expect(api.posts.last.$2, {'motion': false});
      await _shot(tester, key, dir, 'alexa-look-$name');
      expect(tester.takeException(), isNull);
      await _close(tester, box);
    });
  }

  for (final (name, size, b) in [('ipad', const Size(1194, 834), Brightness.light), ('phone', const Size(390, 844), Brightness.dark)]) {
    testWidgets('the cast button lists TVs, Echos and speakers; each screen asks what to show ($name)', (tester) async {
      final key = GlobalKey();
      final (api, box) = await open(tester, size, b, key);
      const tv = CastTv(id: 'tv1', name: 'Bar TV', host: '192.168.1.40', port: 8009, model: 'Google TV Streamer');
      api.moreEchos = const [
        {'id': 'e3', 'name': 'Echo Show 5', 'role': '', 'screen': true},
        {'id': 'e4', 'name': 'Echo speaker', 'role': 'nowplaying', 'screen': false},
      ];
      api.tills = const [{'device': 't1', 'name': 'Bar till'}, {'device': 't2', 'name': 'Food till'}];
      await tester.tap(find.byType(CastSignalButton).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Screens and speakers'), findsOneWidget, reason: 'the cast button opens it');
      Navigator.of(tester.element(find.text('Screens and speakers'))).pop();
      await tester.pump(const Duration(milliseconds: 500));

      final context = tester.element(find.byType(PlayPage));
      showModalBottomSheet<void>(context: context, isScrollControlled: true, constraints: const BoxConstraints(maxWidth: 640), builder: (_) => ScreensSheet(find: (found) async { found(tv); return [tv]; }, showing: (_) async => true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      final sheet = find.byType(ScreensSheet);
      Finder inSheet(String t) => find.descendant(of: sheet, matching: find.text(t));
      expect(inSheet('Bar TV'), findsOneWidget);
      expect(inSheet('Kitchen Echo Show 15'), findsOneWidget);
      expect(inSheet('Choose what it shows'), findsOneWidget, reason: 'an Echo is listed before it has a screen');
      await _shot(tester, key, dir, 'screens-$name');
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(f);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // An Echo Show: which screen, then whose bill.
      await tester.dragUntilVisible(find.byKey(const ValueKey('alexa-echo-e3')), find.descendant(of: sheet, matching: find.byType(ListView)), const Offset(0, -80));
      await tap(find.descendant(of: sheet, matching: find.byKey(const ValueKey('alexa-echo-e3'))));
      for (final r in ['customer', 'kitchen', 'nowplaying']) {
        expect(find.byKey(ValueKey('show-$r')), findsOneWidget);
      }
      await _shot(tester, key, dir, 'screens-choose-$name');
      await tap(find.byKey(const ValueKey('show-customer')));
      expect(find.text('Whose bill?'), findsOneWidget);
      await tap(find.byKey(const ValueKey('show-t2')));
      expect(api.posts.last.$1, '/till/play/alexa/devices/e3');
      expect(api.posts.last.$2, {'role': 'customer', 'till': 't2'});

      // An Echo with no screen: music or order sounds, never a screen.
      await tester.dragUntilVisible(find.byKey(const ValueKey('alexa-echo-e4')), find.descendant(of: sheet, matching: find.byType(ListView)), const Offset(0, -80));
      await tap(find.descendant(of: sheet, matching: find.byKey(const ValueKey('alexa-echo-e4'))));
      expect(find.byKey(const ValueKey('show-kitchen')), findsNothing);
      await tap(find.byKey(const ValueKey('show-sounds')));
      expect(api.posts.last.$1, '/till/play/alexa/devices/e4');
      expect(api.posts.last.$2, {'role': 'sounds'});

      // A TV already showing Vesopa can be given another screen, or stopped.
      await tester.dragUntilVisible(find.byKey(const ValueKey('screen-tv-tv1')), find.descendant(of: sheet, matching: find.byType(ListView)), const Offset(0, 80));
      await tap(find.byKey(const ValueKey('screen-tv-tv1')));
      expect(find.byKey(const ValueKey('show-stop')), findsOneWidget);
      expect(find.byKey(const ValueKey('show-kitchen')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const ValueKey('show-stop')))).pop();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      await _close(tester, box);
    });
  }

  testWidgets('Wake: says the words, and plays there once the speaker is awake', (tester) async {
    SharedPreferences.setMockInitialValues({'play.section': 'speakers'});
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey());
    await tester.tap(find.text('Wake'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.moves, ['d3'], reason: 'some wake by themselves');
    expect(find.text('"Alexa, Spotify Connect"'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(WakeDialog), findsOneWidget, reason: 'still asleep');
    api.partyAwake = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(WakeDialog), findsNothing);
    expect(api.moves, ['d3', 'd3-new'], reason: 'it came back under another id');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await _close(tester, box);
  });

  testWidgets('a change made somewhere else shows without waiting', (tester) async {
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey());
    api.reads.clear();
    playMoved('screens');
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.reads, contains('/till/play/alexa'));
    api.reads.clear();
    playMoved('player');
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.reads, contains('/till/play/spotify/player'));
    await tester.pump(const Duration(seconds: 1));
    await _close(tester, box);
  });

  test('only the Alexa app\'s own address asks to connect', () {
    const q = '?client_id=vesopa-play-alexa&state=A%2BB';
    expect(alexaAsk(Uri.parse('https://play.vesopa.com/alexa/app$q')), {'client_id': 'vesopa-play-alexa', 'state': 'A+B'});
    for (final other in ['https://play.vesopa.com/alexa$q', 'https://go.vesopa.com/alexa/app$q', 'http://play.vesopa.com/alexa/app$q', 'vesopago://link?c=ABCD1234']) {
      expect(alexaAsk(Uri.parse(other)), isNull, reason: other);
    }
  });

  test('Amazon\'s answer is told from its request', () {
    for (final own in ['https://play.vesopa.com/alexa/app?code=C&state=S', 'vesopago://alexa?error=access_denied&state=S']) {
      expect(alexaAnswer(Uri.parse(own))?['state'], 'S', reason: own);
    }
    for (final other in ['https://play.vesopa.com/alexa/app?client_id=vesopa-play-alexa&state=S', 'https://go.vesopa.com/alexa/app?code=C&state=S', 'vesopago://link?c=ABCD1234', 'vesopago://spotify-auth?code=C&state=S']) {
      expect(alexaAnswer(Uri.parse(other)), isNull, reason: other);
    }
  });

  test('Connect Alexa: the Alexa app asks; without it Amazon\'s sign-in does', () async {
    final api = _FakeApi();
    final apps = <Uri>[];
    final sheets = <String>[];
    Future<String> sheet(String u) async { sheets.add(u); return 'vesopago://alexa?code=C2&state=S10'; }
    alexaStep.value = AlexaStep.rest;
    await connectAlexa(api, openApp: (u) async { apps.add(u); return true; }, openSheet: sheet);
    expect(apps.single.host, 'alexa.amazon.com');
    expect(sheets, isEmpty);
    expect(alexaStep.value, AlexaStep.asking);
    // The answer comes back as a link into Go; twice counts once.
    await finishAlexa(api, const {'code': 'C', 'state': 'S9'});
    await finishAlexa(api, const {'code': 'C', 'state': 'S9'});
    expect(api.posts.where((p) => p.$1.endsWith('/finish')).map((p) => p.$2).toList(), [{'state': 'S9', 'code': 'C'}]);
    expect(alexaStep.value, AlexaStep.connected);

    await connectAlexa(api, openApp: (_) async => false, openSheet: sheet);
    expect(sheets.single, startsWith('https://www.amazon.com/ap/oa'));
    expect(api.posts.last.$2, {'state': 'S10', 'code': 'C2'});
    // Said no at Amazon, and closed the sheet: back to rest, nothing alarming.
    await finishAlexa(api, const {'error': 'access_denied', 'state': 'S11'});
    expect(alexaStep.value, AlexaStep.rest);
    await connectAlexa(api, openApp: (_) async => throw PlatformException(code: 'ACTIVITY_NOT_FOUND'), openSheet: (_) async => throw PlatformException(code: 'CANCELED'));
    expect(alexaStep.value, AlexaStep.rest);
    expect(alexaTrouble.value, isNull);
  });

  testWidgets('Alexa and cast marks move only while connecting, then rest', (tester) async {
    Future<void> show(Widget w) => tester.pumpWidget(ProviderScope(child: MaterialApp(home: Scaffold(body: Center(child: w)))));
    Future<bool> moving() async {
      await tester.pump(const Duration(milliseconds: 100));
      return tester.hasRunningAnimations;
    }

    await show(const AlexaPair());
    expect(await moving(), isFalse);
    await show(const AlexaPair(connecting: true));
    expect(await moving(), isTrue);
    await show(const AlexaPair());
    expect(await moving(), isFalse);
    await show(const AlexaPair(found: 1));
    expect(await moving(), isTrue, reason: 'a new connection');
    await tester.pump(const Duration(seconds: 5));
    expect(await moving(), isFalse, reason: 'and then it relaxes');

    VesopaCast.phase.value = CastPhase.idle;
    await show(const CastSignalButton());
    await tester.pump(const Duration(seconds: 1));
    expect(await moving(), isFalse);
    for (final (phase, moves) in [(CastPhase.connecting, true), (CastPhase.lost, true), (CastPhase.idle, false)]) {
      VesopaCast.phase.value = phase;
      await tester.pump(const Duration(seconds: 4));
      expect(await moving(), moves, reason: phase.name);
    }
    VesopaCast.phase.value = CastPhase.connected;
    await tester.pump();
    expect(await moving(), isTrue);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(await moving(), isFalse);
    VesopaCast.phase.value = CastPhase.idle;
  });

  test('a TV that stops answering is lost, comes back, and is let go', () {
    VesopaCast.phase.value = CastPhase.connected;
    VesopaCast.seen(null);
    expect(VesopaCast.phase.value, CastPhase.connected, reason: 'one silence');
    VesopaCast.seen(null);
    expect(VesopaCast.phase.value, CastPhase.lost);
    VesopaCast.seen(true);
    expect(VesopaCast.phase.value, CastPhase.connected);
    VesopaCast.seen(false);
    expect(VesopaCast.phase.value, CastPhase.idle, reason: 'stopped on the TV');
    for (var i = 0; i < 9; i++) {
      VesopaCast.seen(null);
    }
    expect(VesopaCast.phase.value, CastPhase.idle);
  });

  testWidgets('Connect to Alexa: Allow and Cancel go back to the Alexa app', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}}, venue: _venue, clerk: _clerk);
    final key = GlobalKey();
    final opened = <Uri>[];
    final t = Tp.theme(Brightness.light);
    for (final allow in [true, false]) {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            key: ValueKey(allow),
            theme: dir == null ? t : t.copyWith(textTheme: t.textTheme.apply(fontFamily: 'Roboto')),
            home: Builder(builder: (context) => Scaffold(body: TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AlexaAllowPage(asked: const {'state': 'S1'}, open: (u) async { opened.add(u); return true; }))),
              child: const Text('open'),
            ))),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Connect The Vesopa Kitchen to Alexa?'), findsOneWidget);
      if (allow) {
        if (dir != null) {
          await tester.runAsync(() async {
            for (final a in ['assets/brand/go_mark.png', 'assets/play/alexa-logo.png']) {
              await precacheImage(AssetImage(a), key.currentContext!);
            }
          });
          await tester.pump();
        }
        await _shot(tester, key, dir, 'alexa-allow');
      }
      await tester.tap(find.byKey(ValueKey(allow ? 'alexa-allow' : 'alexa-cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(api.posts.last.$1, '/till/play/alexa/authorize');
      expect(api.posts.last.$2, {'state': 'S1', 'allow': allow});
      expect(opened.last.host, 'layla.amazon.com');
      expect(find.byType(AlexaAllowPage), findsNothing);
    }
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  testWidgets('the Spotify seek bar stays where it was dropped', (tester) async {
    final key = GlobalKey();
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, key);
    final n = box.read(playNowProvider.notifier);
    final sent = n.seek(120000);
    await tester.pump(const Duration(seconds: 1));
    await sent;
    // Spotify still reports the old place for a moment: it is not believed.
    api.spotifyProgress = 31000;
    await n.refresh();
    expect(box.read(playNowProvider).progressMs, 120000);
    // Once Spotify reports the new place it is used again.
    api.spotifyProgress = 121000;
    await n.refresh();
    expect(box.read(playNowProvider).progressMs, 121000);
    expect(api.seeks, [120000]);
    await _close(tester, box);
  });
}
