/// The screen being programmed: every key where it is on the sale screen, a
/// quiet plus on every empty space, and somewhere to drop. Hold a key and pull
/// it to move it; pull the corner of the chosen one to change its size.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'draft.dart';
import 'key_face.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Something being dragged over the grid: a key already on it, or an [item]
/// from the library.
class LayoutDrag {
  const LayoutDrag.key(int this.keyId) : item = null;
  const LayoutDrag.item(Map<String, dynamic> this.item) : keyId = null;
  final int? keyId;
  final Map<String, dynamic>? item;

  /// How big what is under the finger is, for something from the library. Held
  /// by its middle, so the middle is where it is dropped.
  static const itemSize = Size(132, 72);
}

class GridEditor extends StatefulWidget {
  const GridEditor({
    super.key,
    required this.draft,
    required this.names,
    required this.picked,
    required this.space,
    required this.asking,
    required this.refused,
    required this.onKey,
    required this.onSpace,
    required this.onDrop,
    required this.onResize,
    this.showPrices = true,
  });

  final LayoutDraft draft;
  final KeyNames names;

  /// The chosen key, and the empty space waiting for something.
  final int? picked;
  final (int, int)? space;

  /// Whether the next tap on a space puts something there: the pluses light up.
  final bool asking;

  /// Shakes a key when it changes: which one, and how many times so far.
  final ValueNotifier<(int, int)> refused;

  final ValueChanged<LayoutKey> onKey;
  final void Function(int row, int col) onSpace;
  final void Function(LayoutDrag drag, int row, int col) onDrop;

  /// The corner pulled to this many rows and columns; false when it cannot be.
  final bool Function(LayoutKey key, int rowSpan, int colSpan, Object part) onResize;
  final bool showPrices;

  /// No cell gets smaller than a finger: a wide screen scrolls instead.
  static const minCellWidth = 52.0;
  static const minCellHeight = 48.0;

  @override
  State<GridEditor> createState() => _GridEditorState();
}

