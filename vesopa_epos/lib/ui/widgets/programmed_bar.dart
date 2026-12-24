import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/fonts.dart';
import '../../data/local/database.dart';
import '../../data/modifiers.dart';
import '../../data/page_highlight.dart';
import '../../data/screens.dart';
import '../../data/staff_session.dart';
import '../../main.dart';
import '../shell.dart' show SyncStatusBadge;
import '../../data/price_level_controller.dart';
import '../theme.dart';
import 'basket_panel.dart' show money;
import 'clock_punch_button.dart';
import 'here_bar.dart';
import '../dinein_sheet.dart';
import 'open_bills_strip.dart';
import 'print_status.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// What the bar needs to know about the sale it is sitting on.
///
/// Passed in rather than read from providers here, because these four things
/// are the sale page's own state — which bill is on the till, what it comes to,
/// which screen is open — and a bar that went looking for them itself would be
/// a second answer to a question that already has one.
class BarLive {
  const BarLive({
    required this.currentOrderId,
    required this.currentOrder,
    required this.totalMinor,
    required this.screenName,
    required this.onSwitchOrder,
    this.screenId,
    this.section,
    this.allowEmptyPay = false,
    this.closeAtZero = false,
  });

  final String currentOrderId;
  final Order? currentOrder;
  final int totalMinor;

  /// The name of the sale screen currently open, for the `screen_name` key.
  final String screenName;

  /// The sale screen currently open, when it is a programmed one. A page key
  /// on the bar that points at it is drawn as "you are here" (2026-10-01).
  final int? screenId;

  /// The nav section the till is showing ('Sale', 'Tickets', ...), when the
  /// bar knows it. A `go_*` key for that section is drawn as "you are here",
  /// in the same page highlight a page key gets.
  final String? section;

  final void Function(String orderId) onSwitchOrder;

  /// The venue lets Pay open the payment screen on an empty check.
  final bool allowEmptyPay;

  /// Pay closes this bill at £0.00: it has items worth nothing, or it is
  /// sitting on a table with nothing left on it.
  final bool closeAtZero;
}

/// The nav section each `go_*` key opens, by the section's label in the
/// rail. One list, read by the bar's highlight and by the two places that act
/// on the keys (the sale page and the top bar off it).
const goSections = <String, String>{
  'go_sale': 'Sale',
  'go_tables': 'Table',
  'go_receipts': 'Receipts',
  'go_reports': 'Reports',
  'go_products': 'Product',
  'go_functions': 'Functions',
  'go_settings': 'Settings',
  // The gate, for a venue with Events & tickets (tickets_page.dart).
  'go_tickets': 'Tickets',
};

/// A venue's own top or bottom bar, drawn.
///
/// The alternative to the two strips the till has always shown: the live list
/// of open bills across the top, and Void / Cancel / Save Table … Pay across
/// the bottom. Which one a venue gets is `TillSettings.topBarScreenId` and
/// `bottomBarScreenId` — null means the built-in, and the sale page keeps its
/// old rendering. See `docs/screen-programming.md` §9.
///
/// A bar is a screen, so this is [ProgrammedGrid] with two differences:
///
///   * **Height is fixed per row, not derived from the space.** A bar is as
///     tall as a bar. Sizing it from the box the way the grid does would let a
///     one-row bar grow to fill half a till.
///   * **Some keys draw rather than wait.** `open_bills` is the strip of open
///     tables; `clock`, `order_total`, `staff_name`, `venue_name`,
///     `sync_status` and `screen_name` are the furniture around it. Without
///     those a venue that programmed a top bar would lose the ability to run
///     two bills at once — which is the whole reason the top bar exists.
///
/// **Nothing here may fail to draw**, for the reason given on the grid: a
/// layout is arranged in an office weeks before a clerk stands in front of it,
/// and everything it points at can be deleted in between.
class ProgrammedBar extends ConsumerWidget {
  const ProgrammedBar({
    super.key,
    required this.bar,
    required this.screens,
    required this.products,
    required this.live,
    required this.onProduct,
    required this.onPage,
    required this.onFunction,
    required this.onModifier,
    this.modifiers = const {},
    this.showPrices = true,
    this.onSaleScreen = true,
  });

  final TillScreen bar;
  final ScreenSet screens;
  final Map<int, Product> products;
  final BarLive live;

  final void Function(Product) onProduct;
  final void Function(TillScreen) onPage;
  final void Function(String functionKey) onFunction;

  /// A key that asks one of the venue's modifier questions against the bill.
  final void Function(ModifierGroup) onModifier;

  /// The questions this venue asks, by id. See [ProgrammedGrid.modifiers].
  final Map<int, ModifierGroup> modifiers;

  final bool showPrices;

