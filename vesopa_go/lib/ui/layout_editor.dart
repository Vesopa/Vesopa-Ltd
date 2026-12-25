/// Programming a sale screen on the device, for managers (owner, 2026-10-27,
/// and 2026-12-25: "proper options to do the screen programming"): the grid as
/// the sale screen draws it, and beside it a library of everything that can go
/// on it, as in the back office's own editor.
///
/// Save asks where each time: this kind of device only (epos_go_layouts, the
/// till's screen untouched) or the venue's own screen, on every till. Both are
/// checked there to be a manager's. The pieces are in layout/.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/session.dart';
import 'fit_text.dart';
import 'layout/draft.dart';
import 'layout/grid_editor.dart';
import 'layout/key_face.dart';
import 'layout/key_panel.dart';
import 'layout/library.dart';
import 'layout/save_sheet.dart';
import 'theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// `tablet` or `phone`: which of Go's layouts this device uses.
String formOf(BuildContext context) => MediaQuery.sizeOf(context).shortestSide >= 600 ? 'tablet' : 'phone';

/// [screen] as this kind of device has it: Go's own layout when a manager
/// rearranged it here, else the till's.
TillScreen withGoLayout(TillScreen screen, TapConfig config, String form) {
  final buttons = config.goLayouts[form]?['${screen.id}'];
  if (buttons is! List) return screen;
  return TillScreen(
    id: screen.id,
    name: screen.name,
    surface: screen.surface,
    rows: screen.rows,
    cols: screen.cols,
    topBarId: screen.topBarId,
    bottomBarId: screen.bottomBarId,
    buttons: [for (final b in buttons) ScreenButton.fromJson(Map<String, dynamic>.from(b as Map))],
  );
}

class LayoutEditorPage extends ConsumerStatefulWidget {
  const LayoutEditorPage({super.key, required this.screen, required this.form});
  final TillScreen screen;
  final String form;
  @override
  ConsumerState<LayoutEditorPage> createState() => _LayoutEditorPageState();
}

class _LayoutEditorPageState extends ConsumerState<LayoutEditorPage> {
  late final LayoutDraft _draft;
  final _refused = ValueNotifier<(int, int)>((-1, 0));

  /// The key whose panel is open.
  int? _picked;

  /// The panel's key is having what it does changed: the library is open for it.
  bool _changing = false;

  /// Waiting for a space: something from the library, or a key on its way.
  LibraryItem? _placing;
  int? _moving;

  /// An empty space waiting for something from the library.
  (int, int)? _space;

