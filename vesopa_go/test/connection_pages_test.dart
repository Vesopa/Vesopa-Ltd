// The pages that had their own "Try again" (2026-12-25): with the connection
// back they carry on by themselves. The kitchen, the customer display and the
// card terminal wait on a calm page until they have loaded once.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/connection.dart';
import 'package:vesopa_go/data/lan/lan_service.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/display/ui/display_mode_page.dart';
import 'package:vesopa_go/kitchen/data/dinein_inbox.dart';
import 'package:vesopa_go/kitchen/data/kitchen_session.dart';
import 'package:vesopa_go/kitchen/data/providers.dart';
import 'package:vesopa_go/kitchen/data/ticket_board.dart';
import 'package:vesopa_go/kitchen/ui/kitchen_mode_page.dart';
import 'package:vesopa_go/modes/terminal_mode_page.dart';
import 'package:vesopa_go/nfc/card_read_sheet.dart';
import 'package:vesopa_go/ui/connection_bar.dart';
import 'package:vesopa_go/ui/pages/customers_page.dart';
import 'package:vesopa_go/ui/pages/member_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';

const _clerk = Clerk(id: 1, name: 'Sam', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);

class _Board extends TicketBoard {
  static final started = <String>[];
  @override
  BoardState build() => const BoardState();
  @override
  Future<void> start(String office, String wsUrl) async {
    started.add(office);
    state = BoardState(online: true, lastUpdated: DateTime.now());
  }

  @override
  Future<void> refresh() async => started.add('again');
}

/// Never read since it opened, for [why].
class _Unread extends _Board {
  _Unread(this.why);
  final String why;
  @override
  Future<void> start(String office, String wsUrl) async => state = BoardState(error: why);
}

class _Inbox extends DineInInbox {
  @override
  void start() {}
}

class _Nobody extends KitchenSessionController {
  @override
  Future<KitchenSession> build() async => const KitchenSession();
  @override
  Future<void> startWith({required String token, required String office, String? venue}) async =>
      state = AsyncData(KitchenSession(token: token, office: office, officeName: venue ?? ''));
}

