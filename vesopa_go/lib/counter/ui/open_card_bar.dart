/// What the clerk sees of a card payment nobody knows the end of yet
/// (data/open_cards.dart): the bar on its bill, the question before another
/// card is asked for, and the one asked when Back is pressed while it runs.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vesopa_go/l10n/tr.dart';

import '../../data/models.dart' show money;
import '../../ui/adaptive.dart';
import '../../ui/go_frame.dart' show goNavigator;
import '../../ui/theme.dart';
import '../data/open_cards.dart';

/// On the bill, until it is known: how much, and the key that asks.
class OpenCardBar extends StatelessWidget {
  const OpenCardBar({super.key, required this.card, required this.onCheck});
  final OpenCard card;
  final VoidCallback? onCheck;

  @override
  Widget build(BuildContext context) => Material(
        key: ValueKey('open-card-${card.ask}'),
        color: Tp.amber.withValues(alpha: 0.18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(children: [
            const Icon(Icons.help_rounded, color: Tp.amber),
            const SizedBox(width: 12),
            // The key goes under the words on a narrow phone.
            Expanded(
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  Text(tr('We do not know yet if {0} was taken by card.', [money(card.totalMinor)])),
                  TextButton(onPressed: onCheck, child: Text(tr('Check payment status'))),
                ],
              ),
            ),
          ]),
        ),
      );
}

enum AnotherCard { no, check, take }

/// Before another card payment on a bill with [card] still open.
Future<AnotherCard> askAnotherCard(BuildContext context, OpenCard card) async =>
    await showDialog<AnotherCard>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Take another card payment?')),
        content: Text(tr('We do not know yet if {0} was taken by card on this bill. If it was, another card payment charges the customer twice.', [money(card.totalMinor)])),
        actions: [
          TextButton(
            key: const ValueKey('another-card'),
            style: TextButton.styleFrom(foregroundColor: Tp.danger),
            onPressed: () => Navigator.pop(c, AnotherCard.take),
            child: Text(tr('Take another payment')),
          ),
          TextButton(onPressed: () => Navigator.pop(c, AnotherCard.no), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, AnotherCard.check), child: Text(tr('Check payment status'))),
        ],
      ),
    ) ??
    AnotherCard.no;

/// Back while a card payment runs: whether to have it cancelled. [shown] gets
/// what closes the question, for when the payment ends first.
Future<bool> askStopCard(BuildContext context, {required void Function(VoidCallback close) shown}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) {
        shown(() {
          if (c.mounted && (ModalRoute.of(c)?.isCurrent ?? false)) Navigator.pop(c, false);
        });
        return AlertDialog(
          title: Text(tr('Cancel this card payment?')),
          content: Text(tr('The customer may be paying now. This page closes when it is certain that nothing was taken.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep waiting'))),
            FilledButton(key: const ValueKey('stop-card'), onPressed: () => Navigator.pop(c, true), child: Text(tr('Cancel payment'))),
          ],
        );
      },
    ) ??
    false;

/// The card machine asks the clerk to check the customer's signature
/// (Dojo TS-05/TS-08). An alert with the destructive choice on the left,
/// as Apple's guidelines lay a two-button alert out. [page] is null when the
/// one that asked for the card is gone: it is asked wherever the clerk is.
Future<bool> askSignature(BuildContext? page) async {
  final context = page ?? goNavigator.currentContext;
  if (context == null) return true;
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

/// Money taken for a bill that was closed some other way: it stays up until
/// it has been read.
void sayBillGone(BuildContext context, String words) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(words),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('OK')))],
      ),
    );

/// How [end] is told when the page that asked for the card is gone.
void tellCardEnd(CardEnd end) {
  final context = goNavigator.currentContext;
  final words = cardEndWords(end);
  if (context == null || words == null) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(duration: const Duration(seconds: 12), content: Text(words)));
}

/// Null for one that took nothing: there is nothing to say of it.
String? cardEndWords(CardEnd end) {
  final amount = money(end.card.totalMinor);
  if (end.uncertain) return tr('We do not know yet if {0} was taken by card. Open the bill to check the payment.', [amount]);
  if (!end.paid) return null;
  return end.onBill
      ? tr('{0} was paid by card and is on the bill.', [amount])
      : tr('{0} was taken, but this bill is already closed. Refund it, or ring it up as a new sale.', [amount]);
}
