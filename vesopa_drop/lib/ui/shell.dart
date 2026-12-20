import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';
import 'home_page.dart';

/// The app's frame: the page and the floating tab bar under it.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;

  static const _tabs = [
    (label: 'Home', icon: Icons.home_rounded),
    (label: 'Search', icon: Icons.search_rounded),
    (label: 'Orders', icon: Icons.shopping_bag_outlined),
    (label: 'Account', icon: Icons.person_outline_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      extendBody: true,
      body: IndexedStack(
        index: _tab,
        children: const [
          HomePage(),
          _NotYet(
            title: 'Search',
            text: 'Search across every restaurant, with filters, arrives in the next build. Search on Home works now.',
          ),
          _NotYet(title: 'Orders', text: 'Your orders, live tracking and reordering arrive with checkout.'),
          _NotYet(title: 'Account', text: 'Sign in, addresses, favourites, privacy settings and account deletion arrive with checkout.'),
        ],
      ),
      // Tab labels stop growing at 1.3× so four tabs always fit; the pages
      // themselves follow the phone's text size in full.
      bottomNavigationBar: MediaQuery.withClampedTextScaling(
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
                  children: [for (var i = 0; i < _tabs.length; i++) _tabButton(i)],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabButton(int i) {
    final on = i == _tab;
    final t = _tabs[i];
    return Semantics(
      button: true,
      selected: on,
      label: t.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (on) return;
          HapticFeedback.selectionClick();
          setState(() => _tab = i);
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

/// A tab whose screens are built in a later step: says so plainly rather
/// than showing something that does not work.
class _NotYet extends StatelessWidget {
  const _NotYet({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 110),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(title, style: Drop.display(30))),
          const SizedBox(height: 10),
          Text(text, style: const TextStyle(fontSize: 15, color: Drop.softer, height: 1.5)),
        ],
      ),
    ),
  );
}