class _GridEditorState extends State<GridEditor> with SingleTickerProviderStateMixin {
  static const _gap = 8.0;
  final _area = GlobalKey();
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));
  int? _shaking;

  /// Where what is being dragged would land, and whether it may.
  ({int row, int col, int rowSpan, int colSpan, bool ok})? _landing;

  Size _cell = Size.zero;
  Object _pull = Object();

  LayoutDraft get _draft => widget.draft;

  @override
  void initState() {
    super.initState();
    widget.refused.addListener(_refuse);
  }

  @override
  void dispose() {
    widget.refused.removeListener(_refuse);
    _shake.dispose();
    super.dispose();
  }

  void _refuse() {
    HapticFeedback.heavyImpact();
    if (MediaQuery.disableAnimationsOf(context)) return;
    setState(() => _shaking = widget.refused.value.$1);
    _shake.forward(from: 0);
  }

  Rect _rect(int row, int col, int rowSpan, int colSpan) => Rect.fromLTWH(
        col * (_cell.width + _gap),
        row * (_cell.height + _gap),
        _cell.width * colSpan + _gap * (colSpan - 1),
        _cell.height * rowSpan + _gap * (rowSpan - 1),
      );

  /// The cell a drag is over. A key counts from its own corner, so a big one
  /// lands where it looks; something from the library from its middle.
  (int, int)? _cellUnder(DragTargetDetails<LayoutDrag> d) {
    final box = _area.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final at = box.globalToLocal(d.offset);
    final stepX = _cell.width + _gap, stepY = _cell.height + _gap;
    final key = _draft.byId(d.data.keyId);
    if (key != null) {
      return (
        (at.dy / stepY).round().clamp(0, math.max(0, _draft.rows - key.rowSpan)),
        (at.dx / stepX).round().clamp(0, math.max(0, _draft.cols - key.colSpan)),
      );
    }
    final middle = at + LayoutDrag.itemSize.center(Offset.zero);
    return ((middle.dy / stepY).floor().clamp(0, _draft.rows - 1), (middle.dx / stepX).floor().clamp(0, _draft.cols - 1));
  }

  void _over(DragTargetDetails<LayoutDrag> d) {
    final cell = _cellUnder(d);
    if (cell == null) return;
    final (r, c) = cell;
    final key = _draft.byId(d.data.keyId);
    // On a key it would swap with, or a space kept free, the whole of it.
    final other = _draft.at(r, c);
    final whole = other != null && other.id != key?.id ? other : null;
    final next = key != null
        ? (row: whole?.row ?? r, col: whole?.col ?? c, rowSpan: whole?.rowSpan ?? key.rowSpan, colSpan: whole?.colSpan ?? key.colSpan, ok: _draft.canMove(key.id, r, c))
        : (row: whole?.row ?? r, col: whole?.col ?? c, rowSpan: whole?.rowSpan ?? 1, colSpan: whole?.colSpan ?? 1, ok: _draft.canAdd(r, c));
    if (next == _landing) return;
    HapticFeedback.selectionClick();
    setState(() => _landing = next);
  }

  void _dropped(DragTargetDetails<LayoutDrag> d) {
    final cell = _cellUnder(d);
    setState(() => _landing = null);
    if (cell != null) widget.onDrop(d.data, cell.$1, cell.$2);
  }

  void _pullCorner(LayoutKey k, Offset global) {
    final box = _area.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.globalToLocal(global);
    int spans(double from, double to, double step, int most) => ((to - from + 18) / step).round().clamp(1, most);
    final now = _rect(k.row, k.col, 1, 1);
    final cs = spans(now.left, at.dx, _cell.width + _gap, _draft.cols - k.col);
    final rs = spans(now.top, at.dy, _cell.height + _gap, _draft.rows - k.row);
    if (rs == k.rowSpan && cs == k.colSpan) return;
    // A key in the way one way does not stop it growing the other.
    for (final (r, c) in [(rs, cs), (k.rowSpan, cs), (rs, k.colSpan)]) {
      if (r == k.rowSpan && c == k.colSpan) continue;
      if (widget.onResize(k, r, c, _pull)) {
        HapticFeedback.selectionClick();
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final rows = _draft.rows, cols = _draft.cols;
        _cell = Size(
          math.max(GridEditor.minCellWidth, (box.maxWidth - _gap * (cols - 1)) / cols),
          math.max(GridEditor.minCellHeight, (box.maxHeight - _gap * (rows - 1)) / rows),
        );
        final all = _rect(0, 0, rows, cols);
        Widget grid = SizedBox(width: all.width, height: all.height, child: _grid(context));
        if (all.height > box.maxHeight + 0.5) grid = SingleChildScrollView(child: grid);
        if (all.width > box.maxWidth + 0.5) grid = SingleChildScrollView(scrollDirection: Axis.horizontal, child: grid);
        return grid;
      });

  Widget _grid(BuildContext context) => DragTarget<LayoutDrag>(
        onWillAcceptWithDetails: (_) => true,
        onMove: _over,
        onLeave: (_) => setState(() => _landing = null),
        onAcceptWithDetails: _dropped,
        builder: (context, _, _) {
          final picked = _draft.byId(widget.picked);
          final landing = _landing;
          return Stack(key: _area, clipBehavior: Clip.none, children: [
            for (var r = 0; r < _draft.rows; r++)
              for (var c = 0; c < _draft.cols; c++)
                if (_draft.at(r, c) == null) Positioned.fromRect(rect: _rect(r, c, 1, 1), child: _space(context, r, c)),
            for (final k in _draft.keys)
              AnimatedPositioned.fromRect(
                key: ValueKey('layout-key-${k.id}'),
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                rect: _rect(k.row, k.col, k.rowSpan, k.colSpan),
                child: _key(context, k, chosen: k.id == picked?.id),
              ),
            if (landing != null)
              Positioned.fromRect(
                rect: _rect(landing.row, landing.col, landing.rowSpan, landing.colSpan),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: (landing.ok ? Tp.lime : Tp.danger).withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: landing.ok ? context.goLimeInk : Tp.danger, width: 2.5),
                    ),
                  ),
                ),
              ),
            if (picked != null) _corner(context, picked),
          ]);
        },
      );

  Widget _space(BuildContext context, int r, int c) {
    final chosen = widget.space == (r, c);
    final lit = chosen || widget.asking;
    return Semantics(
      button: true,
      selected: chosen,
      label: tr('Empty space, row {0}, column {1}', [r + 1, c + 1]),
      child: GestureDetector(
        key: ValueKey('layout-space-$r-$c'),
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSpace(r, c),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: chosen ? Tp.lime.withValues(alpha: context.goDark ? 0.18 : 0.25) : null,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: chosen ? context.goLimeInk : (lit ? context.goMuted : context.goLine), width: chosen ? 2 : 1),
          ),
          child: Center(child: Icon(Icons.add_rounded, size: lit ? 24 : 20, color: lit ? context.goLimeInk : context.goMuted.withValues(alpha: 0.55))),
        ),
      ),
    );
  }

  Widget _key(BuildContext context, LayoutKey k, {required bool chosen}) {
    final size = _rect(0, 0, k.rowSpan, k.colSpan).size;
    final face = _face(k, size);
    final tile = Semantics(
      button: true,
      selected: chosen,
      label: widget.names.of(k.button),
      excludeSemantics: true,
      onTap: () => widget.onKey(k),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onKey(k),
        child: Stack(fit: StackFit.expand, children: [
          face,
          if (chosen)
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: Theme.of(context).colorScheme.onSurface, width: 3)),
              ),
            ),
        ]),
      ),
    );
    return LongPressDraggable<LayoutDrag>(
      data: LayoutDrag.key(k.id),
      delay: const Duration(milliseconds: 220),
      onDragEnd: (_) => setState(() => _landing = null),
      feedback: DragLook(size: size, child: face),
      childWhenDragging: Opacity(opacity: 0.25, child: face),
      child: AnimatedBuilder(
        animation: _shake,
        builder: (_, child) => Transform.translate(
          offset: k.id == _shaking && _shake.isAnimating ? Offset(math.sin(_shake.value * math.pi * 5) * 6 * (1 - _shake.value), 0) : Offset.zero,
          child: child,
        ),
        child: tile,
      ),
    );
  }

  /// On a phone the cells are too narrow for a name: the key is drawn at the
  /// size it can be read at, then made smaller, so no word is cut in two.
  Widget _face(LayoutKey k, Size size) {
    final face = KeyFace(button: k.button, names: widget.names, showPrices: widget.showPrices);
    final scale = _cell.width / _readable;
    if (scale >= 1) return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: face);
    return MediaQuery.withNoTextScaling(
      child: FittedBox(fit: BoxFit.fill, child: SizedBox(width: size.width / scale, height: size.height / scale, child: face)),
    );
  }

  static const _readable = 88.0;

  /// The corner to pull, on the inside of the key so it is never cut off.
  Widget _corner(BuildContext context, LayoutKey k) {
    final rect = _rect(k.row, k.col, k.rowSpan, k.colSpan);
    final ink = Theme.of(context).colorScheme;
    // Small enough to leave most of a small key to its own tap.
    final touch = math.min(48.0, math.min(rect.width, rect.height) * 0.62);
    return AnimatedPositioned(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      left: rect.right - touch,
      top: rect.bottom - touch,
      width: touch,
      height: touch,
      child: Semantics(
        label: tr('Pull to change the size'),
        child: RawGestureDetector(
          key: const ValueKey('layout-corner'),
          behavior: HitTestBehavior.opaque,
          gestures: {
            _AtOnce: GestureRecognizerFactoryWithHandlers<_AtOnce>(_AtOnce.new, (g) {
              g.dragStartBehavior = DragStartBehavior.down;
              g.onStart = (_) => _pull = Object();
              g.onUpdate = (d) {
                final now = _draft.byId(k.id);
                if (now != null) _pullCorner(now, d.globalPosition);
              };
              g.onEnd = (_) => _draft.endPart();
            }),
          },
          child: Align(
            alignment: Alignment.bottomRight,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: ink.onSurface,
                borderRadius: const BorderRadius.only(topLeft: Radius.circular(10), bottomRight: Radius.circular(10)),
              ),
              child: RotatedBox(quarterTurns: 1, child: Icon(Icons.open_in_full_rounded, size: 14, color: ink.surface)),
            ),
          ),
        ),
      ),
    );
  }
}

/// A pull that starts under the finger, before the grid can take it for a
/// scroll.
class _AtOnce extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// What is under the finger while it is dragged, lifted off the page.
class DragLook extends StatelessWidget {
  const DragLook({super.key, required this.size, required this.child});
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
        size: size,
        child: Material(
          color: Colors.transparent,
          elevation: 10,
          borderRadius: BorderRadius.circular(10),
          child: child,
        ),
      );
}
