/// Everything that can go on a screen, beside it: the venue's products, the
/// functions Go carries out, its other pages and its questions. Drag one on to
/// the grid, or tap it and then tap a space.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../data/screen_set.dart';
import '../../data/venue_data.dart' show VenueMenu;
import '../fit_text.dart';
import '../product_photo.dart' show photoUrl;
import '../programmed_grid.dart';
import '../theme.dart';
import 'grid_editor.dart';
import 'key_face.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// One thing in the library.
@immutable
class LibraryItem {
  const LibraryItem({required this.kind, required this.name, required this.json, this.note = '', this.group = '', this.photo = '', this.icon});
  final KeyKind kind;
  final String name;

  /// The key's kind and what it points at, in the back office's own fields.
  final Map<String, dynamic> json;
  final String note;

  /// The products' category, as the menu has it.
  final String group;
  final String photo;
  final IconData? icon;

  String get id => '${kind.name}-${json['pluId'] ?? json['functionKey'] ?? json['targetScreenId'] ?? json['modifierGroupId']}';

  bool matches(String q) => name.toLowerCase().contains(q) || group.toLowerCase().contains(q);
}

/// What each function does, in a few words: a manager picks by these.
const _functionNotes = <String, String>{
  'pay': 'Take the money for the sale',
  'void': 'Take a line off the sale',
  'cancel': 'Clear the whole sale',
  'save_table': 'Keep the sale on a table',
  'new_bill': 'Start another bill',
  'last_bill': 'Open the last receipt',
  'note': 'Add a note for the kitchen or bar',
  'customer': 'Put a customer on the sale',
  'open_drawer': 'Open the cash drawer',
  'go_sale': 'Back to the sale',
  'go_tables': 'Open the tables',
  'table_plan': 'Open the floor plan',
  'go_receipts': 'Open the receipts',
  'go_reports': 'Open the reports',
  'go_tickets': 'Open events and tickets',
  'go_settings': 'Open the settings',
  'refund': 'Give money back',
  'sign_off': 'Leave the till locked',
  'sign_on': 'Hand over to somebody else',
  'display_lock': 'Lock the customer screen',
  'clock_in_out': 'Start or end a shift',
  'covers': 'Say how many are eating',
};

