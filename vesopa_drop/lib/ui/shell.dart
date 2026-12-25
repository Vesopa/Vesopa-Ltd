import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import 'account_tab.dart';
import 'adaptive.dart';
import 'home_page.dart';
import 'orders_tab.dart';
import 'rail.dart';

/// The app's frame: the pages, with the floating tab bar under them on a
/// phone-sized window and the side rail beside them on a wider one.
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  static const _pages = [
    HomePage(),
    _NotYet(title: 'Search', icon: Icons.search_rounded, text: 'Use the search box on Home to find a dish or a restaurant.'),
    OrdersTab(),
    AccountTab(),
  ];

  /// One each. All four pages are always here, and with one between them a
  /// keyboard's Page Down (or a tap on the status bar) would not know which
  /// of their lists it is for.
  late final _scrolls = [for (final _ in _pages) ScrollController()];

  @override
  void dispose() {
    for (final c in _scrolls) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(shellTabProvider);
    return PrimaryScrollController(controller: _scrolls[tab], child: _frame(context, tab));
  }

  Widget _frame(BuildContext context, int tab) {
    final wide = Fit.of(context).wide;
    return Scaffold(
      // Left on without a tab bar too (it then does nothing): switching it
      // would build every page again from nothing when the window is resized.
      extendBody: true,
      // The Builder's context has the tab bar's height in its bottom padding.
      body: Builder(
        builder: (context) => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Something is always first here, so the pages keep their place
            // in the row, and with it everything typed, scrolled and chosen.
            if (wide) FocusTraversalGroup(child: const DropRail()) else const SizedBox.shrink(),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                // The rail already stands clear of the left edge.
                removeLeft: wide,
                child: FocusTraversalGroup(
                  child: IndexedStack(
                    index: tab,
                    children: [for (final (i, page) in _pages.indexed) PrimaryScrollController(controller: _scrolls[i], child: page)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide ? null : const _TabBar(),
    );
  }
}

/// The phone's floating tab bar.
class _TabBar extends ConsumerWidget {
  const _TabBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(shellTabProvider);
    final bottom = MediaQuery.paddingOf(context).bottom;
    // Tab labels stop growing at 1.3× so four tabs always fit; the pages
    // themselves follow the phone's text size in full.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 16),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              height: 66,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: const Color(0xD11C1C1A),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0x1AFFFFFF)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  for (var i = 0; i < dropTabs.length; i++)
                    _tabButton(i, on: i == tab, show: () => ref.read(shellTabProvider.notifier).show(i)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabButton(int i, {required bool on, required VoidCallback show}) {
    final t = dropTabs[i];
    return Semantics(
      button: true,
      selected: on,
      label: t.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (on) return;
          HapticFeedback.selectionClick();
          show();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          height: 44,
          padding: EdgeInsets.symmetric(horizontal: on ? 14 : 11),
          decoration: BoxDecoration(color: on ? Drop.lime : Colors.transparent, borderRadius: BorderRadius.circular(16)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(t.icon, size: 22, color: on ? Drop.ink : Drop.softer),
              AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                child: on
                    ? Padding(
                        padding: const EdgeInsets.only(left: 7),
                        child: ExcludeSemantics(
                          child: Text(
                            t.label,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Drop.ink),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tab without screens of its own yet: says where to go instead, rather than
/// showing something that does not work.
class _NotYet extends StatelessWidget {
  const _NotYet({required this.title, required this.icon, required this.text});

  final String title;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final wide = Fit.of(context).wide;
    final words = [
      Semantics(header: true, child: Text(title, style: Drop.display(30))),
      const SizedBox(height: 10),
      Text(
        text,
        textAlign: wide ? TextAlign.center : null,
        style: const TextStyle(fontSize: 15, color: Drop.softer, height: 1.5),
      ),
    ];
    // Both scroll, for large text in a short window.
    if (!wide) {
      return SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 110),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: words),
        ),
      );
    }
    // In the middle of a wide window: two lines in its corner look lost.
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(color: const Color(0x1FA5C715), borderRadius: BorderRadius.circular(22)),
                  child: Icon(icon, size: 32, color: Drop.lime),
                ),
                const SizedBox(height: 20),
                ...words,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
