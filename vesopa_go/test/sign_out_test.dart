// Signing a device out of its venue (2026-12-25): a manager's PIN first, then
// what becomes of the sales that could not be sent; and nobody is locked in
// where no manager is known.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/settings_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/data/terminal_sync.dart';
import 'package:vesopa_go/ui/go_frame.dart';
import 'package:vesopa_go/ui/pages/switch_venue.dart';

const _office = 'arms@venue.test';
const _clerk = Clerk(id: 1, name: 'Mo', pin: '1234', permissions: '{}'); // in a group with no keys
const _manager = {'id': 2, 'name': 'Sian', 'pin': '4321', 'permission_group': 'Managers', 'perms': '{"is_manager":true}'};
const _staff = {'id': 1, 'name': 'Mo', 'pin': '1234', 'permission_group': 'Bar', 'perms': '{}'};

/// No connection, but the back office says what it is asked.
class _Down extends TapApi {
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async => throw const TapApiError(0, 'No connection');
  @override
  Future<void> releaseOwnSeat() async {}
}

void main() {
  late ProviderContainer box;
  TapState s() => box.read(tapProvider);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> open(WidgetTester tester, Widget home, {List<Map<String, Object?>> staff = const [_staff, _manager], bool licensed = true, bool demo = false, int waiting = 0, VenueMode mode = VenueMode.connected}) async {
    Journal.persist = false;
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(stopTerminalSettingsPush);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'vesopa_go_outbox': jsonEncode([
        for (var i = 0; i < waiting; i++) {'path': '/till/orders', 'office': _office, 'body': {'id': 's$i', 'email': _office}, 'at': DateTime.now().toIso8601String()},
      ]),
    });
    box = ProviderContainer(overrides: [
      apiProvider.overrideWithValue(_Down()
        ..token = 'token'
        ..office = _office),
    ]);
    addTearDown(box.dispose);
    final session = box.read(tapProvider.notifier);
    await settle(tester); // the start, which finds nobody signed in
    if (demo) {
      session.startDemo();
    } else {
      session.debugLoad({'staff': staff, 'products': const [], 'config': {'go_licensed': licensed}},
          venue: Venue(name: 'The Arms', office: _office, mode: mode), clerk: _clerk);
    }
    await tester.pumpWidget(UncontrolledProviderScope(container: box, child: home));
    await settle(tester);
  }

  Widget settings() => const MaterialApp(home: Scaffold(body: SettingsPage()));

  Future<void> forget(WidgetTester tester, [String row = 'Forget this device']) async {
    if (find.text(row).evaluate().isEmpty) {
      final leaving = find.byKey(const ValueKey('settings-leaving'));
      await tester.scrollUntilVisible(leaving, 200, scrollable: find.descendant(of: find.byKey(const PageStorageKey('settings-list')), matching: find.byType(Scrollable)).first);
      await settle(tester);
      await tester.tap(leaving);
      await settle(tester);
    }
    await tester.tap(find.text(row).last); // the section's own line may name it too
    await settle(tester);
  }

  Future<void> pin(WidgetTester tester, String digits) async {
    await tester.enterText(find.widgetWithText(TextField, 'A manager\'s PIN'), digits);
    await tester.tap(find.text('OK'));
    await settle(tester);
  }

  testWidgets('Forget this device: a clerk needs a manager\'s PIN, and is told the sales are safe', (tester) async {
    await open(tester, settings(), waiting: 2);
    await forget(tester);
    expect(find.text('Forget it'), findsNothing);
    await pin(tester, '1234');
    expect(find.text('Forget it'), findsNothing, reason: 'their own PIN is no manager\'s');
    expect(s().phase, Phase.ready);

    await forget(tester);
    await pin(tester, '4321');
    expect(find.text('Not sent to the back office yet: 2. Nothing is lost: it stays on this device and goes when the device signs in to The Arms again.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(s().phase, Phase.ready);

    await forget(tester);
    await pin(tester, '4321');
    await tester.tap(find.text('Forget it'));
    await settle(tester);
    expect(s().phase, Phase.welcome);
    final kept = jsonDecode((await SharedPreferences.getInstance()).getString('vesopa_go_outbox')!) as List;
    expect([for (final e in kept) (e as Map)['office']], [_office, _office]);
  });

  testWidgets('no manager known, or the demo: no PIN', (tester) async {
    await open(tester, settings(), staff: const [_staff]);
    await forget(tester);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('Not sent to the back office yet'), findsNothing);
    await tester.tap(find.text('Forget it'));
    await settle(tester);
    expect(s().phase, Phase.welcome);
  });

  testWidgets('a manager who has no PIN to type: nobody is locked in', (tester) async {
    await open(tester, settings(), staff: [_staff, {..._manager, 'pin': ''}]);
    await forget(tester);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Forget it'));
    await settle(tester);
    expect(s().phase, Phase.welcome);
  });

  testWidgets('a venue with no tills: its unpaid bills are only here, and that is said', (tester) async {
    await open(tester, settings(), staff: const [_staff], mode: VenueMode.standalone);
    final session = box.read(tapProvider.notifier);
    session.addLine(session.openTab('Sale').id, const Product(id: 'p', name: 'Becks', priceMinor: 500, category: 'beer'));
    await forget(tester);
    expect(find.text('Unpaid bills on this device: 1. They stay on it, and are back when it signs in to The Arms again.'), findsOneWidget);
  });

  testWidgets('the demo is left with no question', (tester) async {
    await open(tester, settings(), demo: true);
    await forget(tester, 'Leave the demo');
    expect(s().phase, Phase.welcome);
  });

  testWidgets('the licence page asks too, in place of the app\'s own pages', (tester) async {
    // As main.dart has it: the frame is around the app's Navigator.
    await open(tester, MaterialApp(navigatorKey: goNavigator, builder: (_, child) => GoFrame(child: child!), home: const SizedBox()), licensed: false);
    await tester.tap(find.text('Sign out of this venue'));
    await settle(tester);
    expect(s().phase, Phase.ready, reason: 'it was signed out at the first press');
    await pin(tester, '1111');
    expect(find.textContaining('That PIN cannot'), findsOneWidget);
    expect(s().phase, Phase.ready);
    await tester.tap(find.text('Sign out of this venue'));
    await settle(tester);
    await pin(tester, '4321');
    await tester.tap(find.text('Sign out'));
    await settle(tester);
    expect(s().phase, Phase.welcome);
  });

  testWidgets('another Vesopa account: the PIN, unless it was just asked', (tester) async {
    await open(tester, const MaterialApp(home: SwitchVenuePage()));
    await tester.tap(find.text('Use another Vesopa account'));
    await settle(tester);
    expect(find.text('Sign out'), findsNothing);
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '4321');
    await tester.tap(find.text('OK'));
    await settle(tester);
    await tester.tap(find.text('Sign out'));
    await settle(tester);
    expect(s().phase, Phase.welcome);
  });
}
