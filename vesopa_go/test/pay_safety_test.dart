// A card payment is never lost and never taken twice by mistake (2026-12-25):
// Back while the customer taps, an answer that never came, a card key pressed
// twice, and a payment that ended while its page, or the app, was gone.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/counter/data/open_cards.dart';
import 'package:vesopa_go/counter/ui/pay_page.dart';
import 'package:vesopa_go/counter/ui/qr_pay_page.dart';
import 'package:vesopa_go/counter/ui/split_sheet.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_machines.dart';
import 'package:vesopa_go/ui/pages/bill.dart' show BillPage;
import 'package:vesopa_go/ui/pages/pay_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';

/// A back office with one Dojo card machine, as this test plays it.
class _Api extends TapApi {
  /// What the machine says of a payment: null for one the server never had.
  Map<String, dynamic>? Function(String id)? answer;

  /// Thrown instead of an answer to the first message.
  TapApiError? lost;

  final started = <String>[];
  int cancels = 0;

  @override
  Future<Map<String, dynamic>> createPayment({
    required String id,
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'tap',
    String? terminalId,
  }) async {
    started.add(id);
    if (lost != null) throw lost!;
    return {'id': id, 'state': 'waiting'};
  }

  /// Thrown when it is asked about a payment [answer] says nothing of.
  TapApiError? missing;

  /// What a cancel answers; as it is, the card is already in.
  Map<String, dynamic> onCancel = {'state': 'waiting', 'cancel_refused': true};

  Map<String, dynamic> _of(String id) => answer?.call(id) ?? (throw missing ?? const TapApiError(0, 'No connection'));

  /// Where the QR payment has got to.
  String qr = 'waiting';
  Map<String, dynamic> _qr(String id) => {'id': id, 'status': qr, 'url': 'https://pay.test/x', 'intent_id': 'qri-1'};
  @override
  Future<Map<String, dynamic>> qrCreate({required String id, required int amountMinor, String? billRef, String? billName, String? customerName, Bill? bill}) async =>
      _qr(id);
  @override
  Future<Map<String, dynamic>> qrStatus(String id) async => _qr(id);

  /// What a cancelled code turns into; null for no signal.
  String? qrCancelled = 'cancelled';

  /// Dojo would not close the code: the customer may be paying.
  bool qrBusy = false;
  @override
  Future<Map<String, dynamic>> qrCancel(String id) async {
    if (qrBusy) throw const TapApiError(409, 'The customer may be paying now. Wait a moment for the answer.');
    qr = qrCancelled ?? (throw const TapApiError(0, 'No connection'));
    return _qr(id);
  }

  @override
  Future<Map<String, dynamic>> stripeReaders() async => {'readers': const <Object>[]};

  /// The answer to "what became of it?" takes until this is done.
  Completer<void>? slow;
  @override
  Future<Map<String, dynamic>> machinePayment(String id) async {
    await slow?.future;
    return _of(id);
  }

  /// What the clerk said of the customer's signature.
  final signed = <bool>[];
  @override
  Future<Map<String, dynamic>> answerSignature(String id, {required bool accepted, String? by}) async {
    signed.add(accepted);
    return {'id': id};
  }

