/// Bills: every open one beside the receipts (open_bills.dart, sales_page.dart),
/// and one bill to add to, split and pay at the table.
library;

import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../counter/data/lite_state.dart';
import '../../counter/ui/receipt_bits.dart';
import '../../counter/ui/receipt_page.dart' show itemsWords;
import '../../counter/ui/receipt_view.dart' show askManager;
import '../../counter/ui/sales_page.dart' show SalesPage;
import '../../data/api.dart' show TapApiError;
import '../../data/bill_math.dart';
import '../../data/models.dart';
import '../../data/payloads.dart' show voidPayload;
import '../../data/session.dart';
import '../theme.dart';
import 'give_back_sheet.dart';
import 'member_sheet.dart';
import 'open_bills.dart';
import 'pay_sheet.dart';
import 'reasons.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Open bills, and the day's receipts with their refunds (the owner,
/// 2026-10-30: "where are the payments and the refunds"), one press apart.
class BillsPage extends ConsumerStatefulWidget {
  const BillsPage({super.key});

  /// How a bill has been paid so far: "card £10.00 · cash £5.00".
  static String paidSoFar(Bill b) {
    final by = <String, int>{};
    for (final t in b.tenders) {
      final kind = switch (t.kind) {
        'cash' => tr('cash'),
        'giftcard' => tr('gift card'),
        'deposit' => tr('deposit'),
        'points' => tr('points'),
        'qr' => tr('QR'),
        _ => tr('card'),
      };
      by[kind] = (by[kind] ?? 0) + t.amountMinor;
    }
    return [for (final e in by.entries) '${e.key} ${money(e.value)}'].join(' · ');
  }

  @override
  ConsumerState<BillsPage> createState() => _BillsPageState();
}

class _BillsPageState extends ConsumerState<BillsPage> {
  bool _receipts = false;

  @override
  Widget build(BuildContext context) {
    final open = ref.watch(tapProvider.select((s) => openBillsOf(s).length));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: _Switch(
              labels: [open == 0 ? tr('Open') : tr('Open {0}', [open]), tr('Receipts')],
              chosen: _receipts ? 1 : 0,
              onChanged: (i) => setState(() => _receipts = i == 1),
            ),
          ),
        ),
      ),
      Expanded(child: _receipts ? const SalesPage() : const OpenBills()),
    ]);
  }
}

/// Two pages in one place: a small switch, as an iPad has it.
class _Switch extends StatelessWidget {
  const _Switch({required this.labels, required this.chosen, required this.onChanged});
  final List<String> labels;
  final int chosen;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context).bodyMedium?.copyWith(fontSize: 15);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: context.goRaised, borderRadius: BorderRadius.circular(15)),
      child: Row(children: [
        for (final (i, label) in labels.indexed)
          Expanded(
            child: Semantics(
              button: true,
              selected: i == chosen,
              child: Material(
                color: i != chosen ? Colors.transparent : (context.goDark ? const Color(0xFF45453F) : Colors.white),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('bills-page-$i'),
                  onTap: () => onChanged(i),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Center(
                      heightFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: t?.copyWith(fontWeight: i == chosen ? FontWeight.w700 : FontWeight.w600, color: i == chosen ? null : context.goMuted, fontFeatures: Tp.tabular),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// One bill as its own page: on a phone, and from an order.
class BillPage extends ConsumerWidget {
  const BillPage({super.key, required this.billId});
  final String billId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bill = ref.watch(tapProvider.select((s) => s.bills[billId]));
    if (bill == null) return Scaffold(appBar: AppBar(), body: SafeArea(top: false, child: _Gone(billId: billId)));
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 6,
        title: Text(billTitle(bill), style: receiptHeading(context)),
        actions: [_MoreKey(bill: bill), const SizedBox(width: 4)],
      ),
      body: SafeArea(top: false, child: BillView(billId: billId, page: true)),
    );
  }
}

/// A bill that was on the screen and is not open any more.
class _Gone extends ConsumerWidget {
  const _Gone({required this.billId, this.beside = false});
  final String billId;

  /// With the list next to it, to choose another from.
  final bool beside;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(tapProvider.select((s) => s.lastClosed));
    final paid = last?.id == billId;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: context.goCard, shape: BoxShape.circle),
            child: Icon(paid ? Icons.check_rounded : Icons.receipt_long_rounded, size: 34, color: paid ? null : context.goMuted),
          ),
          const SizedBox(height: 16),
          if (paid) Text(billTitle(last!), textAlign: TextAlign.center, style: receiptLetters(context).bodyLarge?.copyWith(color: context.goMuted)),
          Text(paid ? tr('Paid and closed') : tr('This bill is no longer open'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          if (beside) ...[
            const SizedBox(height: 6),
            Text(tr('Choose another from the list.'), textAlign: TextAlign.center, style: receiptLetters(context).bodyLarge?.copyWith(color: context.goMuted)),
          ],
        ]),
      ),
    );
  }
}

