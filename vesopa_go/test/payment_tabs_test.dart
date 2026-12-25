// Settings, Card payments (owner, 2026-12-20): Tap to Pay | Card Machines |
// QR Pay, and Teya | Dojo | Vesopa Pay under Card Machines, the same on
// Android and iPad. A tab the device cannot use stays, greyed, with why.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/counter/ui/payment_tabs.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/go_terminal.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_machines.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/tv.dart';

class _FakeApi extends TapApi {
  final chosen = <String>[];
  final unpaired = <String>[];

  /// What the back office lists; null answers nothing, as offline.
  List<Map<String, dynamic>>? listed = const [];
  String environment = 'live';
  Map<String, dynamic> dojo = const {'terminals': [], 'default_terminal_id': null};

  @override
  Future<Map<String, dynamic>> stripeReaders() async =>
      listed == null ? throw const TapApiError(0, 'offline') : {'readers': listed, 'environment': environment};

  @override
  Future<Map<String, dynamic>> terminals() async => dojo;

  @override
  Future<Map<String, dynamic>> tillReaderUnpair(String tillId) async {
    unpaired.add(tillId);
    return const {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> setCardProvider(String provider) async {
    chosen.add(provider);
    return {'ok': true, 'provider': provider};
  }
}

/// Tap to Pay on an iPhone, as Stripe would answer for it.
class _Tap extends StripeTapToPay {
  _Tap(super.api, {required this.supported, required this.ready});
  final bool supported;
  final bool ready;
  @override
  Future<String?> whyUnavailable({bool manager = false}) async {
    tapSupported.value = supported;
    return supported ? null : unsupportedPhone;
  }

  @override
  Future<bool> isSetUp() async => ready;
}

const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    StripeMachines.usable.value = null;
    StripeMachines.environment = null;
    VesopaReaders.debugReset();
    debugTapGranted = null;
    tapSupported.value = null;
  });

  Future<(_FakeApi, ProviderContainer)> open(WidgetTester tester,
      {required Size size,
      required TargetPlatform platform,
      bool teya = false,
      bool qr = true,
      String own = '',
      void Function(_FakeApi api)? back,
      StripeTapToPay Function(TapApi api)? tap}) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    back?.call(api);
    final box = ProviderContainer(overrides: [
      apiProvider.overrideWithValue(api),
      if (tap != null) paymentsProvider.overrideWithValue(tap(api)),
    ]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad({
      'staff': [],
      'products': [],
      'config': {
        'tap_provider': 'stripe',
        'card_machines': {'own': own, 'dojo': true, 'teya': teya, 'stripe': true},
        'qr_pay': {'available': qr},
      },
    }, venue: _venue, clerk: _clerk);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(Brightness.light), home: const Scaffold(body: SingleChildScrollView(child: PaymentTabs()))),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(); // the paired readers, then the venue's machines
    }
    return (api, box);
  }

  String machineLine(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('pay-tabs-machine'))).data!;

  bool enabled(WidgetTester tester, String label) {
    final seg = tester.widget<SegmentedButton<String>>(find.ancestor(of: find.text(label), matching: find.byType(SegmentedButton<String>)).first);
    return seg.segments.firstWhere((s) => (s.label as Text?)?.data == label).enabled;
  }

  testWidgets('Android phone: three tabs, Card Machines shows Teya | Dojo | Vesopa Pay', (tester) async {
    final (api, box) = await open(tester, size: const Size(420, 900), platform: TargetPlatform.android);
    for (final l in ['Tap to Pay', 'Card Machines', 'QR Pay']) {
      expect(find.text(l), findsOneWidget);
    }
    expect(enabled(tester, 'Tap to Pay'), isTrue);
    // From QR Pay back to Card Machines (the venue's default may already be the machine).
    await tester.tap(find.text('QR Pay'));
    await tester.pump();
    await tester.tap(find.text('Card Machines'));
    await tester.pump();
    expect(box.read(liteSettingsProvider).cardVia, 'machine');
    for (final l in ['Teya', 'Dojo', 'Vesopa Pay']) {
      expect(find.text(l), findsOneWidget);
    }
    expect(enabled(tester, 'Teya'), isFalse, reason: 'Teya is not set up for this venue');
    await tester.tap(find.text('Dojo'));
    await tester.pump();
    expect(api.chosen, ['dojo'], reason: 'saved in the back office for this device');
    await tester.tap(find.text('QR Pay'));
    await tester.pump();
    expect(box.read(liteSettingsProvider).cardVia, 'qr');
    expect(cardVia(box.read(liteSettingsProvider), box.read(tapProvider).config), 'qr');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPad: the same three tabs; Tap to Pay greyed with Apple\'s reason', (tester) async {
    await open(tester, size: const Size(1024, 1366), platform: TargetPlatform.iOS);
    for (final l in ['Tap to Pay', 'Card Machines', 'QR Pay']) {
      expect(find.text(l), findsOneWidget);
    }
    expect(enabled(tester, 'Tap to Pay'), isFalse);
    expect(find.text(noTapOnIpad), findsOneWidget);
    expect(find.textContaining('approval'), findsNothing, reason: 'no approval will ever put it on an iPad');
    expect(find.text('Teya'), findsOneWidget, reason: 'an iPad goes to the card machine, so its tabs show');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPhone and iPad: Teya can be chosen where the back office says it may pair', (tester) async {
    for (final size in const [Size(390, 844), Size(1024, 1366)]) {
      final (api, _) = await open(tester, size: size, platform: TargetPlatform.iOS, teya: true);
      expect(enabled(tester, 'Teya'), isTrue);
      await tester.tap(find.text('Teya'));
      await tester.pump();
      expect(api.chosen, ['teya']);
      await tester.pumpWidget(const SizedBox());
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an iPad gets the iPad\'s reason in a copy Apple has allowed too', (tester) async {
    debugTapGranted = true;
    await open(tester, size: const Size(1024, 1366), platform: TargetPlatform.iOS);
    expect(enabled(tester, 'Tap to Pay'), isFalse);
    expect(find.text(noTapOnIpad), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPhone in a build Apple has not allowed: Tap to Pay greyed, in plain words', (tester) async {
    await open(tester, size: const Size(390, 844), platform: TargetPlatform.iOS);
    expect(enabled(tester, 'Tap to Pay on iPhone'), isFalse);
    expect(find.text(noTapInThisBuild), findsOneWidget);
    // So it goes to the card machine by itself, and the machines are in sight.
    for (final l in ['Teya', 'Dojo', 'Vesopa Pay']) {
      expect(find.text(l), findsOneWidget);
    }
    // Nowhere to send a card, so the Card key is QR Pay, and it says so.
    expect(machineLine(tester), 'No card machine is set up for this venue. The Card key on this device opens QR Pay.');
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPhone Apple has allowed: not set up yet, then ready', (tester) async {
    debugTapGranted = true;
    await open(tester, size: const Size(390, 844), platform: TargetPlatform.iOS, tap: (api) => _Tap(api, supported: true, ready: false));
    expect(enabled(tester, 'Tap to Pay on iPhone'), isTrue);
    expect(find.text('Not set up on this iPhone yet. A manager accepts Apple\'s terms once, then everyone can take payments on it.'), findsOneWidget);
    expect(find.byKey(const ValueKey('pay-tabs-setup')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await open(tester, size: const Size(390, 844), platform: TargetPlatform.iOS, tap: (api) => _Tap(api, supported: true, ready: true));
    expect(find.text('Ready. Customers tap at the top of this iPhone.'), findsOneWidget);
    expect(find.byKey(const ValueKey('pay-tabs-setup')), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an iPhone too old for it is told so', (tester) async {
    debugTapGranted = true;
    await open(tester, size: const Size(390, 844), platform: TargetPlatform.iOS, tap: (api) => _Tap(api, supported: false, ready: false));
    expect(enabled(tester, 'Tap to Pay on iPhone'), isFalse);
    expect(find.text(unsupportedPhone), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an Android tablet without NFC: Tap to Pay greyed, and QR Pay takes the card', (tester) async {
    GoDevice.debugHardware(nfc: false);
    addTearDown(GoDevice.debugHardware);
    await open(tester, size: const Size(1280, 800), platform: TargetPlatform.android);
    expect(enabled(tester, 'Tap to Pay'), isFalse);
    expect(find.text(unsupportedPhone), findsOneWidget);
    expect(machineLine(tester), 'No card machine is set up for this venue. The Card key on this device opens QR Pay.');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('large letters: the tabs are under each other, with room for the words', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, size: const Size(390, 1800), platform: TargetPlatform.iOS);
    expect(tester.getTopLeft(find.text('QR Pay')).dy, greaterThan(tester.getBottomLeft(find.text('Card Machines')).dy));
    expect(tester.getTopLeft(find.text('Vesopa Pay')).dy, greaterThan(tester.getBottomLeft(find.text('Dojo')).dy));
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  // 2026-12-25: "Cards go to the Vesopa Reader (Vesopa Pay)" was said whatever
  // the venue had, and the Vesopa Reader never takes a real card.
  group('the machine the cards really go to', () {
    const ipad = Size(1024, 1366);
    const reader = PairedReader(id: 'r1', name: 'Bar', key: 'k');

    testWidgets('Vesopa Pay\'s own reader, by name', (tester) async {
      await open(tester, size: ipad, platform: TargetPlatform.iOS, back: (api) => api.listed = [
            {'id': 'tmr_1', 'label': 'M2', 'device_type': 'stripe_m2', 'status': 'online'},
            {'id': 'tmr_2', 'label': 'Bar S700', 'device_type': 'stripe_s700', 'status': 'online'},
          ]);
      expect(machineLine(tester), 'Cards go to Bar S700, the venue\'s Vesopa Pay card machine.');
      expect(find.byKey(const ValueKey('pay-tabs-qr')), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('none: it says so, and offers what does work', (tester) async {
      final (_, box) = await open(tester, size: ipad, platform: TargetPlatform.iOS);
      expect(machineLine(tester), 'No card machine is set up for this venue. The Card key on this device opens QR Pay.');
      expect(find.byKey(const ValueKey('pay-tabs-phone')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pay-tabs-qr')));
      await tester.pump();
      expect(box.read(liteSettingsProvider).cardVia, 'qr');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('none and no QR Pay: this device cannot take a card', (tester) async {
      await open(tester, size: ipad, platform: TargetPlatform.iOS, qr: false);
      expect(machineLine(tester), 'No card machine is set up for this venue. This device cannot take a card yet.');
      expect(find.byKey(const ValueKey('pay-tabs-qr')), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('only a Vesopa Reader: test payments, said for live and for the sandbox', (tester) async {
      await open(tester, size: ipad, platform: TargetPlatform.iOS, back: (_) => VesopaReaders.paired.value = const [reader]);
      expect(machineLine(tester), startsWith('The Vesopa Reader takes test payments only, never a real card.'));
      await tester.pumpWidget(const SizedBox());
      await open(tester, size: ipad, platform: TargetPlatform.iOS, back: (api) {
        VesopaReaders.paired.value = const [reader];
        api.environment = 'sandbox';
      });
      expect(machineLine(tester), 'Test payments go to the Vesopa Reader. No real money is taken.');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the back office does not answer: nothing is made up', (tester) async {
      await open(tester, size: ipad, platform: TargetPlatform.iOS, back: (api) => api.listed = null);
      expect(machineLine(tester), 'Could not check which card machine this device uses. Try again when it is online.');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Dojo: the machine by its number, or that none is chosen', (tester) async {
      await open(tester, size: ipad, platform: TargetPlatform.iOS, own: 'dojo', back: (api) => api.dojo = {
            'terminals': [{'id': 'tm_1', 'tid': '12345', 'status': 'Available'}],
            'default_terminal_id': 'tm_1',
          });
      expect(machineLine(tester), 'Cards go to Machine 12345, the venue\'s Dojo card machine.');
      await tester.pumpWidget(const SizedBox());
      await open(tester, size: ipad, platform: TargetPlatform.iOS, own: 'dojo');
      expect(machineLine(tester), 'No Dojo card machine is chosen yet. Choose one in Settings, Dojo card machine.');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('another device takes the cards: it is named, and can be stopped', (tester) async {
      await GoTerminalChoice.set(const GoTerminalChoice('dev-9', 'Till phone'));
      addTearDown(() => GoTerminalChoice.set(null));
      final (api, _) = await open(tester, size: ipad, platform: TargetPlatform.iOS);
      expect(machineLine(tester), 'Card payments go to Till phone.');
      await tester.tap(find.byKey(const ValueKey('pay-tabs-stop')));
      await tester.pump();
      await tester.pump();
      expect(GoTerminalChoice.current, isNull);
      expect(api.unpaired, hasLength(1));
      expect(machineLine(tester), startsWith('No card machine is set up'));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('choosing Tap to Pay takes the cards back from the other device', (tester) async {
      await GoTerminalChoice.set(const GoTerminalChoice('dev-9', 'Till phone'));
      addTearDown(() => GoTerminalChoice.set(null));
      final (_, box) = await open(tester, size: const Size(420, 900), platform: TargetPlatform.android);
      expect(machineLine(tester), 'Card payments go to Till phone.');
      await tester.tap(find.text('Tap to Pay'));
      await tester.pump();
      await tester.pump();
      expect(GoTerminalChoice.current, isNull);
      expect(cardVia(box.read(liteSettingsProvider), box.read(tapProvider).config), 'tap');
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
