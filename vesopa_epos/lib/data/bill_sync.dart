/// One venue, one set of open bills, however many terminals.
///
/// Table 6 saved at the bar is recalled at the station by the door. That is the
/// whole feature, and this file is the part of it that runs on a till.
///
/// ---------------------------------------------------------------------------
/// How it works, and why it is a mirror rather than a second list
/// ---------------------------------------------------------------------------
/// Every other terminal's open bills are written into *this* terminal's own
/// `orders` table, marked with `heldBy` — the name of the machine that is
/// actually holding them. Nothing downstream had to be taught about a second
/// source of bills: the table plan, the table picker and the open-bills strip
/// all read the same stream they always read, and the room they draw is now the
/// whole room.
///
/// The alternative — a parallel list of remote bills, merged in three places —
/// would have meant three chances for a table to appear on the plan and not in
/// the picker, which is exactly the class of fault a clerk cannot work around.
///
/// `heldBy` is also what keeps it honest:
///
///   * **The push only sends bills where it is null.** A mirrored bill is never
///     sent back as though this terminal had written it, so two tills cannot
///     bounce one bill between them for ever.
///   * **A bill somebody else is holding cannot be rung up or settled here**
///     until it has been claimed, at which point the server moves it and this
///     goes null. Without that, two clerks could take payment for one table.
///
/// ---------------------------------------------------------------------------
/// What happens when the network goes
/// ---------------------------------------------------------------------------
/// Nothing that matters. This service is not on the path that takes money: a
/// cut-off terminal rings up, prints and settles exactly as it did before, on
/// the bills it is holding itself. What it loses is sight of the others', and
/// [BillSyncStatus.stale] is how the tables page says so rather than showing an
/// empty room and letting a clerk conclude the party has left.
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lan/lan_link.dart';
import 'lan/lan_service.dart';
import 'local/database.dart';
import 'terminal_service.dart';

/// Whether the plan on screen can be trusted.
class BillSyncStatus {
  const BillSyncStatus({this.sharing = false, this.stale = false, this.independent = false});

  /// Set to stand alone (Settings > Local network > Independent): the plan is
  /// this till's own tables, by choice.
  final bool independent;

  /// True once this terminal has successfully read the venue's feed at least
  /// once. False on a till that is not commissioned for it, and on one that has
  /// never got through — in both cases the plan is this terminal's own bills
  /// and nothing else, which is exactly what it was before this existed.
  final bool sharing;

  /// True when the last poll failed. The bills on screen are the last ones
  /// heard about and may since have been settled elsewhere.
  final bool stale;

  static const idle = BillSyncStatus();
}

/// Where [BillSync] keeps what must outlive a restart (1.16.66): the bills it
/// still has to retire, the bills it holds, the claim each hold rests on, and
/// the bills it handed to another till over the local link.
///
/// Kept apart so a test can hand in one that lives in memory and "restart"
/// the sync on it.
abstract class BillSyncStore {
  Future<Map<String, dynamic>?> load();
  Future<void> save(Map<String, dynamic> state);
}

/// The till's own preferences. Never throws: a store that cannot be read is
/// an empty one, which is what every till was before this existed.
class PrefsBillSyncStore implements BillSyncStore {
  const PrefsBillSyncStore();

  static const _key = 'vesopa_bill_sync_state';

  @override
  Future<Map<String, dynamic>?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null || raw.isEmpty) return null;
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(Map<String, dynamic> state) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(state));
    } catch (_) {
      // Kept in memory for this run; the next save tries again.
    }
  }
}

/// A store that forgets on exit, for tests.
class MemoryBillSyncStore implements BillSyncStore {
  Map<String, dynamic>? state;

  @override
  Future<Map<String, dynamic>?> load() async =>
      state == null ? null : jsonDecode(jsonEncode(state)) as Map<String, dynamic>;

  @override
  Future<void> save(Map<String, dynamic> next) async =>
      state = jsonDecode(jsonEncode(next)) as Map<String, dynamic>;
}

/// Pushes this terminal's open bills to the venue and mirrors everyone else's.
class BillSync {
  BillSync(
    this._db,
    this._terminals, {
    bool Function()? independent,
    BillSyncStore store = const PrefsBillSyncStore(),
  })  : _independent = independent ?? (() => LanService.instance.independent),
        _store = store;

  final BillSyncStore _store;

  // ---- What outlives a restart (1.16.66) -----------------------------------
  //
  // All of this used to live in memory only. A till that settled a table with
  // the internet down and was restarted before it came back never told the
  // venue, and the settled table stayed open on every other till, held by
  // this one (bug hunt 2026-12-10, id 19).

  /// Bills of ours that have been settled, cancelled or merged away and are
  /// still to be taken off the venue's plan. Tried on every pass until the
  /// server says it has done it.
  final _retire = <String>{};

  /// Bills this till has held, so one that leaves its hands without a word to
  /// the venue -- settled offline, or taken over the local link and settled
  /// before it ever reached the cloud -- is still retired.
  final _held = <String>{};

  /// The server's claim rev each of our holds rests on (see
  /// [RemoteBill.claimRev]). Sent with each push, and what decides whether a
  /// bill that the venue says another till holds has really been taken.
  final _claimRev = <String, int>{};

  /// Bills handed to another till over the local link: the claim rev we held
  /// them on, and when, on the main till's clock. A server copy that still
  /// names this till is not a reason to take one back unless it is newer
  /// than the hand-over (bug hunt 2026-12-10, id 55).
  final _handedOver = <String, ({int? rev, int at})>{};

