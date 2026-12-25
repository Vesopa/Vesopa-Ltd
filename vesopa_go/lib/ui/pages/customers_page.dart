/// Customers, as the till's Customer key: search by name, phone, email or
/// card; add one (into the venue's loyalty scheme); change their name, phone
/// or email; and put them on the sale, which brings their loyalty points and
/// discount with them (`/till/customers`, as vesopa_epos customer_repository).
///
/// Drawn 2026-12-24: a list with the chosen person beside it on an iPad, and
/// a page of their own on a phone (customer_view.dart).
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../counter/data/lite_state.dart';
import '../../data/api.dart';
import '../../data/connection.dart';
import '../../data/customer.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../nfc/card_read_sheet.dart';
import '../theme.dart';
import 'customer_form.dart';
import 'customer_view.dart';
import 'member_sheet.dart';
import 'package:vesopa_go/l10n/tr.dart';

export '../../data/customer.dart' show GoCustomer;

class CustomersPage extends ConsumerStatefulWidget {
  const CustomersPage({super.key, this.billId});

  /// The sale to put the customer on; the current counter sale when null.
  final String? billId;
  @override
  ConsumerState<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends ConsumerState<CustomersPage> {
  final _q = TextEditingController();
  Timer? _debounce;
  CustomerShow _show = CustomerShow.all;

  /// Everybody the back office last answered with, before the filter.
  List<GoCustomer> _found = const [];
  bool _busy = false;
  String? _error;

  /// The person beside the list, on a wide screen.
  String? _chosen;
  int _asked = 0;
  bool _adding = false;

  /// As many as the back office answers at once (server.js, LIMIT 50).
  static const _most = 50;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  List<GoCustomer> get _shown => [for (final c in _found) if (_show.holds(c)) c];

  Future<void> _search() async {
    if (ref.read(tapProvider).demo) {
      setState(() => _found = const [
            GoCustomer(id: 'demo-1', name: 'Rhys Morgan', phone: '07700 900123', memberNumber: 'VK1001', points: 240, schemeName: 'Vesopa Kitchen Rewards'),
          ]);
      return;
    }
    // The answer to the last question asked is the one shown, however the
    // answers arrive.
    final ask = ++_asked;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final rows = await ref.read(apiProvider).customers(_q.text, show: _show.wire);
      if (mounted && ask == _asked) setState(() => _found = [for (final r in rows) GoCustomer.fromJson(Map<String, dynamic>.from(r as Map))]);
    } on TapApiError catch (e) {
      if (mounted && ask == _asked) setState(() => _error = e.message);
    } catch (e) {
      // A row Go could not read says so, rather than "Nobody matches".
      if (mounted && ask == _asked) setState(() => _error = tr('Could not read the customers ({0}).', [e]));
    } finally {
      if (mounted && ask == _asked) setState(() => _busy = false);
    }
  }

