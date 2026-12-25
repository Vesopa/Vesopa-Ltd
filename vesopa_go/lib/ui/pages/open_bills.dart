/// Open bills (owner's design, 2026-12-25): every bill still to be paid, on
/// this device and on the tills, with the chosen one beside the list on an iPad
/// and on its own page on a phone, as the receipts are (sales_page.dart).
///
/// Bills left from an earlier day are gathered at the end with their day, so
/// they are plain to see and can be closed.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../counter/data/lite_state.dart';
import '../../counter/data/receipts.dart' show moneyLong, sameDay;
import '../../counter/ui/receipt_bits.dart';
import '../../counter/ui/receipt_page.dart' show itemsWords;
import '../../counter/ui/receipt_view.dart' show ddmmyy, hhmm;
import '../../data/models.dart';
import '../../data/session.dart';
import '../theme.dart';
import 'bill.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// What the venue's shared list says of a bill that this device's own copy
/// does not: when it was opened, and what a till has already taken for it.
typedef BillFacts = ({DateTime? opened, int paidMinor});

/// Read from the shared list as the tills write it. The first item's time is
/// when the bill was opened; nothing is made up for a bill that does not say.
Map<String, BillFacts> billFacts(Map<String, dynamic> feed) {
  final out = <String, BillFacts>{};
  for (final row in feed['bills'] as List? ?? const []) {
    if (row is! Map || row['payload'] is! Map) continue;
    final p = row['payload'] as Map;
    DateTime? opened;
    for (final at in [p['opened_at'], for (final l in p['lines'] as List? ?? const []) (l as Map)['added_at']]) {
      final t = DateTime.tryParse('${at ?? ''}')?.toLocal();
      if (t != null && (opened == null || t.isBefore(opened))) opened = t;
    }
    out['${row['id']}'] = (
      opened: opened,
      paidMinor: [for (final x in p['payments'] as List? ?? const []) ((x as Map)['amount_minor'] as num?)?.toInt() ?? 0].fold(0, (a, b) => a + b),
    );
  }
  return out;
}

/// When each bill was first seen to be opened. A bill taken over here is shared
/// again without its times, and would lose its age, and its place among those
/// left from earlier days.
final _firstSeen = Provider<Map<String, DateTime>>((_) => {});

/// Asked only while a bill here does not say when it was opened, and never in
/// the demo. Asked again when another device changes its bill, as that is how
/// it says that part of it has been paid. With no connection the page is the
/// same, without the times.
final billFactsProvider = FutureProvider.autoDispose<Map<String, BillFacts>>((ref) async {
  final asked = ref.watch(tapProvider.select((s) {
    if (s.demo || s.venue?.mode == VenueMode.standalone) return '';
    // Each copy that comes in from another device is a new object.
    return ([for (final b in s.bills.values) if (b.openedAt == null) b.heldBy == null ? b.id : '${b.id}/${identityHashCode(b)}']..sort()).join(',');
  }));
  if (asked.isEmpty) return const {};
  final seen = ref.read(_firstSeen);
  final facts = billFacts(await ref.read(apiProvider).openBills());
  for (final MapEntry(key: id, value: f) in facts.entries) {
    final at = f.opened;
    if (at != null && (seen[id]?.isAfter(at) ?? true)) seen[id] = at;
  }
  return {for (final MapEntry(key: id, value: f) in facts.entries) id: (opened: seen[id], paidMinor: f.paidMinor)};
}, retry: (_, _) => null);

/// When [b] was opened, or null when nobody knows.
DateTime? openedAtOf(Bill b, Map<String, BillFacts> facts) => (b.openedAt ?? facts[b.id]?.opened)?.toLocal();

/// Paid so far, with what a till took before this device has the bill.
int paidOf(Bill b, Map<String, BillFacts> facts) => b.tenders.isNotEmpty ? b.paidMinor : (facts[b.id]?.paidMinor ?? 0);
int dueOf(Bill b, Map<String, BillFacts> facts) => b.totalMinor - paidOf(b, facts);