/// Paying a bill, all of it or a share, whichever screen it is on.
Future<void> _pay(BuildContext context, WidgetRef ref, Bill bill, int amount, {Map<String, int> items = const {}, bool page = false}) async {
  // As it is now: another till may have paid or taken it while a split was asked.
  final now = ref.read(tapProvider).bills[bill.id];
  if (now == null || now.heldBy != null || now.dueMinor <= 0) {
    _say(ScaffoldMessenger.of(context), now?.heldBy == null ? tr('This bill is no longer open') : tr('{0} is open on {1}', [billTitle(now!), shortTerminal(now.heldBy!)]));
    return;
  }
  if (now.tenders.any((t) => t.back != null) && (!await paymentsSettled(context, ref, bill.id) || !context.mounted)) return;
  // The key goes with the bill once it is paid, so its page is held on to here.
  final (route, back, box) = (ModalRoute.of(context), Navigator.of(context), ProviderScope.containerOf(context, listen: false));
  await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    // Not dragged away: that asks nobody first, and a card may be being taken
    // on it (its handle alone would still drag it).
    showDragHandle: false,
    enableDrag: false,
    // Wide enough on an iPad to read across the counter.
    constraints: const BoxConstraints(maxWidth: 760),
    builder: (_) => Padding(
      padding: const EdgeInsets.only(top: 24),
      child: PaySheet(bill: now, amountMinor: min(amount, now.dueMinor), items: items),
    ),
  );
  // Its own page goes back once it is paid, however the sheet was put away.
  if (page && (route?.isCurrent ?? false) && !box.read(tapProvider).bills.containsKey(bill.id)) back.pop();
}

/// What the [picked] items cost, and never more than is left to pay: some of
/// the bill may have been paid in even shares. The last items are all of the
/// rest, to the penny.
int itemsShare(Bill bill, Map<String, int> picked) {
  final all = bill.lines.every((l) => (picked[l.id] ?? 0) >= l.unpaidQuantity);
  final price = priceOfItems(bill, picked);
  return price > 0 && all ? bill.dueMinor : min(price, bill.dueMinor);
}

Future<void> _splitEqually(BuildContext context, WidgetRef ref, Bill bill, {required bool page}) async {
  final ways = await showDialog<int>(
    context: context,
    builder: (c) => SimpleDialog(title: Text(tr('Split equally between')), children: [
      for (var n = 2; n <= 8; n++)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, n),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 34),
            child: Row(children: [
              Expanded(child: Text(tr('{0} people', [n]))),
              const SizedBox(width: 12),
              Text(tr('{0} each', [money(splitEqually(bill.dueMinor, n).first)]), style: TextStyle(color: c.goMuted, fontFeatures: Tp.tabular)),
            ]),
          ),
        ),
    ]),
  );
  if (ways == null || !context.mounted) return;
  await _pay(context, ref, bill, splitEqually(bill.dueMinor, ways).first, page: page);
}

Future<void> _splitBySeat(BuildContext context, WidgetRef ref, Bill bill, {required bool page}) async {
  // Never more than is left: some of it may be paid already.
  final shares = splitBySeat(bill, bill.covers).map((seat, share) => MapEntry(seat, min(share, bill.dueMinor)));
  final seat = await showDialog<int>(
    context: context,
    builder: (c) => SimpleDialog(title: Text(tr('Who is paying?')), children: [
      for (final e in shares.entries)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, e.key),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 34),
            child: Row(children: [Expanded(child: Text(tr('Seat {0}', [e.key]))), Money(e.value)]),
          ),
        ),
    ]),
  );
  if (seat == null || !context.mounted) return;
  await _pay(context, ref, bill, shares[seat]!, page: page);
}

