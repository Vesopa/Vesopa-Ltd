/// Settings > Switch venue: another venue of the same Vesopa account, or a
/// venue's test venue, behind a manager's PIN (owner, 2026-12-23: "Choosing
/// the venue should be more easy using the Vesopa Go in the settings of the
/// same Vesopa account venues but should require managers pin").
///
/// The PIN is checked by the back office (vesopa_server/src/go_venues.js), not
/// against this device's staff list: in a test venue the list holds only
/// training accounts, and it still takes the real venue's manager to leave.
/// Nobody signs out of Vesopa and no browser opens. Another Vesopa account is
/// still the old way, at the bottom.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/l10n/tr.dart';

import '../../counter/ui/receipt_view.dart' show askManager;
import '../../data/api.dart';
import '../../data/models.dart' show TillPermission, VenueMode;
import '../../data/recent_venues.dart';
import '../../data/session.dart';
import '../theme.dart';

/// Open Switch venue, or say why this device cannot change venue just now.
Future<void> openSwitchVenue(BuildContext context, WidgetRef ref) async {
  final why = await ref.read(tapProvider.notifier).cannotMove();
  if (!context.mounted) return;
  if (why != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SwitchVenuePage()));
}

/// Before this device is signed out of its venue: a manager's PIN, then the
/// question, which says what becomes of the sales it could not send. The demo
/// is left with no question, and where no manager with a PIN is known (a venue
/// still being set up) there is none to ask for: nobody is locked in.
Future<bool> askToSignOut(BuildContext context, WidgetRef ref, {required String title, required String body, required String yes, bool managerAsked = false}) async {
  final s = ref.read(tapProvider);
  if (s.demo) return true;
  if (!managerAsked && s.staff.any((c) => c.pin.isNotEmpty && c.canApprove(TillPermission.isManager))) {
    if (await askManager(context, ref, why: title) == null || !context.mounted) return false;
  }
  final waiting = ref.read(tapProvider.notifier).sendWaiting();
  // Beside tills an open bill is on the venue's plan too. Elsewhere it is only here.
  final bills = s.venue?.mode == VenueMode.connected ? 0 : s.bills.values.where((b) => b.heldBy == null && b.lines.isNotEmpty).length;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => FutureBuilder<int>(
      future: waiting,
      builder: (c, left) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(body),
          if (bills > 0) ...[
            const SizedBox(height: 12),
            Text(tr('Unpaid bills on this device: {0}. They stay on it, and are back when it signs in to {1} again.', [bills, s.venue?.name ?? tr('this venue')])),
          ],
          if (left.connectionState != ConnectionState.done) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
          if ((left.data ?? 0) > 0) ...[
            const SizedBox(height: 12),
            Text(tr('Not sent to the back office yet: {0}. Nothing is lost: it stays on this device and goes when the device signs in to {1} again.', [left.data, s.venue?.name ?? tr('this venue')])),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: left.connectionState == ConnectionState.done ? () => Navigator.pop(c, true) : null, child: Text(yes)),
        ],
      ),
    ),
  );
  return ok == true;
}

class SwitchVenuePage extends ConsumerStatefulWidget {
  const SwitchVenuePage({super.key});
  @override
  ConsumerState<SwitchVenuePage> createState() => _SwitchVenuePageState();
}

class _SwitchVenuePageState extends ConsumerState<SwitchVenuePage> {
  final _pin = TextEditingController();
  bool _busy = false;
  String? _error;

