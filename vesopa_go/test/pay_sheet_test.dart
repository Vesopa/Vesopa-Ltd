// Paying from a bill (Bills, Tables): the same ways as the Pay page, and none
// that this device cannot do. On an iPad and on an iPhone without Apple's
// permission it still offered Tap to Pay, and a card machine the venue has not
// got, with no QR Pay beside them (2026-12-25).
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/go_terminal.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_machines.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/ui/pages/pay_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/tv.dart';

const _s700 = {'id': 'tmr_1', 'label': 'Bar S700', 'device_type': 'stripe_s700', 'status': 'online'};

class _Api extends TapApi {
  _Api(this.listed);
  final List<Map<String, dynamic>> listed;
  @override
  Future<Map<String, dynamic>> stripeReaders() async => {'readers': listed, 'environment': 'live'};

  final sent = <(String, int)>[];
  @override
  Future<Map<String, dynamic>> terminalPay({required String deviceId, required int amountMinor, String? reference, String? from, String? clerk, String? id}) async {
    sent.add((deviceId, amountMinor));
    throw const TapApiError(409, 'Till phone is busy.');
  }
}

/// Stripe on an iPhone nobody has set up.
class _Tap extends StripeTapToPay {
  _Tap(super.api);
  @override
  Future<String?> whyUnavailable({bool manager = false}) async => manager ? null : tapNeedsManager;
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    StripeMachines.usable.value = null;
    StripeMachines.environment = null;
    debugTapGranted = null;
    tapSupported.value = null;
  });

  Future<_Api> open(WidgetTester tester, TargetPlatform platform,
      {bool ipad = false, bool granted = false, List<Map<String, dynamic>> readers = const [], bool qr = true, Map<String, dynamic> config = const {}}) async {
    debugDefaultTargetPlatformOverride = platform;
    GoDevice.debugIpad = ipad;
    debugTapGranted = granted;
    tester.view.physicalSize = ipad ? const Size(1024, 1366) : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() {
      GoDevice.debugIpad = null;
      debugTapGranted = null;
    });
    final api = _Api(readers);
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api), if (granted) paymentsProvider.overrideWithValue(_Tap(api))]);
    addTearDown(box.dispose);
    final go = box.read(tapProvider.notifier);
    go.debugLoad({
      'staff': [],
      'products': [],
      'config': {
        'tap_provider': 'stripe',
        'card_machines': {'own': '', 'dojo': true, 'teya': false, 'stripe': true},
        'qr_pay': {'available': qr},
        ...config,
      },
    }, venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Sam', pin: '1234', permissions: '{}'));
    final id = go.openTab('Table 4').id;
    go.addLine(id, const Product(id: 'p1', name: 'Coffee', priceMinor: 250, category: 'c1'));
    final bill = box.read(tapProvider).bills[id]!;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(Brightness.light), home: Scaffold(body: PaySheet(bill: bill, amountMinor: bill.dueMinor))),
    ));
    await tester.pump();
    await tester.pump();
    return api;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  }

  for (final (name, ipad) in const [('iPhone without Apple\'s permission', false), ('iPad', true)]) {
    testWidgets('$name, no card machine: QR Pay, and no key leads nowhere', (tester) async {
      await open(tester, TargetPlatform.iOS, ipad: ipad);
      expect(find.widgetWithText(FilledButton, 'QR Pay'), findsOneWidget);
      expect(find.textContaining('Tap to Pay'), findsNothing);
      expect(find.textContaining('card machine'), findsNothing);
      expect(find.text('Cash'), findsOneWidget);
      await close(tester);
    });

    testWidgets('$name with a card machine: the machine, then QR Pay', (tester) async {
      await open(tester, TargetPlatform.iOS, ipad: ipad, readers: const [_s700]);
      expect(find.widgetWithText(FilledButton, 'Pay on the card machine'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'QR Pay'), findsOneWidget);
      expect(find.textContaining('Tap to Pay'), findsNothing);
      await close(tester);
    });
  }

  testWidgets('iPhone with Apple\'s permission: Tap to Pay on iPhone first, by its full name', (tester) async {
    await open(tester, TargetPlatform.iOS, granted: true, readers: const [_s700]);
    expect(find.widgetWithText(FilledButton, 'Tap to Pay on iPhone'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Card machine'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Android: Tap to Pay, and no card machine where there is none', (tester) async {
    await open(tester, TargetPlatform.android);
    expect(find.widgetWithText(FilledButton, 'Tap to Pay on this device'), findsOneWidget);
    expect(find.text('Card machine'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'QR Pay'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a Dojo venue: its card machine, and QR Pay only where it is set up', (tester) async {
    await open(tester, TargetPlatform.android, qr: false, config: const {'tap_provider': 'dojo', 'card_machines': {'own': '', 'dojo': true, 'teya': false, 'stripe': false}});
    expect(find.widgetWithText(FilledButton, 'Pay on the card machine'), findsOneWidget);
    expect(find.textContaining('Tap to Pay'), findsNothing);
    expect(find.text('QR Pay'), findsNothing);
    await close(tester);
  });

  testWidgets('a clerk on an iPhone nobody has set up reads why on the sheet itself', (tester) async {
    await open(tester, TargetPlatform.iOS, granted: true);
    await tester.tap(find.widgetWithText(FilledButton, 'Tap to Pay on iPhone'));
    await tester.pump();
    await tester.pump();
    expect(find.descendant(of: find.byType(PaySheet), matching: find.text(tapNeedsManager)), findsOneWidget);
    await close(tester);
  });

  testWidgets('card payments sent to another device go there from a bill too', (tester) async {
    await GoTerminalChoice.set(const GoTerminalChoice('dev-9', 'Till phone'));
    addTearDown(() => GoTerminalChoice.set(null));
    final api = await open(tester, TargetPlatform.iOS, ipad: true);
    await tester.tap(find.widgetWithText(FilledButton, 'Pay on the card machine'));
    await tester.pump();
    await tester.pump();
    expect(api.sent, [('dev-9', 250)]);
    expect(find.text('Till phone is busy.'), findsOneWidget);
    await close(tester);
  });
}