Future<void> _splitByItem(BuildContext context, WidgetRef ref, Bill bill, {required bool page}) async {
  final picked = await showModalBottomSheet<Map<String, int>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ItemPicker(bill: bill),
  );
  if (picked == null || picked.isEmpty || !context.mounted) return;
  await _pay(context, ref, bill, itemsShare(bill, picked), items: picked, page: page);
}

/// On the sale screen with its bill on it, as a tapped table does (owner,
/// 2026-10-30): the venue's own keys are there.
void _addItems(BuildContext context, WidgetRef ref, Bill bill) {
  ref.read(currentSaleProvider.notifier).show(bill.id);
  ref.read(shellPageProvider.notifier).go(0);
  Navigator.of(context).popUntil((r) => r.isFirst);
}

void _say(ScaffoldMessengerState messenger, String words) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(words)));

/// A bill another device holds comes to this one, asked first, as a table does.
Future<void> _takeOver(BuildContext context, WidgetRef ref, Bill bill) async {
  final messenger = ScaffoldMessenger.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('{0} is open on {1}', [billTitle(bill), shortTerminal(bill.heldBy ?? '')])),
      content: Text(tr('Take it over here? It moves to this device, and the till can no longer settle it.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
        FilledButton(key: const ValueKey('take-over-yes'), onPressed: () => Navigator.pop(c, true), child: Text(tr('Take over'))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  // Asked at the last moment: brought here, a bill does not say what the till
  // has already taken for it, and it would be asked for again.
  final facts = await ref.refresh(billFactsProvider.future).onError((Object _, _) => const {});
  if (!context.mounted) return;
  if (paidOf(bill, facts) > 0) {
    _say(messenger, tr('Part of this bill is paid on {0}. Take the rest there.', [shortTerminal(bill.heldBy ?? '')]));
    return;
  }
  if (!await ref.read(tapProvider.notifier).claim(bill.id) && context.mounted) {
    _say(messenger, ref.read(tapProvider).message ?? tr('Could not take the bill over.'));
  }
}

/// Whether [bill] can be closed with nothing taken: never once part of it is
/// paid, and one held on another device only when it is left from an earlier
/// day, since somebody there may be serving it.
bool _canClose(Bill bill, Map<String, BillFacts> facts) =>
    paidOf(bill, facts) == 0 && (bill.heldBy == null || leftOver(openedAtOf(bill, facts), DateTime.now()));

/// The till's Cancel, for a bill nobody will pay: the void key or a manager's
/// PIN, the venue's reasons, and a line in the back office's voids.
Future<void> _close(BuildContext context, WidgetRef ref, Bill bill, {bool page = false}) async {
  final messenger = ScaffoldMessenger.of(context);
  final (route, back) = (ModalRoute.of(context), Navigator.of(context));
  // Off the page once the bill has gone, unless the clerk has moved on.
  void leave() {
    if (page && (route?.isCurrent ?? false)) back.pop();
  }

  final session = ref.read(tapProvider.notifier);
  final name = billTitle(bill);
  final by = await askManager(context, ref, why: tr('Close {0} without payment', [name]), permission: TillPermission.voidLine);
  if (by == null || !context.mounted) return;
  final why = await askReason(context, ref, 'cancel', title: tr('Close {0} without payment?', [name]), subtitle: tr('{0} comes off and nothing is taken.', [money(bill.dueMinor)]));
  if (why == null || !context.mounted) return;
  final now = ref.read(tapProvider).bills[bill.id];
  // Paid, closed or taken over on another device while the reason was asked.
  if (now == null || !_canClose(now, ref.read(billFactsProvider).value ?? const {})) {
    _say(messenger, now?.heldBy == null ? tr('This bill is no longer open') : tr('{0} is open on {1}', [name, shortTerminal(now!.heldBy!)]));
    return;
  }
  final s = ref.read(tapProvider);
  final api = ref.read(apiProvider);
  void log() => unawaited(session.queue('/till/voids', voidPayload(now.id,
      id: 'go-${DateTime.now().microsecondsSinceEpoch}', office: s.venue?.office, terminal: session.terminalName, by: s.clerk, approvedBy: by,
      reason: why, items: [for (final l in now.lines) '${l.quantity}x ${l.product.name}'].join(', '), scope: 'sale', amountMinor: now.totalMinor)));

  if (now.heldBy != null && !s.demo) {
    _say(messenger, tr('Closing {0}', [name]));
    try {
      // Claimed first and given a moment: a till lets go of a bill it no longer
      // holds, but keeps its own when it is only told that it has gone.
      await api.claimBill(now.id, session.terminalName);
      await Future<void>.delayed(const Duration(seconds: 4));
      await api.retireBill(now.id, reason: 'cancelled');
      log();
      await session.pullBills();
      _say(messenger, tr('{0} is closed', [name]));
      leave();
    } on TapApiError catch (e) {
      _say(messenger, e.message);
    }
    return;
  }

  if (now.heldBy != null) await session.claim(now.id);
  final manager = s.staff.where((c) => c.name == by).firstOrNull ?? s.clerk;
  final sent = [for (final l in now.lines) if (l.sent) l];
  // What went to the kitchen comes off as any void does, so it is told.
  if (manager != null) {
    for (final l in sent) {
      session.voidLine(now.id, l.id, quantity: l.quantity, reason: why, approvedBy: manager, logged: false);
    }
  }
  // Those voids go to the shared list first; the bill's end must not overtake them.
  if (sent.isNotEmpty && !s.demo) await Future<void>.delayed(const Duration(milliseconds: 1200));
  log();
  session.discard(now.id);
  _say(messenger, tr('{0} is closed', [name]));
  leave();
}

/// The same, for the sale screen's Cancel key.
Future<void> closeBill(BuildContext context, WidgetRef ref, Bill bill) => _close(context, ref, bill);

/// What is seldom wanted: nothing at all when there is nothing to offer.
class _MoreKey extends ConsumerWidget {
  const _MoreKey({required this.bill, this.page = true});
  final Bill bill;
  final bool page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!_canClose(bill, ref.watch(billFactsProvider).value ?? const {})) return const SizedBox.shrink();
    return MenuAnchor(
      alignmentOffset: const Offset(-160, 0),
      menuChildren: [
        MenuItemButton(
          key: const ValueKey('bill-close'),
          style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(200, 48))),
          leadingIcon: const Icon(Icons.block_rounded),
          onPressed: () => _close(context, ref, bill, page: page),
          child: Text(tr('Close without payment')),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        key: const ValueKey('bill-more'),
        tooltip: tr('More'),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: const Icon(Icons.more_horiz_rounded),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// The bill itself: what is on it, what it comes to, and its keys. Beside the
/// list on an iPad, and the whole of [BillPage].
class BillView extends ConsumerWidget {
  const BillView({super.key, required this.billId, this.page = false});
  final String billId;

  /// On a page of its own, which has the name and the menu in its bar.
  final bool page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bill = ref.watch(tapProvider.select((s) => s.bills[billId]));
    if (bill == null) return _Gone(billId: billId, beside: !page);
    final facts = ref.watch(billFactsProvider).value ?? const <String, BillFacts>{};
    final letters = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(builder: (context, box) {
      // The keys stay in reach where there is height for them.
      final stays = box.maxHeight >= 520 && letters <= 1.3;
      // A phone lying down has no height for them, but room at the side.
      final aside = !stays && box.maxWidth >= 700 && letters <= 1.3;
      // Nothing on it: there are no figures to read yet.
      final empty = bill.lines.isEmpty && bill.tenders.isEmpty;
      final side = page ? 16.0 : 24.0;
      Widget column(List<Widget> children) => Center(
            heightFactor: 1,
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
          );
      final keys = _Keys(bill: bill, facts: facts, page: page, narrow: aside);
      final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(padding: EdgeInsets.fromLTRB(side, page ? 4 : 20, side, 20), children: [
            column([
              _Head(bill: bill, facts: facts, page: page),
              const SizedBox(height: 16),
              _Lines(bill: bill),
              if (!empty) ...[const SizedBox(height: 14), _Sums(bill: bill, facts: facts)],
              if (!stays && !aside) ...[const SizedBox(height: 16), keys],
            ]),
          ]),
        ),
        if (stays)
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
            ),
            child: Padding(padding: EdgeInsets.fromLTRB(side, 12, side, 14), child: column([keys])),
          ),
      ]);
      if (!aside) return body;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: body),
        VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).colorScheme.outlineVariant),
        SizedBox(width: 300, child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: keys))),
      ]);
    });
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 6)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(color: context.goCard, borderRadius: BorderRadius.circular(20)),
        child: child,
      );
}

