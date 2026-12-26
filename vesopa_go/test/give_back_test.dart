// A payment given back off a bill that is still open (2026-12-26): a table pays
// 20 of 60 by card, then wants to pay it all in cash. It comes off the bill only
// when the money is certain to have gone back, once, and is in no takings.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/drawer.dart';
import 'package:vesopa_go/counter/data/give_back.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/counter/ui/pay_page.dart';
import 'package:vesopa_go/counter/ui/quick_sale_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/demo_venue.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/own_bills.dart';
import 'package:vesopa_go/data/payloads.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/ui/pages/bill.dart';
import 'package:vesopa_go/ui/pages/give_back_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';

const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
const _sam = Clerk(id: 1, name: 'Sam', pin: '1111', permissions: demoManagerKeys);
const _alex = Clerk(id: 2, name: 'Alex', pin: '2222', group: 'Floor', permissions: demoStaffKeys);
const _card = '3f2b8a10-1111-4222-8333-444455556666';
const _stripe = 'pi_3Qabcdefgh1234';

/// The back office with the venue's card machine, as this test plays it.
class _Api extends TapApi {
  final asked = <String>[];
  final posts = <(String, Map<String, Object?>)>[];
  int saved = 0;

  /// What the back office has of the card payment.
  Map<String, dynamic> payment_ = {'state': 'paid', 'refunded_minor': 0, 'intent_id': 'pi_dojo'};

  /// Waited for before a payment is looked up.
  Completer<void>? look;

  /// Thrown for a refund, or waited for before it is answered.
  TapApiError? no;
  Completer<void>? wait;
  Map<String, dynamic> says = const {};

  /// Where the refund on the card machine has got to; null: it never came.
  String? machine = 'waiting';

  @override
  Future<Map<String, dynamic>> payment(String id) async {
    await look?.future;
    return payment_;
  }

  @override
  Future<Map<String, dynamic>> giveBack(String id, {required int amountMinor, required String approvedBy, required String reason}) async {
    asked.add('$id $amountMinor $approvedBy $reason');
    await wait?.future;
    if (no != null) throw no!;
    return says;
  }

  @override
  Future<Map<String, dynamic>> giftCardBack(String orderId, {required int amountMinor, required String clerk, required String reason}) async {
    asked.add('gift $orderId $amountMinor');
    if (no != null) throw no!;
    return const {};
  }

  @override
  Future<Map<String, dynamic>> machineRefund(String id) async {
    asked.add('machine');
    if (machine == null) throw const TapApiError(404, 'No such refund.');
    return {'id': id, 'state': machine};
  }

  @override
  Future<Map<String, dynamic>> openBills({int since = 0}) async => const {'rev': 1, 'bills': <dynamic>[], 'removed': <dynamic>[]};
  @override
  Future<Map<String, dynamic>> saveBill(Map<String, Object?> bill) async {
    saved++;
    return const {};
  }

  @override
  Future<void> retireBill(String id, {String reason = 'settled'}) async {}
  @override
  Future<List<String>> reasons(String action) async => const ['Paying another way', 'Wrong amount'];
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    return const {};
  }
}

Tender _paid(String kind, {int amount = 2000, int tip = 0, String? ref, Map<String, int> items = const {}, GivingBack? back}) =>
    Tender(id: ref ?? kind, amountMinor: amount, tipMinor: tip, kind: kind, at: DateTime.now(), clerk: 'Alex', reference: ref, items: items, back: back);