/// Left from an earlier day. A bar's bill opened at 23:50 is not old at 00:10.
bool leftOver(DateTime? opened, DateTime now) => opened != null && !sameDay(opened, now) && now.difference(opened) > const Duration(hours: 6);

/// How long it has been open: "42 min", "2 h 5 min".
String openFor(DateTime opened, DateTime now) {
  final m = now.difference(opened).inMinutes;
  if (m < 1) return tr('Just now');
  if (m < 60) return tr('{0} min', [m]);
  return m % 60 == 0 ? tr('{0} h', [m ~/ 60]) : tr('{0} h {1} min', [m ~/ 60, m % 60]);
}

String dayWords(DateTime d, DateTime now) => sameDay(d, now)
    ? tr('Today')
    : sameDay(d, DateTime(now.year, now.month, now.day - 1))
        ? tr('Yesterday')
        : ddmmyy(d);

/// Another device by a short name: "iPhone (Vesopa Go) 3F2A" is "iPhone 3F2A".
String shortTerminal(String name) => name.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();

/// A table, or else a tab (a named sale, or the counter's).
bool isTableBill(Bill b) => b.tableId != null || b.tableNumber != null;

/// Its name to read: a counter sale is "Sale" and a till's is "Tab", which the
/// member on it says better.
String billTitle(Bill b) => const {'Sale', 'Tab', ''}.contains(b.name) ? (b.member?.name ?? tr(b.name.isEmpty ? 'Tab' : b.name)) : b.name;

/// "6 items" stays together where a line ends.
String whole(String words) => words.replaceAll(' ', '\u00A0');

int itemsOf(Bill b) => b.lines.fold(0, (n, l) => n + l.quantity);

/// A counter sale with nothing on it is not a bill anybody has to pay.
List<Bill> openBillsOf(TapState s) => [for (final b in s.bills.values) if (isTableBill(b) || b.lines.isNotEmpty || b.tenders.isNotEmpty) b];

enum BillFilter { all, tables, tabs, mine }

enum BillSort {
  longest,
  newest,
  amount,
  table;

  String get label => switch (this) {
        longest => tr('Longest open'),
        newest => tr('Newest'),
        amount => tr('Amount'),
        table => tr('Table'),
      };
}

/// The bills for [filter] and what was typed ("table 4", "ann", "24.60"), in
/// the order asked for: today's, then those left from earlier days.
({List<Bill> now, List<Bill> old}) findBills(
  List<Bill> all, {
  BillFilter filter = BillFilter.all,
  String query = '',
  BillSort sort = BillSort.longest,
  Clerk? me,
  Map<String, BillFacts> facts = const {},
  required DateTime at,
}) {
  final q = query.trim().toLowerCase().replaceAll(RegExp(r'[£৳,]'), '');
  bool word(String v) => ' ${v.toLowerCase()}'.contains(' $q');
  bool matches(Bill b) {
    if (q.isEmpty || word(b.name) || word(billTitle(b)) || word(b.member?.name ?? '') || word(b.clerk) || '${b.tableNumber}' == q) return true;
    final amount = (dueOf(b, facts) / 100).toStringAsFixed(2);
    return q.contains('.') ? amount.startsWith(q) : amount.split('.').first == q;
  }

  final rows = [
    for (final b in all)
      if (switch (filter) {
            BillFilter.all => true,
            BillFilter.tables => isTableBill(b),
            BillFilter.tabs => !isTableBill(b),
            BillFilter.mine => me != null && (b.staffId == me.id || (b.staffId == null && b.clerk == me.name)),
          } &&
          matches(b))
        b,
  ];
  // A bill that does not say when it was opened goes after those that do.
  int byAge(Bill a, Bill b, int way) {
    final (x, y) = (openedAtOf(a, facts), openedAtOf(b, facts));
    if (x == null || y == null) return x == y ? a.name.compareTo(b.name) : (x == null ? 1 : -1);
    return x.compareTo(y) * way;
  }

  rows.sort((a, b) => switch (sort) {
        BillSort.longest => byAge(a, b, 1),
        BillSort.newest => byAge(a, b, -1),
        BillSort.amount => dueOf(b, facts).compareTo(dueOf(a, facts)),
        BillSort.table => isTableBill(a) != isTableBill(b)
            ? (isTableBill(a) ? -1 : 1)
            : (a.tableNumber ?? 9999) != (b.tableNumber ?? 9999)
                ? (a.tableNumber ?? 9999).compareTo(b.tableNumber ?? 9999)
                : a.name.compareTo(b.name),
      });
  bool old(Bill b) => leftOver(openedAtOf(b, facts), at);
  return (now: [for (final b in rows) if (!old(b)) b], old: [for (final b in rows) if (old(b)) b]);
}

