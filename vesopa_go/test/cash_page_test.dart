// Cash & stock as drawn on 2026-12-25 ("Drawer and today's log"): the figures
// from the back office or from this device, a blind cash-up, the pad, and that
// nothing is said to be filed that was not, or filed twice.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/drawer.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/cash_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../store_shots/shots.dart' show loadShotFonts;

const _manager = Clerk(id: 1, name: 'Meirion', pin: '1111');
const _staffKeys = '{"is_manager":false,"can_no_sale":true,"can_expense":true,"can_wastage":true,"can_x_report":false}';
const _clerk = Clerk(id: 2, name: 'Sian', pin: '2222', permissions: _staffKeys);
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);

class _Api extends TapApi {
  /// The drawer's answer: 200, or the status it fails with (0: no connection).
  int drawerSays = 200;
  final asked = <({String? terminal, int clerk})>[];
  final posts = <(String, Map<String, Object?>)>[];
  TapApiError? refuse;
  Completer<void>? hold;

  /// Takes the next post, but its answer never comes back.
  bool lose = false;
  bool floats = true;
  int cashback = 0;
  List<Object?> onShift = const [];
  List<Map<String, Object?>> moved = [
    {'id': 'e1', 'kind': 'paid_in', 'amount_minor': 2000, 'reason': 'Change from the bank', 'staff_name': 'Meirion', 'terminal': 'Main till', 'at': '2026-12-25T12:10:00Z'},
    {'id': 'e2', 'kind': 'wastage', 'amount_minor': 0, 'reason': 'Spilled', 'staff_name': 'Sian', 'terminal': 'Bar', 'at': '2026-12-25T11:10:00Z', 'what': '2 × Pint of Bitter'},
    {'id': 'e3', 'kind': 'something_new', 'at': '2026-12-25T11:00:00Z'},
  ];

  @override
  Future<Map<String, dynamic>> drawer({String? terminal, required int clerkId, required String pin}) async {
    asked.add((terminal: terminal, clerk: clerkId));
    if (drawerSays != 200) throw TapApiError(drawerSays, drawerSays == 0 ? 'No connection.' : 'Vesopa answered $drawerSays.');
    if (clerkId != 1) return {'since': '2026-12-25T00:00:00Z', 'figures': false, 'float_minor': null, 'events': moved, 'can_float': true};
    return {
      'since': '2026-12-25T00:00:00Z', 'figures': true, 'float_minor': 10000, 'cash_sales_minor': 123456, 'paid_in_minor': 2000, 'paid_out_minor': 450, //
      'cash_refunds_minor': 600, 'expected_minor': 134406, 'events': moved, 'can_float': true, 'cashback_minor': cashback,
    };
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => path == '/till/clock' ? {'open': onShift, 'today': const []} : throw const TapApiError(404, 'not faked');

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    if (hold != null) await hold!.future;
    if (refuse != null) throw refuse!;
    if (body['kind'] == 'float' && !floats) throw const TapApiError(400, 'That is not a kind of till event.');
    // As the back office does: the first of an id is kept, a second is dropped.
    if (path != '/till/clock' && !moved.any((m) => m['id'] == body['id'])) {
      moved = [
        {'id': body['id'], 'kind': body['kind'] ?? 'wastage', 'amount_minor': body['amount_minor'] ?? 0, 'reason': body['reason'], 'staff_name': body['staff_name'], 'terminal': body['terminal'], 'at': DateTime.now().toUtc().toIso8601String()},
        ...moved,
      ];
    }
    if (path == '/till/clock') onShift = onShift.isEmpty ? [{'staff_id': body['staff_id'], 'clocked_in_at': DateTime.now().toUtc().toIso8601String()}] : const [];
    if (lose) {
      lose = false;
      throw const TapApiError(0, 'No connection.');
    }
    return path == '/till/clock' ? {'state': onShift.isEmpty ? 'out' : 'in'} : {'ok': true};
  }
}

SaleRecord _cashSale(int minor, {DateTime? at, List<Refund> refunds = const []}) => SaleRecord(
      id: 's$minor', number: 1, at: at ?? DateTime.now(), clerk: 'Sian', lines: const [], subtotalMinor: minor, discountMinor: 0, totalMinor: minor, //
      payments: [Paid(kind: 'cash', amountMinor: minor)], refunds: refunds,
    );

