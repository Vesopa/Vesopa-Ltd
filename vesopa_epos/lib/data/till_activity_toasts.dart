/// Windows notifications for what the venue's OTHER tills are doing.
///
/// The owner, 2026-12-11: "Vesopa EPOS needs writing to send native
/// notifications to Windows machine". The back office already tells the
/// venue's people about every sale, refund and void (vesopa_server/src/
/// bo_push.js) on their phones; this is the same news on the till's own PC,
/// for the manager whose office machine is a till, or the bar till that wants
/// to know the restaurant till has just refunded £40.
///
/// WHAT IT LISTENS TO
///
/// Nothing new. The till already holds a socket to the back office (`/ws`, see
/// SyncService) and the server already tells every till in the venue when a
/// sale is saved and when a refund is recorded. Those pushes carry:
///
///   {type: 'order.created', id, terminal, total_minor, table_number, methods}
///   {type: 'till.refund',   id, terminal, amount_minor}
///   {type: 'till.void',     id, terminal, amount_minor, reason}   (not sent
///                                                       yet; ready for it)
///
/// Every field but `type` may be missing. The server sends the money (sale
/// `total_minor`, `table_number`, `methods`; refund `id`, `amount_minor`) only
/// to a socket that subscribed with this till's terminal token (SyncService
/// `_subscribe`, 2026-12-11); a till without one, an older server, and the
/// kiosk's own `order.created` give only `id` and `terminal`. Then the toast
/// says "New sale" / "Refund" with where, and no figure: "£0.00 in" would be
/// wrong, and saying nothing would hide that it happened. A sale whose total
/// IS given and is zero is not news and is not shown, as on the server.
///
/// New orders from tables, Vesopa Go and kiosks are announced where they
/// always were, beside the card that slides in (ui/dinein_toasts.dart). This
/// file does money in and money out.
///
/// NEVER THIS TILL'S OWN
///
/// A clerk who has just rung a refund does not need Windows to tell them so.
/// A push is this till's own when its id is one this till sent (SyncService
/// remembers them) or its `terminal` is this till's name. Either is enough.
///
/// NOT A BUZZ PER SALE
///
/// A busy Friday is a sale every few seconds across four tills. So, as the
/// server does for small voids (bo_push.js voidTaken):
///
///  * sales: the first is shown at once, then at most one more a minute,
///    adding up what came in meanwhile ("6 sales £48.20 in"), and replacing
///    the last one in the notification centre rather than stacking up;
///  * refunds: each is shown, but a burst within 20 seconds becomes one
///    ("3 refunds £21.00");
///  * voids under £1: grouped per till for ten minutes ("3 voids £2.40"),
///    exactly as the back office groups them. A void of £1 or more is shown
///    on its own.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../main.dart' show notificationsProvider, syncServiceProvider;
import 'notifications.dart';
import 'terminal_identity.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// One toast, as decided here and shown by [AppNotifications].
@immutable
class ActivityToast {
  const ActivityToast(
    this.kind,
    this.title,
    this.body, {
    this.slot,
    this.silent = false,
  });

  final NotifyKind kind;
  final String title;
  final String body;

  /// Non-null: replace the last toast in this slot rather than add one.
  final int? slot;

  /// A sale never makes a noise: good news every few seconds is a nuisance.
  final bool silent;

  @override
  String toString() => tr('ActivityToast({0}, {1} | {2})', [kind, title, body]);
}

/// "£4.05", as the back office writes it.
String pounds(int minor) =>
    NumberFormat.currency(locale: 'en_GB', symbol: '£').format(minor / 100);

/// "2" -> "Till 2"; a name stays a name. The server's tillName().
String tillLabel(Object? terminal) {
  final s = '${terminal ?? ''}'.trim();
  if (s.isEmpty) return '';
  return RegExp(r'^\d+$').hasMatch(s) ? tr('Till {0}', [s]) : s;
}

String _join(Iterable<String> bits) =>
    bits.where((b) => b.trim().isNotEmpty).join(' · ');

/// How the server names a payment method, as a person would. The same table
/// as bo_push.js METHOD, so the phone and the till say the same thing.
const _methodNames = {
  'cash': 'Cash',
  'card': 'Card',
  'voucher': 'Voucher',
  'gift_card': 'Gift card',
  'account': 'Account',
  'qr': 'QR',
};