/// Whose it is, when it was opened and by whom, and where it is held.
class _Head extends StatelessWidget {
  const _Head({required this.bill, required this.facts, required this.page});
  final Bill bill;
  final Map<String, BillFacts> facts;
  final bool page;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final now = DateTime.now();
    final opened = openedAtOf(bill, facts);
    final old = leftOver(opened, now);
    final clerk = bill.clerk.trim();
    final quiet = t.bodyLarge?.copyWith(color: context.goMuted);
    final words = Text.rich(
      TextSpan(children: [
        if (opened != null) TextSpan(text: openedWords(opened, now), style: old ? TextStyle(color: amberInk(context), fontWeight: FontWeight.w700) : null),
        TextSpan(
          text: [
            if (opened != null) '',
            if (clerk.isNotEmpty) clerk,
            if (bill.covers > 0) bill.covers == 1 ? tr('1 cover') : tr('{0} covers', [bill.covers]),
            if (bill.heldBy != null) tr('on {0}', [shortTerminal(bill.heldBy!)]),
          ].join(' · '),
        ),
      ]),
      style: quiet,
    );
    if (page) return Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: words);
    return Row(children: [
      BillTile(bill: bill, size: 56, ground: context.goDark ? context.goRaised : Colors.white),
      const SizedBox(width: 16),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(billTitle(bill), maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 26, height: 1.15)),
          const SizedBox(height: 2),
          words,
        ]),
      ),
      _MoreKey(bill: bill, page: false),
    ]);
  }
}