  /// Whether this bar is sitting on the sale screen.
  ///
  /// The top bar is drawn on every section now — Tables, Reports, Settings and
  /// the rest — because it is the till's only bar and the page selector at its
  /// left is how staff move between them. Off the sale screen there is no bill
  /// in front of the clerk, so the keys that act on one are drawn and dimmed
  /// rather than hidden: a Pay key that vanishes on Reports and comes back on
  /// Sale is a bar that appears to be broken, and one that still fires would
  /// take a payment from a screen the clerk cannot see the bill on.
  ///
  /// What stays live is what still means something anywhere: the navigation
  /// keys, ending a shift, and every widget — the open-bills strip included, so
  /// a clerk can pick a table up from the Reports page and be taken to it.
  final bool onSaleScreen;

  /// The keys that mean the same thing on every section.
  ///
  /// Navigation and the end of a shift. Everything else on a bar either acts on
  /// the bill in front of the clerk or rings something onto it, and neither is
  /// a thing to do from a screen that is not showing it.
  static const _anywhere = <String>{
    'go_sale',
    'go_tables',
    'go_receipts',
    'go_reports',
    'go_products',
    'go_functions',
    'go_settings',
    'go_tickets',
    'sign_off',
    // Handing the till over, and the time clock. Neither touches the bill, and
    // both are things a member of staff arriving mid-service needs from
    // whichever screen the till happens to be showing.
    'sign_on',
    'clock_in_out',
    // Locking the customer screen acts on a different machine entirely, so it
    // means the same thing from every section.
    'display_lock',
  };

  /// One row of bar. Matches the built-in action bar's key height closely
  /// enough that switching a venue over does not move the sale grid under a
  /// clerk's hand.
  static const rowHeight = 58.0;
  static const _gap = 6.0;

  /// Below this a key stops being reliably hittable with a thumb on a busy
  /// counter — the same figure, for the same reason, as PosActionBar's
  /// `_minKeyWidth`.
  ///
  /// A bar is laid out in an office against a counter terminal and then met on
  /// whatever the venue happens to be holding. Twelve keys across a handheld is
  /// 30px each, which is a bar a clerk cannot use and cannot fix. So the bar
  /// keeps the width it was given and scrolls sideways instead of shrinking —
  /// the same trade the open-bills strip makes, and the one that leaves the
  /// venue's layout intact rather than silently rearranging it.
  static const _minKeyWidth = 72.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = PayPalette.of(context);
    final covered = bar.covered;

