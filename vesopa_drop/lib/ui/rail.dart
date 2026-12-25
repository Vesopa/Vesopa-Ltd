import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import 'adaptive.dart';
import 'vesopa_mark.dart';

/// The app's four tabs, in order; the phone's tab bar and the iPad's rail
/// both draw these.
const dropTabs = [
  (label: 'Home', icon: Icons.home_rounded),
  (label: 'Search', icon: Icons.search_rounded),
  (label: 'Orders', icon: Icons.shopping_bag_outlined),
  (label: 'Account', icon: Icons.person_outline_rounded),
];

/// Which tab is showing. Kept here, not in the shell, so the rail on a page
/// opened over the shell (a restaurant) can change it too.
///
/// Search has no page of its own: it is Home with the search box ready to type
/// in, and choosing it again says so again.
class ShellTab extends Notifier<int> {
  static const search = 1;

  @override
  int build() => 0;

  void show(int tab) => state = tab;

  @override
  bool updateShouldNotify(int previous, int next) => previous != next || next == search;
}

final shellTabProvider = NotifierProvider<ShellTab, int>(ShellTab.new);

/// The side rail of a wide window (the approved iPad design, 2026-12-20):
/// the mark, then the four tabs. Choosing a tab closes any page opened over
/// the shell and shows that tab.
class DropRail extends ConsumerWidget {
  const DropRail({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(shellTabProvider);
    final pad = MediaQuery.paddingOf(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        width: Fit.rail + pad.left,
        color: Drop.ink,
        // Labels stop growing at 1.3x, as on the phone's tab bar.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          // A very short window scrolls the tabs rather than cutting them off.
          child: SingleChildScrollView(
            primary: false,
            padding: EdgeInsets.fromLTRB(pad.left + 10, pad.top + 24, 10, pad.bottom + 16),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  margin: const EdgeInsets.only(bottom: 22),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                  child: const VesopaMark(width: 34),
                ),
                for (var i = 0; i < dropTabs.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _RailTab(
                      label: dropTabs[i].label,
                      icon: dropTabs[i].icon,
                      on: i == tab,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref.read(shellTabProvider.notifier).show(i);
                        Navigator.of(context).popUntil((r) => r.isFirst);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailTab extends StatelessWidget {
  const _RailTab({required this.label, required this.icon, required this.on, required this.onTap});

  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: Material(
      color: on ? Drop.lime : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: Key('rail-$label'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: 76,
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: on ? Drop.ink : Drop.softer),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: on ? Drop.ink : Drop.softer),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