class _Lines extends StatelessWidget {
  const _Lines({required this.bill});
  final Bill bill;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    if (bill.lines.isEmpty) {
      return _Card(padding: const EdgeInsets.all(24), child: Text(tr('Nothing on this bill yet'), textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: context.goMuted)));
    }
    final line = BorderSide(color: Theme.of(context).colorScheme.outlineVariant);
    // With large letters the price goes under the name, not against it.
    final under = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    return _Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Text(itemsWords(itemsOf(bill)), style: t.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: context.goMuted)),
        ),
        for (final l in bill.lines)
          DecoratedBox(
            decoration: BoxDecoration(border: Border(top: line)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 36),
                  child: Text('${l.quantity}×', style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700, fontFeatures: Tp.tabular)),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.product.name, style: t.bodyLarge),
                    for (final words in [
                      l.choices.map((c) => c.name).join(', '),
                      l.note,
                      [
                        if (l.seat > 0) tr('Seat {0}', [l.seat]),
                        if (l.held && !l.sent) tr('Held back'),
                        if (l.paidQuantity > 0) l.unpaidQuantity == 0 ? tr('Paid') : tr('{0} paid', [l.paidQuantity]),
                      ].join(' · '),
                    ])
                      if (words.trim().isNotEmpty) Text(words, style: t.bodyMedium?.copyWith(color: context.goMuted)),
                    if (under) Money(l.totalMinor, style: t.bodyLarge),
                  ]),
                ),
                if (!under) ...[const SizedBox(width: 12), Money(l.totalMinor, style: t.bodyLarge)],
              ]),
            ),
          ),
      ]),
    );
  }
}

