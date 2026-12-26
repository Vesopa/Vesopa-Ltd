/// The sale screen: categories down the side, the items as big coloured
/// keys, and the sale's last line with View Sale and Pay along the bottom --
/// TouchPoint Lite's layout, so a bar team that knows one knows the other.
///
/// On a tablet (840 wide and up) the sale stands in its own column beside
/// the items, as the till does, and Pay sits under it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/payloads.dart' show voidPayload;
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/data/venue_data.dart' show VenueMenu;
import 'package:vesopa_go/ui/pages/note_sheet.dart';
import 'package:vesopa_go/ui/layout_editor.dart';
import 'package:vesopa_go/ui/photo_menu.dart';
import 'package:vesopa_go/ui/programmed_grid.dart';
import 'package:vesopa_go/ui/pages/bill.dart' show closeBill;
import 'package:vesopa_go/ui/pages/customers_page.dart';
import 'package:vesopa_go/ui/pages/give_back_sheet.dart' show paymentsSettled;
import 'package:vesopa_go/ui/pages/module_gates.dart';
import 'package:vesopa_go/ui/pages/reasons.dart';
import 'package:vesopa_go/ui/pages/tables.dart';
import 'package:vesopa_go/ui/sounds.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/lite_state.dart';
import 'cash_page.dart';
import 'reports_page.dart';
import 'sales_page.dart';
import 'shell.dart' show SettingsPage;
import 'no_menu_home.dart';
import 'pay_page.dart';
import 'product_sheet.dart';
import 'sale_panel.dart';
import 'package:vesopa_go/l10n/tr.dart';

class SellPage extends ConsumerStatefulWidget {
  const SellPage({super.key});
  @override
  ConsumerState<SellPage> createState() => _SellPageState();
}

class _SellPageState extends ConsumerState<SellPage> {
  String? _category;

  /// Notices never cover Pay: above the phone's sale bar, and on a tablet
  /// under the items only, clear of the sale column.
  EdgeInsets get _noticeMargin {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    // A phone on its side: over the items, clear of the sale column on the
    // left, the notch, and the floating Pay at the bottom right.
    if (formOf(context) == 'phone' && _phoneOnItsSide(BoxConstraints.tight(size))) {
      return EdgeInsets.fromLTRB(pad.left + _sideSaleWidth(size) + 16, 0, pad.right + 12, pad.bottom + 64);
    }
    return size.width >= 840
        ? const EdgeInsets.fromLTRB(96, 0, 380 + 12, 12)
        : EdgeInsets.fromLTRB(12, 0, 12, 128 + pad.bottom);
  }

  /// The sale column's width on a phone on its side.
  static double _sideSaleWidth(Size size) => size.width < 700 ? 230 : 270;

