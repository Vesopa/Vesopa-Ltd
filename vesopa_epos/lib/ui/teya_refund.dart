import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../data/terminal_identity.dart' show terminalNameProvider;
import '../data/till_permissions.dart';
import '../main.dart';
import '../payments/barclaycard_provider.dart';
import '../payments/card_log.dart';
import '../payments/go_terminal_provider.dart';
import '../payments/payment_provider.dart';
import '../payments/teya_provider.dart';
import '../payments/teya_receipt.dart';
import '../payments/teya_sdk.dart';
import '../printing/print_service.dart';
import '../printing/receipt_builder.dart';
import 'dojo_refund.dart' show cardLogRefunded;
import 'permission_gate.dart';
import 'printers_page.dart' show printerSettingsProvider;
import 'theme.dart';
import 'package:vesopa_epos/l10n/tr.dart';

String _money(int minor) =>
    NumberFormat.currency(locale: 'en_GB', symbol: '£').format(minor / 100);

/// Refund all or part of a Teya card payment, straight back to the card that
/// paid (no card needed), through the Vesopa server. Returns what went back.
///
/// The till's card log is the ledger of what has gone back already, as for
/// Dojo, and the server checks again against its own record of the payment,
/// so the same payment cannot be refunded twice over.
Future<int> refundTeyaPayment(
  BuildContext context,
  WidgetRef ref, {
  required String reference,
  int? capMinor,
  int? paidMinor,
  int alreadyRefundedMinor = 0,
  String? orderId,
  String? reason,
  List<String> itemNames = const [],
}) async {
  // A Barclaycard payment always goes back through Barclaycard, even after
  // the venue has switched its tills to something else.
  final token = ref.read(sessionProvider).terminalToken;
  // A Vesopa Go card terminal's Stripe payment goes back through the venue's
  // Stripe from here, whichever terminal this till uses now (2026-12-15).
  final TeyaCard? teya = isBarclaycardReference(reference)
      ? (token == null || token.isEmpty
            ? null
            : BarclaycardProvider(apiBase: ref.read(apiBaseProvider), token: token))
      : isGoTerminalReference(reference)
      ? (token == null || token.isEmpty
            ? null
            : GoTerminalProvider(apiBase: ref.read(apiBaseProvider), token: token, deviceId: '', deviceName: tr('Vesopa Go card terminal')))
      : ref.read(teyaProvider);
  if (teya == null) {
    _say(context, isBarclaycardReference(reference)
        ? tr('This till is not signed in, so a Barclaycard payment cannot be refunded here.')
        : tr('This till is not set up for Teya, so a Teya payment cannot be refunded here.'));
    return 0;
  }
  final brand = teya.brand;
  if (!await allowed(context, ref, TillPermission.refund)) return 0;
  if (!context.mounted) return 0;

  final local = await cardLogRefunded(reference);
  final gone = local > alreadyRefundedMinor ? local : alreadyRefundedMinor;
  final paid = paidMinor ?? capMinor ?? 0;
  var refundable = paid - gone;
  if (capMinor != null && capMinor < refundable) refundable = capMinor;
  if (!context.mounted) return 0;
  if (refundable <= 0) {
    _say(context, gone > 0
        ? tr('This card payment has already been refunded in full ({0} went back).', [_money(gone)])
        : tr('Nothing left to refund on this payment.'));
    return 0;
  }
  if (!context.mounted) return 0;

  final amount = await showDialog<int>(
    context: context,
    builder: (_) => _TeyaRefundDialog(refundableMinor: refundable, alreadyRefundedMinor: gone, brand: brand),
  );
  if (amount == null || amount <= 0 || !context.mounted) return 0;

  final staff = ref.read(servedByProvider);
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => AlertDialog(
      content: Row(children: [
        const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(width: 16),
        Expanded(child: Text(tr('Sending the refund to {0}…', [brand]))),
      ]),
    ),
  );
  final r = await teya.refund(reference, amount);
  navigator.pop();

  final outcome = PaymentResult(
    approved: r.ok,
    amountMinor: amount,
    reference: reference,
    outcome: r.ok ? CardOutcome.approved : CardOutcome.failed,
    acquirerStatus: r.ok ? tr('Refunded') : tr('Refund failed'),
    message: r.ok
        ? tr('Refunded {0} to the card.{1}', [_money(amount), r.refundId == null ? '' : tr(' Refund {0}.', [r.refundId])])
        : r.message,
  );
  await CardLog.instance.add(CardLogEntry.fromResult(
    outcome,
    kind: 'refund',
    intentId: reference,
    orderId: orderId,
    terminalId: teya.terminalId,
    staff: staff,
  ));
  if (r.ok) await CardLog.instance.noteRefund(reference, amount);
  if (!context.mounted) return r.ok ? amount : 0;
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      icon: Icon(r.ok ? Icons.check_circle : Icons.error_outline, color: r.ok ? Pos.green : Pos.red, size: 40),
      title: Text(r.ok ? tr('Refund approved') : tr('Refund not taken')),
      content: Text(outcome.message ?? ''),
      actions: [
        // Teya's refund test: a receipt printed from the till with the
        // refund's outcome, approved or not (2026-12-14).
        TextButton.icon(
          icon: const Icon(Icons.print_outlined),
          label: Text(tr('Print refund receipt')),
          onPressed: () => printRefundReceipt(
            dialog,
            ref,
            approved: r.ok,
            amountMinor: amount,
            brand: brand,
            refundId: r.refundId,
            failure: r.ok ? null : r.message,
            reason: reason,
            itemNames: itemNames,
            orderId: orderId,
          ),
        ),
        FilledButton(onPressed: () => Navigator.pop(dialog), child: Text(tr('Done'))),
      ],
    ),
  );
  return r.ok ? amount : 0;
}

