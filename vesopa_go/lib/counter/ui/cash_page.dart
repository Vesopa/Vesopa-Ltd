/// Cash & stock (owner's choice of 2026-12-25, "Drawer and today's log"):
/// what should be in the drawer and what that is made of, the till's own keys
/// under it, and every movement of the day beside it.
///
/// The keys (cash_drawer_sheets.dart, paid_out_sheet.dart, wastage_sheet.dart
/// and clock_sheet.dart on the Windows till), each behind its own permission:
///
///   No sale    opens the drawer through the receipt printer      can_no_sale
///   Paid in    money into the drawer (change, a top-up)          can_expense
///   Paid out   money out of the drawer, and what for             can_expense
///   Float      what the drawer started the day with              can_expense
///   Wastage    stock written off, with why                       can_wastage
///   Clock      in or out of a shift                              anyone
///
/// Each is filed with the back office as the till files it (/till/events,
/// /till/wastage, /till/clock). The figures are the back office's
/// (/api/tap/drawer), and only for somebody who may read an X report: anybody
/// else counts the drawer blind. Where it cannot be asked they are this
/// device's own (data/drawer.dart).
library;

import 'dart:async';
import 'dart:io' show Socket;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/connection.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/drawer.dart';
import '../data/journal.dart';
import '../data/receipts.dart' show moneyLong;
import 'cash_sheets.dart';
import 'receipt_bits.dart';
import 'receipt_print.dart' show receiptPrinter;
import 'receipt_view.dart' show askManager, ddmmyy, hhmm;

const _uuid = Uuid();

/// The drawer opens on the receipt printer's kick (ESC p), as the till's.
Future<bool> _kick() async {
  if (kIsWeb) return false;
  final target = await receiptPrinter();
  if (target.isEmpty) return false;
  final parts = target.split(':');
  try {
    final s = await Socket.connect(parts.first, parts.length > 1 ? int.tryParse(parts[1]) ?? 9100 : 9100, timeout: const Duration(seconds: 3));
    s.add(const [0x1B, 0x70, 0x00, 0x19, 0xFA]);
    await s.flush();
    await s.close();
    return true;
  } catch (_) {
    return false;
  }
}

/// What a key needs, taken before it waits for anything: the page may be left
/// while the drawer opens or the back office answers, and what was done must
/// still be filed and said.
typedef _Desk = ({TapApi api, TapState s, DrawerMoves moves, String terminal, ScaffoldMessengerState says});

class CashPage extends ConsumerStatefulWidget {
  const CashPage({super.key});

  @override
  ConsumerState<CashPage> createState() => _CashPageState();
}

class _CashPageState extends ConsumerState<CashPage> {
  /// The back office's last answer; null until it has given one.
  DrawerDay? _day;
  DateTime? _at;

  /// Why the figures are not the back office's of just now: a [TapApiError]'s
  /// status and words. Null when they are.
  (int, String)? _trouble;

  /// Every till's drawer as one, instead of this device's.
  bool _all = false;

  /// The manager who showed the figures to a clerk who may not see them.
  Clerk? _reader;
  DrawerFilter _filter = DrawerFilter.all;
  ({bool on, DateTime? since})? _shift;