  Future<void> _press(Product p) async {
    final messenger = ScaffoldMessenger.of(context);
    if (p.outOfStock) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(margin: _noticeMargin, content: Text(tr('{0} is sold out', [p.name]))));
      return;
    }
    final go = ref.read(tapProvider).config.go;
    final sale = ref.read(currentSaleProvider.notifier);
    if (p.options.isEmpty) {
      sale.add(p);
    } else {
      final picked = await pickOptions(context, p);
      if (picked == null) return;
      sale.add(p, choices: picked.choices, quantity: picked.quantity);
    }
    final warn = p.allergens.isNotEmpty && ref.read(liteSettingsProvider).allergenAlerts && go.allergenAlerts;
    GoSounds.play(go, warn ? GoSound.allergen : GoSound.add);
    if (warn) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          margin: _noticeMargin,
          backgroundColor: Tp.amber,
          duration: const Duration(seconds: 3),
          content: Row(children: [
            const Icon(Icons.back_hand_rounded, color: Tp.ink),
            const SizedBox(width: 12),
            Expanded(
              child: Text(tr('{0} contains {1}. Check with the customer.', [p.name, p.allergens.join(', ')]),
                  style: const TextStyle(color: Tp.ink, fontWeight: FontWeight.w700)),
            ),
          ]),
        ));
    }
  }

  /// Long press a key: its choices and how many (the product sheet), then a
  /// note for the kitchen, before it goes on.
  Future<void> _pressLong(Product p) async {
    if (p.outOfStock) return;
    var choices = const <Choice>[];
    var quantity = 1;
    if (p.options.isNotEmpty) {
      final picked = await pickOptions(context, p);
      if (picked == null) return;
      choices = picked.choices;
      quantity = picked.quantity;
    }
    if (!mounted) return;
    final note = await askNote(context, ref, title: p.name);
    if (note == null) return;
    ref.read(currentSaleProvider.notifier).add(p, choices: choices, quantity: quantity, note: note);
    GoSounds.play(ref.read(tapProvider).config.go, GoSound.add);
  }

  /// Long press: a manager can change the photo and price; anyone else (and a
  /// manager who chooses to) gets the choices and a note.
  Future<void> _longPress(Product p) async {
    final s = ref.read(tapProvider);
    final manager = s.clerk?.can(TillPermission.isManager) ?? false;
    if (!manager) return _pressLong(p);
    final what = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.edit_rounded), title: Text(tr('Change photo and price')), onTap: () => Navigator.pop(c, 'edit')),
          if (s.config.go.noteLongPress)
            ListTile(leading: const Icon(Icons.edit_note_rounded), title: Text(tr('Add with choices and a note')), onTap: () => Navigator.pop(c, 'note')),
        ]),
      ),
    );
    if (!mounted || what == null) return;
    if (what == 'edit') {
      await editProduct(context, ref, p);
    } else {
      await _pressLong(p);
    }
  }

  Future<void> _pay() async {
    final id = ref.read(currentSaleProvider);
    if (id == null || !await paymentsSettled(context, ref, id) || !mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PayPage(billId: id)));
  }

  void _viewSale() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (c) => SizedBox(
          height: MediaQuery.of(c).size.height * 0.75,
          child: SalePanel(
            inSheet: true,
            onPay: () {
              Navigator.pop(c);
              _pay();
            },
          ),
        ),
      );

  /// The programmed screen on show, once the clerk has left the home screen.
  int? _screenId;

  /// A phone on its side: the top bar tucked behind a tab on the right until
  /// tapped (owner, 2026-11-26).
  bool _topOpen = false;

  /// And the bottom keys but Pay, behind a tab at the bottom right; Pay is
  /// then under the sale's total, always in reach.
  bool _bottomOpen = false;

  /// One of the venue's own pages, over the sale screen, with a way back.
  void _open(String title, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: page),
      ));

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(margin: _noticeMargin, content: Text(text)));

  Bill? get _bill {
    final id = ref.read(currentSaleProvider);
    return id == null ? null : ref.read(tapProvider).bills[id];
  }

  /// The till's function keys, as Go does them (programmed_grid.dart's
  /// goFunctions lists which).
  Future<void> _function(String key) async {
    final s = ref.read(tapProvider);
    final tapper = ref.read(tapProvider.notifier);
    final standalone = s.venue?.mode == VenueMode.standalone;
    // A modifier key: its group's choices, onto the last item still to go.
    if (key.startsWith('modifier:')) return _modifier(key.substring(9));
    switch (key) {
      case 'pay':
        _pay();
      case 'covers':
        final bill = _bill;
        if (bill == null) return _say(tr('Ring something up first, or open a table.'));
        final n = await showDialog<int>(
          context: context,
          builder: (c) => SimpleDialog(title: Text(tr('How many covers?')), children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 1; i <= 16; i++)
                  SizedBox(width: 56, height: 48, child: OutlinedButton(onPressed: () => Navigator.pop(c, i), child: Text('$i'))),
              ]),
            ),
          ]),
        );
        if (n != null) tapper.setCovers(bill.id, n);
      case 'sign_on' || 'sign_off' || 'display_lock':
        tapper.lock();
      case 'note':
        final bill = _bill;
        final last = bill?.lines.where((l) => !l.sent).lastOrNull;
        if (bill == null || last == null) return _say(tr('Ring something up first.'));
        final n = await askNote(context, ref, title: last.product.name, initial: last.note);
        if (n != null) tapper.setNote(bill.id, last.id, n);
      case 'void':
        // The last line still to go, with the venue's reason, as on the
        // till; a line the kitchen has is voided from the sale with a
        // manager.
        final bill = _bill;
        final last = bill?.lines.where((l) => !l.sent && l.paidQuantity == 0).lastOrNull;
        if (bill == null || last == null) return _say(tr('Nothing to void: a sent line is voided from the sale with a reason.'));
        if (ref.read(tapProvider.notifier).lockedOnline(bill)) return _say(tr('Paid online: only Vesopa can change this bill. Ask from the back office.'));
        final why = await askReason(context, ref, 'void', title: tr('Void {0}?', [last.product.name]), subtitle: money(last.totalMinor));
        if (why == null) return;
        tapper.changeQuantity(bill.id, last.id, -last.quantity);
        _logVoid(bill, why, scope: 'item', items: '${last.quantity}x ${last.product.name}', amountMinor: last.totalMinor);
      case 'cancel':
        // The till's Cancel: the venue's reasons, and the check comes off. One
        // the kitchen has is closed as Open bills closes it, so it is told.
        final bill = _bill;
        if (bill == null) return;
        if (bill.paidMinor > 0) return _say(tr('Part of this sale is paid. Take the rest, or press Paid so far to give it back.'));
        if (bill.lines.any((l) => l.sent)) return closeBill(context, ref, bill);
        final why = await askReason(context, ref, 'cancel', title: tr('Cancel this sale?'), subtitle: tr('Everything comes off. Nothing has been taken.'));
        if (why == null) return;
        _logVoid(bill, why, scope: 'sale', items: [for (final l in bill.lines) '${l.quantity}x ${l.product.name}'].join(', '), amountMinor: bill.totalMinor);
        ref.read(currentSaleProvider.notifier).clear();
      case 'new_bill':
        // A table keeps its bill and the screen starts a new one, as does a
        // sale part paid or with the kitchen; any other counter sale has
        // nowhere to wait, so it asks first.
        final bill = _bill;
        if (bill == null) return;
        final begun = bill.paidMinor > 0 || bill.lines.any((l) => l.sent);
        final hasBills = !standalone && s.config.featureOn('tables');
        if (begun && !hasBills) {
          return _say(bill.paidMinor > 0 ? tr('Part of this sale is paid. Take the rest, or press Paid so far to give it back.') : tr('The kitchen has this sale. Take the payment, or cancel it, first.'));
        }
        if (bill.tableId != null || begun) {
          ref.read(currentSaleProvider.notifier).finished();
          return;
        }
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(tr('Start a new bill?')),
            content: Text(tr('Everything on this sale comes off. Nothing has been taken.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep it'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('New bill'))),
            ],
          ),
        );
        if (ok == true) ref.read(currentSaleProvider.notifier).clear();
      case 'go_sale':
        setState(() => _screenId = null);
      case 'save_table':
        // The till's Save Table: what is new goes to the kitchen, the table
        // keeps its bill, and the screen is free for the next sale.
        final bill = _bill;
        if (bill != null && bill.tableId != null) {
          final sent = bill.hasUnsent ? tapper.send(bill.id) : 0;
          ref.read(currentSaleProvider.notifier).finished();
          return _say(sent > 0 ? tr('{0} saved, {1} sent to the kitchen.', [bill.name, sent]) : tr('{0} saved.', [bill.name]));
        }
        if (standalone) return _say(tr('Tables are for venues with tills.'));
        _open(tr('Tables'), const TablesPage());
      case 'go_tables' || 'table_plan':
        if (standalone) return _say(tr('Tables are for venues with tills.'));
        _open(tr('Tables'), const TablesPage());
      case 'go_receipts' || 'last_bill' || 'refund':
        _open('', const SalesPage()); // it has its own heading
      case 'go_reports':
        _open('', const ReportsPage());
      case 'go_tickets':
        _open(tr('Events & tickets'), const EventsGate());
      case 'go_settings':
        _open(tr('Settings'), const SettingsPage());
      case 'customer':
        _open('', const CustomersPage()); // it has its own heading
      case 'open_drawer':
        _open(tr('Cash & stock'), const CashPage());
      case 'clock_in_out':
        final clerk = s.clerk;
        if (clerk == null) return;
        final ok = await ref.read(apiProvider).clockIn(clerk.id).catchError((Object _) => false);
        if (mounted) _say(ok ? tr('{0}: clocked in or out.', [clerk.name]) : tr('Could not reach the back office to clock in.'));
    }
  }

  Future<void> _modifier(String groupId) async {
    final group = VenueMenu.current[groupId];
    final bill = _bill;
    final last = bill?.lines.where((l) => !l.sent).lastOrNull;
    if (group == null) return;
    if (bill == null || last == null) return _say(tr('Ring the item up first, then its {0}.', [group.name.toLowerCase()]));
    final choice = await showModalBottomSheet<Choice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(tr('{0} for {1}', [group.name, last.product.name]), style: Theme.of(c).textTheme.titleMedium)),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final ch in group.choices)
                ListTile(
                  title: Text(ch.name),
                  trailing: ch.priceMinor > 0 ? Text('+${money(ch.priceMinor)}') : null,
                  onTap: () => Navigator.pop(c, ch),
                ),
            ]),
          ),
        ]),
      ),
    );
    if (choice != null) ref.read(tapProvider.notifier).addChoice(bill.id, last.id, choice);
  }

  /// A void or a cancelled check, with its reason, into the back office's
  /// void log, as the till records them (/till/voids).
  void _logVoid(Bill bill, String reason, {required String scope, required String items, required int amountMinor}) {
    final tapper = ref.read(tapProvider.notifier);
    final s = ref.read(tapProvider);
    unawaited(tapper.queue('/till/voids', voidPayload(bill.id,
        id: 'go-${DateTime.now().microsecondsSinceEpoch}', office: s.venue?.office, terminal: tapper.terminalName, by: s.clerk,
        reason: reason, items: items, scope: scope, amountMinor: amountMinor)));
  }

  /// The venue's programmed screens, laid out as the till lays them out: the
  /// top bar across the top, the sale on the left, the screen beside it, and
  /// the bottom bar across the bottom. On a phone the same keys, in the same
  /// order and colours, a few to a row.
  Widget _programmed(TapState s, TillScreen home, {required bool phone}) {
    final config = s.config;
    final form = formOf(context);
    final screen = withGoLayout(config.screens.byId(_screenId) ?? home, config, form);
    final top = config.screens.barFor(screen, ScreenSurface.topBar, config.topBarScreenId);
    final bottom = config.screens.barFor(screen, ScreenSurface.bottomBar, config.bottomBarScreenId);
    final byPlu = {for (final p in s.products) if (p.plu != null) p.plu!: p};
    void page(TillScreen t) => setState(() => _screenId = t.id);
    // One Pay, as on the till: the venue's Pay key when it has one (only
    // with something on the sale), else the sale's own.
    final saleId = ref.watch(currentSaleProvider);
    final bill = saleId == null ? null : s.bills[saleId];
    final hasLines = bill?.lines.isNotEmpty ?? false;
    final payLabel = hasLines ? money(bill!.dueMinor) : null;
    bool hasPay(TillScreen? b) => b != null && keysInOrder(b).any((k) => k.kind == ScreenButtonKind.function && k.functionKey == 'pay');
    final keyedPay = hasPay(top) || hasPay(bottom) || hasPay(screen);
    final actions = KeyActions(
      screens: config.screens,
      productsByPlu: byPlu,
      onProduct: _press,
      onProductLong: _longPressFor(s),
      onPage: page,
      onFunction: _function,
      currentScreenId: screen.id,
      payEnabled: hasLines,
      payLabel: payLabel,
    );
    final grid = AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
      child: KeyedSubtree(
        key: ValueKey(screen.id),
        child: ProgrammedGrid(
          screen: screen,
          screens: config.screens,
          productsByPlu: byPlu,
          onProduct: _press,
          onProductLong: _longPressFor(s),
          onPage: page,
          onFunction: _function,
          payEnabled: hasLines,
          payLabel: payLabel,
          reflowColumns: phone ? (_phoneOnItsSide(BoxConstraints.tight(MediaQuery.sizeOf(context))) ? 5 : 3) : null,
          navFallback: home,
          // On its side the products scroll clear of the floating Pay.
          bottomPad: _phoneOnItsSide(BoxConstraints.tight(MediaQuery.sizeOf(context))) ? 64 : 0,
        ),
      ),
    );
    final arrange = config.go.allowRearrange && (s.clerk?.can(TillPermission.isManager) ?? false);
    // The top bar slim, its keys' icons beside their names (the owner,
    // 2026-10-30); the bottom bar full height, where the thumb works.
    // On its side (short) the bottom keys are their icons alone, every one in
    // a single row with no arrow; Pay keeps its words (owner, 2026-11-26).
    Widget bar(TillScreen? b, {bool slim = false, bool short = false}) => b == null || !barHasKeys(b)
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: SizedBox(
              height: slim ? 44 : (short ? 48 : (phone ? 56 : 64)),
              child: ProgrammedStrip(bar: b, actions: actions, minKey: phone ? 92 : 104, inline: slim, iconsOnly: short),
            ),
          );
    final open = _openBills(s, saleId);
    final heading = Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
      child: Row(children: [
        // The open bills, one tap to switch, as on the till; else the
        // screen's name, small (owner, 2026-10-30).
        Expanded(
          child: open.isEmpty
              ? Text(screen.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: context.goMuted))
              : _OpenBillChips(bills: open, current: saleId, onPick: (id) => ref.read(currentSaleProvider.notifier).show(id)),
        ),
        if (_screenId != null && _screenId != home.id)
          TextButton.icon(onPressed: () => setState(() => _screenId = null), icon: const Icon(Icons.home_rounded, size: 18), label: Text(home.name)),
        if (arrange)
          IconButton(
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            tooltip: tr('Arrange this screen'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LayoutEditorPage(screen: screen, form: form))),
            icon: const Icon(Icons.dashboard_customize_rounded),
          ),
      ]),
    );
    final side = phone && _phoneOnItsSide(BoxConstraints.tight(MediaQuery.sizeOf(context)));
    if (phone && !side) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        bar(top, slim: true),
        heading,
        Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(8, 6, 8, 0), child: grid)),
        bar(bottom),
        const SizedBox(height: 8),
        _SaleBar(onView: _viewSale, onPay: keyedPay ? null : _pay),
      ]);
    }
    final scheme = Theme.of(context).colorScheme;
    final tucked = side && top != null && barHasKeys(top);
    bool isPay(ScreenButton k) => k.kind == ScreenButtonKind.function && k.functionKey == 'pay';
    final tuckBottom = side && bottom != null && keysInOrder(bottom).any((k) => !isPay(k));
    final layout = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!tucked) bar(top, slim: true),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // The sale on the left, as on the till.
          Container(
            width: side ? _sideSaleWidth(MediaQuery.sizeOf(context)) : (MediaQuery.sizeOf(context).width >= 1100 ? 380 : 330),
            margin: const EdgeInsets.fromLTRB(8, 8, 0, 0),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
            ),
            // On its side Pay floats at the bottom right instead, so the
            // sale's lines keep the whole column (owner, 2026-11-26).
            child: SalePanel(onPay: side || keyedPay ? null : _pay),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // On its side every line counts: the screen's name only when
              // there are bills to switch between or a way home to show.
              if (!side || open.isNotEmpty || (_screenId != null && _screenId != home.id)) heading,
              Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(8, 6, 8, 0), child: grid)),
            ]),
          ),
        ]),
      ),
      if (!tuckBottom) bar(bottom, short: side),
      const SizedBox(height: 8),
    ]);
    if (!side) return layout;
    // On its side, clear of an iPhone's notch and home bar, with the top bar
    // tucked behind a tab at the right: a tap slides it out over the keys, its
    // arrow (or any of its keys) slides it back.
    return SafeArea(
      top: false,
      child: Stack(children: [
              layout,
              // Pay, floating at the bottom right beside the tab, in the
              // device's own colour, whenever there is something to pay.
              if (hasLines && !(tuckBottom && _bottomOpen))
                Positioned(
                  bottom: 8,
                  right: tuckBottom ? 38 : 8,
                  child: _FloatingPay(label: tr('Pay {0}', [money(bill!.dueMinor)]), onPay: _pay),
                ),
              if (tuckBottom)
                Positioned(
                  bottom: 8,
                  right: 0,
                  left: _bottomOpen ? _sideSaleWidth(MediaQuery.sizeOf(context)) + 16 : null,
                  child: _EdgeTab(
                    open: _bottomOpen,
                    what: tr('the other keys'),
                    onToggle: () => setState(() => _bottomOpen = !_bottomOpen),
                    bar: SizedBox(
                      height: 48,
                      child: ProgrammedStrip(
                        bar: bottom,
                        actions: actions,
                        minKey: 92,
                        iconsOnly: true,
                        // Pay at the end of the row, where it always is.
                        withoutPay: !hasPay(bottom),
                        onKeyDone: () => setState(() => _bottomOpen = false),
                      ),
                    ),
                  ),
                ),
              if (tucked)
              Positioned(
                top: 8,
                right: 0,
                left: _topOpen ? 8 : null,
                child: _EdgeTab(
                  open: _topOpen,
                  what: tr('the top keys'),
                  onToggle: () => setState(() => _topOpen = !_topOpen),
                  bar: SizedBox(
                    height: 44,
                    child: ProgrammedStrip(
                      bar: top,
                      actions: actions,
                      minKey: 92,
                      inline: true,
                      onKeyDone: () => setState(() => _topOpen = false),
                    ),
                  ),
                ),
              ),
            ]),
    );
  }

  /// A phone turned on its side: wider than tall, and too short for the
  /// upright layout's tiles and bar (an iPhone is 320 to 440 points high).
  static bool _phoneOnItsSide(BoxConstraints box) => box.maxWidth > box.maxHeight && box.maxHeight < 560;

  /// The bills open on this device: the current sale, and every table with
  /// something on it, for the chips.
  List<Bill> _openBills(TapState s, String? current) {
    final list = [
      for (final b in s.bills.values)
        if (b.heldBy == null && (b.id == current || (b.tableId != null && b.lines.isNotEmpty))) b,
    ]..sort((a, b) => (a.tableNumber ?? 0).compareTo(b.tableNumber ?? 0));
    // Only worth a row when there is more than one, or the one is a table.
    if (list.length == 1 && list.first.tableId == null) return const [];
    return list;
  }

  /// Long press on an item: a manager's photo-and-price sheet, else the
  /// choices and a note when the venue allows it.
  ValueChanged<Product>? _longPressFor(TapState s) =>
      (s.clerk?.can(TillPermission.isManager) ?? false) || s.config.go.noteLongPress ? _longPress : null;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final home = s.config.home;
    // The back office's layout on every device (owner, 2026-10-28), laid out
    // for each: the till's rows and columns on an iPad or tablet, the same
    // keys a few to a row on a phone. Photo buttons by section are the back
    // office's other choice (Vesopa Go options > Screens).
    // No products at all (a venue registered in Go that takes QR Pay and
    // Quick sale only, owner 2026-12-12): the day's takings, Quick sale, the
    // pay QR and the last payments, not an empty grid. Before the programmed
    // screens, whose keys would have nothing to sell.
    if (s.products.isEmpty) return const NoMenuHome();
    final form = formOf(context);
    final tillScreens = form == 'tablet' ? s.config.go.screensTablet == 'till' : s.config.go.screensPhone == 'till';
    if (home != null && tillScreens) return _programmed(s, home, phone: form == 'phone');
    final categories = [
      for (final c in s.categories)
        if (s.products.any((p) => p.category == c.id)) c,
    ];
    final selected = categories.any((c) => c.id == _category) ? _category! : categories.first.id;
    final colour = Color(categories.firstWhere((c) => c.id == selected).colour);
    final items = [for (final p in s.products) if (p.category == selected) p];

    // Photos on every button, laid out for each device (photo_menu.dart).
    final longPress = _longPressFor(s);
    void pick(String id) => setState(() => _category = id);
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 840;
      final tablet = form == 'tablet';
      final iphone = !tablet && defaultTargetPlatform == TargetPlatform.iOS;
      // A phone on its side (owner, 2026-11-26: "fix iphone landscape pages"):
      // the upright layout's two big tiles and floating bar left room for half
      // a row. As the till: categories down the left, three or more items a
      // row, and the sale in its own column on the right with Pay under it,
      // clear of the notch and the home bar.
      if (!tablet && _phoneOnItsSide(box)) {
        final saleWidth = box.maxWidth >= 800 ? 300.0 : 270.0;
        return SafeArea(
          top: false,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PhotoRail(categories: categories, selected: selected, onSelect: pick, width: 84),
            Expanded(
              child: LayoutBuilder(
                builder: (context, inner) => PhotoGrid(
                  items: items,
                  tint: colour,
                  columns: (inner.maxWidth / 150).floor().clamp(3, 5),
                  onPress: _press,
                  onLongPress: longPress,
                ),
              ),
            ),
            SizedBox(
              width: saleWidth,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainer,
                  border: Border(left: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
                ),
                child: SalePanel(onPay: _pay),
              ),
            ),
          ]),
        );
      }
      if (iphone) {
        final cat = categories.firstWhere((c) => c.id == selected);
        return Stack(children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: Text(cat.name, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
            ),
            PhotoChips(categories: categories, selected: selected, onSelect: pick),
            const SizedBox(height: 6),
            Expanded(child: PhotoGrid(items: items, tint: colour, columns: 2, square: true, bottomPad: 96, onPress: _press, onLongPress: longPress)),
          ]),
          Positioned(left: 12, right: 12, bottom: 12, child: SafeArea(top: false, child: _FloatingSale(onView: _viewSale, onPay: _pay))),
        ]);
      }
      final grid = PhotoGrid(items: items, tint: colour, columns: wide || tablet ? 0 : 2, onPress: _press, onLongPress: longPress);
      final rail = PhotoRail(categories: categories, selected: selected, onSelect: pick, width: wide || tablet ? 96 : 84);
      if (wide) {
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          rail,
          Expanded(child: grid),
          SizedBox(
            width: 380,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainer,
                border: Border(left: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
              ),
              child: SalePanel(onPay: _pay),
            ),
          ),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [rail, Expanded(child: grid)])),
        _SaleBar(onView: _viewSale, onPay: _pay),
      ]);
    });
  }
}

