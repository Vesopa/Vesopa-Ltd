import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/staff_session.dart';
import '../data/price_level_controller.dart';
import '../main.dart';
import '../data/local/database.dart' show OrderLine;
import '../data/till_permissions.dart';
import 'card_machine_page.dart';
import 'play_page.dart';
import 'discount_dialog.dart';
import 'permission_gate.dart';
import 'sale_page.dart' show selectedLinesProvider;
import 'cash_drawer_sheets.dart';
import 'clock_sheet.dart';
import 'paid_out_sheet.dart';
import 'refund_page.dart';
import 'reprint_z_sheet.dart';
import 'wastage_sheet.dart';
import 'layout.dart';
import 'sign_on_pad.dart';
import 'staff_admin.dart';
import 'staff_drink_dialog.dart';
import 'theme.dart';
import 'widgets/basket_panel.dart' show money;
import 'till_actions.dart';
import 'widgets/pos_message.dart';
import 'price_level_sheet.dart';
import 'dinein_sheet.dart';
import 'kitchen_remote_page.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Till functions — the actions a clerk reaches for that are not part of ringing
/// up a sale: park the current bill, reprint, open the drawer for a no-sale, and
/// jump to the end-of-day reports.
///
/// Each function is wired to a real backend where one exists; where a function
/// needs hardware that may not be present (the cash drawer needs a printer set
/// up), it says so plainly rather than pretending to work.
class FunctionsPage extends ConsumerWidget {
  const FunctionsPage({
    super.key,
    required this.orderId,
    required this.onGoToReports,
    required this.onGoToReceipts,
    required this.onGoToTables,
    this.onGoToSale,
  });

  /// The bill currently on the sale screen, so "Save to table" can park it.
  final String orderId;
  final VoidCallback onGoToReports;
  final VoidCallback onGoToReceipts;
  final VoidCallback onGoToTables;

  /// Back to the bill, once a discount is on it.
  final VoidCallback? onGoToSale;

  /// A till key is a fixed size, like a key on a keyboard.
  ///
  /// This page used to be a three-column grid, so every tile grew with the
  /// window — on a desktop till that made eight ~600px slabs of flat colour,
  /// which is neither quicker to hit nor easier to read. Fixed tiles keep the
  /// same muscle memory at every window size; the *number of columns* changes
  /// instead, which is what a Wrap does for free.
  static const _tileWidth = 236.0;
  static const _tileHeight = 132.0;

  /// Past this the groups stop reading as columns and start reading as a wall.
  static const _contentMaxWidth = 1120.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = context.isPhone;

