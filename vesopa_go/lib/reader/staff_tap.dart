/// Staff cards on the Vesopa Reader (owner, 2026-12-08: "Vesopa Reader
/// modes", phase 3): sign in, clock in or out, and "Manager approval: tap
/// card". The reader says what was tapped; the server says whose card it is
/// (a card linked in the back office, or the staff card the tills already
/// use) and, for an approval, whether they may give it, and logs it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'vesopa_reader.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The server's name for what is being approved.
String approvalAction(TillPermission p) => switch (p) {
      TillPermission.refund => 'refund',
      TillPermission.voidLine => 'void',
      TillPermission.noSale => 'no_sale',
      TillPermission.setPrice => 'price',
      TillPermission.discount => 'discount',
      _ => 'other',
    };

/// Is there a reader to tap on (and not the demo)?
bool canTapStaff(WidgetRef ref) => VesopaReaders.current != null && !ref.read(tapProvider).demo;

/// Shows "[title]: tap card" while an identify job (purpose staff) runs. The
/// result, or null when cancelled.
Future<ReaderResult?> _tapDialog(BuildContext context, WidgetRef ref, String title) async {
  final reader = VesopaReaders.current;
  if (reader == null) return null;
  final cancel = Completer<void>();
  final api = ref.read(apiProvider);
  final future = VesopaReaders.identify(api, reader, purpose: 'staff', prompt: title, cancel: cancel.future);
  // The dialog closes itself when the tap (or the cancel) is done; only while it is still open.
  BuildContext? open;
  unawaited(future.then((_) {
    final c = open;
    open = null;
    if (c != null && c.mounted) Navigator.of(c).pop();
  }));
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) {
      open = c;
      return AlertDialog(
        icon: const Icon(Icons.nfc_rounded, size: 40),
        title: Text(title),
        content: Text(tr('Tap the staff card on the Vesopa Reader.')),
        actions: [TextButton(onPressed: () { if (!cancel.isCompleted) cancel.complete(); }, child: Text(tr('Cancel')))],
      );
    },
  );
  open = null;
  if (!cancel.isCompleted) cancel.complete();
  final res = await future;
  return res.status == 'cancelled' ? null : res;
}

Clerk? _clerk(WidgetRef ref, String? id) {
  if (id == null) return null;
  for (final c in ref.read(tapProvider).staff) {
    if ('${c.id}' == id) return c;
  }
  return null;
}

void _say(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

String _why(ReaderResult r) {
  if (r.status != 'read') return r.message ?? tr('No card was read.');
  if (r.isPhoneTap) return tr('That was a phone. Use a staff card or your PIN.');
  if (r.outcome == 'refused') return tr('This card is {0}.', [r.reason ?? 'blocked']);
  return tr('That is not a staff card here. Link it under Staff › Cards in the back office.');
}

/// The member of staff whose card was tapped, to sign on.
Future<Clerk?> staffByTap(BuildContext context, WidgetRef ref) async {
  final r = await _tapDialog(context, ref, tr('Tap your staff card'));
  if (r == null || !context.mounted) return null;
  final clerk = r.outcome == 'ok' && r.holderKind == 'staff' ? _clerk(ref, r.holderId) : null;
  if (clerk == null) _say(context, _why(r));
  return clerk;
}

/// Clock in or out by card.
Future<void> clockByTap(BuildContext context, WidgetRef ref) async {
  final reader = VesopaReaders.current;
  final r = await _tapDialog(context, ref, tr('Clock in or out'));
  if (r == null || reader == null || !context.mounted) return;
  if (r.outcome != 'ok' || r.holderKind != 'staff' || r.jobId == null) return _say(context, _why(r));
  try {
    final out = await ref.read(apiProvider).readerClock(reader.id, r.jobId!);
    final name = ((out['staff'] as Map?)?['name'] ?? _clerk(ref, r.holderId)?.name ?? tr('Staff')).toString();
    if (context.mounted) _say(context, out['state'] == 'in' ? tr('{0} clocked in', [name]) : tr('{0} clocked out', [name]));
  } on TapApiError catch (e) {
    if (context.mounted) _say(context, e.message);
  }
}

/// "Manager approval: tap card". The approver, once the server has checked
/// they may approve [permission] and logged it; null otherwise (and said why).
Future<Clerk?> approveByTap(BuildContext context, WidgetRef ref, TillPermission permission, {String? detail}) async {
  final reader = VesopaReaders.current;
  final r = await _tapDialog(context, ref, tr('Manager approval: tap card'));
  if (r == null || reader == null || !context.mounted) return null;
  if (r.outcome != 'ok' || r.holderKind != 'staff' || r.jobId == null) {
    _say(context, _why(r));
    return null;
  }
  try {
    await ref.read(apiProvider).readerApprove(reader.id, r.jobId!,
        action: approvalAction(permission), askedBy: ref.read(tapProvider).clerk?.name, detail: detail);
  } on TapApiError catch (e) {
    if (context.mounted) _say(context, e.message);
    return null;
  }
  return _clerk(ref, r.holderId) ?? Clerk(id: int.tryParse(r.holderId ?? '') ?? 0, name: 'Manager', pin: '');
}

/// Logs an approval made by PIN, so the back office's list has them all. Never in the way.
void logPinApproval(WidgetRef ref, TillPermission permission, Clerk approver, {String? detail}) {
  if (ref.read(tapProvider).demo) return;
  unawaited(ref.read(apiProvider)
      .auditApproval(action: approvalAction(permission), askedBy: ref.read(tapProvider).clerk?.name, approvedBy: approver.name, approvedById: approver.id, detail: detail)
      .then((_) {}, onError: (Object _) {}));
}