/// Amber to read: the app's own amber is made for fills and is too pale for
/// words on a light ground.
Color amberInk(BuildContext context) => context.goDark ? Tp.amber : const Color(0xFF8A5A00);

/// The table's number, or a tab's icon.
class BillTile extends StatelessWidget {
  const BillTile({super.key, required this.bill, this.size = 42, this.ground});
  final Bill bill;
  final double size;
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final number = bill.tableNumber?.toString() ?? (isTableBill(bill) ? RegExp(r'\d+').firstMatch(bill.name)?.group(0) : null);
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(5),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: ground ?? context.goRaised, borderRadius: BorderRadius.circular(size * 0.29)),
      child: number == null
          ? Icon(isTableBill(bill) ? Icons.table_restaurant_rounded : Icons.receipt_long_rounded, size: size * 0.52)
          // The name beside it says it: read out, the number would be noise.
          : ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(number, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: size * 0.43, fontWeight: FontWeight.w800, fontFeatures: Tp.tabular)),
              ),
            ),
    );
  }
}

class OpenBills extends ConsumerStatefulWidget {
  const OpenBills({super.key});

  @override
  ConsumerState<OpenBills> createState() => _OpenBillsState();
}

class _OpenBillsState extends ConsumerState<OpenBills> {
  final _search = TextEditingController();
  BillFilter _filter = BillFilter.all;
  BillSort _sort = BillSort.longest;