/// An amount in pence, or null when the push did not say.
int? _minor(Object? v) {
  if (v is num) return v.abs().round();
  return num.tryParse('${v ?? ''}')?.abs().round();
}

/// A running total over a window: the first event is shown at once, the rest
/// are added up and shown together when the window closes.
class _Batch {
  _Batch(this.window, this.flush);

  final Duration window;
  final void Function(_Batch) flush;

  Timer? _timer;
  int count = 0;
  int sumMinor = 0;

  /// How many in the total came with no amount, so the total is not stated
  /// as if it were the whole of it.
  int unknown = 0;
  final tills = <String>{};
  ActivityToast? last;

  /// True: show this one now. False: it has been added to the total.
  bool take(int? minor, String till, ActivityToast single) {
    if (_timer == null) {
      _open();
      return true;
    }
    count++;
    if (minor == null) {
      unknown++;
    } else {
      sumMinor += minor;
    }
    if (till.isNotEmpty) tills.add(till);
    last = single;
    return false;
  }

  void _open() {
    _timer = Timer(window, () {
      _timer = null;
      if (count == 0) return;
      flush(this);
      count = 0;
      sumMinor = 0;
      unknown = 0;
      tills.clear();
      last = null;
      // Keep the window open after a summary, so a steady stream is still
      // one toast a window and not one every other sale.
      _open();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Turns server pushes into toasts. Pure apart from its timers, so it can be
/// driven with fake_async in a test; [show] is where they go.
class TillActivityToasts {
  TillActivityToasts({
    required this.ownName,
    required this.isOwnId,
    required this.show,
    this.salesWindow = const Duration(minutes: 1),
    this.refundWindow = const Duration(seconds: 20),
    this.smallVoidWindow = const Duration(minutes: 10),
  }) {
    _sales = _Batch(salesWindow, (b) {
      show(
        b.count == 1 && b.last != null
            ? b.last!
            : ActivityToast(
                NotifyKind.sale,
                b.unknown > 0
                    ? tr('{0} new sales', [b.count])
                    : tr('{0} sales {1} in', [b.count, pounds(b.sumMinor)]),
                _tillsLine(b.tills),
                slot: _salesSlot,
                silent: true,
              ),
      );
    });
    _refunds = _Batch(refundWindow, (b) {
      show(
        b.count == 1 && b.last != null
            ? b.last!
            : ActivityToast(
                NotifyKind.refund,
                b.unknown > 0
                    ? tr('{0} refunds', [b.count])
                    : tr('{0} refunds {1}', [b.count, pounds(b.sumMinor)]),
                _tillsLine(b.tills),
                slot: _refundsSlot,
              ),
      );
    });
  }

  /// This till's name now (it can be renamed while the till runs).
  final String Function() ownName;

  /// Whether an id is a sale or refund this till sent.
  final bool Function(String? id) isOwnId;

  final void Function(ActivityToast toast) show;

  final Duration salesWindow;
  final Duration refundWindow;
  final Duration smallVoidWindow;

  /// Fixed toast ids for the running totals, well clear of the counter in
  /// AppNotifications (which starts at 1000).
  static const _salesSlot = 11;
  static const _refundsSlot = 12;
  static const _voidsSlotBase = 100;

  /// Under this a void is part of service, not news (bo_push.js SMALL_VOID).
  static const smallVoidMinor = 100;

  late final _Batch _sales;
  late final _Batch _refunds;

  /// Small voids, per till, until their ten minutes are up.
  final _voids = <String, ({int count, int sum, String reason, Timer timer})>{};

  String _tillsLine(Set<String> tills) {
    if (tills.isEmpty) return tr('Other tills');
    if (tills.length > 3) return '${tills.length} tills';
    return tills.join(', ');
  }

  bool _isOwn(Map<String, dynamic> msg) {
    final id = msg['id'];
    if (id != null && isOwnId('$id')) return true;
    final from = '${msg['terminal'] ?? ''}'.trim().toLowerCase();
    final me = ownName().trim().toLowerCase();
    return from.isNotEmpty && from == me;
  }

  void onMessage(Map<String, dynamic> msg) {
    try {
      switch (msg['type']) {
        case 'order.created':
          _sale(msg);
        case 'till.refund':
          _refund(msg);
        case 'till.void':
          _void(msg);
      }
    } catch (e) {
      // A push shaped differently from what this expects is a toast not shown,
      // never a till that stops.
      debugPrint(tr('Activity toast skipped: {0}', [e]));
    }
  }

  void _sale(Map<String, dynamic> msg) {
    if (_isOwn(msg)) return;
    final total = _minor(msg['total_minor']);
    if (total != null && total <= 0) return;
    final till = tillLabel(msg['terminal']);
    final methods = <String>{
      for (final m in (msg['methods'] as List<dynamic>? ?? const []))
        if ('$m'.isNotEmpty) tr(_methodNames['$m'] ?? '$m'),
    };
    final table = '${msg['table_number'] ?? ''}'.trim();
    final single = ActivityToast(
      NotifyKind.sale,
      total == null ? tr('New sale') : tr('{0} in', [pounds(total)]),
      _join([methods.join(' + '), till, if (table.isNotEmpty) 'T$table']),
      slot: _salesSlot,
      silent: true,
    );
    if (_sales.take(total, till, single)) show(single);
  }

  void _refund(Map<String, dynamic> msg) {
    if (_isOwn(msg)) return;
    final amount = _minor(msg['amount_minor']);
    final till = tillLabel(msg['terminal']);
    final single = ActivityToast(
      NotifyKind.refund,
      // No amount (no terminal token, or an older server): still worth
      // saying, without one.
      amount != null && amount > 0 ? tr('Refund {0}', [pounds(amount)]) : tr('Refund'),
      _join([till, '${msg['reason'] ?? ''}']),
    );
    if (_refunds.take(amount, till, single)) show(single);
  }

  void _void(Map<String, dynamic> msg) {
    if (_isOwn(msg)) return;
    final amount = _minor(msg['amount_minor']) ?? 0;
    final till = tillLabel(msg['terminal']);
    final reason = '${msg['reason'] ?? ''}'.trim();
    if (amount >= smallVoidMinor) {
      show(ActivityToast(NotifyKind.refund, tr('Void {0}', [pounds(amount)]), _join([till, reason])));
      return;
    }
    final key = till;
    final open = _voids[key];
    if (open != null) {
      _voids[key] = (count: open.count + 1, sum: open.sum + amount, reason: reason, timer: open.timer);
      return;
    }
    final slot = _voidsSlotBase + (key.hashCode & 0x3ff);
    _voids[key] = (
      count: 1,
      sum: amount,
      reason: reason,
      timer: Timer(smallVoidWindow, () {
        final b = _voids.remove(key);
        if (b == null) return;
        show(ActivityToast(
          NotifyKind.refund,
          b.count == 1 ? tr('Void {0}', [pounds(b.sum)]) : tr('{0} voids {1}', [b.count, pounds(b.sum)]),
          _join([till, b.count == 1 ? b.reason : 'small voids']),
          slot: slot,
        ));
      }),
    );
  }

  void dispose() {
    _sales.cancel();
    _refunds.cancel();
    for (final v in _voids.values) {
      v.timer.cancel();
    }
    _voids.clear();
  }
}

/// Listens to the till's socket and raises the toasts. Watched once, by the
/// shell (ui/dinein_toasts.dart), for as long as the till is signed in.
///
/// Inert anywhere but Windows: no listener is even attached.
final tillActivityToastsProvider = Provider<void>((ref) {
  if (kIsWeb || !Platform.isWindows) return;

  final sync = ref.watch(syncServiceProvider);

  // Tell Windows who we are now, not at the first toast, so a click on a
  // toast left in the notification centre from earlier finds this window.
  unawaited(ref.read(notificationsProvider).init());

  final toasts = TillActivityToasts(
    ownName: () => ref.read(terminalNameProvider),
    isOwnId: sync.sentByThisTill,
    show: (t) {
      final n = ref.read(notificationsProvider);
      final silent = t.silent || !n.policy.tillSound;
      unawaited(
        t.slot == null
            ? n.show(t.kind, title: t.title, body: t.body, silent: silent)
            : n.showReplacing(t.kind, t.slot!, title: t.title, body: t.body, silent: silent),
      );
    },
  );
  final sub = sync.messages.listen(toasts.onMessage);
  ref.onDispose(() {
    unawaited(sub.cancel());
    toasts.dispose();
  });
});
