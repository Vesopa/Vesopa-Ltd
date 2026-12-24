// The card page (owner, 2026-12-23): "in non NFC devices it shows only the QR
// directly first". Each row of the design's "What opens first", a reader that
// types, the camera refused, then the answer: a member found, one whose
// membership ended, a card nobody has, a gift card's balance; and that all of
// it fits every size Go runs on.
//
// Also renders the pages to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/card_reading_test.dart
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
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/nfc/card_read_sheet.dart';
import 'package:vesopa_go/nfc/code_camera.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';
import 'package:vesopa_go/ui/device_prefs.dart';
import 'package:vesopa_go/ui/pages/card_found.dart';
import 'package:vesopa_go/ui/pages/card_names.dart';
import 'package:vesopa_go/ui/pages/member_sheet.dart';
import 'package:vesopa_go/ui/pages/scan_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/tv.dart';

/// A camera made of nothing: what it "sees" and what goes wrong with it.
class _Eye implements CodeCamera {
  _Eye(this._opensAs, {bool? lamp}) : light = ValueNotifier(lamp) {
    all.add(this);
  }
  static final all = <_Eye>[];
  static _Eye get last => all.last;

  CameraIs _opensAs;
  ValueChanged<String>? _onCode;
  int starts = 0;
  bool gone = false;
  @override
  final ValueNotifier<CameraIs> state = ValueNotifier(CameraIs.starting);
  @override
  final ValueNotifier<bool?> light;

  void sees(String code) => _onCode!(code);
  void willBe(CameraIs next) => _opensAs = next;

  @override
  Widget picture(ValueChanged<String> onCode) {
    _onCode = onCode;
    // A customer's code held up, as in the design.
    return Center(
      child: Transform.rotate(
        angle: -0.07,
        child: LayoutBuilder(builder: (_, box) {
          final s = (box.biggest.shortestSide * 0.36).clamp(40.0, 240.0);
          return Container(width: s, height: s, padding: EdgeInsets.all(s * 0.08), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)), child: QrImageView(data: '999800042', padding: EdgeInsets.zero));
        }),
      ),
    );
  }

  @override
  Future<void> start() async {
    starts++;
    state.value = _opensAs;
  }

  @override
  Future<void> stop() async => state.value = CameraIs.starting;
  @override
  Future<void> toggleLight() async => light.value = !(light.value ?? false);
  @override
  void dispose() => gone = true;
}

const _reader = PairedReader(id: 'r1', name: 'Bar reader', key: 'k');
const _rhys = {
  'id': '7d2f3a10-0000-4000-8000-000000000042', 'name': 'Rhys Morgan', 'card_number': '999800042', 'member_number': '00042', 'points_balance': 1240,
  'discount_type': 'percent', 'discount_value': 10, 'membership_expiry': '2099-03-31', 'scheme_name': 'Gold',
  'settings': {'earn_points': 1, 'points_per_pound': 1, 'point_value_minor': 1},
};

class _FakeApi extends TapApi {
  bool offline = false;
  Map<String, dynamic>? readerSays; // what the Vesopa Reader's job answers
  final asked = <String>[];
  final linked = <String>[];
  final jobs = <String>[];

  @override
  Future<Member> member(String number) async {
    asked.add('member $number');
    if (offline) throw const TapApiError(0, 'No connection to Vesopa. Check the wifi or mobile data.');
    return switch (number) {
      '999800042' || '7d2f3a10-0000-4000-8000-000000000042' => Member.fromJson(_rhys),
      '999800007' => Member.fromJson({..._rhys, 'name': 'Carys Llewellyn', 'membership_expiry': '2026-03-03', 'card_number': number}),
      _ => throw const TapApiError(404, 'No member holds that card'),
    };
  }

  @override
  Future<Map<String, dynamic>> giftCard(String code) async {
    asked.add('gift $code');
    return switch (code) {
      'GIFT-7K2M-94QX' => {'code': code, 'balance_minor': 4000, 'available_minor': 2500, 'expires_on': '2099-03-31', 'expired': false, 'redeemable': true, 'recipient_name': 'Sioned'},
      'GIFT-OLD' => {'code': code, 'balance_minor': 1000, 'available_minor': 1000, 'expires_on': '2025-01-31', 'expired': true, 'redeemable': false, 'reason': 'This card ran out on 31 January 2025.'},
      _ => throw const TapApiError(404, 'No such gift card'),
    };
  }