    // Grouped by what the clerk is trying to do. Eight unrelated keys in one
    // flat grid means reading all eight labels every time; four short groups
    // means reading one heading.
    final groups = <_Group>[
      _Group(tr('This sale'), [
        _Function(
          tr('Save to Table'),
          Icons.table_restaurant,
          Pos.teal,
          tr('Park this bill so you can start another.'),
          () => _saveToTable(context, ref),
        ),
        _Function(
          tr('Tables'),
          Icons.grid_view,
          Pos.purple,
          tr('Recall a parked bill, transfer or split it.'),
          onGoToTables,
        ),
        // Nicky, 2026-11-18: no item box on the bill. Highlight one or more
        // items and press Discount; with none highlighted it is the bill.
        _Function(
          tr('Discount'),
          Icons.percent,
          Pos.green,
          tr('Money off the highlighted items, or off the whole bill when none are highlighted. As a percentage or an amount.'),
          () => unawaited(_discount(context, ref)),
        ),
      ]),
      // Reachable whether or not anything is waiting. The badge on the bar
      // draws nothing when the list is empty — which is right, a permanent zero
      // is noise — so without an entry here a clerk who wanted to check would
      // have nowhere to look.
      _Group(tr('Dine-in'), [
        _Function(
          tr('Table Orders'),
          Icons.qr_code_2,
          Pos.amber,
          tr('What customers have sent from the codes on their tables.'),
          () => unawaited(showDineInOrders(context)),
        ),
      ]),
      // The kitchen screen, run from the till (2026-10-17): for a kitchen TV
      // nobody can touch. Size, touch, widgets, and bump, recall and rush.
      _Group(tr('Kitchen'), [
        _Function(
          tr('Kitchen Screen'),
          Icons.soup_kitchen_outlined,
          Pos.orange,
          tr('Run the kitchen screen: orders, size, touch and widgets.'),
          () => unawaited(showKitchenRemote(context)),
        ),
      ]),
      _Group(tr('Receipts'), [
        _Function(
          tr('Reprint Last'),
          Icons.receipt_long,
          Pos.indigo,
          tr('Another copy of the most recent sale.'),
          () => TillActions.reprintLastReceipt(context, ref),
        ),
        _Function(
          tr('Receipt History'),
          Icons.history,
          Pos.cyan,
          tr('Browse and reprint any earlier sale.'),
          onGoToReceipts,
        ),
        // A drink bought for staff prints a slip with a code (2026-10-30);
        // this is where the code is typed when the slip will not scan.
        _Function(
          tr('Staff Drink'),
          Icons.local_bar,
          Pos.green,
          tr('Redeem a staff drink slip by typing its code.'),
          () => unawaited(redeemStaffDrink(context, ref)),
        ),
      ]),
      _Group(tr('Cash & card'), [
        // The float has been on the session and printed on the Z since sessions
        // existed, and there has never been a way to enter it. It was always
        // zero, so "cash expected" was always the takings rather than what
        // should actually be in the drawer.
        _Function(
          tr('Float'),
          Icons.savings_outlined,
          Pos.teal,
          tr('What is being put in the drawer to start the shift.'),
          () => unawaited(_setFloat(context, ref)),
        ),
        // Money out of the drawer. Under the refund key, and the no-receipt
        // path under a manager's on top of it — see RefundPage.
        _Function(
          tr('Refund'),
          Icons.undo,
          Pos.red,
          tr('Give money back, off a receipt or without one.'),
          () => unawaited(showRefund(context, ref)),
        ),
        _Function(
          tr('No Sale'),
          Icons.point_of_sale,
          Pos.amber,
          tr('Open the drawer without ringing up a sale.'),
          () => TillActions.openCashDrawer(context, ref),
        ),
        // The other way money leaves the drawer without a sale. Recorded as
        // an expense so the Z's cash-expected line comes down by it, and sent
        // up for the Expenses report -- see paid_out_sheet.dart.
        _Function(
          tr('Paid Out'),
          Icons.payments_outlined,
          Pos.red,
          tr('Pay somebody out of the drawer — the window cleaner, a taxi — and record who and why.'),
          () => unawaited(showPaidOut(context, ref)),
        ),
        // And the other way: money put in that is not a sale (2026-10-26).
        _Function(
          tr('Paid In'),
          Icons.savings_outlined,
          Pos.green,
          tr('Put money into the drawer that is not a sale — change from the bank, a float top-up — so the Z expects it.'),
          () => unawaited(showPaidIn(context, ref)),
        ),
        // The card machine's own end of day can only be started from the till
        // on an integrated reader, so it needs a key of its own or the venue
        // cannot cash the machine up.
        _Function(
          tr('Card Machine'),
          Icons.contactless,
          Pos.brandDeep,
          tr('End of day, balances and refunds on the PDQ.'),
          () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const CardMachinePage()),
          ),
        ),
      ]),
      _Group(tr('Stock'), [
        // Wastage is seen at the counter and forgotten by the back office,
        // which is why the key is here. The till moves no stock itself; the
        // event goes up and the back office takes it off the shelf.
        _Function(
          tr('Wastage'),
          Icons.delete_sweep_outlined,
          Pos.amber,
          tr('Record something dropped, spilled or sent back, so it comes off the stock and onto the Wastage Report.'),
          () => unawaited(showWastage(context, ref)),
        ),
      ]),
      _Group(tr('Terminal'), [
        // Vesopa Play (2026-12-19): the venue's Spotify / Apple Music and the speakers.
        _Function(
          tr('Vesopa Play'),
          Icons.queue_music,
          Pos.green,
          tr('The venue\'s music: choose songs and playlists, and which speaker plays them.'),
          () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const PlayPage()),
          ),
        ),
        // The same key as Settings › Refresh Data, put where staff actually
        // are. A manager who has just changed a price is standing at the till
        // asking why it has not changed, and Settings is three taps and a
        // different mental mode away.
        _Function(
          tr('Refresh Data'),
          Icons.sync,
          Pos.teal,
          tr('Pull the latest products, prices, deals and staff from the back office, and send anything this till still has queued.'),
          () => TillActions.refreshData(context, ref),
        ),
      ]),
      _Group(tr('Pricing'), [
        // "…or a setting on the till in functions to swap price levels."
        // This is that setting, in the place it was asked for.
        // The key says which level the till is ON, in the venue's own words.
        // "Price Level" is the name of a setting; "Price Level — Happy Hour"
        // is an answer to the question a clerk actually has, which is what
        // this till is charging right now.
        _Function(
          _priceLevelKeyLabel(ref),
          Icons.sell_outlined,
          Pos.teal,
          tr('Switch this terminal between the six prices a product can carry — a happy hour, a function tariff, a staff rate. Bills already open keep what they were rung up at.'),
          () => showPriceLevelSheet(context, ref),
        ),
      ]),
      _Group(tr('End of day'), [
        _Function(
          tr('X Report'),
          Icons.refresh,
          Pos.blue,
          tr('Read the period\'s takings without closing it.'),
          onGoToReports,
        ),
        _Function(
          tr('Z Report'),
          Icons.lock_clock,
          Pos.red,
          tr('Close the trading period and reset the totals.'),
          onGoToReports,
        ),
        // A Z is the document a venue hands their accountant, and it is printed
        // once on thermal paper beside a cash drawer. "The printer had no
        // paper", "it printed and somebody binned it" and "we need last
        // Tuesday's again" are all ordinary Monday mornings, and until now none
        // of them had an answer.
        _Function(
          tr('Reprint Z'),
          Icons.print,
          Pos.indigo,
          tr('Another copy of a Z report from the last few days.'),
          () => showReprintZSheet(context, ref),
        ),
      ]),
    ];

    // Starting and ending a shift belong on this page as well as the rail:
    // mid-service actions are what staff come here for, and handing the till to a
    // colleague is one of them. Shown only where the venue uses sign-on and this
    // terminal can actually check a PIN.
    final staffSession = ref.watch(staffSessionProvider);
    final usesSignOn = ref.watch(tillSettingsProvider).idleRequirePin &&
        ref.watch(canSignOnProvider);

    if (usesSignOn) {
      groups.add(
        _Group(tr('Shift'), [
          // Offered whether or not somebody is on, and that is the change: the
          // common case mid-service is a colleague stepping in for one sale,
          // and making them lock the till, wait for the screensaver and type
          // into it was three steps for something that should be one.
          _Function(
            tr('Sign On'),
            Icons.login,
            Pos.brandDeep,
            staffSession.signedOn
                ? tr('Hand the till to somebody else. The bill on screen is left exactly as it is.')
                : tr('Enter your PIN to start a shift. Everything you ring up is recorded against your name.'),
            () => showSignOnPad(context, ref),
          ),
          if (staffSession.signedOn)
            _Function(
              tr('Sign Off'),
              Icons.how_to_reg_outlined,
              Pos.graphite,
              tr('Lock the till and hand it to the next member of staff. The bill on screen is left exactly as it is.'),
              () => ref.read(staffSessionProvider.notifier).signOff(),
            ),
          // The shift itself. A different question from the two above, and the
          // reason it is its own key: signing on says "I am about to ring
          // something up on this machine" and happens twenty times a service;
          // this is what a wage is paid against.
          //
          // Two keys, because there are two jobs and they belong to different
          // people. The bar's Clock key punches whoever is signed on and shows
          // their own hours in green or red — that is the twenty-times-a-day
          // case. This is the other one: everybody at the venue, who is on, and
          // the ability to punch somebody else, which needs their PIN. The
          // venue asked for exactly this split — "the list you got now would be
          // good for managers to see a full list in the functions screen".
          _Function(
            tr('Staff On Shift'),
            Icons.groups_outlined,
            Pos.graphite,
            tr('Everybody at the venue and who is currently clocked in. To start or end your own shift, use the Clock key on the bar.'),
            () => showClockSheet(context, ref),
          ),
          // Taking somebody on, from the counter. Asked for by name: "ability
          // to add staff members from the function screen". It sits in this
          // group because it is the same subject as the two keys above it, and
          // it needs a manager for the same reason a void does.
          _Function(
            tr('Add Staff'),
            Icons.person_add_alt,
            Pos.brandDeep,
            tr('Take somebody on and give them a PIN or a card, without walking to the back office. A card that has been lost can be replaced here too.'),
            () => unawaited(showStaffAdmin(context, ref)),
          ),
        ]),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.all(phone ? 12 : 20),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _contentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  tr('Functions'),
                  style: TextStyle(
                    fontSize: phone ? 22 : 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 18),
                child: Text(
                  tr('Everything that is not ringing up a sale.'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              // The groups themselves wrap too. Stacked one per row they left
              // the right half of a desktop till empty and pushed End of day
              // below the fold; two to a row fills the width and keeps every
              // key on one screen.
              Wrap(
                spacing: 30,
                runSpacing: 22,
                children: [
                  for (final group in groups)
                    SizedBox(
                      width: phone
                          ? MediaQuery.sizeOf(context).width - 24
                          : _tileWidth * 2 + 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _GroupHeading(group.title),
                          // Tiles at a width their names and hints can be
                          // read at, wrapping onto more rows, rather than
                          // every tile of a big group squeezed into one row
                          // ("Ref...", "Pai...": the owner, 2026-10-30).
                          LayoutBuilder(
                            builder: (context, box) {
                              const gap = 12.0;
                              const minTile = 160.0;
                              final n = group.functions.length;
                              final fit = ((box.maxWidth + gap) / (minTile + gap)).floor().clamp(1, n);
                              final tile = (box.maxWidth - gap * (fit - 1)) / fit;
                              return Wrap(
                                spacing: gap,
                                runSpacing: gap,
                                children: [
                                  for (final f in group.functions)
                                    SizedBox(
                                      width: tile,
                                      height: _tileHeight,
                                      child: _FunctionTile(f),
                                    ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// "Save Memory" — park the current bill against a table number so the clerk
  /// can begin a fresh sale and come back to this one from Tables.
  Future<void> _setFloat(BuildContext context, WidgetRef ref) async {
    final minor = await showFloatSheet(context, ref);
    if (minor == null || !context.mounted) return;
    PosMessenger.success(context, tr('Float set to {0}.', [money(minor)]));
  }

  /// Discount the highlighted lines, or the bill when none are highlighted.
  ///
  /// A percentage comes off every highlighted line at that rate; an amount is
  /// shared across them by price, the pennies left over going to the last,
  /// so the lines add up to exactly what the clerk keyed.
  Future<void> _discount(BuildContext context, WidgetRef ref) async {
    if (!await allowed(context, ref, TillPermission.discount)) return;
    if (!context.mounted) return;
    final repo = ref.read(orderRepositoryProvider);
    final lines = await repo.watchLines(orderId).first;
    if (!context.mounted) return;
    if (lines.isEmpty) {
      _toast(context, tr('Nothing to discount — this bill is empty.'));
      return;
    }
    final picked = ref.read(selectedLinesProvider.notifier).forOrder(orderId);
    final chosen = [
      for (final l in lines)
        if (picked.contains(l.id)) l,
    ];
    int gross(OrderLine l) => (l.unitPriceMinor * l.quantity).round();

    if (chosen.isEmpty) {
      final order = await repo.watchOrder(orderId).first;
      if (!context.mounted) return;
      final base = lines.fold<int>(0, (t, l) => t + gross(l));
      final choice = await showDiscountDialog(
        context,
        subtotalMinor: base,
        title: tr('Discount the bill'),
        current: order.manualDiscountMinor > 0
            ? DiscountChoice(
                mode: DiscountMode.amount,
                value: order.manualDiscountMinor / 100,
                amountMinor: order.manualDiscountMinor,
              )
            : null,
      );
      if (choice == null || !context.mounted) return;
      await repo.applyDiscount(orderId, choice.amountMinor);
      if (!context.mounted) return;
      _toast(context, choice.amountMinor > 0 ? tr('{0} the bill.', [choice.label]) : tr('Discount taken off the bill.'));
      onGoToSale?.call();
      return;
    }

    final base = chosen.fold<int>(0, (t, l) => t + gross(l));
    final choice = await showDiscountDialog(
      context,
      subtotalMinor: base,
      title: chosen.length == 1
          ? tr('Discount {0}', [chosen.first.name])
          : tr('Discount {0} items', [chosen.length]),
    );
    if (choice == null || !context.mounted) return;
    var left = choice.amountMinor.clamp(0, base);
    for (var i = 0; i < chosen.length; i++) {
      final l = chosen[i];
      final int off;
      if (choice.mode == DiscountMode.percent) {
        off = (gross(l) * choice.value / 100).round().clamp(0, gross(l));
      } else if (i == chosen.length - 1) {
        off = left.clamp(0, gross(l));
      } else {
        off = base == 0 ? 0 : (choice.amountMinor * gross(l) / base).round().clamp(0, gross(l));
      }
      left -= off;
      await repo.setLineDiscount(orderId, l.id, off);
    }
    ref.read(selectedLinesProvider.notifier).clear();
    if (!context.mounted) return;
    _toast(
      context,
      choice.amountMinor > 0
          ? '${choice.label} ${chosen.length == 1 ? chosen.first.name : '${chosen.length} items'}.'
          : tr('Discount taken off.'),
    );
    onGoToSale?.call();
  }

  Future<void> _saveToTable(BuildContext context, WidgetRef ref) async {
    final lines = await ref.read(orderRepositoryProvider).watchLines(orderId).first;
    if (!context.mounted) return;
    if (lines.isEmpty) {
      _toast(context, tr('Nothing to save — this bill is empty.'));
      return;
    }

    final number = await _askTableNumber(context);
    if (number == null || !context.mounted) return;

    // No room: this path asks for a bare number rather than showing the plan,
    // so there is nothing to place it in. Honest as a null — the kitchen card
    // falls back to finding the number on the plan, as it always did.
    await ref.read(tableRepositoryProvider).park(orderId, number);
    if (!context.mounted) return;
    _toast(context, tr('Saved to table {0}.', [number]));
    onGoToTables();
  }

  Future<int?> _askTableNumber(BuildContext context) async {
    final controller = TextEditingController();
    return showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Save to which table?')),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: tr('Table number')),
          onSubmitted: (v) => Navigator.pop(context, int.tryParse(v)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, int.tryParse(controller.text)),
            child: Text(tr('Save')),
          ),
        ],
      ),
    );
  }

  void _toast(BuildContext context, String message) {
    PosMessenger.info(context, message);
  }
}

class _Function {
  const _Function(
    this.label,
    this.icon,
    this.color,
    this.hint,
    this.onTap,
  );
  final String label;
  final IconData icon;
  final Color color;
  final String hint;
  final VoidCallback onTap;
}

/// A set of related keys, under one heading.
class _Group {
  const _Group(this.title, this.functions);
  final String title;
  final List<_Function> functions;
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Divider(height: 1, color: scheme.outlineVariant)),
        ],
      ),
    );
  }
}

class _FunctionTile extends StatelessWidget {
  const _FunctionTile(this.function);
  final _Function function;

  @override
  Widget build(BuildContext context) {
    // These colours span amber to indigo, so the label works out its own
    // contrast. White on Pos.amber was under 2:1 — unreadable on a bright
    // counter, and the new palette only made that worse.
    final ink = Pos.inkOn(function.color);

    return Material(
      color: function.color,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: function.onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: ink.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(function.icon, color: ink, size: 20),
              ),
              const Spacer(),
              Text(
                function.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                function.hint,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink.withValues(alpha: 0.78),
                  fontSize: 11.5,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Price Level key's label, carrying the level the till is charging.
///
/// A venue that has named nothing gets "Price Level", exactly as before —
/// "Price Level — Price 1" would be a key repeating itself. A venue that has
/// named one gets the name, which is the whole of what was asked for.
String _priceLevelKeyLabel(WidgetRef ref) {
  final level = ref.watch(currentPriceLevelProvider);
  final named = ref.watch(priceLevelNamesProvider).nameFor(level);
  return named == 'Price $level' ? tr('Price Level') : tr('Price Level — {0}', [named]);
}
