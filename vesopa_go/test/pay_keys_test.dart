// The Pay page's card keys (2026-12-25): never one that leads nowhere. On an
// iPhone without Apple's permission, and on an iPad, Card sent the clerk to
// Tap to Pay and Tap to Pay sent them back to the card machine; and "Test
// payment" at a venue on Vesopa Pay sent the bill to its real reader.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/counter/ui/pay_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_machines.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/tv.dart';

const _s700 = {'id': 'tmr_1', 'label': 'Bar S700', 'device_type': 'stripe_s700', 'status': 'online'};

class _Api extends TapApi {
  _Api(this.listed);
  final List<Map<String, dynamic>> listed;
  @override
  Future<Map<String, dynamic>> stripeReaders() async => {'readers': listed, 'environment': 'live'};
}

/// Says why not, and must never be asked for money in these tests.
class _Tap extends StripeTapToPay {
  _Tap(super.api, this.why);
  final String? why;
  final asked = <bool>[];
  @override
  Future<String?> whyUnavailable({bool manager = false}) async {
    asked.add(manager);
    return why;
  }
}

void main() {
  const iphone = Size(390, 844), ipad = Size(1024, 1366), android = Size(412, 915);

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    StripeMachines.usable.value = null;
    StripeMachines.environment = null;
    VesopaReaders.paired.value = const [];
    debugTapGranted = null;
    tapSupported.value = null;
  });

  Future<_Tap> open(
    WidgetTester tester, {
    required TargetPlatform platform,
    required Size size,
    bool granted = false,
    List<Map<String, dynamic>> readers = const [],
    Map<String, dynamic> config = const {},
    String via = '',
    String? why,
    String permissions = '',
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    debugTapGranted = granted;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => debugTapGranted = null);
    final api = _Api(readers);
    final tap = _Tap(api, why);
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api), paymentsProvider.overrideWithValue(tap)]);
    addTearDown(box.dispose);
    final go = box.read(tapProvider.notifier);
    go.debugLoad({
      'staff': [],
      'products': [],
      'config': {
        'tap_provider': 'stripe',
        'card_machines': {'own': '', 'dojo': true, 'teya': false, 'stripe': true},
        'qr_pay': {'available': true},
        ...config,
      },
    }, venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected),
        clerk: Clerk(id: 1, name: 'Sam', pin: '1234', permissions: permissions));
    await box.read(liteSettingsProvider.notifier).set(cardVia: via);
    final bill = go.openTab('Sale').id;
    go.addLine(bill, const Product(id: 'p1', name: 'Coffee', priceMinor: 250, category: 'c1'));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(Brightness.light), home: PayPage(billId: bill)),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return tap;
  }

  Finder on(String key, String label) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(label));

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    debugDefaultTargetPlatformOverride = null;
  }

  for (final (name, size) in const [('iPhone without Apple\'s permission', iphone), ('iPad', ipad)]) {
    testWidgets('$name, no card reader: Card is QR Pay, and no key leads nowhere', (tester) async {
      await open(tester, platform: TargetPlatform.iOS, size: size, via: 'tap');
      expect(on('pay-card', 'QR Pay'), findsOneWidget);
      expect(find.byKey(const ValueKey('pay-qr')), findsNothing, reason: 'it is the main key');
      expect(find.textContaining('Tap to Pay'), findsNothing);
      expect(find.text('Card machine'), findsNothing);
      await close(tester);
    });

    testWidgets('$name with a card reader: Card, then QR Pay', (tester) async {
      await open(tester, platform: TargetPlatform.iOS, size: size, readers: const [_s700]);
      expect(on('pay-card', 'Card'), findsOneWidget);
      expect(find.byKey(const ValueKey('pay-qr')), findsOneWidget);
      expect(find.textContaining('Tap to Pay'), findsNothing);
      await close(tester);
    });

    testWidgets('$name, no reader and no QR Pay: Card says what is left', (tester) async {
      final tap = await open(tester, platform: TargetPlatform.iOS, size: size, config: const {'qr_pay': {'available': false}});
      await tester.tap(on('pay-card', 'Card'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('This venue has no card machine Vesopa Go can send a payment to'), findsOneWidget);
      expect(find.textContaining('Settings, Cards and payments, Send card payments to another device'), findsOneWidget);
      expect(find.textContaining('Use Tap to Pay'), findsNothing);
      expect(tap.asked, isEmpty);
      await close(tester);
    });
  }

  testWidgets('iPhone with Apple\'s permission: Tap to Pay on iPhone first, by its full name', (tester) async {
    await open(tester, platform: TargetPlatform.iOS, size: iphone, granted: true, readers: const [_s700]);
    expect(on('pay-card', 'Tap to Pay on iPhone'), findsOneWidget);
    expect(find.text('Card machine'), findsOneWidget);
    await close(tester);
  });

  testWidgets('an iPhone Stripe says is too old for it has no such key', (tester) async {
    tapSupported.value = false;
    await open(tester, platform: TargetPlatform.iOS, size: iphone, granted: true, readers: const [_s700]);
    expect(on('pay-card', 'Card'), findsOneWidget);
    expect(find.textContaining('Tap to Pay'), findsNothing);
    await close(tester);
  });

  testWidgets('a clerk on an iPhone nobody has set up is told to ask a manager', (tester) async {
    final tap = await open(tester, platform: TargetPlatform.iOS, size: iphone, granted: true, why: tapNeedsManager, readers: const [_s700], permissions: '{}');
    await tester.tap(on('pay-card', 'Tap to Pay on iPhone'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tap.asked, [false], reason: 'asked as somebody who may not accept Apple\'s terms');
    expect(find.text(tapNeedsManager), findsOneWidget);
    await close(tester);
  });

  testWidgets('an iPad keeps to the iPad\'s keys in a copy with Apple\'s permission too', (tester) async {
    await open(tester, platform: TargetPlatform.iOS, size: ipad, granted: true, readers: const [_s700]);
    expect(on('pay-card', 'Card'), findsOneWidget);
    expect(find.textContaining('Tap to Pay'), findsNothing);
    await close(tester);
  });

  testWidgets('Android: Tap to Pay, and the card machine only where there is one', (tester) async {
    await open(tester, platform: TargetPlatform.android, size: android, via: 'machine', readers: const [_s700]);
    expect(on('pay-card', 'Card'), findsOneWidget);
    expect(find.text('Tap to Pay'), findsOneWidget, reason: 'the second way');
    await tester.pumpWidget(const SizedBox());
    await open(tester, platform: TargetPlatform.android, size: android, via: 'machine');
    expect(on('pay-card', 'Card'), findsOneWidget);
    expect(find.text('Card machine'), findsNothing);
    await close(tester);
  });

  // "Test payment" on the owner's iPad at the Kitchen, which takes real cards.
  testWidgets('a test payment is never offered at a venue on Vesopa Pay', (tester) async {
    await open(tester, platform: TargetPlatform.iOS, size: ipad, readers: const [_s700], config: const {'test_venue': true});
    expect(find.text('Test payment'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(tester, platform: TargetPlatform.iOS, size: ipad, config: const {'test_venue': true, 'tap_provider': 'dojo'});
    expect(find.text('Test payment'), findsOneWidget, reason: 'a practice venue on Dojo can still pretend');
    await close(tester);
  });

  // Tap to Pay on this device is Vesopa Pay's: on a device set to Dojo the key
  // opened the customer's screen only to say so.
  for (final (name, platform, size) in const [('Android', TargetPlatform.android, android), ('iPhone', TargetPlatform.iOS, iphone)]) {
    testWidgets('$name set to Dojo at a venue with Vesopa Pay: no Tap to Pay key', (tester) async {
      await open(tester, platform: platform, size: size, granted: true, config: const {
        'tap_provider': 'dojo',
        'card_machines': {'own': 'dojo', 'dojo': true, 'teya': false, 'stripe': true},
      });
      expect(on('pay-card', 'Card'), findsOneWidget);
      expect(find.textContaining('Tap to Pay'), findsNothing);
      await close(tester);
    });
  }

  // An Android tablet with no NFC was offered Tap to Pay, then told to use a
  // card machine the venue has not got.
  testWidgets('an Android without NFC has no Tap to Pay key, and Card is QR Pay', (tester) async {
    GoDevice.debugHardware(nfc: false);
    addTearDown(GoDevice.debugHardware);
    await open(tester, platform: TargetPlatform.android, size: const Size(1280, 800));
    expect(on('pay-card', 'QR Pay'), findsOneWidget);
    expect(find.textContaining('Tap to Pay'), findsNothing);
    await close(tester);
  });

  testWidgets('Teya on the tills and Vesopa Pay on the phones: Tap to Pay on iPhone stays first', (tester) async {
    await open(tester, platform: TargetPlatform.iOS, size: iphone, granted: true, readers: const [_s700], config: const {
      'teya': {'enabled': true, 'environment': 'live', 'default_terminal_id': 't1', 'terminals': []},
    });
    expect(on('pay-card', 'Tap to Pay on iPhone'), findsOneWidget);
    expect(find.text('Card machine'), findsOneWidget);
    await close(tester);
  });
}