  void _typed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _search);
    setState(() {}); // the clear key comes and goes with the words
  }

  /// The filter: who is here already at once, then everybody it holds.
  void _filter(CustomerShow show) {
    if (show == _show) return;
    _debounce?.cancel();
    setState(() => _show = show);
    _search();
  }

  /// A member's card tapped, or the code on it or in their app scanned.
  /// Found: straight onto the sale. Not found: searched for, so the clerk
  /// sees why.
  Future<void> _scanCard() async {
    final code = await readCard(context, title: tr('Whose card is it?'), names: true);
    if (code == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!ref.read(tapProvider).demo) {
      try {
        final member = await ref.read(apiProvider).member(code);
        if (!mounted) return;
        final billId = widget.billId ?? ref.read(currentSaleProvider.notifier).ensure();
        ref.read(tapProvider.notifier).setMember(billId, member);
        Navigator.of(context).maybePop();
        messenger.showSnackBar(SnackBar(content: Text(tr('{0} is on the sale', [member.name]))));
        return;
      } on TapApiError catch (_) {
        // Not a member number: look for it as a name, phone or card instead.
      }
    }
    if (!mounted) return;
    _q.text = code;
    _show = CustomerShow.all;
    await _search();
  }

  /// Whose card is it, or what is left on a gift card: nobody goes on the sale
  /// unless the clerk puts them there.
  Future<void> _checkCard() async {
    final added = await MemberSheet.open(context, billId: widget.billId);
    if (added == true && mounted) Navigator.of(context).maybePop();
  }

  /// Onto the sale, with their loyalty account (points, discount) as the till
  /// does. [person] is their own page on a phone, closed with this one.
  Future<void> _attach(GoCustomer c, {Route<void>? person}) async {
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (c.expired) {
      messenger.showSnackBar(SnackBar(content: Text(tr('{0}\'s membership has run out. Renew it before they use it.', [c.name]))));
      return;
    }
    if (!c.hasCard) {
      messenger.showSnackBar(SnackBar(content: Text(tr('{0} has no loyalty card yet.', [c.name]))));
      return;
    }
    if (_adding) return; // pressed twice while the back office answers
    _adding = true;
    final billId = widget.billId ?? ref.read(currentSaleProvider.notifier).ensure();
    try {
      final member = ref.read(tapProvider).demo
          ? Member(id: c.id, name: c.name, number: c.number!, pointsBalance: c.points.toDouble())
          : await ref.read(apiProvider).member(c.lookup);
      ref.read(tapProvider.notifier).setMember(billId, member);
      if (mounted) {
        final navigator = Navigator.of(context);
        if (person != null && person.isCurrent) navigator.pop();
        navigator.maybePop();
        messenger.showSnackBar(SnackBar(content: Text(tr('{0} is on the sale · {1} points', [c.name, c.points]))));
      }
    } on TapApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      _adding = false;
    }
  }

  /// New, or a change to [c]. Answers them as they now are, once saved.
  Future<GoCustomer?> _editor({GoCustomer? c}) async {
    final messenger = ScaffoldMessenger.of(context);
    final demo = ref.read(tapProvider).demo;
    final api = ref.read(apiProvider);
    String? added;
    final saved = await askCustomerDetails(context, customer: c, save: (d) async {
      if (demo) return null;
      try {
        if (c == null) {
          added = '${(await api.createCustomer(name: d.name, phone: d.phone, email: d.email, marketing: d.marketing))['id'] ?? ''}';
        } else {
          await api.updateCustomer(c.id, name: d.name, phone: d.phone, email: d.email);
        }
        return null;
      } on TapApiError catch (e) {
        return e.message;
      }
    });
    if (saved == null || !mounted) return null;
    if (demo) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Demo: customers are not saved'))));
      return null;
    }
    if (c == null) {
      _q.text = saved.name;
      _show = CustomerShow.all; // they may have no card yet, or be anybody
      _chosen = added;
    }
    await _search();
    if (c == null) return null;
    return _found.where((f) => f.id == c.id).firstOrNull ?? c.withDetails(name: saved.name, phone: saved.phone, email: saved.email);
  }

  Future<GoVisits?> _visitsOf(GoCustomer c) async {
    final j = await ref.read(apiProvider).customerVisits(c.id);
    return j == null ? null : GoVisits.fromJson(j);
  }

  /// A phone: their own page.
  void _openPerson(GoCustomer c) {
    FocusScope.of(context).unfocus();
    final demo = ref.read(tapProvider).demo;
    late final MaterialPageRoute<void> route;
    route = MaterialPageRoute<void>(
      builder: (_) => _PersonPage(
        customer: c,
        venue: ref.read(tapProvider).venue?.name ?? '',
        visits: demo ? null : () => _visitsOf(c),
        sendCard: demo ? null : (now) => ref.read(apiProvider).sendCustomerCard(now.id),
        onEdit: (now) => _editor(c: now),
        onAdd: (now) => _attach(now, person: route),
      ),
    );
    Navigator.of(context).push(route);
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_error != null) _search();
    });
    return LayoutBuilder(builder: (context, box) {
      final letters = MediaQuery.textScalerOf(context).scale(1);
      final wide = box.maxWidth >= 720 && box.maxWidth / letters >= 560;
      final shown = _shown;
      final chosen = shown.where((c) => c.id == _chosen).firstOrNull ?? shown.firstOrNull;
      // The key along the foot gives way to one beside the search when there
      // is no height for it: a phone on its side, or the keyboard up.
      final foot = !wide && box.maxHeight >= 440;
      final width = (box.maxWidth * 0.35 * max(1.0, letters * 0.85)).clamp(340.0, 412.0);
      final list = _list(shown, wide: wide, tight: wide && width < 390, chosen: wide ? chosen : null, scanBeside: !foot);
      return CustomerType(child: Scaffold(
        // Under Go's own bar, or a page of its own from a bill. The name is
        // the heading, large, as drawn.
        appBar: widget.billId == null ? null : AppBar(),
        bottomNavigationBar: foot ? _FootKey(icon: Icons.qr_code_scanner_rounded, label: tr('Scan their code'), onPressed: _scanCard, keyName: 'customers-scan') : null,
        // Clear of the notch when a phone is on its side.
        body: SafeArea(
          top: false,
          bottom: false,
          child: !wide
              ? list
              : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(width: width, child: list),
                  VerticalDivider(width: 1, thickness: 1, color: context.goLine),
                  Expanded(child: ColoredBox(color: context.goDark ? context.goDeep : context.goRaised, child: _beside(chosen))),
                ]),
        ),
      ));
    });
  }

  Widget _beside(GoCustomer? c) {
    if (c == null) {
      if (_busy) return const SizedBox.shrink();
      return Center(child: Icon(Icons.people_alt_outlined, size: 72, color: context.goMuted.withValues(alpha: 0.4)));
    }
    final s = ref.watch(tapProvider);
    return SingleChildScrollView(
      key: ValueKey('person-${c.id}'),
      padding: EdgeInsets.fromLTRB(28, 26, 28, 24 + footInset(context)),
      child: CustomerView(
        customer: c,
        venue: s.venue?.name ?? '',
        visits: s.demo ? null : () => _visitsOf(c),
        sendCard: s.demo ? null : () => ref.read(apiProvider).sendCustomerCard(c.id),
        onEdit: () => _editor(c: c),
        onAdd: () => _attach(c),
      ),
    );
  }

  Widget _list(List<GoCustomer> shown, {required bool wide, required bool tight, required GoCustomer? chosen, required bool scanBeside}) {
    final surface = Theme.of(context).colorScheme.surface;
    final side = wide ? 18.0 : 16.0;
    final quiet = TextStyle(fontSize: 15, color: context.goMuted);
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, wide ? 20 : 12, side, 4),
            child: Row(children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(tr('Customers'), style: TextStyle(fontSize: wide ? 28 : 30, height: 1.2, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const ValueKey('customers-new'),
                style: softButton(context, height: 48),
                onPressed: () => _editor(),
                icon: const Icon(Icons.add_rounded),
                label: Text(tr('New')),
              ),
            ]),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, 8, side, 0),
            child: OutlinedButton.icon(
              key: const ValueKey('customers-check'),
              style: softButton(context, height: 48),
              onPressed: _checkCard,
              icon: const Icon(Icons.card_membership_rounded),
              label: Text(tr('Check a card')),
            ),
          ),
        ),
        // The search stays where it is while the list goes under it.
        PinnedHeaderSliver(
          child: ColoredBox(
            color: surface,
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 8, side, 8),
              child: Row(children: [
                Expanded(child: _searchBox()),
                if (scanBeside) ...[
                  const SizedBox(width: 8),
                  IconButton.filled(
                    key: const ValueKey('customers-scan'),
                    tooltip: tr('Scan their code'),
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(52),
                      backgroundColor: Tp.lime,
                      foregroundColor: Tp.onLime,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _scanCard,
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                  ),
                ],
              ]),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, 4, side, 10),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (show, label) in [
                (CustomerShow.all, tr('All')),
                (CustomerShow.members, tr('Members')),
                (CustomerShow.noCard, tr('No card')),
                (CustomerShow.ended, tr('Ended')),
              ])
                _ShowKey(key: ValueKey('customers-show-${show.name}'), label: label, on: _show == show, tight: tight, onTap: () => _filter(show)),
            ]),
          ),
        ),
        if (_error != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 4, side, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_error!, style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.error)),
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero, foregroundColor: context.goLimeInk),
                  onPressed: _search,
                  child: Text(tr('Try again')),
                ),
              ]),
            ),
          ),
        if (shown.isEmpty && !_busy && _error == null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 32, side, 32),
              child: Text(
                _q.text.trim().isNotEmpty ? tr('Nobody matches') : (_show == CustomerShow.all ? tr('No customers yet. Add the first with New.') : tr('Nobody here')),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: wide ? 12 : 8),
          sliver: SliverList.separated(
            itemCount: shown.length,
            separatorBuilder: (_, _) => const SizedBox(height: 2),
            itemBuilder: (_, i) {
              final c = shown[i];
              return _CustomerRow(
                key: ValueKey('customer-${c.id}'),
                customer: c,
                chosen: c.id == chosen?.id,
                onTap: () => wide ? setState(() => _chosen = c.id) : _openPerson(c),
              );
            },
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, 12, side, 16 + (scanBeside ? footInset(context) : 0)),
            // More than the back office answers at once: say so.
            child: _found.length < _most ? null : Text(tr('The first {0} by name. Search for anybody else.', [_most]), textAlign: TextAlign.center, style: quiet),
          ),
        ),
      ],
    );
  }

  Widget _searchBox() => TextField(
        key: const ValueKey('customers-search'),
        controller: _q,
        onChanged: _typed,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) {
          _debounce?.cancel();
          _search();
        },
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_rounded),
          hintText: tr('Name, mobile, email or card'),
          hintMaxLines: 1,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          suffixIcon: _busy
              ? const Padding(padding: EdgeInsets.all(16), child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)))
              : _q.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: tr('Clear'),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _q.clear();
                        _debounce?.cancel();
                        _search();
                      },
                    ),
        ),
      );
}