void main() {
  late Object? fails;
  late int status;
  late List<String> asked;
  late ProviderContainer box;
  const lost = SocketException('Connection refused');

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    fails = lost;
    status = 200;
    asked = [];
    _Board.started.clear();
  });

  Future<void> open(WidgetTester tester, Widget page, {Size size = const Size(390, 844), _Board Function() board = _Board.new}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = TapApi(
      base: 'https://x',
      client: MockClient((req) async {
        asked.add(req.url.path);
        if (fails != null) throw fails!;
        return http.Response(jsonEncode({'ok': true, 'token': 'm', 'office': _venue.office, 'venue': _venue.name, 'error': status == 200 ? null : (req.url.path.endsWith('/terminal/hello') ? 'Removed from the venue' : 'Not on this plan')}), status);
      }),
    );
    Widget app(Widget home) => ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(api),
            ticketBoardProvider.overrideWith(board),
            dineInInboxProvider.overrideWith(_Inbox.new),
            kitchenSessionProvider.overrideWith(_Nobody.new),
            allergenLabelsProvider.overrideWith((_) async => const {}),
          ],
          child: MaterialApp(theme: Tp.theme(Brightness.light), home: home, builder: (context, child) => ConnectionBar(child: child!)),
        );
    await tester.pumpWidget(app(Consumer(builder: (context, ref, _) {
      ref.watch(tapProvider);
      box = ProviderScope.containerOf(context, listen: false);
      return const SizedBox();
    })));
    await tester.pump(const Duration(seconds: 1));
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}}, venue: _venue, clerk: _clerk);
    api.token = 't';
    await tester.pumpWidget(app(page));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Long enough for the quiet tries to be over, and to be said.
  Future<void> wait(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds * 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11)); // the adverts' own wait
    await LanService.instance.leaveVenue();
  }

  testWidgets('a kitchen that opens with no connection waits calmly, and starts by itself', (tester) async {
    await open(tester, const KitchenModePage());
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.text('Orders appear here when it is back.'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await wait(tester, 10);
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.byKey(const ValueKey('connection-bar')), findsNothing);
    expect(_Board.started, isEmpty);
    fails = null;
    await wait(tester, 6);
    expect(_Board.started.first, _venue.office);
    expect(find.text('Waiting for the connection'), findsNothing);
    await close(tester);
  });

  testWidgets('one the back office turns away says why, with its button', (tester) async {
    fails = null;
    status = 402;
    await open(tester, const KitchenModePage());
    expect(find.text('Not on this plan'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Waiting for the connection'), findsNothing);
    status = 200;
    await tester.tap(find.text('Try again'));
    await wait(tester, 1);
    expect(_Board.started, [_venue.office]);
    await close(tester);
  });

  testWidgets('a board that could not be read once waits only when it was the connection', (tester) async {
    fails = null;
    await open(tester, const KitchenModePage(), board: () => _Unread('The back office cannot be reached right now.'));
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.text('All caught up'), findsNothing);
    await wait(tester, 5);
    expect(_Board.started, ['again']);
    await close(tester);
    await open(tester, const KitchenModePage(), board: () => _Unread('This kitchen login has been turned off.'));
    expect(find.text('This kitchen login has been turned off.'), findsOneWidget);
    expect(find.text('Waiting for the connection'), findsNothing);
    _Board.started.clear();
    await tester.tap(find.text('Try again'));
    expect(_Board.started, ['again']);
    await close(tester);
  });

  testWidgets('a kitchen that runs reads its board again when the connection is back', (tester) async {
    fails = null;
    await open(tester, const KitchenModePage());
    expect(_Board.started, [_venue.office]);
    fails = lost;
    box.read(apiProvider).getJson('/x').ignore();
    await wait(tester, 1);
    expect(find.text('Trying to reconnect'), findsOneWidget);
    expect(find.text('The board stays as it is'), findsNothing, reason: 'no mode is chosen in this test, so it is an EPOS here');
    fails = null;
    await wait(tester, 4);
    expect(_Board.started, [_venue.office, 'again']);
    await close(tester);
  });

  testWidgets('a customer display waits the same way, and then shows its pairing code', (tester) async {
    await open(tester, const DisplayModePage(), size: const Size(1366, 1024));
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await wait(tester, 8);
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.textContaining('Selling'), findsNothing);
    fails = null;
    await wait(tester, 6);
    expect(find.text('Waiting for the connection'), findsNothing);
    await close(tester);
  });

  testWidgets('a card terminal waits, and carries on once it is heard', (tester) async {
    await open(tester, const TerminalModePage());
    await wait(tester, 8);
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.text('It carries on by itself.'), findsOneWidget);
    expect(find.text('Check again'), findsNothing);
    fails = null;
    await wait(tester, 4);
    expect(find.text('Waiting for the connection'), findsNothing);
    // Lost again with something to show: the page stays, and says it waits.
    fails = lost;
    await wait(tester, 4);
    expect(find.text('Card payments carry on when it is back.'), findsOneWidget);
    expect(find.byKey(const ValueKey('connection-bar')), findsOneWidget);
    expect(find.text('No connection'), findsNothing);
    await close(tester);
  });

  testWidgets('a card terminal the back office turns away says why, not that the connection is gone', (tester) async {
    fails = null;
    status = 403;
    await open(tester, const TerminalModePage());
    await wait(tester, 3);
    expect(find.text('Not ready'), findsOneWidget);
    expect(find.text('Removed from the venue'), findsOneWidget);
    expect(find.text('Waiting for the connection'), findsNothing);
    status = 200;
    await wait(tester, 3);
    expect(find.text('Removed from the venue'), findsNothing);
    await close(tester);
  });

  testWidgets('a card that could not be looked up is looked up when it is back', (tester) async {
    await open(tester, const Scaffold(body: MemberSheet()));
    tester.widget<CardReadView>(find.byType(CardReadView)).onRead('1234');
    await wait(tester, 1);
    expect(find.text('The card could not be looked up'), findsOneWidget);
    await wait(tester, 7);
    fails = null;
    status = 404;
    asked.clear();
    await wait(tester, 4);
    expect(find.text('The card could not be looked up'), findsNothing);
    expect(find.text('We do not know this card'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a page that could not load loads by itself when it is back', (tester) async {
    await open(tester, const CustomersPage());
    await wait(tester, 8);
    expect(box.read(connectionProvider).down, isTrue);
    asked.clear();
    await wait(tester, 6);
    expect(asked.toSet(), {'/health'}, reason: 'only the check while it is down');
    expect(find.textContaining('No connection to Vesopa'), findsOneWidget);
    fails = null;
    await wait(tester, 4);
    expect(asked, contains('/till/customers'));
    expect(find.textContaining('No connection to Vesopa'), findsNothing);
    await close(tester);
  });

  testWidgets('the till reads everything again and is online again by itself', (tester) async {
    await open(tester, const SizedBox());
    box.read(apiProvider).getJson('/x').ignore();
    await wait(tester, 8);
    expect(box.read(tapProvider).online, isFalse);
    asked.clear();
    fails = null;
    await wait(tester, 4);
    expect(box.read(tapProvider).online, isTrue);
    expect(asked, contains('/till/products'));
    await close(tester);
  });

  testWidgets('one menu read that got no answer does not stop selling', (tester) async {
    fails = null;
    await open(tester, const SizedBox());
    fails = lost;
    final reading = box.read(tapProvider.notifier).refresh();
    fails = null; // the very next request is answered
    await reading;
    await wait(tester, 2);
    expect(box.read(tapProvider).online, isTrue);
    await close(tester);
  });
}
