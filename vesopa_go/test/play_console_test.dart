// Vesopa Play's one page (owner chose "Covers first", 2026-12-23): the covers,
// the speakers, each screen with a live picture and its three keys, and the
// black player along the foot, on every size Go runs on and in every state; the
// Spotify seek bar that stays where it was dropped.
//
// Also renders the page to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/play_console_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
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
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/play/apple_music.dart';
import 'package:vesopa_go/play/audio_route.dart';
import 'package:vesopa_go/play/cast.dart';
import 'package:vesopa_go/play/play_state.dart';
import 'package:vesopa_go/play/play_trouble.dart';
import 'package:vesopa_go/play/spotify_device.dart';
import 'package:vesopa_go/play/spotify_home.dart';
import 'package:vesopa_go/ui/deep_links.dart';
import 'package:vesopa_go/ui/go_frame.dart' show goNavigator;
import 'package:vesopa_go/ui/pages/play_alexa.dart';
import 'package:vesopa_go/ui/pages/play_cast_button.dart';
import 'package:vesopa_go/ui/pages/play_covers.dart';
import 'package:vesopa_go/ui/pages/play_page.dart';
import 'package:vesopa_go/ui/pages/play_player.dart';
import 'package:vesopa_go/ui/pages/play_screens.dart';
import 'package:vesopa_go/ui/pages/play_speakers.dart';
import 'package:vesopa_go/ui/theme.dart';

class _FakeApi extends TapApi {
  int spotifyProgress = 72000;
  final seeks = <int>[];
  final volumes = <Object?>[];
  final plays = <Object?>[];
  final posts = <(String, Map<String, Object?>)>[];
  bool alexaConnected = true;
  final reads = <String>[];
  final moves = <Object?>[];
  bool partyAwake = false;
  List<Map<String, dynamic>> tills = const [];
  List<Map<String, dynamic>> moreEchos = const [];
  List<Map<String, dynamic>>? kitchenEchos; // instead of the usual ones

  // The states a venue can be in.
  bool enabled = true, down = false, playing = true, films = false;
  bool alexaThere = true; // an older back office has none
  bool? echos; // false: none yet
  bool refuses = false; // today's back office: every Spotify call answers 403
  bool volumeShut = false;
  Map<String, Object?>? device = const {'id': 'd1', 'name': 'Basement Echo Pop', 'type': 'Speaker', 'volume': 49, 'supports_volume': true};
  Map<String, Object?> alexaMore = const {};
  bool shuffle = false;
  String repeat = 'off';
  bool noHome = false; // a back office from before /spotify/home
  int covers = 6;
  bool noSongs = false;
  String? contextUri;

  List<Map<String, Object?>> songs(List<String> names, String at) => [
        for (final (i, n) in names.indexed)
          if (i < covers && !noSongs) {'uri': 'spotify:track:$at$i', 'id': '$at$i', 'name': n, 'artists': ['The Night Kitchen'], 'duration_ms': 191000, 'image': 'https://art.test/${(i + at.codeUnitAt(0)) % 6 + 1}.png', 'link': 'https://open.spotify.com/track/$at$i'},
      ];
  List<Map<String, Object?>> get recent => songs(const ['Late Service', 'Velvet Ferry', 'Night Tram', 'Copper Kettle', 'Pickled Moon', 'Shelf Radio'], 't');
  List<Map<String, Object?>> get liked => songs(const ['Marigold Road', 'Slow Tides', 'Paper Lantern', 'Bank Holiday', 'Red Curtain', 'Brass Band'], 'l');
  final puts = <(String, Map<String, Object?>)>[];
  int speakers = 3;
  String live = 'now'; // 'now' the bill, 'collect' numbers, 'idle', 'old' an older back office's words
  Map<String, Object?> spotify = {'connected': true, 'account': 'Meirion Davies', 'premium': true};
  Map<String, Object?> apple = {'connected': false};
  Map<String, Object?> configured = {'spotify': true, 'apple': true};