  /// The bill beside the list on an iPad: the first, until one is chosen.
  String? _chosen;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    // How long each has been open moves on by itself.
    _again = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _again?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _open(Bill b, {required bool beside}) {
    if (beside) {
      setState(() => _chosen = b.id);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BillPage(billId: b.id)));
  }

  Future<void> _refresh() async {
    await ref.read(tapProvider.notifier).pullBills();
    ref.invalidate(billFactsProvider);
  }

  /// The bill beside the list. It stays put while other bills come, go and
  /// change places: Take payment must never be another table's by the time it
  /// is pressed. One paid or taken away says so until another is chosen.
  String? _beside(List<Bill> all, List<Bill> rows, {required bool settled}) {
    final id = _chosen;
    if (id != null && (rows.any((b) => b.id == id) || !all.any((b) => b.id == id))) return id;
    final first = rows.firstOrNull?.id;
    if (settled && first != null) _chosen = first;
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final all = openBillsOf(ref.watch(tapProvider));
    final me = ref.watch(tapProvider.select((s) => s.clerk));
    final shared = ref.watch(billFactsProvider);
    final facts = shared.value ?? const <String, BillFacts>{};
    final now = DateTime.now();
    final found = findBills(all, filter: _filter, query: _search.text, sort: _sort, me: me, facts: facts, at: now);
    final rows = [...found.now, ...found.old];
    if (all.isEmpty) {
      _chosen = null;
      return _none(context);
    }

    return LayoutBuilder(builder: (context, box) {
      // As the receipts: an iPad, either way up; a phone lying down has no height.
      final beside = box.maxWidth >= 700 && box.maxHeight >= 440;
      // Their times change the order, so the first is not settled until then.
      final chosen = beside ? _beside(all, rows, settled: shared.hasValue || shared.hasError) : null;
      final list = _list(context, all, found, facts, now, chosen: chosen, beside: beside, box: box);
      if (!beside) return list;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: (box.maxWidth * 0.35).clamp(330.0, 412.0), child: list),
        VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).colorScheme.outlineVariant),
        Expanded(
          child: ColoredBox(
            color: context.goDark ? context.goDeep : context.goRaised,
            child: chosen == null ? const SizedBox.expand() : BillView(key: ValueKey('pane-$chosen'), billId: chosen),
          ),
        ),
      ]);
    });
  }

  Widget _none(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: context.goRaised, shape: BoxShape.circle),
              child: Icon(Icons.receipt_long_rounded, size: 34, color: context.goMuted),
            ),
            const SizedBox(height: 16),
            Text(tr('No open bills'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Text(tr('Tables and tabs still to be paid are listed here.'), textAlign: TextAlign.center, style: receiptLetters(context).bodyLarge?.copyWith(color: context.goMuted)),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const ValueKey('bills-start'),
              onPressed: () => ref.read(shellPageProvider.notifier).go(0),
              icon: const Icon(Icons.add_rounded),
              label: Text(tr('Start a sale')),
            ),
          ]),
        ),
      );

  Widget _list(BuildContext context, List<Bill> all, ({List<Bill> now, List<Bill> old}) found, Map<String, BillFacts> facts, DateTime now,
      {required String? chosen, required bool beside, required BoxConstraints box}) {
    final letters = MediaQuery.textScalerOf(context).scale(1);
    // A phone lying down: the title, the search and the order on one line.
    final low = box.maxHeight < 440 && box.maxWidth >= 560;
    final title = Text(tr('Open bills'), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 28));
    final head = [
      if (low && letters <= 1.3)
        Row(children: [title, const SizedBox(width: 16), Expanded(child: _searchField(context)), const SizedBox(width: 12), _sortKey(context)])
      else ...[
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 8, children: [title, _sortKey(context)]),
        const SizedBox(height: 14),
        _searchField(context),
      ],
      const SizedBox(height: 14),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (f, label) in [
          (BillFilter.all, tr('All')),
          (BillFilter.tables, tr('Tables')),
          (BillFilter.tabs, tr('Tabs')),
          (BillFilter.mine, tr('Mine')),
        ])
          ChoicePill(key: ValueKey('bills-${f.name}'), label: label, selected: _filter == f, onTap: () => setState(() => _filter = f)),
      ]),
      const SizedBox(height: 14),
      _figures(context, [...found.now, ...found.old], facts),
      const SizedBox(height: 10),
    ];
    final stays = box.maxHeight >= 620 && letters <= 1.3;
    Widget row(Bill b, {bool old = false}) => _Row(
          bill: b,
          facts: facts,
          now: now,
          old: old,
          chosen: b.id == chosen,
          onTap: () => _open(b, beside: beside),
        );
    final body = [
      if (found.now.isEmpty && found.old.isEmpty)
        Padding(padding: const EdgeInsets.all(32), child: Text(tr('No bill like that'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium)),
      for (final b in found.now) row(b),
      if (found.old.isNotEmpty) _oldHeading(context, found.old, facts),
      for (final b in found.old) row(b, old: true),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (stays) Padding(padding: const EdgeInsets.fromLTRB(18, 14, 18, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: head)),
      Expanded(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            key: const ValueKey('open-bills'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(12, stays ? 0 : 14, 12, 16),
            children: [
              if (!stays) Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: head)),
              ...body,
            ],
          ),
        ),
      ),
    ]);
  }

  Widget _oldHeading(BuildContext context, List<Bill> old, Map<String, BillFacts> facts) {
    final ink = amberInk(context);
    final t = receiptLetters(context).bodyLarge?.copyWith(fontWeight: FontWeight.w700, color: ink);
    return Padding(
      key: const ValueKey('bills-old'),
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 8),
      child: Row(children: [
        Icon(Icons.history_rounded, size: 20, color: ink),
        const SizedBox(width: 8),
        Expanded(child: Text(tr('Left from earlier days'), style: t)),
        const SizedBox(width: 10),
        Text('${old.length}', style: t?.copyWith(fontFeatures: Tp.tabular)),
      ]),
    );
  }

  Widget _sortKey(BuildContext context) => MenuAnchor(
        menuChildren: [
          for (final s in BillSort.values)
            MenuItemButton(
              key: ValueKey('sort-${s.name}'),
              style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(190, 48))),
              trailingIcon: s == _sort ? const Icon(Icons.check_rounded) : null,
              onPressed: () => setState(() => _sort = s),
              child: Text(s.label),
            ),
        ],
        builder: (context, menu, _) => OutlinedButton.icon(
          key: const ValueKey('bills-sort'),
          style: plainKey(context).copyWith(
            minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
            padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
          ),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: const Icon(Icons.swap_vert_rounded),
          // In short on the key; whole in its menu.
          label: Text(_sort == BillSort.longest ? tr('Longest') : _sort.label),
        ),
      );

  Widget _searchField(BuildContext context) => TextField(
        key: const ValueKey('bills-search'),
        controller: _search,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: tr('Table, name, clerk or amount'),
          hintStyle: TextStyle(color: context.goMuted),
          prefixIcon: const Icon(Icons.search_rounded),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(tooltip: tr('Clear'), icon: const Icon(Icons.close_rounded), onPressed: () => setState(_search.clear)),
        ),
      );

  /// How many, and what is still to pay on them.
  Widget _figures(BuildContext context, List<Bill> rows, Map<String, BillFacts> facts) {
    final t = receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, color: context.goMuted);
    Widget figure(String words, String value) {
      final parts = words.split('{0}');
      return Text.rich(
        TextSpan(children: [
          TextSpan(text: parts.first),
          TextSpan(text: value, style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface, fontFeatures: Tp.tabular)),
          TextSpan(text: parts.last),
        ]),
        style: t,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 2, children: [
        figure(rows.length == 1 ? tr('{0} bill') : tr('{0} bills'), '${rows.length}'),
        figure(tr('{0} to pay'), moneyLong(rows.fold(0, (n, b) => n + dueOf(b, facts)))),
      ]),
    );
  }
}