Bill _bill(List<Tender> tenders, {String? held, List<BillLine>? lines}) => Bill(
      id: 'b1',
      name: 'Table 4',
      tableId: 't4',
      tableNumber: 4,
      clerk: 'Alex',
      heldBy: held,
      openedAt: DateTime.now(),
      lines: lines ?? const [BillLine(id: 'l1', product: Product(id: 'p', name: 'Sirloin', priceMinor: 2000, category: 'c'), quantity: 3)],
      tenders: tenders,
    );

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  late ProviderContainer box;
  Bill? bill() => box.read(tapProvider).bills['b1'];
  GiveBack giving() => box.read(giveBackProvider);

  _Api load(Bill b, {Clerk clerk = _sam, _Api? from}) {
    final api = from ?? _Api();
    box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api), paymentsProvider.overrideWithValue(DojoCardMachine(api))]);
    addTearDown(box.dispose);
    final session = box.read(tapProvider.notifier)..debugLoad(const {'config': <String, dynamic>{}}, venue: _venue, clerk: clerk);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    session.state = box.read(tapProvider).copyWith(staff: const [_sam, _alex], bills: {b.id: b});
    return api;
  }

  Future<PaymentOutcome?> noMachine(GivingBack back) async => fail('not on the card machine');
  Future<BackEnd?> give(Tender t, BackWay way, {Future<PaymentOutcome?> Function(GivingBack back)? machine}) =>
      giving().give('b1', t, way: way, reason: 'Paying another way', by: 'Sam', onMachine: machine ?? noMachine);

  /// The one line about it, in the void log.
  Map<String, Object?> log(_Api api) => api.posts.singleWhere((p) => p.$1 == '/till/voids').$2;

  group('What goes back', () {
    test('a card payment, to its card, with its tip', () async {
      final t = _paid('machine', tip: 250, ref: _card);
      final api = load(_bill([t]));
      expect((await give(t, BackWay.card))!.given, isTrue);
      expect(api.asked, ['$_card 2250 Sam Paying another way'], reason: 'the tip goes back too');
      expect(bill()!.tenders, isEmpty);
      expect(bill()!.dueMinor, 6000);
      expect(api.saved, 1, reason: 'the other devices see the bill');
      await pumpEventQueue();
      // Who and why, and no money: it was no sale, and nothing came off a bill.
      expect(api.posts.map((p) => p.$1), ['/till/voids'], reason: 'no refund for the Z: the reports never had this payment');
      expect(log(api), allOf(containsPair('amount_minor', 0), containsPair('reason', 'Payment given back: Paying another way'),
          containsPair('items', 'Card £22.50 (approved by Sam)'), containsPair('order_id', 'b1')));
    });

    test('then paid in cash, the sale is all cash and says what happened', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]));
      await give(t, BackWay.card);
      final closing = _bill(const []).copyWith(voids: bill()!.voids, tenders: [_paid('cash', amount: 6000)]);
      final sale = salePayload(closing, office: _venue.office, terminal: 'x');
      expect([for (final p in sale['payments']! as List) '${(p as Map)['method']} ${p['amount_minor']}'], ['cash 6000']);
      expect(sale['notes'], 'Payment given back: Card £20.00 (Paying another way). By Sam, approved by Sam');
      box.read(tapProvider.notifier).addTender('b1', _paid('cash', amount: 6000));
      await pumpEventQueue();
      expect(api.posts.where((p) => p.$1 == '/till/events'), isEmpty);
    });

    test('cash, from the drawer: what the drawer should hold does not change', () async {
      final t = _paid('cash');
      final api = load(_bill([t, _paid('machine', amount: 1000, ref: _card)]));
      int drawer() => DrawerDay.here(box.read(journalProvider), box.read(drawerMovesProvider)).expectedMinor;
      final before = drawer();
      expect((await give(t, BackWay.cash))!.given, isTrue);
      expect(bill()!.paidMinor, 1000);
      expect(drawer(), before, reason: 'the part payment was never counted');
      await pumpEventQueue();
      expect(api.asked, isEmpty);
      expect(log(api)['items'], 'Cash £20.00 (approved by Sam)');
      expect((log(api)['amount_minor'], log(api)['given_back_minor']), (0, 2000));
      expect(api.posts.where((p) => p.$1 == '/till/events'), isEmpty);
    });

    test('of a bill split by item, those items are to pay again', () async {
      const lines = [
        BillLine(id: 'l1', product: Product(id: 'p', name: 'Sirloin', priceMinor: 2000, category: 'c'), quantity: 2),
        BillLine(id: 'l2', product: Product(id: 'q', name: 'Lager', priceMinor: 500, category: 'c'), quantity: 4),
      ];
      load(_bill(const [], lines: lines));
      final session = box.read(tapProvider.notifier);
      session.addTender('b1', _paid('machine', ref: _card), items: {'l1': 1});
      session.addTender('b1', _paid('cash', amount: 1000), items: {'l2': 2});
      session.addTender('b1', _paid('tap', amount: 500, ref: _stripe), items: {'l2': 1});
      expect([for (final l in bill()!.lines) l.paidQuantity], [1, 3]);
      // As it is kept on the device, and read again.
      final kept = billFromJson(jsonDecode(jsonEncode(billToJson(bill()!))) as Map<String, dynamic>);
      expect([for (final t in kept.tenders) t.items], [{'l1': 1}, {'l2': 2}, {'l2': 1}]);
      await give(bill()!.tenders[1], BackWay.cash);
      expect([for (final l in bill()!.lines) l.paidQuantity], [1, 1]);
      await give(bill()!.tenders[0], BackWay.card);
      expect([for (final l in bill()!.lines) l.paidQuantity], [0, 1]);
      expect(bill()!.dueMinor, 5500);
    });

    test('of a split paid before Go kept the items, all is to pay again once nothing is paid', () async {
      final t = _paid('cash');
      load(_bill([t], lines: const [BillLine(id: 'l1', product: Product(id: 'p', name: 'Sirloin', priceMinor: 2000, category: 'c'), quantity: 3, paidQuantity: 1)]));
      await give(t, BackWay.cash);
      expect(bill()!.lines.single.paidQuantity, 0);
    });

    test('a gift card gets it back; points, a deposit and a QR payment with no machine say why not', () async {
      final t = _paid('giftcard', ref: 'giftcard');
      final api = load(_bill([t]));
      expect(backWays(bill()!, t, machine: true).ways, [BackWay.giftCard]);
      await give(t, BackWay.giftCard);
      expect(api.asked, ['gift b1 2000']);
      expect(bill()!.tenders, isEmpty);
      ({List<BackWay> ways, String why}) can(Tender t, {bool machine = true, List<Tender> more = const []}) => backWays(_bill([t, ...more]), t, machine: machine);
      expect(can(t, more: [_paid('giftcard')]).ways, isEmpty, reason: 'nobody can say which card it was');
      for (final (t, machine) in [(_paid('points'), true), (_paid('deposit'), true), (_paid('qr', ref: 'qr:1'), false), (_paid('machine', ref: 'pocket:1'), true)]) {
        expect(can(t, machine: machine).ways, isEmpty);
        expect(can(t, machine: machine).why, isNotEmpty);
      }
      expect(can(_paid('qr', ref: 'qr:1')).ways, [BackWay.machine]);
      expect(can(_paid('tap', ref: 'test:1')).ways, [BackWay.test]);
      expect(can(_paid('machine', ref: 'manual:1')).ways, [BackWay.byHand]);
      expect(can(_paid('tap', ref: _stripe), machine: false).ways, [BackWay.card]);
      expect(can(_paid('machine', ref: _card)).ways, [BackWay.card, BackWay.machine], reason: 'never as cash: the drawer would be out by it');
    });
  });

  group('Only when it is certain', () {
    test('refused: the payment stays, and it can be tried again', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]))..no = const TapApiError(502, 'Dojo refused the refund: Not today', {'started': false});
      final end = await give(t, BackWay.card);
      expect((end!.given, end.message), (false, 'Dojo refused the refund: Not today'));
      expect((bill()!.paidMinor, bill()!.tenders.single.back, api.posts.length), (2000, null, 0));
      api.no = null;
      expect((await give(t, BackWay.card))!.given, isTrue);
    });

    test('no answer: it stays, is not asked for as a new one, and a check settles it', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]))..no = const TapApiError(0, 'No connection');
      expect((await give(t, BackWay.card))!.given, isNull);
      expect(bill()!.paidMinor, 2000);
      expect(bill()!.tenders.single.back!.by, 'Sam');
      expect(await give(t, BackWay.card), isNull, reason: 'checked first');
      expect(api.asked, hasLength(1));
      // A "no" now says nothing of the first message.
      api.no = const TapApiError(502, 'Dojo refused the refund: Already done', {'started': false});
      final again = await giving().check('b1', t);
      expect((again.given, again.message), (null, 'Dojo refused the refund: Already done'));
      expect(bill()!.paidMinor, 2000);
      // The back office has heard by now that it all went back: not asked again.
      api.payment_ = {'state': 'refunded', 'refunded_minor': 2000};
      expect((await giving().check('b1', t, ask: false)).given, isTrue);
      expect(api.asked, hasLength(2));
      expect(bill()!.tenders, isEmpty);
      await pumpEventQueue();
      expect(log(api)['items'], 'Card £20.00 (approved by Sam)', reason: 'once');
    });

    test('Stripe is asked for the same refund, and its "already refunded" settles it', () async {
      final t = _paid('tap', ref: _stripe);
      final api = load(_bill([t]))..no = const TapApiError(502, 'Stripe is down');
      expect((await give(t, BackWay.card))!.given, isNull);
      expect((await giving().check('b1', t, ask: false)).given, isNull, reason: 'opening the bill only looks');
      expect(api.asked, hasLength(1));
      api.no = const TapApiError(400, 'Charge has already been refunded.', {'code': 'charge_already_refunded'});
      expect((await giving().check('b1', t)).given, isTrue);
      expect(api.asked.toSet(), hasLength(1));
      expect(bill()!.tenders, isEmpty);
    });

    test('one the card company is still working on is not given back yet', () async {
      final t = _paid('machine', ref: 'teya:gw1');
      load(_bill([t])).says = const {'ok': true, 'status': 'PENDING'};
      expect((await give(t, BackWay.card))!.given, isNull);
      expect(bill()!.paidMinor, 2000);
    });

    test('given back on another device already: off the bill, and no more asked', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]))..payment_ = {'state': 'refunded', 'refunded_minor': 2000};
      expect((await give(t, BackWay.card))!.given, isTrue);
      expect([...api.asked, ...bill()!.tenders], isEmpty);
    });

    test('part of it back already: not all of it again', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]))..payment_ = {'state': 'paid', 'refunded_minor': 500};
      expect((await give(t, BackWay.card))!.message, contains('£5.00'));
      expect((api.asked.length, bill()!.paidMinor), (0, 2000));
    });

    test('pressed twice, it goes back once', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]))..wait = Completer();
      final first = give(t, BackWay.card);
      final second = give(t, BackWay.card);
      await pumpEventQueue();
      expect((await giving().check('b1', t)).given, isNull);
      api.wait!.complete();
      expect(await second, isNull);
      expect((await first)!.given, isTrue);
      expect(await give(t, BackWay.card), isNull);
      expect(api.asked, hasLength(1));
      await pumpEventQueue();
      expect(log(api), isNotEmpty);
    });

    test('Go closed in the middle: it is on the device, and found again', () async {
      final t = _paid('machine', ref: _card);
      final api = _Api()..wait = Completer();
      load(_bill([t]), from: api);
      unawaited(give(t, BackWay.card));
      await pumpEventQueue();
      expect(api.asked, hasLength(1));
      final kept = billFromJson(jsonDecode(jsonEncode(billToJson(bill()!))) as Map<String, dynamic>);
      expect((kept.tenders.single.back!.by, kept.tenders.single.back!.reason, kept.paidMinor), ('Sam', 'Paying another way', 2000));
      // Go is opened again, and the refund went through meanwhile.
      load(kept, from: _Api()..payment_ = {'state': 'refunded', 'refunded_minor': 2000});
      expect((await giving().check('b1', kept.tenders.single, ask: false)).given, isTrue);
      expect(bill()!.dueMinor, 6000);
    });

    test('on the card machine, by the id it was asked for with', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]));
      GivingBack? shown;
      Future<PaymentOutcome?> page(GivingBack back, PaymentOutcome? end) async {
        shown = back;
        return end;
      }

      expect((await give(t, BackWay.machine, machine: (b) => page(b, const PaymentOutcome(PayResult.declined))))!.given, isFalse);
      expect(bill()!.tenders.single.back, isNull);
      // Its page went, and the machine is still busy.
      expect((await give(t, BackWay.machine, machine: (b) => page(b, null)))!.given, isNull);
      expect(bill()!.tenders.single.back!.id, shown!.id);
      api.machine = 'paid';
      expect((await giving().check('b1', t)).given, isTrue);
      expect(bill()!.tenders, isEmpty);
      await pumpEventQueue();
      expect(log(api)['id'], shown!.id);
    });

    test('one the back office does not know is for a manager to say', () async {
      final t = _paid('machine', ref: _card, back: GivingBack(id: 'r', reason: 'x', by: 'Alex', at: DateTime.now(), machine: true));
      final api = load(_bill([t]))..machine = null;
      final end = await giving().check('b1', t);
      expect(end.given, isNull);
      expect(end.message, contains('Look at the card machine'));
      expect(bill()!.paidMinor, 2000);
      await giving().settle('b1', t, went: true, by: 'Sam');
      expect(bill()!.tenders, isEmpty);
      await pumpEventQueue();
      expect(log(api)['items'], 'Card £20.00 (approved by Sam)');
    });

    test('a manager says how it ended while it is looked up: that counts, whatever the look-up says', () async {
      final back = GivingBack(id: 'r', reason: 'x', by: 'Alex', at: DateTime.now());
      final t = _paid('machine', ref: _card, back: back);
      for (final went in [true, false]) {
        final api = load(_bill([t]))..look = Completer();
        final looked = giving().check('b1', t, ask: false);
        expect((await giving().settle('b1', t, went: went, by: 'Sam')).given, went);
        expect([for (final x in bill()!.tenders) x.back], went ? isEmpty : [null]);
        api.look!.complete();
        await looked;
        expect(bill()!.paidMinor, went ? 0 : 2000);
      }
      // It turned out not to have gone back before "It went back" was pressed.
      load(_bill([_paid('machine', ref: _card)]));
      expect((await giving().settle('b1', t, went: true, by: 'Sam')).given, isFalse);
    });

    test('a till took the table over: not given back from here, or said when it was', () async {
      final t = _paid('machine', ref: _card);
      void takenOver() {
        final session = box.read(tapProvider.notifier);
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        session.state = box.read(tapProvider).copyWith(bills: {'b1': _bill(const [], held: 'Main till')});
      }

      // While the payment was looked up, before anything was asked for.
      var api = load(_bill([t]))..look = Completer();
      var end = give(t, BackWay.card);
      await pumpEventQueue();
      takenOver();
      api.look!.complete();
      expect(await end, isNull);
      expect(api.asked, isEmpty, reason: 'the payment is on the till now');
      // While the money was going back.
      api = load(_bill([t]))..wait = Completer();
      end = give(t, BackWay.card);
      await pumpEventQueue();
      takenOver();
      api.wait!.complete();
      expect((await end)!.given, isTrue);
      expect(box.read(tapProvider).alerts, ['Table 4 is on Main till now. £20.00 was given back here: check that it is not still paid there.']);
      await pumpEventQueue();
      expect(log(api)['items'], 'Card £20.00 (approved by Sam)');
    });

    test('one taken on a machine that must see the card again goes back there', () async {
      final t = _paid('machine', ref: _card);
      final api = load(_bill([t]))..payment_ = {'state': 'paid', 'refunded_minor': 0, 'intent_id': 'connect:tm:1'};
      expect((await give(t, BackWay.card, machine: (_) async => const PaymentOutcome(PayResult.paid)))!.given, isTrue);
      expect(api.asked, isEmpty);
    });
  });

  group('On the bill', () {
    Future<_Api> open(WidgetTester tester, Bill b, {Size size = const Size(390, 844), Clerk clerk = _sam, double text = 1, Brightness look = Brightness.light, _Api? api}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final a = load(b, clerk: clerk, from: api);
      await tester.pumpWidget(UncontrolledProviderScope(
        key: UniqueKey(),
        container: box,
        child: MaterialApp(theme: Tp.theme(look), home: const BillPage(billId: 'b1')),
      ));
      await tester.pumpAndSettle();
      return a;
    }

    Future<void> press(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    testWidgets('pressed, approved by a manager, and off the bill', (tester) async {
      final api = await open(tester, _bill([_paid('machine', tip: 250, ref: _card)]), clerk: _alex);
      expect(find.text('Take payment £40.00'), findsOneWidget);
      await press(tester, 'payment-$_card');
      expect(find.text('Give this payment back'), findsOneWidget);
      expect(find.text('£22.50'), findsOneWidget);
      expect(find.textContaining('Card machine · Today'), findsOneWidget);
      expect(find.textContaining('· with £2.50 tip'), findsOneWidget);
      expect(find.text('£2.50 of it is a tip, which goes back too.'), findsOneWidget);
      await tester.tap(find.text('Wrong amount'));
      await press(tester, 'give-back-go');
      // Not with a waiter's own PIN, and the sheet says so.
      await tester.enterText(find.byType(TextField), '2222');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('give-back-said')), findsOneWidget);
      expect(api.asked, isEmpty);
      await press(tester, 'give-back-go');
      await tester.enterText(find.byType(TextField), '1111');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(api.asked, ['$_card 2250 Sam Wrong amount']);
      expect(find.text('£22.50 given back'), findsOneWidget);
      expect(find.text('£60.00 left to pay'), findsOneWidget);
      await press(tester, 'give-back-done');
      expect(find.text('Take payment £60.00'), findsOneWidget);
      expect(find.byKey(const ValueKey('payment-$_card')), findsNothing);
      expect(find.text('Paid so far'), findsNothing);
    });

    testWidgets('while it goes back the sheet stays, and the key is pressed once', (tester) async {
      final api = await open(tester, _bill([_paid('machine', ref: _card)]), api: _Api()..wait = Completer());
      await press(tester, 'payment-$_card');
      await tester.tap(find.byKey(const ValueKey('give-back-go')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('give-back-go')), warnIfMissed: false);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Giving it back…'), findsOneWidget);
      api.wait!.complete();
      await tester.pumpAndSettle();
      expect(find.text('£20.00 given back'), findsOneWidget);
      expect(api.asked, hasLength(1));
    });

    testWidgets('not known: said on the bill, and looked at before more is taken', (tester) async {
      final api = await open(tester, _bill([_paid('tap', ref: _stripe)]), api: _Api()..no = const TapApiError(0, 'No connection'));
      await press(tester, 'payment-$_stripe');
      await press(tester, 'give-back-go');
      expect(find.textContaining('We do not know yet if £20.00 went back'), findsOneWidget);
      expect(find.byKey(const ValueKey('give-back-go')), findsNothing, reason: 'not a second refund');
      await press(tester, 'give-back-close');
      expect(find.text('We do not know yet if it went back'), findsOneWidget);
      expect(find.text('Take payment £40.00'), findsOneWidget);
      // The rest is not asked for until it is known.
      await press(tester, 'bill-pay');
      expect(find.text('Cash'), findsNothing);
      api.no = null;
      await press(tester, 'give-back-check');
      expect(find.text('£20.00 given back'), findsOneWidget);
      await press(tester, 'give-back-done');
      expect(find.text('Cash'), findsNothing, reason: 'the amount is another now');
      await press(tester, 'bill-pay');
      expect(find.text('Cash'), findsOneWidget);
    });

    testWidgets('Pay, pressed again while it is looked up, opens one sheet; found to have gone back, it is said', (tester) async {
      final back = GivingBack(id: 'r', reason: 'x', by: 'Sam', at: DateTime.now());
      final api = await open(tester, _bill([_paid('machine', ref: _card, back: back)]));
      api.look = Completer();
      final pay = find.byKey(const ValueKey('bill-pay'));
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await tester.pump();
      await tester.tap(pay);
      await tester.pumpAndSettle();
      expect(find.byType(GiveBackSheet), findsNothing);
      expect(find.descendant(of: find.byType(SnackBar), matching: find.text('We do not know yet if it went back')), findsOneWidget);
      api.look!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(GiveBackSheet), findsOneWidget);
      await press(tester, 'give-back-close');
      expect(find.byType(GiveBackSheet), findsNothing);
      await tester.pump(const Duration(seconds: 5)); // the bar at the foot goes
      await tester.pumpAndSettle();
      api.payment_ = {'state': 'refunded', 'refunded_minor': 2000};
      await tester.tap(pay);
      await tester.pumpAndSettle();
      expect(find.text('£20.00 given back · £60.00 left to pay'), findsOneWidget);
      expect(find.text('Take payment £60.00'), findsOneWidget);
    });

    testWidgets('a quick sale on it asks about it before it takes the rest', (tester) async {
      final back = GivingBack(id: 'r', reason: 'x', by: 'Sam', at: DateTime.now());
      await open(tester, _bill([_paid('tap', ref: _stripe, back: back)]));
      box.read(currentSaleProvider.notifier).show('b1');
      await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: MaterialApp(theme: Tp.theme(Brightness.light), home: const Scaffold(body: QuickSalePage())),
      ));
      await press(tester, 'qs-5');
      await press(tester, 'qs-00');
      await press(tester, 'qs-charge');
      expect(find.byType(PayPage), findsNothing);
      expect(find.textContaining('We do not know yet if £20.00 went back'), findsOneWidget);
      expect(bill()!.lines, hasLength(1), reason: 'nothing is added until it is settled');
      await press(tester, 'give-back-stayed');
      await press(tester, 'give-back-close');
      expect(find.byType(PayPage), findsOneWidget);
      expect(bill()!.dueMinor, 4500);
    });

    testWidgets('a manager who found that it did not go back keeps the payment', (tester) async {
      final back = GivingBack(id: 'r', reason: 'x', by: 'Sam', at: DateTime.now());
      final api = await open(tester, _bill([_paid('tap', ref: _stripe, back: back)]));
      expect(api.asked, isEmpty, reason: 'opening the bill only looks');
      await press(tester, 'payment-$_stripe');
      await press(tester, 'give-back-stayed');
      expect(find.text('The payment stays on the bill.'), findsOneWidget);
      expect((bill()!.paidMinor, bill()!.tenders.single.back), (2000, null));
    });

    testWidgets('on another device its payments are not offered', (tester) async {
      await open(tester, _bill([_paid('machine', ref: _card)], held: 'Main till'));
      expect(find.text('Paid so far'), findsOneWidget);
      expect(find.byKey(const ValueKey('payment-$_card')), findsNothing);
    });

    for (final (name, size, text) in [
      ('a small phone with large letters', const Size(320, 568), 2.0),
      ('a phone', const Size(390, 844), 1.0),
      ('a phone lying down', const Size(844, 390), 1.0),
      ('an iPad', const Size(1080, 810), 1.0),
    ]) {
      testWidgets('nothing spills over on $name', (tester) async {
        final back = GivingBack(id: 'r', reason: 'x', by: 'Sam', at: DateTime.now());
        for (final (t, look) in [
          (_paid('machine', tip: 250, ref: _card), Brightness.light),
          (_paid('machine', tip: 250, ref: _stripe, back: back), Brightness.dark),
          (_paid('deposit', ref: 'deposit'), Brightness.light),
        ]) {
          await open(tester, _bill([t, _paid('cash', amount: 1000)]), size: size, text: text, look: look);
          await press(tester, 'payment-${t.id}');
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('give-back-close')), findsOneWidget);
        }
      });
    }
  });
}
