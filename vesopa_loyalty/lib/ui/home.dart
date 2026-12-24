import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/membership.dart';
import '../data/preferences.dart';
import '../data/session.dart';
import '../data/watch_card.dart';
import '../platform/watch.dart';
import '../platform/push.dart';
import 'account_page.dart';
import '../platform/brightness.dart';
import 'card_page.dart';
import 'classes_page.dart';
import 'history_page.dart';
import 'inbox_page.dart';
import 'membership_section.dart';
import 'settings_page.dart';
import 'venue_page.dart';
import '../data/venue_style.dart';
import 'widgets.dart';

/// The app, signed in: the card, what has happened on it, the venue's news,
/// the member's own account, and the venue itself.
///
/// THE NAVIGATION CHANGES SHAPE WITH THE WINDOW, because the same build is a
/// phone app, a Windows app on a desk and a browser tab on a laptop:
///
///   under 700   a bottom bar, thumbs-first
///   700–1200    a rail down the left, icons and short labels
///   over 1200   the rail opens out with the labels beside the icons
///
/// The breakpoints are Material's, not invented here.
///
/// CLASSES IS A TAB ONLY WHERE THERE ARE CLASSES: a venue running memberships
/// whose plans include them (see offersClasses). Everywhere else the bar is
/// the four it always was. The selected tab is remembered by name, so the
/// tab appearing or going does not move somebody to a different page.
///
/// NOTIFICATIONS LIVE AT THE TOP RIGHT, where every other app on the device
/// puts them, rather than being a destination among the others. News is
/// something that arrives; the card, the activity and the account are places
/// somebody goes. Making it a tab meant an unread badge sat in the same row as
/// the card and read like a fifth section of the app.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> with WidgetsBindingObserver {
  var _tabName = 'Card';

  static const _card = (Icons.qr_code_2_outlined, Icons.qr_code_2, 'Card', CardPage());
  static const _activity = (Icons.receipt_long_outlined, Icons.receipt_long, 'Activity', HistoryPage());
  static const _classes = (Icons.event_outlined, Icons.event, 'Classes', ClassesPage());
  static const _account = (Icons.person_outline, Icons.person, 'Account', AccountPage());
  static const _venue = (Icons.storefront_outlined, Icons.storefront, 'Venue', VenuePage());

  List<(IconData, IconData, String, Widget)> _tabs(bool classes) =>
      [_card, _activity, if (classes) _classes, _account, _venue];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Opened from a notification: straight to the news.
    if (openedAt().startsWith('/inbox')) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openNews());
    }
    onOpenRequest((hash) {
      if (!mounted) return;
      // Siri's "show my card", or a points notification (ios/Runner/SiriShortcuts.swift).
      if (hash.startsWith('/card')) {
        setState(() => _tabName = 'Card');
        _glow();
        return;
      }
      ref.invalidate(messagesProvider);
      _openNews();
    });
    unawaited(_refresh());
    // The member's "Brighten the screen for my card" first, then the glow.
    loadCardGlow().then((_) => _glow());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(ScreenGlow.off());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(meProvider);
      ref.invalidate(messagesProvider);
      // Back from Dojo's payment page, most likely: see whether it was paid.
      if (ref.read(pendingPaymentProvider) != null) {
        unawaited(checkPendingPayment(context, ref, quiet: true));
      } else {
        ref.invalidate(membershipProvider);
      }
      unawaited(_refresh());
      _glow();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      // Backgrounded: the screen goes back to what the phone had.
      unawaited(ScreenGlow.off());
    }
  }

  /// Full brightness on the Card tab, where the QR code is; normal elsewhere.
  void _glow() {
    if (!mounted) return;
    unawaited(_tabName == 'Card' ? ScreenGlow.on() : ScreenGlow.off());
  }

  Future<void> _refresh() async {
    final brand = ref.read(brandProvider).value;
    if (brand == null) return;
    final near = await refreshChannels(ref.read(apiProvider), brand, ref.read(configProvider).slug);
    if (near && mounted) {
      // At the venue: whatever they sent to people here now is in the news.
      ref.invalidate(messagesProvider);
    }
  }

  /// The news, over the top of wherever they were.
  ///
  /// A sheet rather than a page push: somebody reading a notification is
  /// interrupting themselves, and they should land back where they were with
  /// one dismissal rather than a back button and a guess.
  void _openNews() {
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: 0.92,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'News',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            const Expanded(child: InboxPage()),
          ],
        ),
      ),
    );
  }

  /// The Apple Watch app's copy of the card, whenever either half changes.
  void _syncWatch() {
    final brand = ref.read(brandProvider).value;
    final me = ref.read(meProvider).value;
    if (brand == null || me == null) return;
    unawaited(sendToWatch(watchCard(brand: brand, me: me, messages: ref.read(messagesProvider).value)));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider, (_, _) => _syncWatch());
    ref.listen(messagesProvider, (_, _) => _syncWatch());
    // Switched back on in Settings while the card is behind it.
    ref.listen(cardGlowProvider, (_, _) => _glow());
    final brand = ref.watch(brandProvider).requireValue;
    final unread = (ref.watch(messagesProvider).value?['unread'] as num?)?.toInt() ?? 0;
    final width = MediaQuery.of(context).size.width;
    final rail = width >= 700;
    final wideRail = width >= 1200;
    final tabs = _tabs(offersClasses(ref.watch(membershipProvider).value));
    final tab = tabs.indexWhere((t) => t.$3 == _tabName).clamp(0, tabs.length - 1);
    void select(int i) {
      setState(() => _tabName = tabs[i].$3);
      _glow();
    }

    final appBar = AppBar(
      // A venue app's bar is its club colour, moving (lib/data/venue_style.dart).
      flexibleSpace: VenueStyle.enabled ? const ClubGradient(intensity: 0.6) : null,
      backgroundColor: VenueStyle.enabled ? Colors.transparent : null,
      foregroundColor: VenueStyle.enabled ? Colors.white : null,
      titleTextStyle: VenueStyle.enabled ? Theme.of(context).appBarTheme.titleTextStyle?.copyWith(color: Colors.white) : null,
      titleSpacing: 12,
      title: Row(
        children: [
          VenueLogo(brand: brand, size: 34),
          const SizedBox(width: 10),
          Expanded(child: VenueTitle(name: brand.name)),
        ],
      ),
      actions: [
        IconButton(
          onPressed: _openNews,
          tooltip: unread > 0 ? '$unread unread' : 'News',
          icon: Badge(
            isLabelVisible: unread > 0,
            label: Text('$unread'),
            child: Icon(unread > 0 ? Icons.notifications_active : Icons.notifications_none),
          ),
        ),
        // The app's own settings, from wherever they are: the Account tab is
        // the member, this is the app (ui/settings_page.dart).
        IconButton(
          onPressed: () => SettingsPage.open(context),
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_outlined),
        ),
        const SizedBox(width: 4),
      ],
    );

    final body = SafeArea(child: FadeIndexedStack(index: tab, children: [for (final t in tabs) KeyedSubtree(key: ValueKey(t.$3), child: t.$4)]));

    if (!rail) {
      return Scaffold(
        appBar: appBar,
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: select,
          destinations: [
            for (final (icon, selected, label, _) in tabs)
              NavigationDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: label),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: appBar,
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: tab,
            onDestinationSelected: select,
            extended: wideRail,
            labelType: wideRail ? NavigationRailLabelType.none : NavigationRailLabelType.all,
            destinations: [
              for (final (icon, selected, label, _) in tabs)
                NavigationRailDestination(
                  icon: Icon(icon),
                  selectedIcon: Icon(selected),
                  label: Text(label),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// The venue's name in the bar beside its crest, whole.
///
/// "Pontardaw…" said nothing (owner, 2026-12-17). The name is drawn as it
/// is where it fits, a little smaller where that is all it takes, and
/// otherwise without its last words ("Pontardawe RFC" becomes "Pontardawe";
/// the crest beside it says the rest), only shrinking further as a last
/// resort. Never cut off with "…".
class VenueTitle extends StatelessWidget {
  const VenueTitle({super.key, required this.name});

  final String name;

  /// Smaller than this, and the shorter name reads better than the long one.
  static const _smallest = 0.82;

  /// The name, then the name with fewer words, longest first. Never down
  /// to a scrap like "The": a short name shrinks instead.
  static List<String> candidates(String name) {
    final words = name.trim().split(RegExp(r'\s+'));
    final all = [for (var n = words.length; n >= 1; n--) words.take(n).join(' ')];
    return [all.first, for (final s in all.skip(1)) if (s.length >= 5) s];
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final options = candidates(name);
        var pick = options.last;
        for (final o in options) {
          final painter = TextPainter(
            text: TextSpan(text: o, style: style),
            textDirection: Directionality.of(context),
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final fits = painter.width <= box.maxWidth || painter.width * _smallest <= box.maxWidth;
          painter.dispose();
          if (fits) {
            pick = o;
            break;
          }
        }
        return Semantics(
          label: name,
          excludeSemantics: true,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(pick, maxLines: 1, softWrap: false),
          ),
        );
      },
    );
  }
}