  Future<void>? _loading;
  bool _dirty = false;

  Future<void> _ready() => _loading ??= _load();

  Future<void> _load() async {
    final state = await _store.load();
    if (state == null) return;
    for (final id in (state['retire'] as List? ?? const [])) {
      if (id is String) _retire.add(id);
    }
    for (final id in (state['held'] as List? ?? const [])) {
      if (id is String) _held.add(id);
    }
    for (final e in ((state['claim_rev'] as Map?) ?? const {}).entries) {
      final v = e.value;
      if (v is num) _claimRev['${e.key}'] = v.toInt();
    }
    for (final e in ((state['handed_over'] as Map?) ?? const {}).entries) {
      final v = e.value;
      if (v is Map && v['at'] is num) {
        _handedOver['${e.key}'] = (rev: (v['rev'] as num?)?.toInt(), at: (v['at'] as num).toInt());
      }
    }
  }

  Future<void> _persist() async {
    if (!_dirty) return;
    _dirty = false;
    await _store.save({
      'retire': _retire.toList(),
      'held': _held.toList(),
      'claim_rev': _claimRev,
      'handed_over': {
        for (final e in _handedOver.entries) e.key: {'rev': e.value.rev, 'at': e.value.at},
      },
    });
  }

  void _noteClaimRev(String id, int? rev) {
    if (rev == null || _claimRev[id] == rev) return;
    _claimRev[id] = rev;
    _dirty = true;
  }

  /// A bill that is not ours any more: taken, or handed over.
  void _letGo(String id) {
    _sent.remove(id);
    _lanSent.remove(id);
    _changedAt.remove(id);
    if (_held.remove(id)) _dirty = true;
    if (_claimRev.remove(id) != null) _dirty = true;
  }

  /// Whether this till is set to stand alone (owner, 2026-11-25: "allow a way
  /// to turn off Master and Slave so we can turn the tills to be independent
  /// on venues that require no sharing"). Then nothing is shared: its tables
  /// are not sent anywhere and no other till's are shown.
  final bool Function() _independent;
  bool get _alone => _independent();
  bool _wentAlone = false;
  StreamSubscription<void>? _modeWatch;

  final AppDatabase _db;
  final TerminalService _terminals;

  /// The last change number this terminal has seen. Deliberately not persisted:
  /// a till that has been off is better served by one full read at startup than
  /// by trusting a cursor from before whatever happened while it was away.
  int _cursor = 0;

  Timer? _poll;
  StreamSubscription<void>? _watch;
  bool _disposed = false;
  bool _busy = false;

  /// What was last sent for each bill, so an unchanged bill is not re-posted.
  ///
  /// A stream over a joined query fires on every line insert, and a busy
  /// counter is a great many inserts. Without this the terminal would post
  /// every open bill in the venue on every keystroke.
  final _sent = <String, String>{};

  /// What was last put on the venue's local link for each bill (2026-10-27),
  /// apart from the cloud: the link is up when the internet is not, and the
  /// other way round.
  final _lanSent = <String, String>{};

  /// When each of our bills last changed, on the main till's clock.
  final _changedAt = <String, int>{};

  /// The channel the venue's tills share open bills on.
  static const lanChannel = 'bills';
  static const _claimChannel = 'bills-claim';

  final _status = StreamController<BillSyncStatus>.broadcast();
  Stream<BillSyncStatus> get status => _status.stream;
  var _current = BillSyncStatus.idle;
  BillSyncStatus get currentStatus => _current;

  void _emit(BillSyncStatus next) {
    _current = next;
    if (!_status.isClosed) _status.add(next);
  }

  /// How often to ask the venue what has changed.
  ///
  /// The socket is the real mechanism — [pull] is called the moment the server
  /// pushes `open-bills.updated` — and this is the backstop for a terminal
  /// whose socket has quietly died. Ten seconds: long enough to be nearly free,
  /// short enough that a table saved at the bar is on the door terminal before
  /// anybody has walked there.
  // Three seconds since 2026-10-26 (owner: tables shared through the server,
  // "server only, faster"): a table saved on one till is on the others before
  // anybody has turned round, even when a socket has quietly died.
  static const _interval = Duration(seconds: 3);

  void start() {
    if (!_terminals.canShare) return;
    _modeWatch = LanService.instance.changes.listen((_) => unawaited(modeChanged()));
    unawaited(modeChanged());

    // The local link: other tills' bills the moment they change, whatever the
    // internet is doing; ours again whenever there is a new main till.
    final lan = LanService.instance;
    lan.subscribe(lanChannel, (m) => unawaited(_onLan(m)));
    lan.subscribe(_claimChannel, (m) => unawaited(_onClaimAsked(m)));
    lan.whenReady(() {
      _lanSent.clear();
      unawaited(_lanPass());
    });

    // Anything already open when the app starts. A terminal that was killed
    // mid-service comes back holding bills the venue has not heard about since.
    unawaited(pushAll());
    unawaited(pull());

    _poll = Timer.periodic(_interval, (_) {
      unawaited(pull());
      unawaited(_lanPass());
      unawaited(pushAll());
    });

    // The local side. Watching the orders table alone would miss a line being
    // added to a bill that is already there, which is most of what changes
    // about a bill, so this watches the join.
    _watch = _liveQuery().watch().listen((_) {
      // The local link first and on its own: it must never wait behind a
      // cloud push that is timing out because the internet is down.
      unawaited(_lanPass());
      unawaited(pushAll());
    });
  }

