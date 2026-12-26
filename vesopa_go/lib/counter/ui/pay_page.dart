/// Paying, as TouchPoint Lite does it: what's to pay at the top, cash with
/// quick notes (£5 £10 £20 £50) and the exact amount, card, and back to the
/// sale. Card is read by this device (a phone's Tap to Pay or a Dojo
/// handheld) or the venue's card machine, through Go's payments,
/// and counts only once Dojo says Captured.
///
/// A note smaller than the bill is taken as part-payment and the rest stays
/// to pay, so a round of £22.28 can be a £20 note and a card.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vesopa_go/ui/adaptive.dart';
import 'package:vesopa_go/display/data/display_feed.dart' show displayCardProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../payments/go_terminal.dart';
import '../../payments/stripe_machines.dart';
import '../../reader/tap_to_earn.dart';
import '../../reader/vesopa_reader.dart';
import '../../ui/pages/vesopa_reader_page.dart' show showReaderRun;
import '../../ui/tv.dart' show GoDevice;
import 'package:pay/pay.dart' show Pay;
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/connection.dart' show whenBack;
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/payments/google_pay.dart';
import 'package:vesopa_go/payments/payment_check.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/ui/pay_motion.dart';
import 'package:vesopa_go/ui/sounds.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/journal.dart';
import '../data/lite_state.dart';
import '../data/open_cards.dart';
import 'package:vesopa_go/ui/pages/member_sheet.dart';

import 'card_pay_screen.dart';
import 'check_view.dart';
import 'open_card_bar.dart';
import 'payment_tabs.dart' show canTapHere, tapToPayWhyNot;
import 'qr_pay_page.dart';
import 'receipt_print.dart';
import 'receipt_paper.dart';
import 'receipt_view.dart';
import 'sale_panel.dart' show discountBill;
import 'split_sheet.dart';
import 'tender_dialogs.dart';
import 'till_pay_board.dart';
import '../../ui/gateway_mark.dart';
import 'package:vesopa_go/l10n/tr.dart';

class PayPage extends ConsumerStatefulWidget {
  const PayPage({super.key, required this.billId, this.startQr = false, this.startTap = false, this.tips});
  final String billId;

  /// Open straight on QR Pay for what is due (Show pay QR, no_menu_home.dart).
  final bool startQr;

  /// A Card terminal's standalone payment (2026-12-15): straight to Tap to Pay.
  final bool startTap;

  /// The Card terminal's own tip setting from the back office, over the venue's.
  final bool? tips;

  @visibleForTesting
  static void debugShowGooglePayFor(bool on) => _debugShowGooglePay = on;

  @override
  ConsumerState<PayPage> createState() => _PayPageState();
}

/// For screenshots, where no Google Play is running to say yes.
bool _debugShowGooglePay = false;

class _PayPageState extends ConsumerState<PayPage> {
  PayStep? _step;
  int _cardAmount = 0;
  String? _problem;
  SaleRecord? _done;
  bool _busy = false;
  String _via = 'tap';
  int _tip = 0;

  /// A gratuity chosen with the Gratuity key, for the next card.
  int _presetTip = 0;

  /// The till's card screen: a step set here (a test payment walking its
  /// steps, the tick before the receipt), and how a payment ended when it
  /// was not paid, with what a status check found.
  CardStep? _cardStep;
  PaymentOutcome? _result;
  String? _resultNote;
  bool _testing = false;

  /// The running payment's Cancel and signature check.
  PayControl? _control;
  bool _cancelling = false;

  /// Back was pressed while it ran: this page closes when it is certain that
  /// nothing was taken. [_unask] closes the question if it is still up.
  bool _leaving = false;

  /// The running press got as far as asking for a card: from there on, trouble
  /// is never "nothing was taken".
  bool _sent = false;
  bool _askingToLeave = false;
  VoidCallback? _unask;

  /// The payment behind [_result], to look it up by.
  OpenCard? _asked;

  /// The app's own state, which is still there when this page is not: a
  /// payment that ends after it has closed goes on its bill all the same.
  late final ProviderContainer _box = ProviderScope.containerOf(context, listen: false);
  OpenCards get _cards => _box.read(openCardsProvider.notifier);

  /// The card screen turned round for the customer across the counter.
  bool _facing = false;

  Bill? get _bill => ref.read(tapProvider).bills[widget.billId];

