/// Where a programmed screen is saved, asked each time (owner, 2026-12-25):
/// this kind of device only, or the venue's own screen, which every Windows
/// till draws too and which is asked about twice.
library;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

enum SaveWhere { here, everywhere }

/// Null when nothing was chosen. [stop]: why the venue's own screen cannot be
/// saved from here, when it cannot. [also]: what else to know before every till
/// is changed.
Future<SaveWhere?> askWhere(BuildContext context, {required String screen, required String form, String? stop, List<String> also = const []}) async {
  final where = await showModalBottomSheet<SaveWhere>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: context.goCard,
    builder: (c) => _WhereSheet(screen: screen, form: form, stop: stop),
  );
  if (where != SaveWhere.everywhere || !context.mounted) return where;
  final sure = await askSure(
    context,
    title: tr('Change every till?'),
    words: [tr('This changes {0} on every Windows till too.', [screen]), ...also].join(' '),
    yes: tr('Change every till'),
    key: 'save-everywhere-yes',
  );
  return sure ? SaveWhere.everywhere : null;
}

/// A question with one way on and a way back.
Future<bool> askSure(BuildContext context, {required String title, required String words, required String yes, required String key, bool red = false}) async =>
    true ==
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: c.goCard,
        title: Text(title),
        content: Text(words),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(64, 48), foregroundColor: Theme.of(c).colorScheme.onSurface),
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Keep editing')),
          ),
          FilledButton(
            key: ValueKey(key),
            style: FilledButton.styleFrom(minimumSize: const Size(64, 48), backgroundColor: red ? Tp.danger : null, foregroundColor: red ? Colors.white : null),
            onPressed: () => Navigator.pop(c, true),
            child: Text(yes),
          ),
        ],
      ),
    );

class _WhereSheet extends StatelessWidget {
  const _WhereSheet({required this.screen, required this.form, required this.stop});
  final String screen;
  final String form;
  final String? stop;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tablet = form == 'tablet';
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Save where?'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        _Where(
          key: const ValueKey('save-here'),
          icon: tablet ? Icons.tablet_mac_rounded : Icons.phone_iphone_rounded,
          title: tablet ? tr('These iPads only') : tr('Phones only'),
          words: tablet ? tr('Every iPad and tablet in the venue. The tills keep their own {0}.', [screen]) : tr('Every phone in the venue. The tills keep their own {0}.', [screen]),
          onTap: () => Navigator.pop(context, SaveWhere.here),
        ),
        const SizedBox(height: 10),
        _Where(
          key: const ValueKey('save-everywhere'),
          icon: Icons.point_of_sale_rounded,
          title: tr('Every till and iPad'),
          words: stop ?? tr('The venue\'s own {0}, as if you changed it in the back office.', [screen]),
          onTap: stop == null ? () => Navigator.pop(context, SaveWhere.everywhere) : null,
        ),
      ]),
    );
  }
}

class _Where extends StatelessWidget {
  const _Where({super.key, required this.icon, required this.title, required this.words, required this.onTap});
  final IconData icon;
  final String title;
  final String words;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final on = onTap != null;
    return Material(
      color: context.goDark ? context.goRaised : context.goDeep,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius), side: BorderSide(color: context.goLine)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          child: Row(children: [
            Icon(icon, size: 28, color: on ? Theme.of(context).colorScheme.onSurface : context.goMuted),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: 0, color: on ? null : context.goMuted)),
                const SizedBox(height: 2),
                Text(words, style: t.bodyMedium?.copyWith(letterSpacing: 0, color: context.goMuted)),
              ]),
            ),
            if (on) Icon(Icons.chevron_right_rounded, color: context.goMuted),
          ]),
        ),
      ),
    );
  }
}