/// A filter: dark while it is on.
class _ShowKey extends StatelessWidget {
  const _ShowKey({super.key, required this.label, required this.on, required this.onTap, this.tight = false});

  /// All four on one line beside somebody on an upright iPad.
  final bool tight;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? scheme.onSurface : context.goCard,
        shape: StadiumBorder(side: BorderSide(color: on ? scheme.onSurface : context.goLine, width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: EdgeInsets.symmetric(horizontal: tight ? 11 : 15, vertical: 8),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: on ? scheme.surface : scheme.onSurface)),
            ),
          ),
        ),
      ),
    );
  }
}

/// One customer: who they are and the number to know them by, with their
/// points, or why they cannot go on a sale.
class _CustomerRow extends StatelessWidget {
  const _CustomerRow({super.key, required this.customer, required this.chosen, required this.onTap});
  final GoCustomer customer;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = customer;
    final line = [
      c.number ?? tr('No card yet'),
      if (c.phone != null) c.phone! else if (c.email != null) c.email!,
    ].join(' · ');
    final Widget? end = CustomerLabel.needed(c)
        ? CustomerLabel(customer: c)
        : (c.schemeName == null && c.points == 0)
            ? null
            : Text.rich(
                TextSpan(children: [
                  TextSpan(text: '${grouped(c.points)}\n', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: Tp.tabular)),
                  TextSpan(text: tr('points'), style: TextStyle(fontSize: 13, color: context.goMuted)),
                ]),
                textAlign: TextAlign.end,
              );
    return LayoutBuilder(builder: (context, box) {
      // Large letters on a small phone: the end goes underneath, so the name
      // is never squeezed.
      final under = box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 250;
      final words = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(c.name, maxLines: under ? 2 : 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        Text(line, maxLines: under ? 2 : 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: context.goMuted)),
        if (under && end != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: CustomerLabel.needed(c) ? end : Text(tr('{0} points', [grouped(c.points)]), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
      ]);
      return Semantics(
        button: true,
        selected: chosen,
        child: Material(
          color: chosen ? Tp.lime.withValues(alpha: context.goDark ? 0.18 : 0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                CustomerFace(customer: c),
                const SizedBox(width: 13),
                Expanded(child: words),
                if (!under && end != null) ...[const SizedBox(width: 10), end],
              ]),
            ),
          ),
        ),
      );
    });
  }
}