/// A refund receipt, on the till's receipt printer when it has one, else on
/// the paired Teya card machine (printCustomTemplate). Says whether the refund
/// went through.
Future<void> printRefundReceipt(
  BuildContext context,
  WidgetRef ref, {
  required bool approved,
  required int amountMinor,
  required String brand,
  String? refundId,
  String? failure,
  String? reason,
  List<String> itemNames = const [],
  String? orderId,
}) async {
  final outcome = approved ? tr('REFUND APPROVED') : tr('REFUND NOT TAKEN{0}', [failure == null || failure.isEmpty ? '' : ': $failure']);
  final staff = ref.read(servedByProvider);
  final till = ref.read(terminalNameProvider);
  final b = ref.read(brandingProvider);
  final shop = b.venueName.isNotEmpty ? b.venueName : ref.read(sessionProvider).venueName;
  final receiptRef = orderId == null || orderId.length < 8 ? orderId : orderId.substring(0, 8);
  try {
    final printers = await ref.read(printerSettingsProvider.future);
    if (printers.receiptPrinter != null) {
      final service = PrintService(
        await ReceiptBuilder.create(paperWidthMm: printers.receiptWidthMm),
        PrinterSetup(
          printers: printers,
          shopName: shop,
          footer: b.footerMessage,
          logo: b.showLogo ? b.logoBytes : null,
        ),
      );
      await service.printRefundSlip(
        lines: [for (final n in itemNames) (name: n, quantity: 1, minor: null)],
        totalMinor: amountMinor,
        method: 'Card ($brand)',
        outcome: outcome,
        reference: refundId,
        receiptRef: receiptRef,
        reason: reason,
        staff: staff,
        tillName: till,
      );
      if (context.mounted) _say(context, tr('Refund receipt printed.'));
      return;
    }
    final sdk = TeyaSdk.instance;
    if (!sdk.running || sdk.terminal == null) {
      if (context.mounted) _say(context, tr('No receipt printer is set up, and the Teya card machine is not ready to print.'));
      return;
    }
    final rows = teyaReceiptRows(
      venue: TeyaReceiptVenue(
        name: shop,
        addressLines: [b.addressLine1, b.addressLine2, [b.city, b.postcode].where((x) => x.trim().isNotEmpty).join(' ')],
        phone: b.phone,
        vatNumber: b.vatNumber,
        companyNumber: b.companyNumber,
        footer: [if (reason != null && reason.isNotEmpty) 'Reason: $reason', if (itemNames.isNotEmpty) 'Items: ${itemNames.join(', ')}', if (receiptRef != null) 'For receipt $receiptRef'].join('  ·  '),
        logoPath: b.showLogo ? await teyaLogoFile(b.logoBytes) : null,
      ),
      heading: tr('REFUND'),
      at: DateTime.now(),
      totalMinor: -amountMinor,
      reference: refundId,
      outcome: outcome,
      clerk: staff,
      tillName: till,
    );
    final p = await sdk.printCustomTemplate(rows);
    if (context.mounted) {
      _say(context, p['status'] == 'PRINTED'
          ? tr('Refund receipt printed on the card machine.')
          : tr('The card machine could not print the refund receipt ({0}).', [p['printFailure'] ?? p['errorMessage'] ?? tr('unknown')]));
    }
  } catch (e) {
    if (context.mounted) _say(context, tr('Could not print the refund receipt: {0}', [e]));
  }
}

void _say(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
}

class _TeyaRefundDialog extends StatefulWidget {
  const _TeyaRefundDialog({required this.refundableMinor, this.alreadyRefundedMinor = 0, this.brand = 'Teya'});

  final String brand;
  final int refundableMinor;
  final int alreadyRefundedMinor;

  @override
  State<_TeyaRefundDialog> createState() => _TeyaRefundDialogState();
}

class _TeyaRefundDialogState extends State<_TeyaRefundDialog> {
  bool _full = true;
  late final _amount = TextEditingController(text: (widget.refundableMinor / 100).toStringAsFixed(2));

  int get _minor => _full ? widget.refundableMinor : ((double.tryParse(_amount.text.trim()) ?? 0) * 100).round();
  bool get _valid => _minor > 0 && _minor <= widget.refundableMinor;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Refund with {0}', [widget.brand])),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Back to the card that paid. No card needed.\nUp to {0}{1}.', [_money(widget.refundableMinor), widget.alreadyRefundedMinor > 0 ? tr(' ({0} already refunded)', [_money(widget.alreadyRefundedMinor)]) : ''])),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, label: Text(tr('Full'))),
                ButtonSegment(value: false, label: Text(tr('Part'))),
              ],
              selected: {_full},
              onSelectionChanged: (s) => setState(() => _full = s.first),
            ),
            if (!_full) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(prefixText: '£ ', labelText: tr('Amount to refund')),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        FilledButton(
          onPressed: _valid ? () => Navigator.pop(context, _minor) : null,
          style: FilledButton.styleFrom(backgroundColor: Pos.red),
          child: Text(tr('Refund {0}', [_valid ? _money(_minor) : ''])),
        ),
      ],
    );
  }
}