  /// Why the last thing was refused, until the next one.
  String? _why;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final raw = ref.read(tapProvider).config.goLayouts[widget.form]?['${widget.screen.id}'];
    _draft = LayoutDraft.of(widget.screen, raw: raw is List ? raw : null)..addListener(_changed);
  }

  @override
  void dispose() {
    _draft.dispose();
    _refused.dispose();
    super.dispose();
  }

  void _changed() => setState(() {
        _why = null;
        // An undo can take the key back off the screen.
        if (_draft.byId(_picked) == null) {
          _picked = null;
          _changing = false;
        }
        if (_draft.byId(_moving) == null) _moving = null;
        if (_space case (final r, final c) when _draft.at(r, c) != null) _space = null;
      });

  KeyNames _names(TapState s) => KeyNames(screens: s.config.screens, byPlu: {for (final p in s.products) if (p.plu != null) p.plu!: p});

  /// Nothing waiting, nothing chosen.
  void _settle() {
    _placing = null;
    _moving = null;
    _space = null;
    _why = null;
  }

  void _refuse(int? key, String why) {
    _refused.value = (key ?? -1, _refused.value.$2 + 1);
    setState(() => _why = why);
  }

  String get _taken => tr('There is a key there. Choose an empty space.');

  void _place(Map<String, dynamic> item, int row, int col) {
    if (_draft.add(item, row, col) == null) {
      _refuse(_draft.at(row, col)?.id, _taken);
      return;
    }
    HapticFeedback.mediumImpact();
    setState(_settle);
  }

  void _moveTo(int id, int row, int col) {
    if (!_draft.move(id, row, col)) {
      _refuse(_draft.at(row, col)?.id ?? id, _draft.at(row, col) == null ? tr('It does not fit there.') : tr('Only keys of the same size can swap.'));
      return;
    }
    HapticFeedback.selectionClick();
    setState(_settle);
  }

  void _tapSpace(int row, int col) {
    final placing = _placing, moving = _moving;
    if (placing != null) return _place(placing.json, row, col);
    if (moving != null) return _moveTo(moving, row, col);
    HapticFeedback.selectionClick();
    setState(() {
      final same = _space == (row, col);
      _settle();
      _picked = null;
      _changing = false;
      _space = same ? null : (row, col);
    });
  }

  void _tapKey(LayoutKey k) {
    final placing = _placing, moving = _moving;
    if (placing != null) return _place(placing.json, k.row, k.col);
    if (moving != null && moving != k.id) return _moveTo(moving, k.row, k.col);
    HapticFeedback.selectionClick();
    _draft.endPart();
    setState(() {
      _settle();
      _changing = false;
      _picked = _picked == k.id && moving == null ? null : k.id;
    });
  }

  void _drop(LayoutDrag d, int row, int col) {
    if (d.item case final item?) {
      _place(item, row, col);
    } else if (_draft.byId(d.keyId) case final k? when k.row == row && k.col == col) {
      // Held a moment and let go where it was: a slow tap, not a move.
      _tapKey(k);
    } else {
      _moveTo(d.keyId!, row, col);
    }
  }

  void _tapItem(LibraryItem item) {
    final picked = _draft.byId(_picked);
    if (_changing && picked != null) {
      _draft.replace(picked.id, item.json);
      HapticFeedback.mediumImpact();
      setState(() => _changing = false);
      return;
    }
    if (_space case (final r, final c)) return _place(item.json, r, c);
    HapticFeedback.selectionClick();
    setState(() {
      final same = _placing?.id == item.id;
      _settle();
      _placing = same ? null : item;
    });
  }

  void _duplicate(LayoutKey k) {
    final copy = _draft.duplicate(k.id);
    if (copy == null) return _refuse(k.id, tr('The screen is full. Make a space first.'));
    HapticFeedback.mediumImpact();
    setState(() => _picked = copy.id);
  }

  void _say(String words) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(words)));

  /// A layout suggested from the venue's own sales (owner, 2026-11-03): best
  /// sellers where the hand goes first, departments together. Into the editor
  /// as one step, for the manager to look at, change and Save, or undo.
  Future<void> _suggest() async {
    if (ref.read(tapProvider).demo) return _say(tr('Suggestions use the venue\'s own sales: sign in to a venue to try them.'));
    final answer = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (c) => _SuggestSheet(ask: (goal) => ref.read(apiProvider).suggestLayout(widget.form, widget.screen.id, goal: goal)),
    );
    if (answer == null || !mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _settle();
      _picked = null;
      _changing = false;
    });
    final out = _draft.suggest(
      [for (final b in answer['buttons'] as List? ?? const []) if (b is Map) Map<String, dynamic>.from(b)],
      known: {for (final b in widget.screen.buttons) ?b.pluId},
    );
    _say(out == 0
        ? tr('Suggested layout in place. Move anything you like, then Save.')
        : tr('Suggested layout in place. There was no room for {0} of the products.', [out]));
  }

  /// This device's own layout taken away, so the till's shows again.
  Future<void> _backToTill() async {
    final tablet = widget.form == 'tablet';
    final sure = await askSure(
      context,
      title: tr('Back to the till\'s {0}?', [widget.screen.name]),
      words: tablet ? tr('The layout made for iPads is taken away, and the till\'s own shows on them again.') : tr('The layout made for phones is taken away, and the till\'s own shows on them again.'),
      yes: tr('Use the till\'s'),
      key: 'back-to-till-yes',
    );
    if (sure && mounted) await _send(null);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final where = await askWhere(
      context,
      screen: widget.screen.name,
      form: widget.form,
      stop: _notForTills(),
      also: [
        if (_tillsDiffer) tr('They have it arranged differently now, and that is replaced.'),
        if (_othersKeep) widget.form == 'tablet' ? tr('Phones keep the layout made for them.') : tr('iPads keep the layout made for them.'),
      ],
    );
    if (where != null && mounted) await _send(where);
  }

  /// Why this page cannot be the venue's own: it would leave the tills with a
  /// dead key or none at all. Null when it can.
  String? _notForTills() {
    final names = _names(ref.read(tapProvider));
    if (_draft.keys.every((k) => k.isBlank)) return tr('There are no keys on it to give them.');
    // Its real kind is not known here, so it would go back as an empty space.
    if (_draft.keys.any((k) => k.json['kind'] == 'unknown')) return tr('It has a key that is newer than this app. Update the app first.');
    final held = <String>{
      for (final k in _draft.keys)
        if (k.button.functionKey case final f? when k.button.kind == ScreenButtonKind.function && f.isNotEmpty && !tillPageFunctions.contains(f)) names.real(k.button) ?? names.of(k.button),
    };
    return held.isEmpty ? null : tr('Not with {0} on it. Tills keep that on their bars.', [held.join(', ')]);
  }

  /// The tills' page is not what this one was opened from: this device has a
  /// layout of its own, or the back office changed the page in the meantime.
  bool get _tillsDiffer {
    final theirs = ref.read(tapProvider).config.screens.byId(widget.screen.id);
    String keys(TillScreen s) => jsonEncode([for (final b in s.buttons) b.toJson()]);
    return theirs != null && keys(theirs) != keys(widget.screen);
  }

  /// The other kind of device has its own layout of this page, which goes on
  /// showing there whatever the tills are given.
  bool get _othersKeep => ref.read(tapProvider).config.goLayouts[widget.form == 'tablet' ? 'phone' : 'tablet']?['${widget.screen.id}'] is List;

  /// Null puts this kind of device back to the till's own screen.
  Future<void> _send(SaveWhere? where) async {
    final s = ref.read(tapProvider);
    final clerk = s.clerk;
    if (clerk == null) return _say(tr('Sign on again to save. Your changes are still here.'));
    // Read before the save: it can change what the other devices have.
    final everyone = !_othersKeep;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final tablet = widget.form == 'tablet';
    try {
      if (!s.demo) {
        final api = ref.read(apiProvider);
        if (where == SaveWhere.everywhere) {
          await api.saveVenueScreen(widget.screen.id, _draft.toJson(), form: widget.form, clerkId: clerk.id, pin: clerk.pin);
        } else {
          await api.saveLayout(widget.form, widget.screen.id, where == null ? null : _draft.toJson(), clerkId: clerk.id, pin: clerk.pin);
        }
        await ref.read(tapProvider.notifier).refresh();
        final lost = where == SaveWhere.here ? _lost() : const <String>{};
        if (lost.isNotEmpty) {
          if (!mounted) return;
          _draft.saved();
          _say(tr('Saved, but the back office left out what {0} does. It needs its update to keep it on a sale page.', [lost.join(', ')]));
          return;
        }
      }
      if (mounted) Navigator.pop(context);
      messenger.showSnackBar(SnackBar(
        content: Text(switch (where) {
          // Nothing keeps it in the demo, so nothing says it was saved.
          _ when s.demo => tr('Demo: {0} not saved', [widget.screen.name]),
          null => tr('Back to the till\'s layout'),
          SaveWhere.everywhere => everyone ? tr('{0} saved on every till and iPad', [widget.screen.name]) : tr('{0} saved on every till', [widget.screen.name]),
          SaveWhere.here => tablet ? tr('{0} saved for iPads', [widget.screen.name]) : tr('{0} saved for phones', [widget.screen.name]),
        }),
      ));
    } on TapApiError catch (e) {
      final old = e.status == 404 && where == SaveWhere.everywhere && !e.message.startsWith('No such screen');
      if (mounted) _say(old ? tr('The back office needs its update before it can save to every till. Your changes are still here.') : e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The functions an older back office took off the keys it stored: it keeps
  /// some (Pay, Void) for the till's bars only.
  Set<String> _lost() {
    final s = ref.read(tapProvider);
    final now = s.config.goLayouts[widget.form]?['${widget.screen.id}'];
    if (now is! List) return const {};
    final names = _names(s);
    return {
      for (final k in _draft.keys)
        if (k.button.kind == ScreenButtonKind.function && (k.button.functionKey ?? '').isNotEmpty)
          if (now.whereType<Map<dynamic, dynamic>>().where((b) => b['row'] == k.row && b['col'] == k.col).firstOrNull case final b? when b['kind'] == 'function' && b['functionKey'] == null) names.of(k.button),
    };
  }

  Future<void> _leave() async {
    final sure = await askSure(
      context,
      title: tr('Leave without saving?'),
      words: tr('Your changes to {0} will be lost.', [widget.screen.name]),
      yes: tr('Leave'),
      key: 'leave-yes',
      red: true,
    );
    if (sure && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final names = _names(s);
    final size = MediaQuery.sizeOf(context);
    // The library beside the grid where there is width for both; under it on
    // an upright iPad and on a phone. By the device, not by the room left, so
    // the keyboard never turns the page round.
    final beside = size.width >= 640 && size.width > size.height;
    final narrow = size.width < 600;
    final picked = _draft.byId(_picked);

    final grid = GridEditor(
      draft: _draft,
      names: names,
      picked: _picked,
      space: _space,
      asking: _placing != null || _moving != null,
      refused: _refused,
      onKey: _tapKey,
      onSpace: _tapSpace,
      onDrop: _drop,
      onResize: (k, rows, cols, part) => _draft.resize(k.id, rows, cols, part: part),
    );

    final Widget panel = picked != null && !_changing
        ? KeyPanel(
            key: ValueKey('panel-${picked.id}'),
            draft: _draft,
            layoutKey: picked,
            names: names,
            hasPhoto: (picked.button.imageUrl ?? '').isNotEmpty || (picked.button.kind == ScreenButtonKind.product && (names.byPlu[picked.button.pluId]?.imageUrl ?? '').isNotEmpty),
            onClose: () => setState(() {
              _settle();
              _picked = null;
            }),
            onChange: () => setState(() {
              _settle();
              _changing = true;
            }),
            onMove: () => setState(() {
              _settle();
              _moving = picked.id;
            }),
            onDuplicate: () => _duplicate(picked),
            onRemove: () {
              HapticFeedback.mediumImpact();
              _draft.remove(picked.id);
            },
            onRefused: () => _refuse(picked.id, tr('There is no room. Move or shrink the key beside it.')),
          )
        : LibraryPanel(
            key: ValueKey('library${_changing ? '-change' : ''}'),
            items: libraryOf(screen: widget.screen, screens: s.config.screens, categories: s.categories, products: s.products),
            onScreen: {
              for (final k in _draft.keys)
                if (KeyKind.from(k.button.kind) case final kind?) '${kind.name}-${k.button.pluId ?? k.button.functionKey ?? k.button.targetScreenId ?? k.button.modifierGroupId}',
            },
            names: names,
            chosen: _placing?.id,
            onTap: _tapItem,
            startWith: _changing && picked != null ? KeyKind.from(picked.button.kind) : null,
            changing: _changing && picked != null ? names.of(picked.button) : null,
            onBack: () => setState(() => _changing = false),
          );

    final side = DecoratedBox(
      decoration: BoxDecoration(
        color: context.goCard,
        border: beside ? Border(left: BorderSide(color: context.goLine)) : Border(top: BorderSide(color: context.goLine)),
      ),
      child: Material(type: MaterialType.transparency, child: panel),
    );
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _guide(context, picked, names, steps: narrow),
      Expanded(child: Padding(padding: EdgeInsets.fromLTRB(12, 4, 12, beside ? 12 + MediaQuery.paddingOf(context).bottom : 12), child: grid)),
    ]);

    return PopScope(
      canPop: !_draft.changed && !_saving,
      onPopInvokedWithResult: (done, _) {
        if (!done && !_saving) unawaited(_leave());
      },
      child: Scaffold(
        appBar: _bar(context, narrow: narrow),
        // Held still while it saves: a key moved then would be lost with the page.
        body: AbsorbPointer(
          absorbing: _saving,
          child: LayoutBuilder(
            builder: (context, box) => beside
                ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: left),
                    SizedBox(width: size.width >= 1000 ? 320 : 290, child: side),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: left),
                    SizedBox(height: box.maxHeight * (narrow ? 0.48 : 0.42), child: side),
                  ]),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _bar(BuildContext context, {required bool narrow}) => AppBar(
        toolbarHeight: 64,
        titleSpacing: 0,
        title: FitText(narrow ? widget.screen.name : tr('Arrange {0}', [widget.screen.name]),
            maxLines: 1, minSize: 14, style: Theme.of(context).appBarTheme.titleTextStyle ?? const TextStyle(fontSize: 20)),
        actions: [
          if (!narrow) ..._steps(),
          MenuAnchor(
            builder: (context, menu, _) => IconButton(
              key: const ValueKey('layout-menu'),
              tooltip: tr('More'),
              onPressed: _saving ? null : () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.more_horiz_rounded),
            ),
            menuChildren: [
              _choice(context, 'layout-suggest', Icons.auto_awesome_rounded, tr('Suggest a layout'), _suggest),
              _choice(context, 'layout-back', Icons.settings_backup_restore_rounded, tr('Back to the till\'s'), _backToTill),
            ],
          ),
          const SizedBox(width: 6),
          // In the middle of the bar at a height of its own: an app bar would
          // stretch the key to its edges.
          Center(
            child: FilledButton(
              key: const ValueKey('layout-save'),
              style: FilledButton.styleFrom(minimumSize: const Size(84, 48), padding: const EdgeInsets.symmetric(horizontal: 20)),
              onPressed: _saving ? null : _save,
              child: _saving ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(tr('Save'), maxLines: 1),
            ),
          ),
          const SizedBox(width: 12),
        ],
      );

  Widget _choice(BuildContext context, String key, IconData icon, String words, VoidCallback onTap) => MenuItemButton(
        key: ValueKey(key),
        style: MenuItemButton.styleFrom(minimumSize: const Size(220, 52), padding: const EdgeInsets.symmetric(horizontal: 16)),
        leadingIcon: Icon(icon, size: 22),
        onPressed: onTap,
        child: Text(words, style: const TextStyle(fontSize: 16)),
      );

  List<Widget> _steps() => [
        IconButton(key: const ValueKey('layout-undo'), tooltip: tr('Undo'), onPressed: _draft.canUndo && !_saving ? _draft.undo : null, icon: const Icon(Icons.undo_rounded)),
        IconButton(key: const ValueKey('layout-redo'), tooltip: tr('Redo'), onPressed: _draft.canRedo && !_saving ? _draft.redo : null, icon: const Icon(Icons.redo_rounded)),
      ];

  /// One line over the grid: what to do next, and the way out of it.
  Widget _guide(BuildContext context, LayoutKey? picked, KeyNames names, {required bool steps}) {
    final moving = _draft.byId(_moving);
    final waiting = _placing != null || moving != null || _space != null;
    final words = _why ??
        (_placing != null
            ? tr('Tap a space for {0}', [_placing!.name])
            : moving != null
                ? tr('Tap a space for {0}', [names.of(moving.button)])
                : _space != null
                    ? tr('Now choose what goes there')
                    : picked != null
                        ? tr('Hold and pull a key to move it. Pull its corner to change its size.')
                        : widget.form == 'phone'
                            ? tr('Phones keep this order, page keys first.')
                            : tr('Pull something on to an empty space, or tap a key to change it.'));
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(words,
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                  key: const ValueKey('layout-guide'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyMedium?.copyWith(
                    fontSize: 15,
                    height: 1.25,
                    letterSpacing: 0,
                    fontWeight: waiting || _why != null ? FontWeight.w700 : FontWeight.w400,
                    color: waiting || _why != null ? Theme.of(context).colorScheme.onSurface : context.goMuted,
                  )),
            ),
          ),
          if (waiting)
            TextButton(
              key: const ValueKey('layout-cancel'),
              style: TextButton.styleFrom(minimumSize: const Size(64, 48), foregroundColor: Theme.of(context).colorScheme.onSurface),
              onPressed: () => setState(_settle),
              child: Text(tr('Cancel')),
            )
          else if (steps)
            ..._steps()
          else
            const SizedBox(width: 12),
        ]),
      ),
    );
  }
}