  @override
  Future<List<dynamic>> customers(String q, {String show = ''}) async => q.toLowerCase().contains('rhys') ? [_rhys] : const [];
  @override
  Future<Map<String, dynamic>> smartTapConfig() async => const {};
  @override
  Future<Map<String, dynamic>> readerJob(String readerId, {required String id, required String kind, int amountMinor = 0, String? purpose, String? prompt}) async {
    jobs.add('$kind ${purpose ?? ''}'.trim());
    return const {};
  }

  @override
  Future<Map<String, dynamic>> readerJobStatus(String readerId, String id) async {
    if (_cancelled.contains(id)) return const {'job': {'state': 'done', 'result': {'status': 'cancelled'}}};
    final said = readerSays;
    if (said == null) return const {'job': {'state': 'waiting'}};
    readerSays = null;
    return {'job': {'state': 'done', 'result': said}};
  }

  @override
  Future<Map<String, dynamic>> cancelReaderJob(String readerId, String id) async {
    _cancelled.add(id);
    return const {};
  }

  final _cancelled = <String>{};
  @override
  Future<Map<String, dynamic>> linkReaderCard(String readerId, String jobId, {required String holderId, String holderKind = 'member', bool move = false}) async {
    if (!move) throw const TapApiError(409, 'Somebody has it');
    linked.add(holderId);
    return const {};
  }
}