  /// The till was set to stand alone, or back to sharing.
  ///
  /// Going alone takes this till's tables off the other tills' plans (retired
  /// on the venue's list, as a settled table is) and the other tills' tables
  /// off this one. Coming back shares everything again from the start.
  Future<void> modeChanged() async {
    if (_disposed) return;
    if (_alone && !_wentAlone) {
      _wentAlone = true;
      _emit(const BillSyncStatus(independent: true));
      final mine = {
        ..._sent.keys,
        for (final row in await _liveQuery().get()) row.readTable(_db.orders).id,
      };
      for (final id in mine) {
        await _terminals.retireBill(id, reason: 'independent');
      }
      _sent.clear();
      _lanSent.clear();
      _held.clear();
      _claimRev.clear();
      _dirty = true;
      await _persist();
      final mirrors = await (_db.select(_db.orders)
            ..where((o) => o.heldBy.isNotNull() & o.status.isIn(['open', 'parked'])))
          .get();
      for (final m in mirrors) {
        await _forget(m.id);
      }
    } else if (!_alone && _wentAlone) {
      _wentAlone = false;
      _sent.clear();
      _lanSent.clear();
      _cursor = 0;
      _emit(BillSyncStatus.idle);
      await pushAll();
      await pull();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _modeWatch?.cancel();
    _poll?.cancel();
    await _watch?.cancel();
    await _status.close();
  }

  /// This terminal's own live bills: open or parked, and not a mirror.
  JoinedSelectStatement<HasResultSet, dynamic> _liveQuery() =>
      _db.select(_db.orders).join([
        innerJoin(
          _db.orderLines,
          _db.orderLines.orderId.equalsExp(_db.orders.id),
        ),
      ])..where(
        _db.orders.status.isIn(['open', 'parked']) &
            _db.orders.heldBy.isNull() &
            // A practice bill never leaves this till: on the shared plan it
            // would appear on every other till in the room, where a real clerk
            // could take real money for it.
            _db.orders.training.equals(false),
      );

  // ---------------------------------------------------------------------------
  // Out
  // ---------------------------------------------------------------------------

  /// Send anything of ours that has changed, and retire anything that has gone.
  Future<void> pushAll() async {
    if (_disposed || !_terminals.canShare || _busy || _alone) return;
    _busy = true;
    try {
      await _ready();
      final rows = await _liveQuery().get();
      final mine = <String, Order>{};
      for (final row in rows) {
        final order = row.readTable(_db.orders);
        mine.putIfAbsent(order.id, () => order);
      }
      for (final id in mine.keys) {
        if (_held.add(id)) _dirty = true;
      }

      final lan = LanService.instance;
      for (final id in mine.keys) {
        // Read again, just before it goes: the list above is a snapshot, and
        // a push can wait seconds on a slow link. A bill taken over in the
        // meantime would otherwise be pushed under this till's name and taken
        // back (bug hunt 2026-12-10, id 54).
        final order = await (_db.select(_db.orders)..where((o) => o.id.equals(id)))
            .getSingleOrNull();
        if (order == null ||
            order.heldBy != null ||
            !const {'open', 'parked'}.contains(order.status)) {
          continue;
        }
        final payload = await _payloadFor(order);
        final signature = jsonEncode(payload);
        _noteChange(order.id, signature);
        final changedAt = _changedAt[order.id] ??= lan.now();
        if (_sent[order.id] == signature) continue;
        final result = await _terminals.pushBill(
          id: order.id,
          payload: payload,
          totalMinor: order.totalMinor,
          lineCount: (payload['lines'] as List).length,
          status: order.status == 'parked' ? 'parked' : 'open',
          tableNumber: order.tableNumber,
          roomId: order.roomId,
          covers: order.covers,
          staffId: order.staffId,
          clerkName: order.staffName,
          changedAt: changedAt,
          baseClaimRev: _claimRev[order.id],
        );
        // Only remembered on a success, so a push that failed is retried by the
        // next tick rather than being assumed delivered.
        if (result.ok) {
          _sent[order.id] = signature;
          if (!result.stale) _noteClaimRev(order.id, result.claimRev);
        }
      }

      // A bill we were holding and are not any more: settled, cancelled, or
      // merged into another. Told to the venue explicitly, because a change
      // feed that only ever reported live rows could not express a deletion —
      // and a settled table would sit on the other terminal's plan for ever.
      for (final id in {..._held, ..._sent.keys}) {
        if (mine.containsKey(id)) continue;
        final row = await (_db.select(_db.orders)..where((o) => o.id.equals(id)))
            .getSingleOrNull();
        // Another till's now (taken over, or handed over the local link):
        // theirs to settle and retire, not ours.
        if (row != null && row.heldBy != null && const {'open', 'parked'}.contains(row.status)) {
          _letGo(id);
          continue;
        }
        if (_retire.add(id)) _dirty = true;
        if (_held.remove(id)) _dirty = true;
      }
      await _persist();
      await _retirePending();
    } finally {
      _busy = false;
    }
  }

  /// Retire every bill still waiting to be, keeping the ones the venue could
  /// not be told about for the next pass -- and, since 1.16.66, the next run.
  Future<void> _retirePending() async {
    for (final id in _retire.toList()) {
      if (_disposed) break;
      if (await _terminals.retireBill(id)) {
        _retire.remove(id);
        _sent.remove(id);
        _changedAt.remove(id);
        _claimRev.remove(id);
        _dirty = true;
      }
    }
    await _persist();
  }

  /// The last signature seen of each of our bills, to tell when one changed.
  final _seenSignature = <String, String>{};

  void _noteChange(String id, String signature) {
    if (_seenSignature[id] != signature) {
      _seenSignature[id] = signature;
      _changedAt[id] = LanService.instance.now();
    }
  }

  bool _lanBusy = false;
  bool _lanAgain = false;

  /// Whether the last ask of the back office went unanswered.
  bool _cloudDown = false;

  /// Our bills onto the venue's local link: every change, at once, with no
  /// network call in the way. Runs again straight after if anything changed
  /// while it was running, so nothing waits for the next tick.
  Future<void> _lanPass() async {
    if (_disposed || !_terminals.canShare || _alone) return;
    if (_lanBusy) {
      _lanAgain = true;
      return;
    }
    _lanBusy = true;
    try {
      do {
        _lanAgain = false;
        final lan = LanService.instance;
        if (!lan.linked) break;
        final rows = await _liveQuery().get();
        final mine = <String, Order>{};
        for (final row in rows) {
          final order = row.readTable(_db.orders);
          mine.putIfAbsent(order.id, () => order);
        }
        for (final order in mine.values) {
          final payload = await _payloadFor(order);
          final signature = jsonEncode(payload);
          if (_lanSent[order.id] == signature) continue;
          _noteChange(order.id, signature);
          final sent = lan.publish(lanChannel, {
            'id': order.id,
            'terminal': _terminals.terminalName,
            'status': order.status == 'parked' ? 'parked' : 'open',
            'table_number': order.tableNumber,
            'room_id': order.roomId,
            'covers': order.covers,
            'staff_id': order.staffId,
            'clerk_name': order.staffName,
            'total_minor': order.totalMinor,
            'line_count': (payload['lines'] as List).length,
            'payload': payload,
            'changed_at': _changedAt[order.id] ?? lan.now(),
            // The claim this hold rests on, so another till can tell a newer
            // holder from an older one by the server's counter (1.16.66).
            'claim_rev': ?_claimRev[order.id],
          }, key: order.id);
          if (sent) _lanSent[order.id] = signature;
        }
        for (final id in _lanSent.keys.toList()) {
          if (mine.containsKey(id)) continue;
          if (lan.publish(lanChannel, null, key: id)) {
            _lanSent.remove(id);
            _seenSignature.remove(id);
          }
        }
      } while (_lanAgain && !_disposed);
    } finally {
      _lanBusy = false;
    }
  }

  /// A bill, as the terminal that picks it up will rebuild it.
  ///
  /// Deliberately the same shape as the sale posted to `/till/orders`, so there
  /// is one description of what a bill is rather than two that drift.
  Future<Map<String, dynamic>> _payloadFor(Order order) async {
    final lines = await (_db.select(_db.orderLines)
          ..where((l) => l.orderId.equals(order.id)))
        .get();
    // What has already been paid on a bill that is still open: the shares of a
    // split that have paid (2026-10-26). Carried with the bill so a table
    // picked up on another terminal asks only for what is still owed, never
    // for the whole bill again.
    final payments = await (_db.select(_db.payments)
          ..where((p) => p.orderId.equals(order.id)))
        .get();
    return {
      'id': order.id,
      'status': order.status,
      'table_number': order.tableNumber,
      'room_id': order.roomId,
      'covers': order.covers,
      'clerk_pin': order.clerkPin,
      'staff_id': order.staffId,
      'staff_name': order.staffName,
      'customer_id': order.customerId,
      'customer_name': order.customerName,
      'notes': order.notes,
      'subtotal_minor': order.subtotalMinor,
      'manual_discount_minor': order.manualDiscountMinor,
      'discount_minor': order.discountMinor,
      'tax_minor': order.taxMinor,
      'total_minor': order.totalMinor,
      'lines': [
        for (final l in lines)
          {
            'id': l.id,
            'plu_id': l.pluId,
            'name': l.name,
            'quantity': l.quantity,
            'unit_price_minor': l.unitPriceMinor,
            'tax_percentage': l.taxPercentage,
            'notes': l.notes,
            'line_discount_minor': l.lineDiscountMinor,
            'added_by': l.addedBy,
            'added_at': l.addedAt?.toIso8601String(),
            'parent_line_id': l.parentLineId,
            // Whether the kitchen has already been given this line. Carried so
            // a bill recalled on another terminal does not re-fire a course
            // that is already being cooked -- which is the one mistake in this
            // feature a kitchen would never forgive.
            'kitchen_printed_at': l.kitchenPrintedAt?.toIso8601String(),
          },
      ],
      if (payments.isNotEmpty)
        'payments': [
          for (final p in payments)
            {
              'id': p.id,
              'method': p.method,
              'amount_minor': p.amountMinor,
              'taken_at': p.takenAt.toIso8601String(),
              'cash_breakdown': p.cashBreakdown,
              'reference': p.reference,
              'cashback_minor': p.cashbackMinor,
              'gratuity_minor': p.gratuityMinor,
              'entry_mode': p.entryMode,
              'line_ids': p.lineIds,
            },
        ],
    };
  }

  // ---------------------------------------------------------------------------
  // In
  // ---------------------------------------------------------------------------

  /// Ask the venue what has changed and mirror it locally.
  Future<void> pull() async {
    if (_disposed || !_terminals.canShare || _alone) return;
    await _ready();
    final feed = await _terminals.pullBills(since: _cursor);
    _cloudDown = feed == null;
    if (feed == null) {
      // No internet. With the local link up the plan is still current: the
      // other tills' bills arrive over it the moment they change.
      final linked = LanService.instance.linked;
      _emit(BillSyncStatus(sharing: _current.sharing || linked, stale: !linked));
      return;
    }

    for (final bill in feed.changed) {
      await _mirror(bill, changedAt: bill.changedAt, fromCloud: true);
    }
    for (final id in feed.removed) {
      await _forget(id);
    }

    // The venue had pruned retirements this till had not yet heard about, so
    // it sent every open bill instead: a mirror not among them has gone (bug
    // hunt 2026-12-10, id 75). Ours are never touched here.
    if (feed.reset) {
      final open = {for (final b in feed.changed) b.id};
      final mirrors = await (_db.select(_db.orders)
            ..where((o) => o.heldBy.isNotNull() & o.status.isIn(['open', 'parked'])))
          .get();
      for (final m in mirrors) {
        if (!open.contains(m.id)) await _forget(m.id);
      }
    }
    await _persist();
    if (_retire.isNotEmpty && !_busy) unawaited(_retirePending());

    _cursor = feed.rev;
    _emit(const BillSyncStatus(sharing: true, stale: false));
  }

  /// Write one of the venue's bills into this terminal's own tables.
  /// [changedAt]: when the sender last changed it, on the main till's clock
  /// (local link messages carry it; the server's feed is authoritative).
  /// [fromCloud]: it came from the server's feed rather than the local link.
  Future<void> _mirror(RemoteBill bill, {int? changedAt, bool fromCloud = false}) async {
    final existing = await (_db.select(_db.orders)..where((o) => o.id.equals(bill.id))).getSingleOrNull();
    final live = existing != null && const {'open', 'parked'}.contains(existing.status);

    // Ours, coming back to us. Nothing to overwrite: the local copy is the one
    // being edited, and the server's is whatever we last managed to send it.
    if (bill.terminal == _terminals.terminalName) {
      // Settled, cancelled or gone here while the venue still has it open as
      // ours: a retire that never got through (restart, LAN hand-over). Taken
      // off the plan now rather than left for every other till to see (id 19).
      if (existing == null || !live) {
        if (fromCloud && _retire.add(bill.id)) _dirty = true;
        return;
      }
      if (existing.heldBy == null) {
        _noteClaimRev(bill.id, bill.claimRev);
        return;
      }
      // A mirror here, but the venue says it is ours. Only taken back when
      // the venue's copy is newer than our own hand-over of it over the local
      // link: before that, the venue simply has not heard yet (id 55).
      final handed = _handedOver[bill.id];
      if (handed != null && !_newerThanHandOver(bill, handed)) return;
      if (_handedOver.remove(bill.id) != null) _dirty = true;
      _noteClaimRev(bill.id, bill.claimRev);
      if (_held.add(bill.id)) _dirty = true;
      await _clearHold(bill.id);
      return;
    }

    final payload = bill.payload;
    // A payload the server could not parse. The bill is still shown -- a table
    // that vanishes is worse than one that will not open -- but with nothing on
    // it, so pressing it says so rather than opening an empty check.
    if (payload == null) return;

    // Settled, voided or closed here: never written over. Writing it reopened
    // a paid table after a restart (bug hunt 2026-12-10, id 19).
    if (existing != null && !live) return;

    // TAKEN OVER. A bill we hold, now held by another terminal: somebody took
    // it (a claim from Vesopa Go or another till; the server only ever moves a
    // bill's holder by a claim). It is theirs from now, so this copy becomes
    // a mirror of theirs at once, and their lines replace ours on screen.
    // Before this, the till kept ringing onto its own copy and never saw
    // anything the new holder added: two Table 7s (the owner, 2026-10-30).
    if (existing != null && existing.heldBy == null) {
      if (!_takenOver(bill, changedAt)) return;
      await _write(bill, heldBy: bill.terminal, over: true);
      _letGo(bill.id);
      return;
    }

    // ANOTHER TILL'S, and older than the copy already here. The local link
    // brings a change the moment it is made; the cloud's copy of the same bill
    // can arrive afterwards and be a change behind, and writing it put the
    // table back the way it was until the next change came round (Pontardawe
    // RFC, 2026-11-24: the two tills' tables "weren't matching ... a while
    // later they were back in sync").
    // Compared only against the same till's own clock: a bill that has moved
    // to another till is measured afresh, so a till whose clock runs behind
    // is never shut out of a table it now holds.
    // The SAME change again is skipped too (`<=`): the feed hands back every
    // open bill on each 3-second poll, and rewriting an unchanged copy deleted
    // and re-inserted all its lines each time. With 500-odd lines from other
    // tills that kept the database busy, so a key pressed on the sale screen
    // waited behind it and nothing rang (The Vesopa Kitchen, 2026-12-14).
    final have = _mirrorChangedAt[bill.id];
    if (changedAt != null && have != null && have.terminal == bill.terminal && changedAt <= have.at) return;

    await _write(bill, heldBy: bill.terminal, over: false);
    if (changedAt != null) {
      _mirrorChangedAt[bill.id] = (terminal: bill.terminal, at: changedAt);
    } else {
      _mirrorChangedAt.remove(bill.id);
    }
  }

  /// Whether another till's copy of a bill we hold means it has been taken.
  ///
  /// By the server's claim rev when both sides know it (1.16.66): a holder
  /// whose claim came after ours has it. One counter on one server, so a till
  /// whose clock runs fast or slow, or a change of main till, can no longer
  /// make a takeover look older than our last edit and be ignored, nor a late
  /// copy from before our own claim look newer (bug hunt 2026-12-10, ids 52,
  /// 53). Without them -- an older server or till -- the old rule: only a
  /// change newer than our own last one, on the main till's clock.
  bool _takenOver(RemoteBill bill, int? changedAt) {
    final theirs = bill.claimRev;
    final ours = _claimRev[bill.id];
    if (theirs != null && ours != null) return theirs > ours;
    final oursAt = _changedAt[bill.id];
    if (changedAt != null && oursAt != null && changedAt <= oursAt) return false;
    return true;
  }

  /// Whether the venue's copy of a bill we handed over came after the hand-over.
  static bool _newerThanHandOver(RemoteBill bill, ({int? rev, int at}) handed) {
    final rev = bill.claimRev;
    if (rev != null && handed.rev != null) return rev > handed.rev!;
    final at = bill.changedAt;
    return at != null && at > handed.at;
  }

  /// When each bill mirrored from another till last changed, as last written,
  /// and which till said so.
  final _mirrorChangedAt = <String, ({String? terminal, int at})>{};

  /// The write itself, shared by the feed and by a claim.
  ///
  /// [over] is what tells the two apart. The feed must never write over a bill
  /// this terminal is holding — we are the ones editing it and the server's
  /// copy is behind — whereas a claim has just been told by the server that the
  /// bill is ours, and the copy it handed back may be a round newer than the
  /// one on screen.
  Future<void> _write(
    RemoteBill bill, {
    required String? heldBy,
    required bool over,
  }) async {
    final payload = bill.payload;
    if (payload == null) return;

    // Only what changed is written (owner, 2026-12-14: "only write whatever
    // changed"). The feed hands back every open bill on each 3-second poll; a
    // copy identical to the one this till last wrote is skipped before the
    // database is touched, and a changed one touches only its changed rows.
    final print = jsonEncode([
      heldBy, bill.isParked, bill.tableNumber, bill.roomId, bill.covers,
      bill.staffId, bill.clerkName, bill.totalMinor, payload,
    ]);
    if (_written[bill.id] == print) return;

    var wrote = false;
    await _db.transaction(() async {
      final existing = await (_db.select(_db.orders)
            ..where((o) => o.id.equals(bill.id)))
          .getSingleOrNull();
      if (!over && existing != null && existing.heldBy == null) return;
      // Never over a bill that is settled, voided or closed here (id 19).
      if (existing != null && !const {'open', 'parked'}.contains(existing.status)) return;
      wrote = true;

      final companion = OrdersCompanion(
        id: Value(bill.id),
        status: Value(bill.isParked ? 'parked' : 'open'),
        heldBy: Value(heldBy),
        tableNumber: Value(bill.tableNumber),
        roomId: Value(bill.roomId),
        covers: Value(bill.covers),
        staffId: Value(bill.staffId),
        staffName: Value(bill.clerkName),
        clerkPin: Value(payload['clerk_pin'] as String?),
        customerId: Value(payload['customer_id'] as String?),
        customerName: Value(payload['customer_name'] as String?),
        notes: Value(payload['notes'] as String?),
        subtotalMinor: Value(_int(payload['subtotal_minor'])),
        manualDiscountMinor: Value(_int(payload['manual_discount_minor'])),
        discountMinor: Value(_int(payload['discount_minor'])),
        taxMinor: Value(_int(payload['tax_minor'])),
        totalMinor: Value(bill.totalMinor),
      );
      if (existing == null || !_sameOrder(existing, companion)) {
        await _db.into(_db.orders).insertOnConflictUpdate(companion);
      }

      // "The bill is what the terminal holding it says it is": every line it
      // has, and none it has not. Compared with what is here line by line, so
      // only a new, changed or removed line is written.
      final lines = (payload['lines'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      final haveLines = {
        for (final l in await (_db.select(_db.orderLines)
              ..where((l) => l.orderId.equals(bill.id)))
            .get())
          l.id: l,
      };
      final keepLines = <String>{};
      // Parents before children, so the foreign key on `parentLineId` is never
      // pointed at a row that has not been written yet.
      for (final pass in [true, false]) {
        for (final l in lines) {
          if ((l['parent_line_id'] == null) != pass) continue;
          final row = OrderLine(
            id: l['id'] as String,
            orderId: bill.id,
            pluId: _int(l['plu_id']),
            name: (l['name'] as String?) ?? '',
            quantity: (l['quantity'] as num?)?.toDouble() ?? 1,
            unitPriceMinor: _int(l['unit_price_minor']),
            taxPercentage: (l['tax_percentage'] as num?)?.toDouble() ?? 0,
            notes: l['notes'] as String?,
            lineDiscountMinor: _int(l['line_discount_minor']),
            addedBy: l['added_by'] as String?,
            addedAt: _time(l['added_at']),
            parentLineId: l['parent_line_id'] as String?,
            kitchenPrintedAt: _time(l['kitchen_printed_at']),
          );
          keepLines.add(row.id);
          if (_sameLine(haveLines[row.id], row)) continue;
          await _db.into(_db.orderLines).insertOnConflictUpdate(row);
        }
      }
      final goneLines = haveLines.keys.where((id) => !keepLines.contains(id)).toList();
      if (goneLines.isNotEmpty) {
        await (_db.delete(_db.orderLines)..where((l) => l.id.isIn(goneLines))).go();
      }

      // The payments already taken on it, the same way.
      final havePays = {
        for (final p in await (_db.select(_db.payments)
              ..where((p) => p.orderId.equals(bill.id)))
            .get())
          p.id: p,
      };
      final keepPays = <String>{};
      for (final p in (payload['payments'] as List? ?? const [])
          .cast<Map<String, dynamic>>()) {
        final row = Payment(
          id: p['id'] as String,
          orderId: bill.id,
          method: (p['method'] as String?) ?? 'cash',
          amountMinor: _int(p['amount_minor']),
          takenAt: _time(p['taken_at']) ?? havePays[p['id']]?.takenAt ?? DateTime.now(),
          cashBreakdown: p['cash_breakdown'] as String?,
          reference: p['reference'] as String?,
          cashbackMinor: _int(p['cashback_minor']),
          gratuityMinor: _int(p['gratuity_minor']),
          entryMode: p['entry_mode'] as String?,
          lineIds: p['line_ids'] as String?,
        );
        keepPays.add(row.id);
        if (_samePayment(havePays[row.id], row)) continue;
        await _db.into(_db.payments).insertOnConflictUpdate(row);
      }
      final gonePays = havePays.keys.where((id) => !keepPays.contains(id)).toList();
      if (gonePays.isNotEmpty) {
        await (_db.delete(_db.payments)..where((p) => p.id.isIn(gonePays))).go();
      }
    });
    if (wrote) _written[bill.id] = print;
  }

  /// The copy of each bill this till last wrote from the feed or a claim, as
  /// [_write] fingerprints it. Forgotten with the bill.
  final _written = <String, String>{};

  static int? _secs(DateTime? t) => t == null ? null : t.millisecondsSinceEpoch ~/ 1000;

  static bool _sameOrder(Order o, OrdersCompanion c) =>
      o.status == c.status.value &&
      o.heldBy == c.heldBy.value &&
      o.tableNumber == c.tableNumber.value &&
      o.roomId == c.roomId.value &&
      o.covers == c.covers.value &&
      o.staffId == c.staffId.value &&
      o.staffName == c.staffName.value &&
      o.clerkPin == c.clerkPin.value &&
      o.customerId == c.customerId.value &&
      o.customerName == c.customerName.value &&
      o.notes == c.notes.value &&
      o.subtotalMinor == c.subtotalMinor.value &&
      o.manualDiscountMinor == c.manualDiscountMinor.value &&
      o.discountMinor == c.discountMinor.value &&
      o.taxMinor == c.taxMinor.value &&
      o.totalMinor == c.totalMinor.value;

  // Times compared to the second: the database keeps whole seconds.
  static bool _sameLine(OrderLine? a, OrderLine b) =>
      a != null &&
      a.orderId == b.orderId &&
      a.pluId == b.pluId &&
      a.name == b.name &&
      a.quantity == b.quantity &&
      a.unitPriceMinor == b.unitPriceMinor &&
      a.taxPercentage == b.taxPercentage &&
      a.notes == b.notes &&
      a.lineDiscountMinor == b.lineDiscountMinor &&
      a.addedBy == b.addedBy &&
      _secs(a.addedAt) == _secs(b.addedAt) &&
      a.parentLineId == b.parentLineId &&
      _secs(a.kitchenPrintedAt) == _secs(b.kitchenPrintedAt);

  static bool _samePayment(Payment? a, Payment b) =>
      a != null &&
      a.orderId == b.orderId &&
      a.method == b.method &&
      a.amountMinor == b.amountMinor &&
      _secs(a.takenAt) == _secs(b.takenAt) &&
      a.cashBreakdown == b.cashBreakdown &&
      a.reference == b.reference &&
      a.cashbackMinor == b.cashbackMinor &&
      a.gratuityMinor == b.gratuityMinor &&
      a.entryMode == b.entryMode &&
      a.lineIds == b.lineIds;

  /// This bill has been settled, cancelled or merged away somewhere else.
  ///
  /// Only ever removes a mirror. A bill this terminal is holding is never
  /// deleted by the feed: the one that could produce that is a race between our
  /// own retire and our own push, and losing a live bill to it would be
  /// unrecoverable at a counter.
  Future<void> _forget(String id) async {
    _mirrorChangedAt.remove(id);
    _written.remove(id);
    if (_handedOver.remove(id) != null) _dirty = true;
    await _db.transaction(() async {
      final existing =
          await (_db.select(_db.orders)..where((o) => o.id.equals(id)))
              .getSingleOrNull();
      if (existing == null || existing.heldBy == null) return;
      // The copy of its payments goes with it (written by _write), or the
      // order could not be deleted under them.
      await (_db.delete(_db.payments)..where((p) => p.orderId.equals(id))).go();
      await (_db.delete(_db.orderLines)..where((l) => l.orderId.equals(id)))
          .go();
      await (_db.delete(_db.orders)..where((o) => o.id.equals(id))).go();
    });
  }

  /// Mark a mirrored bill as this terminal's, after the server has moved it.
  Future<void> _clearHold(String id) =>
      (_db.update(_db.orders)..where((o) => o.id.equals(id)))
          .write(const OrdersCompanion(heldBy: Value(null)));

  // ---------------------------------------------------------------------------
  // The local link (2026-10-27)
  // ---------------------------------------------------------------------------

  /// Another till's bill, or its retraction, over the venue's own network.
  Future<void> _onLan(LanMessage m) async {
    if (_disposed || _alone) return;
    await _ready();
    final id = m.key;
    if (id == null) return;
    final d = m.data;
    if (d == null) {
      await _forget(id);
      return;
    }
    if (d is! Map) return;
    final bill = RemoteBill.fromJson({...d.cast<String, dynamic>(), 'id': id, 'rev': 0});
    if (bill.terminal == _terminals.terminalName) {
      // Handed to us: see [claim], which is waiting for exactly this.
      final waiting = _claims.remove(id);
      if (waiting != null && !waiting.isCompleted) waiting.complete(bill);
      return;
    }
    await _mirror(bill, changedAt: (d['changed_at'] as num?)?.toInt());
    if (!_current.sharing || _current.stale) _emit(const BillSyncStatus(sharing: true, stale: false));
  }

  final Map<String, Completer<RemoteBill>> _claims = {};

  /// Another till wants a bill we are holding, and the internet is down.
  Future<void> _onClaimAsked(LanMessage m) async {
    final d = m.data;
    if (d is! Map) return;
    final id = '${d['id'] ?? ''}';
    final by = '${d['by'] ?? ''}';
    if (id.isEmpty || by.isEmpty || by == _terminals.terminalName) return;
    await _ready();
    final order = await (_db.select(_db.orders)..where((o) => o.id.equals(id))).getSingleOrNull();
    if (order == null || order.heldBy != null || !const {'open', 'parked'}.contains(order.status)) return;
    final payload = await _payloadFor(order);
    // Theirs from now: on the link with them as its holder, and a mirror here.
    // Not retired on the cloud -- they push it as theirs.
    LanService.instance.publish(lanChannel, {
      'id': id,
      'terminal': by,
      'status': order.status == 'parked' ? 'parked' : 'open',
      'table_number': order.tableNumber,
      'room_id': order.roomId,
      'covers': order.covers,
      'staff_id': order.staffId,
      'clerk_name': order.staffName,
      'total_minor': order.totalMinor,
      'line_count': (payload['lines'] as List).length,
      'payload': payload,
      'changed_at': LanService.instance.now(),
      // The claim our hold rested on: the new holder pushes on it, and the
      // venue takes that push as a hand-over rather than a stale copy.
      'claim_rev': ?_claimRev[id],
    }, key: id);
    await (_db.update(_db.orders)..where((o) => o.id.equals(id))).write(OrdersCompanion(heldBy: Value(by)));
    // Remembered, across a restart, so a venue copy from before the hand-over
    // is not taken as the bill coming back to us (id 55).
    _handedOver[id] = (rev: _claimRev[id], at: LanService.instance.now());
    _dirty = true;
    _letGo(id);
    await _persist();
  }

  /// Take a bill from the till holding it, over the local link.
  Future<RemoteBill?> _claimOverLan(String id) async {
    final lan = LanService.instance;
    if (!lan.linked) return null;
    final done = Completer<RemoteBill>();
    _claims[id] = done;
    if (!lan.publish(_claimChannel, {'id': id, 'by': _terminals.terminalName})) {
      _claims.remove(id);
      return null;
    }
    try {
      return await done.future.timeout(const Duration(seconds: 4));
    } on TimeoutException {
      return null;
    } finally {
      _claims.remove(id);
    }
  }

  /// Take a bill another terminal is holding, so it can be worked on here.
  ///
  /// Throws [TerminalUnavailable] when the venue cannot be reached or the bill
  /// has gone. The caller is a clerk standing at a table, and "nothing
  /// happened" is not an answer they can act on.
  Future<void> claim(String id) async {
    RemoteBill? bill;
    // The internet is known to be down and the tills are linked: straight to
    // the till holding it, rather than a clerk at a table waiting eight
    // seconds for a cloud call to give up first (2026-11-15).
    if (_cloudDown && LanService.instance.linked) {
      bill = await _claimOverLan(id);
    }
    if (bill == null) {
      try {
        bill = await _terminals.claimBill(id);
      } on TerminalUnavailable {
        // No internet: the till holding it hands it over on the local link.
        final handed = await _claimOverLan(id);
        if (handed == null) rethrow;
        bill = handed;
      }
    }
    _changedAt[id] = LanService.instance.now();
    _mirrorChangedAt.remove(id);
    _written.remove(id);
    await _ready();
    // The claim our hold now rests on: the server's own, or, handed over the
    // local link, the one the till that had it held it on.
    _noteClaimRev(id, bill.claimRev);
    if (_handedOver.remove(id) != null) _dirty = true;
    if (_held.add(id)) _dirty = true;
    // Written from the server's answer rather than assumed, and with heldBy
    // null: the server has just moved the bill to this terminal, so this is now
    // ours to ring up on and ours to settle.
    await _write(bill, heldBy: null, over: true);
    // So the next push sends it on, rather than skipping it as unchanged
    // against a signature from before it was ours.
    _sent.remove(id);
    await _persist();
  }

  static int _int(Object? v) => (v as num?)?.toInt() ?? 0;

  static DateTime? _time(Object? v) =>
      v is String ? DateTime.tryParse(v)?.toLocal() : null;
}