/// The one thing to press, along the foot of a phone.
class _FootKey extends StatelessWidget {
  const _FootKey({required this.icon, required this.label, required this.onPressed, required this.keyName});
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final String keyName;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: context.goCard, border: Border(top: BorderSide(color: context.goLine))),
        padding: EdgeInsets.fromLTRB(16, 12, 16, max(12, footInset(context))),
        child: FilledButton.icon(
          key: ValueKey(keyName),
          style: limeButton(height: 58),
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label, textAlign: TextAlign.center),
        ),
      );
}

/// One customer on a phone: back, Edit, everything about them, and Add to sale.
class _PersonPage extends StatefulWidget {
  const _PersonPage({required this.customer, required this.venue, required this.visits, required this.sendCard, required this.onEdit, required this.onAdd});
  final GoCustomer customer;
  final String venue;
  final Future<GoVisits?> Function()? visits;
  final Future<void> Function(GoCustomer)? sendCard;

  /// Answers them as they now are, or null when nothing was changed.
  final Future<GoCustomer?> Function(GoCustomer) onEdit;
  final void Function(GoCustomer) onAdd;

  @override
  State<_PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<_PersonPage> {
  late GoCustomer _c = widget.customer;

  Future<void> _edit() async {
    final now = await widget.onEdit(_c);
    if (now != null && mounted) setState(() => _c = now);
  }

  @override
  Widget build(BuildContext context) => CustomerType(child: Scaffold(
        appBar: AppBar(actions: [
          TextButton(
            key: const ValueKey('customer-edit'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            onPressed: _edit,
            child: Text(tr('Edit')),
          ),
        ]),
        bottomNavigationBar: _FootKey(icon: Icons.add_rounded, label: tr('Add to sale'), onPressed: () => widget.onAdd(_c), keyName: 'customer-add'),
        body: SafeArea(
          top: false,
          bottom: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: CustomerView(customer: _c, venue: widget.venue, visits: widget.visits, sendCard: widget.sendCard == null ? null : () => widget.sendCard!(_c)),
              ),
            ),
          ),
        ),
      ));
}