  Map<String, dynamic> _screens() {
    const look = {'accent': '#C6E24A'};
    if (live == 'old') {
      return {
        'kitchen': {'title': 'Orders · 3 live', 'line1': '#12 Table 4 · 2 mains', 'line2': 'Say "order 12 is ready"'},
        'customer': {'title': 'Your order', 'line1': 'Flat white, Toastie', 'line2': 'Total £8.40 · #13 ready'},
      };
    }
    return {
      'kitchen': {
        'title': 'Orders', 'waiting': live == 'idle' ? 0 : 3, 'look': look, 'venue': 'The Vesopa Kitchen', 'line1': live == 'idle' ? 'No orders waiting' : '#12 Table 4',
        'cards': [
          if (live != 'idle') ...[
            {'id': 1, 'badge': '#12', 'colour': '#F5B301', 'where': 'Table 4', 'items': '2 Burger, Fries, Side salad', 'when': '8 min'},
            {'id': 2, 'badge': '#13', 'colour': '#C6E24A', 'where': 'Takeaway', 'items': 'Toastie, Flat white', 'when': '3 min'},
            {'id': 3, 'badge': '#14', 'colour': '#C6E24A', 'where': 'Table 7', 'items': 'Soup, Bread roll', 'when': 'now'},
          ],
        ],
      },
      'customer': {
        'title': 'Your order', 'look': look, 'venue': 'The Vesopa Kitchen',
        'ready': live == 'collect' ? ['#41', '#42'] : const [],
        'making': live == 'collect' ? ['#43', '#44'] : const [],
        if (live == 'now')
          'bill': {
            'paid': false, 'label': 'Total', 'total': '£15.10', 'change': '',
            'lines': [
              {'name': '2 x Flat white', 'more': false, 'price': '£6.40'},
              {'name': 'Oat milk', 'more': true, 'price': ''},
              {'name': 'Toastie', 'more': false, 'price': '£5.50'},
              {'name': 'Welsh cakes', 'more': false, 'price': '£3.20'},
            ],
          },
      },
      'nowplaying': {'title': 'Now playing', 'look': look, 'line1': 'Late Service', 'line2': 'The Night Kitchen', 'image': 'https://art.test/1.png'},
    };
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async {
    reads.add(path);
    if (down) throw const TapApiError(503, 'The back office cannot be reached.');
    if (path.startsWith('/till/play/status')) return {'enabled': enabled, 'configured': configured, 'spotify': spotify, 'apple': apple};
    if (path.startsWith('/till/play/spotify') && spotify['connected'] != true) throw const TapApiError(409, 'Spotify is not connected.');
    if (path.startsWith('/till/play/spotify') && refuses) {
      throw const TapApiError(403, 'Spotify refused this account: the Spotify account connected here is not yet allowed to use Vesopa Play. Vesopa adds it at developer.spotify.com (User Management); then try again.');
    }
    if (path.startsWith('/till/play/spotify/player')) {
      if (!playing) return {'playing': false, 'item': null, 'device': null};
      return {
        'playing': true,
        'progress_ms': spotifyProgress,
        if (contextUri != null) 'context': {'uri': contextUri},
        'item': {'uri': 'spotify:track:t0', 'id': 't1', 'name': 'Late Service', 'artists': ['The Night Kitchen'], 'duration_ms': 191000, 'image': 'https://art.test/1.png', 'link': 'https://open.spotify.com/track/t1'},
        'shuffle': shuffle,
        'repeat': repeat,
        'device': device,
      };
    }
    if (path.startsWith('/till/play/spotify/devices')) {
      return {
        'devices': [
          {'id': 'd1', 'name': 'Basement Echo Pop', 'type': 'Speaker', 'active': playing, 'volume': 49},
          {'id': 'd2', 'name': 'Whole venue', 'type': 'CastAudio', 'favourite': true},
          {'id': partyAwake ? 'd3-new' : 'd3', 'name': 'Terrace Echo', 'type': 'Speaker', 'asleep': !partyAwake},
          for (var i = 4; i <= speakers; i++) {'id': 'd$i', 'name': 'Old speaker $i', 'type': 'Speaker', 'asleep': true},
        ].take(speakers).toList(),
      };
    }
    if (path == '/till/play/spotify/home') {
      if (noHome) throw const TapApiError(404, 'Vesopa answered 404.');
      return {'recent': recent, 'playlists': (await getJson('/till/play/spotify/playlists'))['items'], 'liked': liked, 'liked_total': 41, 'failed': const []};
    }
    if (path.startsWith('/till/play/spotify/recent')) return {'items': recent};
    if (path.startsWith('/till/play/spotify/liked')) return {'items': liked, 'total': 41};
    if (path.startsWith('/till/play/spotify/playlists') || path.startsWith('/till/play/apple/library')) {
      final apple = path.contains('apple');
      final lists = [
        for (final (i, n) in const ['Friday night', 'Sunday lunch', 'Quiet morning', 'Quiz night', 'Match day', 'Closing time'].indexed)
          if (i < covers) {'uri': 'spotify:playlist:p$i', 'id': 'p$i', if (apple) 'type': 'library-playlists', 'name': apple ? 'Apple $n' : n, 'owner': 'Meirion', 'tracks': 40, 'image': 'https://art.test/${(i + 2) % 6 + 1}.png'},
      ];
      if (apple) lists.add({'type': 'playlists', 'id': 'p.fav', 'library_id': 'p.fav', 'name': 'Favorite Songs', 'image': 'https://art.test/3.png'});
      return apple ? {'songs': const [], 'albums': const [], 'playlists': lists} : {'items': lists};
    }
    if (path.startsWith('/till/play/spotify/saved')) return {'saved': {'t1': true}};
    if (path.startsWith('/till/play/spotify/queue')) return {'current': {'name': 'Late Service', 'artists': ['The Night Kitchen']}, 'queue': [{'name': 'Second Sitting', 'artists': ['The Night Kitchen']}]};
    if (path.startsWith('/till/play/spotify/')) return {'items': const []};
    if (path.startsWith('/till/play/alexa')) {
      if (!alexaThere) throw const TapApiError(404, 'Not found');
      return {
        'configured': true,
        'accounts': [if (alexaConnected) {'id': 5, 'linked_by': 'Meirion', 'linked_at': '2026-12-22T10:00:00.000Z'}],
        'settings': {'look': 'vesopa', 'motion': true, 'adverts': true, 'sounds': true, 'locked': false},
        'venue_look': {'accent': '#E8A33D', 'logo': null},
        'devices': [
          if (kitchenEchos != null) ...kitchenEchos! else if (echos != false) ...[
            {'id': 'e1', 'name': 'Kitchen Echo Show 15', 'role': 'kitchen', 'last_seen': DateTime.now().toUtc().toIso8601String()},
            {'id': 'e2', 'name': 'Counter Echo Show 8', 'role': 'customer'},
            ...moreEchos,
          ],
        ],
        'tills': tills,
        'screens': _screens(),
        ...alexaMore,
      };
    }
    if (path.startsWith('/api/display/adverts')) {
      return {'adverts': [if (films) {'kind': 'video', 'title': 'Christmas menu', 'bytes': 12000000, 'url': '/films/menu.mp4'}]};
    }
    throw TapApiError(404, 'not faked: $path');
  }

  @override
  Future<Map<String, dynamic>> put(String path, Map<String, Object?> body) async {
    puts.add((path.split('/').last, body));
    if (path.endsWith('/shuffle')) shuffle = body['state'] == true;
    if (path.endsWith('/repeat')) repeat = '${body['state']}';
    if (path.endsWith('/volume') && volumeShut) throw const TapApiError(403, 'Player command failed: Cannot control device volume');
    if (path.endsWith('/transfer')) {
      moves.add(body['device_id']);
      if (body['device_id'] == 'd3') throw TapApiError(404, 'That speaker is asleep.');
    }
    if (path.endsWith('/seek')) seeks.add(body['position_ms']! as int);
    if (path.endsWith('/volume')) volumes.add(body['volume']);
    if (path.endsWith('/play')) plays.add(body['uri'] ?? (body['uris']! as List)[body['offset']! as int]);
    return const {};
  }

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    if (path.endsWith('/alexa/connect')) return const {'app': 'https://alexa.amazon.com/spa/skill-account-linking-consent?state=S9', 'web': 'https://www.amazon.com/ap/oa?state=S9', 'state': 'S9'};
    if (path.endsWith('/alexa/finish')) return {'connected': body['code'] != null};
    if (path.endsWith('/spotify/connect')) return {'url': 'https://accounts.spotify.com/authorize?state=S', if (body['app'] == true) 'app': const {'client_id': 'CID', 'redirect_uri': 'vesopago://spotify-auth', 'scopes': ['a', 'b'], 'state': 'STATE-APP'}};
    if (path.endsWith('/spotify/finish')) return const {'ok': true, 'account': 'Meirion Davies', 'premium': true};
    if (path.endsWith('/cast/token')) return {'token': 'T'};
    if (path.endsWith('/play/link')) return const {'code': 'K7QM2X', 'url': 'https://play.vesopa.com/connect?c=K7QM2X'};
    if (path.endsWith('/alexa/link')) return const {'code': '481920'};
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
  // The Vesopa Kitchen's own lettering, a good deal wider than Roboto: a page
  // that fits in Roboto did not on the owner's iPad (2026-12-24).
  final rubik = FontLoader('Rubik');
  for (final f in ['400', '700']) {
    rubik.addFont(Future.value(ByteData.view(File('../vesopa_server/public/assets/fonts/rubik/rubik-$f.ttf').readAsBytesSync().buffer)));
  }
  await rubik.load();
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String? dir, String name) async {
  if (dir == null) return;
  await tester.runAsync(() async {
    for (final a in ['assets/play/apple-music-icon.png', 'assets/play/alexa-logo.png', 'assets/brand/go_mark.png']) {
      await precacheImage(AssetImage(a), key.currentContext!);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Four covers and a picture for the song, drawn here: nothing is fetched.
final _covers = <String, Uint8List>{};
Future<void> _drawCovers() async {
  const looks = [(0xFF15403C, 0xFFF2C14E, 0xFFE4572E), (0xFFE4572E, 0xFF2B2D42, 0xFFF2C14E), (0xFFF2D8A7, 0xFFD9653B, 0xFF7A9E7E), (0xFFA9C6D9, 0xFFF7F3E8, 0xFF3C5A78), (0xFF3B2C59, 0xFFC86FC9, 0xFFF4D35E), (0xFFF7B733, 0xFF5B2106, 0xFFE8590C)];
  for (final (i, (ground, disc, foot)) in looks.indexed) {
    final rec = ui.PictureRecorder();
    Canvas(rec)
      ..drawRect(const Rect.fromLTWH(0, 0, 300, 300), Paint()..color = Color(ground))
      ..drawCircle(Offset(i.isEven ? 198 : 150, i.isEven ? 108 : 150), 62, Paint()..color = Color(disc))
      ..drawRect(Rect.fromLTWH(0, i.isEven ? 225 : 250, 300, 75), Paint()..color = Color(foot));
    final image = await rec.endRecording().toImage(300, 300);
    _covers['/${i + 1}.png'] = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  }
}

class _Covers implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _CoverRequest(_covers[url.path] ?? Uint8List(0));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _CoverRequest implements HttpClientRequest {
  _CoverRequest(this.bytes);
  final Uint8List bytes;
  @override
  Future<HttpClientResponse> close() async => _CoverResponse(bytes);
  @override
  HttpHeaders get headers => _NoHeaders();
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _NoHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _CoverResponse extends Stream<List<int>> implements HttpClientResponse {
  _CoverResponse(this.bytes);
  final Uint8List bytes;
  @override
  int get statusCode => bytes.isEmpty ? 404 : 200;
  @override
  int get contentLength => bytes.length;
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.value(bytes).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// Takes the page down and stops Vesopa Play's polling, so no timer is left.
Future<void> _close(WidgetTester tester, ProviderContainer box) async {
  await tester.pumpWidget(const SizedBox());
  box.dispose();
  await tester.pump(const Duration(seconds: 30));
  debugNetworkImageHttpClientProvider = null;
}

void main() {
  final dir = Platform.environment['SHOTS'];
  setUpAll(() async {
    await _fonts(); // real letters, so what fits here fits on a device
    await _drawCovers();
  });
  setUp(() {
    // One that failed leaves nothing for the next.
    debugDefaultTargetPlatformOverride = null;
    debugNetworkImageHttpClientProvider = null;
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    AudioRoutes.debugRoute = const AudioRoute(volume: 0.5);
    AudioRoutes.debugOutputs = const [];
    AudioRoutes.debugVolumes.clear();
    AppleMusicOnDevice.now.value = const AppleMusicState();
    VesopaCast.tvs.value = const [];
  });
  tearDown(() => AudioRoutes.debugRoute = null);

  const counterTv = CastTv(id: 'tv1', name: 'Counter TV', host: '192.168.1.40', port: 8009, model: 'Google TV Streamer');

  Future<(_FakeApi, ProviderContainer)> open(WidgetTester tester, Size size, Brightness b, GlobalKey key, {_FakeApi? fake, double text = 1, List<CastTv> tvs = const [], List<CastTv> lit = const [], String font = 'Roboto'}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    debugNetworkImageHttpClientProvider = _Covers.new;
    final api = fake ?? _FakeApi();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}}, venue: _venue, clerk: _clerk);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        key: key,
        // Pushed, as it is in Go, so it has its way back.
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tp.theme(b, font: font),
          initialRoute: '/play',
          routes: {'/': (_) => const Scaffold(), '/play': (_) => PlayPage(findTvs: (found) async => tvs, tvShowing: (tv) async => lit.contains(tv))},
        ),
      ),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    return (api, box);
  }

  /// Down the whole page, so everything on it has been laid out.
  Future<void> toTheEnd(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -500), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  /// On a tablet the screens are a line at the foot, and the speakers are with
  /// the volume: each opened as a person does.
  Future<void> press(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> tapOn(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(f);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  for (final b in Brightness.values) {
    testWidgets('iPad: everything on one page (${b.name})', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final key = GlobalKey();
      final (_, box) = await open(tester, const Size(1194, 834), b, key, tvs: const [counterTv], lit: const [counterTv]);
      expect(tester.takeException(), isNull);
      // No sidebar and no tabs.
      expect(find.byType(TabBar), findsNothing);
      for (final name in ['Vesopa Play', 'Late Service', 'The Night Kitchen', 'Recently played', 'Velvet Ferry', 'Favourites', 'Marigold Road', 'Playlists', 'Friday night', 'Basement Echo Pop', 'Screens', 'Counter TV', 'Meirion Davies', 'Change account', 'Search']) {
        // The speaker is named with the volume.
        expect(find.text(name), findsWidgets, reason: name);
      }
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.byTooltip('Open in Spotify'), findsOneWidget, reason: 'Spotify asks for a way back to the song');
      // Two by two, square, side by side.
      expect(tester.widgetList(find.byType(CoverTile)).length, 12);
      final tops = [for (final n in ['Recently played', 'Favourites', 'Playlists']) tester.getTopLeft(find.text(n)).dy];
      expect(tops.toSet(), hasLength(1));
      // The screens show the venue's own orders and bill.
      await _shot(tester, key, dir, 'ipad-landscape-${b.name}');
      await press(tester, 'play-screens');
      final kitchen = find.byKey(const ValueKey('play-echo-e1'));
      for (final t in ['#12', '#13', '#14', 'Table 4', '2 Burger']) {
        expect(find.descendant(of: kitchen, matching: find.text(t)), findsOneWidget, reason: t);
      }
      expect(find.descendant(of: kitchen, matching: find.byType(OnNow)), findsOneWidget);
      final counter = find.byKey(const ValueKey('play-echo-e2'));
      for (final t in ['2 x Flat white', '£6.40', '£15.10', 'Customer Display']) {
        expect(find.descendant(of: counter, matching: find.text(t)), findsOneWidget, reason: t);
      }
      expect(find.descendant(of: counter, matching: find.text('Oat milk')), findsNothing, reason: 'the small lines are left to the real one');
      expect(find.descendant(of: counter, matching: find.byType(OnNow)), findsNothing);
      await _shot(tester, key, dir, 'ipad-screens-${b.name}');
      await press(tester, 'play-screens');
      await press(tester, 'play-speaker');
      for (final name in ['Speakers', 'This iPad', 'Whole venue', 'Terrace Echo', 'Counter TV', 'Up next']) {
        expect(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining(name)), findsWidgets, reason: name); // a favourite has its star after it
      }
      await _shot(tester, key, dir, 'ipad-speakers-${b.name}');
      await _close(tester, box);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('phone: covers, speakers, screens in one scroll over the bar (${b.name})', (tester) async {
      final key = GlobalKey();
      final (api, box) = await open(tester, const Size(390, 844), b, key, fake: _FakeApi()..films = true, tvs: const [counterTv]);
      expect(tester.takeException(), isNull);
      expect(find.byType(TabBar), findsNothing);
      await _shot(tester, key, dir, 'phone-${b.name}');
      final bar = tester.getRect(find.byKey(const ValueKey('play-bar')));
      expect(bar.bottom, 844);
      for (final k in ['play-shuffle', 'play-back', 'play-toggle', 'play-next', 'play-repeat', 'play-volume', 'play-speaker']) {
        expect(bar.contains(tester.getCenter(find.byKey(ValueKey(k)))), isTrue, reason: k);
      }
      double top(String text) => tester.getTopLeft(find.text(text, skipOffstage: false).first).dy;
      expect(top('Recently played') < top('Favourites'), isTrue);
      // The song's speaker opens them all, with the volume.
      await tapOn(tester, find.byKey(const ValueKey('play-speaker')));
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.byType(PlayVolume)), findsOneWidget);
      expect(find.text('Whole venue'), findsWidgets);
      await _shot(tester, key, dir, 'phone-speakers-${b.name}');
      await tapOn(tester, find.descendant(of: find.byType(BottomSheet), matching: find.text('Whole venue')));
      await tester.pump(const Duration(seconds: 1));
      expect(api.moves, ['d2']);
      expect(find.byType(BottomSheet), findsNothing, reason: 'the music has moved: the sheet closes');
      await tester.dragUntilVisible(find.text('Screens'), find.byType(ListView).first, const Offset(0, -200));
      await tester.pump(const Duration(milliseconds: 100));
      expect(top('Speakers') < top('Screens'), isTrue);
      await _shot(tester, key, dir, 'phone-middle-${b.name}');
      await toTheEnd(tester);
      expect(find.text('Christmas menu'), findsOneWidget, reason: 'the venue has a film');
      await _shot(tester, key, dir, 'phone-end-${b.name}');
      expect(tester.takeException(), isNull);
      await _close(tester, box);
    });
  }

  final places = <List<Rect>>[];
  for (final (name, service) in const [('refused', 'spotify'), ('apple', 'apple')]) {
    testWidgets('the owner\'s iPad, in the venue\'s own lettering: $name', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final key = GlobalKey();
      final fake = _FakeApi()
        ..playing = false
        ..apple = {'connected': true}
        ..spotify = {'connected': false, 'status': 'refused', 'refused': true, 'account': null}
        ..kitchenEchos = [
          {'id': 'e1', 'name': 'Echo Show 5', 'role': 'kitchen', 'screen': true, 'last_seen': DateTime.now().toUtc().toIso8601String()},
          {'id': 'e2', 'name': 'Echo Show 8', 'role': 'customer', 'screen': true},
        ];
      final (_, box) = await open(tester, const Size(1080, 810), Brightness.dark, key, fake: fake, font: 'Rubik', tvs: const [CastTv(id: 'tv1', name: 'Google TV', host: 'h', port: 8009, model: 'Chromecast')]);
      if (service == 'apple') await tapOn(tester, find.byKey(const ValueKey('service-apple')));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await _shot(tester, key, dir, 'owner-ipad-$name');
      RenderParagraph at(Finder f) => tester.renderObject<RenderParagraph>(f);
      void whole(Finder within, String words) {
        final it = at(find.descendant(of: within, matching: find.text(words)));
        expect(it.didExceedMaxLines, isFalse, reason: words);
        expect(it.textScaler.scale(it.text.style!.fontSize!), lessThanOrEqualTo(15), reason: words);
      }

      // The screens are one short line at the foot, every name and job in full.
      final line = find.byKey(const ValueKey('play-screens'));
      final bar = tester.getRect(find.byKey(const ValueKey('play-bar'))).top;
      for (final w in ['Echo Show 5', 'Kitchen Display', 'Echo Show 8', 'Customer Display', 'Google TV', 'Choose']) {
        whole(line, w);
      }
      expect(find.byKey(const ValueKey('set-e1-kitchen')), findsNothing);
      expect(tester.getRect(line).bottom, closeTo(bar, 1));
      whole(find.byKey(const ValueKey('play-speaker')), service == 'apple' ? 'This iPad' : 'Choose a speaker');
      // The same place on Spotify and on Apple Music.
      places.add([for (final f in [line, find.byKey(const ValueKey('play-search')), find.byKey(const ValueKey('play-speaker')), find.byKey(const ValueKey('play-toggle'))]) tester.getRect(f)]);
      if (places.length == 2) expect(places.first, places.last);

      // Opened: over the covers, which stay where they are; each screen in its
      // own place, and no finger moves them out of it.
      final top = find.byKey(const ValueKey('service-apple'));
      final before = tester.getRect(top);
      await tapOn(tester, line);
      await _shot(tester, key, dir, 'owner-ipad-$name-screens');
      expect(tester.getRect(top), before);
      List<Rect> cards() => [for (final k in ['play-echo-e1', 'play-echo-e2', 'play-tv-tv1']) tester.getRect(find.byKey(ValueKey(k)))];
      final shown = cards();
      for (final (n, r) in shown.indexed) {
        expect(r.left >= 30 && r.right <= 1050 && r.bottom <= bar, isTrue);
        for (final o in shown.skip(n + 1)) {
          expect(r.overlaps(o), isFalse);
        }
      }
      await tester.drag(find.byKey(const ValueKey('play-echo-e2')), const Offset(-300, 0), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 400));
      expect(cards(), shown);
      await tapOn(tester, line);
      expect(find.byKey(const ValueKey('set-e1-kitchen')), findsNothing);

      // The volume's own button opens every speaker, beside the song.
      await tapOn(tester, find.byKey(const ValueKey('play-speaker')));
      await tester.pump(const Duration(milliseconds: 500));
      for (final k in ['speaker-here', 'speaker-echo-e1', 'speaker-echo-e2', 'speaker-cast-tv1']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      expect(tester.takeException(), isNull);
      await _shot(tester, key, dir, 'owner-ipad-$name-speakers');
      await _close(tester, box);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final (name, size) in const [('phone-small', Size(360, 740)), ('phone', Size(390, 844)), ('phone-turned', Size(844, 390)), ('ipad-portrait', Size(834, 1194)), ('ipad', Size(1194, 834)), ('tv', Size(960, 540)), ('tv-1080', Size(1920, 1080))]) {
    for (final text in const [1.0, 1.3, 2.0]) {
      testWidgets('everything fits: $name, letters at $text', (tester) async {
        final key = GlobalKey();
        final b = size.width == 960 || size.width == 844 ? Brightness.dark : Brightness.light;
        final fake = _FakeApi()
          ..speakers = 12
          ..films = true
          ..moreEchos = const [{'id': 'e3', 'name': 'An Echo with quite a long name by the door', 'role': '', 'screen': true}, {'id': 'e4', 'name': 'Echo Pop', 'role': 'sounds', 'screen': false}]
          ..tills = const [{'device': 't1', 'name': 'Bar till'}, {'device': 't2', 'name': 'Food till'}];
        final (_, box) = await open(tester, size, b, key, fake: fake, text: text, font: 'Rubik', tvs: const [counterTv, CastTv(id: 'tv2', name: 'Function room television', host: 'h', port: 1)], lit: const [counterTv]);
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, 'fit-$name-$text');
        await toTheEnd(tester);
        expect(tester.takeException(), isNull);
        if (text == 2.0) await _shot(tester, key, dir, 'fit-$name-$text-end');
        if (find.byKey(const ValueKey('play-screens')).evaluate().isNotEmpty) {
          await press(tester, 'play-screens');
          expect(tester.takeException(), isNull);
          await _shot(tester, key, dir, 'fit-$name-$text-screens');
          await press(tester, 'play-screens-turn');
        }
        await press(tester, find.byKey(const ValueKey('play-open')).evaluate().isEmpty ? 'play-song' : 'play-open');
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, 'fit-$name-$text-player');
        await _close(tester, box);
      });
    }
  }