/// The top bar of a phone on its side: a slim tab at the right edge, or the
/// bar itself slid out from the right with an arrow to put it away.
class _EdgeTab extends StatelessWidget {
  const _EdgeTab({required this.open, required this.onToggle, required this.bar, required this.what});
  final bool open;
  final String what;
  final VoidCallback onToggle;
  final Widget bar;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tab = Material(
      color: scheme.surfaceContainerHighest,
      elevation: 4,
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
      child: InkWell(
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
        onTap: onToggle,
        child: Semantics(
          button: true,
          label: open ? tr('Hide {0}', [what]) : tr('Show {0}', [what]),
          excludeSemantics: true,
          child: SizedBox(
            width: 30,
            height: 48,
            child: Icon(open ? Icons.chevron_right_rounded : Icons.chevron_left_rounded, size: 24),
          ),
        ),
      ),
    );
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.centerRight,
      child: open
          ? Material(
              color: Theme.of(context).scaffoldBackgroundColor,
              elevation: 6,
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Row(children: [Expanded(child: bar), const SizedBox(width: 6), tab]),
              ),
            )
          : Align(alignment: Alignment.centerRight, child: tab),
    );
  }
}

/// Pay on a phone on its side: a pill at the bottom right, in the colour
/// chosen in Settings, over the keys (which scroll clear of it).
class _FloatingPay extends StatelessWidget {
  const _FloatingPay({required this.label, required this.onPay});
  final String label;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 48,
        child: FilledButton.icon(
          key: const ValueKey('floating-pay'),
          style: FilledButton.styleFrom(
            backgroundColor: Tp.lime,
            foregroundColor: Tp.onLime,
            elevation: 6,
            shadowColor: Colors.black,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          onPressed: onPay,
          icon: const Icon(Icons.credit_card_rounded),
          label: Text(label),
        ),
      );
}