  /// One key at a time: a second tap on No sale is not a second one.
  bool _busy = false;
  Timer? _again;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadShift());
    // Another till's movement shows without leaving the page. A back office
    // that has no such route is not asked for ever.
    _again = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_trouble?.$1 != 404) _load();
      _loadShift();
    });
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final s = ref.read(tapProvider);
    final who = _reader ?? s.clerk;
    // Counted first: an answer still on its way to somebody else is dropped.
    final ask = ++_asked;
    if (s.demo || who == null) return;
    DrawerDay? day;
    (int, String)? trouble;
    try {
      day = DrawerDay.fromJson(await ref.read(apiProvider).drawer(
            terminal: _all ? null : ref.read(tapProvider.notifier).terminalName,
            clerkId: who.id,
            pin: who.pin,
          ));
    } on TapApiError catch (e) {
      trouble = (e.status, e.message);
    } catch (_) {
      // An answer that is not a drawer: as a back office without one.
      trouble = (404, '');
    }
    if (!mounted || ask != _asked) return;
    final refused = _reader != null && (trouble?.$1 == 403 || (day != null && !day.figures));
    setState(() {
      _trouble = trouble;
      if (day != null) {
        _day = day;
        _at = DateTime.now();
      } else if (trouble!.$1 != 0) {
        _day = null;
      }
      if (refused) _reader = null;
    });
    if (refused) _say(tr('That PIN cannot {0}', [TillPermission.xReport.verb]));
  }

  Future<void> _loadShift() async {
    final s = ref.read(tapProvider);
    final clerk = s.clerk;
    if (s.demo || clerk == null) return;
    try {
      final shift = shiftOf(await ref.read(apiProvider).getJson('/till/clock'), clerk.id);
      if (mounted && ref.read(tapProvider).clerk?.id == clerk.id) setState(() => _shift = shift);
    } catch (_) {
      // The key still clocks in or out; it only cannot say which.
    }
  }

  /// Whose or which drawer changed: the old figures are not shown for it.
  void _look({bool? all, Clerk? reader, bool hide = false}) {
    setState(() {
      _all = all ?? _all;
      _reader = hide ? null : (reader ?? _reader);
      _day = null;
      _trouble = null;
    });
    unawaited(_load());
  }

  void _say(String words) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }

  _Desk _desk() => (
        api: ref.read(apiProvider),
        s: ref.read(tapProvider),
        moves: ref.read(drawerMovesProvider.notifier),
        terminal: ref.read(tapProvider.notifier).terminalName,
        says: ScaffoldMessenger.of(context),
      );

  void _tell(_Desk d, String words) {
    if (d.says.mounted) d.says.showSnackBar(SnackBar(content: Text(words)));
  }

  Future<void> _once(Future<void> Function() act) async {
    if (_busy) return;
    _busy = true;
    try {
      await act();
    } finally {
      _busy = false;
    }
  }

  String _name(DrawerKind k) => switch (k) {
        DrawerKind.noSale => tr('No sale'),
        DrawerKind.paidIn => tr('Paid in'),
        DrawerKind.paidOut => tr('Paid out'),
        DrawerKind.refund => tr('Refund'),
        DrawerKind.float => tr('Float'),
        DrawerKind.wastage => tr('Wastage'),
      };

  /// Files a movement of the drawer, and answers what went wrong or null. Only
  /// what the back office took is on the log.
  Future<String?> _file(_Desk d, DrawerEvent e) => _post(d, e, '/till/events', {
        'id': e.id,
        'office': d.s.venue?.office,
        'kind': e.kind.wire,
        'amount_minor': e.amountMinor,
        'reason': e.reason.isEmpty ? null : e.reason,
        'staff_name': e.staff.isEmpty ? null : e.staff,
        'terminal': e.terminal,
        'at': e.at.toUtc().toIso8601String(),
      });

  Future<String?> _post(_Desk d, DrawerEvent e, String path, Map<String, Object?> body) async {
    if (!d.s.demo) {
      try {
        await d.api.post(path, body);
      } on TapApiError catch (err) {
        if (e.kind != DrawerKind.float || err.status != 400) return err.message;
        // A back office from before the float does not know the word.
        if (_day != null) return tr('Your back office does not keep floats yet.');
        // This device still counts from it: its figures are its own there.
        d.moves.add(e);
        return _onlyHere;
      }
    }
    d.moves.add(e);
    if (mounted) unawaited(_load());
    return null;
  }

  /// Answered for a float that is kept, but by this device alone.
  static const _onlyHere = 'only here';

  /// Files one movement for as long as its sheet is open. Trying again with
  /// the same words is the same movement, so a lost answer files nothing
  /// twice. Once something was changed the back office would take the old id
  /// for the first try and drop the new one, so it is asked whether that first
  /// one arrived before there is another.
  Future<String?> Function(String words, Future<String?> Function(String id) send) _filing(_Desk d) {
    var id = _uuid.v4();
    String? first;
    return (words, send) async {
      if (first != null && first != words && !d.s.demo) {
        try {
          final log = (await d.api.drawer(terminal: d.terminal, clerkId: d.s.clerk?.id ?? 0, pin: d.s.clerk?.pin ?? ''))['events'];
          if (log is List && log.any((e) => e is Map && '${e['id']}' == id)) {
            if (mounted) unawaited(_load());
            return tr('The first one was filed after all: {0}. Close this to see it.', [first]);
          }
        } on TapApiError catch (e) {
          if (e.status == 0) return e.message;
          // An older back office cannot be asked. The two would both be there.
        }
        id = _uuid.v4();
      }
      first = words;
      return send(id);
    };
  }

  DrawerEvent _event(_Desk d, DrawerKind kind, {required String id, int amountMinor = 0, String reason = '', String what = ''}) => DrawerEvent(
        id: id,
        kind: kind,
        at: DateTime.now(),
        amountMinor: amountMinor,
        reason: reason,
        what: what,
        staff: d.s.clerk?.name ?? '',
        terminal: d.terminal,
      );

  Future<void> _noSale() async {
    if (await askManager(context, ref, why: tr('No sale'), permission: TillPermission.noSale) == null || !mounted) return;
    final d = _desk();
    final opened = await _kick();
    // Filed even when the page was left meanwhile: the drawer is open.
    final trouble = await _file(d, _event(d, DrawerKind.noSale, id: _uuid.v4()));
    if (d.s.demo) return _tell(d, tr('Demo: {0} {1} not filed', [_name(DrawerKind.noSale), '']));
    if (trouble != null) return _tell(d, opened ? tr('The drawer opened, but it was not filed. {0}', [trouble]) : tr('Not filed. {0}', [trouble]));
    _tell(d, opened ? tr('Drawer open') : tr('No sale filed. The drawer opens from the receipt printer: set one in Settings.'));
  }

  Future<void> _money(DrawerKind kind) async {
    if (await askManager(context, ref, why: _name(kind), permission: TillPermission.expense) == null || !mounted) return;
    final d = _desk();
    final filing = _filing(d);
    var words = '';
    final done = await askMoney(context, kind, file: (minor, reason) async {
      words = switch (kind) {
        DrawerKind.paidOut => tr('{0} paid out: {1}', [money(minor), reason]),
        DrawerKind.paidIn => tr('{0} paid in: {1}', [money(minor), reason]),
        _ => tr('Float set to {0}', [money(minor)]),
      };
      final trouble = await filing(words, (id) => _file(d, _event(d, kind, id: id, amountMinor: minor, reason: reason)));
      if (d.s.demo) words = tr('Demo: {0} {1} not filed', [_name(kind), money(minor)]);
      if (trouble != _onlyHere) return trouble;
      words = tr('Float set to {0} on this device only. Your back office does not keep floats yet.', [money(minor)]);
      return null;
    });
    if (!done) return;
    _tell(d, words);
    // The money goes in or out now, so the drawer opens for it. Not waited
    // for: a printer that is off must not hold up the next key.
    unawaited(_kick());
  }

  Future<void> _wastage() async {
    if (await askManager(context, ref, why: tr('Wastage'), permission: TillPermission.wastage) == null || !mounted) return;
    final d = _desk();
    final filing = _filing(d);
    var words = '';
    final done = await askWastage(context, file: (p, qty, reason) {
      words = d.s.demo ? tr('Demo: {0} {1} not written off', [qty, p.name]) : tr('{0} {1} written off ({2})', [qty, p.name, reason]);
      return filing(
        words,
        (id) => _post(d, _event(d, DrawerKind.wastage, id: id, reason: reason, what: '$qty × ${p.name}'), '/till/wastage', {
          'id': id,
          'office': d.s.venue?.office,
          'plu_id': p.plu,
          'quantity': qty,
          'reason': reason,
          'staff_name': d.s.clerk?.name,
          'terminal': d.terminal,
        }),
      );
    });
    if (done) _tell(d, words);
  }

  Future<void> _clock() async {
    final d = _desk();
    final clerk = d.s.clerk;
    if (clerk == null) return;
    if (d.s.demo) return _tell(d, tr('Demo: {0} clocked', [clerk.name]));
    void shift(({bool on, DateTime? since}) now) {
      if (mounted && ref.read(tapProvider).clerk?.id == clerk.id) setState(() => _shift = now);
    }

    try {
      // The back office has one route that turns the shift over. After a lost
      // answer, or a key pressed at another till, it would do the opposite of
      // what the key says.
      final said = _shift;
      final now = said == null ? null : await _shiftNow(d.api, clerk.id);
      if (now != null && now.on != said!.on) {
        shift(now);
        return _tell(d, now.on ? tr('{0} is clocked in already', [clerk.name]) : tr('{0} is clocked out already', [clerk.name]));
      }
      final r = await d.api.post('/till/clock', {'staff_id': clerk.id, 'staff_name': clerk.name, 'terminal': d.terminal});
      final out = r['state'] == 'out';
      shift((on: !out, since: out ? null : DateTime.now()));
      _tell(d, out ? tr('{0} clocked out', [clerk.name]) : tr('{0} clocked in', [clerk.name]));
    } on TapApiError catch (e) {
      _tell(d, e.message);
    }
  }

  /// Null when the back office does not say; no connection is still an error.
  static Future<({bool on, DateTime? since})?> _shiftNow(TapApi api, int clerkId) async {
    try {
      return shiftOf(await api.getJson('/till/clock'), clerkId);
    } on TapApiError catch (e) {
      if (e.status == 0) rethrow;
      return null;
    }
  }

  Future<void> _showFigures() async {
    final manager = await askDrawerReader(context, ref);
    if (manager != null && mounted) _look(reader: manager);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider.select((s) => (demo: s.demo, clerk: s.clerk, clerks: s.config.go.reportsClerks)));
    whenBack(ref, () {
      if (_trouble != null) unawaited(_load());
    });
    // Somebody else at the device: their own figures, or none.
    ref.listen(tapProvider.select((s) => s.clerk?.id), (_, _) {
      _shift = null;
      _look(hide: true);
      unawaited(_loadShift());
    });
    final journal = ref.watch(journalProvider);
    final moves = ref.watch(drawerMovesProvider);
    // The back office's own rule (tap.js reportReader). When it has just said
    // no to whoever asked, this device does not say yes.
    final reads = _trouble?.$1 != 403 && (_reader != null || s.clerks || (s.clerk?.canApprove(TillPermission.xReport) ?? false));
    final day = _day ?? (s.demo || s.clerk == null || _trouble != null ? DrawerDay.here(journal, moves, figures: reads) : null);
    final note = switch (_trouble) {
      _ when s.demo => tr('Demo: only this device is counted here.'),
      null => null,
      (0, _) when _day != null => tr('No connection: this is how it was at {0}.', [hhmm(_at ?? DateTime.now())]),
      (0, _) => tr('No connection: only this device is counted here.'),
      (404, _) => tr('Only this device is counted here.'),
      (_, final words) => '$words ${tr('Only this device is counted here.')}',
    };

    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 700 && box.maxHeight >= 440;
      final left = [
        _drawer(context, day, note),
        const SizedBox(height: 12),
        _keys(context, [
          _Key(key: const ValueKey('cash-no-sale'), icon: Icons.lock_open_rounded, label: tr('No sale'), onTap: () => _once(_noSale)),
          _Key(key: const ValueKey('cash-paid-in'), icon: Icons.south_west_rounded, label: tr('Paid in'), onTap: () => _once(() => _money(DrawerKind.paidIn))),
          _Key(key: const ValueKey('cash-paid-out'), icon: Icons.north_east_rounded, label: tr('Paid out'), onTap: () => _once(() => _money(DrawerKind.paidOut))),
          _Key(key: const ValueKey('cash-float'), icon: Icons.savings_outlined, label: tr('Float'), onTap: () => _once(() => _money(DrawerKind.float))),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          child: Text(tr('Stock and shift'), style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 14, fontWeight: FontWeight.w600, color: context.goMuted)),
        ),
        _keys(context, [
          _Key(key: const ValueKey('cash-wastage'), icon: Icons.delete_outline_rounded, label: tr('Wastage'), onTap: () => _once(_wastage)),
          _Key(
            key: const ValueKey('cash-clock'),
            icon: Icons.schedule_rounded,
            label: _shift == null ? tr('Clock in or out') : (_shift!.on ? tr('Clock out') : tr('Clock in')),
            detail: _shift?.since == null ? '' : tr('Since {0}', [_since(_shift!.since!)]),
            onTap: () => _once(_clock),
          ),
        ]),
      ];
      Future<void> refresh() => Future.wait([_load(), _loadShift()]);
      if (!wide) {
        return RefreshIndicator(
          onRefresh: refresh,
          child: CustomScrollView(key: const ValueKey('cash-scroll'), physics: const AlwaysScrollableScrollPhysics(), slivers: [
            SliverPadding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left))),
            SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 16), sliver: SliverToBoxAdapter(child: _logHead(context))),
            _log(context, day, const EdgeInsets.fromLTRB(16, 12, 16, 24)),
          ]),
        );
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: (box.maxWidth * 0.4).clamp(330.0, 430.0),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left),
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).colorScheme.outlineVariant),
        Expanded(
          child: ColoredBox(
            color: context.goDark ? context.goDeep : context.goRaised,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.fromLTRB(20, 14, 20, 0), child: _logHead(context)),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: refresh,
                  child: CustomScrollView(key: const ValueKey('cash-scroll'), physics: const AlwaysScrollableScrollPhysics(), slivers: [_log(context, day, const EdgeInsets.fromLTRB(20, 14, 20, 20))]),
                ),
              ),
            ]),
          ),
        ),
      ]);
    });
  }

  /// The day too when it was not today: a shift nobody clocked out of.
  static String _since(DateTime at) => DateUtils.isSameDay(at, DateTime.now()) ? hhmm(at) : '${ddmmyy(at)} ${hhmm(at)}';

  // ---- The drawer ----------------------------------------------------------

  Widget _drawer(BuildContext context, DrawerDay? day, String? note) {
    final t = receiptLetters(context);
    final muted = t.bodyMedium?.copyWith(color: context.goMuted);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text(tr('In the drawer'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (day?.local ?? false)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [Text(tr('This device'), style: muted)]),
                )
              else
                _which(context),
            ],
          ),
          if (day == null)
            const SizedBox(height: 96, child: Center(child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 3))))
          else if (!day.figures) ...[
            const SizedBox(height: 4),
            Text(tr('A manager can see what should be in the drawer.'), style: t.bodyLarge),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              key: const ValueKey('drawer-show'),
              style: plainKey(context),
              onPressed: _showFigures,
              icon: const Icon(Icons.lock_outline_rounded, size: 20),
              label: Text(tr('A manager\'s PIN')),
            ),
          ] else ...[
            Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  moneyLong(day.expectedMinor),
                  key: const ValueKey('drawer-expected'),
                  style: const TextStyle(fontSize: 46, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: -1.2, fontFeatures: Tp.tabular),
                ),
              ),
            ),
            Text(_all && !day.local ? tr('What every drawer together should hold now') : tr('What should be there now'), style: muted),
            Padding(padding: const EdgeInsets.only(top: 14, bottom: 8), child: Divider(height: 1, color: context.goLine)),
            _made(context, tr('Float'), day.floatMinor),
            _made(context, tr('Cash sales'), day.cashSalesMinor),
            _made(context, tr('Paid in'), day.paidInMinor),
            _made(context, tr('Paid out'), -day.paidOutMinor),
            _made(context, tr('Cash refunds'), -day.cashRefundsMinor),
            if (day.cashbackMinor > 0) _made(context, tr('Cashback'), -day.cashbackMinor),
          ],
          if (_reader != null && (day?.figures ?? false))
            Row(children: [
              Expanded(child: Text(tr('Shown for {0}', [_reader!.name]), style: muted)),
              TextButton(
                key: const ValueKey('drawer-hide'),
                style: TextButton.styleFrom(foregroundColor: context.goLimeInk, minimumSize: const Size(48, 48)),
                onPressed: () => _look(hide: true),
                child: Text(tr('Hide')),
              ),
            ]),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(note, key: const ValueKey('drawer-note'), style: muted?.copyWith(fontSize: 13))),
        ]),
      ),
    );
  }

  /// One line of what the figure is made of.
  Widget _made(BuildContext context, String label, int? minor) {
    final t = receiptLetters(context).bodyLarge?.copyWith(fontSize: 15);
    final none = minor == null || minor == 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(label, style: t?.copyWith(color: context.goMuted))),
        const SizedBox(width: 12),
        Text(
          minor == null ? tr('Not set') : moneyLong(minor),
          style: t?.copyWith(fontWeight: none ? FontWeight.w500 : FontWeight.w700, color: none ? context.goMuted : null, fontFeatures: Tp.tabular),
        ),
      ]),
    );
  }

  Widget _which(BuildContext context) => MenuAnchor(
        menuChildren: [
          MenuItemButton(key: const ValueKey('drawer-this'), onPressed: () => _look(all: false), child: Text(tr('This device'))),
          MenuItemButton(key: const ValueKey('drawer-all'), onPressed: () => _look(all: true), child: Text(tr('All tills'))),
        ],
        builder: (context, menu, _) => TextButton.icon(
          key: const ValueKey('drawer-which'),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            backgroundColor: context.goRaised,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.fromLTRB(16, 0, 10, 0),
          ),
          iconAlignment: IconAlignment.end,
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: const Icon(Icons.expand_more_rounded),
          label: Text(_all ? tr('All tills') : tr('This device')),
        ),
      );

  /// Two to a row, or one where large letters would break a word.
  Widget _keys(BuildContext context, List<Widget> keys) => LayoutBuilder(builder: (context, box) {
        final per = box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 230 ? 1 : 2;
        return Column(spacing: 10, children: [
          for (var i = 0; i < keys.length; i += per)
            per == 1
                ? keys[i]
                : IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [Expanded(child: keys[i]), Expanded(child: keys[i + 1])]),
                  ),
        ]);
      });

  // ---- Today's log ---------------------------------------------------------

  Widget _logHead(BuildContext context) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          Text(tr('Today'), style: receiptHeading(context)),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (f, label) in [(DrawerFilter.all, tr('All')), (DrawerFilter.cash, tr('Cash')), (DrawerFilter.wastage, tr('Wastage'))])
              ChoicePill(key: ValueKey('log-${f.name}'), label: label, selected: _filter == f, onTap: () => setState(() => _filter = f)),
          ]),
        ],
      );

  Widget _log(BuildContext context, DrawerDay? day, EdgeInsets padding) {
    if (day == null) return const SliverToBoxAdapter();
    final rows = [for (final e in day.events) if (_filter.holds(e)) e];
    if (rows.isEmpty) {
      return SliverPadding(
        padding: padding.copyWith(top: 48, bottom: 48),
        sliver: SliverToBoxAdapter(
          child: Column(children: [
            Icon(_filter == DrawerFilter.wastage ? Icons.delete_outline_rounded : Icons.payments_outlined, size: 36, color: context.goMuted),
            const SizedBox(height: 10),
            Text(
              _filter == DrawerFilter.wastage ? tr('Nothing written off yet today') : tr('Nothing in or out yet today'),
              textAlign: TextAlign.center,
              style: receiptLetters(context).bodyLarge?.copyWith(color: context.goMuted),
            ),
          ]),
        ),
      );
    }
    return SliverPadding(
      padding: padding,
      sliver: DecoratedSliver(
        decoration: BoxDecoration(color: context.goCard, borderRadius: BorderRadius.circular(Tp.radius), border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
        sliver: SliverPadding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          sliver: SliverList.separated(
            itemCount: rows.length,
            separatorBuilder: (context, _) => Divider(height: 1, indent: 68, endIndent: 14, color: context.goLine),
            itemBuilder: (context, i) => _LogRow(
              rows[i],
              title: _name(rows[i].kind),
              terminal: _all && !day.local ? ref.read(tapProvider.notifier).labelOf(rows[i].terminal, label: rows[i].terminalLabel) : '',
            ),
          ),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({super.key, required this.icon, required this.label, this.detail = '', required this.onTap});
  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    return Semantics(
      button: true,
      child: Material(
        color: context.goCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius), side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(children: [
                Icon(icon, size: 24, color: context.goLimeInk),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700, height: 1.25)),
                    if (detail.isNotEmpty)
                      FittedBox(fit: BoxFit.scaleDown, child: Text(detail, style: t.bodySmall?.copyWith(fontSize: 13, color: context.goMuted))),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One movement: what, of what and why, who, how much and when.
class _LogRow extends StatelessWidget {
  const _LogRow(this.event, {required this.title, required this.terminal});
  final DrawerEvent event;
  final String title;

  /// Which till it was on, when that is to be said.
  final String terminal;

  static IconData _icon(DrawerKind k) => switch (k) {
        DrawerKind.noSale => Icons.lock_open_rounded,
        DrawerKind.paidIn => Icons.south_west_rounded,
        DrawerKind.paidOut => Icons.north_east_rounded,
        DrawerKind.refund => Icons.undo_rounded,
        DrawerKind.float => Icons.savings_outlined,
        DrawerKind.wastage => Icons.delete_outline_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final e = event;
    final t = receiptLetters(context);
    final muted = t.bodyMedium?.copyWith(color: context.goMuted);
    final detail = [
      for (final w in [e.what, e.reason, if (e.elsewhere) tr('Not cash'), e.staff, terminal])
        if (w.isNotEmpty) w,
    ].join(' · ');
    // A wastage's money is what the stock cost, and a card refund's went back
    // to the card: neither came out of the drawer.
    final amount = e.kind == DrawerKind.noSale || e.amountMinor == 0
        ? null
        : Text(
            '${e.kind == DrawerKind.paidIn ? '+' : ''}${money(e.signedMinor)}',
            style: t.bodyLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: Tp.tabular,
              color: e.out ? refundInk(context) : (e.kind == DrawerKind.wastage || e.elsewhere ? context.goMuted : null),
            ),
          );
    final time = Text(hhmm(e.at), style: muted?.copyWith(fontFeatures: Tp.tabular));
    // With large letters the money goes under the words, not beside them.
    final under = MediaQuery.textScalerOf(context).scale(1) > 1.4;
    return Padding(
      key: ValueKey('move-${e.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(color: context.goRaised, borderRadius: BorderRadius.circular(12)),
          child: Icon(_icon(e.kind), size: 22, color: e.out ? refundInk(context) : null),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
            if (detail.isNotEmpty) Text(detail, maxLines: under ? 4 : 2, overflow: TextOverflow.ellipsis, style: muted),
            if (under) Wrap(spacing: 12, children: [?amount, time]),
          ]),
        ),
        if (!under) ...[
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [?amount, time]),
        ],
      ]),
    );
  }
}