/// Asks for a suggestion and shows what it would do before it is used.
class _SuggestSheet extends StatefulWidget {
  const _SuggestSheet({required this.ask});
  final Future<Map<String, dynamic>> Function(String goal) ask;
  @override
  State<_SuggestSheet> createState() => _SuggestSheetState();
}

class _SuggestSheetState extends State<_SuggestSheet> {
  final _goal = TextEditingController();
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _answer;

  @override
  void dispose() {
    _goal.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final a = await widget.ask(_goal.text.trim());
      if (mounted) setState(() => _answer = a);
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final a = _answer;
    final added = (a?['added'] as List? ?? const []).join(', ');
    final dropped = (a?['dropped'] as List? ?? const []).join(', ');
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.auto_awesome_rounded, color: Tp.lime),
          const SizedBox(width: 8),
          Expanded(child: Text(tr('Suggest a layout'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 6),
        Text(
          tr('DeepSeek looks at the last four weeks of sales and puts the best sellers where your hand goes first, each department together. Page and function keys stay where they are.'),
          style: t.bodyMedium,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _goal,
          maxLength: 300,
          decoration: InputDecoration(labelText: tr('Anything to aim for? (optional)'), hintText: tr('e.g. draught first, cocktails together')),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: const TextStyle(color: Tp.danger))),
        if (a != null) ...[
          Text('${a['summary'] ?? ''}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          for (final r in a['reasons'] as List? ?? const []) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $r', style: t.bodyMedium)),
          const SizedBox(height: 6),
          Text(
            [
              tr('{0} keys moved', [a['moved'] ?? 0]),
              if (added.isNotEmpty) tr('added: {0}', [added]),
              if (dropped.isNotEmpty) tr('taken off: {0}', [dropped]),
            ].join(' · '),
            style: t.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : _go,
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(a == null ? tr('Suggest') : tr('Suggest again')),
            ),
          ),
          if (a != null) ...[
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: () => Navigator.pop(context, a), child: Text(tr('Use it')))),
          ],
        ]),
      ]),
    );
  }
}