/// The phone's bottom bar: the last thing rung up, then View Sale and Pay.
class _SaleBar extends ConsumerWidget {
  const _SaleBar({required this.onView, required this.onPay});
  final VoidCallback onView;

  /// Null when the venue's bottom bar has its own Pay key: one Pay only.
  final VoidCallback? onPay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(currentSaleProvider);
    final bill = ref.watch(tapProvider.select((s) => id == null ? null : s.bills[id]));
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final last = bill == null || bill.lines.isEmpty ? null : bill.lines.last;
    final count = bill?.lines.fold<int>(0, (n, l) => n + l.quantity) ?? 0;
    final empty = bill == null || bill.lines.isEmpty;
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              height: 24,
              child: last == null
                  ? Align(alignment: Alignment.centerLeft, child: Text(bill?.tableId != null ? tr('{0}: tap an item to add it', [bill!.name]) : tr('Tap an item to start a sale'), style: t.bodySmall))
                  : Row(children: [
                      // The table it is going on, first.
                      if (bill?.tableId != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(bill!.name, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w800, color: context.goLimeInk)),
                        ),
                      Expanded(
                        child: Text(
                          '${last.quantity > 1 ? '${last.quantity}× ' : ''}${last.product.name}${last.choices.isEmpty ? '' : ' (${last.choices.map((c) => c.name).join(', ')})'}',
                          overflow: TextOverflow.ellipsis,
                          style: t.bodyMedium,
                        ),
                      ),
                      Money(last.totalMinor, style: t.bodyMedium),
                    ]),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('view-sale'),
                  onPressed: empty ? null : onView,
                  child: Text(count == 0 ? tr('View Sale') : tr('View Sale ({0})', [count])),
                ),
              ),
              if (onPay != null) ...[
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('pay'),
                  onPressed: empty ? null : onPay,
                  child: Text(empty ? tr('Pay') : tr('Pay {0}', [money(bill.dueMinor)])),
                ),
              ),
              ],
            ]),
          ]),
        ),
      ),
    );
  }
}