const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
const _join = 'https://loyalty.venue.test/thevesopakitchen/';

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

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  final rubik = FontLoader('Rubik');
  for (final f in ['400', '700']) {
    rubik.addFont(Future.value(ByteData.view(File('../vesopa_server/public/assets/fonts/rubik/rubik-$f.ttf').readAsBytesSync().buffer)));
  }
  await rubik.load();
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String? dir, String name) async {
  if (dir == null) return;
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await tester.pump();
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

const _ipad = Size(1180, 820), _phone = Size(393, 852);

void main() {
  final dir = Platform.environment['SHOTS'];
  // A press that lands on something else is a failure, not a line in the log.
  WidgetController.hitTestWarningShouldBeFatal = true;
  setUpAll(_fonts);

  late _FakeApi api;
  late ProviderContainer box;
  late GlobalKey key;
  Completer<String?>? tap; // what this device's own NFC reads next
  var cancels = 0;
  var settings = 0;
  Object? got;

  void device({bool nfc = true, bool camera = true, NfcState state = NfcState.on, CameraIs eye = CameraIs.live, bool? lamp = false}) {
    GoDevice.debugHardware(nfc: nfc, camera: camera);
    CardNfc.state = () async => state;
    CodeCamera.debugOpen = () => _Eye(eye, lamp: lamp);
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = null;
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    _Eye.all.clear();
    tap = null;
    cancels = 0;
    settings = 0;
    got = 'nothing';
    CardNfc.read = () => (tap = Completer<String?>()).future;
    CardNfc.cancel = () async {
      cancels++;
      if (tap?.isCompleted == false) tap!.complete(null);
    };
    CodeCamera.openSettings = () async => settings++;
    VesopaReaders.paired.value = const [];
    device();
  });
  tearDown(() {
    CardNfc.debugReset();
    CodeCamera.debugOpen = null;
    GoDevice.debugHardware();
    VesopaReaders.paired.value = const [];
  });

  /// A plain page with one button that opens [page], as Go's own pages do.
  Future<void> open(WidgetTester tester, Future<Object?> Function(BuildContext) page,
      {Size size = _phone, Brightness b = Brightness.light, double text = 1, String font = 'Rubik', String join = _join, TargetPlatform on = TargetPlatform.android}) async {
    debugDefaultTargetPlatformOverride = on;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    api = _FakeApi();
    key = GlobalKey();
    box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad({'staff': const [], 'products': const [], 'config': {'join_url': join}}, venue: _venue, clerk: _clerk);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tp.theme(b, font: font),
          home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () async => got = await page(c), child: const Text('open')))),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// The page closed and every wait it left behind run out.
  Future<void> done(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> press(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await settle(tester);
  }

  /// Every word on the page, to be sure of what is not said.
  String words(WidgetTester tester) => [
        for (final t in tester.widgetList<Text>(find.byType(Text, skipOffstage: true))) t.data ?? '',
        for (final t in tester.widgetList<Tooltip>(find.byType(Tooltip))) t.message ?? '',
      ].join(' | ');

  // What the customers page passes today.
  Future<String?> plain(BuildContext c) => readCard(c, title: 'Scan or tap their card', hint: 'Hold their card against the back of the phone', cameraHint: 'The code on their card, or the one their app shows');
  Future<String?> staff(BuildContext c) => readCard(c, title: 'Tap your staff card', camera: false);
  final camera = find.byKey(const ValueKey('card-camera'));

  Future<void> type(WidgetTester tester, String code) async {
    for (final d in code.split('')) {
      await tester.sendKeyEvent(LogicalKeyboardKey(0x30 + int.parse(d)), character: d);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
  }

  // ---- What opens first --------------------------------------------------------------

  testWidgets('an iPad: the camera is on at once, and tapping is never mentioned', (tester) async {
    device(nfc: false);
    await open(tester, plain, size: _ipad, on: TargetPlatform.iOS);
    expect(camera, findsOneWidget);
    expect(_Eye.last.starts, 1, reason: 'nobody had to press anything');
    for (final w in ['Whose card is it?', 'Show the code to the camera', 'Type the number', 'New here?']) {
      expect(find.text(w), findsOneWidget, reason: w);
    }
    expect(words(tester).toLowerCase(), isNot(anyOf(contains('tap'), contains('nfc'), contains('hold'))));
    expect(tap, isNull, reason: 'and it does not listen for one');
    // The light, and the code.
    await tester.tap(find.byTooltip('Light on'));
    await tester.pump();
    expect(_Eye.last.light.value, isTrue);
    expect(find.byTooltip('Light off'), findsOneWidget);
    _Eye.last.sees('999800042');
    await settle(tester);
    expect(got, '999800042');
    expect(_Eye.last.gone, isTrue, reason: 'the camera is let go with the page');
    await done(tester);
  });

  testWidgets('an Android tablet with no NFC opens the same way, and the close button answers nothing', (tester) async {
    device(nfc: true, state: NfcState.none);
    await open(tester, plain, size: const Size(820, 1180));
    expect(camera, findsOneWidget);
    expect(find.text('Hold their card against the back of the phone'), findsNothing);
    expect(words(tester).toLowerCase(), isNot(contains('nfc')));
    await press(tester, find.byTooltip('Close'));
    expect(got, isNull);
    expect(_Eye.last.gone, isTrue);
    await done(tester);
  });

  testWidgets('an Android phone with NFC on: a tap and the camera together, both live', (tester) async {
    await open(tester, plain);
    expect(camera, findsOneWidget);
    expect(find.text('Hold their card against the back of the phone'), findsOneWidget);
    expect(find.text('or show its code here'), findsOneWidget);
    expect(tap, isNotNull);
    // Two minutes with no card: it goes on listening.
    tap!.complete(null);
    await tester.pump(const Duration(seconds: 3));
    tap!.complete('04A1B2C3');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Card read'), findsOneWidget);
    await settle(tester);
    expect(got, '04A1B2C3');
    await done(tester);
    // And the camera, just as well.
    await open(tester, plain);
    _Eye.last.sees('999800042');
    await settle(tester);
    expect(got, '999800042');
    expect(cancels, greaterThan(0), reason: 'the NFC is let go too');
    await done(tester);
  });

  testWidgets('NFC switched off: the camera first, and one line that switches it on', (tester) async {
    var state = NfcState.off;
    var opened = 0;
    device();
    CardNfc.state = () async => state;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.vesopa.go/device'), (call) async {
      if (call.method == 'openNfcSettings') opened++;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.vesopa.go/device'), null));
    await open(tester, plain);
    expect(camera, findsOneWidget);
    expect(find.text('Tapping is switched off on this device.'), findsOneWidget);
    expect(tap, isNull);
    await _shot(tester, key, dir, 'card-phone-nfc-off');
    await press(tester, find.byKey(const ValueKey('nfc-on')));
    expect(opened, 1);
    // Back from the settings with it on: tapping works at once.
    state = NfcState.on;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(tap, isNotNull);
    expect(find.text('Tapping is switched off on this device.'), findsNothing);
    await done(tester);
  });

  testWidgets('an iPhone: the camera first, and Tap a card opens Apple\'s own sheet', (tester) async {
    await open(tester, plain, on: TargetPlatform.iOS);
    expect(camera, findsOneWidget);
    expect(tap, isNull, reason: 'Apple wants a person to ask for it');
    await _shot(tester, key, dir, 'card-iphone');
    await press(tester, find.byKey(const ValueKey('tap-a-card')));
    expect(tap, isNotNull);
    // Cancelled on Apple's sheet: the button is there to press again.
    tap!.complete(null);
    await settle(tester);
    await press(tester, find.byKey(const ValueKey('tap-a-card')));
    tap!.complete('LRFC-000123');
    await settle(tester);
    expect(got, 'LRFC-000123');
    await done(tester);
  });

  testWidgets('with a Vesopa Reader: the same page, the reader is asked and named', (tester) async {
    device(nfc: false);
    VesopaReaders.paired.value = const [_reader];
    await open(tester, plain, size: _ipad, on: TargetPlatform.iOS);
    expect(camera, findsOneWidget);
    expect(find.text('Or tap the card on Bar reader'), findsOneWidget);
    expect(api.jobs, ['read']);
    api.readerSays = {'status': 'read', 'card': {'uid': '04AABBCC'}};
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(got, '04AABBCC');
    await done(tester);
  });

  testWidgets('no camera (a TV): the box for the number, and a reader that types', (tester) async {
    device(nfc: false, camera: false);
    await open(tester, plain, size: const Size(960, 540));
    expect(camera, findsNothing);
    expect(_Eye.all, isEmpty);
    expect(find.byKey(const ValueKey('card-number')), findsOneWidget);
    expect(find.text('Show the code instead'), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('card-number'))).focusNode!.hasFocus, isTrue, reason: 'ready for the remote');
    await _shot(tester, key, dir, 'card-tv');
    await type(tester, '999800001');
    expect(got, '999800001');
    await done(tester);
    // Typed by hand on the remote or a keyboard.
    await open(tester, plain, size: const Size(960, 540));
    await tester.enterText(find.byKey(const ValueKey('card-number')), ' 00042 ');
    await press(tester, find.byKey(const ValueKey('use-number')));
    expect(got, '00042');
    await done(tester);
  });

  testWidgets('a device that says it has a camera and has none goes to the number', (tester) async {
    device(nfc: false, eye: CameraIs.none);
    await open(tester, plain);
    expect(camera, findsNothing);
    expect(find.byKey(const ValueKey('card-number')), findsOneWidget);
    await done(tester);
  });

  testWidgets('a reader that types is heard over the camera, on every device', (tester) async {
    for (final nfc in [true, false]) {
      device(nfc: nfc);
      await open(tester, plain);
      await type(tester, '999800001');
      expect(got, '999800001', reason: 'nfc $nfc');
      await done(tester);
    }
  });

  testWidgets('Type the number takes the camera\'s place, and gives it back', (tester) async {
    device(nfc: false);
    await open(tester, plain);
    await press(tester, find.byKey(const ValueKey('type-number')));
    expect(camera, findsNothing);
    expect(_Eye.last.gone, isTrue);
    await _shot(tester, key, dir, 'card-phone-typing');
    await press(tester, find.byKey(const ValueKey('show-code')));
    expect(camera, findsOneWidget);
    await done(tester);
  });

  testWidgets('the camera refused: said plainly, with the settings and the number', (tester) async {
    device(nfc: false, eye: CameraIs.refused);
    await open(tester, plain);
    expect(find.text('Vesopa Go may not use the camera on this device.'), findsOneWidget);
    expect(find.byKey(const ValueKey('type-number')), findsOneWidget);
    await _shot(tester, key, dir, 'card-phone-refused');
    // Only coming back from the settings asks again: Android's own question
    // brings the app to the front too, and would be asked for ever.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_Eye.last.starts, 1);
    await press(tester, find.byKey(const ValueKey('camera-fix')));
    expect(settings, 1);
    _Eye.last.willBe(CameraIs.live);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_Eye.last.starts, 2);
    expect(find.text('Vesopa Go may not use the camera on this device.'), findsNothing);
    await done(tester);
  });

  testWidgets('the app at the back: the camera is let go, and comes back with it', (tester) async {
    device(nfc: false);
    await open(tester, plain);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(_Eye.last.state.value, CameraIs.starting);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_Eye.last.state.value, CameraIs.live);
    await done(tester);
  });

  // ---- Staff cards ---------------------------------------------------------------------

  testWidgets('a staff card is tapped, never photographed or typed', (tester) async {
    await open(tester, staff);
    expect(camera, findsNothing);
    expect(find.byKey(const ValueKey('type-number')), findsNothing);
    expect(find.text('Hold the card to the phone'), findsOneWidget);
    await _shot(tester, key, dir, 'card-staff-phone');
    tap!.complete('04A1B2C3');
    await settle(tester);
    expect(got, '04A1B2C3');
    await done(tester);
    // An iPhone: the person has just asked, so Apple's sheet comes at once.
    await open(tester, staff, on: TargetPlatform.iOS);
    expect(tap, isNotNull);
    await done(tester);
  });

  testWidgets('a staff card on a device that cannot read one: what to do instead', (tester) async {
    device(nfc: false);
    await open(tester, staff, size: _ipad, on: TargetPlatform.iOS);
    expect(_Eye.all, isEmpty, reason: 'never the camera');
    expect(find.text('This device cannot read a staff card'), findsOneWidget);
    expect(find.textContaining('Sign in with your PIN here.'), findsOneWidget);
    await _shot(tester, key, dir, 'card-staff-ipad');
    await done(tester);
  });

  // ---- Whose it is ---------------------------------------------------------------------

  /// A sale with £24 on it, so there is something to earn on.
  String sale() {
    final id = box.read(currentSaleProvider.notifier).add(const Product(id: 'p1', name: 'Burger', priceMinor: 2400, category: 'Food'));
    return id;
  }

  testWidgets('a member found: their card, their discount, what it earns, and onto the sale', (tester) async {
    device(nfc: false);
    await open(tester, (c) {
      sale();
      return MemberSheet.open(c);
    });
    _Eye.last.sees('999800042');
    await settle(tester);
    expect(_Eye.last.gone, isTrue);
    for (final w in ['Rhys Morgan', 'Membership is fine', '1,240', '10% off', 'This sale earns', '21 points', '£12.40', 'The Vesopa Kitchen']) {
      expect(find.text(w), findsOneWidget, reason: w); // £21.60 after the discount
    }
    expect(find.text('00042 · to March 2099'), findsOneWidget);
    await _shot(tester, key, dir, 'card-found');
    // Not them: read another.
    await press(tester, find.text('Not them'));
    expect(camera, findsOneWidget);
    expect(_Eye.all.length, 2);
    _Eye.last.sees('999800042');
    await settle(tester);
    await press(tester, find.text('Add to sale'));
    expect(got, isTrue);
    final bill = box.read(tapProvider).bills[box.read(currentSaleProvider)]!;
    expect(bill.member?.name, 'Rhys Morgan');
    expect(bill.memberDiscountMinor, 240);
    await done(tester);
  });

  testWidgets('a membership that has ended is not put on the sale', (tester) async {
    device(nfc: false);
    await open(tester, MemberSheet.open);
    _Eye.last.sees('999800007');
    await settle(tester);
    expect(find.text('Membership has ended'), findsOneWidget);
    expect(find.textContaining('Renew it first'), findsOneWidget);
    expect(find.text('Add to sale'), findsNothing);
    await _shot(tester, key, dir, 'card-ended');
    await press(tester, find.text('Try another card'));
    expect(camera, findsOneWidget);
    await done(tester);
  });

  testWidgets('a card nobody has: try again, find by name or type it', (tester) async {
    device(nfc: false);
    await open(tester, MemberSheet.open);
    _Eye.last.sees('555');
    await settle(tester);
    expect(api.asked, ['member 555', 'gift 555'], reason: 'it may be a gift card');
    expect(find.text('We do not know this card'), findsOneWidget);
    expect(find.text('Nobody here has the card 555.'), findsOneWidget);
    await _shot(tester, key, dir, 'card-unknown');
    await press(tester, find.text('Type the number'));
    expect(find.byKey(const ValueKey('card-number')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('card-number')), '556');
    await press(tester, find.byKey(const ValueKey('use-number')));
    await press(tester, find.text('Find by name'));
    await tester.enterText(find.byKey(const ValueKey('name-box')), 'rhys');
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    await _shot(tester, key, dir, 'card-names');
    await press(tester, find.text('Rhys Morgan'));
    expect(find.byType(MemberFound), findsOneWidget);
    expect(api.asked.last, 'member 999800042', reason: 'looked up by their own card');
    await done(tester);
  });

  testWidgets('no line to the back office: the same card is asked again', (tester) async {
    device(nfc: false);
    await open(tester, MemberSheet.open);
    api.offline = true;
    _Eye.last.sees('999800042');
    await settle(tester);
    expect(find.text('The card could not be looked up'), findsOneWidget);
    await _shot(tester, key, dir, 'card-offline');
    api.offline = false;
    await press(tester, find.text('Try again'));
    expect(find.text('Rhys Morgan'), findsOneWidget);
    await done(tester);
  });

  testWidgets('a gift card: its balance, on the same page', (tester) async {
    device(nfc: false);
    await open(tester, (c) => MemberSheet.open(c, gift: true));
    expect(find.text('Which gift card is it?'), findsOneWidget);
    expect(find.text('Find by name'), findsNothing);
    _Eye.last.sees('GIFT-7K2M-94QX');
    await settle(tester);
    expect(api.asked, ['gift GIFT-7K2M-94QX']);
    for (final w in ['Gift card', 'Ready to use', '£25.00', 'Sioned', '£15.00']) {
      expect(find.text(w), findsOneWidget, reason: w);
    }
    await _shot(tester, key, dir, 'card-gift');
    await press(tester, find.text('Check another card'));
    _Eye.last.sees('GIFT-OLD');
    await settle(tester);
    expect(find.text('Expired'), findsOneWidget);
    expect(find.text('This card ran out on 31 January 2025.'), findsOneWidget);
    await press(tester, find.text('Done'));
    expect(got, isNull);
    await done(tester);
  });

  testWidgets('a gift card shown where a member was asked for is still known', (tester) async {
    device(nfc: false);
    await open(tester, MemberSheet.open);
    _Eye.last.sees('GIFT-7K2M-94QX');
    await settle(tester);
    expect(find.byType(GiftCardFound), findsOneWidget);
    await done(tester);
  });

  testWidgets('the Vesopa Reader: a linked card names the member, a phone\'s tap and a new card say what to do', (tester) async {
    device(nfc: false);
    VesopaReaders.paired.value = const [_reader];
    await open(tester, MemberSheet.open, size: _ipad, on: TargetPlatform.iOS);
    expect(api.jobs, ['identify member']);
    api.readerSays = {'status': 'read', 'credential': {'type': 'phone'}, 'outcome': 'unknown', 'reason': 'phone'};
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.textContaining('That was a phone'), findsOneWidget);
    // It goes on listening after a phone; a card that is nobody's stops it.
    api.readerSays = {'status': 'read', 'credential': {'type': 'uid'}, 'outcome': 'unknown'};
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.textContaining('not linked to a member yet'), findsOneWidget);
    // Found by their code, the card is theirs to link; moved from somebody else.
    _Eye.last.sees('999800042');
    await settle(tester);
    await press(tester, find.text('Link the tapped card to Rhys Morgan'));
    expect(find.text('Move this card?'), findsOneWidget);
    await press(tester, find.text('Move it here'));
    expect(api.linked, ['7d2f3a10-0000-4000-8000-000000000042']);
    expect(find.text('Link the tapped card to Rhys Morgan'), findsNothing);
    expect(find.text('Card linked to Rhys Morgan'), findsOneWidget);
    // And a card that is somebody's.
    await press(tester, find.text('Not them'));
    api.readerSays = {'status': 'read', 'credential': {'type': 'uid'}, 'outcome': 'ok', 'holder': {'kind': 'member', 'id': '7d2f3a10-0000-4000-8000-000000000042'}};
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byType(MemberFound), findsOneWidget);
    await done(tester);
  });

  testWidgets('a card tapped while looking for the name wins, and closes the list', (tester) async {
    await open(tester, (c) => readCard(c, title: 'Whose card is it?', names: true));
    await press(tester, find.byKey(const ValueKey('by-name')));
    expect(find.byType(CardNamesPage), findsOneWidget);
    expect(_Eye.last.gone, isTrue, reason: 'the camera is let go behind the list');
    tap!.complete('04A1B2C3');
    await settle(tester);
    await settle(tester);
    expect(got, '04A1B2C3');
    expect(find.text('open'), findsOneWidget);
    await done(tester);
  });

  testWidgets('"New here?" is the venue\'s own address or nothing', (tester) async {
    device(nfc: false);
    await open(tester, MemberSheet.open, size: _ipad, on: TargetPlatform.iOS, join: '');
    expect(find.text('New here?'), findsNothing);
    await done(tester);
    // Not beside a gift card or a deposit, which nobody joins with.
    await open(tester, (c) => readCard(c, title: 'x', join: false), size: _ipad, on: TargetPlatform.iOS);
    expect(find.text('New here?'), findsNothing);
    await done(tester);
  });

  testWidgets('the scan sheet has the same camera, and the same words when refused', (tester) async {
    device(eye: CameraIs.refused);
    await open(tester, (c) => scanCode(c, title: 'Scan the table'));
    await settle(tester);
    expect(find.text('Vesopa Go may not use the camera on this device.'), findsOneWidget);
    await done(tester);
    device();
    await open(tester, (c) => scanCode(c, title: 'Scan the table'));
    _Eye.last.sees('table-4');
    await settle(tester);
    expect(got, 'table-4');
    await done(tester);
  });

  test('points read as people write them', () {
    expect([pointsText(0), pointsText(999), pointsText(1240), pointsText(1234567), pointsText(1240.5), pointsText(12.25)], ['0', '999', '1,240', '1,234,567', '1,240.5', '12.25']);
  });

  // ---- As drawn ------------------------------------------------------------------------

  testWidgets('beside the design: iPad, phone, and both in the dark', (tester) async {
    for (final b in Brightness.values) {
      device(nfc: false);
      await open(tester, MemberSheet.open, size: _ipad, b: b, on: TargetPlatform.iOS);
      expect(find.text('Membership, loyalty and gift cards all work here.'), findsOneWidget);
      expect(find.text('New here?'), findsOneWidget);
      await _shot(tester, key, dir, 'card-ipad-${b.name}');
      _Eye.last.sees('999800042');
      await settle(tester);
      await _shot(tester, key, dir, 'card-found-ipad-${b.name}');
      await done(tester);
      device();
      await open(tester, MemberSheet.open, b: b);
      await _shot(tester, key, dir, 'card-phone-${b.name}');
      await done(tester);
    }
    device(nfc: false);
    await open(tester, MemberSheet.open, size: const Size(820, 1180), on: TargetPlatform.iOS);
    await _shot(tester, key, dir, 'card-ipad-portrait');
    await done(tester);
  });

  // ---- Nothing overflows ----------------------------------------------------------------

  const sizes = {
    'small-phone': Size(320, 568),
    'phone': _phone,
    'phone-on-its-side': Size(568, 320),
    'big-phone-on-its-side': Size(852, 393),
    'ipad': Size(1024, 768),
    'ipad-portrait': Size(768, 1024),
    'big-ipad': Size(1366, 1024),
  };
  for (final e in sizes.entries) {
    testWidgets('fits a ${e.key}, in Rubik, up to text 1.6, in English and Welsh', (tester) async {
      addTearDown(() => Lang.setMine(null));
      for (final (text, lang) in [(1.0, 'en'), (1.6, 'en'), (1.6, 'cy')]) {
        await Lang.setMine(lang);
        final why = '${e.key} $text $lang';
        void clean(String what) => expect(tester.takeException(), isNull, reason: '$why: $what');
        for (final (name, nfc, state, os, eye) in [
          ('no nfc', false, NfcState.none, TargetPlatform.iOS, CameraIs.live),
          ('both', true, NfcState.on, TargetPlatform.android, CameraIs.live),
          ('nfc off', true, NfcState.off, TargetPlatform.android, CameraIs.refused),
          ('iphone', true, NfcState.on, TargetPlatform.iOS, CameraIs.failed),
        ]) {
          device(nfc: nfc, state: state, eye: eye);
          VesopaReaders.paired.value = const [_reader];
          await open(tester, MemberSheet.open, size: e.value, text: text, on: os);
          clean(name);
          if (text == 1.6 && lang == 'en' && (name == 'both' || name == 'no nfc')) await _shot(tester, key, dir, 'fit-${e.key}-${name == 'both' ? 'tap' : 'camera'}');
          await press(tester, find.byKey(const ValueKey('type-number')));
          clean('$name, typing');
          await done(tester);
        }
        device(nfc: false);
        for (final code in ['999800042', '999800007', '555', 'GIFT-7K2M-94QX']) {
          await open(tester, (c) {
            sale();
            return MemberSheet.open(c);
          }, size: e.value, text: text);
          _Eye.last.sees(code);
          await settle(tester);
          clean(code);
          if (text == 1.6 && lang == 'en' && code == '999800042') await _shot(tester, key, dir, 'fit-${e.key}-found');
          await done(tester);
        }
        await open(tester, staff, size: e.value, text: text);
        clean('staff');
        await done(tester);
      }
    });
  }
}
