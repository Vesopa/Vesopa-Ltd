// The small players show Spotify's covers as its design guidelines ask (owner,
// 2026-12-25): whole, 4 px corners, nothing on them, Spotify's icon beside.
//
//   PLAY_SHOTS=<folder> flutter test test/play_bubble_test.dart   also saves pictures

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/play/play_state.dart';
import 'package:vesopa_go/ui/pages/play_bubble.dart';
import 'package:vesopa_go/ui/theme.dart';

class _Now extends PlayNowNotifier {
  _Now(this.now);
  final PlayNow now;
  @override
  PlayNow build() => now;
}

PlayNow _playing({String? image = 'https://i.scdn.co/image/1'}) => PlayNow(
      connected: true,
      playing: true,
      item: {'id': 't1', 'name': 'A long song name that does not fit on a small phone', 'artists': ['The Night Kitchen'], 'image': image, 'duration_ms': 200000},
      device: const {'name': 'Bar speaker'},
    );

/// Every picture asked for is this one, so a cut corner would show.
class _Pictures extends HttpOverrides {
  _Pictures(this.png);
  final Uint8List png;
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(png);
}

class _Client implements HttpClient {
  _Client(this.png);
  final Uint8List png;
  @override
  bool autoUncompress = true;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(png);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.png);
  final Uint8List png;
  @override
  final HttpHeaders headers = _Headers();
  @override
  Future<HttpClientResponse> close() async => _Response(png);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Headers implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.png);
  final Uint8List png;
  @override
  int get statusCode => 200;
  @override
  int get contentLength => png.length;
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.value(png).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

Future<Uint8List> _cover() async {
  final r = ui.PictureRecorder();
  final c = Canvas(r);
  c.drawRect(const Rect.fromLTWH(0, 0, 300, 300), Paint()..color = const Color(0xFF1E3A5F));
  for (final o in const [Offset(0, 0), Offset(240, 0), Offset(0, 240), Offset(240, 240)]) {
    c.drawRect(o & const Size(60, 60), Paint()..color = const Color(0xFFF2B705));
  }
  c.drawCircle(const Offset(150, 150), 80, Paint()..color = const Color(0xFFD94F30));
  return (await (await r.endRecording().toImage(300, 300)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  final shots = Platform.environment['PLAY_SHOTS'];
  late Uint8List cover;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    cover = await _cover();
    final font = FontLoader('Roboto');
    final root = Platform.environment['FLUTTER_ROOT'];
    final icons = FontLoader('MaterialIcons');
    for (final (loader, f) in [(font, 'Roboto-Regular.ttf'), (font, 'Roboto-Bold.ttf'), (icons, 'MaterialIcons-Regular.otf')]) {
      final file = File('$root/bin/cache/artifacts/material_fonts/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await font.load();
    await icons.load();
  });

  Future<void> show(WidgetTester t, Size size, {required bool open, bool bar = false, Brightness look = Brightness.light, String? image = 'https://i.scdn.co/image/1', String? shot}) async {
    SharedPreferences.setMockInitialValues({'play.bubble.open': open});
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    final nav = GlobalKey<NavigatorState>();
    await HttpOverrides.runZoned(() async {
      await t.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [playNowProvider.overrideWith(() => _Now(_playing(image: image)))],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            navigatorKey: nav,
            theme: Tp.theme(look, font: 'Roboto'),
            home: Scaffold(
              body: bar
                  ? Align(alignment: Alignment.topRight, child: PlayTopBarButton(onOpenPage: () {}))
                  : PlayOverlay(navigator: nav, child: const SizedBox.expand()),
            ),
          ),
        ),
      ));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e);
        }
      });
      await t.pump();
    }, createHttpClient: _Pictures(cover).createHttpClient);
    expect(t.takeException(), isNull);
    if (shots != null && shot != null) {
      await t.runAsync(() async {
        final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = (await (await box.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png))!;
        File('$shots/go-$shot.png').writeAsBytesSync(png.buffer.asUint8List());
      });
    }
  }

  Finder icon() => find.byWidgetPredicate((w) => w is SvgPicture && w.bytesLoader.toString().contains('spotify-icon'));

  /// The cover is whole and square, its corners 4 px, and nothing cuts it to a circle.
  void whole(WidgetTester t, double size) {
    final image = find.byType(Image);
    expect(image, findsOneWidget);
    expect(t.getSize(image), Size.square(size));
    expect(t.widget<Image>(image).fit, BoxFit.contain);
    expect(find.ancestor(of: image, matching: find.byType(ClipOval)), findsNothing);
    final cut = t.widget<ClipRRect>(find.ancestor(of: image, matching: find.byType(ClipRRect)).first);
    expect(cut.borderRadius, BorderRadius.circular(4));
    // Spotify's icon: beside it, at least 21 px, with half its height clear.
    expect(icon(), findsOneWidget);
    expect(t.getSize(icon()).height, greaterThanOrEqualTo(21));
    expect(t.getRect(icon()).left - t.getRect(image).right, greaterThanOrEqualTo(t.getSize(icon()).height / 2));
  }

  for (final (name, size) in [('phone', const Size(360, 700)), ('ipad', const Size(1024, 768))]) {
    testWidgets('the wide bar on a $name shows the cover whole, with Spotify beside it', (t) async {
      await show(t, size, open: true, shot: '$name-bar');
      whole(t, 46);
      await show(t, size, open: true, look: Brightness.dark, shot: '$name-bar-dark');
      whole(t, 46);
    });
    testWidgets('and so does the small box', (t) async {
      await show(t, size, open: false, shot: '$name-small');
      whole(t, 46);
    });
  }

  testWidgets('the top bar: the cover and the icon on an iPad, a note only on a phone', (t) async {
    await show(t, const Size(1024, 768), open: true, bar: true, shot: 'ipad-top');
    whole(t, 30);
    expect(t.getSize(find.byType(PlayTopBarButton)).width, lessThan(100));
    await show(t, const Size(360, 700), open: true, bar: true, shot: 'phone-top');
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.queue_music_rounded), findsOneWidget);
  });

  testWidgets('a song with no cover has a note in its place', (t) async {
    await show(t, const Size(360, 700), open: false, image: null);
    expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
    expect(icon(), findsOneWidget);
  });
}
