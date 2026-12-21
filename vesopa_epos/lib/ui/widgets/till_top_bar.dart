import 'customer_display_button.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/database.dart';
import '../../data/screens.dart';
import '../../data/staff_session.dart';
import '../../main.dart';
import '../sale_page.dart' show productsProvider;

import '../shell.dart' show StaffChip, SyncStatusBadge;
import '../sign_on_pad.dart';
import '../theme.dart';
import 'nav_rail.dart';
import 'programmed_bar.dart';
import 'print_status.dart';
import 'clock_punch_button.dart';
import '../dinein_sheet.dart';
import '../display_lock.dart';

import 'package:vesopa_epos/i18n/i18n.dart';
/// The one bar the till wears, on every screen.
///
/// It replaces the fixed strip that used to sit above everything — the gear,
/// the section name, the shift chip and the online badge — which the venue
/// asked to have gone. Two bars, one above the other, both saying who was
/// signed on and whether the till was online, was one bar too many; and the
/// venue could only ever get rid of the top one on the sale screen, because
/// nothing else drew any chrome at all.
///
/// So the programmed bar became the only bar, and everything the fixed one was
/// carrying had to find a home:
///
///   * **The way between sections** is [PageSelector], pinned at the left of
///     every top bar and not something a layout can delete. That is the one
///     thing a bar must never be able to lose: a venue that programmed a top
///     bar without a `go_settings` key on it, on a terminal with the rail
///     tucked away, would have arranged a till nobody could navigate — and
///     would find out at a counter.
///   * **Who is on shift, and whether the till is live**, are keys the venue
///     can place (`staff_name`, `sign_off`, `sync_status`, `print_status`).
///     Until they do, this draws them itself; see [trailing].
///
/// [body] is whatever the caller has to put in the middle — the sale page's
/// programmed bar and its live strip of open bills, or nothing. The height
/// follows the body, so a two-row bar is two rows tall and a bare one is the
/// same 46px the old fixed bar was.
class TillTopBar extends ConsumerWidget {
  const TillTopBar({
    super.key,
    required this.section,
    required this.onSelectSection,
    required this.onOpenMenu,
    required this.onSignOn,
    required this.onSignOff,
    this.body,
    this.trailing = true,
    this.destinations = navDestinations,
  });

  /// The section showing, which is what the selector names.
  final NavDestination section;

  /// Go to another section, by its index in [destinations].
  final ValueChanged<int> onSelectSection;

  /// What this venue's sections actually are.
  ///
  /// Handed in rather than read from the global list, because a venue that runs
  /// a gym has one more of them -- and a picker listing the shell's sections
  /// while the shell routed by a different list would send every index after
  /// the gym to the wrong screen. See navDestinationsFor in nav_rail.dart.
  final List<NavDestination> destinations;

  /// Open the side menu, or null when the rail is already on screen — a key
  /// that opens a copy of what is visible beside it is noise.
  final VoidCallback? onOpenMenu;

  /// Exactly one of these is non-null when sign-on is available. Both null
  /// means this terminal has no staff list.
  final VoidCallback? onSignOn;
  final VoidCallback? onSignOff;

  /// The venue's own bar, when there is one to draw.
  final Widget? body;

  /// Whether to draw the shift chip and the badges at the right.
  ///
  /// False when [body] is a bar the venue laid out themselves: at that point
  /// they have said what goes on their top bar, and every one of these is a key
  /// they can place. Drawing them anyway would put the online badge twice on
  /// the bar of any venue that placed one, and would leave the rest of them
  /// fighting the layout for width.
  final bool trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final pal = PayPalette.of(context);

