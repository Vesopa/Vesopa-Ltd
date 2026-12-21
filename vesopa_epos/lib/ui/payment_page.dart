import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../data/commerce.dart';
import '../data/gift_top_up.dart';
import '../data/price_level_controller.dart';
import '../data/earning.dart';
import '../data/training_mode.dart';
import '../data/local/database.dart';
import '../data/order_repository.dart';
import '../data/pricing_engine.dart';
import '../data/staff_session.dart';
import '../data/membership.dart';
import '../data/memberships_api.dart' show MembershipsException, MemberPlan;
import '../data/tender_engine.dart';
import '../data/split_portions.dart' show decodeLineIds;
import '../data/customer_display.dart';
import '../data/customer_display_control.dart';
import '../data/till_settings.dart';
import '../main.dart';
import '../payments/card_log.dart';
import '../payments/connect_pac.dart';
import '../payments/dojo_config.dart';
import '../payments/dojo_desktop.dart';
import '../payments/payment_provider.dart';
import '../payments/teya_provider.dart';
import '../payments/teya_receipt.dart';
import '../payments/teya_sdk.dart';
import '../payments/vesopa_reader_till.dart';
import '../data/kitchen_printing.dart';
import '../printing/print_service.dart';
import '../printing/print_targets.dart';
import '../printing/receipt_builder.dart';
import 'card_checkout_page.dart';
import 'customer_picker.dart' show pickCustomer;
import 'membership_gate.dart';
import 'membership_prompt.dart';
import 'printers_page.dart' show printerSettingsProvider;
import 'card_payment_dialog.dart';
import 'confirm_tender_dialog.dart';
import 'discount_dialog.dart';
import 'redemption_dialogs.dart';
import 'split_bill_sheet.dart';
import 'widgets/customer_card.dart';
import '../data/cash_tally.dart';
import 'till_actions.dart';
import 'void_dialog.dart';
import 'widgets/cash_notes_panel.dart';
import '../data/screens.dart';
import 'sale_page.dart' show productsProvider, dealsProvider, askTillField;
import '../data/product_extras.dart';
import '../data/split_options.dart';
import '../data/staff_drinks.dart';
import '../data/terminal_identity.dart' show terminalNameProvider;
import 'widgets/pay_check_panel.dart';
import 'widgets/programmed_bar.dart';
import 'widgets/till_top_bar.dart' show VenueTopBarBody;
import 'widgets/pos_message.dart';
import 'widgets/tender_panel.dart';
import 'receipts_page.dart' show receiptListProvider;
import 'theme.dart';
import '../data/till_permissions.dart';
import 'permission_gate.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Private so it does not collide with the basket panel's exported `money`,
/// which sale_page imports.
String _money(int minor) =>
    NumberFormat.currency(locale: 'en_GB', symbol: '£').format(minor / 100);

/// Tender screen. Everything here writes locally and settles immediately —
/// taking money must never wait on the network.
class PaymentPage extends ConsumerStatefulWidget {
  const PaymentPage({
    super.key,
    required this.orderId,
    required this.onSettled,
    this.initialSplitWays = 0,
    this.openSplit = false,
  });

  final String orderId;
  final VoidCallback onSettled;

  /// Open with the bill already divided this many ways — how the tables screen
  /// hands over a "split evenly" request. 0 means no split.
  final int initialSplitWays;

  /// Open the split screen as soon as the bill has priced.
  ///
  /// For the Split key on the sale screen. A restaurant table asks to be
  /// divided *before* anybody comes to pay, so the key that says so should land
  /// on the split screen rather than on the payment board with Split to find.
  final bool openSplit;

  @override
  ConsumerState<PaymentPage> createState() => _PaymentPageState();
}

/// What the clerk chose when a held gift card could not be charged.
enum _CardTrouble { retry, takeOff, later }

class _PaymentPageState extends ConsumerState<PaymentPage> {
  /// What the clerk has keyed in, in minor units. Null means "no override", in
  /// which case a tender settles the whole outstanding balance.
  String _entry = '';

  void _key(String k) {
    setState(() {
      if (k == 'CL') {
        _entry = '';
      } else if (k == '.' && _entry.contains('.')) {
        return;
      } else {
        _entry += k;
      }
    });
  }

  @override
  void dispose() {
    // Leaving a bill unpaid gives back what was held on gift cards. The
    // payments on this screen go when it does, so a hold kept past here would
    // be money reserved for a payment the till no longer remembers. Spent
    // holds are left alone. Fire and forget: a hold the server never hears
    // about lapses by itself within the hour.
    final commerce = _heldWith;
    if (commerce != null) {
      for (final t in _tender.tenders) {
        final hold = t.holdId;
        if (hold != null && !_captured.contains(hold)) {
          unawaited(commerce.releaseGiftCard(hold).then((_) {}, onError: (_) {}));
        }
      }
    }
    super.dispose();
  }


  /// Get the just-closed sale onto the server and refresh the history, so the
  /// receipt shows up in the Receipts screen the moment it is paid instead of
  /// only after a manual refresh.
  ///
  /// The list is server-backed, so the sale has to reach the server first: we
  /// flush the outbox now rather than waiting for the periodic sync, then
  /// invalidate the list once that push has been attempted. If the till is
  /// offline the flush is a no-op and the sale stays queued — the receipt then
  /// appears when connectivity returns and the next flush lands, which is the
  /// best history can do without the network.
  ///
  /// The service and the container are read up front, before the page pops:
  /// this runs unawaited and the flush is slow, so by the time it finishes this
  /// State can be disposed — going through the root container rather than the
  /// widget's `ref` keeps the invalidation valid regardless.
  Future<void> _publishReceipt() async {
    final container = ProviderScope.containerOf(context, listen: false);
    await container.read(syncServiceProvider).flush();
    container.invalidate(receiptListProvider);
  }

  /// Print the receipt for the sale just settled, if the venue has asked for
  /// one on every sale.
  ///
  /// The till used to stop and ask. That question was being put to a clerk
  /// several hundred times a shift, over the head of the next customer, and
  /// the answer never changed within a venue — so the venue answers it once,
  /// in the back office, and the counter stops being interrupted.
  ///
  /// Nothing is lost by not asking: a customer who wants one is served from
  /// the Receipts screen or the Last Bill key, which is where somebody who
  /// changes their mind two minutes later was always going to be served from.
  ///
  /// Built from the just-settled *local* order, so it works even if the sale
  /// has not yet reached the server — the customer gets their receipt
  /// regardless of the network.
  /// Gift cards this bill topped up or spent, with what each holds now. Any
  /// at all and the receipt prints, automatic receipts or not.
  final _giftReceipt = <String, GiftCardBalance>{};

  Future<void> _autoPrintReceipt() async {
    final settings = ref.read(tillSettingsProvider);
    final gift = _giftReceipt.values.toList();
    if (!settings.receiptAutoPrint && gift.isEmpty) return;

    final printers = await ref.read(printerSettingsProvider.future);
    final printer = printers.receiptPrinter;
    if (printer == null && await _printOnTeyaMachine()) return;
    if (printer == null) {
      // Asked for automatic receipts on a till with no receipt printer. Worth
      // saying once, at the counter, rather than silently doing nothing: the
      // venue has switched something on that is not happening.
      if (mounted) {
        PosMessenger.error(
          context,
          settings.receiptAutoPrint
              ? tr('Automatic receipts are on, but no receipt printer is set up.')
              : tr('No receipt printer is set up for the gift card receipt.'),
        );
      }
      return;
    }

    final repo = ref.read(orderRepositoryProvider);
    final order = await repo.watchOrder(widget.orderId).first;
    final payments = await repo.paymentsFor(widget.orderId);
    final lines = await _receiptLines(repo);

    final branding = ref.read(brandingProvider);

    try {
      // ESC/POS straight down the wire rather than the PDF path the print
      // sheet uses. The sheet is a preview a clerk chose to open, so a system
      // print dialog is fine there; this one is meant to happen without anyone
      // touching the screen, and a dialog would defeat the whole setting.
      final service = PrintService(
        await ReceiptBuilder.create(paperWidthMm: printers.receiptWidthMm),
        PrinterSetup(
          printers: printers,
          shopName: branding.venueName.isNotEmpty
              ? branding.venueName
              : ref.read(sessionProvider).venueName,
          footer: branding.footerMessage,
          logo: branding.showLogo ? branding.logoBytes : null,
        ),
      );
      await service.printReceipt(
        order: order,
        lines: lines,
        payments: payments,
        giftCards: gift,
        tableName: order.tableNumber == null ? null : ref.read(tableNamerProvider)(order.tableNumber, roomId: order.roomId),
      );

      // The venue's own copy, if they asked for one. After the customer's, so
      // a printer that dies partway through has already produced the one that
      // has to be handed over.
      if (_wantsMerchantCopy(printers.merchantCopyWhen, payments)) {
        await service.printReceipt(
          order: order,
          lines: lines,
          payments: payments,
          target: PrintTarget.merchantCopy,
        );
      }
    } catch (e) {
      // The money is taken and the sale is recorded. A printer that will not
      // answer is worth telling the clerk about, and worth nothing more than
      // that — they can reprint from Receipts once it is back.
      if (mounted) PosMessenger.error(context, tr('Could not print receipt: {0}', [e]));
    }
  }

  /// Print a staff drink slip for every Staff item on the bill just paid, and
  /// send the codes to the back office (data/staff_drinks.dart).
  ///
  /// The slips print whatever the venue's receipt setting says: the slip is
  /// the drink, and without it the member of staff has nothing to redeem.
  Future<void> _issueStaffDrinks(String? servedBy) async {
    final products = ref.read(productsProvider).value ?? const <Product>[];
    final staffPlus = {
      for (final p in products)
        if (ProductExtras.decode(p.extras).staffItem) p.pluId,
    };
    if (staffPlus.isEmpty) return;
    final repo = ref.read(orderRepositoryProvider);
    final drinks = <StaffDrink>[];
    final now = DateTime.now();
    for (final l in await repo.watchLines(widget.orderId).first) {
      if (!staffPlus.contains(l.pluId) || l.quantity <= 0) continue;
      final count = l.quantity.round().clamp(1, 50);
      for (var i = 0; i < count; i++) {
        drinks.add(StaffDrink(
          code: newStaffDrinkCode(),
          productName: l.name,
          pluId: l.pluId,
          priceMinor: l.unitPriceMinor,
          issuedAt: now,
        ));
      }
    }
    if (drinks.isEmpty) return;
    final terminal = ref.read(terminalNameProvider);

    // Printed before it is sent: a slip printed with the internet down is
    // still a slip, and its code goes up when the back office answers.
    try {
      final printers = await ref.read(printerSettingsProvider.future);
      final branding = ref.read(brandingProvider);
      final service = PrintService(
        await ReceiptBuilder.create(paperWidthMm: printers.receiptWidthMm),
        PrinterSetup(
          printers: printers,
          shopName: branding.venueName.isNotEmpty ? branding.venueName : ref.read(sessionProvider).venueName,
          footer: branding.footerMessage,
        ),
      );
      await service.printStaffDrinkSlips(
        [
          for (final d in drinks)
            (code: d.code, printedCode: formatStaffDrinkCode(d.code), productName: d.productName),
        ],
        soldBy: servedBy,
        terminal: terminal,
      );
      if (mounted) {
        PosMessenger.success(
          context,
          drinks.length == 1 ? tr('Staff drink slip printed.') : tr('{0} staff drink slips printed.', [drinks.length]),
        );
      }
    } catch (e) {
      if (mounted) {
        PosMessenger.error(
          context,
          'The staff drink slip could not be printed ($e). The codes are in the back office under Staff Drinks: '
          '${drinks.map((d) => formatStaffDrinkCode(d.code)).join(', ')}',
        );
      }
    }
    await ref.read(staffDrinksProvider).issue(
          orderId: widget.orderId,
          drinks: drinks,
          soldBy: servedBy,
          terminal: terminal,
        );
  }

  /// Whether this sale earns the venue a copy of its own.
  ///
  /// "Card sales" is the common setting, and it means any card in the tender —
  /// a split bill settled part cash, part card is still the one a chargeback
  /// could later name.
  static bool _wantsMerchantCopy(
    MerchantCopyWhen when,
    List<Payment> payments,
  ) => switch (when) {
    MerchantCopyWhen.never => false,
    MerchantCopyWhen.everySale => true,
    MerchantCopyWhen.cardSales => payments.any(
      (p) => p.method.toLowerCase().contains('card'),
    ),
  };

  /// The bill's lines, less anything the back office keeps off the receipt.
  ///
  /// Only free lines can be hidden, and that restriction is the whole design:
  /// this setting exists for a kitchen instruction rung up as a product
  /// ("allergy — nut free"), which belongs on the ticket and nowhere near the
  /// customer's bill. Hiding a line the customer is being *charged* for would
  /// print a receipt whose items do not add up to its total, which is a
  /// receipt no venue can hand over and no accountant can accept — so a
  /// priced item stays on, whatever the flag says.
  /// A till with no receipt printer, paid on a paired Teya card machine:
  /// the receipt prints on the card machine instead, branded for the venue
  /// and Vesopa (payments/teya_receipt.dart). True when it printed.
  Future<bool> _printOnTeyaMachine() async {
    final sdk = TeyaSdk.instance;
    if (!sdk.running || sdk.terminal == null) return false;
    try {
      final repo = ref.read(orderRepositoryProvider);
      final payments = await repo.paymentsFor(widget.orderId);
      final teya = payments.where((p) => (p.reference ?? '').startsWith(teyaRefPrefix)).toList();
      if (teya.isEmpty) return false;
      final order = await repo.watchOrder(widget.orderId).first;
      final lines = await _receiptLines(repo);
      final b = ref.read(brandingProvider);
      final rows = teyaReceiptRows(
        venue: TeyaReceiptVenue(
          name: b.venueName.isNotEmpty ? b.venueName : ref.read(sessionProvider).venueName,
          addressLines: [b.addressLine1, b.addressLine2, [b.city, b.postcode].where((x) => x.trim().isNotEmpty).join(' ')],
          phone: b.phone,
          vatNumber: b.vatNumber,
          companyNumber: b.companyNumber,
          footer: b.footerMessage,
          logoPath: b.showLogo ? await teyaLogoFile(b.logoBytes) : null,
        ),
        heading: tr('CUSTOMER RECEIPT'),
        at: order.createdAt,
        lines: [
          for (final l in lines) TeyaReceiptLine(l.name, l.quantity, (l.unitPriceMinor * l.quantity).round()),
        ],
        subtotalMinor: order.subtotalMinor,
        vatMinor: order.taxMinor,
        totalMinor: order.totalMinor,
        tipMinor: teya.fold<int>(0, (t, p) => t + p.gratuityMinor),
        card: TeyaReceiptInfo.of(teya.first.reference),
        reference: teya.first.reference!.substring(teyaRefPrefix.length),
        outcome: 'APPROVED',
        clerk: ref.read(staffSessionProvider).name,
        tillName: ref.read(terminalNameProvider),
      );
      final r = await sdk.printCustomTemplate(rows);
      if (r['status'] != 'PRINTED' && mounted) {
        PosMessenger.error(context, tr('The card machine could not print the receipt ({0}).', [r['printFailure'] ?? 'unknown']));
      }
      return true;
    } catch (e) {
      if (mounted) PosMessenger.error(context, tr('Could not print on the card machine: {0}', [e]));
      return true;
    }
  }

  Future<List<OrderLine>> _receiptLines(OrderRepository repo) async {
    final lines = await repo.watchLines(widget.orderId).first;
    if (lines.isEmpty) return lines;

    final db = ref.read(databaseProvider);

    final onBill = await (db.select(db.products)
          ..where((p) => p.pluId.isIn(lines.map((l) => l.pluId).toSet())))
        .get();

    final hiddenPlus = {
      for (final p in onBill)
        if (!p.printToReceipt) p.pluId,
    };
    if (hiddenPlus.isEmpty) return lines;
    return lines
        .where((l) =>
            !hiddenPlus.contains(l.pluId) || l.unitPriceMinor * l.quantity != 0)
        .toList();
  }

  /// Hand the clerk's signature decision back to the waiting provider.
  ///
  /// Guarded because the reader can resend the prompt: completing a Completer
  /// twice throws, which would abort a payment that is otherwise fine.
  void _answerSignature(
    ValueNotifier<CardPaymentState> payment,
    Completer<bool>? signature, {
    required bool accepted,
  }) {
    if (signature == null || signature.isCompleted) return;
    signature.complete(accepted);
    payment.value = payment.value.copyWith(
      step: accepted ? CardStep.processing : CardStep.starting,
      readerPrompt: accepted ? tr('Finishing the payment') : tr('Cancelling'),
    );
  }

  /// Run a card. Returns the result only if the money was actually taken — a
  /// decline, an error, or a timeout all return null, so the sale is never
  /// recorded as paid when it was not.
  ///
  /// [manual] takes the *keyed* route rather than a presented card: the number
  /// is typed in. Each acquirer expresses that differently — Connect flags the
  /// transaction card-not-present so the PDQ opens its keypad, Dojo routes to
  /// card-entry UI instead of the reader — so it is passed straight through to
  /// the provider rather than decided here. A venue reaches for this when a
  /// chip will not read or the customer is on the telephone.
  ///
  /// "Try again" on the result screen runs the whole payment again, as a new
  /// intent: Dojo never re-use a finished one.
  Future<PaymentResult?> _takeCard(
    int amountMinor, {
    bool manual = false,
    int cashbackMinor = 0,
  }) async {
    // Vesopa Reader (2026-12-17): a paired reader that is not reachable is
    // said before the card screen opens, with the card machine offered once.
    PaymentProvider? once;
    if (!manual && ref.read(vesopaReaderCardProvider) != null) {
      final choice = await _checkVesopaReader();
      if (choice == null) return null;
      once = choice.provider;
    }
    while (mounted) {
      final attempt = await _takeCardOnce(amountMinor, manual: manual, cashbackMinor: cashbackMinor, provider: once);
      if (attempt.retry) continue;
      final r = attempt.result;
      // A test payment on the Vesopa Reader hardware took no money: the sale
      // is kept as a training sale (TRAINING on the receipt, not in takings).
      if (r != null && r.approved && isVesopaTestReference(r.reference)) {
        await ref.read(orderRepositoryProvider).markTrainingSale(widget.orderId);
      }
      return r;
    }
    return null;
  }

