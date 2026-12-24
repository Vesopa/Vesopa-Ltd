/// "You are not allowed to do that — shall I fetch someone who is?"
///
/// Every restricted key on the till goes through [allowed]. It answers from the
/// signed-on clerk's own permission group, cached locally so it works with the
/// broadband down — see `data/till_permissions.dart`.
///
/// WHY A REFUSAL OFFERS AN OVERRIDE INSTEAD OF JUST SAYING NO
///
/// The thing that actually happens at a counter is this: a customer wants a
/// refund, the person serving them cannot do refunds, and a manager is ten feet
/// away. A till that only says "not allowed" makes the clerk sign off, fetch
/// the manager, have *them* sign on, do the refund, sign off again, and hand
/// the till back — six steps, a queue, and every one of those sales now
/// attributed to the manager.
///
/// So a refusal offers the override in place. The manager types their PIN, the
/// one action goes through, and the clerk stays signed on and keeps their name
/// on the bill. That is what a permission system is for; refusing outright is
/// what makes venues turn one off.
///
/// WHO MAY APPROVE
///
/// Somebody who holds the key themselves, or somebody marked Is Manager. Not
/// "any other member of staff" — that is a permission system a clerk can walk
/// around by asking the person next to them.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/staff_session.dart';
import '../data/till_permissions.dart';
import 'manager_approval.dart';
import 'widgets/pos_message.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// What the signed-on member of staff may do.
///
/// Unrestricted where nobody is signed on, which sounds wrong and is not: a
/// till with no session is one where sign-on is switched off entirely, and
/// every one of those has been operating with every key since before groups
/// existed. Refusing there would break a working venue to enforce a rule it has
/// not opted into.
TillPermissions permissionsOf(WidgetRef ref) {
  final staff = ref.read(staffSessionProvider).staff;
  if (staff == null) return TillPermissions.unrestricted;
  return TillPermissions.parse(staff.permissions);
}

/// May this happen? Asks a manager if not.
///
/// Returns true when the action should go ahead — either because the clerk
/// holds the key, or because somebody who does has just approved it.
Future<bool> allowed(
  BuildContext context,
  WidgetRef ref,
  TillPermission permission,
) async {
  final staff = ref.read(staffSessionProvider).staff;
  if (staff == null) return true;

  // A refund hands real money back -- out of the drawer or onto a card -- and
  // nothing a trainee does may do that, whoever approves it.
  if (staff.training && permission == TillPermission.refund) {
    if (context.mounted) {
      PosMessenger.error(
        context,
        tr('Not in training mode. A refund gives real money back, so practice cannot do one.'),
      );
    }
    return false;
  }

  if (TillPermissions.parse(staff.permissions).can(permission)) return true;

  final approved = await _askAManager(context, ref, permission, staff.name);
  return approved;
}

/// Put the override up and check whoever answers it.
Future<bool> _askAManager(
  BuildContext context,
  WidgetRef ref,
  TillPermission permission,
  String clerkName,
) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      icon: const Icon(Icons.lock_outline),
      title: Text(tr('Needs approval')),
      content: Text(
        '${tr('{0} is not set up to {1}.', [clerkName, tr(permission.verb)])}\n\n'
        '${tr('A manager can approve this one without anybody signing off.')}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(tr('Ask a manager')),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return false;

  // PIN or card, whichever the manager reaches for. A manager approving at
  // somebody else's till has a queue watching them type, and a PIN read over a
  // shoulder is a PIN that member of staff now has.
  final approval = await askAManagerToApprove(
    context,
    ref,
    title: tr('Manager\'s approval'),
  );
  if (!context.mounted) return false;

  if (approval == null) {
    // Null covers both "cancelled" and "that was nobody", and only one of them
    // is worth saying out loud. A cancelled prompt is a decision, not a fault.
    return false;
  }

  final manager = approval.staff;

  // Either the key itself, or the standing to grant it. Checked against the
  // approver's own group and not against the clerk's.
  final theirs = TillPermissions.parse(manager.permissions);
  if (!theirs.can(permission) && !theirs.can(TillPermission.isManager)) {
    PosMessenger.error(
      context,
      tr('{0} is not set up to {1} either.', [manager.name, tr(permission.verb)]),
    );
    return false;
  }

  // Named, because an override is a thing a venue will want to ask about later
  // and "somebody approved it" is not an answer.
  // Named, and says how — a venue asking later wants to know whether somebody
  // typed a PIN or presented a card.
  PosMessenger.success(
    context,
    approval.by == ApprovedBy.card
        ? tr('Approved by {0}, by card.', [manager.name])
        : tr('Approved by {0}.', [manager.name]),
  );
  return true;
}