    // ONE BAR, ONE BACKGROUND.
    //
    // The venue's programmed bar paints its own canvas (#000000 in Night,
    // #EDEEE8 in Day) across everything to the right of the page selector,
    // while this Material was painting the chrome colour (#111111 / #F7F8F2)
    // underneath the lot. The selector therefore sat in a visibly lighter
    // rectangle that stopped dead where the venue's bar began — a background
    // inside a background, which is what the venue reported as the left key
    // having two layers.
    //
    // So when there is a body, the strip takes the body's colour and the bar
    // reads as one surface. A bare bar has no body to match and keeps the
    // chrome, which is the brand colour it was always meant to be.
    final chrome = Material(
      color: body == null ? theme.posChrome : pal.canvas,
      child: DecoratedBox(
        decoration: BoxDecoration(
          // The light bar sits on a white page and needs a hairline to read as
          // a bar at all; the dark one separates by contrast on its own.
          border: theme.isDark
              ? null
              : Border(bottom: BorderSide(color: theme.posLine)),
        ),
        // IntrinsicHeight, then stretch.
        //
        // The selector sized itself to its own text, which on a venue's bar
        // left a 42px pill beside 58px keys — the one control that is on every
        // screen, and the one that looked least like it belonged. Stretch
        // fixes that, but a Row cannot stretch inside an unbounded height and
        // this bar sits in a Column. IntrinsicHeight gives the Row the tallest
        // child's height to stretch to. It costs one extra layout pass on one
        // bar, which is the right price for the alternative being an exception.
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageSelector(
                onBarCanvas: body != null,
                destinations: destinations,
                section: section,
                onSelectSection: onSelectSection,
                onOpenMenu: onOpenMenu,
                onSignOn: onSignOn,
                onSignOff: onSignOff,
              ),
              Expanded(child: body ?? const SizedBox.shrink()),

              // Orders waiting from customers' phones, on every bar.
              //
              // The other three badges step aside for a venue's own bar, because
              // each of them is a key that venue can place and drawing it as well
              // would put it on twice. This one does not, and it is the one
              // exception on purpose:
              //
              // A venue that laid out its top bar before dine-in existed cannot
              // have placed a `dinein_orders` key on it. Left to the same rule,
              // every one of those venues would upgrade, turn ordering on, and
              // get nothing at all when an order arrived — a feature that appears
              // to be broken until somebody thinks to edit their bar. An order
              // from a table is time-limited and wants acting on; it is not
              // chrome, and it is not something to make a venue opt into twice.
              //
              // It still draws nothing when nothing is waiting, and it is
              // suppressed when the venue *has* placed the key, so it can never
              // appear twice. See [_barCarriesDineIn].
              if (!_barCarriesDineIn(ref)) const DineInBadge(),

              // The customer display, one press away (2026-10-17). Nothing on a
              // till that has none. See customer_display_button.dart.
              const CustomerDisplayButton(),

              if (trailing) ...[
                StaffChip(onSignOn: onSignOn, onSignOff: onSignOff),
                // Whether the kitchen actually got the last ticket. Beside the
                // sync badge because it answers the same shape of question —
                // "did what I just did land?" — and draws nothing at all when
                // there is nothing to report.
                const PrintStatusBadge(),
                // The clerk needs to know at a glance whether the till is live
                // with the back office or working offline with a backlog.
                const SyncStatusBadge(),
                const SizedBox(width: 14),
              ],
            ],
          ),
        ),
      ),
    );

    // A bare bar keeps the height the fixed one had, so nothing below it moves
    // when a venue turns their own bar off. A bar with a body is as tall as the
    // body wants to be — a venue's two-row bar is two rows.
    return body == null ? SizedBox(height: 46, child: chrome) : chrome;
  }

  /// Whether the venue's own top bar already carries the dine-in key.
  ///
  /// Read from the same screen [VenueTopBarBody.of] resolves, so the question
  /// asked here is the same one the bar beside it answered. False for a venue
  /// with no programmed bar at all, which is the case where the built-in badge
  /// was always going to be drawn anyway.
  static bool _barCarriesDineIn(WidgetRef ref) {
    final bar = VenueTopBarBody.of(ref);
    if (bar == null) return false;
    for (final button in bar.buttons) {
      if (button.functionKey == 'dinein_orders') return true;
    }
    return false;
  }
}

/// The way between sections, pinned at the left of every top bar.
///
/// One control rather than the gear and the section name it replaces, because
/// they were always the same thought half a second apart: "where am I, and how
/// do I get somewhere else". Pressing it says both.
///
/// Fixed, and deliberately not something a programmed bar can remove. Every
/// other key on the bar is the venue's to arrange; this one is the till's, for
/// the same reason a fire door is not a decorating decision.
class PageSelector extends ConsumerWidget {
  const PageSelector({
    super.key,
    this.onBarCanvas = false,
    required this.section,
    required this.onSelectSection,
    required this.onOpenMenu,
    required this.onSignOn,
    required this.onSignOff,
    this.destinations = navDestinations,
  });

  /// Whether this is sitting on a venue's programmed bar rather than on the
  /// till's own chrome. It changes only what the key is made of: on a
  /// programmed bar it is styled as one of that bar's keys, so it belongs to
  /// the row it is in rather than looking like a fragment of a different bar.
  final bool onBarCanvas;

