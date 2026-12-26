// This device as the card terminal, taking a till's payment: a card is only
// asked for once the server has said the till still wants it (2026-12-26: one
// cancelled, or given up on, as this device picked it up was taken all the same,
// and the till had said "nothing was taken").
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/ui/card_pay_screen.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/modes/terminal_mode_page.dart';
import 'package:vesopa_go/ui/theme.dart';

class _Api extends TapApi {
  _Api(this.now);

  /// What the server says of the payment as it is picked up: null for no signal.
  String? now;
  final told = <(String, String?)>[];

  /// The till cancels it while the card is being asked for.
  bool stop = false;

  @override
  Future<Map<String, dynamic>> terminalHello({required String deviceId, required String name, String? gateway, bool ready = true, String? why}) async =>
      {'request': told.isEmpty || stop ? {'id': 'ask-0001', 'amount_minor': 500, 'from': 'Bar till', 'status': told.isEmpty ? 'waiting' : 'started', 'cancel': stop} : null};

  @override
  Future<Map<String, dynamic>> terminalUpdate(String id,
      {required String deviceId, required String status, String? step, String? paymentId, String? message, String? gateway, bool uncertain = false, Map<String, Object?>? create}) async {
    told.add((status, message));
    return {'id': id, 'status': status == 'started' ? (now ?? (throw const TapApiError(0, 'No connection'))) : status};
  }

  @override
  Future<Map<String, dynamic>> stripeConfig() async => throw const TapApiError(503, 'Not here');
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  Future<_Api> open(WidgetTester tester, String? now) async {
    final api = _Api(now);
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}},
        venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Sam', pin: '1234'));
    await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp(theme: Tp.theme(Brightness.light), home: const TerminalModePage())));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    return api;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  for (final over in const ['cancelled', 'expired']) {
    testWidgets('$over as it was picked up: no card is asked for', (tester) async {
      final api = await open(tester, over);
      expect(find.byType(CardPayScreen), findsNothing);
      expect([for (final t in api.told) t.$1], ['started']);
      await close(tester);
    });
  }

  testWidgets('the server cannot be told: no card is asked for, and the till hears so', (tester) async {
    final api = await open(tester, null);
    expect(api.told.last, ('failed', 'The card terminal had no connection, so no card was asked for. Nothing was taken.'));
    await close(tester);
  });

  testWidgets('still wanted: the card is asked for, until the till cancels it', (tester) async {
    final api = await open(tester, 'started');
    expect(find.byType(CardPayScreen), findsOneWidget);
    expect(api.told.last.$1, 'started');
    api.stop = true;
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(api.told.last.$1, 'cancelled');
    await close(tester);
  });
}