  for (final b in Brightness.values) {
    for (final (name, size) in const [('ipad-portrait', Size(834, 1194)), ('tv', Size(960, 540)), ('phone-turned', Size(844, 390))]) {
      testWidgets('$name (${b.name})', (tester) async {
        final key = GlobalKey();
        final (_, box) = await open(tester, size, b, key, tvs: const [counterTv], lit: const [counterTv]);
        expect(tester.takeException(), isNull);
        await _shot(tester, key, dir, '$name-${b.name}');
        await _close(tester, box);
      });
    }
  }

  testWidgets('everything fits in Welsh', (tester) async {
    SharedPreferences.setMockInitialValues({'vesopa_lang': 'cy'});
    await tester.runAsync(Lang.load);
    addTearDown(() => Lang.current.value = 'en');
    for (final (name, size) in const [('phone', Size(360, 740)), ('ipad', Size(1194, 834))]) {
      final key = GlobalKey();
      final (_, box) = await open(tester, size, Brightness.light, key, tvs: const [counterTv]);
      expect(find.text('Chwaraewyd yn ddiweddar'), findsOneWidget);
      await _shot(tester, key, dir, 'welsh-$name');
      await tester.dragUntilVisible(find.text('Sgriniau'), find.byType(ListView).first, const Offset(0, -200));
      await toTheEnd(tester);
      expect(tester.takeException(), isNull);
      await _close(tester, box);
    }
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(Lang.load);
  });