  final NavDestination section;
  final ValueChanged<int> onSelectSection;
  final VoidCallback? onOpenMenu;
  final VoidCallback? onSignOn;
  final VoidCallback? onSignOff;

  /// The sections this venue has. Handed down from the shell rather than read
  /// from the global list, because a venue that runs a gym has one more of
  /// them -- and a picker offering `go:5` from a different list than the one
  /// the shell routes with sends every section after the gym to the wrong
  /// screen. See navDestinationsFor in nav_rail.dart.
  final List<NavDestination> destinations;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final pal = PayPalette.of(context);
    final ink = onBarCanvas ? pal.ink : theme.posOnChrome;

    // The owner, 2026-10-30: the side menu itself, not a dropdown. With the
    // side menu hidden this is a hamburger that slides it in from the left;
    // with it always on screen there is nothing to open, so no key at all.
    final menu = onOpenMenu;
    if (menu == null) return const SizedBox.shrink();
    return Padding(
      padding: onBarCanvas
          ? const EdgeInsets.fromLTRB(8, 8, 6, 8)
          : const EdgeInsets.fromLTRB(6, 6, 8, 6),
      child: Material(
        color: onBarCanvas ? pal.keyFill : Colors.white.withValues(alpha: 0.08),
        borderRadius: onBarCanvas ? null : BorderRadius.circular(8),
        shape: onBarCanvas
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: pal.keyLine),
              )
            : null,
        child: Tooltip(
          message: tr('Menu'),
          child: InkWell(
            borderRadius: BorderRadius.circular(onBarCanvas ? 10 : 8),
            onTap: menu,
            child: SizedBox(
              width: 52,
              child: Icon(Icons.menu_rounded, color: ink, size: 24),
            ),
          ),
        ),
      ),
    );
  }
}

/// The venue's own top bar, drawn on a section that is not the sale screen.
///
/// The top bar is the till's only bar now, so it goes everywhere — a venue that
/// has arranged their chrome should meet it on Reports and Settings too, not
/// only where the products are. What changes off the sale screen is what the
/// keys can do: there is no bill in front of the clerk, so the ones that act on
/// one are drawn and dimmed. See [ProgrammedBar.onSaleScreen].
///
/// Answers null — through [of] — when the venue has not laid a top bar out, so
/// the caller falls back to [TillTopBar]'s own trailing badges.
class VenueTopBarBody extends ConsumerWidget {
  const VenueTopBarBody({
    super.key,
    required this.bar,
    required this.orderId,
    required this.sectionName,
    required this.onSwitchOrder,
    required this.onNavigate,
  });

  final TillScreen bar;

  /// The bill on the till, so the open-bills strip and the total still read
  /// true from a screen that is not showing it. That is the point of putting
  /// the bar everywhere: a clerk on the Reports page can see a table waiting
  /// and press it.
  final String orderId;

  /// What the `screen_name` key says here. On the sale screen it names the page
  /// of products showing; everywhere else the honest answer is the section, and
  /// naming a page of products nobody is looking at would be worse than blank.
  final String sectionName;

  final void Function(String orderId) onSwitchOrder;

  /// Where a `go_*` key goes, by section label.
  final void Function(String label) onNavigate;

  /// The venue's top bar for this terminal, or null for the built-in one.
  ///
  /// Resolved from the venue's *home* screen, not from whatever sale page a
  /// clerk last opened: a per-page bar belongs to that page, and wearing the
  /// drinks page's bar on the Settings screen would be the till answering a
  /// question nobody asked.
  static TillScreen? of(WidgetRef ref) {
    final screens = ref.watch(screensProvider).value;
    if (screens == null) return null;
    final settings = ref.watch(tillSettingsProvider);
    return screens.barFor(
      screens.byId(settings.homeScreenId),
      ScreenSurface.topBar,
      settings.topBarScreenId,
    );
  }