/// The venue's library, in the order a manager looks: products by category,
/// then what each other kind has.
Map<KeyKind, List<LibraryItem>> libraryOf({
  required TillScreen screen,
  required ScreenSet screens,
  required List<MenuCategory> categories,
  required List<Product> products,
}) {
  final groups = {for (final c in categories) c.id: c.name};
  final order = {for (final (i, c) in categories.indexed) c.id: i};
  final sorted = [for (final p in products) if (p.plu != null) p]
    ..sort((a, b) {
      final by = (order[a.category] ?? 999).compareTo(order[b.category] ?? 999);
      return by != 0 ? by : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return {
    KeyKind.product: [
      for (final p in sorted)
        LibraryItem(
          kind: KeyKind.product,
          name: p.name,
          json: {'kind': 'product', 'pluId': p.plu},
          note: [money(p.priceMinor), if (p.outOfStock) tr('Sold out')].join(' · '),
          group: groups[p.category] ?? tr('Menu'),
          photo: p.imageUrl,
        ),
    ],
    KeyKind.function: [
      for (final f in goFunctions.entries)
        LibraryItem(
          kind: KeyKind.function,
          name: tr(f.value),
          json: {'kind': 'function', 'functionKey': f.key},
          note: switch (_functionNotes[f.key]) { null => '', final n => tr(n) },
          icon: functionIcons[f.key],
        ),
    ],
    KeyKind.page: [
      for (final s in screens.screens)
        if (s.surface == ScreenSurface.sale && s.id != screen.id)
          LibraryItem(
            kind: KeyKind.page,
            name: s.name,
            json: {'kind': 'page', 'targetScreenId': s.id},
            note: switch (s.buttons.length) { 0 => tr('No keys yet'), 1 => tr('1 key'), final n => tr('{0} keys', [n]) },
          ),
    ],
    KeyKind.question: [
      for (final g in VenueMenu.current.entries)
        if (int.tryParse(g.key) case final id?)
          LibraryItem(
            kind: KeyKind.question,
            name: g.value.name,
            json: {'kind': 'modifier', 'modifierGroupId': id},
            note: g.value.choices.map((c) => c.name).join(', '),
          ),
    ],
  };
}

class LibraryPanel extends StatefulWidget {
  const LibraryPanel({super.key, required this.items, required this.onScreen, required this.names, required this.chosen, required this.onTap, this.startWith, this.changing, this.onBack});

  final Map<KeyKind, List<LibraryItem>> items;

  /// The ids of what is on the screen already.
  final Set<String> onScreen;
  final KeyNames names;

  /// The one tapped, waiting for a space.
  final String? chosen;
  final ValueChanged<LibraryItem> onTap;
  final KeyKind? startWith;

  /// The key whose job is being changed; its name, and the way back to it.
  final String? changing;
  final VoidCallback? onBack;

  @override
  State<LibraryPanel> createState() => _LibraryPanelState();
}

class _LibraryPanelState extends State<LibraryPanel> {
  late KeyKind _kind = widget.startWith ?? KeyKind.product;
  final _search = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _q => _search.text.trim().toLowerCase();

  /// A heading, an item, or what to say when there are none.
  List<Object> get _rows {
    final q = _q;
    if (q.isEmpty) {
      final list = widget.items[_kind] ?? const [];
      if (list.isEmpty) {
        return [
          switch (_kind) {
            KeyKind.product => tr('No products yet. Add them in the back office.'),
            KeyKind.page => tr('No other pages yet. Add one in the back office, under Screen programming.'),
            KeyKind.question => tr('No questions yet. Add one in the back office, under Modifiers.'),
            KeyKind.function => tr('Nothing here'),
          },
        ];
      }
      if (_kind != KeyKind.product) return list;
      final out = <Object>[];
      String? group;
      for (final i in list) {
        if (i.group != group) out.add(_Heading(i.group));
        group = i.group;
        out.add(i);
      }
      return out;
    }
    // One search over everything, the open tab's finds first.
    final out = <Object>[];
    for (final k in [_kind, ...KeyKind.values.where((k) => k != _kind)]) {
      final found = [for (final i in widget.items[k] ?? const <LibraryItem>[]) if (i.matches(q)) i];
      if (found.isEmpty) continue;
      out
        ..add(_Heading(k.many))
        ..addAll(found);
    }
    return out.isEmpty ? [tr('Nothing like that')] : out;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final rows = _rows;
    final changing = widget.changing;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (changing != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 12, 0),
          child: Row(children: [
            IconButton(tooltip: tr('Back to the key'), onPressed: widget.onBack, icon: const Icon(Icons.arrow_back_rounded)),
            Expanded(
              child: Text(tr('What should {0} do?', [changing]), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0)),
            ),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: _tabs(context),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: TextField(
          key: const ValueKey('library-search'),
          controller: _search,
          textInputAction: TextInputAction.search,
          onChanged: (_) {
            setState(() {});
            if (_scroll.hasClients) _scroll.jumpTo(0);
          },
          decoration: InputDecoration(
            isDense: true,
            hintText: tr('Search'),
            prefixIcon: const Icon(Icons.search_rounded, size: 22),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(tooltip: tr('Clear'), onPressed: () => setState(_search.clear), icon: const Icon(Icons.close_rounded, size: 20)),
            contentPadding: const EdgeInsets.symmetric(vertical: 13),
            fillColor: context.goDark ? context.goRaised : context.goDeep,
          ),
        ),
      ),
      Expanded(
        child: ListView.builder(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(8, 0, 8, 12 + MediaQuery.paddingOf(context).bottom),
          itemCount: rows.length,
          itemBuilder: (context, i) => switch (rows[i]) {
            final LibraryItem item => _row(context, item),
            final _Heading h => Padding(
                padding: EdgeInsets.fromLTRB(8, i == 0 ? 4 : 14, 8, 4),
                child: Text(h.text, style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0, color: context.goMuted)),
              ),
            final other => Padding(
                padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
                child: Text('$other', textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(letterSpacing: 0, color: context.goMuted)),
              ),
          },
        ),
      ),
    ]);
  }

  Widget _tabs(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: context.goDark ? context.goDeep : context.goRaised, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        for (final k in KeyKind.values)
          Expanded(
            child: Semantics(
              button: true,
              selected: _kind == k,
              label: k.many,
              excludeSemantics: true,
              child: Material(
                color: _kind == k ? (context.goDark ? const Color(0xFF3A3A35) : Colors.white) : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  key: ValueKey('library-${k.name}'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    setState(() => _kind = k);
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                  },
                  child: SizedBox(
                    height: 52,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(k.icon, size: 20, color: k.ink(context)),
                      const SizedBox(height: 3),
                      SizedBox(
                        height: 17,
                        child: FitText(k.many,
                            maxLines: 1,
                            minSize: 7,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, height: 1.15, letterSpacing: 0, fontWeight: FontWeight.w600, color: _kind == k ? scheme.onSurface : context.goMuted)),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _row(BuildContext context, LibraryItem item) {
    final t = Theme.of(context).textTheme;
    final here = widget.onScreen.contains(item.id);
    final chosen = widget.chosen == item.id;
    // A price is worth its place beside it; what a function does is not.
    final note = [if (here) tr('On this screen'), if (item.note.isNotEmpty && (!here || item.kind == KeyKind.product)) item.note].join(' · ');
    final row = Semantics(
      button: true,
      selected: chosen,
      child: Material(
        color: chosen ? Tp.lime.withValues(alpha: context.goDark ? 0.2 : 0.25) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('library-item-${item.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => widget.onTap(item),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 4, 7),
              child: Row(children: [
                KindMark(kind: item.kind, icon: item.icon, photo: item.photo),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyLarge?.copyWith(fontSize: 15, height: 1.2, letterSpacing: 0, fontWeight: FontWeight.w600)),
                    if (note.isNotEmpty)
                      Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(fontSize: 13, height: 1.3, letterSpacing: 0, fontFeatures: Tp.tabular, color: context.goMuted)),
                  ]),
                ),
                if (widget.changing == null) Icon(Icons.drag_indicator_rounded, size: 20, color: context.goMuted.withValues(alpha: 0.7)),
                const SizedBox(width: 4),
              ]),
            ),
          ),
        ),
      ),
    );
    if (widget.changing != null) return row;
    final look = DragLook(
      size: LayoutDrag.itemSize,
      child: KeyFace(button: ScreenButton.fromJson({'row': 0, 'col': 0, ...item.json}), names: widget.names),
    );
    final data = LayoutDrag.item(item.json);
    Offset middle(Draggable<Object> _, BuildContext _, Offset _) => LayoutDrag.itemSize.center(Offset.zero);
    // Pulled sideways it comes at once (the grid is beside the list); held
    // first, it goes any way. A flick up or down still scrolls.
    return Builder(
      builder: (spot) => LongPressDraggable<LayoutDrag>(
        data: data,
        delay: const Duration(milliseconds: 220),
        dragAnchorStrategy: middle,
        feedback: look,
        // Held a moment and let go where it was: a slow tap.
        onDraggableCanceled: (_, at) {
          final box = spot.mounted ? spot.findRenderObject() as RenderBox? : null;
          if (box != null && box.size.contains(box.globalToLocal(at + LayoutDrag.itemSize.center(Offset.zero)))) widget.onTap(item);
        },
        child: Draggable<LayoutDrag>(data: data, affinity: Axis.horizontal, dragAnchorStrategy: middle, feedback: look, child: row),
      ),
    );
  }
}

class _Heading {
  const _Heading(this.text);
  final String text;
}

/// The small coloured mark of what kind of key something is, or its photo.
class KindMark extends StatelessWidget {
  const KindMark({super.key, required this.kind, this.icon, this.photo = '', this.size = 40});
  final KeyKind kind;
  final IconData? icon;
  final String photo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final mark = ColoredBox(
      color: kind.ink(context).withValues(alpha: context.goDark ? 0.18 : 0.14),
      child: Center(child: Icon(icon ?? kind.icon, size: size * 0.52, color: kind.ink(context))),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.25),
      child: SizedBox.square(
        dimension: size,
        child: photo.isEmpty
            ? mark
            : CachedNetworkImage(
                imageUrl: photoUrl(photo),
                fit: BoxFit.cover,
                memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                placeholder: (_, _) => mark,
                errorWidget: (_, _, _) => mark,
              ),
      ),
    );
  }
}