    return Material(
      color: pal.canvas,
      child: SafeArea(
        top: bar.surface != ScreenSurface.bottomBar,
        bottom: bar.surface == ScreenSurface.bottomBar,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: SizedBox(
            height: bar.rows * rowHeight + (bar.rows - 1) * _gap,
            child: LayoutBuilder(
              builder: (context, box) {
                final natural =
                    (box.maxWidth - _gap * (bar.cols - 1)) / bar.cols;
                final cellW = natural < _minKeyWidth ? _minKeyWidth : natural;
                final width = cellW * bar.cols + _gap * (bar.cols - 1);

                Widget keyFor(ScreenButton button) => _BarKey(
                      button: button,
                      screens: screens,
                      priceLevelLabel: ref
                          .watch(priceLevelNamesProvider)
                          .nameFor(ref.watch(currentPriceLevelProvider)),
                      product: button.pluId == null ? null : products[button.pluId],
                      live: live,
                      pal: pal,
                      showPrices: showPrices,
                      onSaleScreen: onSaleScreen,
                      onProduct: onProduct,
                      onPage: onPage,
                      onFunction: onFunction,
                      onModifier: onModifier,
                      group: button.modifierGroupId == null ? null : modifiers[button.modifierGroupId],
                    );

                // A one-row bar with more keys than room: the keys that fit,
                // an arrow for the rest, and Pay where it always is, at the
                // right (the owner, 2026-10-30), rather than a strip a clerk
                // can drag sideways by accident.
                if (natural < _minKeyWidth && bar.rows == 1) {
                  final ordered = [
                    for (var c = 0; c < bar.cols; c++)
                      if (!covered.contains('0:$c'))
                        if (bar.at(0, c) case final b? when b.kind != ScreenButtonKind.blank) b,
                  ];
                  return _OverflowBar(keys: ordered, keyFor: keyFor, unit: _minKeyWidth, gap: _gap, height: rowHeight, pal: pal);
                }

                final keys = <Widget>[];
                for (var r = 0; r < bar.rows; r++) {
                  for (var c = 0; c < bar.cols; c++) {
                    if (covered.contains('$r:$c')) continue;
                    final button = bar.at(r, c);
                    if (button == null) continue;
                    // A space the venue set aside and has not filled in yet.
                    // It holds its ground — the cells under its span are already
                    // skipped as covered — and draws nothing. A key a clerk can
                    // see and cannot press is worse than a gap.
                    if (button.kind == ScreenButtonKind.blank) continue;

                    keys.add(
                      Positioned(
                        left: c * (cellW + _gap),
                        top: r * (rowHeight + _gap),
                        width:
                            cellW * button.colSpan +
                            _gap * (button.colSpan - 1),
                        height:
                            rowHeight * button.rowSpan +
                            _gap * (button.rowSpan - 1),
                        child: _BarKey(
                          button: button,
                          screens: screens,
                          // What this venue calls the level the till is
                          // charging, so the key reads "Happy Hour" rather
                          // than "Price level".
                          priceLevelLabel: ref
                              .watch(priceLevelNamesProvider)
                              .nameFor(ref.watch(currentPriceLevelProvider)),
                          product: button.pluId == null
                              ? null
                              : products[button.pluId],
                          live: live,
                          pal: pal,
                          showPrices: showPrices,
                          onSaleScreen: onSaleScreen,
                          onProduct: onProduct,
                          onPage: onPage,
                          onFunction: onFunction,
                          onModifier: onModifier,
                          group: button.modifierGroupId == null
                              ? null
                              : modifiers[button.modifierGroupId],
                        ),
                      ),
                    );
                  }
                }

                final stack = SizedBox(
                  width: width,
                  child: Stack(children: keys),
                );
                // Only scrollable when it has to be. A bar that fits is an
                // ordinary bar, and wrapping every one of them in a scroll view
                // would let a clerk drag the whole strip sideways by accident
                // while reaching for Pay.
                return natural < _minKeyWidth
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: stack,
                      )
                    : stack;
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// One key on a bar — or one live display, which is not a key at all.
class _BarKey extends ConsumerWidget {
  const _BarKey({
    required this.button,
    required this.screens,
    required this.priceLevelLabel,
    required this.product,
    required this.live,
    required this.pal,
    required this.showPrices,
    required this.onSaleScreen,
    required this.onProduct,
    required this.onPage,
    required this.onFunction,
    required this.onModifier,
    required this.group,
  });

  final ScreenButton button;
  final ScreenSet screens;

  /// What the venue calls the price level this till is currently charging.
  ///
  /// Resolved by the bar rather than looked up here, because every key on the
  /// bar is rebuilt when the level changes and a watch per key would be one
  /// subscription per button.
  final String priceLevelLabel;
  final Product? product;

  /// The question this key asks, when it is that kind of key.
  final ModifierGroup? group;

  final BarLive live;
  final PayPalette pal;
  final bool showPrices;

  /// See [ProgrammedBar.onSaleScreen].
  final bool onSaleScreen;

  final void Function(Product) onProduct;
  final void Function(TillScreen) onPage;
  final void Function(String) onFunction;
  final void Function(ModifierGroup) onModifier;

  /// The keys that draw something live instead of waiting to be pressed.
  ///
  /// Mirrors the widget group of BAR_KEYS in vesopa_server/src/screens.js. A
  /// key not in here is an ordinary button; a key in here is never pressed, so
  /// it is deliberately checked before anything works out an onTap.
  static const _widgets = <String>{
    'open_bills',
    'order_total',
    'clock',
    // Not a plain function key any more. It reports the signed-on member of
    // staff's own shift — green with the time they started, red with the time
    // they finished — which is a thing to draw rather than a label to print.
    'clock_in_out',
    'venue_name',
    'staff_name',
    'sync_status',
    'print_status',
    // Orders waiting from customers' phones. A widget rather than a function
    // key because it reports a count as well as being pressed — and because a
    // venue that has laid out its own top bar never sees the built-in badges,
    // so without this there would be venues with no way to know an order had
    // arrived.
    'dinein_orders',
    'screen_name',
    'spacer',
  };

  /// The icon a function key wears when the venue has not given it a face.
  ///
  /// The same icons the built-in bar uses, so a venue that rebuilds its bar
  /// from the preset gets the bar it already had rather than a row of words.
  static const _icons = <String, IconData>{
    'pay': Icons.credit_card,
    'void': Icons.backspace_outlined,
    'cancel': Icons.block,
    'save_table': Icons.table_restaurant,
    'new_bill': Icons.note_add,
    'last_bill': Icons.receipt_long,
    'staff_drink': Icons.local_bar,
    'qty': Icons.tag,
    'note': Icons.edit_note,
    'covers': Icons.people,
    'customer': Icons.person,
    'open_drawer': Icons.point_of_sale,
    'print_bill': Icons.print,
    'go_sale': Icons.sell,
    'go_tables': Icons.grid_view,
    'go_receipts': Icons.receipt_long,
    'go_reports': Icons.bar_chart,
    'go_products': Icons.shopping_bag,
    'go_functions': Icons.exit_to_app,
    'go_settings': Icons.settings,
    'go_tickets': Icons.confirmation_number,
    'sign_off': Icons.logout,
    'sign_on': Icons.login,
    'clock_in_out': Icons.schedule,
    'display_lock': Icons.lock_outline,
    'price_level': Icons.sell_outlined,
    'table_plan': Icons.table_bar,
    'price_check': Icons.search,
    'product_search': Icons.manage_search,
    'price_override': Icons.price_change,
    'refund': Icons.undo,
    'split': Icons.call_split,
    'transfer': Icons.swap_horiz,
  };

  /// Mirrors the labels the back office offers. A key not in here still draws —
  /// as its raw key, dimmed — so a till running an older release than the back
  /// office shows an inert key rather than failing to parse the bar.
  static const _names = <String, String>{
    'pay': 'Pay',
    'void': 'Void',
    'cancel': 'Cancel',
    'save_table': 'Save Table',
    'new_bill': 'New bill',
    'last_bill': 'Last Bill',
    'staff_drink': 'Staff Drink',
    'qty': 'Quantity',
    'note': 'Notes',
    'covers': 'Covers',
    'customer': 'Customer',
    'open_drawer': 'No Sale',
    'print_bill': 'Print',
    'go_sale': 'Sale',
    'go_tables': 'Tables',
    'go_receipts': 'Receipts',
    'go_reports': 'Reports',
    'go_products': 'Products',
    'go_functions': 'Functions',
    'go_settings': 'Settings',
    'go_tickets': 'Tickets',
    'sign_off': 'Sign off',
    'sign_on': 'Sign on',
    'clock_in_out': 'Clock in / out',
    'price_level': 'Price level',
    'table_plan': 'Table Plan',
    'price_check': 'Price Check',
    'product_search': 'Search',
    'price_override': 'Override',
    'refund': 'Refund',
    'split': 'Split',
    // Both were offered by the back office and missing here, so they drew as
    // their raw key: "transfer" in lower case (Pontardawe RFC, 2026-10-14).
    'transfer': 'Transfer',
    'display_lock': 'Lock display',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = button.functionKey;
    if (button.kind == ScreenButtonKind.function &&
        key != null &&
        _widgets.contains(key)) {
      return _display(context, ref, key);
    }
    // Only a key with a font of its own. The venue's font is on the theme, so
    // everything else on this bar inherits it the way the rest of the app does.
    final library = ref.watch(fontsProvider).value ?? FontLibrary.empty;
    return _key(
      context,
      library.familyFor(button.fontFamily),
      ref.watch(tillSettingsProvider).pageHighlight,
    );
  }

  // -------------------------------------------------------------------------
  // The live displays
  // -------------------------------------------------------------------------

  Widget _display(BuildContext context, WidgetRef ref, String key) {
    // A spacer is the one key that draws nothing at all. Deliberately not an
    // empty cell: an empty cell is where a venue has not put anything, and a
    // spacer is where it has decided nothing goes — which it can then colour,
    // and which stops the keys either side of it drifting together when the
    // bar is laid out again.
    if (key == 'spacer') {
      return button.fill == null
          ? const SizedBox.shrink()
          : DecoratedBox(
              decoration: BoxDecoration(
                color: button.fill,
                borderRadius: BorderRadius.circular(10),
              ),
            );
    }

    if (key == 'open_bills') {
      // No Material or padding of its own — the chips bring their own colour,
      // and a coloured slab behind them fights every one of them.
      return OpenBillsStrip(
        currentOrderId: live.currentOrderId,
        currentOrder: live.currentOrder,
        onSwitch: live.onSwitchOrder,
        // The whole height of the bar, so the chips line up with the keys
        // beside them (the owner, 2026-10-30).
        padding: const EdgeInsets.symmetric(horizontal: 2),
      );
    }

    // The same rule, for the three keys that are whole controls rather than
    // words on a tile.
    //
    // Each of these paints its own rounded surface: the clock key is green or
    // red because that is the entire point of it, and the two badges are
    // coloured pills. Wrapping any of them in the bar's slab drew a second
    // rounded rectangle a few pixels outside the first — the doubled background
    // the venue reported on the clock — and behind the badges it put a grey
    // block under a pill that is meant to float on the bar.
    //
    // Handled here rather than by making the slab conditional further down, so
    // that adding another self-contained key is one line in one list.
    const bringsItsOwnSurface = <String>{
      'dinein_orders',
      // Its own colour, its own label and its own tap: see
      // `widgets/clock_punch_button.dart`. The venue's fill is deliberately not
      // applied — the whole point of the key is that the colour reports
      // something, and a fill set in the back office would report the back
      // office instead.
      'clock_in_out',
      'sync_status',
      // Whether the last kitchen ticket landed. On the bar because the till's
      // own top bar can be turned off in favour of a programmed one, and this
      // was the only thing on it a venue could not otherwise place. Draws
      // nothing at all when there is nothing to report.
      'print_status',
    };
    if (bringsItsOwnSurface.contains(key)) {
      // The clock key fills its cell exactly as an ordinary key does — it *is*
      // a key, and one standing a few pixels short of Sign On beside it looks
      // like a mistake. The two badges are pills that float, so they are
      // centred in the cell with nothing painted behind them.
      return switch (key) {
        'clock_in_out' => const ClockPunchKey(compact: true),
        'sync_status' => const Center(child: SyncStatusBadge()),
        'dinein_orders' => const Center(child: DineInBadge()),
        _ => const Center(child: PrintStatusBadge()),
      };
    }

    // The same fill an ordinary key falls back to, not a quieter one.
    //
    // It was `pal.softFill`, which in Day is #F7F8F2 on a #EDEEE8 canvas — four
    // values apart. A `screen_name` key the venue had not coloured therefore
    // drew as a word floating in a gap, next to a venue_name and an
    // order_total the venue *had* coloured. Three keys in a row, one of them
    // apparently missing its button.
    final fill = button.fill ?? pal.keyFill;
    final ink = button.ink ?? (button.fill == null ? pal.ink : Pos.inkOn(fill));

    final Widget body = switch (key) {
      'order_total' => _twoLine(
        button.label ?? tr('Total'),
        money(live.totalMinor),
        ink,
        big: true,
      ),
      'clock' => const _Clock(),
      'venue_name' => _oneLine(
        button.label ?? ref.watch(brandingProvider).venueName,
        ink,
      ),
      // The whole name when it fits; else their initials as an icon key, and
      // a tap shows who it is (the owner, 2026-10-30: "Mu..." told nobody).
      'staff_name' => _StaffNameKey(
        name: ref.watch(staffSessionProvider).name ?? ref.watch(sessionProvider).name,
        ink: ink,
        onSignOff: ref.watch(staffSessionProvider).signedOn ? () => ref.read(staffSessionProvider.notifier).signOff() : null,
      ),
      'screen_name' => _oneLine(button.label ?? live.screenName, ink),
      _ => const SizedBox.shrink(),
    };

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(10),
        // And the same hairline. Without it an uncoloured widget key is a
        // filled rectangle with no edge, beside ordinary keys that all have
        // one — which is what made the row look like it had a hole in it.
        // Skipped when the venue chose the colour: they picked a fill that is
        // meant to stand out, and an outline on top of it is noise.
        border: button.fill == null ? Border.all(color: pal.keyLine) : null,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.center,
      // The clock brings its own colour handling; everything else takes the
      // ink worked out above.
      child: DefaultTextStyle.merge(
        style: TextStyle(color: ink),
        child: body,
      ),
    );
  }

  Widget _oneLine(String text, Color ink, {IconData? icon}) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      if (icon != null) ...[
        Icon(icon, size: 16, color: ink.withValues(alpha: 0.8)),
        const SizedBox(width: 6),
      ],
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );

  Widget _twoLine(String top, String bottom, Color ink, {bool big = false}) =>
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            top,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: ink.withValues(alpha: 0.75),
            ),
          ),
          Text(
            bottom,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: big ? 18 : 14,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );

  // -------------------------------------------------------------------------
  // The keys
  // -------------------------------------------------------------------------

  /// What the key says, and what happens when it is pressed.
  ///
  /// Resolved together for the same reason [ProgrammedGrid] does it: a button
  /// whose product has been deleted has no action *and* has to say why, and
  /// working those out in two places is how they end up disagreeing.
  ({String label, String? note, IconData? icon, VoidCallback? onTap})
  get _resolved {
    switch (button.kind) {
      case ScreenButtonKind.product:
        final p = product;
        if (p == null) {
          return (
            label: button.label ?? tr('Unavailable'),
            note: tr('Not in the catalogue'),
            icon: null,
            onTap: null,
          );
        }
        return (
          label: button.label ?? p.name,
          note: showPrices ? money(p.priceMinor) : null,
          icon: null,
          // Nothing to ring it onto from a screen that is not the sale screen.
          onTap: onSaleScreen ? () => onProduct(p) : null,
        );

      case ScreenButtonKind.page:
        final target = screens.byId(button.targetScreenId);
        if (target == null) {
          return (
            label: button.label ?? tr('Unavailable'),
            note: tr('Screen removed'),
            icon: null,
            onTap: null,
          );
        }
        return (
          label: button.label ?? target.name,
          note: null,
          icon: Icons.chevron_right,
          // A page key opens a sale screen. Pressed from Reports it would open
          // one nobody is looking at.
          onTap: onSaleScreen ? () => onPage(target) : null,
        );

      case ScreenButtonKind.function:
        final key = button.functionKey;
        if (key == null || key.isEmpty) {
          return (
            label: button.label ?? tr('Unset'),
            note: null,
            icon: null,
            onTap: null,
          );
        }
        // Pay carries what it is about to charge, on the key that charges it —
        // the one thing the built-in bar does that a plain label cannot, and
        // the reason a venue would otherwise have to keep the built-in bar.
        final payable =
            key != 'pay' || live.totalMinor != 0 || live.allowEmptyPay || live.closeAtZero;
        // Off the sale screen there is no bill in front of the clerk, so a key
        // that acts on one is drawn and dimmed rather than fired. See
        // [ProgrammedBar.onSaleScreen].
        final here = onSaleScreen || ProgrammedBar._anywhere.contains(key);
        return (
          // The venue's own name for the level beats the generic word, unless
          // the venue has lettered the key itself. A key that says "Price
          // level" tells a clerk nothing; one that says "Happy Hour" tells
          // them what they are about to switch to.
          label: button.label ??
              (key == 'price_level' ? priceLevelLabel : null) ??
              tr(_names[key] ?? key),
          note: key == 'pay' && live.totalMinor != 0
              ? money(live.totalMinor)
              : null,
          icon: _icons[key],
          onTap: payable && here ? () => onFunction(key) : null,
        );

      case ScreenButtonKind.modifier:
        final g = group;
        if (g == null) {
          return (
            label: button.label ?? tr('Unavailable'),
            note: tr('Question removed'),
            icon: null,
            onTap: null,
          );
        }
        return (
          label: button.label ?? g.name,
          note: null,
          icon: Icons.help_outline,
          // It acts on the bill, so it is dimmed off the sale screen for the
          // same reason Void and Pay are.
          onTap: onSaleScreen ? () => onModifier(g) : null,
        );

      // Never reached: a reserved space is skipped before a key is built for
      // it. Answered anyway rather than left to a default, so adding a kind
      // stays a compile error everywhere it has to be handled.
      case ScreenButtonKind.blank:
        return (label: '', note: null, icon: null, onTap: null);
      case ScreenButtonKind.unknown:
        return (
          label: button.label ?? tr('Not supported'),
          note: tr('Update the till'),
          icon: null,
          onTap: null,
        );
    }
  }

  Widget _key(
    BuildContext context,
    String? fontFamily,
    PageHighlight highlight,
  ) {
    final r = _resolved;
    final enabled = r.onTap != null;

    // A page key for the page already open: the venue's navigation row is
    // the same on every page, and this is the one that says where you are.
    // Drawn in the venue's page highlight (2026-10-01).
    final here = (button.kind == ScreenButtonKind.page &&
            onSaleScreen &&
            live.screenId != null &&
            button.targetScreenId == live.screenId) ||
        // And the Tickets key while the gate is up, through the same resolver.
        // Only that key: other venues' go_* keys look exactly as before.
        (button.kind == ScreenButtonKind.function &&
            button.functionKey == 'go_tickets' &&
            live.section != null &&
            goSections[button.functionKey] == live.section);
    final hl = here ? highlight.lookFor(button, button.fill ?? pal.keyFill) : null;

    final fill = hl?.fill ?? button.fill ?? pal.keyFill;
    final ink = hl?.ink ??
        button.ink ??
        (button.fill == null ? pal.ink : Pos.inkOn(fill));

    // The venue's own picture beats the icon, and on a product key the
    // product's own picture beats nothing — the same fallback chain the grid
    // uses, so a key does not change its face when it is moved onto a bar.
    final emoji = button.emoji?.isNotEmpty == true
        ? button.emoji
        : (button.kind == ScreenButtonKind.product ? product?.emoji : null);
    final image = button.imageUrl?.isNotEmpty == true
        ? button.imageUrl
        : (button.kind == ScreenButtonKind.product ? product?.imageUrl : null);

    // A picture fills a bar key exactly as it fills a sale key, framed by the
    // same three numbers — so a key does not change its face when it is moved
    // onto a bar, which is the whole reason the fallback chain above is shared.
    // See `_picture` in programmed_grid.dart for the model.
    final picture = image == null || image.isEmpty
        ? null
        : LayoutBuilder(
            builder: (context, box) => ClipRect(
              child: Transform.translate(
                offset: Offset(
                  box.maxWidth * button.imageX / 100,
                  box.maxHeight * button.imageY / 100,
                ),
                child: Transform.scale(
                  scale: button.imageScale / 100,
                  child: Image.network(
                    image,
                    fit: button.imageFit.boxFit,
                    width: box.maxWidth,
                    height: box.maxHeight,
                    // A picture that will not load leaves the key exactly as a
                    // key with no picture. A broken-image frame on a bar is
                    // worse than no picture at all.
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    loadingBuilder: (context, child, progress) =>
                        progress == null ? child : const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          );

    // Picture only, unless the venue asked for the name as well — the same rule
    // the sale grid follows, and on a bar it matters more: a bar key is a
    // sliver, and a word crammed under a photograph in it is neither.
    final words = picture == null || button.showLabel;

    /// The amount on the Pay key, when there is one — and null on every other
    /// key, which is what keeps the ordinary note treatment exactly as it was.
    ///
    /// Read off the key rather than off the resolved note, because two other
    /// kinds of key also carry a note that happens to be money: a product key
    /// with prices switched on, and nothing else. Those are prices on a grid of
    /// forty, and stacking them is right there.
    final money = button.kind == ScreenButtonKind.function &&
            button.functionKey == 'pay'
        ? r.note
        : null;

    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: r.onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Behind everything and outside the padding: a photograph that
              // stops short of the key's edge reads as a mistake.
              ?picture,
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: hl?.outline ??
                        (hl != null
                            ? Colors.transparent
                            : enabled
                            ? pal.keyLine
                            : Pos.red.withValues(alpha: 0.6)),
                    width: hl?.outline != null ? 3 : 1,
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: money == null
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (picture == null)
                            if (emoji != null && emoji.isNotEmpty)
                              Text(emoji, style: const TextStyle(fontSize: 17))
                            else if (r.icon != null)
                              Icon(r.icon, size: 18, color: ink),
                          if (words)
                            Flexible(
                              // Never a word broken over two lines
                              // ("Function s": the owner, 2026-10-30): the
                              // name shrinks until each word fits whole.
                              child: _WholeWords(
                                r.label,
                                style: TextStyle(
                                  color: picture != null ? Colors.white : ink,
                                  fontFamily: fontFamily,
                                  // Capped harder than a sale key, and against a
                                  // fixed ceiling rather than the key's height: a
                                  // bar is one or two rows tall whatever the
                                  // terminal is, and a 40pt label on it does not
                                  // overflow so much as push Pay off the end of
                                  // the strip.
                                  fontSize: (button.fontSize?.toDouble() ?? 12)
                                      .clamp(8.0, 20.0),
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          if (words && r.note != null)
                            Text(
                              r.note!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: picture != null
                                    ? Colors.white
                                    : ink.withValues(alpha: 0.85),
                                fontFamily: fontFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                        ],
                      )
                    // ---- The Pay key ---------------------------------------
                    //
                    // "Pay button can the amount be on the side of the button
                    // not underneath so it's bigger and easier to read."
                    //
                    // The figure was a 12pt note stacked under the word, which
                    // is the treatment every other note on this bar gets — and
                    // for "Not in the catalogue" or "Screen removed" that is
                    // right, because those are asides. The amount is not an
                    // aside. It is the number the clerk reads off the key they
                    // are about to charge with, in front of a customer, and on
                    // a two-row bar there was room for twelve points of it.
                    //
                    // Beside the word it gets the whole height of the key. The
                    // built-in bar (`widgets/action_bar.dart`) has always drawn
                    // it this way; this is the programmable bar catching up
                    // with it, which matters because the venue laid out its own
                    // bar and so has never seen the good one.
                    //
                    // FittedBox rather than a fixed size: a bar key can be
                    // 88px wide, and the amount growing to 20pt must shrink the
                    // whole row rather than overflow it. Everything scales
                    // together, so the amount stays visibly larger than the
                    // word at every width.
                    : Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (picture == null && r.icon != null) ...[
                                Icon(r.icon, size: 18, color: ink),
                                const SizedBox(width: 7),
                              ],
                              if (words) ...[
                                Text(
                                  r.label,
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: picture != null ? Colors.white : ink,
                                    fontFamily: fontFamily,
                                    fontSize: (button.fontSize?.toDouble() ?? 13)
                                        .clamp(8.0, 20.0),
                                    fontWeight: FontWeight.w700,
                                    height: 1.1,
                                  ),
                                ),
                                const SizedBox(width: 9),
                              ],
                              Text(
                                money,
                                maxLines: 1,
                                style: TextStyle(
                                  color: picture != null ? Colors.white : ink,
                                  fontFamily: fontFamily,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  height: 1.1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
              // The underbar: the "you are here" strip along the key's foot.
              if (hl?.bar case final bar?) HereBar(colour: bar),
            ],
          ),
        ),
      ),
    );
  }
}

/// The time, to the minute.
///
/// Its own stateful widget with its own timer, so the one key that has to
/// rebuild every minute is the only thing that does. A clock wired into the
/// sale page's build would repaint the bill, the grid and the bar with it.
class _Clock extends StatefulWidget {
  const _Clock();

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late Timer _timer;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    // Ticking on the second and only repainting on the minute: a timer aligned
    // to the minute drifts, and a till left running for a fortnight would show
    // a clock a minute or two behind the one on the wall.
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      final now = DateTime.now();
      if (now.minute == _now.minute && now.hour == _now.hour) return;
      if (mounted) setState(() => _now = now);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hh = _now.hour.toString().padLeft(2, '0');
    final mm = _now.minute.toString().padLeft(2, '0');
    return Text(
      '$hh:$mm',
      maxLines: 1,
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w800,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// A key's name centred on up to two lines, at the largest size where every
/// word fits its line whole; only at the smallest size does it ellipsise.
class _WholeWords extends StatelessWidget {
  const _WholeWords(this.text, {required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final drawn = DefaultTextStyle.of(context).style.merge(style);
        final start = drawn.fontSize ?? 12;
        var size = start;
        if (box.maxWidth.isFinite && box.maxWidth > 0) {
          final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
          final scaler = MediaQuery.textScalerOf(context);
          bool fits(double s) {
            final st = drawn.copyWith(fontSize: s);
            for (final w in words) {
              final p = TextPainter(text: TextSpan(text: w, style: st), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();
              if (p.width > box.maxWidth) return false;
            }
            final all = TextPainter(text: TextSpan(text: text, style: st), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 2)
              ..layout(maxWidth: box.maxWidth);
            return !all.didExceedMaxLines;
          }

          while (size > 8 && !fits(size)) {
            size -= 0.5;
          }
        }
        return Text(text, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: drawn.copyWith(fontSize: size));
      });
}

/// A bar too narrow for its keys: those that fit, then an arrow, then Pay.
/// The arrow opens the rest in a row just above; a tap anywhere else, or
/// using one of them, puts it away.
class _OverflowBar extends StatefulWidget {
  const _OverflowBar({required this.keys, required this.keyFor, required this.unit, required this.gap, required this.height, required this.pal});
  final List<ScreenButton> keys;
  final Widget Function(ScreenButton) keyFor;
  final double unit;
  final double gap;
  final double height;
  final PayPalette pal;
  @override
  State<_OverflowBar> createState() => _OverflowBarState();
}

class _OverflowBarState extends State<_OverflowBar> with SingleTickerProviderStateMixin {
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Future<void> _hide() async {
    await _anim.reverse();
    if (mounted && _portal.isShowing) _portal.hide();
  }

  void _toggle() {
    if (_portal.isShowing) {
      _hide();
    } else {
      _portal.show();
      _anim.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final gap = widget.gap;
        final pay = widget.keys.where((k) => k.kind == ScreenButtonKind.function && k.functionKey == 'pay').firstOrNull;
        final rest = [for (final k in widget.keys) if (!identical(k, pay)) k];
        final payWidth = pay == null ? 0.0 : widget.unit * 1.8;
        final arrowWidth = widget.unit * 0.8;
        var space = box.maxWidth - payWidth - arrowWidth - gap * 2;
        final shown = <ScreenButton>[];
        for (final k in rest) {
          final w = widget.unit * k.colSpan + (shown.isEmpty ? 0 : gap);
          if (w > space) break;
          shown.add(k);
          space -= w;
        }
        final hidden = rest.skip(shown.length).toList();
        final spans = shown.fold<int>(0, (n, k) => n + k.colSpan);
        final each = spans == 0 ? widget.unit : widget.unit + space / spans;
        return CompositedTransformTarget(
          link: _link,
          child: OverlayPortal(
            controller: _portal,
            overlayChildBuilder: (_) => Stack(children: [
              Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _hide)),
              CompositedTransformFollower(
                link: _link,
                targetAnchor: Alignment.topRight,
                followerAnchor: Alignment.bottomRight,
                offset: const Offset(0, -8),
                child: FadeTransition(
                  opacity: _anim,
                  child: Material(
                    color: widget.pal.canvas,
                    elevation: 10,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: box.maxWidth),
                        child: Wrap(spacing: gap, runSpacing: gap, alignment: WrapAlignment.end, children: [
                          for (final k in hidden)
                            Listener(
                              onPointerUp: (_) => Future<void>.delayed(const Duration(milliseconds: 120), _hide),
                              child: SizedBox(width: widget.unit * 1.4 * k.colSpan, height: widget.height, child: widget.keyFor(k)),
                            ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
            child: Row(children: [
              for (var i = 0; i < shown.length; i++) ...[
                if (i > 0) SizedBox(width: gap),
                SizedBox(width: each * shown[i].colSpan, height: widget.height, child: widget.keyFor(shown[i])),
              ],
              if (hidden.isNotEmpty) ...[
                if (shown.isNotEmpty) SizedBox(width: gap),
                SizedBox(
                  width: arrowWidth,
                  height: widget.height,
                  child: Material(
                    color: widget.pal.keyFill,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: widget.pal.keyLine)),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: _toggle,
                      child: Center(
                        child: RotationTransition(
                          turns: Tween(begin: 0.0, end: 0.5).animate(_anim),
                          child: Icon(Icons.keyboard_arrow_up_rounded, size: 30, color: widget.pal.ink),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (pay != null) ...[
                SizedBox(width: gap),
                Expanded(child: SizedBox(height: widget.height, child: widget.keyFor(pay))),
              ],
            ]),
          ),
        );
      });
}

/// The signed-on clerk on a bar: their name, or their initials when the key
/// is too narrow for it; a tap says who, with Sign off.
class _StaffNameKey extends StatelessWidget {
  const _StaffNameKey({required this.name, required this.ink, required this.onSignOff});
  final String? name;
  final Color ink;
  final VoidCallback? onSignOff;

  String get _initials {
    final parts = (name ?? '').trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
  }

  void _show(BuildContext context) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          icon: CircleAvatar(radius: 26, child: Text(_initials, style: const TextStyle(fontWeight: FontWeight.w800))),
          title: Text(name ?? tr('Not signed on')),
          actions: [
            if (onSignOff != null)
              TextButton(
                onPressed: () {
                  Navigator.pop(c);
                  onSignOff!();
                },
                child: Text(tr('Sign off')),
              ),
            FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Done'))),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final text = name ?? tr('Not signed on');
        const style = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700);
        final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
        final fits = p.width + 22 <= box.maxWidth;
        return InkWell(
          onTap: () => _show(context),
          child: Center(
            child: fits
                ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(Icons.person, size: 16, color: ink.withValues(alpha: 0.8)),
                    const SizedBox(width: 6),
                    Flexible(child: Text(text, maxLines: 1, style: style)),
                  ])
                : Tooltip(
                    message: text,
                    child: CircleAvatar(
                      radius: 15,
                      backgroundColor: Pos.brand,
                      child: Text(_initials, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Pos.onBrand)),
                    ),
                  ),
          ),
        );
      });
}