void main() {
  // Real letters: the test font's are twice as wide, and would overflow alone.
  setUpAll(loadShotFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    Journal.persist = false;
  });
  tearDown(() => setMoneyCurrency('GBP'));

  Future<(_Api, ProviderContainer)> open(WidgetTester tester, {_Api? fake, Clerk clerk = _manager, Size size = const Size(1080, 754), double text = 1, Brightness b = Brightness.dark}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final api = fake ?? _Api();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad(const {
      'config': {},
      'staff': [
        {'id': 1, 'name': 'Meirion', 'pin': '1111'},
        {'id': 2, 'name': 'Sian', 'pin': '2222', 'perms': _staffKeys},
      ],
      'products': [
        {'pluid': 7, 'product_name': 'Pint of Bitter', 'price': '5.20', 'department_name': 'Drinks'},
        {'pluid': 8, 'product_name': 'Welsh cakes', 'price': '3.20', 'department_name': 'Food'},
      ],
    }, venue: _venue, clerk: clerk);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    box.read(journalProvider.notifier).state = JournalState(loaded: true, sales: [
      _cashSale(3000, refunds: [Refund(id: 'r1', amountMinor: 500, kind: 'cash', reason: 'Cold', by: 'Meirion', at: DateTime.now())]),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(theme: Tp.theme(b), home: const Scaffold(body: CashPage())),
    ));
    await tester.pumpAndSettle();
    return (api, box);
  }

  Future<void> press(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;

  group('The figures', () {
    test('from this device: a float replaces the last, and End of day starts again', () {
      // A share of today rather than minutes ago, which just after midnight is
      // yesterday and rightly not counted.
      final now = DateTime.now(), today = now.difference(DateTime(now.year, now.month, now.day));
      DateTime ago(int minutes) => now.subtract(today * (minutes / 1440));
      DrawerEvent move(DrawerKind k, int minor, int minutesAgo) => DrawerEvent(id: '$k$minutesAgo', kind: k, at: ago(minutesAgo), amountMinor: minor);
      final moves = [move(DrawerKind.float, 10000, 5), move(DrawerKind.paidOut, 450, 10), move(DrawerKind.paidIn, 2000, 20), move(DrawerKind.float, 5000, 300)];
      final day = DrawerDay.here(JournalState(sales: [_cashSale(3000)]), moves);
      expect((day.floatMinor, day.paidInMinor, day.paidOutMinor, day.expectedMinor), (10000, 2000, 450, 14550));
      expect([for (final e in day.events) e.kind], [DrawerKind.float, DrawerKind.paidOut, DrawerKind.paidIn, DrawerKind.float]);
      final z = ZSummary(number: 1, from: now, to: ago(7), sales: 1, netMinor: 0, cashMinor: 0, cardMinor: 0, refundsMinor: 0, by: '');
      expect(DrawerDay.here(JournalState(zs: [z]), moves).expectedMinor, 10000);
    });

    test('whose shift is open', () {
      expect(shiftOf(const {}, 1), isNull);
      expect(shiftOf(const {'open': []}, 1)!.on, isFalse);
      expect(shiftOf(const {'open': [{'staff_id': 1, 'clocked_in_at': '2026-12-25T09:00:00Z'}]}, 1)!.on, isTrue);
    });

    testWidgets('an iPad set up as an iPhone is an iPad in the log of every till', (tester) async {
      final (api, _) = await open(tester);
      api.moved = [
        {'id': 'b', 'kind': 'no_sale', 'staff_name': 'Sian', 'terminal': 'iPhone (Vesopa Go) 51B0', 'terminal_label': 'iPad (Vesopa Go) 51B0', 'at': '2026-12-25T12:00:00Z'},
      ];
      await press(tester, 'drawer-which');
      await press(tester, 'drawer-all');
      expect(find.text('Sian · iPad (Vesopa Go) 51B0'), findsOneWidget);
      expect(find.textContaining('iPhone'), findsNothing);
    });

    testWidgets('the back office says what is there, by device or every till', (tester) async {
      final (api, _) = await open(tester);
      expect(text(tester, 'drawer-expected'), '£1,344.06');
      expect(find.text('-£4.50'), findsOneWidget);
      expect(find.text('+£20.00'), findsOneWidget);
      expect(find.text('Change from the bank · Meirion'), findsOneWidget);
      expect(find.text('2 × Pint of Bitter · Spilled · Sian'), findsOneWidget);
      expect(find.byKey(const ValueKey('drawer-note')), findsNothing);
      expect(api.asked.single.terminal, isNotNull);
      await press(tester, 'drawer-which');
      await press(tester, 'drawer-all');
      expect(api.asked.last.terminal, isNull);
      expect(find.text('Change from the bank · Meirion · Main till'), findsOneWidget);
      await press(tester, 'log-wastage');
      expect(find.byKey(const ValueKey('move-e1')), findsNothing);
      expect(find.byKey(const ValueKey('move-e2')), findsOneWidget);
      // Asked again by itself.
      final n = api.asked.length;
      await tester.pump(const Duration(seconds: 31));
      expect(api.asked.length, n + 1);
    });

    testWidgets('a clerk counts it blind until a manager shows it', (tester) async {
      final (api, _) = await open(tester, clerk: _clerk);
      expect(find.byKey(const ValueKey('drawer-expected')), findsNothing);
      expect(find.text('A manager can see what should be in the drawer.'), findsOneWidget);
      expect(find.byKey(const ValueKey('move-e1')), findsOneWidget);
      await press(tester, 'drawer-show');
      await tester.enterText(find.byKey(const ValueKey('drawer-pin')), '2222');
      await press(tester, 'drawer-pin-ok');
      expect(find.text('That PIN cannot read an X report'), findsOneWidget);
      await press(tester, 'drawer-show');
      await tester.enterText(find.byKey(const ValueKey('drawer-pin')), '1111');
      await press(tester, 'drawer-pin-ok');
      expect(api.asked.last.clerk, 1);
      expect(text(tester, 'drawer-expected'), '£1,344.06');
      await press(tester, 'drawer-hide');
      expect(find.byKey(const ValueKey('drawer-expected')), findsNothing);
    });

    for (final (status, note) in [(404, 'Only this device is counted here.'), (0, 'No connection: only this device is counted here.')]) {
      testWidgets('a back office that answers $status leaves this device\'s own', (tester) async {
        await open(tester, fake: _Api()..drawerSays = status);
        expect(text(tester, 'drawer-expected'), '£25.00');
        expect(text(tester, 'drawer-note'), note);
        expect(find.byKey(const ValueKey('move-r1')), findsOneWidget);
        await press(tester, 'cash-paid-in');
        await press(tester, 'quick-20');
        await press(tester, 'reason-Float top-up');
        await press(tester, 'cash-file');
        expect(text(tester, 'drawer-expected'), '£45.00');
      });
    }

    testWidgets('the last figures stay when the connection goes', (tester) async {
      final api = _Api();
      await open(tester, fake: api);
      api.drawerSays = 0;
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(text(tester, 'drawer-expected'), '£1,344.06');
      expect(text(tester, 'drawer-note'), startsWith('No connection: this is how it was at '));
    });
  });

  group('The keys', () {
    testWidgets('paid out: an amount and why, then filed once', (tester) async {
      final api = _Api();
      await open(tester, fake: api);
      await press(tester, 'cash-paid-out');
      bool can() => tester.widget<FilledButton>(find.descendant(of: find.byKey(const ValueKey('cash-file')), matching: find.byType(FilledButton))).onPressed != null;
      for (final k in ['4', '5', '0']) {
        await press(tester, 'pad-$k');
      }
      expect(text(tester, 'cash-amount'), '£4.50');
      expect(can(), isFalse, reason: 'not without a reason');
      await press(tester, 'reason-other');
      expect(can(), isFalse, reason: 'nor without its words');
      await tester.enterText(find.byKey(const ValueKey('reason-words')), 'Bin bags');
      await tester.pumpAndSettle();
      expect(can(), isTrue);
      await press(tester, 'reason-Milk');
      api.hold = Completer();
      await tester.tap(find.byKey(const ValueKey('cash-file')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cash-file')), warnIfMissed: false);
      await tester.pump();
      api.hold!.complete();
      await tester.pumpAndSettle();
      expect(api.posts.length, 1);
      final (path, body) = api.posts.single;
      expect((path, body['kind'], body['amount_minor'], body['reason'], body['staff_name']), ('/till/events', 'expense', 450, 'Milk', 'Meirion'));
      expect(find.text('£4.50 paid out: Milk'), findsOneWidget);
      expect(find.byKey(const ValueKey('cash-file')), findsNothing);
    });

    testWidgets('a refused one says so and is not called paid; again is the same one', (tester) async {
      final api = _Api()..refuse = const TapApiError(500, 'Vesopa answered 500.');
      await open(tester, fake: api);
      await press(tester, 'cash-paid-in');
      await press(tester, 'quick-5');
      await press(tester, 'reason-Change from the bank');
      await press(tester, 'cash-file');
      expect(find.text('Not filed. Vesopa answered 500.'), findsOneWidget);
      expect(find.textContaining('paid in:'), findsNothing);
      api.refuse = null;
      await press(tester, 'cash-file');
      expect(find.text('£5.00 paid in: Change from the bank'), findsOneWidget);
      expect({for (final (_, b) in api.posts) b['id']}.length, 1);
    });

    testWidgets('a float, also beside a back office that does not know it', (tester) async {
      final api = _Api();
      await open(tester, fake: api);
      await press(tester, 'cash-float');
      await press(tester, 'quick-100');
      await press(tester, 'cash-file');
      expect((api.posts.single.$2['kind'], api.posts.single.$2['amount_minor']), ('float', 10000));
      expect(find.text('Float set to £100.00'), findsOneWidget);
    });

    testWidgets('an older back office refuses the word float: this device keeps it', (tester) async {
      final api = _Api()
        ..drawerSays = 404
        ..floats = false;
      await open(tester, fake: api);
      await press(tester, 'cash-float');
      await press(tester, 'quick-50');
      await press(tester, 'cash-file');
      expect(text(tester, 'drawer-expected'), '£75.00');
      expect(find.text('Float set to £50.00 on this device only. Your back office does not keep floats yet.'), findsOneWidget);
    });

    testWidgets('no sale that was not filed says so', (tester) async {
      final api = _Api()..refuse = const TapApiError(0, 'No connection.');
      await open(tester, fake: api);
      await press(tester, 'cash-no-sale');
      expect(find.text('Not filed. No connection.'), findsOneWidget);
      expect(find.textContaining('No sale filed'), findsNothing);
    });

    testWidgets('wastage by name, how many and why', (tester) async {
      final (api, _) = await open(tester);
      await press(tester, 'cash-wastage');
      await tester.enterText(find.byKey(const ValueKey('waste-search')), 'bitter');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('waste-plu8')), findsNothing);
      await press(tester, 'waste-plu7');
      await press(tester, 'waste-more');
      await press(tester, 'reason-Dropped');
      await press(tester, 'waste-file');
      final (path, body) = api.posts.single;
      expect((path, body['plu_id'], body['quantity'], body['reason']), ('/till/wastage', 7, 2, 'Dropped'));
      expect(find.text('2 Pint of Bitter written off (Dropped)'), findsOneWidget);
    });

    testWidgets('the clock says which way it goes', (tester) async {
      final api = _Api()..onShift = [{'staff_id': 1, 'clocked_in_at': '2026-12-25T09:00:00Z'}];
      await open(tester, fake: api);
      expect(find.text('Clock out'), findsOneWidget);
      expect(find.textContaining('Since '), findsOneWidget);
    });

    testWidgets('in taka the sign is the venue\'s', (tester) async {
      await open(tester);
      setMoneyCurrency('BDT');
      await press(tester, 'cash-paid-out');
      await press(tester, 'quick-5');
      expect(text(tester, 'cash-amount'), '৳5.00');
      expect(find.text('৳10'), findsOneWidget);
    });
  });

  group('Tried to break', () {
    testWidgets('a lost answer, then another amount: neither dropped nor filed twice', (tester) async {
      final api = _Api()..lose = true;
      await open(tester, fake: api);
      await press(tester, 'cash-paid-out');
      await press(tester, 'quick-5');
      await press(tester, 'reason-Milk');
      await press(tester, 'cash-file');
      expect(find.text('Not filed. No connection.'), findsOneWidget);
      // It did arrive. £10 under the same id would be dropped and called paid.
      await press(tester, 'quick-10');
      await press(tester, 'cash-file');
      expect(find.textContaining('£10.00 paid out'), findsNothing);
      expect(find.textContaining('The first one was filed after all'), findsOneWidget);
      expect(api.posts.length, 1);
    });

    testWidgets('the same for wastage, and with no connection nothing more is sent', (tester) async {
      final api = _Api()..lose = true;
      await open(tester, fake: api);
      await press(tester, 'cash-wastage');
      await press(tester, 'waste-plu7');
      await press(tester, 'reason-Dropped');
      await press(tester, 'waste-file');
      await press(tester, 'waste-more');
      api.drawerSays = 0;
      await press(tester, 'waste-file');
      expect(api.posts.length, 1);
      expect(find.text('Not filed. No connection.'), findsOneWidget);
      api.drawerSays = 200;
      await press(tester, 'waste-file');
      expect(api.posts.length, 1);
      expect(find.textContaining('The first one was filed after all'), findsOneWidget);
    });

    testWidgets('a refused one, then another amount, is that amount', (tester) async {
      final api = _Api()..refuse = const TapApiError(500, 'Vesopa answered 500.');
      await open(tester, fake: api);
      await press(tester, 'cash-paid-out');
      await press(tester, 'quick-5');
      await press(tester, 'reason-Milk');
      await press(tester, 'cash-file');
      api.refuse = null;
      await press(tester, 'quick-10');
      await press(tester, 'cash-file');
      expect(find.text('£10.00 paid out: Milk'), findsOneWidget);
      expect(api.moved.first['amount_minor'], 1000);
    });

    testWidgets('it cannot be put away or changed while it files', (tester) async {
      for (final size in const [Size(1080, 754), Size(390, 788)]) {
        final api = _Api()..hold = Completer();
        await open(tester, fake: api, size: size);
        await press(tester, 'cash-paid-in');
        await press(tester, 'quick-5');
        await press(tester, 'reason-Float top-up');
        await tester.ensureVisible(find.byKey(const ValueKey('cash-file')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('cash-file')));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
        await tester.tapAt(const Offset(5, 5));
        await tester.pump(const Duration(milliseconds: 600));
        expect(text(tester, 'cash-amount'), '£5.00');
        expect(find.byKey(const ValueKey('cash-file')), findsOneWidget);
        await tester.tap(find.byTooltip('Close'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(const ValueKey('cash-file')), findsOneWidget);
        api.hold!.complete();
        await tester.pumpAndSettle();
        expect(find.text('£5.00 paid in: Float top-up'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('leaving the page does not lose what was being filed', (tester) async {
      final api = _Api()..hold = Completer();
      final (_, box) = await open(tester, fake: api);
      await tester.tap(find.byKey(const ValueKey('cash-no-sale')));
      await tester.pumpWidget(UncontrolledProviderScope(container: box, child: const MaterialApp(home: Scaffold())));
      await tester.pump(const Duration(seconds: 4));
      api.hold!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect([for (final (_, b) in api.posts) b['kind']], ['no_sale']);
      expect(box.read(drawerMovesProvider).length, 1);
      final n = api.asked.length;
      await tester.pump(const Duration(seconds: 65));
      expect(api.asked.length, n, reason: 'the timer goes with the page');
    });

    testWidgets('a back office that refuses who is asking shows no figures at all', (tester) async {
      await open(tester, fake: _Api()..drawerSays = 403);
      expect(find.byKey(const ValueKey('drawer-expected')), findsNothing);
    });

    testWidgets('a clerk sees none of this device\'s figures either', (tester) async {
      await open(tester, fake: _Api()..drawerSays = 404, clerk: _clerk);
      expect(find.byKey(const ValueKey('drawer-expected')), findsNothing);
      expect(find.text('Cash sales'), findsNothing);
    });

    test('this device\'s own is today\'s: not yesterday\'s, and with a refund of an older sale', () {
      final now = DateTime.now(), before = now.subtract(const Duration(days: 1, hours: 1));
      Refund back(String id, DateTime at) => Refund(id: id, amountMinor: 700, kind: 'cash', reason: '', by: '', at: at);
      final day = DrawerDay.here(
        JournalState(
          sales: [_cashSale(3000), _cashSale(9900, at: before, refunds: [back('old', before)])],
          given: {'elsewhere': [back('g', now), back('g', now)], 'older': [back('o', before)]},
        ),
        [DrawerEvent(id: 'y', kind: DrawerKind.paidIn, at: before, amountMinor: 2000)],
      );
      expect((day.cashSalesMinor, day.cashRefundsMinor, day.paidInMinor, day.expectedMinor), (3000, 700, 0, 2300));
      expect([for (final e in day.events) e.id], ['g']);
    });

    testWidgets('a card refund is not money out of the drawer, and cashback is said', (tester) async {
      final api = _Api()
        ..cashback = 1000
        ..moved = [
          {'id': 'c1', 'kind': 'refund', 'amount_minor': 800, 'reason': 'Cold', 'at': '2026-12-25T12:10:00Z', 'cash_minor': 0},
          {'id': 'c2', 'kind': 'refund', 'amount_minor': 600, 'reason': 'Cold', 'at': '2026-12-25T12:00:00Z', 'cash_minor': 600},
        ];
      await open(tester, fake: api);
      expect(find.text('£8.00'), findsOneWidget);
      expect(find.text('Cold · Not cash'), findsOneWidget);
      expect(find.text('Cashback'), findsOneWidget);
      expect(find.text('-£10.00'), findsOneWidget);
      await press(tester, 'log-cash');
      expect(find.byKey(const ValueKey('move-c1')), findsNothing);
      expect(find.byKey(const ValueKey('move-c2')), findsOneWidget);
    });

    testWidgets('clock out does not clock in, after a lost answer or at another till', (tester) async {
      final api = _Api()
        ..onShift = [{'staff_id': 1, 'clocked_in_at': '2026-12-25T09:00:00Z'}]
        ..lose = true;
      await open(tester, fake: api);
      await press(tester, 'cash-clock');
      expect(api.onShift, isEmpty);
      await press(tester, 'cash-clock');
      expect(api.onShift, isEmpty, reason: 'the key said Clock out');
      expect(find.text('Clock in'), findsOneWidget);
    });

    testWidgets('the pad stops at 99,999.99 and nothing is not an amount', (tester) async {
      await open(tester);
      await press(tester, 'cash-paid-out');
      await press(tester, 'reason-Milk');
      bool can() => tester.widget<FilledButton>(find.descendant(of: find.byKey(const ValueKey('cash-file')), matching: find.byType(FilledButton))).onPressed != null;
      expect(can(), isFalse);
      for (var i = 0; i < 9; i++) {
        await press(tester, 'pad-9');
      }
      expect(text(tester, 'cash-amount'), '£99,999.99');
    });

    for (final key in ['cash-paid-out', 'cash-paid-in', 'cash-float', 'cash-wastage', 'cash-no-sale']) {
      testWidgets('$key asks for a manager from somebody who may not', (tester) async {
        final (api, _) = await open(tester, clerk: const Clerk(id: 3, name: 'New', pin: '3333', permissions: '{"is_manager":false}'));
        await press(tester, key);
        await tester.enterText(find.byType(TextField), '3333');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.textContaining('That PIN cannot'), findsOneWidget);
        expect(api.posts, isEmpty);
        expect(find.byTooltip('Close'), findsNothing);
      });
    }
  });

  group('With the keyboard up', () {
    for (final (name, size, up) in const [('iPad', Size(1080, 754), 400.0), ('phone', Size(390, 788), 336.0), ('small phone', Size(320, 560), 253.0), ('phone lying down', Size(844, 340), 200.0)]) {
      for (final letters in [1.0, 2.0]) {
        testWidgets('$name, letters $letters', (tester) async {
          await open(tester, size: size, text: letters);
          await press(tester, 'cash-paid-out');
          await press(tester, 'reason-other');
          tester.view.viewInsets = FakeViewPadding(bottom: up);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.byKey(const ValueKey('cash-file')));
          await tester.pumpAndSettle();
          expect(tester.getRect(find.byKey(const ValueKey('cash-file'))).bottom, lessThanOrEqualTo(size.height - up));
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          await press(tester, 'cash-wastage');
          tester.view.viewInsets = FakeViewPadding(bottom: up);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.enterText(find.byKey(const ValueKey('waste-search')), 'bitter');
          await tester.pumpAndSettle();
          // Enough of the first one to read and to press.
          expect(tester.getRect(find.byKey(const ValueKey('waste-plu7'))).top + 30, lessThan(size.height - up));
        });
      }
    }
  });

  group('Every size', () {
    for (final (name, size) in const [('iPad', Size(1080, 754)), ('iPad upright', Size(810, 1024)), ('phone', Size(390, 788)), ('small phone', Size(320, 560)), ('phone lying down', Size(844, 340))]) {
      for (final letters in [1.0, 2.0]) {
        for (final b in Brightness.values) {
          testWidgets('$name, letters $letters, ${b.name}', (tester) async {
            await open(tester, size: size, text: letters, b: b);
            expect(tester.takeException(), isNull);
            for (final key in ['cash-paid-out', 'cash-float', 'cash-wastage']) {
              await press(tester, key);
              expect(tester.takeException(), isNull, reason: key);
              if (key == 'cash-paid-out') await press(tester, 'reason-other');
              if (key == 'cash-wastage') await press(tester, 'waste-plu7');
              expect(tester.takeException(), isNull, reason: key);
              await tester.ensureVisible(find.byTooltip('Close'));
              await tester.pumpAndSettle();
              await tester.tap(find.byTooltip('Close'));
              await tester.pumpAndSettle();
            }
          });
        }
      }
    }
  });
}