  /// The venues, once a manager's PIN has opened them, and the server's
  /// five-minute pass to move to one.
  List<VenueChoice>? _venues;
  String _pass = '';

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _try(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on TapApiError catch (e) {
      if (!mounted) return;
      setState(() {
        // The back office has no such page yet: an older server.
        _error = e.status == 404 && e.body['error'] == null
            ? tr('The back office cannot do this yet. Use another Vesopa account below for now.')
            : e.message;
        // The pass ran out: the PIN again.
        if (e.status == 401) _venues = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlock() => _try(() async {
        final pin = _pin.text.trim();
        if (pin.isEmpty) return;
        _pin.clear();
        final r = await ref.read(apiProvider).venueUnlock(pin);
        if (!mounted) return;
        setState(() {
          _pass = '${r['pass'] ?? ''}';
          _venues = [
            for (final v in r['venues'] as List? ?? const [])
              if (v is Map) VenueChoice.fromJson(Map<String, dynamic>.from(v)),
          ];
        });
      });

  Future<void> _go(VenueChoice v, {required bool test}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(test ? tr('Go to the test venue?') : tr('Go to {0}?', [v.name])),
        content: Text(test
            ? tr('This device works in a copy of {0} until a manager switches it back. Nothing done there is real.', [v.name])
            : tr('Sales on this device will be real and count for {0}.', [v.name])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Switch'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _try(() async {
      final session = ref.read(tapProvider.notifier);
      final navigator = Navigator.of(context);
      final answer = await ref.read(apiProvider).venueSwitch(
            pass: _pass,
            venue: v.id,
            test: test,
            device: session.terminalName,
            deviceId: session.deviceId,
          );
      navigator.popUntil((r) => r.isFirst);
      await session.moved(answer);
    });
  }

  Future<void> _otherAccount() async {
    final name = ref.read(tapProvider).venue?.name ?? tr('this venue');
    final ok = await askToSignOut(
      context,
      ref,
      title: tr('Use another Vesopa account?'),
      body: tr('This device signs out of {0} and gives its licence back. Then sign in with the other account.', [name]),
      yes: tr('Sign out'),
      managerAsked: _venues != null, // to open the list
    );
    if (!ok || !mounted) return;
    RecentVenues.switchOnOpen = true;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await ref.read(tapProvider.notifier).forgetPhone();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final venues = _venues;
    final here = ref.watch(tapProvider.select((s) => s.venue?.name)) ?? '';
    return Scaffold(
      appBar: AppBar(title: Text(tr('Switch venue'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(padding: const EdgeInsets.all(20), children: [
              if (venues == null) ...[
                Text(here, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(tr('A manager\'s PIN opens the venues on this Vesopa account and their test venues.'),
                    style: t.bodyMedium?.copyWith(color: context.goMuted)),
                const SizedBox(height: 20),
                TextField(
                  key: const ValueKey('switch-venue-pin'),
                  controller: _pin,
                  autofocus: true,
                  enabled: !_busy,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
                  decoration: InputDecoration(labelText: tr('A manager\'s PIN')),
                  onSubmitted: (_) => _unlock(),
                ),
              ] else ...[
                Text(tr('Which venue is this device for?'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                for (final v in venues) _VenueCard(v, onPick: _busy ? null : (test) => _go(v, test: test)),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger)),
              ],
              if (_busy && venues != null) ...[
                const SizedBox(height: 16),
                Row(children: [
                  const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tr('Switching. A new test venue takes a minute to copy.'))),
                ]),
              ],
              if (venues == null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: _busy ? null : _unlock, child: Text(tr('Continue'))),
              ],
              const SizedBox(height: 28),
              TextButton(onPressed: _busy ? null : _otherAccount, child: Text(tr('Use another Vesopa account'))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One venue on the account, as POST /till/venues/unlock lists it.
@immutable
class VenueChoice {
  const VenueChoice({required this.id, required this.name, this.current = false, this.testReady = false, this.testCurrent = false});
  final int id;
  final String name;
  final bool current;

  /// Whether its test venue is made already; choosing it makes it if not.
  final bool testReady;
  final bool testCurrent;

  factory VenueChoice.fromJson(Map<String, dynamic> j) {
    final test = j['test'] is Map ? j['test'] as Map : const {};
    return VenueChoice(
      id: (j['id'] as num?)?.toInt() ?? 0,
      name: '${j['name'] ?? ''}',
      current: j['current'] == true,
      testReady: test['ready'] == true,
      testCurrent: test['current'] == true,
    );
  }
}

class _VenueCard extends StatelessWidget {
  const _VenueCard(this.v, {required this.onPick});
  final VenueChoice v;
  final void Function(bool test)? onPick;

  @override
  Widget build(BuildContext context) {
    Widget row({required bool test, required bool current, required IconData icon, required String title, String? subtitle}) => ListTile(
          key: ValueKey('venue-${v.id}${test ? '-test' : ''}'),
          leading: Icon(icon, color: test ? Tp.amber : context.goLimeInk),
          title: Text(title, style: TextStyle(fontWeight: test ? FontWeight.w500 : FontWeight.w700)),
          subtitle: current ? Text(tr('This device is here now')) : (subtitle == null ? null : Text(subtitle)),
          trailing: Icon(current ? Icons.check_circle_rounded : Icons.chevron_right_rounded, color: current ? Tp.green : null),
          onTap: current || onPick == null ? null : () => onPick!(test),
        );
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        row(test: false, current: v.current, icon: Icons.storefront_rounded, title: v.name),
        const Divider(height: 1),
        row(
          test: true,
          current: v.testCurrent,
          icon: Icons.school_rounded,
          title: tr('Test venue'),
          subtitle: v.testReady ? tr('For training. Nothing done there is real.') : tr('For training. Made the first time you choose it.'),
        ),
      ]),
    );
  }
}

/// Across the top of every page while this device is in a test venue: nobody
/// may take a real customer's money in one, or think practice takings real.
class TestVenueFrame extends ConsumerWidget {
  const TestVenueFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final test = ref.watch(tapProvider.select((s) => s.venue?.test ?? false));
    if (!test) return child;
    return Column(children: [
      Material(
        color: Tp.amber,
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Text(
                tr('TEST VENUE: nothing here is real'),
                key: const ValueKey('test-venue-strip'),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Tp.ink, fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ),
      Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
    ]);
  }
}

/// On the PIN pad of a test venue, before anything is typed: the PINs that
/// work there (only training accounts do), where "1 to 8 digits" is elsewhere.
class PinHint extends ConsumerWidget {
  const PinHint({super.key, this.style});
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(tapProvider);
    final test = (s.venue?.test ?? false) && s.staff.isNotEmpty;
    final pins = [for (final c in s.staff.take(3)) '${c.name} ${c.pin}'].join(' · ');
    return SizedBox(
      height: 32,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            test ? tr('Training PINs: {0}', [pins]) : tr('1 to 8 digits'),
            style: test ? style?.copyWith(color: Tp.amber, fontSize: 15, fontWeight: FontWeight.w600) : style,
          ),
        ),
      ),
    );
  }
}

/// Under the PIN pad of a test venue: the way back to work.
class TestVenueExit extends ConsumerWidget {
  const TestVenueExit({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(tapProvider.select((s) => s.venue?.test ?? false)))) return const SizedBox.shrink();
    return TextButton(onPressed: () => openSwitchVenue(context, ref), child: Text(tr('Switch venue')));
  }
}