  /// Whether this till's Vesopa Reader is awake. Null: the clerk stopped.
  /// Otherwise the provider to use: null for the Vesopa Reader itself, or the
  /// card machine for this one payment.
  Future<({PaymentProvider? provider})?> _checkVesopaReader() async {
    while (mounted) {
      final notifier = ref.read(vesopaReaderProvider.notifier);
      await notifier.refresh().timeout(const Duration(seconds: 6), onTimeout: () {});
      final s = ref.read(vesopaReaderProvider).value;
      final paired = s?.paired;
      // The server could not be asked: a Go terminal may still answer over
      // the local link, so try it.
      if (s == null || s.offline || paired == null || paired.online) return (provider: null);
      if (!mounted) return null;
      final machine = ref.read(cardMachineFallbackProvider);
      final pick = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('{0} is not reachable', [paired.name])),
          content: Text(paired.isGo
              ? tr('Open Vesopa Go on {0} in Card terminal mode, and check its Wi-Fi or mobile data.', [paired.name])
              : tr('Check {0} is plugged in and on the Wi-Fi.', [paired.name])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, 'cancel'), child: Text(tr('Cancel'))),
            if (machine != null)
              TextButton(onPressed: () => Navigator.pop(c, 'machine'), child: Text(tr('Use the card machine this once'))),
            FilledButton(onPressed: () => Navigator.pop(c, 'again'), child: Text(tr('Try again'))),
          ],
        ),
      );
      if (pick == 'machine' && machine != null) return (provider: machine);
      if (pick != 'again') return null;
    }
    return null;
  }

  Future<({PaymentResult? result, bool retry})> _takeCardOnce(
    int amountMinor, {
    bool manual = false,
    int cashbackMinor = 0,
    PaymentProvider? provider,
  }) async {
    provider ??= manual
        ? ref.read(manualCardProvider)
        : ref.read(dojoProvider);
    if (provider == null) {
      _toast(
        tr('Card payments are not set up. Add your card API URL and key in Settings › Card payments.'),
      );
      return (result: null, retry: false);
    }

    final config = ref.read(dojoConfigProvider).value ?? const DojoConfig();
    final display = ref.read(customerDisplayProvider);
    final staff = ref.read(servedByProvider);

    // The clerk needs to know the till is waiting on the customer, and must not
    // be able to press Card twice while it is.
    //
    // Where the provider reports what it is actually doing, the wait can be
    // abandoned: a card payment can sit unanswered for minutes, and a spinner
    // with no message and no way out strands the till mid-service.
    final desktop = provider is DesktopDojoProvider ? provider : null;
    final direct = provider is DojoProvider ? provider : null;
    final rest = direct ?? desktop?.intents;
    final connect = provider is ConnectPacProvider ? provider : null;
    final teya = provider is TeyaCard ? provider : null;

    // One notifier drives the whole screen: the stage the till knows about,
    // plus whatever the reader is telling the customer.
    final payment = ValueNotifier<CardPaymentState>(
      CardPaymentState(
        step: CardStep.starting,
        // Shown on every Dojo payment, as Dojo asked: the ids this payment is
        // identified by in their logs.
        partnerLabel: rest?.partnerLabel ??
            (teya == null ? null : (teya.sandbox ? '${teya.brand} sandbox' : teya.brand)),
        terminalLabel: rest?.terminalId ?? connect?.terminalId ?? teya?.terminalName ?? teya?.terminalId,
      ),
    );

    // The customer's screen says what the clerk's does, in fewer words.
    // Whether the customer display shows the card at all (back office ›
    // Tender settings). Off: it keeps showing the bill.
    final showOnDisplay = ref.read(tenderSettingsProvider).displayCardResult;
    void mirror(CardPaymentState st) {
      if (!showOnDisplay) return;
      final outcome = st.outcome;
      unawaited(display.showCard({
        'phase': outcome == null ? 'progress' : 'result',
        // The customer's own words, never "declined" (see customerTitle).
        'title': outcome?.customerTitle ?? st.step.label,
        'detail': outcome == null
            ? (st.step == CardStep.signature
                  ? 'Please wait while your signature is checked'
                  : st.step.customerDetail)
            : outcome.customerDetail,
        'outcome': outcome?.name,
        'amount_minor': amountMinor,
        // Cash back on the card (EPOS 1.16.31): the screen shows the sale, the
        // cash and what the card is charged, so the customer sees all three.
        if (cashbackMinor > 0) 'cashback_minor': cashbackMinor,
        // Barclaycard: the code the customer scans to pay on their phone.
        if (outcome == null && st.payUrl != null) 'qr': st.payUrl,
      }));
    }

    void setState2(CardPaymentState next) {
      final before = payment.value;
      payment.value = next;
      if (next.step != before.step || next.outcome != before.outcome) {
        mirror(next);
      }
    }

    mirror(payment.value);
    DojoStage? lastStage;

    // The provider blocks on this when the reader asks for a signature; the
    // Completer is finished by whichever button the clerk presses.
    Completer<bool>? signature;
    Future<bool> askForSignature() {
      final completer = Completer<bool>();
      signature = completer;
      setState2(payment.value.copyWith(step: CardStep.signature));
      return completer.future;
    }

    // Progress only ever moves forwards (see forwardStep): a stale poll must
    // not put "Present card" back up after the card has gone in.
    void advance(CardStep next, {String? prompt}) {
      final current = payment.value.step;
      final step = forwardStep(current, next);
      setState2(payment.value.copyWith(
        step: step,
        readerPrompt: step == next ? prompt : payment.value.readerPrompt,
      ));
    }

    // When the sale runs on a card machine, show what the reader is telling
    // the customer ("present card", "enter PIN") rather than a generic wait —
    // the clerk is the one who has to prompt them.
    // The hosted card page, once it is open in the browser, for "Open the
    // card page again".
    final checkoutUrl = ValueNotifier<String?>(null);

    rest?.onTerminalUpdate = (s) {
      if (payment.value.finished) return;
      advance(cardStepFor(stage: lastStage, session: s), prompt: s.prompt);
    };
    rest?.onSignatureRequested = askForSignature;
    // Dojo accepted the signature themselves (80 seconds), or the session
    // ended while the prompt was up: the buttons come down and the screen
    // follows the machine to its result.
    rest?.onSignatureSettled = (note) {
      if (payment.value.finished) return;
      setState2(payment.value.copyWith(
        step: CardStep.processing,
        readerPrompt: note,
      ));
    };
    rest?.onCancelAnswered = (accepted, message) {
      payment.value = payment.value.copyWith(cancelNote: message);
    };
    desktop?.onStageChanged = (s) {
      lastStage = s;
      advance(cardStepFor(stage: s));
    };

    connect?.onProgress = (p) {
      advance(cardStepForConnect(p), prompt: p.prompt);
    };
    connect?.onCancelAnswered = (accepted, message) {
      payment.value = payment.value.copyWith(cancelNote: message);
    };
    connect?.onSignatureRequested = askForSignature;

    teya?.onProgress = (progress, message) {
      if (payment.value.finished) return;
      advance(cardStepForTeya(progress), prompt: message);
    };
    teya?.onCancelAnswered = (accepted, message) {
      payment.value = payment.value.copyWith(cancelNote: message);
    };
    teya?.onPayLink = (url) {
      if (payment.value.finished) return;
      final next = payment.value.copyWith(payUrl: url, step: CardStep.present);
      payment.value = next;
      mirror(next);
    };

    // Render the hosted card page inside the till rather than handing it to the
    // system browser: on a Windows touch till there may be no browser to hand
    // it to, and on a tablet the customer ends up holding the whole device.
    //
    // Where the till cannot host the page (the embedded view is switched off
    // on Windows for now), the page opens in the computer's browser and the
    // till's own payment screen stays up, saying what is happening, with
    // Cancel and "Open the card page again". Before, a "could not open inside
    // the till" page went over the payment screen: the till never moved on and
    // there was no way to cancel the payment.
    desktop?.openCheckout = (url) async {
      if (!mounted) return false;
      if (CardCheckoutPage.supported) {
        unawaited(
          CardCheckoutPage.show(
            context,
            url: url,
            amountLabel: _money(amountMinor),
          ),
        );
        return true;
      }
      checkoutUrl.value = url;
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (opened) {
        advance(
          CardStep.present,
          prompt: tr('Dojo\'s card page is open in the browser. Key the card there; this screen moves on by itself when it is paid.'),
        );
      }
      return opened;
    };

    // How the result screen ends: closed, run again, or recorded as paid.
    final ending = Completer<_CardEnding>();
    void end(_CardEnding e) {
      if (!ending.isCompleted) ending.complete(e);
    }

    PaymentResult? result;
    Timer? countdown;

    String? lastCheck;

    // The same for a Teya payment: asked through the Vesopa server.
    Future<bool> checkTeya(TeyaCard card, {bool auto = false}) async {
      // Teya's SDK app has no status lookup: the card machine's own screen
      // is the answer there.
      if (card is! CloudStatusCard) {
        if (!auto) {
          payment.value = payment.value.copyWith(
            checkNote: tr('Look at the Teya card machine screen or its last transaction. If it shows approved, record it as paid.'),
          );
        }
        return false;
      }
      final teya = card;
      final id = result?.sessionId;
      if (id == null || id.isEmpty) {
        if (!auto) {
          payment.value = payment.value.copyWith(
            checkNote: tr('There is no Teya payment to look up. Check the card machine\'s own screen.'),
          );
        }
        return false;
      }
      if (payment.value.checking) return false;
      if (!auto) countdown?.cancel();
      payment.value = payment.value.copyWith(checking: !auto, clearSeconds: !auto);
      try {
        final st = await teya.status(id, waitSeconds: 1);
        if (auto && st.status == lastCheck && !st.paid) return false;
        lastCheck = st.status;
        unawaited(CardLog.instance.add(CardLogEntry(
          at: DateTime.now(),
          kind: 'check',
          outcome: st.paid ? 'approved' : 'not_paid',
          amountMinor: amountMinor,
          intentId: st.gatewayPaymentId ?? st.id,
          sessionId: st.id,
          status: st.status,
          message: st.message,
          orderId: widget.orderId,
          terminalId: teya.terminalId,
          authCode: st.authCode,
          cardLast4: st.cardLast4,
          cardType: st.cardBrand,
          staff: staff,
        )));
        payment.value = payment.value.copyWith(
          checking: false,
          checkSaysPaid: st.paid,
          checkNote: st.paid
              ? tr('{0} confirms this payment was taken. Record it as paid.', [teya.brand])
              : st.finalState
              ? tr('{0} says this payment was not taken ({1}). It is safe to try again.', [teya.brand, st.message])
              : tr('{0} has no result yet ({1}). The till keeps checking.', [teya.brand, st.message]),
        );
        return st.paid;
      } catch (e) {
        payment.value = payment.value.copyWith(
          checking: false,
          checkNote: auto ? payment.value.checkNote : tr('Could not check: {0}', [e]),
        );
        return false;
      }
    }

    // Returns true once Dojo say the money was taken. [auto] is the till
    // checking by itself while a "not confirmed" result is on screen: quiet
    // while Dojo have no answer, and only one log row per change.
    Future<bool> checkStatus({bool auto = false}) async {
      if (teya != null) return checkTeya(teya, auto: auto);
      final ref0 = result?.reference;
      if (rest == null || ref0 == null || ref0.isEmpty) {
        if (!auto) {
          payment.value = payment.value.copyWith(
            checkNote: tr('There is no Dojo payment to look up. Check the card machine\'s own screen or last-transaction slip.'),
          );
        }
        return false;
      }
      if (payment.value.checking) return false;
      if (!auto) countdown?.cancel();
      payment.value = payment.value.copyWith(
        checking: !auto,
        clearSeconds: !auto,
      );
      try {
        final st = await rest.paymentStatus(ref0);
        if (auto && st.status == lastCheck && !st.paid) {
          return false;
        }
        lastCheck = st.status;
        unawaited(CardLog.instance.add(CardLogEntry(
          at: DateTime.now(),
          kind: 'check',
          outcome: st.paid ? 'approved' : 'not_paid',
          amountMinor: st.amountMinor,
          intentId: st.id,
          sessionId: result?.sessionId,
          status: st.status,
          message: st.summary,
          orderId: widget.orderId,
          terminalId: rest.terminalId,
          softwareHouseId: rest.softwareHouseId,
          resellerId: rest.resellerId,
          authCode: st.authCode,
          cardLast4: st.cardLast4,
          cardType: st.cardType,
          staff: staff,
        )));
        payment.value = payment.value.copyWith(
          checking: false,
          checkSaysPaid: st.paid,
          checkNote: st.paid
              ? 'Dojo confirms this payment was taken (${st.summary}). '
                    'Record it as paid.'
              : auto
              ? 'Dojo have no payment on this yet (${st.status}). The till '
                    'keeps checking; check the card machine screen too.'
              : 'Dojo says this payment was not taken (${st.status}). It is '
                    'safe to try again.',
        );
        return st.paid;
      } catch (e) {
        payment.value = payment.value.copyWith(
          checking: false,
          checkNote: auto
              ? payment.value.checkNote
              : e is DojoException
              ? tr('Could not check: {0}', [e.clerkMessage])
              : tr('Could not reach Dojo to check. Look at the card machine\'s screen, then decide.'),
        );
        return false;
      }
    }

    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        routeSettings: const RouteSettings(name: CardCheckoutPage.routeName),
        builder: (dialogContext) => ValueListenableBuilder<CardPaymentState>(
          valueListenable: payment,
          builder: (_, state, _) => CardPaymentView(
            state: state,
            amountLabel: _money(amountMinor),
            extraAction: checkoutUrl.value == null
                ? null
                : (
                    label: tr('Open the card page again'),
                    icon: Icons.open_in_new,
                    onPressed: () => launchUrl(
                      Uri.parse(checkoutUrl.value!),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
            // Only providers that poll can abandon a wait; the Android drop-in
            // owns its own screen and its own cancel button.
            onCancel: rest == null && connect == null && teya == null
                ? null
                : () {
                    payment.value = payment.value.copyWith(cancelling: true);
                    if (teya != null) {
                      // Teya's cancel is a request too: the result still
                      // comes back here.
                      teya.requestCancel();
                    } else if (direct != null) {
                      // Dojo's "Cancel transaction from POS": the machine is
                      // asked to cancel, and the screen keeps going until it
                      // answers — the result (cancelled, or approved if the
                      // card was already in) still comes back here.
                      direct.requestCancel();
                    } else {
                      // Stop polling; the result comes back as "abandoned",
                      // never as paid or declined.
                      desktop?.cancel();
                      connect?.abandon();
                    }
                  },
            onStopWaiting: rest?.abandon ?? connect?.stopWaiting ?? teya?.stopWaiting,
            // Signature verification, when the reader asks for it. Answering
            // is what releases the sale, so it must be reachable here.
            onSignatureAccepted: state.step == CardStep.signature
                ? () => _answerSignature(payment, signature, accepted: true)
                : null,
            onSignatureRejected: state.step == CardStep.signature
                ? () => _answerSignature(payment, signature, accepted: false)
                : null,
            onClose: () => end(state.checkSaysPaid
                ? _CardEnding.recordPaid
                : _CardEnding.close),
            onCheckStatus: rest == null && teya == null ? null : () => checkStatus(),
            onRecordPaid: () => end(_CardEnding.recordPaid),
            onRetry: () => end(_CardEnding.retry),
          ),
        ),
      ),
    );

    final taken = await provider.take(
      amountMinor,
      orderId: widget.orderId,
      manual: manual,
      cashbackMinor: cashbackMinor,
    );
    result = taken;

    // Detach before anything else, or a late poll would write to the screen.
    rest?.onTerminalUpdate = null;
    rest?.onSignatureRequested = null;
    rest?.onSignatureSettled = null;
    rest?.onCancelAnswered = null;
    desktop?.onStageChanged = null;
    desktop?.openCheckout = null;
    connect?.onProgress = null;
    connect?.onSignatureRequested = null;
    connect?.onCancelAnswered = null;
    teya?.onProgress = null;
    teya?.onCancelAnswered = null;
    teya?.onPayLink = null;

    // Logged whatever happened: Dojo's feedback was that failed payments left
    // no record. The back office's Card payments page lists these.
    unawaited(CardLog.instance.add(CardLogEntry.fromResult(
      taken,
      kind: 'sale',
      orderId: widget.orderId,
      terminalId: rest?.terminalId ?? connect?.terminalId ?? teya?.terminalId,
      softwareHouseId: rest?.softwareHouseId,
      resellerId: rest?.resellerId,
      staff: staff,
    )));

    // Close the hosted checkout if it is still up, leaving the result screen.
    if (mounted) {
      Navigator.of(context, rootNavigator: true).popUntil(
        (route) =>
            route.settings.name != CardCheckoutPage.routeName ||
            route is DialogRoute,
      );
    }

    // The result, on the till and the customer's screen, before anything else
    // happens. It closes itself after the venue's chosen seconds unless the
    // outcome needs a decision (not confirmed), and the clerk can close it
    // sooner.
    final outcome = taken.kind;
    setState2(payment.value.copyWith(
      outcome: outcome,
      resultMessage: taken.message ?? outcome.title,
      step: outcome == CardOutcome.approved ? CardStep.done : null,
      secondsLeft: outcome.uncertain ? null : config.resultSeconds,
      clearSeconds: outcome.uncertain,
    ));
    void countDown(_CardEnding then) {
      countdown?.cancel();
      countdown = Timer.periodic(const Duration(seconds: 1), (t) {
        final left = (payment.value.secondsLeft ?? 0) - 1;
        if (left <= 0) {
          t.cancel();
          end(then);
        } else {
          payment.value = payment.value.copyWith(secondsLeft: left);
        }
      });
    }

    if (!outcome.uncertain) countDown(_CardEnding.close);

    // "Not confirmed" is not left to the clerk alone: the till keeps asking
    // Dojo every few seconds while the result is up, for up to five minutes,
    // and the moment Dojo say the money was taken the screen turns to
    // approved and records the payment by itself.
    Timer? autoCheck;
    if (outcome.uncertain && (rest != null || teya != null) && (taken.reference ?? '').isNotEmpty) {
      final until = DateTime.now().add(const Duration(minutes: 5));
      Future<void> tick() async {
        if (ending.isCompleted || payment.value.checkSaysPaid) return;
        if (DateTime.now().isAfter(until)) {
          autoCheck?.cancel();
          return;
        }
        if (await checkStatus(auto: true) && !ending.isCompleted) {
          autoCheck?.cancel();
          setState2(payment.value.copyWith(
            outcome: CardOutcome.approved,
            step: CardStep.done,
            resultMessage: '${teya?.brand ?? 'Dojo'} confirmed the payment was taken. It is '
                'recorded as paid.',
            secondsLeft: config.resultSeconds,
          ));
          countDown(_CardEnding.recordPaid);
        }
      }

      unawaited(tick());
      autoCheck = Timer.periodic(const Duration(seconds: 5), (_) => tick());
    }

    var ended = await ending.future;
    countdown?.cancel();
    autoCheck?.cancel();

    // Recording an unconfirmed payment as paid is money on the books that the
    // till did not see taken: a manager says so, unless Dojo itself has just
    // confirmed it.
    if (ended == _CardEnding.recordPaid &&
        !payment.value.checkSaysPaid &&
        mounted &&
        !await allowed(context, ref, TillPermission.isManager)) {
      ended = _CardEnding.close;
    }

    final recordedPaid = ended == _CardEnding.recordPaid;
    if (recordedPaid) {
      unawaited(CardLog.instance.add(CardLogEntry.fromResult(
        taken,
        kind: 'sale',
        outcome: payment.value.checkSaysPaid ? 'approved' : 'recorded_manually',
        orderId: widget.orderId,
        terminalId: rest?.terminalId,
        softwareHouseId: rest?.softwareHouseId,
        resellerId: rest?.resellerId,
        staff: staff,
      )));
    }

    unawaited(display.showCard(null));
    payment.dispose();
    checkoutUrl.dispose();
    if (mounted) {
      Navigator.of(context, rootNavigator: true).popUntil(
        (route) => route.settings.name != CardCheckoutPage.routeName,
      );
    }

    if (taken.approved) return (result: taken, retry: false);
    if (recordedPaid) {
      return (
        result: taken.copyWith(
          approved: true,
          outcome: CardOutcome.approved,
          message: tr('Recorded as paid after checking'),
        ),
        retry: false,
      );
    }
    return (result: null, retry: ended == _CardEnding.retry);
  }

  /// Every caller here is reporting a payment that did *not* happen — a decline,
  /// an unreachable server, a gift card with no balance — so these are errors,
  /// shown in the middle of the screen rather than over the tender keys.
  void _toast(String message) {
    if (!mounted) return;
    PosMessenger.error(context, message);
  }
  // ---- Commerce state ----------------------------------------------------

  /// The discount the clerk has agreed on this screen. Stored on the bill as
  /// well, the moment it is chosen (1.16.66): the bill closes when its
  /// payments reach its stored total, and a discount kept only here left a
  /// paid bill open and unsent (bug hunt 2026-12-10, id 12). Undone by
  /// choosing no discount, which stores that too.
  int _manualDiscountMinor = 0;

  /// Whether the clerk has set a discount *on this screen*. Until they do, the
  /// order's own discount stands — otherwise opening the payment screen would
  /// quietly wipe a discount keyed a moment earlier.
  bool _discountTouched = false;

  /// How the discount was expressed, kept alongside the money so the dialog can
  /// reopen on what the clerk actually chose rather than on a cash figure they
  /// never typed.
  DiscountChoice? _discount;

  int _voucherMinor = 0;
  String? _voucherCode;
  int _pointsMinor = 0;
  // Points redeemed on this bill, to five decimals (a fractional redemption
  // clears an exact price). _pointsMinor is the money it took off.
  double _pointsRedeemed = 0;
  int _gratuityBp = 0;
  bool _gratuityApplies = false;
  bool _gratuityTouched = false;

  LoyaltyCustomer? _customer;

  /// Payments taken so far, and any split in progress.
  TenderState _tender = const TenderState(totals: BasketTotals.empty);

  /// Whether the "who is this membership for?" question has been asked.
  bool _membershipAsked = false;

  /// A membership rung up with nobody on the bill (2026-10-26, Nicki:
  /// "membership: find a way so that when people pay membership they can use
  /// the card straight away, NOT wait 8 working days").
  ///
  /// The renewal or join is posted when the bill settles, to the member on the
  /// bill. With nobody on it the fee was taken and nothing happened until the
  /// office set the member up by hand. So the till asks who it is for, before
  /// money is taken: an existing member, or a new one added on the spot. The
  /// membership is then active the moment the bill is paid.
  Future<void> _askMembershipHolder() async {
    final repo = ref.read(orderRepositoryProvider);
    final order = await repo.orderOnce(widget.orderId);
    if (order == null || (order.customerId ?? '').isNotEmpty || !mounted) return;
    final commerce = ref.read(commerceRepositoryProvider);
    final settings = await commerce.membershipSettings();
    final lines = await repo.watchLines(widget.orderId).first;
    final renewing = renewingPlus(
      ref.read(productsProvider).value ?? const <Product>[],
      legacyPlu: settings.plu,
    );
    if (!billRenewsMembership(lines, renewing: renewing) || !mounted) return;

    final choose = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.card_membership_outlined, size: 30),
        title: Text(tr('Who is this membership for?')),
        content: Text(
          tr('Choose the member, or add them now. Their membership starts the moment this bill is paid, and their card and app work straight away.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Not now'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Choose member'))),
        ],
      ),
    );
    if (choose != true || !mounted) return;
    final customer = await pickCustomer(context, ref);
    if (customer == null || !mounted) return;
    await repo.attachCustomer(
      widget.orderId,
      id: customer.id,
      name: customer.name,
      // Being joined or renewed on this bill: the expiry it carries now is the
      // one being replaced, as in sale_page's Customer key.
      membershipExpiry: null,
      discountType: customer.discountType,
      discountValue: customer.discountValue,
      phone: customer.phone,
      email: customer.email,
      cardNumber: customer.cardNumber,
      pointsBalance: customer.pointsBalance,
      scheme: commerce.schemeById(customer.schemeId),
      memberNumber: customer.memberNumber,
      revertLevel: ref.read(currentPriceLevelProvider),
    );
    // Somebody who is not on a plan yet is JOINING, and a join needs the plan.
    // The membership product names it ("Vice President Membership" is the
    // Vice President plan); when it does not, the clerk picks. The line's note
    // then says "Joins Vice President [plan 2]", which the settle path posts.
    if (customer.schemeId == null && ref.read(tillModulesProvider).memberships) {
      await _noteJoiningPlan(lines, renewing);
    }
    if (mounted) {
      PosMessenger.success(context, tr('The membership starts for {0} when this bill is paid.', [customer.name]));
    }
  }

  Future<void> _noteJoiningPlan(List<OrderLine> lines, Set<int> renewing) async {
    final matching = lines.where((l) =>
        renewing.contains(l.pluId) && membershipLineIntent(l.notes) == null);
    if (matching.isEmpty) return;
    final line = matching.first;
    List<MemberPlan> plans;
    try {
      plans = (await ref.read(membershipsRepositoryProvider).plans()).where((p) => p.active).toList();
    } catch (_) {
      return; // the module cannot be reached: the renewal path still runs
    }
    if (plans.isEmpty || !mounted) return;
    final product = line.name.toLowerCase();
    final named = plans.where((p) => p.name.trim().isNotEmpty && product.contains(p.name.trim().toLowerCase())).toList();
    MemberPlan? plan = named.length == 1 ? named.single : null;
    plan ??= await showDialog<MemberPlan>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Which plan is "{0}"?', [line.name])),
        children: [
          for (final p in plans)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, p),
              child: Text(p.name),
            ),
        ],
      ),
    );
    if (plan == null) return;
    await ref.read(orderRepositoryProvider).setLineNote(
          line.id,
          membershipLineNote(join: true, planId: plan.id, planName: plan.name),
        );
  }

  /// Where the share being paid now starts in [TenderState.tenders]. When that
  /// share is settled, the payments from here on are written to the bill
  /// (see [_saveSettledShare]) and this moves past them.
  int _shareStart = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadEarlierPayments());
  }

  /// Payments already recorded on this bill: shares of a split that paid
  /// earlier, here or on another till (2026-10-26). They count as paid, are
  /// not recorded again, and cannot be undone from here.
  Future<void> _loadEarlierPayments() async {
    await _moveOffPaidShares();
    if (!mounted) return;
    final payments = await ref.read(orderRepositoryProvider).paymentsFor(widget.orderId);
    if (!mounted || payments.isEmpty) return;
    TenderKind kindOf(String method, String? entryMode) => switch (method) {
          'cash' => TenderKind.cash,
          'card' => entryMode == 'manual' ? TenderKind.manualCard : TenderKind.card,
          'giftcard' => TenderKind.giftCard,
          'voucher' => TenderKind.voucher,
          'deposit' => TenderKind.deposit,
          'points' => TenderKind.points,
          'account' => TenderKind.account,
          _ => TenderKind.card,
        };
    final earlier = [
      for (final p in payments)
        TenderEntry(
          kind: kindOf(p.method, p.entryMode),
          amountMinor: p.amountMinor,
          reference: p.reference,
          entryMode: p.entryMode,
          cashbackMinor: p.cashbackMinor,
          gratuityMinor: p.gratuityMinor,
          cashBreakdown: p.cashBreakdown,
          saved: true,
          lineIds: decodeLineIds(p.lineIds),
        ),
    ];
    setState(() {
      _tender = _tender.copyWith(tenders: [...earlier, ..._tender.tenders]);
      _shareStart = earlier.length;
    });
    PosMessenger.info(
      context,
      tr('{0} has already been paid on this bill.', [_money(earlier.fold<int>(0, (s, t) => s + t.amountMinor))]),
    );
    await _offerToClosePaidBill(earlier.fold<int>(0, (s, t) => s + t.amountMinor));
  }

  /// Shares of a table's bill paid before 1.16.58 left their items on the
  /// table (Table 3's Guinness, 2026-11-23). They leave it now, with their
  /// payments, as sales of their own, the first time the bill is paid on.
  Future<void> _moveOffPaidShares() async {
    final repo = ref.read(orderRepositoryProvider);
    final order = await repo.orderOnce(widget.orderId);
    if (order?.tableNumber == null) return;
    final groups = <String>{
      for (final p in await repo.paymentsFor(widget.orderId))
        if (p.lineIds != null && p.lineIds!.isNotEmpty) p.lineIds!,
    };
    if (groups.isEmpty) return;
    final session = await ref.read(sessionRepositoryProvider).current();
    var moved = false;
    for (final ids in groups) {
      final id = await ref.read(tableRepositoryProvider).settleShareOff(
            widget.orderId,
            decodeLineIds(ids),
            sessionId: session.id,
            staffId: ref.read(servedByIdProvider),
            staffName: ref.read(servedByProvider),
          );
      moved |= id != null;
    }
    if (moved) unawaited(ref.read(syncServiceProvider).flush());
  }

  /// A bill whose earlier payments already cover it has nothing to take and no
  /// way to finish: the screen showed £0.00 left and "change" nobody was owed.
  /// New bills can no longer get here (see OrderRepository.paidBeyond); this
  /// lets the ones already on a till be closed.
  Future<void> _offerToClosePaidBill(int paid) async {
    final repo = ref.read(orderRepositoryProvider);
    final order = await repo.orderOnce(widget.orderId);
    if (order == null || order.totalMinor <= 0 || paid < order.totalMinor || !mounted) return;
    final close = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('This bill is already paid')),
        content: Text(
          '${_money(paid)} was taken earlier and the bill is ${_money(order.totalMinor)}. '
          'No change is due from the till.\n\n'
          'If these items are a new customer\'s and have not been paid for, go back '
          'and ring them on a new bill.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Back'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Close bill'))),
        ],
      ),
    );
    if (close != true || !mounted) return;
    final session = await ref.read(sessionRepositoryProvider).current();
    await repo.closeIfPaid(
      widget.orderId,
      sessionId: session.id,
      staffId: ref.read(servedByIdProvider),
      staffName: ref.read(servedByProvider),
    );
    unawaited(ref.read(syncServiceProvider).flush());
    if (!mounted) return;
    widget.onSettled();
    Navigator.of(context).pop();
  }

  /// The repository gift cards were held through. Kept here, not re-read from
  /// `ref`, because [dispose] gives unspent holds back and may not use `ref`.
  CommerceRepository? _heldWith;

  /// Holds already spent. A spent hold is never given back, and never spent
  /// twice (the server would refuse the second, but the till should not ask).
  final Set<String> _captured = {};

  /// Guards [PaymentPage.initialSplitWays] so it is applied once, not on every
  /// rebuild — re-splitting each frame would keep resetting the shares and
  /// throw away payments already credited to them.
  bool _initialSplitApplied = false;

  /// The same guard for [PaymentPage.openSplit].
  bool _splitOpened = false;

  /// Lines picked out for Void, exactly as on the sale screen.
  final Set<String> _selected = {};

  /// Notes counted in on the cash keys but not yet taken as a tender.
  ///
  /// Held separately from [_tender] on purpose: this is money on the counter,
  /// not money in the drawer. Nothing is recorded against the bill until the
  /// clerk presses Take, so a miscount is cleared rather than reversed out of
  /// the takings.
  CashTally _cash = CashTally.empty;

  /// Whether the bill may still be changed.
  ///
  /// Once any money has been taken it may not. Voiding an item after a £20 note
  /// is in the drawer drops the total below what has been paid, and the till
  /// would owe change it has no record of agreeing to. The clerk undoes the
  /// tender first (the Undo key), then amends.
  bool get _canAmend => _tender.tenders.isEmpty;

  /// Turns the order's lines into the pricing engine's shape.
  ///
  /// Through the same builder as the stored total, so a department or group
  /// offer comes off here exactly as it does on the Pay key.
  List<PricedLine> _priced(List<OrderLine> lines) => OrderRepository.pricedLines(
        lines,
        ref.watch(productPlacesProvider).value ?? const {},
      );

  BasketTotals _totals(List<OrderLine> lines, Order? order) {
    final settings = ref.read(tenderSettingsProvider);

    // A service charge already stored on the bill (chosen here earlier, and
    // kept on the order since 1.16.66) stands; otherwise an automatic one
    // applies unless the clerk has said otherwise.
    if (!_gratuityTouched && (order?.gratuityBp ?? 0) > 0) {
      _gratuityApplies = true;
      _gratuityBp = order!.gratuityBp;
    } else if (!_gratuityTouched && settings.autoAppliesTo(order?.covers)) {
      _gratuityApplies = true;
      _gratuityBp = settings.gratuityDefaultBp;
    }

    // Carry over what was already agreed on the sale screen.
    //
    // This screen used to start both of these at zero and price the bill from
    // the lines alone, so a discount keyed before PAY — and every attached
    // customer's standing discount — was silently dropped and the customer was
    // charged full price. The clerk's own override still wins once they touch
    // the discount here, which is what `_discountTouched` is for.
    final manual = _discountTouched
        ? _manualDiscountMinor
        : (order?.manualDiscountMinor ?? 0);
    final customer = order == null
        ? 0
        : OrderRepository.customerDiscountOn(
            order,
            lines,
            departments: ref.watch(productDepartmentsProvider).value ?? const {},
          );

    return PricingEngine(promotions: ref.read(promotionsProvider)).price(
      _priced(lines),
      // The venue's mix & match deals. This screen never applied them, so a
      // customer who had earned "2 Cocktails for £16" was charged for both at
      // the shelf price while the sale screen's stored total said otherwise.
      dealMinor:
          ref.watch(dealsProvider(widget.orderId)).value?.totalSavingMinor ?? 0,
      manualDiscountMinor: manual,
      customerDiscountMinor: customer,
      voucherMinor: _voucherMinor,
      pointsMinor: _pointsMinor,
      gratuityBp: _gratuityBp,
      gratuityApplies: _gratuityApplies,
    );
  }

  /// Take a tender. Each kind knows how to obtain its own authorisation before
  /// any money is recorded: a card must be approved, a gift card must have the
  /// balance, a voucher must validate.
  Future<void> _take(
    TenderKind kind,
    int requested, {
    String? cashBreakdown,
  }) async {
    // An empty check, opened because the venue allows it: the amount keyed is
    // what is being sold, so ring it as a Quick sale first, then take it.
    if (_tender.totals.totalMinor == 0 &&
        _tender.tenders.isEmpty &&
        ref.read(tenderSettingsProvider).allowEmptyPay) {
      if (!await _ringQuickSale(requested)) return;
    }

    final due = _tender.dueNowMinor;
    if (due <= 0 && kind != TenderKind.voucher && kind != TenderKind.points) {
      return;
    }

    // Never take more than is owed, except cash — where the surplus is change.
    final amount = kind == TenderKind.cash
        ? requested
        : requested.clamp(0, due);

    // A practice bill (training mode). Cash is counted as normal -- it is the
    // tender a trainee most needs to practise -- but no card machine is ever
    // asked for anything, and nothing that belongs to a real customer (a gift
    // card, a deposit, a voucher, points, an account) can be spent on practice.
    if (await _isPractice()) {
      switch (kind) {
        case TenderKind.cash:
          break;
        case TenderKind.card:
        case TenderKind.manualCard:
          if (!await _confirm(kind, amount, due,
              manual: kind == TenderKind.manualCard)) {
            return;
          }
          _toast(trainingCardMessage);
          _record(TenderEntry(kind: kind, amountMinor: amount, entryMode: 'training'));
          return;
        case TenderKind.giftCard:
        case TenderKind.deposit:
        case TenderKind.voucher:
        case TenderKind.points:
        case TenderKind.account:
          _toast(trainingRefusal);
          return;
      }
    }

    switch (kind) {
      case TenderKind.cash:
        // No confirmation. Removed in v1.3.1.0 at the venue's request: cash is
        // the fastest tender at the counter and a dialog per sale was costing
        // more than it saved. What the dialog used to say — the change to hand
        // over, or how much is still owed — is now shown where it is actually
        // needed: the change box after the sale settles, and the "more needed"
        // line on the tender panel before it does.
        _record(TenderEntry(
          kind: kind,
          amountMinor: amount,
          cashBreakdown: cashBreakdown,
        ));

      case TenderKind.card:
      case TenderKind.manualCard:
        // Card keeps its confirmation, deliberately, where cash lost one: a tap
        // here starts a live transaction at the reader, and a mis-hit has to be
        // voided at the card machine rather than simply corrected on the till.
        // Manual card carries its own warning on top of that, because a keyed
        // card number is a different liability from a presented one.
        final manual = kind == TenderKind.manualCard;
        final tenderSettings = ref.read(tenderSettingsProvider);
        // A manual card taken on a separate machine is saved at once: the card
        // has already been paid on the other machine, and the box asking again
        // was one more tap at a busy bar (Nicki, 2026-10-26). Back office ›
        // Tender settings › "Ask to confirm a manual card payment" brings it
        // back. Card, and manual card through Dojo, still ask.
        final skipConfirm = manual && !tenderSettings.manualViaDojo && !tenderSettings.manualConfirm;
        if (!skipConfirm && !await _confirm(kind, amount, due, manual: manual)) return;

        // Manual card, by default, is a card taken on a separate card machine:
        // the amount is saved as a card payment and nothing goes to Dojo.
        // "The manual card button needs to take card payment without going
        // through Dojo" (Nicki, Pontardawe going live). Back office › Tender
        // settings › "Manual card goes through Dojo" puts it back on Dojo's
        // keyed payment.
        if (manual && !ref.read(tenderSettingsProvider).manualViaDojo) {
          _record(TenderEntry(
            kind: kind,
            amountMinor: amount,
            entryMode: 'manual',
          ));
          return;
        }

        final result = await _takeCard(amount, manual: manual);
        if (result == null) return;

        // Cashback and gratuity are added on the card machine, so the till only
        // finds out about them here. Both have to be recorded — the drawer is
        // short by the cashback, and the tip belongs to whoever earned it.
        if (result.cashbackMinor > 0 || result.gratuityMinor > 0) {
          await _reportReaderExtras(result);
        }

        _record(TenderEntry(
          kind: kind,
          amountMinor: amount,
          entryMode: manual ? 'manual' : 'terminal',
          reference: result.reference,
          cashbackMinor: result.cashbackMinor,
          gratuityMinor: result.gratuityMinor,
        ));

      case TenderKind.giftCard:
        await _takeGiftCard(amount);

      case TenderKind.deposit:
        await _takeDeposit(amount);

      case TenderKind.voucher:
        await _takeVoucher();

      case TenderKind.points:
        await _takePoints();

      case TenderKind.account:
        _record(TenderEntry(kind: kind, amountMinor: amount));
    }
  }

  /// Put [amount] on the empty check as a Quick sale, asking what it is for.
  /// True once the bill has priced with it.
  Future<bool> _ringQuickSale(int amount) async {
    final repo = ref.read(orderRepositoryProvider);
    if ((await repo.linesOnce(widget.orderId)).isNotEmpty) return true;
    if (amount <= 0) {
      _toast(tr('Key in the amount first, then the way they are paying.'));
      return false;
    }
    if (!mounted) return false;
    final said = await askTillField(
      context,
      tr('Quick sale of {0}: what is it for?', [_money(amount)]),
      hint: tr('For example Raffle tickets'),
    );
    if (said == null) return false;
    final note = said.trim();
    if (note.isEmpty) {
      _toast(tr('Say what it was for, so the bill makes sense later.'));
      return false;
    }
    final open = (ref.read(productsProvider).value ?? const <Product>[])
        .where((p) => ProductExtras.decode(p.extras).openPrice)
        .firstOrNull;
    await repo.addQuickSale(
      widget.orderId,
      amountMinor: amount,
      note: note,
      as: open,
      addedBy: ref.read(staffSessionProvider).name,
    );
    // The bill reprices when the lines stream catches up; wait for it rather
    // than take money against a total of nothing.
    for (var i = 0; i < 40 && mounted; i++) {
      if (_tender.totals.totalMinor > 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!mounted) return false;
    setState(() => _entry = '');
    return _tender.totals.totalMinor > 0;
  }

  /// Tell the clerk what the customer added at the card machine.
  ///
  /// Cashback in particular is an instruction, not a notification: the card has
  /// been charged for it and the customer is now waiting for notes out of the
  /// drawer. Left as a snackbar it scrolls away, the customer leaves without
  /// their money, and the drawer is over at cash-up with nothing to explain it.
  Future<void> _reportReaderExtras(PaymentResult result) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.account_balance_wallet_outlined, size: 30),
        title: Text(
          result.cashbackMinor > 0 ? tr('Give cashback') : tr('Gratuity added'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (result.cashbackMinor > 0) ...[
              Text(
                'Hand the customer ${_money(result.cashbackMinor)} from the '
                'drawer.',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
            ],
            if (result.gratuityMinor > 0)
              Text(
                'The customer added ${_money(result.gratuityMinor)} as a tip at '
                'the card machine.',
              ),
            const SizedBox(height: 10),
            Text(
              tr('The card was charged {0} in total.', [_money(result.chargedMinor)]),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Done')),
          ),
        ],
      ),
    );
  }

  /// Card with cashback: ask how much, then the card machine charges the sale
  /// plus the cashback in one, and the clerk is told to hand the cash over.
  ///
  /// What is recorded is what the machine reports, never what was asked: a
  /// machine (or a card) that will not do cashback approves the sale alone,
  /// and the clerk must not then give money out (2026-10-13).
  Future<void> _cardWithCashback(int amountMinor) async {
    if (amountMinor <= 0 || !mounted) return;
    final cashback = await _askCashback();
    if (cashback == null || cashback <= 0 || !mounted) return;
    if (await _isPractice()) {
      _toast(trainingCardMessage);
      _record(TenderEntry(kind: TenderKind.card, amountMinor: amountMinor, entryMode: 'training'));
      return;
    }
    final result = await _takeCard(amountMinor, cashbackMinor: cashback);
    if (result == null || !mounted) return;
    if (result.cashbackMinor > 0 || result.gratuityMinor > 0) {
      await _reportReaderExtras(result);
      // The cash comes out of the drawer, so open it.
      if (result.cashbackMinor > 0) unawaited(TillActions.openCashDrawerQuietly(ref));
    } else {
      _toast(tr('The card machine took the sale without cashback, so there is no cash to give.'));
    }
    _record(TenderEntry(
      kind: TenderKind.card,
      amountMinor: amountMinor,
      entryMode: 'terminal',
      reference: result.reference,
      cashbackMinor: result.cashbackMinor,
      gratuityMinor: result.gratuityMinor,
    ));
  }

  /// How much cashback: quick amounts, or one keyed in. Null to cancel.
  Future<int?> _askCashback() async {
    final typed = TextEditingController();
    final picked = await showDialog<int>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('How much cashback?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final pounds in const [5, 10, 20, 30, 40, 50])
                  FilledButton.tonal(
                    onPressed: () => Navigator.pop(dialog, pounds * 100),
                    child: Text('£$pounds', style: const TextStyle(fontSize: 20)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: typed,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Other amount (£)'), prefixText: '£'),
              onSubmitted: (v) {
                final pounds = double.tryParse(v.trim());
                if (pounds != null && pounds > 0) Navigator.pop(dialog, (pounds * 100).round());
              },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(tr('Cancel'))),
          FilledButton(
            onPressed: () {
              final pounds = double.tryParse(typed.text.trim());
              if (pounds != null && pounds > 0) Navigator.pop(dialog, (pounds * 100).round());
            },
            child: Text(tr('Take card')),
          ),
        ],
      ),
    );
    typed.dispose();
    return picked;
  }

  /// Last check before money moves. Returns false if the clerk backs out.
  Future<bool> _confirm(
    TenderKind kind,
    int amountMinor,
    int dueMinor, {
    bool manual = false,
  }) async {
    if (!mounted || amountMinor <= 0) return false;
    // Card goes straight to the card machine (Pontardawe RFC, 2026-10-13:
    // "when clicking Card can it go straight to the card machine instead of a
    // confirmation box"). The machine shows the amount, and the till's card
    // screen can still cancel it before the customer taps. A keyed (manual)
    // card keeps its check: it carries different liability.
    if (kind == TenderKind.card) return true;
    return confirmTender(
      context,
      kind: kind,
      amountMinor: amountMinor,
      dueMinor: dueMinor,
      manual: manual,
      separateMachine: kind == TenderKind.manualCard &&
          !ref.read(tenderSettingsProvider).manualViaDojo,
    );
  }

  /// Post a paid membership fee to the Memberships module, and say where the
  /// membership now runs to.
  ///
  /// A join when a line says so (the plan is on its note); a renewal
  /// otherwise. A renewal for somebody the module has never heard of -- a
  /// customer from before the module, renewed by the old swipe-and-renew
  /// line -- goes the old way, so switching the module on cannot stop a
  /// venue renewing the members it already had.
  Future<DateTime?> _postToMemberships(
    String customerId,
    MembershipSettlement settlement,
    String? staff,
  ) async {
    final api = ref.read(membershipsRepositoryProvider);
    if (settlement.joins) {
      final m = await api.join(
        schemeId: settlement.joinPlanId,
        customerId: customerId,
        amountMinor: settlement.amountMinor,
        staff: staff,
      );
      return m.expiry;
    }
    try {
      final m = await api.renew(
        customerId,
        amountMinor: settlement.amountMinor,
        staff: staff,
      );
      return m.expiry;
    } on MembershipsException catch (e) {
      if (e.status != 404) rethrow;
      final renewed = await ref
          .read(commerceRepositoryProvider)
          .renewMembership(customerId);
      return renewed.membershipExpiry;
    }
  }

  /// Whether this is a practice bill -- rung up in training mode. Read off the
  /// bill, not off who is signed on: the bill's flag is what every other part
  /// of the till acts on, so this page must agree with it.
  Future<bool> _isPractice() async {
    final order = await ref.read(orderRepositoryProvider).orderOnce(widget.orderId);
    return order?.training ?? false;
  }

  void _record(TenderEntry entry) {
    final before = _tender;

    // SPLIT BILL, ONE PERSON AT A TIME (2026-10-26, Nicki: "can't give change
    // to the first person until the last person pays").
    //
    // Cash over what this share owes is this person's change, not credit
    // towards the next person: the payment is cut to what the share owed and
    // the rest is handed back now. Not on the last share, whose change the
    // whole-bill settle below shows as it always has.
    var shareChange = 0;
    if (before.isSplit && entry.kind == TenderKind.cash) {
      final due = before.dueNowMinor;
      final lastShare = before.shares.where((s) => !s.settled).length <= 1;
      if (!lastShare && due > 0 && entry.amountMinor > due) {
        shareChange = entry.amountMinor - due;
        entry = entry.withAmount(due);
      }
    }

    setState(() {
      _entry = '';
      _tender = _tender.addTender(entry);
    });

    final settledBefore = before.shares.where((s) => s.settled).length;
    final shareDone = before.isSplit &&
        !_tender.settled &&
        _tender.shares.where((s) => s.settled).length > settledBefore;
    if (shareDone) {
      // The drawer for a share paid in cash (Meirion, 2026-10-23), then this
      // person's change, then the share is written to the bill so nothing
      // that has been taken can be lost.
      if (_tender.tenders.skip(_shareStart).any((t) => t.kind == TenderKind.cash && !t.saved)) {
        unawaited(TillActions.openCashDrawerQuietly(ref));
      }
      // The items this person paid for, so a split opened again on this bill
      // (here, later, or on another till) leaves them out.
      final paidShare = before.activeShare >= 0 && before.activeShare < before.shares.length
          ? before.shares[before.activeShare]
          : null;
      unawaited(_finishShare(
        shareChange,
        before.splitMode == SplitMode.byItem ? paidShare?.lineIds ?? const [] : const [],
      ));
      return;
    }
    _settleIfPaid();
  }

  /// One share of a split paid, not the last: hand over its change, then
  /// record its payments on the bill.
  Future<void> _finishShare(int changeMinor, List<String> lineIds) async {
    if (changeMinor > 0 && mounted) {
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _ChangeWindow(
          changeMinor: changeMinor,
          seconds: ref.read(tillSettingsProvider).changeWindowSeconds,
        ),
      );
    }
    final moved = await _saveSettledShare(lineIds);
    await _offerNextShare(rest: moved);
  }

  /// Newbridge's "Process payment for the next bill of the split?": after a
  /// share is paid, the next one is offered by name and amount. Yes stays here
  /// with it ready; Not now goes back with the rest still on the bill
  /// (owner, 2026-11-07; back office: Splitting a bill).
  ///
  /// [rest]: the share just paid left the bill and what is left is no longer
  /// split (two shares became one), so the rest itself is offered.
  Future<void> _offerNextShare({bool rest = false}) async {
    if (!mounted || _tender.settled) return;
    if (!_tender.isSplit && !rest) return;
    if (!(await _loadSplitOptions()).nextPrompt || !mounted) return;
    final next = _tender.isSplit ? _tender.nextUnpaidShare : null;
    if (_tender.isSplit && next == null) return;
    final table = (await ref.read(orderRepositoryProvider).orderOnce(widget.orderId))?.tableNumber;
    final owed = await _owedNow();
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.call_split, size: 36),
        title: Text(next == null ? tr('Pay the rest now?') : tr('Pay the next share?')),
        content: Text(
          next == null
              ? '${_money(owed)} still to pay'
                  '${table == null ? ' on this bill' : ' on table $table'}.'
              : '${next.label}: ${_money(next.outstandingMinor)}\n'
                  '${_money(owed)} still to pay'
                  '${table == null ? ' on this bill' : ' on table $table'}.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(table == null ? tr('Not now') : tr('Leave on table {0}', [table])),
          ),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Yes, take it'))),
        ],
      ),
    );
    if (!mounted) return;
    if (yes == true) {
      if (next != null) setState(() => _tender = _tender.selectShare(next.index));
    } else {
      // The paid shares are already off the bill; the rest waits on the table.
      await _leaveRestOnTable();
    }
  }

  /// Write the payments of the share just paid to the bill.
  ///
  /// The bill stays open -- what has been paid is less than its total -- so
  /// the table stays on the plan with only what is still owed, on this till
  /// and (through the open-bill sync) on every other. Leaving this screen, or
  /// the till going off, can no longer lose a payment that has been taken.
  ///
  /// Gift cards are left as holds until the bill closes, as before: their
  /// money is only spent once, when the sale is recorded.
  /// True when the share's items left the bill (see TableRepository.settleShareOff).
  Future<bool> _saveSettledShare([List<String> lineIds = const []]) async {
    final repo = ref.read(orderRepositoryProvider);
    final from = _shareStart;
    // This share's payments say which items they paid for, at once and
    // whether or not they are written below: splitting again replaces the
    // shares, and the payments are what is left to say these items are paid.
    if (lineIds.isNotEmpty && mounted) {
      setState(() {
        _tender = _tender.copyWith(tenders: [
          for (var i = 0; i < _tender.tenders.length; i++)
            i >= from ? _tender.tenders[i].forLines(lineIds) : _tender.tenders[i],
        ]);
      });
    }
    final session = await ref.read(sessionRepositoryProvider).current();
    final servedBy = ref.read(servedByProvider);
    final servedById = ref.read(servedByIdProvider);
    final tenders = _tender.tenders;
    // The discount and service charge from this screen, on the bill first, so
    // the stored total the shares count towards is the one being paid.
    await _storePayScreen();
    // The bill closes when what is recorded reaches its stored total. A share
    // that would reach it with people still to pay waits, and is recorded
    // with the rest when the bill is settled, exactly as before this existed.
    final order = await repo.orderOnce(widget.orderId);
    final recorded = await repo.amountPaid(widget.orderId);
    final adding = [
      for (var i = from; i < tenders.length; i++)
        if (!tenders[i].saved && tenders[i].kind != TenderKind.giftCard) tenders[i].amountMinor,
    ].fold<int>(0, (s, v) => s + v);
    if (order == null || recorded + adding >= order.totalMinor) {
      if (mounted) setState(() => _shareStart = tenders.length);
      return false;
    }
    for (var i = from; i < tenders.length; i++) {
      final t = tenders[i];
      if (t.saved || t.kind == TenderKind.giftCard) continue;
      await repo.settle(
        widget.orderId,
        t.kind.method,
        t.amountMinor,
        sessionId: session.id,
        cashBreakdown: t.cashBreakdown,
        staffId: servedById,
        staffName: servedBy,
        reference: t.reference,
        gratuityMinor: t.gratuityMinor,
        entryMode: t.entryMode,
        cashbackMinor: t.cashbackMinor,
        lineIds: t.lineIds,
      );
    }
    if (!mounted) return false;
    setState(() {
      // Gift card holds stay unsaved so the final settle still spends them.
      _tender = _tender.copyWith(tenders: [
        for (var i = 0; i < tenders.length; i++)
          i >= from && tenders[i].kind != TenderKind.giftCard ? tenders[i].asSaved() : tenders[i],
      ]);
      _shareStart = tenders.length;
    });
    var movedOff = false;
    // On a table, the paid items leave the table with their payments, as a
    // sale of their own: the table keeps only what is still owed (Pontardawe
    // RFC, 2026-11-23: the Guinness paid for came back on Table 3).
    if (lineIds.isNotEmpty && order.tableNumber != null) {
      final moved = await ref.read(tableRepositoryProvider).settleShareOff(
            widget.orderId,
            lineIds,
            sessionId: session.id,
            staffId: servedById,
            staffName: servedBy,
          );
      movedOff = moved != null;
      if (moved != null && mounted) {
        setState(() {
          _tender = _tender.withoutMovedShare(lineIds, tendersFrom: from);
          _shareStart = _tender.tenders.length;
        });
        unawaited(ref.read(syncServiceProvider).flush());
      }
    }
    final left = await _owedNow();
    if (!mounted) return false;
    PosMessenger.success(
      context,
      order.tableNumber != null
          ? tr('Share paid. {0} still to pay on table {1}.', [_money(left), order.tableNumber])
          : tr('Share paid. {0} still to pay on this bill.', [_money(left)]),
    );
    return movedOff;
  }

  /// What the bill still owes, from the bill itself: the screen's own figure
  /// is a frame behind just after a share's items have left the bill.
  Future<int> _owedNow() async {
    final repo = ref.read(orderRepositoryProvider);
    final order = await repo.orderOnce(widget.orderId);
    if (order == null) return _tender.outstandingMinor;
    final left = order.totalMinor - await repo.amountPaid(widget.orderId);
    return left > 0 ? left : 0;
  }

  /// The rest of a table's bill waits on the table: save it there and clear
  /// the till, as Save Table does. Before, Not now went back to the sale
  /// screen with the whole table still on it, and Save Table was the only way
  /// out (Pontardawe RFC, 2026-11-23). Off a table, back to the sale screen.
  Future<void> _leaveRestOnTable() async {
    final order = await ref.read(orderRepositoryProvider).orderOnce(widget.orderId);
    if (!mounted) return;
    final table = order?.tableNumber;
    if (order == null || table == null || !const ['open', 'parked'].contains(order.status)) {
      Navigator.of(context).maybePop();
      return;
    }
    final left = await _owedNow();
    await ref.read(tableRepositoryProvider).park(widget.orderId, table, roomId: order.roomId);
    unawaited(ref.read(syncServiceProvider).flush());
    if (!mounted) return;
    final messenger = context;
    widget.onSettled();
    Navigator.of(context).pop();
    final signedOff = ref
        .read(staffSessionProvider.notifier)
        .signOffAfterTable(ref.read(tillSettingsProvider), table);
    if (!signedOff && messenger.mounted) {
      PosMessenger.success(
        messenger,
        tr('{0} saved: {1} still to pay.', [ref.read(tableNamerProvider)(table, roomId: order.roomId), _money(left)]),
      );
    }
  }

  Future<void> _takeGiftCard(int amount) async {
    final commerce = ref.read(commerceRepositoryProvider);
    final scanned = pendingGiftCode.value;
    pendingGiftCode.value = null;
    final result = await showGiftCardDialog(
      context,
      commerce: commerce,
      outstandingMinor: amount,
      initialCode: scanned,
    );
    if (result == null || !mounted) return;

    try {
      // HELD, not spent. The server reserves the money on the card under a
      // lock, so no other till can promise it, and nothing leaves the card
      // until the sale is recorded (_spendGiftCards). Undo, or leaving the
      // bill unpaid, gives it back. Spending it here, as tills did before,
      // meant Undo put the payment back on the bill and left the money off
      // the customer's card.
      final hold = await commerce.holdGiftCard(
        code: result.reference,
        amountMinor: result.amountMinor,
        orderId: widget.orderId,
        clerkName: ref.read(servedByProvider),
      );
      _heldWith = commerce;
      _record(TenderEntry(
        kind: TenderKind.giftCard,
        amountMinor: hold.amountMinor,
        reference: hold.code,
        holdId: hold.holdId,
      ));
    } on HoldsUnsupported {
      // A back office from before holds. Spend it now, as tills always did.
      await _redeemGiftCardOutright(commerce, result);
    } on CommerceException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast(tr('Could not reach the server to take that card.'));
    }
  }

  Future<void> _redeemGiftCardOutright(
    CommerceRepository commerce,
    RedemptionResult result,
  ) async {
    try {
      // The server is the authority on the balance, and it decrements under a
      // lock — so this must succeed before the till counts the money.
      await commerce.redeemGiftCard(
        code: result.reference,
        amountMinor: result.amountMinor,
        orderId: widget.orderId,
        clerkName: ref.read(servedByProvider),
      );
      _record(TenderEntry(
        kind: TenderKind.giftCard,
        amountMinor: result.amountMinor,
        reference: result.reference,
      ));
    } on CommerceException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast(tr('Could not reach the server to redeem that card.'));
    }
  }

  /// Undo the last payment, giving a gift card's hold back with it.
  void _undoLastTender() {
    final last = _tender.tenders.isEmpty ? null : _tender.tenders.last;
    setState(() {
      // Clears the note count alongside the payment when the payment being
      // undone is the one the note keys built. Left behind, the badges would
      // go on claiming money that had just been handed back.
      if (last != null && last.cashBreakdown != null) {
        _cash = CashTally.empty;
      }
      _tender = _tender.removeLastTender();
    });
    final hold = last?.holdId;
    if (hold != null && !_captured.contains(hold)) _giveBack(hold);
  }

  /// Give a gift card's hold back, saying so -- and saying so when it could
  /// not be done, because the card then stays reserved until the hold lapses.
  Future<void> _giveBack(String holdId) async {
    final commerce = _heldWith;
    if (commerce == null) return;
    try {
      await commerce.releaseGiftCard(holdId);
      if (mounted) PosMessenger.info(context, tr('Given back to the gift card.'));
    } catch (_) {
      if (mounted) {
        PosMessenger.info(
          context,
          tr('The server could not be reached to free the gift card. It frees itself within the hour.'),
        );
      }
    }
  }

  /// Spend every gift card held for this bill.
  ///
  /// Before the sale is written, so the till never records a sale as paid by
  /// a card that was not charged. A capture is safe to repeat -- the server
  /// answers a second one as it did the first -- so "Try again" can never
  /// spend twice. Returns false when the sale must not be recorded yet.
  Future<bool> _spendGiftCards() async {
    final commerce = _heldWith;
    for (final entry in [..._tender.tenders]) {
      final hold = entry.holdId;
      if (hold == null || commerce == null || _captured.contains(hold)) continue;
      while (true) {
        try {
          await commerce.captureGiftCard(holdId: hold, orderId: widget.orderId);
          _captured.add(hold);
          break;
        } catch (e) {
          if (!mounted) return false;
          final index = _tender.tenders.indexOf(entry);
          final canTakeOff = index == _tender.tenders.length - 1 || !_tender.isSplit;
          final choice = await _giftCardTrouble(entry, e, canTakeOff: canTakeOff);
          if (!mounted) return false;
          if (choice == _CardTrouble.retry) continue;
          if (choice == _CardTrouble.later) {
            _toast(tr('The sale is not recorded yet. Undo the last payment and take it again once the server can be reached.'));
            return false;
          }

          // Take it off. Ask for the hold back first: "not held" means the
          // earlier capture DID go through and only its answer was lost, in
          // which case the card has paid and the sale carries on.
          bool? released;
          try {
            released = await commerce.releaseGiftCard(hold);
          } catch (_) {
            released = null;
          }
          if (released == false) {
            _captured.add(hold);
            break;
          }
          setState(() => _tender = _tender.removeTenderAt(index));
          _toast(released == true
              ? tr('Nothing was taken from the gift card. Take the rest another way.')
              : tr('The server could not be reached. If the card was charged, it shows on its history against this sale and can be put back from the back office.'));
          return false;
        }
      }
    }
    return true;
  }

  /// A gift card that could not be charged at the end of the sale: try again,
  /// take the payment off, or (when it cannot come off) leave it for now.
  Future<_CardTrouble> _giftCardTrouble(
    TenderEntry entry,
    Object error, {
    required bool canTakeOff,
  }) async {
    final reason = error is CommerceException
        ? error.message
        : tr('The server could not be reached.');
    final choice = await showDialog<_CardTrouble>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.card_giftcard_outlined, size: 30),
        title: Text(tr('The gift card could not be charged {0}', [_money(entry.amountMinor)])),
        content: Text(
          '$reason\n\n'
          'Nothing has been taken from it yet, and the money is still reserved '
          'for this bill.'
          '${canTakeOff ? '' : '\n\nIt can only come off once the payments taken after it are undone.'}',
        ),
        actions: [
          if (canTakeOff)
            TextButton(
              onPressed: () => Navigator.pop(context, _CardTrouble.takeOff),
              child: Text(tr('Take it off')),
            )
          else
            TextButton(
              onPressed: () => Navigator.pop(context, _CardTrouble.later),
              child: Text(tr('Not now')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _CardTrouble.retry),
            child: Text(tr('Try again')),
          ),
        ],
      ),
    );
    return choice ?? _CardTrouble.retry;
  }

  Future<void> _takeDeposit(int amount) async {
    final commerce = ref.read(commerceRepositoryProvider);
    final result = await showDepositDialog(
      context,
      commerce: commerce,
      outstandingMinor: amount,
    );
    if (result == null || !mounted) return;

    try {
      final applied = await commerce.redeemDeposit(
        reference: result.reference,
        amountMinor: result.amountMinor,
        orderId: widget.orderId,
      );
      _record(TenderEntry(
        kind: TenderKind.deposit,
        amountMinor: applied,
        reference: result.reference,
      ));
    } on CommerceException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast(tr('Could not reach the server to redeem that deposit.'));
    }
  }

  /// A voucher reduces the bill rather than paying it, so it is not recorded
  /// as a tender — it changes what is owed.
  ///
  /// Applying one only *holds* it. It is marked used when the sale settles
  /// (see [_settleIfPaid]): burning it here meant a clerk who applied a voucher
  /// and then backed out of the payment had spent the customer's single-use
  /// voucher on nothing, with no way to give it back.
  Future<void> _takeVoucher() async {
    // Already holding one — offer to take it off rather than silently
    // replacing it, since only one voucher applies to a bill.
    if (_voucherMinor > 0) {
      final remove = await _confirmRemoval(
        tr('Remove voucher {0}?', [_voucherCode]),
        tr('It comes back off the bill and stays unused.'),
      );
      if (remove && mounted) {
        setState(() {
          _voucherMinor = 0;
          _voucherCode = null;
        });
      }
      return;
    }

    final result = await showVoucherDialog(
      context,
      commerce: ref.read(commerceRepositoryProvider),
      subtotalMinor: _tender.totals.netGoodsMinor,
    );
    if (result == null || !mounted) return;

    setState(() {
      _voucherMinor = result.amountMinor;
      _voucherCode = result.reference;
    });
    _settleAfterReprice();
  }

  /// Points, trimmed for showing: whole where whole, else up to two decimals.
  String _fmtPoints(double p) => p == p.roundToDouble()
      ? p.toStringAsFixed(0)
      : p.toStringAsFixed(2);

  /// The points actually spent when the bill took [offMinor] off for them:
  /// all of them when nothing was clamped, otherwise the same share of them,
  /// to five decimals (points are fractional; see data/commerce.dart).
  double _pointsSpent(int offMinor) =>
      redeemedPointsFor(_pointsRedeemed, valueMinor: _pointsMinor, offMinor: offMinor);

  /// The Redeem points key: what is on it, so the clerk can say "you've 105
  /// points, that's £1.05" without opening anything.
  String _redeemLabel() {
    String money(int minor) => '£${(minor / 100).toStringAsFixed(2)}';
    if (_pointsRedeemed > 0) return tr('Points −{0}', [money(_pointsMinor)]);
    final c = _customer;
    if (c != null && c.pointsBalance > 0) {
      return tr('Redeem {0} pts · {1}', [c.pointsLabel, money(c.valueOf(c.pointsBalance))]);
    }
    return tr('Redeem points');
  }

  /// Points also reduce the bill. They are only spent on the server once the
  /// sale settles, so an abandoned payment does not cost the customer points.
  Future<void> _takePoints() async {
    if (_pointsRedeemed > 0) {
      final remove = await _confirmRemoval(
        tr('Take back {0} points?', [_fmtPoints(_pointsRedeemed)]),
        tr('They go back on the bill and stay in the customer\'s balance.'),
      );
      if (remove && mounted) {
        setState(() {
          _pointsMinor = 0;
          _pointsRedeemed = 0;
        });
      }
      return;
    }

    // The member already on the bill (a scanned card, or chosen earlier), so
    // the till knows their scheme and nobody has to search for it.
    final commerce = ref.read(commerceRepositoryProvider);
    var known = _customer;
    if (known == null) {
      final onOrder = (await ref.read(orderRepositoryProvider).orderOnce(widget.orderId))?.customerId;
      if (onOrder != null && onOrder.isNotEmpty) {
        try {
          known = await commerce.loyaltyById(onOrder);
        } catch (_) {
          // Offline or unknown: the search is still there.
        }
      }
    }
    if (!mounted) return;
    final result = await showLoyaltyDialog(
      context,
      commerce: commerce,
      known: known,
      outstandingMinor: _tender.dueNowMinor,
      // So the dialog can tell the customer what this sale will earn them,
      // which is half of why they hand over their number.
      spendMinor: _tender.totals.netGoodsMinor,
    );
    if (result == null || !mounted) return;

    setState(() {
      _customer = result.customer;
      if (result.points > 0) {
        _pointsMinor = result.amountMinor;
        _pointsRedeemed = result.points;
      }
    });
    _settleAfterReprice();
  }

  /// Points or a voucher that leave nothing to pay finish the sale, as the
  /// last tender would: there is no Cash or Card left to press. After the
  /// frame, so the screen has re-priced with them first.
  void _settleAfterReprice() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _settleIfPaid();
    });
  }

  /// Take an amount off the bill as a manual discount. This is the clerk's own
  /// reduction — a goodwill gesture or a price match — as distinct from an
  /// automatic offer or a voucher.
  ///
  /// Offered as a percentage or a cash amount: "give them 10% off" is the more
  /// common instruction, and making the clerk do that arithmetic at the counter
  /// is where discounts go wrong.
  Future<void> _applyManualDiscount() async {
    // A goodwill gesture is money off the till, which is why it is a key a
    // venue can withhold. Asked before the dialog opens rather than after an
    // amount has been typed into it.
    if (!await allowed(context, ref, TillPermission.discount)) return;
    if (!mounted) return;

    final base = _tender.totals.grossMinor - _tender.totals.promoMinor;
    final choice = await showDiscountDialog(
      context,
      subtotalMinor: base,
      current: _discount,
    );
    if (choice == null || !mounted) return;

    setState(() {
      _discount = choice.amountMinor > 0 ? choice : null;
      _manualDiscountMinor = choice.amountMinor;
      _discountTouched = true;
      _entry = '';
    });
    // Stored on the bill at once (1.16.66). It used to stay on this screen
    // only, so the bill's stored total kept the full price: the customer paid
    // the discounted amount and the bill never closed or reached the back
    // office (bug hunt 2026-12-10, id 12).
    await ref
        .read(orderRepositoryProvider)
        .applyDiscount(widget.orderId, choice.amountMinor);
  }

  /// Store what this screen changed on the bill -- the clerk's discount and
  /// the service charge -- so its total is what is being paid (1.16.66). Run
  /// before any tender is written: a bill closes when its payments reach the
  /// STORED total, so one that left these out closed early or never.
  Future<void> _storePayScreen() async {
    await ref.read(orderRepositoryProvider).storePayScreen(
          widget.orderId,
          manualDiscountMinor: _discountTouched ? _manualDiscountMinor : null,
          gratuityBp: _gratuityApplies ? _gratuityBp : 0,
        );
  }

  /// A small yes/no for undoing a reduction. Removing one changes what the
  /// customer owes, so it is not something a stray tap should do.
  Future<bool> _confirmRemoval(String title, String detail) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Keep it')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Remove')),
          ),
        ],
      ),
    );
    return yes ?? false;
  }

  Future<void> _chooseGratuity() async {
    final settings = ref.read(tenderSettingsProvider);
    final bp = await showGratuityDialog(
      context,
      settings: settings,
      baseMinor: _tender.totals.netGoodsMinor,
      currentBp: _gratuityBp,
    );
    if (bp == null || !mounted) return;

    setState(() {
      _gratuityTouched = true;
      _gratuityBp = bp;
      _gratuityApplies = bp > 0;
    });
    // On the bill, in its total, at once (1.16.66; bug hunt id 13).
    await ref.read(orderRepositoryProvider).setGratuity(widget.orderId, bp);
  }

  /// Take one note, the moment it is tapped.
  ///
  /// The note keys are quick-cash keys as of v1.3.2.0: tapping £20 puts £20
  /// against the bill straight away, with no confirmation. They used to count
  /// into a tally that a separate "Take cash" button committed, and the second
  /// press was routinely never made — the clerk had the money in the drawer and
  /// the customer was already leaving.
  ///
  /// Consecutive taps *rewrite one payment* rather than stacking up several.
  /// Three twenties is one £60 cash line reading "3 x £20", which is what the
  /// receipt has to say and what the drawer has to reconcile against; three
  /// separate £20 lines would be a worse record of the same event.
  ///
  /// Two cases fall back to a fresh tender rather than merging:
  ///
  ///  * **A split bill.** See [TenderState.replaceLastTender] — rewriting a
  ///    payment that has just settled a share would credit the revision to the
  ///    next person.
  ///  * **Anything taken since.** A card, a voucher, a gift card between the
  ///    notes means the cash line is no longer the last one, and reaching past
  ///    the card to amend it would undo the card.
  Future<void> _takeNote(int valueMinor) async {
    if (valueMinor <= 0) return;

    final last = _tender.tenders.isEmpty ? null : _tender.tenders.last;
    final merging = !_tender.isSplit &&
        _cash.isNotEmpty &&
        last != null &&
        last.kind == TenderKind.cash &&
        last.cashBreakdown != null;

    final tally = (merging ? _cash : CashTally.empty).add(valueMinor);

    if (merging) {
      // Straight to the state: [_take] would add a payment beside the cash line
      // rather than growing it, and there is nothing to authorise for cash.
      setState(() {
        _entry = '';
        _cash = tally;
        _tender = _tender.replaceLastTender(TenderEntry(
          kind: TenderKind.cash,
          amountMinor: tally.totalMinor,
          cashBreakdown: tally.encode(),
        ));
      });
      _settleIfPaid();
      return;
    }

    // The first note of a run goes through the same [_take] path as every other
    // cash payment, so the split accounting and settle-on-paid behaviour are
    // identical however the money was keyed.
    final before = _tender.tenders.length;
    await _take(TenderKind.cash, valueMinor, cashBreakdown: tally.encode());
    if (!mounted) return;

    // Only claim the note once the tender actually landed. A tap on a settled
    // bill is refused upstream, and a badge for money that was never taken is
    // worse than no badge.
    setState(() {
      _cash = _tender.tenders.length > before ? tally : CashTally.empty;
    });
  }

  /// Hand the counted notes back: undo the cash payment the keys built.
  ///
  /// Removes the whole run rather than the last note. A customer taking their
  /// money back takes all of it, and a clerk who mis-tapped one key is quicker
  /// re-tapping two than hunting for a per-note undo.
  void _undoCashNotes() {
    if (_cash.isEmpty) return;
    final last = _tender.tenders.isEmpty ? null : _tender.tenders.last;
    setState(() {
      if (last != null && last.kind == TenderKind.cash) {
        _tender = _tender.removeLastTender();
      }
      _cash = CashTally.empty;
    });
  }

  /// Void the picked lines from the payment screen.
  ///
  /// Deliberately the same rules as the sale screen: a reason is required for
  /// every removal, and the audit record is pushed straight away rather than
  /// waiting for the periodic flush.
  Future<void> _voidSelected({
    required List<OrderLine> lines,
    required Set<String> selected,
  }) async {
    if (selected.isEmpty) {
      PosMessenger.error(context, tr('Tap the item(s) on the bill first, then Void.'));
      return;
    }

    final going = lines.where((l) => selected.contains(l.id)).toList();
    if (going.isEmpty) return;

    final reason = await showVoidDialog(
      context,
      ref,
      itemCount: going.length,
      itemSummary: going.map((l) => l.name).join(', '),
    );
    if (reason == null) return;

    final repo = ref.read(orderRepositoryProvider);
    final removed = await repo.voidLines(widget.orderId, lineIds: selected, reason: reason);

    // The last item gone: the bill goes too, and its table is free.
    if (await repo.clearIfEmpty(widget.orderId)) {
      unawaited(ref.read(syncServiceProvider).flush());
      if (!mounted) return;
      widget.onSettled();
      Navigator.of(context).pop();
      PosMessenger.success(context, tr('Voided. The bill is clear.'));
      return;
    }

    if (!mounted) return;
    setState(() {
      _selected.clear();
      // The bill just got smaller, so any split is now sized against a total
      // that no longer exists. Drop it rather than leave shares that cannot add
      // up; the clerk re-splits on the new total.
      _tender = _tender.clearSplit();
    });
    unawaited(ref.read(syncServiceProvider).flush());

    PosMessenger.success(
      context,
      going.length == 1
          ? tr('Voided {0} · {1}', [going.first.name, _money(removed)])
          : tr('Voided {0} items · {1}', [going.length, _money(removed)]),
    );
  }

  /// Cancel the whole check and leave the payment screen.
  Future<void> _cancelCheck({required List<OrderLine> lines}) async {
    final repo = ref.read(orderRepositoryProvider);

    // A bill saved to a table is not cancelled in one go (Pontardawe RFC,
    // 2026-10-14): the table is open, items may have gone to the kitchen, and
    // a whole table vanishing with one key is a void nobody can follow. Items
    // come off with Void, one by one or ticked together, each logged with
    // what it was.
    if (cancelRefused(
      tableNumber: (await repo.orderOnce(widget.orderId))?.tableNumber,
      lineCount: lines.length,
    )) {
      if (mounted) PosMessenger.error(context, cancelTableMessage);
      return;
    }

    if (lines.isEmpty) {
      await repo.voidOrder(widget.orderId, reason: tr('Empty'));
      if (!mounted) return;
      widget.onSettled();
      Navigator.of(context).pop();
      return;
    }

    if (!mounted) return;
    final reason = await showVoidDialog(context, ref, wholeCheck: true);
    if (reason == null) return;

    await repo.voidOrder(widget.orderId, reason: reason);
    unawaited(ref.read(syncServiceProvider).flush());

    if (!mounted) return;
    // onSettled clears the till down to a fresh sale, which is what a cancelled
    // check needs too — the order it was showing no longer exists.
    widget.onSettled();
    Navigator.of(context).pop();
    PosMessenger.success(context, tr('Check cancelled.'));
  }

  /// The venue's split choices from the back office, read once per screen.
  SplitOptions? _splitOptions;

  Future<SplitOptions> _loadSplitOptions() async => _splitOptions ??= await SplitOptions.fetch(
        ref.read(apiBaseProvider),
        ref.read(sessionProvider).terminalToken,
      );

  Future<void> _chooseSplit() async {
    final order = await ref.read(orderRepositoryProvider).orderOnce(widget.orderId);
    final options = await _loadSplitOptions();
    if (!mounted) return;
    final choice = await showSplitDialog(
      context,
      state: _tender,
      options: options,
      // One person leaving a table early pays for their items, and the rest
      // stays on the table. Only on a table, and only before money is taken.
      canKeepRest: order?.tableNumber != null && _tender.paidMinor == 0,
      // Each share can be printed as its own bill, which is the whole point of
      // splitting one in a restaurant: three people want three slips before
      // anybody pays. The total is passed in because only the tender engine
      // knows a share's portion of a bill-wide offer — so the figure on the
      // paper is the figure on the card is the figure charged.
      onPrintShare: (lineIds, title, totalMinor, quantities) =>
          TillActions.printCurrentBill(
        context,
        ref,
        widget.orderId,
        onlyLines: lineIds,
        title: title,
        totalMinor: totalMinor,
        // Only ever non-empty when a line was divided. See
        // `data/split_portions.dart`.
        lineQuantities: quantities,
      ),
    );
    if (choice == null || !mounted) return;

    final leaving = choice.payAndKeep;
    if (leaving != null && leaving.isNotEmpty && order?.tableNumber != null) {
      await _payAndKeepRest(order!, leaving);
      return;
    }

    setState(() {
      final split = switch (choice.mode) {
        SplitMode.equally => _tender.splitEqually(choice.ways),
        SplitMode.byItem => _tender.splitByItems(choice.groups ?? const []),
        SplitMode.byAmount => _tender.splitByAmounts(choice.amounts),
        _ => _tender.clearSplit(),
      }.namedShares(choice.names);
      // Pay Now on a card means "this one, now" — so the board comes back
      // already asking for that share rather than for share one.
      final wanted = choice.payShare;
      _tender = wanted == null ? split : split.selectShare(wanted);
    });
  }

  /// Move [lineIds] onto a bill of their own, put the rest of the table's
  /// bill back on the table, and take payment for the new bill only.
  ///
  /// The move is the table repository's splitLines: one transaction, both
  /// bills recalculated, so money is never on neither bill.
  Future<void> _payAndKeepRest(Order order, List<String> lineIds) async {
    final tables = ref.read(tableRepositoryProvider);
    final String newId;
    try {
      newId = await tables.splitLines(widget.orderId, lineIds);
      await tables.park(widget.orderId, order.tableNumber!, roomId: order.roomId);
    } catch (e) {
      if (mounted) PosMessenger.error(context, tr('Could not split that off: {0}', [e]));
      return;
    }
    if (!mounted) return;
    PosMessenger.info(context, tr('The rest is saved on table {0}.', [order.tableNumber]));
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => PaymentPage(orderId: newId, onSettled: widget.onSettled),
      ),
    );
  }

  /// Whether the sale is already being committed.
  ///
  /// [_settleNow] is a long run of awaits — the order rows, the voucher, the
  /// points — before anything modal covers the screen, and a second entry during
  /// that window would write every tender to the order a second time. That was
  /// always reachable in principle; it becomes likely with the note keys, which
  /// land a payment per tap and invite exactly the double-tap that triggers it.
  bool _settling = false;

  /// Commit the sale once everything is paid.
  Future<void> _settleIfPaid() async {
    if (_settling || !_tender.settled) return;
    _settling = true;
    try {
      await _settleNow();
    } finally {
      // Not re-armed when the page has gone: a completed sale pops it, and the
      // flag has nothing left to guard.
      if (mounted) _settling = false;
    }
  }

  Future<void> _settleNow() async {
    // Gift cards first. Until each held card is actually charged, the sale is
    // not recorded as paid by it.
    if (!await _spendGiftCards()) return;

    final repo = ref.read(orderRepositoryProvider);
    final session = await ref.read(sessionRepositoryProvider).current();

    // Record every tender against the order, so the Z report and the receipt
    // both show how the bill was actually paid.
    final servedBy = ref.read(servedByProvider);
    final servedById = ref.read(servedByIdProvider);

    // Points and a voucher come off what is due on this screen, but the bill
    // keeps its full price, and a bill closes only once what has been paid
    // reaches it. So they are recorded as payments too, first, and the last
    // tender closes the bill (or the points do, when they paid for all of
    // it). Without this a points sale never closed: Pontardawe RFC,
    // 2026-10-21, a Freddo with 35p of points left open.
    //
    // Every tender is written in one go and the sale is queued once, after
    // all of them (1.16.66): one call per tender closed the bill on the tender
    // that reached the total and queued it again on each one after, and the
    // server refused those later copies -- with their payments -- as
    // duplicates (bug hunt 2026-12-10, id 13). The discount and service
    // charge from this screen go on the bill first, so its stored total is
    // the one being paid (ids 12 and 13).
    await _storePayScreen();
    final redeemedPoints = _tender.totals.pointsMinor;
    final voucherOff = _tender.totals.voucherMinor;
    await repo.settleAll(
      widget.orderId,
      [
        if (redeemedPoints > 0)
          TenderRecord(
            method: TenderKind.points.method,
            amountMinor: redeemedPoints,
            reference: '${_fmtPoints(_pointsSpent(redeemedPoints))} points',
          ),
        if (voucherOff > 0)
          TenderRecord(
            method: TenderKind.voucher.method,
            amountMinor: voucherOff,
            reference: _voucherCode,
          ),
        for (final entry in _tender.tenders)
          // A share of a split already written to the bill (_saveSettledShare).
          if (!entry.saved)
            TenderRecord(
              method: entry.kind.method,
              amountMinor: entry.amountMinor,
              cashBreakdown: entry.cashBreakdown,
              // What the card machine said about this tender. These were on
              // the entry and never reached the row, so the acquirer's
              // reference, the tip and the cashback all stopped here -- the
              // back office had no reference to match a Dojo webhook to, and
              // no cashback to report.
              reference: entry.reference,
              gratuityMinor: entry.gratuityMinor,
              entryMode: entry.entryMode,
              cashbackMinor: entry.cashbackMinor,
            ),
      ],
      sessionId: session.id,
      staffId: servedById,
      staffName: servedBy,
    );

    final commerce = ref.read(commerceRepositoryProvider);

    // A practice sale touches nothing on the server: no voucher is marked used,
    // no points move and no membership is renewed. The tenders above were
    // closed on this till only (see OrderRepository.settle).
    final practice = await _isPractice();

    // Mark the voucher used only now. Doing it when it was applied burned a
    // single-use voucher on a payment the clerk then abandoned, with no way to
    // hand it back.
    final voucher = _voucherCode;
    if (!practice && voucher != null && _voucherMinor > 0) {
      try {
        await commerce.redeemVoucher(voucher);
      } catch (_) {
        // The sale is paid and the customer has had the discount. A voucher
        // that could not be marked used is a reconciliation problem for the
        // back office, not a reason to hold up the receipt.
      }
    }

    // Loyalty is moved only now for the same reason: points are spent when the
    // sale completes, and earned on what was actually paid for the goods.
    //
    // THE CUSTOMER IS READ OFF THE ORDER, not off `_customer`. The page
    // variable is set only when a member is attached from THIS page; a member
    // attached on the sale page, or by swiping their card, reaches settle with
    // it null -- and then nothing was earned, no visit was counted and the
    // Activity page stayed empty, which is what the venue reported (1.8.1.0).
    // The renewal below has read the order for the same reason since 1.6.8.0.
    final settledOrder = await repo.watchOrder(widget.orderId).first;
    // Gift card money sold on this bill: loaded onto the cards below, and not
    // spend that earns points -- it earns when the card is spent.
    // One load per card: the server keys a load on the bill and the card, so
    // two top-ups of the same card on one bill go on together.
    final byCard = <String, int>{};
    for (final l in await repo.watchLines(widget.orderId).first) {
      final code = giftTopUpCode(l);
      if (code == null || l.quantity <= 0) continue;
      byCard[code] = (byCard[code] ?? 0) + (l.unitPriceMinor * l.quantity).round();
    }
    final topUps = [
      for (final e in byCard.entries) (code: e.key, amountMinor: e.value),
    ];
    final topUpMinor = topUps.fold<int>(0, (sum, t) => sum + t.amountMinor);
    final customerId = earningCustomer(
      attachedHere: _customer?.id,
      onOrder: settledOrder.customerId,
    );
    if (!practice && customerId != null) {
      try {
        // What the points actually took off, after the bill clamped them: a
        // discount keyed after the points can leave less to pay than they
        // were worth, and the customer gives up only the points for the money
        // they got (bug hunt 2026-12-10, id 73).
        final pointsOff = _tender.totals.pointsMinor;
        if (_pointsRedeemed > 0 && pointsOff > 0) {
          await commerce.movePoints(
            customerId: customerId,
            kind: 'redeem',
            points: _pointsSpent(pointsOff),
            // The exact money taken off, so the ledger records what the
            // customer actually got rather than points x value.
            valueMinor: pointsOff,
            orderId: widget.orderId,
          );
        }
        // A scheme that earns on some departments only: the part of the
        // spend that was on them. Null, and the whole spend earns, otherwise.
        final earnScheme = LoyaltyScheme.decode(settledOrder.customerScheme);
        int? eligible;
        if (earnScheme != null && earnScheme.earnDepartments.isNotEmpty) {
          final settledLines = await repo.watchLines(widget.orderId).first;
          eligible = eligibleSpendMinor(
            earnScheme,
            [
              for (final l in settledLines)
                (
                  pluId: l.pluId,
                  grossMinor: (l.unitPriceMinor * l.quantity).round(),
                ),
            ],
            departments: await repo.departmentsOf(
              settledLines.map((l) => l.pluId),
            ),
            netGoodsMinor: _tender.totals.netGoodsMinor,
          );
        }
        await commerce.movePoints(
          customerId: customerId,
          kind: 'earn',
          spendMinor: (_tender.totals.netGoodsMinor - topUpMinor).clamp(0, 1 << 40),
          eligibleSpendMinor: eligible,
          orderId: widget.orderId,
        );
      } catch (_) {
        // Points are a loyalty nicety; failing to award them must never block
        // handing the customer their receipt.
      }
    }

    // ---- The membership, if this bill renewed one ------------------------
    //
    // Here, beside the points, and for the same reason: the fee has just been
    // taken. Doing it when the clerk pressed Renew would have meant a voided
    // bill leaving a card working for another year — the member walks away,
    // the sale is cancelled, and nothing was paid.
    //
    // Read off the ORDER rather than off `_customer`, because the two are not
    // the same thing. A bill can be started on one terminal, parked on a
    // table, picked up on another and paid an hour later; the line carrying the
    // renewal travels with it and a variable on this page does not.
    try {
      final order = await repo.watchOrder(widget.orderId).first;
      final renewFor = order.customerId;
      if (!practice && renewFor != null && renewFor.isNotEmpty) {
        final lines = await repo.watchLines(widget.orderId).first;
        final settings = await commerce.membershipSettings();
        // Which PLUs renew, from the till's own catalogue plus the venue's
        // old single-PLU setting — so a back office that has not been updated
        // yet still renews on the product it names. See data/membership.dart.
        final renewing = renewingPlus(
          ref.read(productsProvider).value ?? const <Product>[],
          legacyPlu: settings.plu,
        );
        if (billRenewsMembership(lines, renewing: renewing)) {
          // A venue with the Memberships module posts to it: the join or the
          // renewal lands in the member's history with what was paid, and a
          // family plan moves together. The plan and whether it is a join
          // are on the lines themselves -- see data/membership.dart.
          final settlement = membershipSettlement(lines, renewing: renewing);
          final expiry = ref.read(tillModulesProvider).memberships
              ? await _postToMemberships(renewFor, settlement, servedBy)
              : (await commerce.renewMembership(renewFor)).membershipExpiry;
          if (mounted && expiry != null) {
            PosMessenger.success(
              context,
              '${settlement.joins ? 'Membership started, running to' : 'Membership renewed to'} '
              '${_shortDay(expiry)}.',
            );
          }
        }
      }
    } catch (e) {
      // The money is taken and the customer is holding a receipt. A renewal
      // that could not be posted is a date to correct in the back office, not
      // a reason to stop the sale — but it is said out loud rather than
      // swallowed, because a clerk who is told can write it down and a clerk
      // who is not cannot.
      if (mounted) {
        PosMessenger.error(
          context,
          'The fee was taken but the membership date could not be updated. '
          'Renew it in the back office. ($e)',
        );
      }
    }

    // ---- Gift cards sold or topped up on this bill -----------------------
    //
    // Loaded only now, once the money is in: a top-up rung up and then voided
    // never puts anything on the card. Keyed by the order, so a retry after a
    // dropped connection does not load the card twice.
    _giftReceipt.clear();
    if (!practice) {
      for (final t in topUps) {
        try {
          final card = await commerce.loadGiftCard(
            code: t.code,
            amountMinor: t.amountMinor,
            orderId: widget.orderId,
            clerkName: servedBy,
          );
          _giftReceipt[t.code] = GiftCardBalance(
            code: t.code,
            loadedMinor: t.amountMinor,
            balanceMinor: card.balanceMinor,
          );
          if (mounted) {
            PosMessenger.success(
              context,
              tr('Gift card {0} now holds {1}.', [t.code, _money(card.balanceMinor)]),
            );
          }
        } catch (e) {
          if (mounted) {
            PosMessenger.error(
              context,
              'The money was taken but gift card ${t.code} could not be loaded. '
              'Top it up in the back office. ($e)',
            );
          }
        }
      }
    }

    // ---- Gift cards spent on this bill, and what they hold now ----------
    //
    // For the receipt, which always prints when a gift card was topped up or
    // spent (Pontardawe RFC, 2026-11-25). The balance is read after the spend;
    // a card that cannot be read prints without one rather than holding up
    // the sale.
    if (!practice) {
      final spent = <String, int>{};
      for (final t in _tender.tenders) {
        final code = t.reference;
        if (t.kind != TenderKind.giftCard || code == null || code.isEmpty) continue;
        spent[code] = (spent[code] ?? 0) + t.amountMinor;
      }
      for (final e in spent.entries) {
        int? balance;
        try {
          balance = (await commerce.giftCard(e.key)).balanceMinor;
        } catch (_) {}
        final loaded = _giftReceipt[e.key];
        _giftReceipt[e.key] = GiftCardBalance(
          code: e.key,
          loadedMinor: loaded?.loadedMinor ?? 0,
          spentMinor: e.value,
          balanceMinor: balance ?? loaded?.balanceMinor,
        );
      }
    }

    // ---- Staff drinks: a slip with a code for each one -------------------
    //
    // Nicky (2026-10-30): drinks bought for staff "off customers" were a scam
    // nobody could check. Printed only now the drink is paid for, and a code
    // per drink, so two pints are two slips. See data/staff_drinks.dart.
    if (!practice) await _issueStaffDrinks(servedBy);

    if (!mounted) return;

    // The drawer, if any part of this bill was paid in cash. It is wired into
    // the receipt printer's kick port, so opening it is a printer command —
    // the same one the No Sale key sends.
    //
    // Fired here, as soon as the sale is recorded and before anything is
    // printed or shown: the clerk's next move is to take notes out of a drawer
    // that has to be open for them to make it. A split bill counts — cash in
    // the drawer is cash in the drawer, whatever settled the rest of it.
    if (_tender.tenders.any((t) => t.kind == TenderKind.cash && !t.saved)) {
      await TillActions.openCashDrawerQuietly(ref);
      if (!mounted) return;
    }

    unawaited(_publishReceipt());

    // The kitchen's copy, before anything can take the screen away. Only the
    // lines it has not already been sent go out, so a table that was fired
    // when it was saved does not print a second time when it is paid.
    await TillActions.fireKitchen(
      context,
      ref,
      orderId: widget.orderId,
      reason: KitchenFire.sale,
    );
    if (!mounted) return;

    // Resolved through the root container *before* the page pops, and used
    // after. This State is disposed by the pop, and `ref` with it — the same
    // reason _publishReceipt goes through the container.
    final container = ProviderScope.containerOf(context, listen: false);
    final settings = container.read(tillSettingsProvider);

    // The finished sale, on the customer's screen, before anything else.
    //
    // Every sale and not only the ones with change to hand back. This used to
    // live inside _showChange, which returns early when change is zero — so a
    // card sale and an exact-cash sale published nothing at all, and the
    // customer's screen went from the live bill straight to adverts. The
    // thank-you the venue configured was never drawn on the two most common
    // ways of paying.
    //
    // With the lines on it, too. `paid` with no lines is not a sale as far as
    // the display is concerned — Basket.hasSale wants both — so the old
    // snapshot was discarded by the very rule meant to hold it up.
    //
    // Resolved off the root container, like the settings above: this runs as
    // the page is popping and `ref` goes with it.
    unawaited(
      _publishFinishedSale(
        container.read(customerDisplayProvider),
        container.read(orderRepositoryProvider),
        _tender,
      ),
    );

    // Change next, before anything else can cover it. The customer is standing
    // there waiting for money out of the drawer, and a receipt prompt in front of
    // that instruction is how change gets forgotten.
    final timedOut = await _showChange(settings);
    if (!mounted) return;

    // Printed whether or not the window timed out. This is no longer a dialog
    // that could be left stranded behind the idle screen — it is a receipt
    // coming out of a printer, and a customer who walked away from the counter
    // is exactly who a printed receipt is waiting for.
    await _autoPrintReceipt();
    if (!mounted) return;

    widget.onSettled();
    Navigator.of(context).pop();

    final staff = container.read(staffSessionProvider.notifier);

    // What the countdown promised, and the reason the venue asked for it: the
    // member of staff is signed off and the screen goes back to the picture, so
    // an unattended till is not left open on somebody's shift.
    if (timedOut) staff.signOff();

    // Drop to the idle screen, if the venue has asked for one after every sale —
    // or if the window timed out, which is the same instruction arriving by a
    // different route.
    if (settings.idleEnabled && (settings.idleAfterSale || timedOut)) {
      staff.showIdle();
    }
  }

  /// How much change to hand over.
  ///
  /// A box with one number on it, which is what the moment needs: the clerk is
  /// counting notes out of a drawer and the only question is how much.
  /// Everything else the old confirmation dialog said has either already
  /// happened or is on the receipt.
  ///
  /// Nothing is shown when there is no change — the customer paid exactly, or by
  /// card — because a box saying "£0.00 change" is one more tap between the sale
  /// and the next customer.
  ///
  /// It used to wait for a tap and nothing else, on the reasoning that change
  /// which vanishes on its own is change the customer leaves without. That was
  /// the wrong half of the problem. The tap does not always come — the clerk
  /// hands the money over and turns to the next customer — and what was actually
  /// left behind was a till sat open on somebody's shift with a change box on
  /// it. So it counts down instead, and the countdown is *visible*: the number
  /// stays up, the box says what is about to happen, and any touch stops it.
  ///
  /// Returns true when the countdown ran out rather than being dismissed, which
  /// is what tells the caller to sign the staff member off.
  Future<bool> _showChange(TillSettings settings) async {
    final change = _tender.changeMinor;
    if (change <= 0) return false;

    // What the customer sees is published by _publishFinishedSale before this
    // runs — every sale, with its items, change included. It used to be done
    // here, which meant it never happened on a card or exact-cash sale because
    // of the early return above.
    final timedOut = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _ChangeWindow(
        changeMinor: change,
        seconds: settings.changeWindowSeconds,
      ),
    );

    // Deliberately not cleared here.
    //
    // A change figure left on a customer-facing screen is the next customer's
    // first sight of the till and is somebody else's money — which is why this
    // used to clear immediately. But clearing on the clerk's timing rather than
    // the customer's is what made the venue's thank-you setting do nothing: the
    // window closes the moment the clerk hands the money over, often within two
    // seconds, and the screen was blanked before the customer had looked up.
    //
    // The hold in CustomerDisplayFeed takes it down instead, after the time the
    // venue set, and a new sale replaces it at once.
    return timedOut ?? false;
  }

  /// Put the finished sale on the customer's screen, and set how long it holds.
  ///
  /// Called for every settled sale. The items stay up with what was handed over
  /// and what is coming back underneath, and the venue's thank-you under that;
  /// the hold in CustomerDisplayFeed keeps it there for the configured time and
  /// drops any idle that would wipe it — a new bill starting behind the clerk,
  /// most often.
  Future<void> _publishFinishedSale(
    CustomerDisplayFeed display,
    OrderRepository repo,
    TenderState tender,
  ) async {
    // Read here rather than threaded down from the build method: settling is a
    // long run of awaits and the lines the customer should see are the ones on
    // the bill that was just closed, not a list captured before a voucher or a
    // gratuity changed it. Settling does not delete the lines — only voiding
    // does — so they are still there to read.
    final lines = await repo.linesOnce(widget.orderId);
    if (lines.isEmpty) return;

    // The venue's own settings, read now rather than cached: a manager who
    // changes the hold or the message on the till mid-service should see the
    // next sale honour it.
    //
    // Read before publishing, so the hold is in place by the time the snapshot
    // lands — setting it afterwards would leave the first idle of the next bill
    // free to wipe the screen.
    final control = await readDisplayControl();
    display.thankYouHold = Duration(seconds: control.thankYouSeconds);

    await display.publish(
      snapshotFor(
        lines: lines,
        paid: true,
        subtotalMinor: tender.totals.grossMinor,
        discountMinor: tender.totals.savedMinor,
        taxMinor: tender.totals.taxMinor,
        totalMinor: tender.totals.totalMinor,
        paidMinor: tender.paidMinor,
        changeMinor: tender.changeMinor,
        message: control.thankYou,
      ),
    );
  }

  /// The amount a tender key will take: what the clerk has keyed, or — when
  /// they have keyed nothing — the whole balance.
  ///
  /// Lives here rather than in the tender column because the keypad and the
  /// tender keys are separate columns of the board now, and both have to agree
  /// on the figure. One owner, read by both.
  int get _amountMinor {
    final keyed = double.tryParse(_entry);
    if (keyed != null && keyed > 0) return (keyed * 100).round();
    return _tender.dueNowMinor;
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(orderRepositoryProvider);
    final settings = ref.watch(tenderSettingsProvider);
    final pay = PayPalette.of(context);
    final width = MediaQuery.sizeOf(context).width;

    return StreamBuilder<Order>(
      stream: repo.watchOrder(widget.orderId),
      builder: (context, orderSnap) {
        return StreamBuilder<List<OrderLine>>(
          stream: repo.watchLines(widget.orderId),
          builder: (context, linesSnap) {
            final order = orderSnap.data;
            final lines = linesSnap.data ?? const <OrderLine>[];

            // Re-price on every rebuild, then carry the payments already taken
            // across — the bill can change while it is being paid (a gratuity
            // added, a voucher applied) and the tenders must survive that.
            final totals = _totals(lines, order);
            _tender = _tender.copyWith(totals: totals);

            // A split asked for on the tables screen is applied once the bill
            // has actually priced — dividing before the lines have loaded would
            // split zero into N shares of nothing.
            if (!_initialSplitApplied &&
                widget.initialSplitWays >= 2 &&
                totals.totalMinor > 0) {
              _initialSplitApplied = true;
              _tender = _tender.splitEqually(widget.initialSplitWays);
            }

            // The Split key on the sale screen. Same guard and the same
            // reason: once the bill has priced, once only, and after the frame
            // rather than during it — a dialog opened inside build is a dialog
            // opened during a layout.
            if (!_splitOpened && widget.openSplit && totals.totalMinor > 0) {
              _splitOpened = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) unawaited(_chooseSplit());
              });
            }

            // A membership on the bill with nobody on it: ask who it is for,
            // once, before any money is taken.
            if (!_membershipAsked && totals.totalMinor > 0) {
              _membershipAsked = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) unawaited(_askMembershipHolder());
              });
            }

            final denominations =
                ref.watch(cashDenominationsProvider).value ??
                    const <CashDenomination>[];

            // Selection is kept honest against the live lines: a line voided a
            // moment ago must not stay ticked and be voided again.
            final selected = _selected
                .where((id) => lines.any((l) => l.id == id))
                .toSet();

            // The loyalty flow on this screen is the one place the till holds
            // a live points balance, so it is the one place the card can quote
            // one. Everywhere else the balance is absent rather than stale.
            final billCustomer = BillCustomer.of(
              order,
              pointsBalance: _customer?.pointsBalance.round() ?? 0,
            );

            final check = PayCheckPanel(
              totals: totals,
              tableNumber: order?.tableNumber,
              tableLabel: ref.watch(tableNamerProvider)(order?.tableNumber, roomId: order?.roomId),
              covers: order?.covers,
              customer: billCustomer,
              // Who the bill is for stops being a choice the moment money has
              // been taken against it — see _canAmend.
              onChangeCustomer: _canAmend ? _attachCustomer : null,
              onRemoveCustomer: _canAmend && billCustomer != null
                  ? () => _removeCustomer(order?.customerName)
                  : null,
              selectedLineIds: selected,
              // Same gesture as the sale screen, so Void behaves identically on
              // both. Only offered while nothing has been tendered — see
              // _canAmend.
              onTapLine: _canAmend
                  ? (l) => setState(() {
                        if (!_selected.remove(l.id)) _selected.add(l.id);
                      })
                  : null,
            );

            final column = TenderColumn(
              state: _tender,
              settings: settings,
              denominations: denominations,
              amountMinor: _amountMinor,
              onTender: _take,
              noteKeys: CashNotesPanel(
                denominations: denominations,
                tally: _cash,
                onTakeNote: _takeNote,
                onUndo: _undoCashNotes,
              ),
              onGratuity: _chooseGratuity,
              onSplit: settings.allowSplitBill ? _chooseSplit : null,
              // Teya's SDK has no cashback: offering it would only ever
              // charge the sale (2026-12-15).
              onCashback: settings.allowCashback && ref.watch(teyaProvider) == null
                  ? _cardWithCashback
                  : null,
              onSelectShare: (i) =>
                  setState(() => _tender = _tender.selectShare(i)),
              onClearSplit: () =>
                  setState(() => _tender = _tender.clearSplit()),
              // Gives a gift card's hold back, and clears the note count when
              // the payment being undone is the one the note keys built.
              onUndo: _undoLastTender,
              onCustomer: _attachCustomer,
              onDiscount: _applyManualDiscount,
              onPrintBill: () =>
                  TillActions.printCurrentBill(context, ref, widget.orderId),
              redeemLabel: _redeemLabel(),
              redeemHighlighted: _pointsRedeemed > 0 ||
                  (_customer?.pointsBalance ?? 0) > 0,
            );

            final keypad = PayKeypad(
              state: _tender,
              settings: settings,
              entry: _entry,
              amountMinor: _amountMinor,
              onKey: _key,
              onTender: _take,
            );

            // The venue's own chrome for this screen, when it has arranged
            // any. Both null for every venue that has not, and then the board
            // is drawn exactly as it always was.
            final (payTopBar, payBottomBar) =
                VenueTopBarBody.paymentBars(ref);

            Widget barOf(TillScreen bar) => _PayBar(
                  bar: bar,
                  orderId: widget.orderId,
                  order: order,
                  totalMinor: totals.totalMinor,
                  onVoid: _canAmend
                      ? () => _voidSelected(lines: lines, selected: selected)
                      : null,
                  onCancel:
                      _canAmend ? () => _cancelCheck(lines: lines) : null,
                );

            return Scaffold(
              backgroundColor: pay.canvas,
              body: SafeArea(
                child: Column(
                  children: [
                    _PayHeader(
                      tableNumber: order?.tableNumber,
                      tableLabel: ref.watch(tableNamerProvider)(order?.tableNumber, roomId: order?.roomId),
                      covers: order?.covers,
                      clerkName: ref.read(servedByProvider),
                      // VOID AND CANCEL ARE NOT HERE ANY MORE WHEN THERE IS A
                      // BAR. "We can remove the void and cancel because they
                      // will now be on the top and bottom bars." Both keys are
                      // on the bars — the same two keys, in the same places
                      // they sit on the sale screen — and two of each, a tap
                      // apart, is how a clerk presses the wrong one.
                      //
                      // They stay on the header for a venue running the
                      // built-in board with no bars at all, because that venue
                      // would otherwise have to back out to the sale screen to
                      // take one mis-rung item off, which is how a whole check
                      // ends up cancelled instead of one line.
                      onVoid: _canAmend && payTopBar == null && payBottomBar == null
                          ? () => _voidSelected(
                                lines: lines,
                                selected: selected,
                              )
                          : null,
                      onCancel:
                          _canAmend && payTopBar == null && payBottomBar == null
                              ? () => _cancelCheck(lines: lines)
                              : null,
                      bar: payTopBar == null ? null : barOf(payTopBar),
                    ),
                    // Expanded, so the board gives the bars their room rather
                    // than the bars overflowing it. The venue asked for the
                    // keys to "scale down slightly" and this is where that
                    // happens: _board is proportional, so it simply gets a
                    // shorter box and draws itself into it.
                    Expanded(
                      child: _board(
                        context,
                        width: width,
                        check: check,
                        column: column,
                        keypad: keypad,
                      ),
                    ),
                    if (payBottomBar != null) barOf(payBottomBar),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Lay the three columns out for the terminal in front of us.
  ///
  /// The board is a 1920px design and it is drawn as one wherever there is room:
  /// the check on the left, the money in the middle, the keypad on the right,
  /// in the proportions it was accepted at. What changes below that is *how
  /// many columns are on screen at once*, never the columns themselves — a
  /// clerk who learns the till on the counter must find the same keys in the
  /// same order on a handheld.
  Widget _board(
    BuildContext context, {
    required double width,
    required Widget check,
    required Widget column,
    required Widget keypad,
  }) {
    const pad = 20.0;
    const gap = 20.0;

    // Three columns. The proportions are the design's own — 460 / 844 / 520 of
    // 1824 — held as ratios so a 1366px till gets the same board rather than
    // the same pixels with the keypad off the edge.
    if (width >= 1100) {
      final horizontal = width >= 1500 ? 28.0 : 16.0;
      final content = width - horizontal * 2 - gap * 2;
      final checkWidth = (content * 0.252).clamp(280.0, 460.0);
      final keypadWidth = (content * 0.285).clamp(300.0, 520.0);

      return Padding(
        padding: EdgeInsets.fromLTRB(horizontal, pad, horizontal, pad + 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: checkWidth, child: check),
            const SizedBox(width: gap),
            Expanded(child: column),
            const SizedBox(width: gap),
            SizedBox(width: keypadWidth, child: keypad),
          ],
        ),
      );
    }

    // Not wide enough for three. The money and the keypad stay together —
    // keying an amount and taking it is one action — and the check moves to a
    // tab beside them.
    if (width >= 760) {
      return _tabbed(
        context,
        tabs: [tr('Pay'), tr('Check')],
        views: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: column),
              const SizedBox(width: 14),
              SizedBox(width: width * 0.34, child: keypad),
            ],
          ),
          check,
        ],
      );
    }

    // A handheld. One column at a time.
    return _tabbed(
      context,
      tabs: [tr('Pay'), tr('Keys'), tr('Check')],
      views: [column, keypad, check],
    );
  }

  /// The shortest a column may be drawn before the tab scrolls instead. Below
  /// this the scale factors are producing keys nobody can hit.
  static const _minColumnHeight = 620.0;

  Widget _tabbed(
    BuildContext context, {
    required List<String> tabs,
    required List<Widget> views,
  }) {
    final pay = PayPalette.of(context);

    return DefaultTabController(
      length: tabs.length,
      child: Column(
        children: [
          TabBar(
            labelColor: pay.accent,
            unselectedLabelColor: pay.inkMuted,
            indicatorColor: pay.accent,
            dividerColor: pay.panelLine,
            tabs: [for (final t in tabs) Tab(text: t)],
          ),
          Expanded(
            child: TabBarView(
              children: [
                for (final v in views)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
                    // The columns are laid out against the height they are
                    // given, and on a handheld in landscape that height is not
                    // enough to draw a keypad and a note strip at a size worth
                    // having. Rather than compress everything past legibility,
                    // the column keeps a floor and the tab scrolls to it — the
                    // one place on this screen where scrolling is the lesser
                    // evil, because the alternative is keys too small to hit.
                    child: LayoutBuilder(
                      builder: (context, box) {
                        if (box.maxHeight >= _minColumnHeight) return v;
                        return SingleChildScrollView(
                          child: SizedBox(height: _minColumnHeight, child: v),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Attach a customer without redeeming anything, so the sale still earns
  /// them points.
  /// Take the customer off the bill, and their standing discount with them.
  Future<void> _removeCustomer(String? customerName) async {
    final name = (customerName ?? '').trim().isEmpty
        ? tr('The customer')
        : customerName!.trim();

    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Take the customer off this bill?')),
        content: Text(
          tr('{0} comes off, and any discount they carry goes with them.', [name]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Keep')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Take off')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;

    await ref.read(orderRepositoryProvider).clearCustomer(
          widget.orderId,
          revertLevel: ref.read(currentPriceLevelProvider),
        );
    if (mounted) setState(() => _customer = null);
  }

  Future<void> _attachCustomer() async {
    final result = await showLoyaltyDialog(
      context,
      commerce: ref.read(commerceRepositoryProvider),
      outstandingMinor: _tender.dueNowMinor,
      redeem: false,
    );
    final picked = result?.customer;
    if (picked == null || !mounted) return;

    // The fourth door onto a bill, and it gets the same gate as the other
    // three. A membership that has run out is refused here too — the money is
    // being taken on this screen, which makes it the last place an expired
    // card could still be used.
    final member = ExpiredMember.fromLoyalty(picked);
    final gate = await checkMembership(
      context,
      ref,
      orderId: widget.orderId,
      member: member,
    );
    if (!mounted) return;
    if (gate == MembershipGate.refused) {
      sayMembership(context, gate, member: member);
      return;
    }

    setState(() => _customer = picked);

    // And onto the order, which is where the check reads it from.
    //
    // This used to set _customer alone. The customer was then real enough to
    // earn points at the end of the sale and invisible everywhere else — the
    // bill did not name them, the receipt did not, and a bill saved back to a
    // table forgot them entirely. Attaching to the order is what makes the
    // customer a fact about the bill rather than a fact about this screen.
    await ref.read(orderRepositoryProvider).attachCustomer(
          widget.orderId,
          id: picked.id,
          name: picked.name,
          membershipExpiry: gate == MembershipGate.renewing
              ? null
              : picked.membershipExpiry,
          discountType: picked.discountType,
          discountValue: picked.discountValue,
          phone: picked.phone,
          cardNumber: picked.cardNumber,
          pointsBalance: picked.pointsBalance.round(),
          scheme: picked.scheme,
          memberNumber: picked.memberNumber,
          revertLevel: ref.read(currentPriceLevelProvider),
        );
    if (!mounted) return;
    if (gate == MembershipGate.renewing) {
      sayMembership(context, gate, member: member);
    }
  }
}

/// What to hand back, and how long the till will wait before it signs off.
///
/// Deliberately close to full screen. The venue asked for it bigger, and the
/// reason it should be is that this number is read from the far side of a
/// counter by two people at once — the clerk counting it out of the drawer and
/// the customer checking it. So the amount takes whatever room the terminal has:
/// a [FittedBox] rather than a fixed size, because a phone, a 10" tablet and a
/// 1920px Windows till are all in service and a single font size cannot be right
/// on all three.
///
/// The countdown is stated rather than implied. A bar draining silently would
/// leave the clerk guessing how long they had; a line that says the till is
/// about to sign off, with the seconds on it, does not. Touching anywhere stops
/// it — the point is to catch a terminal nobody is at, not to hurry somebody who
/// is standing there counting.
/// How a card payment's result screen was closed.
enum _CardEnding { close, retry, recordPaid }

class _ChangeWindow extends StatefulWidget {
  const _ChangeWindow({required this.changeMinor, required this.seconds});

  final int changeMinor;

  /// How long to wait. 0 means wait indefinitely, which is how this behaved
  /// before the timer was settable, and what a venue gets by setting the back
  /// office field to 0.
  final int seconds;

  @override
  State<_ChangeWindow> createState() => _ChangeWindowState();
}

class _ChangeWindowState extends State<_ChangeWindow> {
  Timer? _ticker;
  late int _left = widget.seconds;

  @override
  void initState() {
    super.initState();
    if (widget.seconds <= 0) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_left <= 1) {
        _ticker?.cancel();
        // True: ran out rather than dismissed. The caller signs the staff member
        // off on the strength of this.
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _left--);
    });
  }

  /// Stop the clock. Any touch counts — somebody is at the till, which is the
  /// whole question the countdown was asking.
  void _hold() {
    if (_ticker == null) return;
    _ticker?.cancel();
    setState(() => _ticker = null);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = scheme.onTertiaryContainer;
    final counting = _ticker != null;

    return Dialog(
      backgroundColor: scheme.tertiaryContainer,
      // Nearly the whole screen. This is the only thing the terminal is doing.
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _hold(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr('CHANGE'),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: ink.withValues(alpha: 0.75),
                  letterSpacing: 4,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),

              // The amount, as large as the terminal will draw it. Flexible so
              // it yields to the countdown and the button on a short screen
              // rather than overflowing them off the bottom.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: Text(
                    _money(widget.changeMinor),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 200,
                      fontWeight: FontWeight.w800,
                      height: 1.05,
                      color: ink,
                    ),
                  ),
                ),
              ),

              if (widget.seconds > 0) ...[
                const SizedBox(height: 20),
                // Drains left to right, so the time left is readable without
                // reading the number — but the number is there as well, because
                // "about a third of a bar" is not an answer to "how long have I
                // got".
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: counting ? _left / widget.seconds : 1,
                    minHeight: 7,
                    backgroundColor: ink.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation(
                      counting ? Pos.brand : ink.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  counting
                      ? tr('Signing off in {0} second{1}', [_left, _left == 1 ? '' : 's'])
                      : tr('Timer stopped — tap Given when the change is handed over.'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: ink.withValues(alpha: 0.8),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],

              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 76,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, false),
                  style: FilledButton.styleFrom(
                    backgroundColor: Pos.brand,
                    foregroundColor: Pos.onBrand,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    tr('Given'),
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bar across the top of the payment board.
///
/// A venue's own bar, drawn on the payment screen.
///
/// [ProgrammedBar] with `onSaleScreen: true`, and that is the right answer even
/// though this is not the sale screen: the flag means "is there a bill in front
/// of the clerk", and here there very much is. Void, Cancel, Pay and the total
/// all mean exactly what they mean on the sale screen.
///
/// What does *not* mean anything here is ringing something up. A product key, a
/// page key or a modifier key on a bill that is being settled would either
/// silently change a total the customer has already been quoted, or move the
/// clerk off the screen the money is on. Those three say so and do nothing —
/// stated rather than silent, because a key that appears to do nothing is a key
/// a clerk presses four more times.
class _PayBar extends ConsumerWidget {
  const _PayBar({
    required this.bar,
    required this.orderId,
    required this.order,
    required this.totalMinor,
    this.onVoid,
    this.onCancel,
  });

  final TillScreen bar;
  final String orderId;
  final Order? order;
  final int totalMinor;
  final VoidCallback? onVoid;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screens = ref.watch(screensProvider).value ?? ScreenSet.empty;
    final settings = ref.watch(tillSettingsProvider);
    final products = ref.watch(productsProvider).value ?? const <Product>[];

    void notHere(String what) => PosMessenger.info(
          context,
          tr('{0} cannot be done while the bill is being paid.', [what]),
        );

    return ProgrammedBar(
      bar: bar,
      screens: screens,
      products: {for (final p in products) p.pluId: p},
      showPrices: settings.buttonsShowPrices,
      live: BarLive(
        currentOrderId: orderId,
        currentOrder: order,
        totalMinor: totalMinor,
        screenName: tr('Payment'),
        // Switching bill from the payment screen would leave the clerk taking
        // money against a bill they are no longer looking at.
        onSwitchOrder: (_) => notHere(tr('Changing bill')),
      ),
      onProduct: (_) => notHere(tr('Ringing items up')),
      onPage: (_) => notHere(tr('Opening a page of products')),
      onModifier: (_) => notHere(tr('Changing an item')),
      onFunction: (key) {
        switch (key) {
          case 'void':
            (onVoid ?? () => notHere(tr('Voiding')))();
          case 'cancel':
            (onCancel ?? () => notHere(tr('Cancelling')))();
          case 'go_sale':
            Navigator.of(context).pop();
          // Moving a bill onto another table while its money is being taken
          // would leave the tender running against a check that is no longer
          // where the clerk thinks it is — and a merge would fold a second
          // party's items into a total the customer has already been quoted.
          case 'transfer':
            notHere(tr('Transferring a table'));
          default:
            // Everything else on a bar is either a widget that draws itself or
            // a key whose home is the sale screen. Deliberately not silent.
            notHere(tr('That'));
        }
      },
    );
  }
}

/// A plain [AppBar] would put this screen back inside the till's ordinary
/// chrome, which is exactly what the board is not: it is a surface the terminal
/// gives over entirely to taking money, and the bar is part of the surface
/// rather than a frame around it.
///
/// It carries the three facts a clerk needs to know they are on the right bill —
/// table, covers, who is serving — and the two keys that change it. Void and
/// Cancel are as far from Cash and Card as the screen allows, because they are
/// the two irreversible things here and both are one tap.
class _PayHeader extends StatelessWidget {
  const _PayHeader({
    this.tableNumber,
    this.tableLabel,
    this.covers,
    this.clerkName,
    this.onVoid,
    this.onCancel,
    this.bar,
  });

  final int? tableNumber;
  final String? tableLabel;
  final int? covers;
  final String? clerkName;

  /// The venue's own top bar, when it has laid one out for this screen.
  ///
  /// It takes the place of everything after the `Payment |` divider — the
  /// table and covers chips, the clerk's name, Void and Cancel. That is the
  /// same rule the sale screen follows: a bar the venue arranged says what goes
  /// on it, so the till does not draw its own furniture beside it. Void and
  /// Cancel are both keys a venue can place, so nothing is lost that was not
  /// given away deliberately.
  ///
  /// The back button and the word Payment are left alone, at the venue's
  /// request: they are how a clerk gets off this screen, and a bar cannot be
  /// allowed to take that away.
  final Widget? bar;

  /// Null once money has been taken: the bill may no longer be amended, and a
  /// live key that refuses is worse than a dead one that explains itself by
  /// being dead.
  final VoidCallback? onVoid;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final pay = PayPalette.of(context);
    final compact = MediaQuery.sizeOf(context).width < 1100;

    final facts = <String>[
      if (tableNumber != null) tableLabel ?? tr('Table {0}', [tableNumber]),
      if (covers != null && covers! > 0) '$covers covers',
      if (clerkName?.isNotEmpty ?? false) clerkName!,
    ];

    return Container(
      height: compact ? 68 : 88,
      padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 28),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: pay.panelLine)),
      ),
      child: Row(
        children: [
          _HeaderKey(
            fill: pay.chip,
            ink: pay.inkSoft,
            square: true,
            compact: compact,
            onTap: () => Navigator.of(context).pop(),
            child: const Icon(Icons.arrow_back, size: 22),
          ),
          SizedBox(width: compact ? 14 : 22),
          Text(
            tr('Payment'),
            style: TextStyle(
              fontSize: compact ? 19 : 23,
              fontWeight: FontWeight.w600,
              color: pay.ink,
            ),
          ),
          if (bar != null) ...[
            const SizedBox(width: 22),
            Container(width: 1, height: 30, color: pay.panelLine),
            const SizedBox(width: 16),
            Expanded(child: bar!),
          ] else ...[
          if (facts.isNotEmpty && !compact) ...[
            const SizedBox(width: 22),
            Container(width: 1, height: 30, color: pay.panelLine),
            const SizedBox(width: 22),
            // Flexible so a long staff name shortens the chips rather than
            // pushing Void and Cancel off the right-hand edge.
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final fact in facts)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: pay.chip,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            fact,
                            style: TextStyle(
                              fontSize: 15,
                              color: pay.inkSoft,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const Spacer(),
          _HeaderKey(
            fill: Colors.transparent,
            ink: pay.inkSoft,
            outline: pay.softLine,
            compact: compact,
            onTap: onVoid,
            child: Text(tr('Void')),
          ),
          SizedBox(width: compact ? 8 : 12),
          _HeaderKey(
            fill: pay.dangerFill,
            ink: pay.dangerInk,
            compact: compact,
            onTap: onCancel,
            child: Text(compact ? tr('Cancel') : tr('Cancel sale')),
          ),
          ],
        ],
      ),
    );
  }
}

/// One key in the header bar.
class _HeaderKey extends StatelessWidget {
  const _HeaderKey({
    required this.fill,
    required this.ink,
    required this.child,
    this.outline,
    this.square = false,
    this.compact = false,
    this.onTap,
  });

  final Color fill;
  final Color ink;
  final Color? outline;
  final Widget child;
  final bool square;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final pay = PayPalette.of(context);
    final size = compact ? 44.0 : 52.0;
    final off = onTap == null;

    return SizedBox(
      height: size,
      width: square ? size : null,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            alignment: Alignment.center,
            padding: square
                ? EdgeInsets.zero
                : EdgeInsets.symmetric(horizontal: compact ? 14 : 22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: outline == null
                  ? null
                  : Border.all(color: off ? pay.panelLine : outline!),
            ),
            child: DefaultTextStyle(
              style: TextStyle(
                fontSize: compact ? 15 : 16,
                fontWeight: FontWeight.w500,
                color: off ? pay.inkDim : ink,
              ),
              child: IconTheme(
                data: IconThemeData(color: off ? pay.inkDim : ink),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A date as a clerk would read it off a screen at a counter.
String _shortDay(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}