/// From the items to what is to pay, with everything that changes it between.
class _Sums extends ConsumerWidget {
  const _Sums({required this.bill, required this.facts});
  final Bill bill;
  final Map<String, BillFacts> facts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = receiptLetters(context);
    final session = ref.read(tapProvider.notifier);
    final mine = bill.heldBy == null;
    final percents = ref.watch(tapProvider.select((s) => s.config.servicePercents));
    final charges = mine && percents.any((p) => p > 0);
    final paid = paidOf(bill, facts);
    final how = BillsPage.paidSoFar(bill);
    Widget row(String label, int minor, {String detail = '', Widget? end}) => Padding(
          padding: EdgeInsets.symmetric(vertical: end == null ? 7 : 0),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: t.bodyLarge),
                if (detail.isNotEmpty) Text(detail, style: t.bodyMedium?.copyWith(color: context.goMuted)),
              ]),
            ),
            ?end,
            const SizedBox(width: 12),
            Money(minor, style: t.bodyLarge),
          ]),
        );
    final member = bill.member;
    return _Card(
      padding: const EdgeInsets.fromLTRB(18, 11, 18, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row(tr('Subtotal'), bill.subtotalMinor),
        if (bill.dealMinor > 0) row(tr('Deals'), -bill.dealMinor),
        if (member != null)
          row(
            member.name,
            -bill.memberDiscountMinor,
            detail: bill.memberDiscountMinor > 0 ? tr('Member discount') : tr('Member'),
            end: !mine
                ? null
                : IconButton(
                    tooltip: tr('Take the member off'),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    icon: Icon(Icons.close_rounded, size: 20, color: context.goMuted),
                    onPressed: () => session.setMember(bill.id, null),
                  ),
          ),
        if (bill.voucherMinor > 0) row(tr('Voucher {0}', [bill.voucherCode]), -bill.voucherMinor),
        if (bill.manualDiscountMinor > 0) row(tr('Discount'), -bill.manualDiscountMinor, detail: bill.discountReason),
        if (charges || bill.serviceMinor > 0) row(tr('Service charge'), bill.serviceMinor),
        if (charges)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 8),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final p in percents)
                ChoicePill(
                  key: ValueKey('service-$p'),
                  label: p == 0 ? tr('None') : '${p.toStringAsFixed(p % 1 == 0 ? 0 : 1)}%',
                  selected: bill.serviceChargePercent == p,
                  onTap: () => session.setServiceCharge(bill.id, p),
                ),
            ]),
          ),
        if (paid > 0) row(tr('Paid so far'), -paid, detail: how),
        // Each to press, to give it back. Vesopa's to change once paid online
        // at a Bangladesh venue.
        if (mine && !session.lockedOnline(bill)) for (final t in bill.tenders) PaymentRow(key: ValueKey('paid-${t.id}'), billId: bill.id, payment: t),
        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Divider(height: 1, thickness: 1, color: Theme.of(context).colorScheme.outlineVariant)),
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
          Text(tr('To pay'), style: t.titleLarge),
          Money(dueOf(bill, facts), style: t.displaySmall?.copyWith(fontSize: 36, height: 1.2, fontWeight: FontWeight.w800)),
        ]),
      ]),
    );
  }
}

/// Take payment, and what else can be done to it. A bill on another device has
/// one key: to bring it here first.
class _Keys extends ConsumerWidget {
  const _Keys({required this.bill, required this.facts, required this.page, this.narrow = false});
  final Bill bill;
  final Map<String, BillFacts> facts;
  final bool page;

