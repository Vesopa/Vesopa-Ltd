/// A sale screen being programmed (layout_editor.dart): its keys, what may be
/// done to them, and every step back and forward again. No drawing in here, so
/// the rules can be tested by themselves.
///
/// A key is kept as the back office's own JSON, so a field this editor does
/// not know (a font, a highlight, a picture's framing) goes back as it came.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../data/screen_set.dart';

/// One key on the grid. [id] is this editor's own, so a key that moves is
/// still the same key; it is never saved.
@immutable
class LayoutKey {
  LayoutKey(this.id, this.json);
  final int id;
  final Map<String, dynamic> json;

  int get row => (json['row'] as num?)?.toInt() ?? 0;
  int get col => (json['col'] as num?)?.toInt() ?? 0;
  int get rowSpan => (json['rowSpan'] as num?)?.toInt() ?? 1;
  int get colSpan => (json['colSpan'] as num?)?.toInt() ?? 1;

  late final ScreenButton button = ScreenButton.fromJson(json);

  /// A space the back office keeps free, bigger than one cell.
  bool get isBlank => button.kind == ScreenButtonKind.blank;

  bool covers(int r, int c) => r >= row && r < row + rowSpan && c >= col && c < col + colSpan;
  bool sameSize(LayoutKey o) => o.rowSpan == rowSpan && o.colSpan == colSpan;
}

class LayoutDraft extends ChangeNotifier {
  LayoutDraft({required this.rows, required this.cols, required List<Map<String, dynamic>> buttons}) {
    _keys = [for (final b in buttons) LayoutKey(_next++, b)];
    _saved = _keys;
  }

  /// [screen]'s keys as they were stored. [raw] is the same list as the back
  /// office sent it, where there is one: anything newer than this app on a key
  /// is taken from there.
  ///
  /// A page made smaller since can leave keys past its edge: the sale screen
  /// does not draw one that starts there, and the back office does not store
  /// it, so it is not here either; one that runs over is cut to the edge.
  factory LayoutDraft.of(TillScreen screen, {List<dynamic>? raw}) => LayoutDraft(
        rows: screen.rows,
        cols: screen.cols,
        buttons: [
          for (final b in screen.buttons)
            if (b.row >= 0 && b.col >= 0 && b.row < screen.rows && b.col < screen.cols)
              {
                ..._whole(b, raw),
                'rowSpan': math.min(b.rowSpan, screen.rows - b.row),
                'colSpan': math.min(b.colSpan, screen.cols - b.col),
              },
        ],
      );

  static Map<String, dynamic> _whole(ScreenButton b, List<dynamic>? raw) {
    final sent = raw?.whereType<Map<dynamic, dynamic>>().where((r) => r['row'] == b.row && r['col'] == b.col).firstOrNull;
    return {
      if (sent != null)
        for (final e in sent.entries)
          if (e.value != null) '${e.key}': e.value,
      ...b.toJson(),
      // toJson leaves these out of a key wearing its product's own photo.
      if (b.showLabel) 'showLabel': true,
      if (b.imageFit != ScreenImageFit.cover) 'imageFit': b.imageFit.key,
      if (b.imageScale != 100) 'imageScale': b.imageScale,
      if (b.imageX != 0) 'imageX': b.imageX,
      if (b.imageY != 0) 'imageY': b.imageY,
      // A kind from a newer back office, not our word for not knowing it.
      if (b.kind == ScreenButtonKind.unknown && sent?['kind'] != null) 'kind': sent!['kind'],
    };
  }

  final int rows;
  final int cols;

  /// As many steps back as are kept.
  static const most = 100;

  late List<LayoutKey> _keys;
  late List<LayoutKey> _saved;
  final _undo = <List<LayoutKey>>[];
  final _redo = <List<LayoutKey>>[];
  int _next = 0;

  /// What the last step was part of (a name being typed, a corner being
  /// pulled), so the whole of it is one step back.
  Object? _part;

  List<LayoutKey> get keys => _keys;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Whether anything is different from what is stored: a key moved away and
  /// back again is not.
  bool get changed =>
      !identical(_keys, _saved) &&
      !(_keys.length == _saved.length && _keys.every((k) => _saved.any((o) => o.id == k.id && mapEquals(o.json, k.json))));