  // Each state the page can be in, what it says, and nothing broken.
  final states = <String, (void Function(_FakeApi), List<String>, List<String>)>{
    'off': ((a) => a.enabled = false, ['Vesopa Play is switched off'], ['Screens']),
    'unreachable': ((a) => a.down = true, ['The back office cannot be reached.', 'Try again'], []),
    'not-connected': ((a) => a.spotify = {'connected': false}, ['Connect with', 'Use another phone instead', 'Screens'], ['Playlists', 'Late Service']),
    'expired': ((a) => a.spotify = {'connected': false, 'status': 'expired'}, ['Spotify asked to be connected again.', 'Connect with'], []),
    'not-set-up': ((a) { a.configured = const {'spotify': false, 'apple': false}; a.spotify = {'connected': false}; }, ['Not set up on this back office yet.'], ['Connect with']),
    'not-premium': ((a) => a.spotify = {'connected': true, 'premium': false, 'account': 'M'}, ['This account is not Premium: Spotify does not let it be controlled.', 'Use another account'], ['Playlists']),
    'nothing-playing': ((a) => a.playing = false, ['Last played', 'Late Service', '0:00', '3:11', 'Playlists'], ['Nothing playing']),
    'old-back-office': ((a) => a.alexaThere = false, ['Echos need the newest back office.', 'Late Service'], ['Connect Alexa']),
    'old-screens': ((a) => a.live = 'old', ['Flat white, Toastie', '#12 Table 4 · 2 mains'], []),
    'no-screens': ((a) { a.echos = false; a.alexaConnected = false; }, ['No screens yet', 'Connect Alexa'], []),
    'older-back-office': ((a) => a.noHome = true, ['Recently played', 'Velvet Ferry', 'Favourites', 'Marigold Road', 'Playlists'], []),
    'only-playlists': ((a) { a.noHome = true; a.noSongs = true; }, ['Playlists'], ['Recently played', 'Favourites']),
    'no-music': ((a) => a.covers = 0, ['No music here yet. Search to choose some.'], ['Playlists']),
    'idle-screens': ((a) => a.live = 'idle', ['No orders waiting', 'Welcome'], []),
    'collect': ((a) => a.live = 'collect', ['Please collect', '#41', 'Being made', '#43'], []),
    'no-speakers': ((a) => a.speakers = 0, ['No speakers are on. Play here through this device\'s Spotify app, or switch a speaker on.', 'This tablet'], ['Wake']),
  };
  for (final e in states.entries) {
    testWidgets('state: ${e.key}', (tester) async {
      final key = GlobalKey();
      final fake = _FakeApi();
      e.value.$1(fake);
      final (_, box) = await open(tester, const Size(1194, 834), e.key.length.isEven ? Brightness.light : Brightness.dark, key, fake: fake);
      expect(tester.takeException(), isNull);
      if (const ['old-back-office', 'old-screens', 'no-screens', 'idle-screens', 'collect'].contains(e.key)) await press(tester, 'play-screens');
      if (e.key == 'no-speakers') await press(tester, 'play-speaker');
      for (final t in e.value.$2) {
        expect(find.text(t), findsWidgets, reason: t);
      }
      for (final t in e.value.$3) {
        expect(find.text(t), findsNothing, reason: t);
      }
      await _shot(tester, key, dir, 'state-${e.key}');
      if (e.key == 'unreachable') {
        fake.down = false;
        await tapOn(tester, find.text('Try again'));
        expect(find.text('Late Service'), findsWidgets);
      }
      await _close(tester, box);
    });
  }