  /// In a column at the side: the small keys two by two.
  final bool narrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = receiptLetters(context);
    if (bill.heldBy != null) {
      final where = shortTerminal(bill.heldBy!);
      // What a till has taken stays with the bill there: brought here, it would
      // be asked for again.
      final part = paidOf(bill, facts) > 0;
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.devices_rounded, size: 22, color: context.goMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              part
                  ? tr('Part of this bill is paid on {0}. Take the rest there.', [where])
                  : tr('This bill is open on {0}. Take it over to add to it or to take payment.', [where]),
              style: t.bodyMedium?.copyWith(fontSize: 15, color: context.goMuted),
            ),
          ),
        ]),
        if (!part) ...[
          const SizedBox(height: 12),
          FilledButton(key: const ValueKey('bill-take-over'), onPressed: () => _takeOver(context, ref, bill), child: Text(tr('Take over'), textAlign: TextAlign.center)),
        ],
      ]);
    }
    final due = bill.dueMinor;
    if (bill.lines.isEmpty && bill.tenders.isEmpty) {
      return FilledButton.icon(
        key: const ValueKey('bill-add'),
        style: FilledButton.styleFrom(minimumSize: const Size(64, 60)),
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('Add items'), textAlign: TextAlign.center),
        onPressed: () => _addItems(context, ref, bill),
      );
    }
    final seats = bill.covers > 1 && bill.lines.any((l) => l.seat > 0);
    final keys = <Widget>[
      _SmallKey(key: const ValueKey('bill-add'), icon: Icons.add_rounded, label: tr('Add items'), onTap: () => _addItems(context, ref, bill)),
      MenuAnchor(
        menuChildren: [
          for (final (key, label, split) in [
            ('split-equally', tr('Equally'), _splitEqually),
            ('split-item', tr('By item'), _splitByItem),
            if (seats) ('split-seat', tr('By seat'), _splitBySeat),
          ])
            MenuItemButton(
              key: ValueKey(key),
              style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(170, 48))),
              onPressed: () => split(context, ref, bill, page: page),
              child: Text(label),
            ),
        ],
        builder: (context, menu, _) => _SmallKey(
          key: const ValueKey('bill-split'),
          icon: Icons.call_split_rounded,
          label: tr('Split'),
          onTap: due <= 0 ? null : () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
      _SmallKey(key: const ValueKey('bill-member'), icon: Icons.card_membership_rounded, label: tr('Member'), onTap: () => MemberSheet.open(context, billId: bill.id)),
      _SmallKey(
        key: const ValueKey('bill-voucher'),
        icon: Icons.confirmation_number_outlined,
        label: tr('Voucher'),
        onTap: bill.voucherCode != null || bill.lines.isEmpty ? null : () => askVoucher(context, ref, bill),
      ),
    ];
    // Four in a row; two by two where the letters are large.
    final across = MediaQuery.textScalerOf(context).scale(1) > 1.3 || narrow ? 2 : 4;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < keys.length; i += across) ...[
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (n, k) in keys.skip(i).take(across).indexed) ...[if (n > 0) const SizedBox(width: 10), Expanded(child: k)],
          ]),
        ),
        const SizedBox(height: 10),
      ],
      FilledButton.icon(
        key: const ValueKey('bill-pay'),
        style: FilledButton.styleFrom(minimumSize: const Size(64, 60)),
        icon: const Icon(Icons.contactless_rounded),
        label: Text(due <= 0 ? tr('Take payment') : tr('Take payment {0}', [money(due)]), textAlign: TextAlign.center, style: const TextStyle(fontFeatures: Tp.tabular)),
        onPressed: due <= 0 ? null : () => _pay(context, ref, bill, due, page: page),
      ),
    ]);
  }
}

/// A plain key with its picture over its word, so four fit across a phone.
class _SmallKey extends StatelessWidget {
  const _SmallKey({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        style: plainKey(context).copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(48, 62)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4, vertical: 9)),
        ),
        onPressed: onTap,
        child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 22),
          const SizedBox(height: 4),
          Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, height: 1.2)),
        ]),
      );
}

class _ItemPicker extends StatefulWidget {
  const _ItemPicker({required this.bill});
  final Bill bill;
  @override
  State<_ItemPicker> createState() => _ItemPickerState();
}

class _ItemPickerState extends State<_ItemPicker> {
  final _picked = <String, int>{};

  @override
  Widget build(BuildContext context) {
    final lines = widget.bill.lines.where((l) => l.unpaidQuantity > 0).toList();
    final total = itemsShare(widget.bill, _picked);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('What are they paying for?'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final l in lines)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.product.name),
                  subtitle: Text(tr('{0} left · {1} each', [l.unpaidQuantity, money(l.unitMinor)])),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: (_picked[l.id] ?? 0) == 0 ? null : () => setState(() => _picked[l.id] = _picked[l.id]! - 1),
                    ),
                    Text('${_picked[l.id] ?? 0}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: (_picked[l.id] ?? 0) >= l.unpaidQuantity ? null : () => setState(() => _picked[l.id] = (_picked[l.id] ?? 0) + 1),
                    ),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: total == 0 ? null : () => Navigator.pop(context, Map.of(_picked)..removeWhere((_, v) => v == 0)),
            child: Text(tr('Pay {0}', [money(total)])),
          ),
        ]),
      ),
    );
  }
}