/// The iPhone's sale, floating at the bottom within thumb reach.
class _FloatingSale extends ConsumerWidget {
  const _FloatingSale({required this.onView, required this.onPay});
  final VoidCallback onView;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(currentSaleProvider);
    final bill = ref.watch(tapProvider.select((s) => id == null ? null : s.bills[id]));
    final count = bill?.lines.fold<int>(0, (n, l) => n + l.quantity) ?? 0;
    final due = bill?.dueMinor ?? 0;
    return Material(
      color: const Color(0xEB232320),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: context.goLine)),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: count == 0 ? null : onView,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(count == 0 ? tr('Tap an item to start a sale') : tr('This sale · {0} item{1}', [count, count == 1 ? '' : 's']), style: TextStyle(color: context.goMuted, fontSize: 12)),
                Money(due, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              ]),
            ),
            FilledButton(
              key: const ValueKey('pay'),
              style: FilledButton.styleFrom(minimumSize: const Size(96, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              onPressed: count == 0 ? null : onPay,
              child: Text(tr('Pay')),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The till's open-bill chips: "Current £11.00", "Table 7 £22.95"; the one
/// on the screen lit, a tap puts another there.
class _OpenBillChips extends StatelessWidget {
  const _OpenBillChips({required this.bills, required this.current, required this.onPick});
  final List<Bill> bills;
  final String? current;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final b in bills)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Material(
                color: b.id == current ? Tp.lime : context.goCard,
                shape: StadiumBorder(side: BorderSide(color: b.id == current ? Tp.lime : context.goLine)),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => onPick(b.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(b.tableId == null ? tr('Current') : b.name,
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: b.id == current ? Tp.onLime : context.goText)),
                      const SizedBox(width: 6),
                      Text(money(b.dueMinor),
                          style: TextStyle(fontSize: 13, fontFeatures: Tp.tabular, color: b.id == current ? Tp.onLime : context.goMuted)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
}
