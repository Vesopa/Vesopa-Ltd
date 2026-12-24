// Settings, Card payments (owner, 2026-12-20): Tap to Pay | Card Machines |
// QR Pay, and Teya | Dojo | Vesopa Reader under Card Machines, the same on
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
import 'package:vesopa_go/ui/theme.dart';

class _FakeApi extends TapApi {
  final chosen = <String>[];

  @override
  Future<Map<String, dynamic>> setCardProvider(String provider) async {
    chosen.add(provider);
    return {'ok': true, 'provider': provider};
  }
}

const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  Future<(_FakeApi, ProviderContainer)> open(WidgetTester tester, {required Size size, required TargetPlatform platform, bool teya = false}) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad({
      'staff': [],
      'products': [],
      'config': {
        'tap_provider': 'stripe',
        'card_machines': {'own': '', 'dojo': true, 'teya': teya, 'stripe': true},
        'qr_pay': {'available': true},
      },
    }, venue: _venue, clerk: _clerk);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(Brightness.light), home: const Scaffold(body: SingleChildScrollView(child: PaymentTabs()))),
    ));
    await tester.pump();
    return (api, box);
  }

  bool enabled(WidgetTester tester, String label) {
    final seg = tester.widget<SegmentedButton<String>>(find.ancestor(of: find.text(label), matching: find.byType(SegmentedButton<String>)).first);
    return seg.segments.firstWhere((s) => (s.label as Text?)?.data == label).enabled;
  }

  testWidgets('Android phone: three tabs, Card Machines shows Teya | Dojo | Vesopa Reader', (tester) async {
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
    for (final l in ['Teya', 'Dojo', 'Vesopa Reader']) {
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
    expect(find.textContaining('Apple offers Tap to Pay on iPhone only'), findsOneWidget);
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

  testWidgets('iPhone in a build Apple has not allowed: Tap to Pay greyed, in plain words', (tester) async {
    await open(tester, size: const Size(390, 844), platform: TargetPlatform.iOS);
    expect(enabled(tester, 'Tap to Pay'), isFalse);
    expect(find.textContaining('Apple has not switched on Tap to Pay for this version'), findsOneWidget);
    // So it goes to the card machine by itself, and the machines are in sight.
    for (final l in ['Teya', 'Dojo', 'Vesopa Reader']) {
      expect(find.text(l), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