  /// The pair the *payment* screen wears, or nulls for its built-in ones.
  ///
  /// Its own settings rather than the sale screen's, and no per-page fallback:
  /// the payment screen is not a page a venue lays products out on, so there is
  /// no screen for it to inherit a bar from. Either the venue has arranged one
  /// for taking money or it has not.
  ///
  /// A sale bar would be the wrong answer even as a default. It carries Void,
  /// Save Table and Covers, and a bill that is being settled has no use for
  /// any of them.
  /// The bars the payment board wears.
  ///
  /// The venue's own pay bars when it has laid any out, and otherwise **it
  /// falls back to the sale screen's**.
  ///
  /// THAT FALLBACK IS NEW, AND IT OVERRULES A DECISION THIS CODE ARGUED FOR.
  ///
  /// `schema_till_pay_bars.sql` gave the payment screen its own pair of
  /// columns and its header makes the case for them: a sale bar carries Void,
  /// Save Table and Covers, none of which mean anything once the bill is being
  /// settled, so a payment screen showing the sale bar would be a bar of keys
  /// that do nothing.
  ///
  /// The venue has asked for exactly that, in as many words — "please make the
  /// top and bottom bars from the sales screen the same on the payment
  /// screens" — and they are right about their own counter. A clerk learns one
  /// set of keys in one set of places; two arrangements a tap apart is two
  /// things to learn, and the keys that genuinely cannot act here say so when
  /// they are pressed rather than being absent.
  ///
  /// The columns stay. A venue that wants a tender-only bar lays one out and it
  /// wins; a venue that wants what The Bridge wants does nothing at all. Both
  /// are one decision in the back office rather than a build.
  static (TillScreen?, TillScreen?) paymentBars(WidgetRef ref) {
    final screens = ref.watch(screensProvider).value;
    if (screens == null) return (null, null);
    final settings = ref.watch(tillSettingsProvider);
    return (
      screens.surfaceById(settings.payTopBarScreenId, ScreenSurface.topBar) ??
          screens.surfaceById(settings.topBarScreenId, ScreenSurface.topBar),
      screens.surfaceById(
            settings.payBottomBarScreenId,
            ScreenSurface.bottomBar,
          ) ??
          screens.surfaceById(
            settings.bottomBarScreenId,
            ScreenSurface.bottomBar,
          ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screens = ref.watch(screensProvider).value ?? ScreenSet.empty;
    final settings = ref.watch(tillSettingsProvider);
    final products = ref.watch(productsProvider).value ?? const <Product>[];
    final order = ref.watch(shellOrderProvider(orderId)).value;

    return ProgrammedBar(
      bar: bar,
      screens: screens,
      products: {for (final p in products) p.pluId: p},
      showPrices: settings.buttonsShowPrices,
      onSaleScreen: false,
      live: BarLive(
        currentOrderId: orderId,
        currentOrder: order,
        totalMinor: order?.totalMinor ?? 0,
        // Not a sale screen, so the `screen_name` key names the section rather
        // than a page of products that is not on show.
        screenName: sectionName,
        // Off the sale screen, the `go_*` key for the section on show is the
        // one that says where you are. Not passed on the sale screen, where a
        // page key for the open page already does.
        section: sectionName,
        onSwitchOrder: onSwitchOrder,
      ),
      // Dimmed rather than wired: nothing here can ring anything up. The
      // callbacks are still required, and are still the honest no-ops.
      onProduct: (_) {},
      onPage: (_) {},
      // A modifier acts on the bill, and there is no bill in front of the clerk
      // on Reports or Settings — the key is drawn and dimmed by the bar itself
      // for the same reason Pay and Void are, so this is never reached here.
      onModifier: (_) {},
      onFunction: (key) async {
        if (key == 'sign_off') {
          return ref.read(staffSessionProvider.notifier).signOff();
        }
        // Handing the till over and the time clock both work from any section,
        // which is why the bar lists them among the keys it keeps live off the
        // sale screen. Neither touches the bill.
        if (key == 'sign_on') {
          await showSignOnPad(context, ref);
          return;
        }
        if (key == 'display_lock') {
          if (!context.mounted) return;
          return toggleCustomerScreenLock(context);
        }
        if (key == 'clock_in_out') {
          if (!context.mounted) return;
          // Straight to the signed-on person's own shift. The venue asked for
          // the key to clock in "the person that is signed into the till", and
          // the till knows who that is — the list of everybody moved to
          // Functions, where a manager looks for it.
          return punchSignedOnStaff(context, ref);
        }
        final section = goSections[key];
        if (section != null) onNavigate(section);
      },
    );
  }
}

/// The bill on the till, watched so the bar's live keys stay true.
///
/// Its own provider rather than a StreamBuilder in the bar, so switching bill
/// does not tear the bar down and rebuild it — and so the sale page and the bar
/// are reading one stream rather than two that can disagree by a frame.
final shellOrderProvider = StreamProvider.family<Order?, String>(
  (ref, orderId) => ref.watch(orderRepositoryProvider).watchOrder(orderId),
);