  testWidgets('Apple Music inside Go: connect, then its own playlists and controls', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final calls = <String>[];
    var song = <String, Object?>{'playing': true, 'title': 'Second Sitting', 'subtitle': 'The Night Kitchen', 'image': 'https://art.test/4.png', 'link': 'https://music.apple.com/x', 'time': 30.0, 'duration': 200.0};
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.vesopa.go/applemusic'), (c) async {
      calls.add(c.method);
      return switch (c.method) {
        'state' => song,
        'recent' => [{'type': 'albums', 'id': '901', 'name': 'Morning Mix', 'artist': 'Nan Bowen', 'image': 'https://art.test/5.png'}],
        'tracks' => [{'type': 'songs', 'id': '902', 'library_id': 'i.2', 'name': 'Third Helping', 'artist': 'Nan Bowen', 'image': 'https://art.test/6.png'}],
        _ => null,
      };
    });
    final key = GlobalKey();
    final fake = _FakeApi();
    final (_, box) = await open(tester, const Size(1194, 834), Brightness.dark, key, fake: fake);
    await tapOn(tester, find.byKey(const ValueKey('service-apple')));
    expect(find.text('Connect Apple Music'), findsOneWidget);
    expect(find.text('Playlists'), findsNothing);
    fake.apple = {'connected': true};
    playMoved('settings');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Second Sitting'), findsOneWidget);
    expect(find.byTooltip('Listen on Apple Music'), findsOneWidget);
    expect(find.text('Apple Friday night'), findsOneWidget);
    expect(find.byKey(const ValueKey('device-volume')), findsOneWidget);
    // Recently played and Favourites come from MusicKit on the iPad itself.
    for (final t in ['Recently played', 'Morning Mix', 'Favourites', 'Third Helping']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    await _shot(tester, key, dir, 'apple-ipad');
    await press(tester, 'play-speaker');
    expect(find.text('Spotify only'), findsWidgets);
    Navigator.of(tester.element(find.byType(PlayerSheet))).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tapOn(tester, find.byKey(const ValueKey('play-toggle')));
    expect(calls, contains('pause'));
    song = const {};
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Nothing playing'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('play.service'), 'apple');
    expect(tester.takeException(), isNull);
    AppleMusicOnDevice.pending.value = null;
    await _close(tester, box);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Apple Music on Android opens Apple\'s own player', (tester) async {
    SharedPreferences.setMockInitialValues({'play.section': 'apple'});
    final key = GlobalKey();
    final (_, box) = await open(tester, const Size(390, 844), Brightness.light, key);
    expect(find.text('Open Apple Music player'), findsOneWidget, reason: 'the part it was left on before the one page');
    final p = await SharedPreferences.getInstance();
    expect((p.getString('play.section'), p.getString('play.service')), (null, 'apple'));
    await _shot(tester, key, dir, 'apple-android');
    await _close(tester, box);
  });

  testWidgets('dragging: the volume answers at once and is sent once; the song stays where it was dropped', (tester) async {
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey());
    final volume = tester.getRect(find.byKey(const ValueKey('play-volume')));
    final drag = await tester.startGesture(volume.centerLeft + Offset(volume.width * 0.49, 0));
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(Offset(volume.width * 0.05, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    final now = box.read(playNowProvider).volume!;
    expect(now, inInclusiveRange(70, 82));
    expect(api.volumes, isEmpty, reason: 'still dragging');
    await drag.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.volumes, [now]);

    final seek = tester.getRect(find.byKey(const ValueKey('play-seek')));
    await tester.tapAt(seek.centerLeft + Offset(seek.width * 0.75, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.seeks.single, closeTo(191000 * 0.75, 4000));
    expect(box.read(playNowProvider).progressMs, api.seeks.single);
    await tester.pump(const Duration(seconds: 1));
    await _close(tester, box);
  });

  testWidgets('a cover plays with one tap; a heading opens the library with the queue', (tester) async {
    final key = GlobalKey();
    final (api, box) = await open(tester, const Size(390, 844), Brightness.dark, key);
    // A song plays on with the rest of its row.
    await tapOn(tester, find.text('Velvet Ferry'));
    await tester.pump(const Duration(seconds: 1));
    expect(api.puts.lastWhere((p) => p.$1 == 'play').$2, {'uris': [for (var i = 0; i < 6; i++) 'spotify:track:t$i'], 'offset': 1, 'device_id': 'd1'});
    api.plays.clear();
    await tester.dragUntilVisible(find.text('Sunday lunch'), find.byType(ListView).first, const Offset(0, -200));
    await tapOn(tester, find.text('Sunday lunch'));
    await tester.pump(const Duration(seconds: 1));
    expect(api.plays, ['spotify:playlist:p1']);
    await tapOn(tester, find.text('Playlists'));
    for (final t in ['Playlists', 'Liked Songs', 'Recently played', 'Albums', 'Queue']) {
      expect(find.widgetWithText(Tab, t), findsOneWidget);
    }
    await _shot(tester, key, dir, 'library');
    await tapOn(tester, find.widgetWithText(Tab, 'Queue'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Second Sitting'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  testWidgets('a screen changes with one tap on its keys; its picture has the rest; + has the code and Alexa', (tester) async {
    final key = GlobalKey();
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, key, tvs: const [counterTv], lit: const [counterTv]);
    await press(tester, 'play-screens');
    await tapOn(tester, find.descendant(of: find.byKey(const ValueKey('play-tv-tv1')), matching: find.text('Counter TV')));
    for (final r in ['customer', 'kitchen', 'nowplaying', 'stop', 'app']) {
      expect(find.byKey(ValueKey('show-$r')), findsOneWidget, reason: r);
    }
    await _shot(tester, key, dir, 'tv-menu');
    // The app for the TV: said to be extra, and the way to the Play Store.
    await tapOn(tester, find.byKey(const ValueKey('show-app')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Put Vesopa Go on Counter TV'), findsOneWidget);
    expect(find.textContaining('casting works without it'), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-app-store')), findsOneWidget);
    await _shot(tester, key, dir, 'tv-app');
    await tapOn(tester, find.text('Not now'));
    await tester.pump(const Duration(milliseconds: 500));
    // Its own keys: one tap.
    await tapOn(tester, find.byKey(const ValueKey('set-e2-nowplaying')));
    expect(api.posts.last.$1, '/till/play/alexa/devices/e2');
    expect(api.posts.last.$2, {'role': 'nowplaying'});
    await tester.pump(const Duration(seconds: 5)); // what it said has gone

    await tapOn(tester, find.byKey(const ValueKey('play-add')));
    await tapOn(tester, find.byKey(const ValueKey('screens-code')));
    await tapOn(tester, find.byKey(const ValueKey('show-kitchen')));
    expect(api.posts.last.$2, {'role': 'kitchen'});
    expect(find.text('4 8 1 9 2 0'), findsOneWidget);
    await tapOn(tester, find.text('Done'));
    await tapOn(tester, find.byKey(const ValueKey('screens-alexa')));
    expect(find.byType(AlexaSection), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  testWidgets('a TV this device opened shows the picture of its screen, found or not', (tester) async {
    addTearDown(() => VesopaCast.debugOn(null, null));
    VesopaCast.debugOn(counterTv, 'kitchen');
    final (_, box) = await open(tester, const Size(1194, 834), Brightness.dark, GlobalKey());
    await press(tester, 'play-screens');
    final tv = find.byKey(const ValueKey('play-tv-tv1'));
    for (final t in ['Counter TV', 'Kitchen Display', '#12']) {
      expect(find.descendant(of: tv, matching: find.text(t)), findsOneWidget, reason: t);
    }
    expect(find.descendant(of: tv, matching: find.byType(OnNow)), findsOneWidget);
    VesopaCast.debugOn(counterTv, 'nowplaying');
    await tester.pump();
    playMoved('screens');
    await tester.pump(const Duration(seconds: 1));
    expect(find.descendant(of: tv, matching: find.text('Late Service')), findsOneWidget);
    VesopaCast.debugOn(null, null);
    await tester.pump();
    expect(tv, findsNothing);
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  testWidgets('a TV stopped with its own remote is no longer on now', (tester) async {
    addTearDown(() => VesopaCast.debugOn(null, null));
    final (_, box) = await open(tester, const Size(1194, 834), Brightness.dark, GlobalKey(), tvs: const [counterTv], lit: const [counterTv]);
    await press(tester, 'play-screens');
    final on = find.descendant(of: find.byKey(const ValueKey('play-tv-tv1')), matching: find.byType(OnNow));
    expect(on, findsOneWidget);
    VesopaCast.debugOn(counterTv, 'customer');
    await tester.pump();
    expect(on, findsOneWidget);
    VesopaCast.debugOn(null, null);
    await tester.pump();
    expect(on, findsNothing);
    await _close(tester, box);
  });

  testWidgets('settings: the accounts, the library, the speaker and Alexa', (tester) async {
    final key = GlobalKey();
    final (_, box) = await open(tester, const Size(1194, 834), Brightness.dark, key);
    await tapOn(tester, find.byKey(const ValueKey('play-settings')));
    for (final k in ['spotify', 'spotify-off', 'phone', 'apple', 'library', 'speaker', 'screens', 'alexa']) {
      expect(find.byKey(ValueKey('play-set-$k')), findsOneWidget, reason: k);
    }
    expect(find.text('Meirion Davies is connected. Change account.'), findsOneWidget);
    await _shot(tester, key, dir, 'settings');
    await tapOn(tester, find.byKey(const ValueKey('play-set-phone')));
    expect(find.text('K7QM2X'), findsOneWidget);
    await _shot(tester, key, dir, 'connect-code');
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  testWidgets('a remote reaches the bar, and leaves the volume with up', (tester) async {
    final (api, box) = await open(tester, const Size(960, 540), Brightness.dark, GlobalKey());
    final slider = find.descendant(of: find.byKey(const ValueKey('play-volume')), matching: find.byType(Slider));
    Focus.of(tester.element(find.byKey(const ValueKey('play-toggle')))).unfocus();
    // Along the bar from the play button to the volume, turned up, and back to
    // the page above.
    final play = tester.element(find.descendant(of: find.byKey(const ValueKey('play-toggle')), matching: find.byIcon(Icons.pause_rounded)));
    Focus.of(play).requestFocus();
    await tester.pump();
    Rect at() => FocusManager.instance.primaryFocus!.rect;
    for (var i = 0; i < 4 && !at().overlaps(tester.getRect(slider)); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(at().overlaps(tester.getRect(slider)), isTrue, reason: 'on the volume');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.volumes.single, greaterThan(49));
    final before = at();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 300));
    expect(at() == before, isFalse, reason: 'up leaves the volume');
    expect(api.volumes, hasLength(1));
    await _close(tester, box);
  });

  testWidgets('a screen reader hears each picture and every button', (tester) async {
    final handle = tester.ensureSemantics();
    final (_, box) = await open(tester, const Size(390, 844), Brightness.light, GlobalKey());
    expect(find.bySemanticsLabel('Late Service, The Night Kitchen'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Volume')), findsWidgets);
    for (final part in ['Recently played', 'Screens']) {
      if (part == 'Screens') {
        await tester.dragUntilVisible(find.byKey(const ValueKey('set-e2-kitchen')), find.byType(ListView).first, const Offset(0, -200));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.bySemanticsLabel(RegExp('Orders waiting: 3')), findsWidgets);
        expect(find.bySemanticsLabel(RegExp('Total £15.10')), findsWidgets);
        expect(find.bySemanticsLabel('Kitchen Display'), findsWidgets, reason: 'the keys have words');
      }
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }
    handle.dispose();
    await _close(tester, box);
  });

  test('the accent reads on Day and Night, whichever is chosen', () {
    double ratio(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
    }

    for (final p in GoPalette.all) {
      expect(ratio(Color.lerp(p.deep, Colors.black, 0.26)!, Tp.paper), greaterThan(4.5), reason: p.name);
      if (p.id != 'pink') expect(ratio(p.colour, Tp.inkCard), greaterThan(4.5), reason: p.name);
    }
  });

  for (final (name, size, b) in [('ipad', const Size(1194, 834), Brightness.light), ('phone', const Size(390, 844), Brightness.dark)]) {
    testWidgets('Alexa: accounts, Echos, the look, movement ($name)', (tester) async {
      final key = GlobalKey();
      final (api, box) = await open(tester, size, b, key);
      await tapOn(tester, find.byKey(const ValueKey('play-settings')));
      await tapOn(tester, find.byKey(const ValueKey('play-set-alexa')));
      await tester.pump(const Duration(milliseconds: 500));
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
      // On a wide page the + beside Screens is the way in, as in the design.
      await tapOn(tester, name == 'ipad' ? find.byKey(const ValueKey('play-add')) : find.byType(CastSignalButton).first);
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
      expect(find.textContaining('say "Alexa, ask Customer Display for order sounds" to that Echo', skipOffstage: false), findsOneWidget);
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
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey());
    await press(tester, 'play-speaker');
    expect(find.text('Asleep, tap to wake'), findsOneWidget);
    await tapOn(tester, find.text('Terrace Echo'));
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

  testWidgets('a Customer Display that follows one till is pictured with that till\'s bill', (tester) async {
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey());
    await press(tester, 'play-screens');
    expect(find.text('£99.00'), findsNothing);
    api.moreEchos = const [
      {'id': 'e9', 'name': 'Far till', 'role': 'customer', 'till': 't2', 'shows': {'title': 'Your order', 'line1': 'Total £99.00', 'bill': {'lines': [{'name': 'Party platter', 'more': false, 'price': '£99.00'}], 'total': '£99.00', 'label': 'Total', 'paid': false}}},
    ];
    playMoved('bill');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Party platter'), findsOneWidget);
    expect(tester.takeException(), isNull);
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

  test('each screen has its own name to say to Alexa', () {
    expect([for (final r in ['customer', 'kitchen', 'nowplaying', 'sounds']) alexaSays(r)], ['open Customer Display', 'ask Customer Display to open Kitchen Display', 'ask Customer Display to open Display Music', 'ask Customer Display for order sounds']);
    expect(echoDoes(const {'role': 'sounds', 'screen': false}), 'Order sounds · say "Alexa, ask Customer Display for order sounds" to it to start');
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
    final t = Tp.theme(Brightness.light, font: 'Roboto');
    for (final allow in [true, false]) {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            key: ValueKey(allow),
            theme: t,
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

  // ---- What the owner found on 2026-12-23 ------------------------------------

  Future<List<MethodCall>> appleOn(WidgetTester tester, Map<String, Object?> Function() state, {Object? Function(MethodCall)? answer}) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.vesopa.go/applemusic'), (c) async {
      if (!const {'state', 'recent', 'tracks'}.contains(c.method)) calls.add(c);
      return c.method == 'state' ? state() : answer?.call(c);
    });
    addTearDown(() => AppleMusicOnDevice.pending.value = null);
    SharedPreferences.setMockInitialValues({'play.service': 'apple'});
    return calls;
  }

  testWidgets('Apple Music with nothing on: every control is there, and Play starts something', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final calls = await appleOn(tester, () => const {'playing': false, 'time': 0.0, 'shuffle': false, 'repeat': 'off'});
    final fake = _FakeApi()..apple = {'connected': true};
    final (_, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey(), fake: fake);
    for (final k in ['play-shuffle', 'play-back', 'play-toggle', 'play-next', 'play-repeat', 'play-seek', 'device-volume']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    // Back has nothing to go back to: it says so and does nothing.
    await tapOn(tester, find.byKey(const ValueKey('play-back')));
    expect(find.text('Play something first.'), findsOneWidget);
    expect(calls, isEmpty);
    await tapOn(tester, find.byKey(const ValueKey('play-shuffle')));
    expect(calls.last.arguments, {'on': true});
    await tapOn(tester, find.byKey(const ValueKey('play-repeat')));
    expect(calls.last.arguments, {'mode': 'context'});
    await tapOn(tester, find.byKey(const ValueKey('play-toggle')));
    expect(calls.last.method, 'play');
    expect((calls.last.arguments as Map)['type'], 'playlists');
    // This device's own volume.
    final line = tester.getRect(find.byKey(const ValueKey('device-volume')));
    await tester.tapAt(line.centerLeft + Offset(line.width * 0.8, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(AudioRoutes.debugVolumes.last, closeTo(0.8, 0.05));
    expect(tester.takeException(), isNull);
    await _close(tester, box);
    debugDefaultTargetPlatformOverride = null;
  });

  test('Apple Music is given both ids: the catalogue\'s and the library\'s own', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.vesopa.go/applemusic'), (c) async {
      calls.add(c);
      return c.method == 'tracks' ? [{'id': 'i.1', 'name': 'One', 'artist': 'A', 'image': ''}] : null;
    });
    addTearDown(() => AppleMusicOnDevice.pending.value = null);
    const favourites = {'type': 'playlists', 'id': 'p.AbC', 'library_id': 'p.AbC', 'name': 'Favorite Songs'};
    await AppleMusicOnDevice.playItem(favourites);
    expect(calls.last.arguments, {'type': 'playlists', 'id': 'p.AbC', 'libraryId': 'p.AbC'});
    expect(AppleMusicOnDevice.hasTracks(favourites), isTrue);
    expect((await AppleMusicOnDevice.tracks(favourites)).single['name'], 'One');
    await AppleMusicOnDevice.playItem(favourites, startAt: 7);
    expect((calls.last.arguments as Map)['startAt'], 7);
    const songs = [{'type': 'songs', 'id': '111', 'library_id': 'i.1'}, {'type': 'songs', 'id': 'i.2', 'library_id': 'i.2'}];
    await AppleMusicOnDevice.playItem(songs[1], startAt: 1, songs: songs);
    expect((calls.last.arguments as Map)['songs'], [{'id': '111', 'libraryId': 'i.1'}, {'id': 'i.2', 'libraryId': 'i.2'}]);
    // A search result is only in the catalogue.
    await AppleMusicOnDevice.playItem(const {'type': 'albums', 'id': '222', 'name': 'X'});
    expect(calls.last.arguments, {'type': 'albums', 'id': '222'});
    expect((await AppleMusicOnDevice.last())?['id'], '222');
  });

  testWidgets('Spotify: shuffle, repeat, and a volume that is always there', (tester) async {
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey());
    await tapOn(tester, find.byKey(const ValueKey('play-shuffle')));
    expect(api.puts.last.$1, 'shuffle');
    expect(api.puts.last.$2, {'state': true, 'device_id': 'd1'});
    for (final want in ['context', 'track', 'off']) {
      await tapOn(tester, find.byKey(const ValueKey('play-repeat')));
      expect(api.puts.last.$2['state'], want);
    }
    // The speaker keeps its volume to itself: the line stays, still, and says so.
    api.volumeShut = true;
    box.read(playNowProvider.notifier).setVolume(80);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('play-volume')), findsOneWidget);
    expect(tester.widget<Slider>(find.descendant(of: find.byKey(const ValueKey('play-volume')), matching: find.byType(Slider))).onChanged, isNull);
    expect(find.text('Only Basement Echo Pop itself can change its volume.'), findsOneWidget);
    await _close(tester, box);
  });

  testWidgets('nothing on: the volume is this device\'s, and Play starts what played last', (tester) async {
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey(), fake: _FakeApi()..playing = false);
    expect(find.byKey(const ValueKey('device-volume')), findsOneWidget);
    expect(find.byKey(const ValueKey('play-seek')), findsOneWidget);
    await tapOn(tester, find.byKey(const ValueKey('play-toggle')));
    await tester.pump(const Duration(seconds: 1));
    expect(api.plays, ['spotify:track:t0'], reason: 'the song that played last, as the bar shows');
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  testWidgets('"Playing on this device" only when it is', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SpotifyOnDevice.debugConnect = (_) async => null; // the Spotify app opened
    addTearDown(() => SpotifyOnDevice.debugConnect = null);
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey(), fake: _FakeApi()..playing = false);
    await press(tester, 'play-speaker');
    Future<void> here() async {
      await tapOn(tester, find.byKey(const ValueKey('speaker-here')));
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await here();
    expect(find.text('Playing on this device through Spotify.'), findsNothing);
    expect(find.text('Spotify is open but nothing is playing. Choose a playlist.'), findsOneWidget);
    api.playing = true;
    await tapOn(tester, find.byKey(const ValueKey('speaker-here')));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Playing on this device through Spotify.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await _close(tester, box);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final (name, set) in <(String, void Function(_FakeApi))>[
    ('today\'s back office', (a) => a.refuses = true),
    ('a newer one', (a) => a.spotify = {'connected': false, 'status': 'refused', 'refused': true, 'account': null}),
  ]) {
    testWidgets('a refused account: one clear message, and the speakers stay ($name)', (tester) async {
      final key = GlobalKey();
      final fake = _FakeApi();
      set(fake);
      final (_, box) = await open(tester, const Size(1194, 834), Brightness.light, key, fake: fake, tvs: const [counterTv]);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('spotify-refused')), findsOneWidget);
      expect(find.text('Use another account'), findsOneWidget);
      expect(find.textContaining('developer.spotify.com'), findsNothing);
      expect(find.text('Counter TV'), findsWidgets);
      expect(find.text('Kitchen Echo Show 15'), findsWidgets);
      await press(tester, 'play-speaker');
      expect(find.text('This tablet'), findsWidgets);
      Navigator.of(tester.element(find.byType(PlayerSheet))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await _shot(tester, key, dir, 'refused-${name.contains('newer') ? 'new' : 'old'}');
      await tapOn(tester, find.text('How to fix'));
      expect(find.text('Spotify only allows accounts Vesopa has added. Ask Vesopa to add this account\'s email, then try again.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester, box);
    });
  }

  testWidgets('Spotify paused Vesopa Play itself: the venue is not told to change account', (tester) async {
    final fake = _FakeApi()..spotify = {'connected': false, 'status': 'refused', 'refused': true, 'refused_why': 'vesopa', 'account': 'Meirion Davies'};
    final (_, box) = await open(tester, const Size(1080, 810), Brightness.light, GlobalKey(), fake: fake);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Spotify has paused Vesopa Play'), findsOneWidget);
    expect(find.text('Try again'), findsWidgets); // in the notice, and by the account's place
    expect(find.text('Use another account'), findsNothing);
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  for (final (name, answer, said) in <(String, Object, String)>[
    ('says yes', 'CODE-1', 'Meirion Davies is connected.'),
    ('says no', PlatformException(code: 'CANCELED'), 'Spotify sign-in was cancelled.'),
  ]) {
    testWidgets('Connect with Spotify asks the Spotify app on the iPad, which $name', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const channel = MethodChannel('com.vesopa.go/spotify');
      final asked = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        asked.add(c);
        if (answer is PlatformException) throw answer;
        return answer;
      });
      final (api, box) = await open(tester, const Size(1080, 810), Brightness.light, GlobalKey(), fake: _FakeApi()..spotify = {'connected': false});
      await tapOn(tester, find.byType(SpotifyConnectButton).first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.posts.firstWhere((p) => p.$1.endsWith('spotify/connect')).$2, {'via': 'app', 'app': true});
      expect(asked.single.arguments, {'clientId': 'CID', 'redirect': 'vesopago://spotify-auth', 'scopes': ['a', 'b'], 'state': 'STATE-APP'});
      expect([for (final p in api.posts) if (p.$1.endsWith('spotify/finish')) p.$2], answer == 'CODE-1' ? [{'code': 'CODE-1', 'state': 'STATE-APP'}] : isEmpty);
      expect(find.text(said), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await _close(tester, box);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final (name, installed, pick) in <(String, bool, String?)>[
    ('the one in the Spotify app', true, 'spotify-which-app'),
    ('a different one', true, 'spotify-which-other'),
    ('no Spotify app here', false, null),
  ]) {
    testWidgets('Use another account: $name', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const app = MethodChannel('com.vesopa.go/spotify');
      const web = MethodChannel('flutter_web_auth_2');
      final asked = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(app, (c) async {
        asked.add(c.method);
        return c.method == 'installed' ? installed : 'CODE-1';
      });
      messenger.setMockMethodCallHandler(web, (c) async {
        asked.add('web');
        return 'vesopago://spotify-auth?code=CODE-2&state=STATE-WEB';
      });
      final (api, box) = await open(tester, const Size(1080, 810), Brightness.light, GlobalKey(), fake: _FakeApi()..spotify = {'connected': false, 'status': 'refused', 'refused': true, 'account': null});
      await tester.pump(const Duration(seconds: 1));
      await tapOn(tester, find.text('Use another account'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Which Spotify account?'), pick == null ? findsNothing : findsOneWidget);
      if (pick != null) await tapOn(tester, find.byKey(ValueKey(pick)));
      await tester.pump(const Duration(milliseconds: 400));
      final viaApp = pick == 'spotify-which-app';
      expect(asked, viaApp ? ['installed', 'authorize'] : ['installed', 'web']);
      expect(api.posts.firstWhere((p) => p.$1.endsWith('spotify/connect')).$2, {'via': 'app', if (viaApp) 'app': true});
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
      await _close(tester, box);
      messenger.setMockMethodCallHandler(app, null);
      messenger.setMockMethodCallHandler(web, null);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a TV that refuses to be cast to is offered the app, in the Play Store', (tester) async {
    final (_, box) = await open(tester, const Size(1080, 810), Brightness.light, GlobalKey());
    final opened = <Uri>[];
    unawaited(offerTvApp(tester.element(find.byType(Scaffold).first), counterTv, open: (u) async { opened.add(u); return true; }));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Put Vesopa Go on Counter TV'), findsOneWidget);
    await tapOn(tester, find.byKey(const ValueKey('tv-app-store')));
    expect('${opened.single}', 'https://play.google.com/store/apps/details?id=com.vesopa.go');
    expect(tester.takeException(), isNull);
    await _close(tester, box);
  });

  testWidgets('Google Cast\'s join link opens Vesopa Play, once, and only for somebody signed on', (tester) async {
    tester.view.physicalSize = const Size(1194, 834);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    debugNetworkImageHttpClientProvider = _Covers.new;
    const links = EventChannel('com.llfbandit.app_links/events');
    final messenger = tester.binding.defaultBinaryMessenger;
    late MockStreamHandlerEventSink google;
    messenger.setMockStreamHandler(links, MockStreamHandler.inline(onListen: (_, sink) { google = sink; }));
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(_FakeApi())]);
    await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp(theme: Tp.theme(Brightness.light), navigatorKey: goNavigator, home: const GoLinks(child: Scaffold()))));
    await tester.pump();
    Future<void> tap([String link = 'vesopago://cast/join']) async {
      google.success(link);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tap();
    expect(find.byType(PlayPage), findsNothing, reason: 'nobody is signed on');
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}}, venue: _venue, clerk: _clerk);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.byType(PlayPage), findsOneWidget);
    await tap();
    expect(find.byType(PlayPage, skipOffstage: false), findsOneWidget, reason: 'already open');
    // The live notification of a TV, touched (packages/go_notice).
    goNavigator.currentState!.pop();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.byType(PlayPage), findsNothing);
    await tap('vesopago://play');
    expect(find.byType(PlayPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    messenger.setMockStreamHandler(links, null);
    await _close(tester, box);
  });

  testWidgets('Disconnect asks once, and takes the account off the venue', (tester) async {
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey());
    await tapOn(tester, find.byKey(const ValueKey('play-settings')));
    await tapOn(tester, find.byKey(const ValueKey('play-set-spotify-off')));
    expect(api.posts.where((p) => p.$1.endsWith('disconnect')), isEmpty);
    await tapOn(tester, find.byKey(const ValueKey('play-disconnect-yes')));
    expect(api.posts.last.$1, '/till/play/spotify/disconnect');
    await _close(tester, box);
  });

  test('each trouble is told from the others, with or without a code', () {
    TapApiError e(String m, [String? code]) => TapApiError(403, m, {'code': ?code});
    expect(troubleOf(e('x', 'spotify_refused')), PlayTrouble.refused);
    expect(troubleOf(e('Spotify refused this account: ...')), PlayTrouble.refused);
    expect(troubleOf(e('No speaker is awake. Choose a speaker: ...')), PlayTrouble.noSpeaker);
    expect(troubleOf(e('x', 'spotify_premium')), PlayTrouble.premium);
    expect(troubleOf(e('Something else')), PlayTrouble.other);
    expect(playWords(e('Something else')), 'Something else');
  });

  test('one thing in the room is one row', () {
    const spotify = [{'id': 'a', 'name': 'Bar Speaker', 'type': 'CastAudio'}, {'id': 'b', 'name': 'Basement Echo Show 5', 'type': 'Speaker'}];
    const casts = [CastTv(id: 'c1', name: 'bar speaker', host: 'h', port: 1, video: false), counterTv];
    expect([for (final t in apartFrom(spotify, casts, const []).$1) t.name], ['Counter TV']);
    // The only Echo, never named, is the only Echo Spotify lists.
    expect(apartFrom(spotify, const [], const [{'id': 'e', 'name': 'Echo Show', 'named': false}]).$2, isEmpty);
    expect(apartFrom(spotify, const [], const [{'id': 'e', 'name': 'Till Echo', 'named': true}]).$2, hasLength(1));
    // Speakers are told from TVs by what they say they can do.
    CastTv found(String md, [String? ca]) => VesopaCast.tvFrom('x', {'fn': 'x', 'md': md, 'ca': ?ca}, ['10.0.0.9'], 8009)!;
    expect((found('Google Nest Mini', '199172').video, found('Chromecast', '465413').video, found('Google Cast Group', '199204').group), (false, true, true));
    expect((found('Google Home Mini').video, found('Google TV Streamer').video), (false, true));
  });

  testWidgets('an Echo is one row, whichever of its names is open; a new name brings its code', (tester) async {
    final fake = _FakeApi()
      ..alexaMore = {
        'echos': [
          {
            'key': 'k1', 'name': 'Echo Show 5', 'named': false, 'kind': 'show', 'screen': true, 'till': '',
            'now': {'id': 11, 'role': 'customer', 'skill': 'customer', 'last_seen': '2026-12-20T10:00:00.000Z', 'ringing': false},
            'names': [{'id': 11, 'skill': 'customer', 'name': 'Customer Display', 'role': 'customer'}, {'id': 12, 'skill': 'kitchen', 'name': 'Kitchen Display', 'role': 'kitchen'}],
          },
        ],
        'older_echos': [{'id': 9, 'name': 'Echo Show 2', 'kind': 'show', 'last_seen': '2026-12-01T10:00:00.000Z'}],
      };
    final (api, box) = await open(tester, const Size(1194, 834), Brightness.light, GlobalKey(), fake: fake);
    await press(tester, 'play-screens');
    expect(find.byKey(const ValueKey('play-echo-k1')), findsOneWidget);
    expect(find.text('Kitchen Echo Show 15'), findsNothing, reason: 'the old list has it too');
    expect(find.text('Echo Show 2'), findsNothing);
    expect(find.text('Echo Show 5'), findsWidgets);
    final context = tester.element(find.byType(PlayPage));
    unawaited(showAlexa(context));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Older Echos', skipOffstage: false), findsOneWidget);
    Navigator.of(context).pop();
    await tester.pump(const Duration(seconds: 1));
    final echos = playEchos({'echos': fake.alexaMore['echos']});
    expect((echos.single['id'], echoKey(echos.single), echos.single['name'], echos.single['role']), (11, 'k1', 'Echo Show 5', 'customer'));
    api.posts.clear();
    await _close(tester, box);
  });

  test('the front of Spotify: what a part that failed leaves', () {
    final h = SpotifyHome.from({'recent': [{'uri': 'spotify:track:1', 'name': 'One'}], 'playlists': [], 'liked_total': 41, 'failed': ['liked']});
    expect((h.recent.single['name'], h.liked.length, h.likedTotal, h.failed.single), ('One', 0, 41, 'liked'));
  });

  for (final (name, size, b) in [('ipad', const Size(1194, 834), Brightness.light), ('phone', const Size(390, 844), Brightness.light), ('tv', const Size(960, 540), Brightness.dark)]) {
    testWidgets('the full player: a large cover, every control, and what comes next ($name)', (tester) async {
      final key = GlobalKey();
      final (api, box) = await open(tester, size, b, key);
      await tapOn(tester, find.byKey(const ValueKey('play-song')));
      await tester.pump(const Duration(milliseconds: 500));
      final sheet = find.byType(PlayerSheet);
      expect(sheet, findsOneWidget);
      for (final k in ['play-shuffle', 'play-back', 'play-toggle', 'play-next', 'play-repeat', 'play-seek', 'play-volume']) {
        expect(find.descendant(of: sheet, matching: find.byKey(ValueKey(k), skipOffstage: false)), findsOneWidget, reason: k);
      }
      expect(find.descendant(of: sheet, matching: find.text('Open in Spotify', skipOffstage: false)), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Second Sitting', skipOffstage: false)), findsOneWidget);
      await _shot(tester, key, dir, 'player-$name');
      expect(tester.takeException(), isNull);
      await tapOn(tester, find.descendant(of: sheet, matching: find.byTooltip('Close')));
      expect(sheet, findsNothing);
      await _close(tester, box);
    });
  }

  testWidgets('the page opens at once the second time, from memory', (tester) async {
    final (api, box) = await open(tester, const Size(390, 844), Brightness.light, GlobalKey());
    final nav = Navigator.of(tester.element(find.byType(PlayPage)));
    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    api.down = true; // and even when the back office does not answer just now
    unawaited(nav.pushNamed('/play'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Velvet Ferry'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Velvet Ferry'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    final kept = (await SharedPreferences.getInstance()).getKeys();
    expect(kept.where((k) => k.contains('spotify')), isEmpty, reason: 'nothing of Spotify\'s is saved');
    await _close(tester, box);
  });

  testWidgets('with less movement asked for, the bars stand still', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(const MaterialApp(home: Center(child: PlayingBars(size: 30, colour: Color(0xFF000000)))));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isFalse);
  });

  for (final (name, size) in const [('split-half', Size(507, 834)), ('split-two-thirds', Size(780, 834)), ('split-third', Size(320, 834)), ('ipad-13', Size(1366, 1024))]) {
    testWidgets('split view and the large iPad: $name', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final key = GlobalKey();
      final (_, box) = await open(tester, size, Brightness.light, key, tvs: const [counterTv], lit: const [counterTv]);
      expect(tester.takeException(), isNull);
      await _shot(tester, key, dir, name);
      await toTheEnd(tester);
      expect(tester.takeException(), isNull);
      await _shot(tester, key, dir, '$name-end');
      await _close(tester, box);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  // The owner's own iPad is 1080 by 810; the smallest is 1024 by 768. All that
  // the design shows is in sight there, over the bar, without scrolling.
  for (final (name, size, b, apple) in const [
    ('ipad-10-spotify-light', Size(1080, 810), Brightness.light, false),
    ('ipad-10-spotify-dark', Size(1080, 810), Brightness.dark, false),
    ('ipad-10-apple-light', Size(1080, 810), Brightness.light, true),
    ('ipad-10-apple-dark', Size(1080, 810), Brightness.dark, true),
    ('ipad-1024x768', Size(1024, 768), Brightness.light, false),
    ('ipad-11', Size(1194, 834), Brightness.light, false),
  ]) {
    testWidgets('all in sight without scrolling: $name', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      // The status bar, and on the 11-inch the home bar too.
      tester.view.padding = FakeViewPadding(top: 24, bottom: size.width == 1194 ? 20 : 0);
      if (apple) {
        await appleOn(tester, () => const {'playing': true, 'title': 'Second Sitting', 'subtitle': 'The Night Kitchen', 'image': 'https://art.test/4.png', 'link': 'https://music.apple.com/x', 'time': 30.0, 'duration': 200.0}, answer: (c) {
          Map<String, Object?> row(int i, String n, String type) => {'type': type, 'id': '90$i', 'library_id': 'i.$i', 'name': n, 'artist': 'Nan Bowen', 'image': 'https://art.test/${i % 6 + 1}.png'};
          return switch (c.method) {
            'recent' => [for (final (i, n) in ['Slow Tides', 'Brass Band', 'Shelf Radio', 'Morning Mix'].indexed) row(i + 3, n, 'albums')],
            'tracks' => [for (final (i, n) in ['Velvet Ferry', 'Pickled Moon', 'Night Tram', 'Late Service'].indexed) row(i, n, 'songs')],
            _ => null,
          };
        });
      }
      final fake = _FakeApi()
        ..apple = {'connected': true}
        ..alexaMore = {
          'devices': [{'id': 'e1', 'name': 'Echo Show 5', 'role': 'kitchen', 'last_seen': DateTime.now().toUtc().toIso8601String()}],
        };
      final key = GlobalKey();
      final (_, box) = await open(tester, size, b, key, fake: fake, font: 'Rubik', tvs: const [counterTv], lit: const [counterTv]);
      expect(tester.takeException(), isNull);
      final bar = tester.getRect(find.byKey(const ValueKey('play-bar'))).top;
      final foot = tester.getRect(find.byKey(const ValueKey('play-screens'))).top;
      for (final (f, most) in [(find.byType(CoverTile), foot), (find.byKey(const ValueKey('play-screens')), bar)]) {
        expect(f, findsWidgets);
        for (final e in f.evaluate()) {
          final r = tester.getRect(find.byElementPredicate((x) => x == e));
          expect(r.bottom, lessThanOrEqualTo(most), reason: '$f');
          expect(r.right, lessThanOrEqualTo(size.width), reason: '$f');
        }
      }
      expect(tester.getSize(find.byType(CoverTile).first).width, greaterThanOrEqualTo(130));
      expect(size.height - bar, lessThanOrEqualTo(117 + (size.width == 1194 ? 20 : 0)));
      // What each screen shows is there in full words.
      final words = tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(const ValueKey('play-screens')), matching: find.text('Kitchen Display')));
      expect(words.didExceedMaxLines, isFalse);
      await _shot(tester, key, dir, name);
      // One speaker is lit: the chosen service's. The other says what it plays.
      await press(tester, 'play-speaker');
      expect(find.descendant(of: find.byType(PlayerSheet), matching: find.byType(PlayingBars)), findsOneWidget);
      if (apple) expect(find.text('Playing Spotify'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shot(tester, key, dir, '$name-player');
      await _close(tester, box);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('Apple Music left playing here is said beside Spotify, until it stops', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var playing = true;
    await appleOn(tester, () => {'playing': playing, 'title': 'Second Sitting', 'time': 30.0, 'duration': 200.0});
    SharedPreferences.setMockInitialValues({});
    AppleMusicOnDevice.now.value = const AppleMusicState(playing: true, title: 'Second Sitting');
    final (_, box) = await open(tester, const Size(1366, 1024), Brightness.light, GlobalKey());
    await press(tester, 'play-speaker');
    expect(find.text('Playing Apple Music'), findsOneWidget);
    playing = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Playing Apple Music'), findsNothing);
    await _close(tester, box);
    debugDefaultTargetPlatformOverride = null;
  });
}