  /// The keys as they are now are stored: leaving loses nothing.
  void saved() {
    _saved = _keys;
    _part = null;
    notifyListeners();
  }

  List<Map<String, dynamic>> toJson() => [for (final k in _keys) k.json];

  void _step(List<LayoutKey> next, {Object? part}) {
    if (part == null || part != _part || _undo.isEmpty) {
      _undo.add(_keys);
      if (_undo.length > most) _undo.removeAt(0);
    }
    _part = part;
    _redo.clear();
    _keys = next;
    notifyListeners();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_keys);
    _keys = _undo.removeLast();
    _part = null;
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_keys);
    _keys = _redo.removeLast();
    _part = null;
    notifyListeners();
  }

  /// The next change starts a step of its own.
  void endPart() => _part = null;

  LayoutKey? byId(int? id) => _keys.where((k) => k.id == id).firstOrNull;
  LayoutKey? at(int row, int col) => _keys.where((k) => k.covers(row, col)).firstOrNull;

  bool fits(int row, int col, {int rowSpan = 1, int colSpan = 1, Set<int> except = const {}}) =>
      _room(_keys, row, col, rowSpan, colSpan, except: except);

  bool _room(List<LayoutKey> keys, int row, int col, int rowSpan, int colSpan, {Set<int> except = const {}}) {
    if (row < 0 || col < 0 || rowSpan < 1 || colSpan < 1 || row + rowSpan > rows || col + colSpan > cols) return false;
    return !keys.any((k) =>
        !except.contains(k.id) && row < k.row + k.rowSpan && k.row < row + rowSpan && col < k.col + k.colSpan && k.col < col + colSpan);
  }

  /// Whether something from the library may go at [row], [col].
  bool canAdd(int row, int col) => fits(row, col) || (at(row, col)?.isBlank ?? false);

  /// [item] (its kind and what it points at) as a key at [row], [col], or in
  /// the whole of the space kept there. Null when a key is there already.
  LayoutKey? add(Map<String, dynamic> item, int row, int col) {
    final there = at(row, col);
    if (there != null && !there.isBlank) return null;
    if (there == null && !fits(row, col)) return null;
    final key = LayoutKey(_next++, {
      'row': there?.row ?? row,
      'col': there?.col ?? col,
      'rowSpan': there?.rowSpan ?? 1,
      'colSpan': there?.colSpan ?? 1,
      ...item,
    });
    _step([for (final k in _keys) if (k.id != there?.id) k, key]);
    return key;
  }

  /// Whether [id] may go to [row], [col]: an empty space it fits, or another
  /// key of its own size, which it swaps with.
  bool canMove(int id, int row, int col) {
    final k = byId(id);
    if (k == null) return false;
    if (fits(row, col, rowSpan: k.rowSpan, colSpan: k.colSpan, except: {id})) return true;
    final other = at(row, col);
    return other != null && other.id != id && other.sameSize(k);
  }

  bool move(int id, int row, int col) {
    final k = byId(id);
    if (k == null || !canMove(id, row, col)) return false;
    if (k.row == row && k.col == col) return true;
    final other = fits(row, col, rowSpan: k.rowSpan, colSpan: k.colSpan, except: {id}) ? null : at(row, col);
    LayoutKey to(LayoutKey key, int r, int c) => LayoutKey(key.id, {...key.json, 'row': r, 'col': c});
    _step([
      for (final o in _keys)
        if (o.id == id)
          to(o, other?.row ?? row, other?.col ?? col)
        else if (o.id == other?.id)
          to(o, k.row, k.col)
        else
          o,
    ]);
    return true;
  }

  bool resize(int id, int rowSpan, int colSpan, {Object? part}) {
    final k = byId(id);
    if (k == null) return false;
    if (k.rowSpan == rowSpan && k.colSpan == colSpan) return true;
    if (!fits(k.row, k.col, rowSpan: rowSpan, colSpan: colSpan, except: {id})) return false;
    change(id, {'rowSpan': rowSpan, 'colSpan': colSpan}, part: part);
    return true;
  }

  /// Sets fields on a key; a null takes the field off it.
  void change(int id, Map<String, dynamic> fields, {Object? part}) {
    final was = byId(id);
    if (was == null) return;
    final now = {...was.json, ...fields}..removeWhere((f, v) => v == null);
    // The same colour again is not a step to undo.
    if (mapEquals(was.json, now)) return;
    _step([
      for (final k in _keys)
        if (k.id == id) LayoutKey(id, now) else k,
    ], part: part);
  }

  /// The key does something else now. Its place, size, colours and lettering
  /// stay; its name and picture were about what it did before.
  void replace(int id, Map<String, dynamic> item) => change(id, {
        for (final f in const ['pluId', 'targetScreenId', 'functionKey', 'modifierGroupId', 'label', 'emoji', 'imageUrl', 'imageFit', 'imageScale', 'imageX', 'imageY', 'showLabel', 'hereFill', 'hereBar']) f: null,
        ...item,
      });

  /// A second key like this one, in the next space it fits (else a single
  /// cell). Null when the screen is full.
  LayoutKey? duplicate(int id) {
    final k = byId(id);
    if (k == null) return null;
    for (final (rs, cs) in [(k.rowSpan, k.colSpan), if (k.rowSpan * k.colSpan > 1) (1, 1)]) {
      final from = k.row * cols + k.col;
      for (var i = 1; i <= rows * cols; i++) {
        final cell = (from + i) % (rows * cols);
        final r = cell ~/ cols, c = cell % cols;
        if (!fits(r, c, rowSpan: rs, colSpan: cs)) continue;
        // Without the back office's number for the row it was copied from.
        final copy = LayoutKey(_next++, {...k.json, 'row': r, 'col': c, 'rowSpan': rs, 'colSpan': cs}..remove('id'));
        _step([..._keys, copy]);
        return copy;
      }
    }
    return null;
  }

  void remove(int id) => _step([for (final k in _keys) if (k.id != id) k]);

  /// A suggested layout, as one step. It was made from the layout as stored,
  /// so only its products are taken: every other key stays as it is here, a
  /// product already here keeps its look, and one put on since ([known] are
  /// the products the suggestion was made from) goes in a space that is left.
  /// Returns how many there was no room for.
  int suggest(List<Map<String, dynamic>> buttons, {required Set<int> known}) {
    final next = [for (final k in _keys) if (k.button.kind != ScreenButtonKind.product) k];
    final mine = [for (final k in _keys) if (k.button.kind == ScreenButtonKind.product) k];
    final placed = <int>{};
    final wanted = <LayoutKey>[];
    for (final b in buttons) {
      final s = ScreenButton.fromJson(b);
      final plu = s.pluId;
      if (s.kind != ScreenButtonKind.product || plu == null || !placed.add(plu)) continue;
      final own = mine.where((k) => k.button.pluId == plu).firstOrNull;
      wanted.add(LayoutKey(
        own?.id ?? _next++,
        {...own?.json ?? ({...b}..remove('id')), 'row': s.row, 'col': s.col, 'rowSpan': 1, 'colSpan': 1}..removeWhere((_, v) => v == null),
      ));
    }
    wanted.addAll([
      for (final k in mine)
        if (k.button.pluId case final plu when plu == null || !(placed.contains(plu) || known.contains(plu))) k,
    ]);
    // Everything that can have the place it was given, then the rest in what
    // is left, so one that is moved on never takes another's place.
    final homeless = <LayoutKey>[];
    for (final k in wanted) {
      (_room(next, k.row, k.col, k.rowSpan, k.colSpan) ? next : homeless).add(k);
    }
    var out = 0;
    for (final k in homeless) {
      final cell = [for (var i = 0; i < rows * cols; i++) i].where((i) => _room(next, i ~/ cols, i % cols, 1, 1)).firstOrNull;
      if (cell == null) {
        out++;
      } else {
        next.add(LayoutKey(k.id, {...k.json, 'row': cell ~/ cols, 'col': cell % cols, 'rowSpan': 1, 'colSpan': 1}));
      }
    }
    _step(next);
    return out;
  }
}