/// One bill: whose it is, how long it has been open, and what is to pay.
class _Row extends StatelessWidget {
  const _Row({required this.bill, required this.facts, required this.now, required this.old, required this.chosen, required this.onTap});
  final Bill bill;
  final Map<String, BillFacts> facts;
  final DateTime now;
  final bool old;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final opened = openedAtOf(bill, facts);
    final paid = paidOf(bill, facts);
    final n = itemsOf(bill);
    final rest = [
      if (bill.clerk.trim().isNotEmpty) bill.clerk.trim(),
      n == 0 ? tr('Nothing on it') : itemsWords(n),
    ];
    final quiet = t.bodyMedium?.copyWith(color: context.goMuted);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: chosen,
        child: Material(
          color: chosen ? chosenTint(context) : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('bill-${bill.id}'),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(children: [
                BillTile(bill: bill, ground: chosen ? context.goCard : null),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(billTitle(bill), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                    Text.rich(
                      TextSpan(children: [
                        if (opened != null)
                          old
                              ? TextSpan(text: dayWords(opened, now), style: TextStyle(color: amberInk(context), fontWeight: FontWeight.w600))
                              : TextSpan(text: whole(openFor(opened, now))),
                        TextSpan(text: [if (opened != null) '', ...rest.map(whole)].join('\u00A0· ')),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
                    ),
                    if (bill.heldBy != null)
                      Text(tr('On {0}', [shortTerminal(bill.heldBy!)]), maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
                  ]),
                ),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Money(dueOf(bill, facts), style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                  if (paid > 0) Text(tr('{0} paid', [money(paid)]), style: t.bodySmall?.copyWith(fontSize: 13, color: context.goMuted, fontFeatures: Tp.tabular)),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Opened 18:21", or with its day when that is not today.
String openedWords(DateTime opened, DateTime now) => sameDay(opened, now) ? tr('Opened {0}', [hhmm(opened)]) : tr('Opened {0} {1}', [dayWords(opened, now), hhmm(opened)]);