  /// The card machine asks the clerk to check the customer's signature
  /// (Dojo TS-05/TS-08). An alert with the destructive choice on the left,
  /// as Apple's guidelines lay a two-button alert out.
  Future<bool> _checkSignature() async {
    if (!mounted) return true;
    HapticFeedback.mediumImpact();
    final ok = await showAdaptiveDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog.adaptive(
        title: Text(tr('Check the signature')),
        content: Text(tr('Compare the customer\'s signature on the card machine\'s slip with the one on the back of their card.')),
        actions: [
          adaptiveAction(c, label: tr('Decline'), destructive: true, onPressed: () => Navigator.pop(c, false)),
          adaptiveAction(c, label: tr('Accept'), primary: true, onPressed: () => Navigator.pop(c, true)),
        ],
      ),
    );
    return ok ?? false;
  }

  /// The card payment, in the customer's words, for a customer display that
  /// follows this device (display/data/display_feed.dart).
  void _toDisplay(PayStep? st, String via, {PaymentOutcome? result}) {
    final machine = via == 'machine';
    final amount = _cardAmount + _tip;
    final card = _box.read(displayCardProvider.notifier);
    if (result != null) {
      final r = result.result;
      card.show({
        'phase': 'result',
        'title': switch (r) {
          PayResult.paid => tr('Payment approved'),
          PayResult.declined => tr('Payment declined'),
          PayResult.cancelled => tr('Payment cancelled'),
          PayResult.uncertain => tr('Checking the payment'),
          PayResult.unavailable => tr('Card payment unavailable'),
        },
        'outcome': switch (r) {
          PayResult.paid => 'approved',
          PayResult.declined => 'declined',
          PayResult.cancelled => 'cancelled',
          PayResult.uncertain => 'unknown',
          PayResult.unavailable => 'declined',
        },
        if (r != PayResult.paid) 'detail': r == PayResult.uncertain ? tr('One moment, please.') : tr('No money has been taken.'),
        'amount_minor': amount,
      }, clearAfter: const Duration(seconds: 5));
      return;
    }
    if (st == null) return;
    final (title, detail) = switch (st) {
      PayStep.preparing || PayStep.activating || PayStep.linking => (tr('Getting ready'), null),
      PayStep.waitingForCard => (tr('Tap your card or phone'), tr('Hold it at the top of the device')),
      PayStep.onMachine => (machine ? tr('Use the card machine') : tr('Tap your card or phone'), machine ? tr('Tap, insert or swipe your card') : null),
      PayStep.pin => (tr('Enter your PIN'), tr('On the card machine')),
      PayStep.signature => (tr('One moment, please'), tr('Your signature is being checked')),
      PayStep.cancelling => (tr('Cancelling'), null),
      PayStep.confirming => (tr('Authorising'), tr('Please wait')),
      PayStep.done => (tr('Payment approved'), null),
    };
    card.show({
      'phase': st == PayStep.done ? 'result' : 'progress',
      'title': title,
      'detail': ?detail,
      if (st == PayStep.done) 'outcome': 'approved',
      'amount_minor': amount,
      'heading': machine ? tr('Card machine') : tapName(),
    });
  }

  void _cancelPayment() {
    final c = _control;
    if (c == null || c.cancelRequested) return;
    HapticFeedback.selectionClick();
    c.cancel();
    setState(() => _cancelling = true);
  }

  /// Back while a card is being asked for never leaves by itself: the money
  /// may be on its way. The machine is asked to stop, and this page closes when
  /// it says nothing was taken. On "we do not know yet", Back is Close.
  Future<void> _back() async {
    final control = _control;
    if (control == null) {
      if (_result != null) _closeResult();
      return;
    }
    if (_askingToLeave) return;
    if (control.cancelRequested && !_cancelling) return _cardIsIn();
    if (!control.cancelRequested) {
      _askingToLeave = true;
      final stop = await askStopCard(context, shown: (close) => _unask = close);
      _askingToLeave = false;
      _unask = null;
      if (!stop || !mounted || _control != control) return;
    }
    _leaving = true;
    _cancelPayment();
  }

  /// The machine would not cancel: it is being paid.
  void _cardIsIn() => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('The card is already in, so the card machine will finish the payment. Wait for its answer.')),
      ));

  /// One payment at a time, whichever key asked for it, and always an answer
  /// (2026-12-25: a second press before the first had asked anything took two,
  /// and one the phone's own software refused said nothing at all).
  Future<void> _once(Future<void> Function() take) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _sent = false;
      _problem = null;
    });
    try {
      await take();
    } catch (e) {
      if (mounted) {
        setState(() => _problem = _sent
            ? tr('The payment stopped unexpectedly ({0}). Check it before taking it again.', [e])
            : tr('The payment could not start ({0}). Nothing was taken.', [e]));
      }
    } finally {
      _busy = false;
      _control = null;
      if (mounted) setState(() => _step = null);
    }
  }

  /// Whether another card may be asked for: not without a word while one on
  /// this bill may already have been charged.
  Future<bool> _another() async {
    await _cards.load();
    final open = _cards.of(widget.billId).lastOrNull;
    if (open == null || !mounted) return mounted;
    final answer = await askAnotherCard(context, open);
    if (!mounted || _done != null) return false;
    if (answer == AnotherCard.check) await _checkOpen(open);
    return answer == AnotherCard.take;
  }

  /// Payments on this bill whose end this device never heard, the app having
  /// been closed or the signal gone: asked about again as the bill is opened.
  Future<void> _findOpen() async {
    await _cards.load();
    for (final card in _cards.of(widget.billId)) {
      final end = await _cards.check(card);
      if (end.paid) _paid(end);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_findOpen());
      if (mounted) _takeQrBill(ref.read(qrBillPaymentsProvider)[widget.billId]);
      final due = _bill?.dueMinor ?? 0;
      if (mounted && widget.startQr && due > 0) _qr(due);
      if (mounted && widget.startTap && due > 0) _card('tap');
      _loadGooglePay();
      // A Stripe venue: is there a reader Go can drive? If not, no Card machine key (phase 6).
      if (ref.read(tapProvider).config.tapProvider == 'stripe' && !ref.read(tapProvider).demo) {
        StripeMachines.refresh(ref.read(apiProvider)).then((_) { if (mounted) setState(() {}); });
      }
      // A paired Vesopa Reader: the Vesopa Reader Training key.
      VesopaReaders.load().then((_) { if (mounted) setState(() {}); });
    });
  }

  /// Google's own client, once it says this device can pay.
  Pay? _googlePay;

  Future<void> _loadGooglePay() async {
    final s = ref.read(tapProvider);
    try {
      final client = await googlePayClient(ref.read(apiProvider), gateway: s.config.go.googlePayGateway, venue: s.venue?.name ?? tr('Vesopa'));
      if (mounted) setState(() => _googlePay = client);
    } catch (_) {
      // No button: every other way to pay is still there.
    }
  }

  /// Google Pay on this device: Google's sheet, then the server charges it.
  Future<void> _takeGooglePay(int amount) => _once(() async {
        final bill = _bill;
        final client = _googlePay;
        if (bill == null || client == null || !await _another() || !mounted) return;
        final config = ref.read(tapProvider).config;
        var tip = _presetTip;
        if (tip == 0 && (widget.tips ?? (config.tips && config.go.customerTip)) && config.tipPercents.isNotEmpty) {
          final chosen = await askTip(context, dueMinor: bill.dueMinor, percents: config.tipPercents);
          if (chosen == null || !mounted) return;
          tip = chosen;
        }
        _sendFirst(bill);
        final card = amount.clamp(1, bill.dueMinor);
        final api = ref.read(apiProvider);
        final control = PayControl();
        await _follow('tap', card, tip, control, (onStep) async {
          try {
            final id = await takeGooglePay(client, api,
                amountMinor: card + tip, reference: 'gpay-${DateTime.now().microsecondsSinceEpoch}', control: control,
                onCharging: () => onStep(PayStep.confirming));
            return id == null ? null : PaymentOutcome(PayResult.paid, paymentId: id);
          } on TapApiError catch (e) {
            final ref = '$stripeAskPrefix${control.askId}';
            final found = answerLost(e) ? await lookUpPayment(api, ref, known: false) ?? notKnown(ref) : null;
            if (found != null && (found.paid || found.result == PayResult.uncertain)) return found;
            if (mounted) setState(() => _problem = e.message);
            return null;
          }
        });
      });

  /// Payments made from this bill's printed QR code, put on the bill.
  void _takeQrBill(List<QrBillPayment>? paid) {
    for (final p in paid ?? const <QrBillPayment>[]) {
      final bill = _bill;
      if (bill == null || _done != null) return;
      ref.read(qrBillPaymentsProvider.notifier).taken(widget.billId, p.id);
      if (bill.tenders.any((t) => t.id == 'qr-${p.intentId}') || bill.dueMinor <= 0) continue;
      _take(Tender(
        id: 'qr-${p.intentId}',
        amountMinor: p.amountMinor.clamp(1, bill.dueMinor),
        kind: 'qr',
        at: DateTime.now(),
        clerk: ref.read(tapProvider).clerk?.name ?? '',
        reference: 'qr:${p.intentId}',
      ));
    }
  }

  /// The first money in sends anything with a kitchen or bar station to it.
  void _sendFirst(Bill bill) {
    if (bill.hasUnsent) ref.read(tapProvider.notifier).send(bill.id);
  }

  /// Take [tender] towards the bill; on the last penny, file the sale.
  void _take(Tender tender, {int change = 0}) {
    final put = _cards.putOnBill(widget.billId, tender, items: _splitItems, change: change);
    _splitItems = const {};
    if (put.done) return _taken(tender.amountMinor, put.sale);
    _billGone(tr('{0} was taken, but this bill is already closed. Refund it, or ring it up as a new sale.', [money(tender.amountMinor)]));
  }

  void _billGone(String words) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(words),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('OK')))],
      ),
    );
  }

  /// What the clerk sees once money is on the bill: the receipt, or what is
  /// left to pay.
  void _taken(int amountMinor, SaleRecord? rec) {
    if (!mounted) return;
    if (rec != null) {
      final go = ref.read(tapProvider).config.go;
      GoSounds.play(go, GoSound.approved);
      setState(() => _done = rec);
      // The venue prints every receipt (back office): once the tick is up.
      if (go.printReceiptAuto) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? printReceipt(context, ref, rec) : null);
    } else {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{0} taken. {1} left to pay.', [money(amountMinor), money(_bill?.dueMinor ?? 0)]))));
      if (_planShare != null) WidgetsBinding.instance.addPostFrameCallback((_) => _afterShare());
    }
  }

  /// A card payment that went through, on its bill already (open_cards.dart).
  void _paid(CardEnd end) {
    if (!mounted) return tellCardEnd(end);
    if (end.onBill) return _taken(end.card.amountMinor, end.sale);
    _billGone(cardEndWords(end)!);
  }

  void _cash(int tendered) {
    final bill = _bill;
    if (bill == null) return;
    _sendFirst(bill);
    final due = bill.dueMinor;
    final amount = tendered < due ? tendered : due;
    _take(
      Tender(id: 'cash-${DateTime.now().microsecondsSinceEpoch}', amountMinor: amount, kind: 'cash', at: DateTime.now(), clerk: ref.read(tapProvider).clerk?.name ?? ''),
      change: tendered > due ? tendered - due : 0,
    );
  }

  /// A Stripe venue with no reader Go can send a payment to (stripe_machines.dart).
  bool _noMachine(TapConfig config) =>
      config.tapProvider == 'stripe' && GoTerminalChoice.current == null && StripeMachines.usable.value == false;

  /// Stripe's sandbox, no reader Go can drive, and a paired Vesopa Reader: Card takes the sale
  /// on the Vesopa Reader (owner, 2026-12-08: "it's a test card payment and it should work also").
  /// Never in live mode: the reader is not a certified card machine.
  bool _readerSaleReady(TapConfig config) =>
      _noMachine(config) && StripeMachines.environment == 'sandbox' && VesopaReaders.current != null;

  /// A sale paid on the Vesopa Reader in Stripe test mode: the reader reads the card, the server
  /// makes the same payment in Stripe's sandbox (reader_stripe_test.js), and once Stripe says
  /// succeeded the bill takes it as a test tender (reference test:pi_…, never refunded as money).
  Future<void> _readerSale(int amount) async {
    final r = VesopaReaders.current;
    final bill = _bill;
    if (r == null || bill == null) return;
    final api = ref.read(apiProvider);
    final clerk = ref.read(tapProvider).clerk?.name ?? '';
    final cancel = Completer<void>();
    final prompt = ValueNotifier<String>(tr('Starting the Vesopa Reader…'));
    void stop() {
      if (!cancel.isCompleted) cancel.complete();
    }

    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      // Back is Cancel: this box closes when the reader has answered.
      builder: (c) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (did, _) => did ? null : stop(),
        child: AlertDialog(
          title: Text(tr('Vesopa Reader {0} (Stripe test mode)', [money(amount)])),
          content: ValueListenableBuilder<String>(valueListenable: prompt, builder: (_, p, _) => Text(p)),
          actions: [TextButton(onPressed: stop, child: Text(tr('Cancel')))],
        ),
      ),
    ));
    var st = const ReaderStripeTest('none');
    final res = await VesopaReaders.run(api, r, kind: 'pay', amountMinor: amount, cancel: cancel.future, onPrompt: (p, _) => prompt.value = p);
    if (res.approved) {
      prompt.value = tr('Approved on the reader. Stripe test mode…');
      st = await VesopaReaders.stripeTest(api, r, res, amount);
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    prompt.dispose();
    if (!res.approved) {
      if (mounted) setState(() => _problem = res.status == 'cancelled' ? null : (res.message ?? tr('The Vesopa Reader did not approve it. Try again.')));
      return;
    }
    if (st.state != 'succeeded' || st.id == null) {
      if (mounted) setState(() => _problem = tr('The reader approved it, but Stripe test mode said: {0}. The bill is still open: try again.', [st.message ?? st.state]));
      return;
    }
    final id = 'vr-${DateTime.now().microsecondsSinceEpoch}';
    _take(Tender(id: id, amountMinor: amount, kind: 'machine', at: DateTime.now(), clerk: clerk, reference: 'test:${st.id}'));
  }

  /// Vesopa Reader Training: a test payment on the venue's Vesopa Reader. No money is taken and
  /// the bill stays open, so it is never a tender.
  Future<void> _training(int amount) async {
    final r = VesopaReaders.current;
    if (r == null || _busy) return;
    await showReaderRun(context, ref.read(apiProvider), r, kind: 'pay', amountMinor: amount);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Training only: no money was taken and the bill is still open.'))));
  }

  Future<void> _card(String via, {int? amount}) => _once(() async {
        if (await _another()) await _cardNow(via, amount: amount);
      });

  Future<void> _cardNow(String via, {int? amount}) async {
    final bill = _bill;
    if (bill == null || !mounted) return;
    // The card screen at once, so the press is seen to have been heard.
    setState(() {
      _via = via;
      _cardAmount = (amount ?? bill.dueMinor).clamp(1, bill.dueMinor);
      _tip = _presetTip;
      _step = PayStep.preparing;
    });
    void notNow(String why) {
      if (!mounted) return;
      setState(() {
        _step = null;
        _problem = why;
      });
    }

    if (via == 'machine' && ref.read(tapProvider).config.tapProvider == 'stripe' && GoTerminalChoice.current == null) {
      // Not asked yet this session: ask before sending anything.
      if (StripeMachines.usable.value == null) await StripeMachines.refresh(ref.read(apiProvider));
      if (!mounted) return;
      if (_noMachine(ref.read(tapProvider).config)) {
        if (_readerSaleReady(ref.read(tapProvider).config)) {
          setState(() => _step = null);
          return _readerSale(amount ?? bill.dueMinor);
        }
        return notNow('${VesopaReaders.current != null && StripeMachines.environment == 'live'
            ? tr('The Vesopa Reader takes test payments only: it is not a certified card machine, so it can\'t take real money.')
            : tr('This venue has no card machine Vesopa Go can send a payment to (a WisePOS E, S700 or S710).')} ${_otherWays(ref.read(tapProvider).config)}');
      }
    }
    final payments = ref.read(paymentsProvider);
    if (via == 'tap') {
      final manager = ref.read(tapProvider).clerk?.can(TillPermission.isManager) ?? false;
      final why = payments is StripeTapToPay ? await payments.whyUnavailable(manager: manager) : await payments.whyUnavailable();
      if (!mounted) return;
      if (why != null) {
        // A Stripe venue never pretends (owner, 2026-11-07: the sales were
        // test:… tenders that never reached Stripe). Stripe's sandbox is the
        // real test: on a device without Tap to Pay (an iPad), the payment
        // goes to the venue's Stripe reader instead, simulated or real.
        if (payments is StripeTapToPay) {
          // Nobody has set this iPhone up yet, or there is no reader to take it
          // instead: said here, with the bill still open.
          if (why == tapNeedsManager || _noMachine(ref.read(tapProvider).config)) return notNow(why);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{0} Taking it on the Stripe card machine.', [why]))));
          return _cardNow('machine', amount: amount);
        }
        // A test venue (the Kitchen, a practice copy) may pretend, so the
        // whole sale can be tried on an iPad (owner, 2026-11-02).
        if (ref.read(tapProvider).config.testVenue) {
          setState(() => _step = null);
          return _testTap(why, amount ?? bill.dueMinor);
        }
        return notNow(tr('{0} Use the card machine or cash.', [why]));
      }
    }
    // The venue's tip (back office), chosen by the customer on a screen of
    // their own, before the card.
    final config = ref.read(tapProvider).config;
    var tip = _presetTip;
    if (tip == 0 && (widget.tips ?? (config.tips && config.go.customerTip)) && config.tipPercents.isNotEmpty) {
      if (!mounted) return;
      final chosen = await askTip(context, dueMinor: bill.dueMinor, percents: config.tipPercents);
      if (chosen == null || !mounted) return;
      tip = chosen;
    }
    // Paid, in part or in full, while the customer chose: never more than is due.
    final now = _bill;
    if (now == null || now.dueMinor <= 0) return;
    _sendFirst(now);
    final control = PayControl(checkSignature: _checkSignature)
      ..onCancelRefused = () {
        if (!mounted) return;
        _leaving = false;
        setState(() => _cancelling = false);
        _cardIsIn();
      };
    final due = (amount ?? now.dueMinor).clamp(1, now.dueMinor);
    final api = ref.read(apiProvider);
    final clerk = ref.read(tapProvider).clerk?.name;
    final from = ref.read(tapProvider.notifier).terminalLabel;
    final terminal = via == 'machine' ? GoTerminalChoice.current : null;
    await _follow(
      via,
      due,
      tip,
      control,
      (onStep) => terminal != null
          // Another device running Go as a Card terminal (Settings).
          ? takeOnGoTerminal(
              api,
              terminal: terminal,
              amountMinor: due + tip,
              from: from,
              billRef: bill.id,
              clerk: clerk,
              onStep: onStep,
              control: control,
            )
          : payments.take(
              amountMinor: due,
              tipMinor: tip,
              billRef: bill.id,
              clerk: clerk,
              via: via,
              onStep: onStep,
              control: control,
            ),
    );
  }

  /// A card payment from its first message to its end, on the card screen.
  /// open_cards.dart keeps it and puts it on the bill; this only shows it, so
  /// nothing is lost when the page is no longer there.
  Future<void> _follow(String via, int amount, int tip, PayControl control, Future<PaymentOutcome?> Function(void Function(PayStep) onStep) take) async {
    setState(() {
      _via = via;
      _cardAmount = amount;
      _tip = tip;
      _presetTip = 0;
      _step = PayStep.preparing;
      _control = control;
      _sent = true;
      _cancelling = false;
      _leaving = false;
    });
    final items = _splitItems;
    final end = await _cards.follow(
      billId: widget.billId,
      amountMinor: amount,
      tipMinor: tip,
      via: via,
      items: items,
      control: control,
      take: () => take((st) {
        _toDisplay(st, via);
        if (mounted) setState(() => _step = st);
      }),
    );
    _control = null;
    _cancelling = false;
    _unask?.call();
    if (end != null) _toDisplay(null, via, result: end.outcome);
    if (!mounted) return end == null ? null : tellCardEnd(end);
    void leave(String said) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(said)));
      Navigator.of(context).pop();
    }

    if (end == null) return _leaving && Navigator.of(context).canPop() ? leave(_problem ?? tr('Cancelled. Nothing was taken.')) : null;
    if (end.paid) {
      _splitItems = const {};
      // The rail finishes on Complete before the receipt, as the till's.
      setState(() {
        _step = null;
        _cardStep = CardStep.done;
      });
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (mounted) setState(() => _cardStep = null);
      return _paid(end);
    }
    if (end.outcome!.result == PayResult.declined) GoSounds.play(ref.read(tapProvider).config.go, GoSound.declined);
    if (_leaving && !end.uncertain && Navigator.of(context).canPop()) {
      return leave(end.outcome!.message ?? tr('Cancelled. Nothing was taken.'));
    }
    // The same screen turns into its result, with what can be done next.
    setState(() {
      _step = null;
      _result = end.outcome;
      _resultNote = null;
      _asked = end.card;
    });
  }

  /// "Check payment status" on a payment nobody has answered for.
  Future<void> _checkResult() => _once(_check);

  /// The same from the bar on the bill, back on the card screen.
  Future<void> _checkOpen(OpenCard card) async {
    setState(() {
      _asked = card;
      _via = card.via;
      _cardAmount = card.amountMinor;
      _tip = card.tipMinor;
      _result = PaymentOutcome(PayResult.uncertain, paymentId: card.ref);
    });
    await _check();
  }

  Future<void> _check() async {
    final card = _asked;
    if (card == null) return;
    final gateway = ref.read(cardGatewayProvider)?.label ?? tr('The bank');
    setState(() => _resultNote = tr('Asking {0} what happened to this payment…', [gateway]));
    final end = await _cards.check(card);
    if (end.paid) {
      if (mounted) _closeResult();
      return _paid(end);
    }
    // Closed while it was asked: the bar on the bill has the answer.
    if (!mounted || _result == null) return;
    setState(() {
      if (!end.uncertain) _result = end.outcome;
      _resultNote = !end.uncertain
          ? null
          : end.outcome != null || _cards.isRunning(card)
              ? tr('{0} is still waiting on it. Check again in a moment.', [gateway])
              : tr('{0} could not say just now. Look at the card machine, or check again in a moment.', [gateway]);
    });
  }

  void _closeResult() => setState(() {
        _result = null;
        _resultNote = null;
      });

  /// What the clerk can do after a payment that did not go through.
  List<CardResultAction> _resultActions(Bill bill) {
    final r = _result?.result;
    final other = _otherCard(_via, ref.read(tapProvider).config);
    final again = _cardAmount.clamp(1, bill.dueMinor);
    void then(VoidCallback f) {
      _closeResult();
      f();
    }

    return [
      if (r == PayResult.uncertain && (_asked?.ref.isNotEmpty ?? false))
        (icon: Icons.manage_search_rounded, label: tr('Check payment status'), onPressed: _checkResult, primary: true),
      if (r != PayResult.uncertain) ...[
        (icon: Icons.refresh_rounded, label: tr('Try again'), onPressed: () => then(() => _card(_via, amount: again)), primary: true),
        if (other != null)
          (
            icon: _via == 'tap' ? Icons.point_of_sale_rounded : Icons.contactless_rounded,
            label: _via == 'tap' ? tr('Use the card machine') : _canTap ? tr('Use {0}', [tapName()]) : other.label,
            onPressed: () => then(() => other.take(again)),
            primary: false,
          ),
        (icon: Icons.qr_code_2_rounded, label: tr('QR Pay'), onPressed: () => then(() => _qr(again)), primary: false),
      ],
      // Apple 5.10: a receipt for the customer whether or not it went through.
      if (r == PayResult.declined || r == PayResult.cancelled)
        (icon: Icons.ios_share_rounded, label: tr('Send a receipt'), onPressed: () => _declineReceipt(bill), primary: false),
      (icon: Icons.support_agent_rounded, label: tr('Get help'), onPressed: () => launchUrl(Uri.parse('https://go.vesopa.com/support/'), mode: LaunchMode.externalApplication), primary: false),
      (icon: Icons.close_rounded, label: tr('Close'), onPressed: _closeResult, primary: false),
    ];
  }

  /// A receipt for a card payment that did not go through, for the customer
  /// by message, email or AirDrop (the system share sheet).
  Future<void> _declineReceipt(Bill bill) async {
    final s = ref.read(tapProvider);
    final r = _result;
    final when = DateTime.now();
    final text = [
      s.venue?.name ?? 'Receipt',
      '${when.day.toString().padLeft(2, '0')}/${when.month.toString().padLeft(2, '0')}/${when.year} ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}',
      '',
      'Card payment ${r?.result == PayResult.cancelled ? 'cancelled' : 'declined'}: ${money(_cardAmount + _tip)}',
      'No money was taken.',
      if (r?.paymentId != null) 'Reference: ${r!.paymentId}',
      'Bill: ${bill.name}',
    ].join('\n');
    await SharePlus.instance.share(ShareParams(text: text, subject: '${s.venue?.name ?? 'Vesopa'}: payment not taken'));
  }

  /// Whether Tap to Pay can take a card here (payment_tabs.dart).
  bool get _canTap => canTapHere(ref.read(tapProvider));

  /// What is left when a card cannot be taken, naming only what this device has.
  String _otherWays(TapConfig config) => otherWaysToPay(
      tap: _canTap, qr: !config.qrPay.known || config.qrPay.available, send: ref.read(tapProvider).venue?.mode == VenueMode.connected);

  /// The other way this device can take a card, beside [via]; null where there
  /// is none, so no key leads nowhere. A test venue may pretend on a device
  /// without Tap to Pay (owner, 2026-11-02), but never one on Vesopa Pay: the
  /// key marked as a test sent the bill to its real reader (2026-12-25).
  ({String label, void Function(int amount) take})? _otherCard(String via, TapConfig config) {
    if (config.bdQrOnly || (config.teya.any && config.tapProvider != 'stripe')) return null;
    if (via == 'tap') {
      final test = _readerSaleReady(config);
      if (_noMachine(config) && !test) return null;
      return (label: test ? tr('Vesopa Reader (test)') : tr('Card machine'), take: (amount) => _card('machine', amount: amount));
    }
    if (_canTap) return (label: tapName(), take: (amount) => _card('tap', amount: amount));
    if (config.testVenue && config.tapProvider != 'stripe') {
      return (label: tr('Test payment'), take: (amount) => _once(() => _testTap(tapToPayWhyNot(config) ?? '', amount)));
    }
    return null;
  }

  /// A pretend Tap to Pay on a device without it, at a test venue only: the
  /// customer's screens as for a real one, and the tender marked as a test.
  Future<void> _testTap(String why, int amount) async {
    final bill = _bill;
    if (bill == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Test Tap to Pay')),
        content: Text(tr('{0}\n\nThis is a test venue, so a pretend payment of {1} can be taken instead. No card is read and no money moves.', [why, money(amount)])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(key: const ValueKey('test-tap-go'), onPressed: () => Navigator.pop(c, true), child: Text(tr('Take a test payment'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _sendFirst(bill);
    setState(() {
      _via = 'tap';
      _problem = null;
      _testing = true;
      _cardAmount = amount.clamp(1, bill.dueMinor);
      _tip = _presetTip;
      _presetTip = 0;
    });
    // Every step the till shows, so the whole payment can be seen on an iPad.
    for (final (step, ms) in const [(CardStep.starting, 700), (CardStep.present, 1600), (CardStep.pin, 1100), (CardStep.processing, 900), (CardStep.done, 900)]) {
      if (!mounted) return;
      setState(() => _cardStep = step);
      await Future<void>.delayed(Duration(milliseconds: ms));
    }
    if (!mounted) return;
    setState(() {
      _cardStep = null;
      _testing = false;
    });
    final id = 'test-${DateTime.now().microsecondsSinceEpoch}';
    _take(Tender(id: id, amountMinor: _cardAmount, tipMinor: _tip, kind: 'tap', at: DateTime.now(), clerk: ref.read(tapProvider).clerk?.name ?? '', reference: 'test:$id'));
  }

  /// The till's card screen for the payment going on, or how it ended.
  Widget _cardScreen(BuildContext context) {
    final config = ref.read(tapProvider).config;
    final machine = _via == 'machine';
    final mapped = _step == null ? null : cardStepOf(_step!, machine: machine);
    final step = _cardStep ?? mapped?.step ?? CardStep.starting;
    final words = switch (_cardStep) {
      CardStep.starting => tr('Setting up the payment'),
      CardStep.present => machine ? tr('Ask the customer to tap, insert or swipe on the card machine') : tr('Ask the customer to hold their card or phone at the top of this device'),
      CardStep.pin => tr('The customer is entering their PIN'),
      CardStep.processing => tr('Authorising with the bank'),
      CardStep.done => tr('Payment approved'),
      // An iPhone being set up: how far it has got (Apple 3.9.1).
      null when _step == PayStep.activating => switch (StripeTapToPay.setUpProgress.value) {
          final done? => tr('Getting {0} ready on this device: {1}%', [tapName(), (done * 100).round()]),
          null => tr('Getting {0} ready on this device', [tapName()]),
        },
      null => mapped?.detail,
    };
    final bill = ref.read(tapProvider).bills[widget.billId];
    final running = _result == null && step != CardStep.done;
    // Cancel while the machine waits for the card or the PIN (Dojo: cancel
    // from the till; the machine refuses once the card is in, ERR-422).
    // Stripe's Tap to Pay can be called off too, while it gets ready or waits
    // for the card (owner, 2026-11-08: "cannot cancel, go back or retry").
    final stripeTap = !machine && ref.read(cardGatewayProvider) == CardGateway.stripe;
    final cancellable = running && _control != null &&
        ((machine && const {PayStep.onMachine, PayStep.pin, PayStep.cancelling}.contains(_step)) ||
            (stripeTap && const {PayStep.preparing, PayStep.activating, PayStep.waitingForCard, PayStep.pin}.contains(_step)));
    // Turn to the customer while Tap to Pay waits for their card, as Dojo's
    // and Apple's guides show the merchant turning the iPhone round.
    final turnable = !machine && (_result != null || _testing || _step == PayStep.waitingForCard || _step == PayStep.confirming || _cardStep != null);
    if (!turnable && _facing) _facing = false;
    final screen = CardPayScreen(
      topInset: _facing ? 84 : 0,
      facing: _facing,
      amountMinor: _cardAmount + _tip,
      heading: _facing ? (ref.read(tapProvider).venue?.name ?? tr('Pay by card')) : (machine ? tr('Card machine') : tapName()),
      step: step,
      detail: _facing && step == CardStep.present ? tr('Hold your card or phone flat against the top of this device') : words,
      device: _facing ? null : (machine ? tr("The venue's card machine") : ref.read(tapProvider.notifier).terminalLabel),
      partner: _facing || config.softwareHouseId.isEmpty || ref.read(cardGatewayProvider) == CardGateway.stripe ? null : tr('Software house {0}{1}', [config.softwareHouseId, config.resellerId.isEmpty ? '' : ' · Reseller ${config.resellerId}']),
      result: _result,
      resultNote: _facing ? null : _resultNote,
      actions: bill == null || _facing ? const [] : _resultActions(bill),
      test: _testing,
      machine: machine,
      online: _facing ? null : ref.watch(tapProvider).online,
      onCancel: cancellable && !_facing ? _cancelPayment : null,
      cancelling: _cancelling,
      onTurnToCustomer: turnable && running && !_facing ? () => _turn(true) : null,
    );
    final shown = Theme(
      data: Tp.theme(Brightness.dark, font: Theme.of(context).textTheme.bodyMedium?.fontFamily),
      child: Builder(builder: (context) {
        final reduce = MediaQuery.of(context).disableAnimations;
        return Stack(children: [
          // A half turn about the screen's centre, on Apple's emphasised
          // curve, so the customer across the counter reads it upright.
          TweenAnimationBuilder<double>(
            tween: Tween(end: _facing ? 1 : 0),
            duration: reduce ? Duration.zero : const Duration(milliseconds: 620),
            curve: kEmphasised,
            builder: (context, v, child) => Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateZ(v * 3.14159265)
                ..scaleByDouble(1 - 0.08 * (1 - (2 * v - 1).abs()), 1 - 0.08 * (1 - (2 * v - 1).abs()), 1, 1),
              child: child,
            ),
            child: screen,
          ),
          // The clerk's side stays the clerk's: turn back, or cancel.
          if (_facing)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Wrap(alignment: WrapAlignment.center, spacing: 12, runSpacing: 8, children: [
                    FilledButton.tonalIcon(
                      key: const ValueKey('turn-back'),
                      onPressed: () => _turn(false),
                      icon: const Icon(Icons.screen_rotation_alt_rounded),
                      label: Text(tr('Turn back')),
                    ),
                    // The clerk can still stop it without turning the screen back.
                    if (cancellable)
                      TextButton.icon(
                        key: const ValueKey('cancel-facing'),
                        onPressed: _cancelling ? null : _cancelPayment,
                        style: TextButton.styleFrom(foregroundColor: Tp.danger),
                        icon: const Icon(Icons.close_rounded),
                        label: Text(_cancelling ? tr('Cancelling…') : tr('Cancel')),
                      ),
                  ]),
                ),
              ),
            ),
        ]);
      }),
    );
    // Back leaves only when no money can be on its way.
    return PopScope(
      canPop: _control == null && (_cardStep == null || _testing) && _result?.result != PayResult.uncertain,
      onPopInvokedWithResult: (did, _) => did ? null : _back(),
      child: shown,
    );
  }

  void _turn(bool facing) {
    HapticFeedback.mediumImpact();
    setState(() => _facing = facing);
  }

  /// QR Pay: the customer scans and pays on their own phone.
  Future<void> _qr(int amount) => _once(() async {
        if (await _another()) await _qrNow(amount);
      });

  Future<void> _qrNow(int amount) async {
    final bill = _bill;
    if (bill == null || !mounted) return;
    final config = ref.read(tapProvider).config;
    if (config.qrPay.known && !config.qrPay.available) {
      setState(() => _problem = tr('QR Pay needs an online card key. Set one in the back office under Card Payments, Online checkout, and switch QR Pay on there.'));
      return;
    }
    _sendFirst(bill);
    final clerk = ref.read(tapProvider).clerk?.name ?? '';
    // A member's email, for the Email link key.
    String? email;
    final member = bill.member;
    if (member != null && member.number.isNotEmpty) {
      try {
        final rows = await ref.read(apiProvider).customers(member.number);
        for (final r in rows) {
          if (r is Map && '${r['id']}' == member.id) email = r['email'] as String?;
        }
      } catch (_) {}
    }
    if (!mounted) return;
    final paid = await showQrPay(context, bill: bill, amountMinor: amount.clamp(1, bill.dueMinor), customerName: member?.name, customerEmail: email);
    if (paid == null) return;
    _take(Tender(
      id: 'qr-${paid.intentId}',
      amountMinor: paid.amountMinor,
      kind: 'qr',
      at: DateTime.now(),
      clerk: clerk,
      reference: 'qr:${paid.intentId}',
    ));
  }

  /// A card taken on a machine Go is not connected to (the till's Manual
  /// card): recorded as card, after the clerk confirms it went through.
  Future<void> _manualCard(int amount) => _once(() async {
        if (await _another()) await _manualNow(amount);
      });

  Future<void> _manualNow(int amount) async {
    final bill = _bill;
    if (bill == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Card {0} on another machine?', [money(amount)])),
        content: Text(tr('Only when the card machine has printed an approved slip for it.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('It was approved'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _sendFirst(bill);
    final id = 'manual-${DateTime.now().microsecondsSinceEpoch}';
    _take(Tender(id: id, amountMinor: amount, kind: 'machine', at: DateTime.now(), clerk: ref.read(tapProvider).clerk?.name ?? '', reference: 'manual:$id'));
  }

  /// Split bill: how many ways; each share goes on the pad.
  /// Items picked with Split bill by item: the next tender pays for them.
  Map<String, int> _splitItems = const {};

  /// The split as built on the split screen, kept while it is being paid so
  /// the next share is ready (split_sheet.dart, owner 2026-11-07).
  GoSplitPlan? _plan;

  /// Which share of [_plan] the next payment is for.
  int? _planShare;

  /// The amount the pad shows next (the next share).
  final _padPreset = ValueNotifier<int>(0);

  /// Split bill, as the till's: by item, equally or by amount, with names,
  /// one item moved at a time, a bill (and QR code) per share and Pay now.
  /// The share being paid goes on the pad.
  Future<int?> _split() async {
    final bill = _bill;
    if (bill == null) return null;
    final go = ref.read(tapProvider).config.go;
    final plan = _plan ??= GoSplitPlan(
      method: switch (go.splitDefault) {
        'equally' => GoSplitMethod.equally,
        'amount' when go.splitByAmount => GoSplitMethod.amount,
        _ => GoSplitMethod.items,
      },
    );
    final r = await Navigator.of(context).push<GoSplitResult>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => GoSplitSheet(bill: bill, options: go, plan: plan),
    ));
    if (r == null || !mounted) return null;
    if (r.print != null) {
      final amounts = plan.amounts(bill);
      final which = r.print == -1 ? [for (var i = 0; i < amounts.length; i++) i] : [r.print!];
      for (final i in which) {
        if (!mounted) break;
        await printShareBill(
          context,
          ref,
          bill,
          title: plan.labelOf(i),
          rows: _shareRows(bill, plan, i, amounts.length),
          amountMinor: amounts[i],
          shareKey: 's${i + 1}',
        );
      }
      return null;
    }
    final pay = r.pay;
    if (pay == null) return null;
    return _readyShare(bill, plan, pay);
  }

  /// Put share [index] on the pad: its amount, and the items it pays for.
  int _readyShare(Bill bill, GoSplitPlan plan, int index) {
    final amounts = plan.amounts(bill);
    setState(() {
      _planShare = index;
      _splitItems = plan.itemsOf(index);
    });
    return amounts[index].clamp(1, bill.dueMinor);
  }

  List<(String, int)> _shareRows(Bill bill, GoSplitPlan plan, int index, int count) {
    if (plan.method == GoSplitMethod.items && index < plan.shares.length) {
      return [
        for (final e in plan.shares[index].items.entries)
          for (final l in bill.lines)
            if (l.id == e.key) ('${e.value} x ${l.product.name}', l.unitMinor * e.value),
      ];
    }
    if (plan.method == GoSplitMethod.equally) {
      return [for (final l in bill.lines) if (l.unpaidQuantity > 0) ('[1/$count] ${l.product.name}', 0)];
    }
    return [(tr('Part of {0}', [bill.name]), 0)];
  }

  /// After a share is paid: Newbridge's "Process payment for the next bill of
  /// the split?", by name and amount (back office: Splitting a bill).
  Future<void> _afterShare() async {
    final bill = _bill;
    final plan = _plan;
    final done = _planShare;
    if (bill == null || plan == null || done == null) return;
    plan.paid.add(done);
    _planShare = null;
    final amounts = plan.amounts(bill);
    final next = [for (var i = 0; i < amounts.length; i++) i].where((i) => !plan.paid.contains(i)).firstOrNull;
    if (next == null || !ref.read(tapProvider).config.go.splitNextPrompt || !mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.call_split_rounded, size: 36),
        title: Text(tr('Pay the next share?')),
        content: Text(tr('{0}: {1}\n{2} still to pay on this bill.', [plan.labelOf(next), money(amounts[next]), money(bill.dueMinor)]),
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Not now'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Yes, take it'))),
        ],
      ),
    );
    if (!mounted) return;
    if (yes == true) {
      _padPreset.value = 0;
      _padPreset.value = _readyShare(bill, plan, next);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _gratuity() async {
    final bill = _bill;
    final config = ref.read(tapProvider).config;
    if (bill == null) return;
    final tip = await askGratuity(context,
        onMinor: bill.dueMinor, percents: config.tipPercents.isEmpty ? const [5, 10, 12.5, 15, 20] : config.tipPercents, current: _presetTip);
    if (tip != null && mounted) setState(() => _presetTip = tip);
  }

  Future<void> _points(Bill bill) async {
    final member = bill.member;
    if (member == null) return;
    final taken = await askPoints(context, ref, member: member, dueMinor: bill.dueMinor, billId: bill.id);
    if (taken == null || taken <= 0 || !mounted) return;
    _sendFirst(bill);
    _take(Tender(id: 'points-${DateTime.now().microsecondsSinceEpoch}', amountMinor: taken, kind: 'points', at: DateTime.now(), clerk: ref.read(tapProvider).clerk?.name ?? '', reference: 'points'));
  }

  /// A gift card or a deposit towards the bill, as the till takes them.
  Future<void> _codeTender(String kind) async {
    final bill = _bill;
    if (bill == null) return;
    final taken = await askCodeTender(context, ref, kind: kind, dueMinor: bill.dueMinor, billId: bill.id);
    if (taken == null || taken <= 0 || !mounted) return;
    _sendFirst(bill);
    _take(Tender(
      id: '$kind-${DateTime.now().microsecondsSinceEpoch}',
      amountMinor: taken,
      kind: kind,
      at: DateTime.now(),
      clerk: ref.read(tapProvider).clerk?.name ?? '',
      reference: kind,
    ));
  }

  @override
  Widget build(BuildContext context) {
    // Not known yet, for want of a connection: asked again once it is back.
    whenBack(ref, () {
      if (_result?.result == PayResult.uncertain) unawaited(_checkResult());
    });
    if (_done != null) return _Approved(sale: _done!);
    // The customer's screens stay dark whatever the appearance.
    if (_step != null || _cardStep != null || _result != null) {
      return ValueListenableBuilder<double?>(valueListenable: StripeTapToPay.setUpProgress, builder: (context, _, _) => _cardScreen(context));
    }

    ref.listen(qrBillPaymentsProvider.select((m) => m[widget.billId]), (_, paid) => _takeQrBill(paid));
    final bill = ref.watch(tapProvider.select((s) => s.bills[widget.billId]));
    final settings = ref.watch(liteSettingsProvider);
    final config = ref.watch(tapProvider.select((s) => s.config));
    if (bill == null) {
      return Scaffold(appBar: AppBar(), body: Center(child: Text(tr('This sale is closed.'))));
    }
    // Apple (review 5.1, 5.2; HIG): on an iPhone, Tap to Pay on iPhone is the
    // first payment option, named so, whether or not it is set up yet (the
    // button sets it up); the card machine is the second.
    // Where it cannot work (an iPad, a copy without Apple's permission, an
    // iPhone too old for it, a venue without Vesopa Pay) it is not a key at all.
    final canTap = _canTap;
    final iPhoneTap = defaultTargetPlatform == TargetPlatform.iOS && canTap;
    final chosen = cardVia(settings, config, tablet: GoDevice.isIpad);
    // QR Pay chosen for this device: the Card key is QR Pay (Apple's rule
    // keeps Tap to Pay on iPhone first on an iPhone; QR Pay is then second).
    final qrFirst = chosen == 'qr' && !iPhoneTap && !config.bdQrOnly;
    var via = iPhoneTap ? 'tap' : (chosen == 'qr' ? cardVia(settings.copyWith(cardVia: ''), config, tablet: GoDevice.isIpad) : chosen);
    // A Stripe venue whose readers Go cannot drive (an M2, a phone listed as a reader): the Card key
    // is never the card machine, even when this device's setting says so (owner's £0.66, 2026-12-08).
    // In Stripe's sandbox a paired Vesopa Reader stands in for the card machine (_readerSale).
    // With no Tap to Pay here either, the Card key is QR Pay (2026-12-25: it sent
    // the clerk to Tap to Pay, and Tap to Pay sent them back).
    final noReader = _noMachine(config) && !_readerSaleReady(config);
    if (via == 'machine' && noReader && canTap) via = 'tap';
    final qrKey = config.bdQrOnly || qrFirst || (via == 'machine' && noReader && config.qrPay.available);
    // QR Pay first: the card route this device would otherwise use is second.
    final other = !qrFirst
        ? _otherCard(via, config)
        : via == 'machine' && noReader
            ? null
            : (label: via == 'tap' ? tapName() : tr('Card machine'), take: (int amount) => _card(via, amount: amount));
    final notes = CashNote.listFrom(config.cashNotes);
    final board = TillPayBoard(
      bill: bill,
      allowCash: config.allowCash,
      notes: notes.isNotEmpty ? notes : [for (final n in settings.cashButtons) CashNote(valueMinor: n, label: money(n))],
      problem: _problem,
      tipMinor: _presetTip,
      actions: PayActions(
        cash: _cash,
        // Bangladesh (2026-12-09): QR Pay through BosheBoshe is how customers
        // pay (bKash, Nagad, Rocket or card on their own phone); no Tap to
        // Pay, card machine or Google Pay there.
        card: qrKey ? _qr : (amount) => _card(via, amount: amount),
        cardLabel: qrKey ? tr('QR Pay') : iPhoneTap || config.bangladesh ? tapName() : tr('Card'),
        otherCard: other?.take,
        otherCardLabel: other?.label,
        qrPay: qrKey ? null : _qr,
        training: VesopaReaders.current == null || config.bangladesh ? null : _training,
        googlePay: !config.bangladesh && (_googlePay != null || _debugShowGooglePay) ? _takeGooglePay : null,
        manualCard: config.bangladesh ? _qr : _manualCard,
        split: _split,
        preset: _padPreset,
        voucher: () => askVoucher(context, ref, bill),
        giftCard: () => _codeTender('giftcard'),
        deposit: () => _codeTender('deposit'),
        // The member's points towards the bill, as the till's Points key.
        points: bill.member == null ? null : () => _points(bill),
        discount: () => discountBill(context, ref, bill),
        customer: () => attachCustomer(context, ref, bill.id),
        gratuity: _gratuity,
        printBill: () => printBill(context, ref, bill),
      ),
    );
    final open = [for (final c in ref.watch(openCardsProvider)) if (c.billId == widget.billId) c];
    // The till's two tabs: paying, and the bill as it will print.
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        // The till's payment board: a black canvas in Night, stone in Day.
        backgroundColor: PayPalette.of(context).canvas,
        appBar: AppBar(
          backgroundColor: PayPalette.of(context).canvas,
          title: Text(tr('Payment')),
          bottom: TabBar(tabs: [Tab(text: tr('Pay')), Tab(text: tr('Check'))]),
        ),
        body: SafeArea(
          child: TabBarView(children: [
            open.isEmpty
                ? board
                : Column(children: [
                    for (final c in open) OpenCardBar(card: c, onCheck: _busy ? null : () => _once(() => _checkOpen(c))),
                    Expanded(child: board),
                  ]),
            CheckView(
              bill: bill,
              presetTipMinor: _presetTip,
              onRemoveMember: () => ref.read(tapProvider.notifier).setMember(bill.id, null),
              actions: [
                (icon: Icons.print_rounded, label: tr('Print bill'), onTap: () => printBill(context, ref, bill)),
                (icon: Icons.qr_code_2_rounded, label: tr('QR Pay'), onTap: bill.dueMinor > 0 ? () => _qr(bill.dueMinor) : null),
                (icon: Icons.person_search_rounded, label: bill.member == null ? tr('Customer') : tr('Change customer'), onTap: () => attachCustomer(context, ref, bill.id)),
                (icon: Icons.percent_rounded, label: tr('Discount'), onTap: () => discountBill(context, ref, bill)),
                (icon: Icons.confirmation_number_rounded, label: tr('Voucher'), onTap: () => askVoucher(context, ref, bill)),
                (icon: Icons.volunteer_activism_rounded, label: tr('Gratuity'), onTap: _gratuity),
                (icon: Icons.card_giftcard_rounded, label: tr('Gift Card'), onTap: bill.dueMinor > 0 ? () => _codeTender('giftcard') : null),
                (icon: Icons.stars_rounded, label: tr('Points'), onTap: bill.member != null && bill.dueMinor > 0 ? () => _points(bill) : null),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}

/// The customer's tip: a centred screen of their own, the venue's percentages
/// as big keys, and no tip as plainly as any of them. Answers the tip in
/// pence, or null if the clerk takes the device back.
Future<int?> askTip(BuildContext context, {required int dueMinor, required List<double> percents}) =>
    Navigator.of(context).push<int>(PageRouteBuilder(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => Theme(data: Tp.theme(Brightness.dark), child: _TipScreen(dueMinor: dueMinor, percents: percents)),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));

class _TipScreen extends StatelessWidget {
  const _TipScreen({required this.dueMinor, required this.percents});
  final int dueMinor;
  final List<double> percents;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    int tipOf(double p) => (dueMinor * p / 100).round();
    String pc(double p) => p % 1 == 0 ? p.toStringAsFixed(0) : p.toString();
    return Scaffold(
      backgroundColor: context.goDeep,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(tr('Add a tip?'), textAlign: TextAlign.center, style: t.displaySmall?.copyWith(fontWeight: FontWeight.w900, color: Colors.white)),
                const SizedBox(height: 8),
                Text(tr('Your bill is {0}', [money(dueMinor)]), textAlign: TextAlign.center, style: t.titleLarge?.copyWith(color: context.goMuted)),
                const SizedBox(height: 32),
                Wrap(alignment: WrapAlignment.center, spacing: 14, runSpacing: 14, children: [
                  for (final p in percents)
                    SizedBox(
                      width: 180,
                      height: 120,
                      child: FilledButton(
                        style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                        onPressed: () => Navigator.pop(context, tipOf(p)),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text('${pc(p)}%', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900)),
                          Text(money(tipOf(p)), style: const TextStyle(fontSize: 16, fontFeatures: Tp.tabular)),
                        ]),
                      ),
                    ),
                ]),
                const SizedBox(height: 18),
                OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(64)), onPressed: () => Navigator.pop(context, 0), child: Text(tr('No tip'))),
                const SizedBox(height: 28),
                TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Back to the clerk'))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Approved extends ConsumerWidget {
  const _Approved({required this.sale});
  final SaleRecord sale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final cash = sale.payments.every((p) => !p.isCard);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
              const Center(child: ApprovedBurst()),
              const SizedBox(height: 12),
              Text(cash ? tr('Paid') : tr('Payment approved!'), textAlign: TextAlign.center, style: t.headlineMedium),
              // A test card (never in a practice venue): no goods go out for it.
              if (sale.testMinor > 0)
                Text(
                  sale.isTest ? tr('TEST PAYMENT: NO MONEY WAS TAKEN') : tr('Test card payment {0}: no money was taken', [money(sale.testMinor)]),
                  key: const ValueKey('test-payment'),
                  textAlign: TextAlign.center,
                  style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 6),
              if (sale.changeMinor > 0) ...[
                Text(tr('Change'), textAlign: TextAlign.center, style: t.titleMedium),
                Text(money(sale.changeMinor),
                    key: const ValueKey('change'),
                    textAlign: TextAlign.center,
                    style: t.displayMedium?.copyWith(fontWeight: FontWeight.w900, color: context.goLimeInk, fontFeatures: Tp.tabular)),
              ] else
                Text(tr('{0} · receipt {1}', [money(sale.totalMinor), sale.number]), textAlign: TextAlign.center, style: t.titleMedium),
              // A sale with no member on it: tap a loyalty card on the Vesopa Reader to earn.
              const SizedBox(height: 12),
              TapToEarn(orderId: sale.id, spendMinor: sale.totalMinor),
              // Only for a card this device or its machine read: a QR payment
              // goes through its own provider.
              if (sale.payments.any((p) => p.kind == 'tap' || p.kind == 'machine')) ...[
                const SizedBox(height: 14),
                const Center(child: GatewayBadge()),
              ],
              // The customer's choice of receipt (back office: Customer
              // hand-over), as big keys they can press themselves.
              if (ref.watch(tapProvider.select((s) => s.config.go.customerReceiptChoice))) ...[
                const SizedBox(height: 28),
                Text(tr('Would you like a receipt?'), textAlign: TextAlign.center, style: t.titleLarge),
                const SizedBox(height: 12),
                Row(children: [
                  for (final (icon, label, onTap) in [
                    (Icons.print_rounded, tr('Print'), () => printReceipt(context, ref, sale)),
                    (Icons.email_rounded, tr('Email'), () => emailReceipt(context, ref, sale.id)),
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(88)),
                          onPressed: onTap,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 28), const SizedBox(height: 6), Text(label)]),
                        ),
                      ),
                    ),
                ]),
                // Short and plain (owner, 2026-10-28), under the two keys.
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                    child: Text(tr('No thanks')),
                  ),
                ),
              ],
              const SizedBox(height: 28),
              FilledButton(
                key: const ValueKey('new-sale'),
                onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                child: Text(tr('New sale')),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.receipt_long_rounded),
                label: Text(tr('Receipt')),
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  showDragHandle: true,
                  useSafeArea: true,
                  builder: (c) => ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), shrinkWrap: true, children: [
                    ReceiptPaper(sale: sale),
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => printReceipt(c, ref, sale),
                          icon: const Icon(Icons.print_rounded),
                          label: Text(tr('Print')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => emailReceipt(c, ref, sale.id),
                          icon: const Icon(Icons.email_rounded),
                          label: Text(tr('Email')),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