  @override
  Future<Map<String, dynamic>> payment(String id) async => _of(id);
  @override
  Future<Map<String, dynamic>> cancelPayment(String id) async {
    cancels += 1;
    return {'id': id, ...onCancel};
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  late ProviderContainer box;
  late String bill;

  Future<void> open(WidgetTester tester, _Api api, {PaymentService? service, String provider = 'dojo', void Function(String bill)? before, Map<String, dynamic> go = const {}}) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    box = ProviderContainer(overrides: [
      apiProvider.overrideWithValue(api),
      paymentsProvider.overrideWithValue(service ?? DojoCardMachine(api)),
    ]);
    addTearDown(box.dispose);
    addTearDown(() => StripeMachines.usable.value = null);
    final session = box.read(tapProvider.notifier);
    session.debugLoad({
      'staff': [],
      'products': [],
      'config': {'tap_provider': provider, 'tips': false, 'go': go},
    }, venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected),
        clerk: Clerk(id: 1, name: 'Sam', pin: '1234', permissions: ''));
    await box.read(liteSettingsProvider.notifier).set(cardVia: provider == 'dojo' ? 'machine' : 'tap');
    bill = session.openTab('Sale').id;
    session.addLine(bill, const Product(id: 'p1', name: 'Coffee', priceMinor: 250, category: 'c1'));
    before?.call(bill);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: MaterialApp(
        theme: Tp.theme(Brightness.light),
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => PayPage(billId: bill))),
              child: const Text('Pay the bill'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Pay the bill'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> card(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('pay-card')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> wait(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds * 2; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  /// Long enough for the customer display to let go of the last result.
  Future<void> finish(WidgetTester tester) => wait(tester, 8);

  Bill? billNow() => box.read(tapProvider).bills[bill];
  List<SaleRecord> filed() => box.read(journalProvider).sales;
  List<OpenCard> open_() => box.read(openCardsProvider);
  Future<void> press(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('a payment that ends when the page is gone is on its bill, once', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api);
    await card(tester);
    // Taken away from under the clerk (a change of venue or mode), not left by Back.
    Navigator.of(tester.element(find.byType(PayPage))).pop();
    await wait(tester, 3);
    expect(find.byType(PayPage), findsNothing);
    expect(open_(), hasLength(1), reason: 'still written down');
    api.answer = (_) => {'state': 'paid'};
    await wait(tester, 4);
    expect(billNow(), isNull, reason: 'paid in full, so closed');
    expect(filed().single.payments.single.reference, api.started.single);
    expect(open_(), isEmpty);
    await finish(tester);
  });

  testWidgets('Back while the customer taps asks first, and leaves when it is cancelled', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api);
    await card(tester);
    await tester.binding.handlePopRoute();
    await wait(tester, 1);
    expect(find.byType(PayPage), findsOneWidget);
    expect(find.text('Cancel this card payment?'), findsOneWidget);
    await press(tester, 'Keep waiting');
    expect(api.cancels, 0);
    await wait(tester, 2);
    expect(find.byType(PayPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    api.onCancel = {'state': 'cancelled'};
    await tester.tap(find.byKey(const ValueKey('stop-card')));
    await wait(tester, 4);
    expect(api.cancels, 1);
    expect(find.byType(PayPage), findsNothing);
    expect(billNow()!.dueMinor, 250);
    expect(open_(), isEmpty);
    await finish(tester);
  });

  testWidgets('Back when the card is already in: the page stays, and the payment is taken', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api);
    await card(tester);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('stop-card')));
    await wait(tester, 3);
    expect(find.textContaining('The card is already in'), findsOneWidget);
    expect(find.byType(PayPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await wait(tester, 1);
    expect(find.byType(PayPage), findsOneWidget);
    api.answer = (_) => {'state': 'paid'};
    await wait(tester, 4);
    expect(find.text('Payment approved!'), findsOneWidget);
    expect(filed(), hasLength(1));
    await finish(tester);
  });

  testWidgets('the question goes away by itself when the payment ends under it', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api);
    await card(tester);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    api.answer = (_) => {'state': 'paid'};
    await wait(tester, 4);
    expect(find.text('Cancel this card payment?'), findsNothing);
    expect(find.text('Payment approved!'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a lost answer is looked up: it had been paid', (tester) async {
    final api = _Api()
      ..lost = const TapApiError(0, 'No connection')
      ..answer = (_) => {'state': 'paid'};
    await open(tester, api);
    await card(tester);
    await wait(tester, 4);
    expect(find.text('Payment approved!'), findsOneWidget);
    expect(filed().single.payments.single.reference, api.started.single);
    await finish(tester);
  });

  testWidgets('a lost answer is looked up: the bank said no', (tester) async {
    final api = _Api()
      ..lost = const TapApiError(502, 'The card machine did not start')
      ..answer = (_) => {'state': 'failed'};
    await open(tester, api);
    await card(tester);
    await wait(tester, 4);
    expect(find.text('Payment declined'), findsOneWidget);
    expect(billNow()!.dueMinor, 250);
    expect(open_(), isEmpty);
    await finish(tester);
  });

  testWidgets('a lost answer is looked up: it never got there', (tester) async {
    final api = _Api()
      ..lost = const TapApiError(0, 'No connection')
      ..missing = const TapApiError(404, 'No such payment.', {'known': false});
    await open(tester, api);
    await card(tester);
    await wait(tester, 4);
    expect(find.text('Payment failed'), findsOneWidget);
    expect(open_(), isEmpty);
    // Certain, so the next one needs no question.
    api
      ..lost = null
      ..missing = null
      ..answer = (_) => {'state': 'paid'};
    await press(tester, 'Try again');
    await wait(tester, 4);
    expect(find.text('Payment approved!'), findsOneWidget);
    expect(api.started.toSet(), hasLength(2));
    await finish(tester);
  });

  testWidgets('refused by the server before anything was started: said at once', (tester) async {
    final api = _Api()..lost = const TapApiError(502, 'The card machine did not start: busy', {'started': false});
    await open(tester, api);
    await card(tester);
    expect(find.text('Payment failed'), findsOneWidget);
    expect(find.text('The card machine did not start: busy'), findsOneWidget);
    await finish(tester);
  });

  // An older server only ever says "No such payment.", which proves nothing.
  for (final (name, missing) in const [
    ('no signal', TapApiError(0, 'No connection')),
    ('a server without the new route', TapApiError(404, 'No such payment.')),
  ]) {
    testWidgets('$name: "We do not know yet", and another card is asked about first', (tester) async {
      final api = _Api()
        ..lost = const TapApiError(0, 'No connection')
        ..missing = missing;
      await open(tester, api);
      await card(tester);
      await wait(tester, 90);
      expect(find.text('We do not know yet'), findsOneWidget);
      expect(find.text('Payment failed'), findsNothing);
      expect(find.textContaining('Nothing was taken'), findsNothing);
      expect(find.text('Try again'), findsNothing);
      await press(tester, 'Check payment status');
      await wait(tester, 1);
      expect(find.textContaining('could not say just now'), findsOneWidget);

      // Back goes to the bill, which still says so.
      await tester.binding.handlePopRoute();
      await wait(tester, 1);
      expect(find.byType(PayPage), findsOneWidget);
      expect(find.textContaining('We do not know yet if £2.50 was taken by card'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pay-card')));
      await wait(tester, 1);
      expect(find.text('Take another card payment?'), findsOneWidget);
      await press(tester, 'Cancel');
      expect(api.started, hasLength(1));

      // It had been paid all along.
      api.answer = (_) => {'state': 'paid'};
      await press(tester, 'Check payment status');
      await wait(tester, 2);
      expect(find.text('Payment approved!'), findsOneWidget);
      expect(filed().single.payments.single.reference, api.started.single);
      expect(open_(), isEmpty);
      await finish(tester);
    });
  }

  testWidgets('another card payment while one is open: only when the clerk says so', (tester) async {
    final api = _Api()..lost = const TapApiError(0, 'No connection');
    await open(tester, api);
    await card(tester);
    await wait(tester, 90);
    await tester.tap(find.text('Close'));
    api
      ..lost = null
      ..answer = (id) => id == api.started.first ? null : {'state': 'paid'};
    await wait(tester, 1);
    await tester.tap(find.byKey(const ValueKey('pay-card')));
    await wait(tester, 1);
    await tester.tap(find.byKey(const ValueKey('another-card')));
    await wait(tester, 4);
    expect(find.text('Payment approved!'), findsOneWidget);
    expect(api.started.toSet(), hasLength(2));
    await finish(tester);
  });

  testWidgets('the app was closed while the customer paid: found when the bill is opened', (tester) async {
    late String id;
    final api = _Api()..answer = (_) => {'state': 'paid'};
    await open(tester, api, before: (bill) {
      id = 'a1b2c3d4-0000-4000-8000-000000000001';
      SharedPreferences.setMockInitialValues({
        'go_open_card_payments': jsonEncode([
          {'ask': id, 'ref': id, 'bill': bill, 'amount': 100, 'tip': 20, 'via': 'machine', 'items': <String, int>{}, 'clerk': 'Sam', 'known': true, 'at': DateTime.now().toIso8601String()},
        ]),
      });
    });
    await wait(tester, 2);
    final tender = billNow()!.tenders.single;
    expect((tender.id, tender.amountMinor, tender.tipMinor, tender.kind), (id, 100, 20, 'machine'));
    expect(billNow()!.dueMinor, 150);
    expect(open_(), isEmpty);
    // Opened again: not taken off a second time.
    Navigator.of(tester.element(find.byType(PayPage))).pop();
    await wait(tester, 1);
    await press(tester, 'Pay the bill');
    await wait(tester, 1);
    expect(billNow()!.tenders, hasLength(1));
    await finish(tester);
  });

  testWidgets('the device goes to another venue while the customer pays: kept for its own bill', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api);
    await card(tester);
    Navigator.of(tester.element(find.byType(PayPage))).pop();
    await wait(tester, 1);
    box.read(tapProvider.notifier).debugLoad({'staff': [], 'products': [], 'config': {}},
        venue: const Venue(name: 'The Inn', office: 'inn@venue.test', mode: VenueMode.connected), clerk: Clerk(id: 2, name: 'Ed', pin: '1', permissions: ''));
    expect(billNow(), isNull);
    api.answer = (_) => {'state': 'paid'};
    await wait(tester, 4);
    // Its bill is put away with its venue, and still unpaid there.
    expect(open_().single.billId, bill);
    expect(filed(), isEmpty);
    await finish(tester);
  });

  testWidgets('one press at a time', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    final slow = Completer<String?>();
    final service = _Slow(api, slow.future);
    await open(tester, api, provider: 'stripe', service: service);
    final where = tester.getCenter(find.byKey(const ValueKey('pay-card')));
    await tester.tapAt(where);
    await tester.tapAt(where);
    await tester.pump();
    await tester.pump();
    // Something is said at once, while the device is still asked.
    expect(find.byKey(const ValueKey('pay-card')), findsNothing);
    expect(service.asked, 1);
    slow.complete(null);
    await wait(tester, 1);
    expect(api.started, hasLength(1));
    api.answer = (_) => {'state': 'cancelled'};
    await wait(tester, 2);
    await finish(tester);
  });

  testWidgets('trouble after the card was asked for is never "nothing was taken"', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api, provider: 'stripe', service: _Slow(api, Future.value(), breaks: true));
    await card(tester);
    await wait(tester, 1);
    expect(find.text('We do not know yet'), findsOneWidget);
    expect(find.textContaining('Nothing was taken'), findsNothing);
    expect(open_(), hasLength(1));
    await finish(tester);
  });

  testWidgets('paid, but the bill was closed some other way: the clerk is told', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api);
    await card(tester);
    box.read(openCardsProvider.notifier).putOnBill(bill, Tender(id: 'cash-1', amountMinor: 250, kind: 'cash', at: DateTime.now(), clerk: 'Sam'));
    expect(billNow(), isNull);
    api.answer = (_) => {'state': 'paid'};
    await wait(tester, 4);
    expect(find.textContaining('£2.50 was taken, but this bill is already closed'), findsOneWidget);
    expect(filed().single.payments.single.kind, 'cash');
    await finish(tester);
  });

  testWidgets('QR Pay: Back in the moment after it was paid does not lose it', (tester) async {
    final api = _Api();
    await open(tester, api);
    QrPaid? paid;
    showQrPay(tester.element(find.byType(PayPage)), bill: billNow()!, amountMinor: 250).then((p) => paid = p);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    api.qr = 'paid';
    // The page asks every three seconds.
    await tester.pump(const Duration(milliseconds: 2700));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(QrPayPage), findsOneWidget);
    await wait(tester, 2);
    expect(find.byType(QrPayPage), findsNothing);
    expect(paid, (intentId: 'qri-1', amountMinor: 250));
    await finish(tester);
  });

  Future<void> showCode(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('pay-qr')));
    await wait(tester, 1);
    expect(find.byType(QrPayPage), findsOneWidget);
  }

  testWidgets('QR Pay: the app was closed while the customer paid: found when the bill is opened', (tester) async {
    final api = _Api();
    late String kept;
    await open(tester, api);
    await showCode(tester);
    expect(open_().single.via, 'qr');
    kept = (await SharedPreferences.getInstance()).getString('go_open_card_payments')!;
    await finish(tester);
    await tester.pumpWidget(const SizedBox());

    api.qrCancelled = 'paid';
    await open(tester, api, before: (bill) {
      final [one as Map] = jsonDecode(kept) as List;
      SharedPreferences.setMockInitialValues({'go_open_card_payments': jsonEncode([{...one, 'bill': bill}])});
    });
    await wait(tester, 2);
    final paid = filed().single.payments.single;
    expect((paid.kind, paid.reference, paid.amountMinor), ('qr', 'qr:qri-1', 250));
    expect(open_(), isEmpty);
    await finish(tester);
  });

  testWidgets('QR Pay: no signal does not keep the clerk on the code, and the bill asks later', (tester) async {
    final api = _Api()..qrCancelled = null;
    await open(tester, api);
    await showCode(tester);
    await tester.binding.handlePopRoute();
    await wait(tester, 1);
    expect(find.byType(QrPayPage), findsNothing);
    expect(find.textContaining('We do not know yet if £2.50'), findsOneWidget);
    expect(billNow()!.dueMinor, 250);
    api.qrCancelled = 'paid';
    await press(tester, 'Check payment status');
    await wait(tester, 1);
    expect(find.text('Payment approved!'), findsOneWidget);
    expect(filed().single.payments.single.reference, 'qr:qri-1');
    await finish(tester);
  });

  testWidgets('QR Pay: a code that cannot be called off is said so, and the clerk can still leave', (tester) async {
    final api = _Api()..qrBusy = true;
    await open(tester, api);
    await showCode(tester);
    await tester.binding.handlePopRoute();
    await wait(tester, 1);
    expect(find.byType(QrPayPage), findsOneWidget);
    expect(find.textContaining('The customer may be paying now'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await wait(tester, 1);
    expect(find.byType(QrPayPage), findsNothing);
    expect(open_(), hasLength(1), reason: 'the bill asks what became of it');
    await finish(tester);
  });

  testWidgets('QR Pay: cancelled by the clerk leaves nothing on the bill', (tester) async {
    final api = _Api();
    await open(tester, api);
    await showCode(tester);
    await tester.binding.handlePopRoute();
    await wait(tester, 1);
    expect(find.byType(QrPayPage), findsNothing);
    expect(open_(), isEmpty);
    expect(billNow()!.dueMinor, 250);
    await finish(tester);
  });

  testWidgets('QR Pay: paid while the clerk types an email address', (tester) async {
    final api = _Api();
    await open(tester, api);
    await showCode(tester);
    await tester.tap(find.byKey(const ValueKey('qr-email')));
    await wait(tester, 1);
    expect(find.text('Email the pay link'), findsOneWidget);
    api.qr = 'paid';
    await wait(tester, 6);
    expect(tester.takeException(), isNull);
    expect(find.text('Payment approved!'), findsOneWidget);
    expect(filed().single.payments.single.reference, 'qr:qri-1');
    await finish(tester);
  });

  /// A card payment on the bill whose answer was lost.
  Future<void> lose(WidgetTester tester, int amountMinor, {Map<String, int> items = const {}}) async {
    final control = PayControl();
    unawaited(box.read(openCardsProvider.notifier).follow(
          billId: bill,
          amountMinor: amountMinor,
          via: 'machine',
          items: items,
          control: control,
          take: () async {
            await control.onRef!('lost-1', known: true);
            return const PaymentOutcome(PayResult.uncertain, paymentId: 'lost-1');
          },
        ));
    await wait(tester, 1);
    expect(open_(), hasLength(1));
  }

  testWidgets('a share split by item, paid but its answer lost: its items are paid once', (tester) async {
    final api = _Api()..lost = const TapApiError(0, 'No connection');
    await open(tester, api, go: const {'split_next_prompt': false}, before: (bill) {
      box.read(tapProvider.notifier).addLine(bill, const Product(id: 'p2', name: 'Cake', priceMinor: 300, category: 'c1'));
    });
    await tester.tap(find.text('Split bill'));
    await wait(tester, 1);
    final split = tester.widget<GoSplitSheet>(find.byType(GoSplitSheet));
    final coffee = billNow()!.lines.first.id;
    split.plan.shares.add(GoShare()..items[coffee] = 1);
    Navigator.of(tester.element(find.byType(GoSplitSheet))).pop<GoSplitResult>((plan: split.plan, pay: 0, print: null));
    await wait(tester, 1);
    await card(tester);
    await wait(tester, 90);
    api.answer = (_) => {'state': 'paid'};
    await press(tester, 'Check payment status');
    await wait(tester, 1);
    expect(billNow()!.dueMinor, 300);
    expect(billNow()!.lines.first.paidQuantity, 1);
    // The next one is for whatever the clerk types.
    await tester.tap(find.byKey(const ValueKey('pay-cash')));
    await wait(tester, 1);
    expect(filed().single.payments, hasLength(2));
    expect(box.read(tapProvider).lastClosed!.lines.first.paidQuantity, 1);
    await finish(tester);
  });

  testWidgets('found paid while another card is asked for: that one is called off', (tester) async {
    final api = _Api()
      ..answer = ((_) => {'state': 'paid'})
      ..slow = Completer()
      ..onCancel = {'state': 'cancelled'};
    await open(tester, api, before: (bill) {
      SharedPreferences.setMockInitialValues({
        'go_open_card_payments': jsonEncode([
          {'ask': 'lost-1', 'ref': 'lost-1', 'bill': bill, 'amount': 250, 'via': 'machine', 'known': true, 'at': DateTime.now().toIso8601String()},
        ]),
      });
    });
    await tester.tap(find.byKey(const ValueKey('pay-card')));
    await wait(tester, 1);
    await tester.tap(find.byKey(const ValueKey('another-card')));
    await wait(tester, 1);
    expect(api.started, hasLength(1));
    api.slow!.complete();
    api.answer = (id) => {'state': id == 'lost-1' ? 'paid' : 'waiting'};
    await wait(tester, 4);
    expect(api.cancels, 1);
    expect(find.text('Payment approved!'), findsOneWidget);
    expect(filed().single.payments.single.reference, 'lost-1');
    await finish(tester);
  });

  testWidgets('asked about from two places at once: told once', (tester) async {
    final api = _Api()
      ..answer = ((_) => {'state': 'paid'})
      ..slow = Completer();
    await open(tester, api, before: (bill) {
      SharedPreferences.setMockInitialValues({
        'go_open_card_payments': jsonEncode([
          {'ask': 'lost-1', 'ref': 'lost-1', 'bill': bill, 'amount': 100, 'via': 'machine', 'known': true, 'at': DateTime.now().toIso8601String()},
        ]),
      });
    });
    await press(tester, 'Check payment status');
    api.slow!.complete();
    await wait(tester, 1);
    expect(find.text('£1.00 taken. £1.50 left to pay.'), findsOneWidget);
    await wait(tester, 5);
    expect(find.text('£1.00 taken. £1.50 left to pay.'), findsNothing);
    expect(billNow()!.tenders, hasLength(1));
    await finish(tester);
  });

  testWidgets('Back while the device is being asked: no card is asked for after it', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    final ready = Completer<String?>();
    await open(tester, api, provider: 'stripe', service: _Slow(api, ready.future));
    await card(tester);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    // The page is still sliding away.
    expect(find.byType(PayPage), findsOneWidget);
    ready.complete(null);
    await wait(tester, 2);
    expect(find.byType(PayPage), findsNothing);
    expect(api.started, isEmpty);
    await finish(tester);
  });

  testWidgets('a cancel the machine refused: the screen follows the machine again', (tester) async {
    final api = _Api()..answer = (_) => {'state': 'waiting'};
    await open(tester, api);
    await card(tester);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('stop-card')));
    api.answer = (_) => {'state': 'waiting', 'prompt': 'Enter PIN'};
    await wait(tester, 3);
    expect(find.text('Cancelling on the card machine…'), findsNothing);
    expect(find.text('The customer is entering their PIN'), findsOneWidget);
    api.answer = (_) => {'state': 'paid'};
    await wait(tester, 4);
    await finish(tester);
  });

  group('the bill\'s own pay sheet', () {
    Future<void> sheet(WidgetTester tester, _Api api, {int lost = 0}) async {
      await open(tester, api);
      Navigator.of(tester.element(find.byType(PayPage))).pushReplacement(MaterialPageRoute<void>(builder: (_) => BillPage(billId: bill)));
      await wait(tester, 1);
      if (lost > 0) await lose(tester, lost);
      await tester.tap(find.text('Take payment £2.50'));
      await wait(tester, 1);
      expect(find.byType(PaySheet), findsOneWidget);
    }

    testWidgets('stays while the customer pays, and the payment is on the bill', (tester) async {
      final api = _Api()..answer = (_) => {'state': 'waiting'};
      await sheet(tester, api);
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 1);
      await tester.binding.handlePopRoute();
      await wait(tester, 1);
      expect(find.byType(PaySheet), findsOneWidget);
      expect(find.text('Cancel this card payment?'), findsOneWidget);
      await press(tester, 'Keep waiting');
      // Nor can it be dragged away.
      await tester.fling(find.byType(PaySheet), const Offset(0, 600), 2000);
      await wait(tester, 1);
      expect(find.byType(PaySheet), findsOneWidget);
      api.answer = (_) => {'state': 'paid'};
      await wait(tester, 3);
      expect(filed().single.payments.single.reference, api.started.single);
      await finish(tester);
    });

    testWidgets('a lost answer stays on it until it is known', (tester) async {
      final api = _Api()..lost = const TapApiError(0, 'No connection');
      await sheet(tester, api);
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 90);
      expect(find.textContaining('We do not know yet if £2.50'), findsOneWidget);
      expect(find.textContaining('Nothing was taken'), findsNothing);
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 1);
      expect(find.text('Take another card payment?'), findsOneWidget);
      await press(tester, 'Cancel');
      expect(api.started, hasLength(1));
      api.answer = (_) => {'state': 'paid'};
      await press(tester, 'Check payment status');
      await wait(tester, 2);
      expect(filed().single.payments.single.reference, api.started.single);
      expect(find.byType(PaySheet), findsNothing);
      await finish(tester);
    });

    testWidgets('a question the payment ended under does not take Cancel away from the next', (tester) async {
      final api = _Api()..answer = (_) => {'state': 'waiting'};
      await sheet(tester, api);
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 1);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Cancel this card payment?'), findsOneWidget);
      api.answer = (_) => {'state': 'failed'};
      await wait(tester, 3);
      expect(find.text('Cancel this card payment?'), findsNothing);
      api
        ..answer = ((_) => {'state': 'waiting'})
        ..onCancel = {'state': 'cancelled'};
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 1);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('stop-card')));
      await wait(tester, 3);
      expect(api.cancels, 1);
      expect(find.text('Cancelled. Nothing was taken.'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('found paid while the clerk is asked about another: no second payment', (tester) async {
      final api = _Api()
        ..answer = ((_) => {'state': 'paid'})
        ..slow = Completer();
      await sheet(tester, api, lost: 100);
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 1);
      expect(find.text('Take another card payment?'), findsOneWidget);
      api.slow!.complete();
      await wait(tester, 1);
      expect(tester.takeException(), isNull);
      if (find.byKey(const ValueKey('another-card')).evaluate().isNotEmpty) await tester.tap(find.byKey(const ValueKey('another-card')));
      await wait(tester, 2);
      expect(api.started, isEmpty);
      expect(billNow()!.dueMinor, 150);
      expect(find.byType(PaySheet), findsNothing);
      expect(find.byType(BillPage), findsOneWidget);
      await finish(tester);
    });

    testWidgets('asked twice what became of it: only the sheet closes', (tester) async {
      final api = _Api()
        ..answer = ((_) => {'state': 'paid'})
        ..slow = Completer();
      await sheet(tester, api, lost: 100);
      await tester.tap(find.text('Check payment status'));
      await tester.tap(find.text('Check payment status'));
      await wait(tester, 1);
      api.slow!.complete();
      await wait(tester, 2);
      expect(billNow()!.dueMinor, 150);
      expect(find.byType(PaySheet), findsNothing);
      expect(find.byType(BillPage), findsOneWidget);
      await finish(tester);
    });

    testWidgets('asked, and still not known: said on the sheet', (tester) async {
      final api = _Api()..answer = (_) => {'state': 'waiting'};
      await sheet(tester, api, lost: 100);
      await press(tester, 'Check payment status');
      await wait(tester, 1);
      expect(find.descendant(of: find.byType(PaySheet), matching: find.text('We do not know yet. Check the payment before taking it again.')), findsOneWidget);
      await finish(tester);
    });

    testWidgets('paid on another till while the sheet was open: nothing more is taken', (tester) async {
      for (final key in const ['Pay on the card machine', 'Cash']) {
        final api = _Api()..answer = (_) => {'state': 'paid'};
        await sheet(tester, api);
        box.read(tapProvider.notifier).addTender(bill, Tender(id: 'there-$key', amountMinor: 100, kind: 'cash', at: DateTime.now(), clerk: 'Ann'));
        await tester.pump();
        await tester.tap(find.text(key));
        await wait(tester, 3);
        expect(tester.takeException(), isNull);
        expect(api.started, isEmpty);
        expect(billNow()!.dueMinor, 150, reason: key);
        expect(find.byType(PaySheet), findsNothing);
        await finish(tester);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('paid, but the bill was closed some other way: said on the sheet', (tester) async {
      final api = _Api()..answer = (_) => {'state': 'waiting'};
      await sheet(tester, api);
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 1);
      box.read(openCardsProvider.notifier).putOnBill(bill, Tender(id: 'cash-1', amountMinor: 250, kind: 'cash', at: DateTime.now(), clerk: 'Sam'));
      api.answer = (_) => {'state': 'paid'};
      await wait(tester, 4);
      expect(find.textContaining('£2.50 was taken, but this bill is already closed'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('the customer\'s signature is the clerk\'s to check', (tester) async {
      final api = _Api()..answer = (_) => {'state': 'signature'};
      await sheet(tester, api);
      await tester.tap(find.text('Pay on the card machine'));
      await wait(tester, 2);
      expect(api.signed, isEmpty);
      expect(find.text('Check the signature'), findsOneWidget);
      api.answer = (_) => {'state': 'failed'};
      await tester.tap(find.text('Decline'));
      await wait(tester, 3);
      expect(api.signed, [false]);
      expect(find.textContaining('The signature was declined'), findsOneWidget);
      await finish(tester);
    });
  });

  testWidgets('the Card key always answers something', (tester) async {
    final api = _Api();
    await open(tester, api, provider: 'stripe', service: _Slow(api, null));
    await card(tester);
    await wait(tester, 1);
    expect(find.textContaining('Nothing was taken'), findsOneWidget);
    expect(find.byKey(const ValueKey('pay-card')), findsOneWidget);
    expect(api.started, isEmpty);
    await finish(tester);
  });
}

/// A device that takes a moment to say it can take a card, and then does it as
/// the machine would.
class _Slow extends DojoCardMachine {
  _Slow(super.api, this.ready, {this.breaks = false});

  /// The phone's own software falls over once the payment is under way.
  final bool breaks;
  final Future<String?>? ready;
  int asked = 0;
  @override
  Future<String?> whyUnavailable() async => ++asked > 0 && ready == null ? throw PlatformException(code: 'x', message: 'NFC') : await ready;
  @override
  Future<PaymentOutcome> take({
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'machine',
    void Function(PayStep step)? onStep,
    PayControl? control,
  }) async {
    if (breaks) {
      await control!.onRef!('pi_1', known: true);
      throw StateError('gone');
    }
    return super.take(amountMinor: amountMinor, tipMinor: tipMinor, billRef: billRef, clerk: clerk, via: 'machine', onStep: onStep, control: control);
  }
}
