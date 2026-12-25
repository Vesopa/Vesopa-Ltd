// Programming a sale screen on the device (owner, 2026-12-25): the rules of
// the grid, then the page by hand: adding, moving, changing, undoing, and
// where it is saved.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/layout/draft.dart';
import 'package:vesopa_go/ui/layout_editor.dart';
import 'package:vesopa_go/ui/theme.dart';

const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);

Map<String, Object?> _p(int plu, String name, double price, String dept) => {'pluid': plu, 'product_name': name, 'price': price, 'department_name': dept};

final _products = [
  _p(101, 'Carling', 4.6, 'Draught'),
  _p(102, 'Guinness', 5.6, 'Draught'),
  _p(301, 'House Burger', 13.5, 'Food'),
  {..._p(900, 'Tonic', 0.4, 'Mixers'), 'is_modifier': 1},
];

/// Keys 0 to 5, in this order.
final _buttons = <Map<String, Object?>>[
  {'row': 0, 'col': 0, 'kind': 'product', 'pluId': 101, 'fontFamily': 'rubik', 'fontSize': 18},
  {'row': 0, 'col': 1, 'kind': 'product', 'pluId': 102, 'label': 'Stout', 'fill': '#7c4a21'},
  {'row': 0, 'col': 2, 'colSpan': 2, 'kind': 'page', 'targetScreenId': 8, 'hereFill': '#ffffff'},
  {'row': 1, 'col': 0, 'kind': 'function', 'functionKey': 'print_bill'},
  {'row': 1, 'col': 1, 'kind': 'product', 'pluId': 999},
  {'row': 2, 'col': 0, 'colSpan': 2, 'kind': 'blank'},
];

final _raw = <String, dynamic>{
  'staff': <Object>[],
  'products': _products,
  'modifiers': {
    'groups': [
      {'id': 4, 'name': 'Which mixer?', 'screen_id': 90},
    ],
    'products': <String, Object>{},
  },
  'screens': [
    {'id': 7, 'name': 'Draught', 'surface': 'sale', 'rows': 3, 'cols': 4, 'buttons': _buttons},
    {'id': 8, 'name': 'Food', 'surface': 'sale', 'rows': 3, 'cols': 4, 'buttons': <Object>[]},
    {'id': 90, 'name': 'Mixers', 'surface': 'modifier', 'rows': 1, 'cols': 3, 'buttons': [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 900}]},
    {'id': 91, 'name': 'The bar', 'surface': 'bottombar', 'rows': 1, 'cols': 3, 'buttons': <Object>[]},
  ],
  'config': {'till': {'home_screen_id': 7}},
};

LayoutDraft _draft([List<Map<String, Object?>>? buttons]) =>
    LayoutDraft.of(TillScreen.fromJson({'id': 7, 'name': 'Draught', 'rows': 3, 'cols': 4, 'buttons': buttons ?? _buttons}));

/// The back office: what was sent to it, and how it answers a save.
class _Office {
  final saves = <(String, Map<String, dynamic>)>[];
  int status = 200;
  String? error;

  /// Keeps a save waiting until it completes.
  Completer<void>? hold;

  /// An older back office blanks the functions it keeps for the till's bars.
  bool blanks = false;
  Map<String, dynamic> layouts = {};

  Future<http.Response> answer(http.Request r) async {
    http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});
    final path = r.url.path;
    if (r.method == 'PUT') {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      saves.add((path, body));
      await hold?.future;
      if (status != 200) return error == null ? http.Response('Cannot PUT', status) : json({'error': error}, status);
      layouts = {
        if (body['buttons'] is List)
          '7': [
            for (final b in body['buttons'] as List)
              if (blanks && const {'void', 'pay'}.contains((b as Map)['functionKey'])) {...b, 'functionKey': null} else b,
          ],
      };
      return json({'ok': true, 'buttons': body['buttons']});
    }
    if (path == '/api/tap/layouts') return json({'layouts': r.url.queryParameters['form'] == 'tablet' ? layouts : <String, Object>{}});
    if (path == '/api/till/screens') return json({'screens': _raw['screens']});
    if (path.contains('modifiers')) return json(_raw['modifiers'] as Object);
    if (path.contains('products')) return json({'items': _products});
    if (path.contains('staff')) return json({'items': <Object>[]});
    return json({'error': 'not faked'}, 404);
  }
}

void main() {
  group('the grid', () {
    test('adds to an empty space or the whole of one kept free, never on a key', () {
      final d = _draft();
      expect(d.add({'kind': 'function', 'functionKey': 'void'}, 0, 0), isNull);
      expect(d.changed, isFalse);
      final v = d.add({'kind': 'function', 'functionKey': 'void'}, 1, 2)!;
      expect((v.row, v.col, v.rowSpan, v.colSpan), (1, 2, 1, 1));
      final kept = d.add({'kind': 'product', 'pluId': 301}, 2, 1)!;
      expect((kept.row, kept.col, kept.colSpan), (2, 0, 2));
      expect(d.keys.where((k) => k.isBlank), isEmpty);
    });

    test('moves to a space, swaps with a key of its size, and stops at the rest', () {
      final d = _draft();
      expect(d.move(0, 1, 3), isTrue);
      expect((d.byId(0)!.row, d.byId(0)!.col), (1, 3));
      expect(d.move(0, 0, 1), isTrue);
      expect((d.byId(0)!.row, d.byId(0)!.col), (0, 1));
      expect((d.byId(1)!.row, d.byId(1)!.col), (1, 3));
      // One cell on to a key two wide, and a wide one off the edge.
      expect(d.move(0, 0, 2), isFalse);
      expect(d.move(2, 1, 3), isFalse);
      // The wide key swaps with the wide space kept free.
      expect(d.move(2, 2, 0), isTrue);
      expect((d.byId(5)!.row, d.byId(5)!.col), (0, 2));
      // A step to the side, over where it already is.
      expect(d.move(5, 0, 2), isTrue);
    });

    test('grows only into empty cells', () {
      final d = _draft();
      expect(d.resize(4, 1, 2), isTrue);
      expect(d.resize(4, 1, 4), isFalse);
      expect(d.resize(4, 2, 2), isFalse, reason: 'the space kept free is under it');
      expect(d.resize(0, 0, 1), isFalse);
      expect(d.byId(4)!.colSpan, 2);
    });

    test('every step back and forward again, and fifty of them', () {
      final d = _draft();
      for (var i = 0; i < 60; i++) {
        d.change(0, {'fill': '#0000${(16 + i).toRadixString(16)}'});
      }
      var back = 0;
      while (d.canUndo && back < 60) {
        d.undo();
        back++;
      }
      expect(back, 60);
      expect(d.changed, isFalse);
      expect(d.byId(0)!.button.fill, isNull);
      d.redo();
      expect(d.byId(0)!.button.fill, const Color(0xFF000010));
      d.remove(0);
      expect(d.canRedo, isFalse);
    });

    test('a name typed is one step back', () {
      final d = _draft();
      for (final v in ['L', 'La', 'Lag']) {
        d.change(0, {'label': v}, part: 'name-0');
      }
      d.endPart();
      d.change(0, {'label': 'Lager'}, part: 'name-0');
      d.undo();
      expect(d.byId(0)!.button.label, 'Lag');
      d.undo();
      expect(d.byId(0)!.button.label, isNull);
      expect(d.changed, isFalse);
    });

    test('keeps every field it does not know, and the ones the model leaves out', () {
      final screen = TillScreen.fromJson({
        'id': 7, 'name': 'X', 'rows': 2, 'cols': 2,
        'buttons': [
          {'row': 0, 'col': 0, 'kind': 'product', 'pluId': 101, 'showLabel': true, 'imageScale': 80, 'fontSize': 18, 'hereBar': 'brand'},
          {'row': 1, 'col': 1, 'kind': 'hologram'},
        ],
      });
      final d = LayoutDraft.of(screen, raw: [
        {'row': 0, 'col': 0, 'kind': 'product', 'pluId': 101, 'shine': 3, 'ink': null},
        {'row': 1, 'col': 1, 'kind': 'hologram', 'beam': 'blue'},
      ]);
      d.change(0, {'fill': '#112233'});
      final [a, b] = d.toJson();
      expect(a, containsPair('shine', 3));
      expect(a, containsPair('showLabel', true));
      expect(a, containsPair('imageScale', 80));
      expect(a, containsPair('fontSize', 18));
      expect(a, containsPair('hereBar', 'brand'));
      expect(a.containsKey('ink'), isFalse);
      expect(b, containsPair('kind', 'hologram'));
      expect(b, containsPair('beam', 'blue'));
    });

    test('a new job keeps the place and the look, not the old name', () {
      final d = _draft()..replace(1, {'kind': 'function', 'functionKey': 'covers'});
      expect(d.byId(1)!.json, {'row': 0, 'col': 1, 'rowSpan': 1, 'colSpan': 1, 'kind': 'function', 'fill': '#7c4a21', 'functionKey': 'covers'});
    });

    test('a copy goes to the next space it fits, and nowhere on a full screen', () {
      final d = _draft();
      final copy = d.duplicate(1)!;
      expect((copy.row, copy.col, copy.button.label), (1, 2, 'Stout'));
      final full = LayoutDraft(rows: 1, cols: 1, buttons: [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 1}]);
      expect(full.duplicate(0), isNull);
    });
  });

  group('the grid, tried hard', () {
    test('a page made smaller: keys past its edge are left out, one over it is cut', () {
      final d = LayoutDraft.of(TillScreen.fromJson({
        'id': 7, 'name': 'X', 'rows': 2, 'cols': 2,
        'buttons': [
          {'row': 0, 'col': 1, 'colSpan': 3, 'rowSpan': 4, 'kind': 'product', 'pluId': 101},
          {'row': 4, 'col': 0, 'kind': 'product', 'pluId': 102},
        ],
      }));
      expect(d.toJson(), [containsPair('pluId', 101)]);
      expect((d.keys.single.rowSpan, d.keys.single.colSpan), (2, 1));
      expect(d.changed, isFalse);
    });

    test('the same again is not a step, and there and back is not a change', () {
      final d = _draft();
      d.change(1, {'fill': '#7c4a21'});
      expect(d.canUndo, isFalse);
      d.move(0, 1, 3);
      expect(d.changed, isTrue);
      d.move(0, 0, 0);
      expect(d.changed, isFalse);
      d.change(0, {'label': 'x'});
      d.change(0, {'label': null});
      expect(d.changed, isFalse);
    });

    test('a key of every kind comes back from a save as it went in', () {
      final keys = [
        {'row': 0, 'col': 0, 'rowSpan': 1, 'colSpan': 1, 'kind': 'product', 'pluId': 101, 'label': 'A', 'fill': '#112233', 'ink': '#ffffff', 'emoji': 'x', 'imageUrl': '/uploads/a.png', 'imageFit': 'contain', 'imageScale': 80, 'imageX': 5, 'imageY': -5, 'showLabel': true, 'fontFamily': 'rubik', 'fontSize': 20},
        {'row': 0, 'col': 1, 'rowSpan': 1, 'colSpan': 1, 'kind': 'function', 'functionKey': 'print_bill'},
        {'row': 0, 'col': 2, 'rowSpan': 2, 'colSpan': 2, 'kind': 'blank'},
        {'row': 1, 'col': 0, 'rowSpan': 1, 'colSpan': 1, 'kind': 'page', 'targetScreenId': 8, 'hereFill': '#ffffff', 'hereBar': 'brand'},
        {'row': 1, 'col': 1, 'rowSpan': 1, 'colSpan': 1, 'kind': 'modifier', 'modifierGroupId': 4},
      ];
      expect(_draft(keys).toJson(), keys);
    });

    test('a suggestion moves products only: keys not saved yet stay, looks stay, nothing overlaps', () {
      final d = _draft();
      // Since the screen was opened: Void where a product is about to be
      // suggested, a burger, and Carling renamed.
      d.add({'kind': 'function', 'functionKey': 'void'}, 1, 2);
      d.add({'kind': 'product', 'pluId': 301}, 1, 3);
      d.change(0, {'label': 'Lager'});
      final out = d.suggest([
        {'row': 1, 'col': 2, 'kind': 'product', 'pluId': 101},
        {'row': 0, 'col': 0, 'kind': 'product', 'pluId': 102},
        {'row': 1, 'col': 0, 'kind': 'function', 'functionKey': 'print_bill'},
        {'id': 9, 'row': 0, 'col': 1, 'kind': 'product', 'pluId': 777, 'label': null},
      ], known: {101, 102, 999});
      expect(out, 0);
      expect(d.at(1, 2)!.button.functionKey, 'void');
      expect(d.at(0, 0)!.button.label, 'Stout');
      expect(d.at(0, 1)!.json, {'row': 0, 'col': 1, 'rowSpan': 1, 'colSpan': 1, 'kind': 'product', 'pluId': 777});
      expect(d.keys.where((k) => k.button.pluId == 101).single.button.label, 'Lager');
      expect(d.keys.where((k) => k.button.pluId == 301), hasLength(1));
      expect(d.keys.where((k) => k.button.functionKey == 'print_bill'), hasLength(1));
      expect(d.keys.where((k) => k.isBlank), hasLength(1));
      for (final k in d.keys) {
        expect(d.fits(k.row, k.col, rowSpan: k.rowSpan, colSpan: k.colSpan, except: {k.id}), isTrue, reason: '${k.json}');
      }
      d.undo();
      expect(d.at(0, 0)!.button.label, 'Lager');
    });

    test('a suggestion with no room left says how many are out', () {
      final d = LayoutDraft(rows: 1, cols: 2, buttons: [{'row': 0, 'col': 0, 'kind': 'function', 'functionKey': 'covers'}]);
      expect(d.suggest([for (var i = 0; i < 3; i++) {'row': 0, 'col': 1, 'kind': 'product', 'pluId': i}], known: {}), 2);
      expect(d.keys, hasLength(2));
    });
  });

  group('the page', () {
    Finder key(String k) => find.byKey(ValueKey(k));
    Future<void> tap(WidgetTester tester, String k) async {
      await tester.tap(key(k));
      await tester.pumpAndSettle();
    }

    late ProviderContainer last;
    Map<String, dynamic> layouts(Map<String, dynamic> of) => {'config': {...(_raw['config'] as Map), 'layouts': of}};
    Future<_Office> open(WidgetTester tester, {Size size = const Size(1080, 810), String form = 'tablet', _Office? office, double text = 1, Map<String, dynamic> extra = const {}}) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final o = office ?? _Office();
      final api = TapApi(base: 'https://office.test', client: MockClient(o.answer))..office = _venue.office;
      final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
      addTearDown(box.dispose);
      box.read(tapProvider.notifier).debugLoad({..._raw, ...extra}, venue: _venue, clerk: _clerk);
      last = box;
      final config = box.read(tapProvider).config;
      final screen = withGoLayout(config.screens.byId(7)!, config, form);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: MaterialApp(
          theme: Tp.theme(Brightness.dark),
          routes: {'/': (_) => const Scaffold(body: Text('The sale')), '/edit': (_) => LayoutEditorPage(screen: screen, form: form)},
          initialRoute: '/edit',
        ),
      ));
      await tester.pumpAndSettle();
      return o;
    }

    Map<String, dynamic>? sentAt(_Office o, int row, int col) =>
        (o.saves.last.$2['buttons'] as List).cast<Map<String, dynamic>>().where((b) => b['row'] == row && b['col'] == col).firstOrNull;

    Future<void> saveHere(WidgetTester tester) async {
      await tap(tester, 'layout-save');
      await tap(tester, 'save-here');
    }

    testWidgets('keys say what they are, never the word for their kind', (tester) async {
      await open(tester);
      expect(find.descendant(of: key('layout-key-0'), matching: find.text('Carling')), findsOneWidget);
      expect(find.descendant(of: key('layout-key-1'), matching: find.text('Stout')), findsOneWidget);
      expect(find.descendant(of: key('layout-key-2'), matching: find.text('Food')), findsOneWidget);
      expect(find.descendant(of: key('layout-key-3'), matching: find.text('Print bill')), findsOneWidget);
      expect(find.descendant(of: key('layout-key-3'), matching: find.text('Till only')), findsOneWidget);
      expect(find.descendant(of: key('layout-key-4'), matching: find.text('Not on the menu')), findsOneWidget);
      expect(find.descendant(of: key('layout-key-4'), matching: find.byIcon(Icons.warning_amber_rounded)), findsOneWidget);
      expect(find.text('product'), findsNothing);
      expect(find.text('Save'), findsOneWidget);
      // Clear of the bar's edges, top and bottom.
      final save = tester.getRect(key('layout-save')), bar = tester.getRect(find.byType(AppBar));
      expect(save.top - bar.top, greaterThanOrEqualTo(8));
      expect(bar.bottom - save.bottom, greaterThanOrEqualTo(8));
    });

    testWidgets('tap a function, then a space; saved for the iPads only', (tester) async {
      final o = await open(tester);
      await tap(tester, 'library-function');
      // Far down the list: the search finds it.
      await tester.enterText(key('library-search'), 'cover');
      await tester.pumpAndSettle();
      await tap(tester, 'library-item-function-covers');
      expect(find.text('Tap a space for Covers'), findsOneWidget);
      // A key in the way: refused, and still waiting.
      await tap(tester, 'layout-key-0');
      expect(find.text('There is a key there. Choose an empty space.'), findsOneWidget);
      await tap(tester, 'layout-space-1-2');
      await saveHere(tester);
      expect(o.saves.single.$1, '/api/tap/layouts/tablet/7');
      expect(o.saves.single.$2['clerk_id'], 1);
      expect(o.saves.single.$2['pin'], '1234');
      expect(sentAt(o, 1, 2), containsPair('functionKey', 'covers'));
      expect(sentAt(o, 1, 0), containsPair('functionKey', 'print_bill'));
      expect(sentAt(o, 0, 0), containsPair('fontFamily', 'rubik'));
      expect(sentAt(o, 0, 2), containsPair('hereFill', '#ffffff'));
      expect(find.text('The sale'), findsOneWidget);
      expect(find.text('Draught saved for iPads'), findsOneWidget);
    });

    testWidgets('a space first, then a page, a question and a product found by name', (tester) async {
      final o = await open(tester);
      await tap(tester, 'layout-space-1-2');
      expect(find.text('Now choose what goes there'), findsOneWidget);
      await tap(tester, 'library-page');
      expect(key('library-item-page-7'), findsNothing, reason: 'not a key to the screen it is on');
      expect(key('library-item-page-91'), findsNothing, reason: 'a bar is not a page');
      expect(find.descendant(of: key('library-item-page-8'), matching: find.text('On this screen')), findsOneWidget);
      await tap(tester, 'library-item-page-8');
      await tap(tester, 'layout-space-1-3');
      await tap(tester, 'library-question');
      await tap(tester, 'library-item-question-4');
      await tap(tester, 'layout-space-2-2');
      // One search, over every kind.
      await tester.enterText(key('library-search'), 'burger');
      await tester.pumpAndSettle();
      await tap(tester, 'library-item-product-301');
      await saveHere(tester);
      expect(sentAt(o, 1, 2), containsPair('targetScreenId', 8));
      expect(sentAt(o, 1, 3), allOf(containsPair('kind', 'modifier'), containsPair('modifierGroupId', 4)));
      expect(sentAt(o, 2, 2), containsPair('pluId', 301));
    });

    testWidgets('dragged from the library, held first or pulled sideways, and swapped by hand', (tester) async {
      final o = await open(tester);
      // Held first, as from under the grid.
      var g = await tester.startGesture(tester.getCenter(key('library-item-product-301')));
      await tester.pump(const Duration(milliseconds: 300));
      await g.moveTo(tester.getCenter(key('layout-space-1-3')));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      // Pulled sideways, at once, on to a key: refused.
      Future<void> pull(String from, Offset to) async {
        g = await tester.startGesture(tester.getCenter(key(from)));
        await g.moveBy(const Offset(-30, 0));
        await g.moveBy(const Offset(-30, 0));
        await g.moveTo(to);
        await tester.pump();
        await g.up();
        await tester.pumpAndSettle();
      }

      await pull('library-item-product-301', tester.getCenter(key('layout-key-0')));
      expect(find.text('There is a key there. Choose an empty space.'), findsOneWidget);
      await pull('library-item-product-102', tester.getCenter(key('layout-space-2-3')));
      // Carling held and dropped on Stout: they swap.
      g = await tester.startGesture(tester.getCenter(key('layout-key-0')));
      await tester.pump(const Duration(milliseconds: 300));
      await g.moveTo(tester.getCenter(key('layout-key-1')));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      await saveHere(tester);
      expect(sentAt(o, 1, 3), containsPair('pluId', 301));
      expect(sentAt(o, 2, 3), containsPair('pluId', 102));
      expect(sentAt(o, 0, 0), containsPair('label', 'Stout'));
      expect(sentAt(o, 0, 1), containsPair('pluId', 101));
    });

    testWidgets('a flick up the library scrolls it and picks nothing up', (tester) async {
      await open(tester, size: const Size(1080, 500));
      await tap(tester, 'library-function');
      final first = tester.getTopLeft(key('library-item-function-void'));
      await tester.drag(key('library-item-function-cancel'), const Offset(0, -80), kind: PointerDeviceKind.touch);
      await tester.pumpAndSettle();
      expect(key('library-item-function-void').evaluate().isEmpty || tester.getTopLeft(key('library-item-function-void')).dy < first.dy, isTrue);
      expect(find.textContaining('Tap a space'), findsNothing);
    });

    testWidgets('the key\'s own panel: name, colour, letters, size, copy, remove, and all of it undone', (tester) async {
      final o = await open(tester);
      await tap(tester, 'layout-key-0');
      await tester.enterText(key('key-name'), 'Lager');
      await tester.pumpAndSettle();
      expect(find.descendant(of: key('layout-key-0'), matching: find.text('Lager')), findsOneWidget);
      await tap(tester, 'swatch-#7c4a21'); // the venue's own, off the key beside it
      await tester.tap(find.text('White'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Wider'));
      await tester.pumpAndSettle();
      expect(find.text('There is no room. Move or shrink the key beside it.'), findsOneWidget);
      await tap(tester, 'key-duplicate');
      await saveHere(tester);
      expect(sentAt(o, 0, 0), allOf(containsPair('label', 'Lager'), containsPair('fill', '#7c4a21'), containsPair('ink', '#ffffff')));
      expect(sentAt(o, 1, 2), containsPair('label', 'Lager'));

      await tester.pumpWidget(const SizedBox());
      final again = await open(tester);
      await tap(tester, 'layout-key-1');
      await tap(tester, 'key-remove');
      expect(key('layout-key-1'), findsNothing);
      await tap(tester, 'layout-undo');
      expect(key('layout-key-1'), findsOneWidget);
      await tap(tester, 'layout-redo');
      expect(key('layout-key-1'), findsNothing);
      await saveHere(tester);
      expect(sentAt(again, 0, 1), isNull);
    });

    testWidgets('the corner pulled out and back, one step to undo', (tester) async {
      await open(tester);
      await tap(tester, 'layout-key-4');
      final cell = tester.getSize(key('layout-key-4')).width;
      final g = await tester.startGesture(tester.getCenter(key('layout-corner')));
      for (var i = 0; i < 4; i++) {
        await g.moveBy(Offset((cell * 2 + 16) / 4, 0));
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(key('layout-key-4')).width, closeTo(cell * 3 + 16, 1));
      expect(find.text('3 wide'), findsOneWidget);
      await tap(tester, 'layout-undo');
      expect(tester.getSize(key('layout-key-4')).width, closeTo(cell, 1));
    });

    testWidgets('what a key does, changed; and a move with taps alone', (tester) async {
      final o = await open(tester);
      await tap(tester, 'layout-key-1');
      await tap(tester, 'key-change');
      expect(find.text('What should Stout do?'), findsOneWidget);
      await tap(tester, 'library-function');
      await tap(tester, 'library-item-function-note');
      expect(find.descendant(of: key('layout-key-1'), matching: find.text('Notes')), findsOneWidget);
      await tap(tester, 'key-move');
      await tap(tester, 'layout-space-2-3');
      await saveHere(tester);
      expect(sentAt(o, 2, 3), allOf(containsPair('functionKey', 'note'), containsPair('fill', '#7c4a21'), isNot(contains('pluId')), isNot(contains('label'))));
    });

    testWidgets('every till and iPad: asked twice, then the venue\'s own screen', (tester) async {
      final o = await open(tester);
      await tap(tester, 'layout-key-1');
      await tap(tester, 'key-remove');
      await tap(tester, 'layout-save');
      await tap(tester, 'save-everywhere');
      expect(find.text('This changes Draught on every Windows till too.'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(o.saves, isEmpty);
      await tap(tester, 'layout-save');
      await tap(tester, 'save-everywhere');
      await tap(tester, 'save-everywhere-yes');
      expect(o.saves.single.$1, '/api/tap/screens/7/buttons');
      expect(o.saves.single.$2['form'], 'tablet');
      expect(find.text('The sale'), findsOneWidget);
    });

    testWidgets('an older back office cannot save to every till, and the changes stay', (tester) async {
      final o = await open(tester, office: _Office()..status = 404);
      await tap(tester, 'layout-key-1');
      await tap(tester, 'key-remove');
      await tap(tester, 'layout-save');
      await tap(tester, 'save-everywhere');
      await tap(tester, 'save-everywhere-yes');
      expect(o.saves, hasLength(1));
      expect(find.textContaining('The back office needs its update'), findsOneWidget);
      expect(key('layout-key-1'), findsNothing);
      expect(key('layout-key-0'), findsOneWidget);
    });

    testWidgets('Void: not for the tills\' sale page, and said when an older back office leaves it out', (tester) async {
      final o = await open(tester, office: _Office()..blanks = true);
      await tap(tester, 'library-function');
      await tap(tester, 'library-item-function-void');
      await tap(tester, 'layout-space-1-2');
      await tap(tester, 'layout-save');
      expect(find.text('Not with Void on it. Tills keep that on their bars.'), findsOneWidget);
      await tap(tester, 'save-everywhere');
      expect(o.saves, isEmpty);
      await tap(tester, 'save-here');
      expect(find.textContaining('left out what Void does'), findsOneWidget);
      expect(find.text('The sale'), findsNothing);
    });

    testWidgets('a slow tap is still a tap, on a key and in the library', (tester) async {
      await open(tester);
      Future<void> slow(String k) async {
        final g = await tester.startGesture(tester.getCenter(key(k)));
        await tester.pump(const Duration(milliseconds: 400));
        await g.up();
        await tester.pumpAndSettle();
      }

      await slow('layout-key-0');
      expect(key('key-name'), findsOneWidget);
      await tap(tester, 'key-close');
      await slow('library-item-product-301');
      expect(find.text('Tap a space for House Burger'), findsOneWidget);
    });

    testWidgets('nothing changes while it saves, and a save that fails keeps every edit', (tester) async {
      final o = await open(tester, office: _Office()..hold = Completer<void>()..status = 500..error = 'The back office is busy.');
      await tap(tester, 'layout-key-1');
      await tap(tester, 'key-remove');
      await tap(tester, 'layout-save');
      await tester.tap(key('save-here'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(o.saves, hasLength(1));
      await tester.tap(key('layout-key-0'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 300));
      expect(key('key-name'), findsNothing);
      o.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('The back office is busy.'), findsOneWidget);
      expect(key('layout-key-1'), findsNothing);
      await tap(tester, 'layout-key-0');
      expect(key('key-name'), findsOneWidget);
    });

    testWidgets('every till, from a device with its own layout: said before it replaces theirs', (tester) async {
      await open(tester, extra: layouts({
        'tablet': {'7': [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 102}]},
        'phone': {'7': [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 101}]},
      }));
      await tap(tester, 'layout-save');
      await tap(tester, 'save-everywhere');
      expect(find.textContaining('They have it arranged differently now, and that is replaced.'), findsOneWidget);
      expect(find.textContaining('Phones keep the layout made for them.'), findsOneWidget);
      await tap(tester, 'save-everywhere-yes');
      expect(find.text('Draught saved on every till'), findsOneWidget);
    });

    testWidgets('a refresh while editing leaves the edits, and the back office\'s own change is mentioned', (tester) async {
      await open(tester);
      await tap(tester, 'layout-key-1');
      await tap(tester, 'key-remove');
      last.read(tapProvider.notifier).debugLoad({
        ..._raw,
        'screens': [
          {'id': 7, 'name': 'Draught', 'surface': 'sale', 'rows': 3, 'cols': 4, 'buttons': [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 301}]},
        ],
      }, venue: _venue, clerk: _clerk);
      await tester.pumpAndSettle();
      expect(key('layout-key-1'), findsNothing);
      expect(find.descendant(of: key('layout-key-0'), matching: find.text('Carling')), findsOneWidget);
      await tap(tester, 'layout-save');
      await tap(tester, 'save-everywhere');
      expect(find.textContaining('They have it arranged differently now'), findsOneWidget);
    });

    testWidgets('an empty page, or a key newer than this app, never goes to the tills', (tester) async {
      Map<String, dynamic> page(List<Object> buttons) => {
            'screens': [{'id': 7, 'name': 'Draught', 'surface': 'sale', 'rows': 3, 'cols': 4, 'buttons': buttons}],
          };
      final o = await open(tester, extra: page([]));
      await tap(tester, 'layout-save');
      expect(find.text('There are no keys on it to give them.'), findsOneWidget);
      await tap(tester, 'save-everywhere');
      expect(key('save-everywhere-yes'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await open(tester, office: o, extra: page([{'row': 0, 'col': 0, 'kind': 'hologram'}, {'row': 0, 'col': 1, 'kind': 'product', 'pluId': 101}]));
      await tap(tester, 'layout-save');
      expect(find.text('It has a key that is newer than this app. Update the app first.'), findsOneWidget);
      expect(o.saves, isEmpty);
    });

    for (final (name, rows, cols, size) in [
      ('ten by ten on a phone', 10, 10, const Size(390, 844)),
      ('ten by ten on an iPad', 10, 10, const Size(1080, 810)),
      ('one row of eight', 1, 8, const Size(1080, 810)),
      ('one row of eight on a phone', 1, 8, const Size(390, 844)),
    ]) {
      testWidgets('$name: a key in the last space, and pulled wider', (tester) async {
        const long = 'Penderyn Myth Single Malt Welsh Whisky 35ml';
        final o = await open(tester, size: size, form: size.width < 600 ? 'phone' : 'tablet', extra: {
          'products': [..._products, _p(400, long, 6.5, 'Food')],
          'screens': [
            {'id': 7, 'name': 'Draught', 'surface': 'sale', 'rows': rows, 'cols': cols, 'buttons': [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 400}]},
          ],
        });
        await tap(tester, 'library-function');
        await tap(tester, 'library-item-function-pay');
        await tester.ensureVisible(key('layout-space-${rows - 1}-${cols - 1}'));
        await tester.pumpAndSettle();
        await tap(tester, 'layout-space-${rows - 1}-${cols - 1}');
        await tester.ensureVisible(key('layout-key-0'));
        await tester.pumpAndSettle();
        await tap(tester, 'layout-key-0');
        final g = await tester.startGesture(tester.getCenter(key('layout-corner')));
        await g.moveBy(Offset(tester.getSize(key('layout-key-0')).width + 8, 0));
        await g.up();
        await tester.pumpAndSettle();
        await saveHere(tester);
        expect(sentAt(o, rows - 1, cols - 1), containsPair('functionKey', 'pay'));
        expect(sentAt(o, 0, 0), containsPair('colSpan', 2));
      });
    }

    testWidgets('leaving with changes asks; without, it does not', (tester) async {
      await open(tester);
      await tap(tester, 'layout-key-1');
      await tap(tester, 'key-remove');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Leave without saving?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(key('layout-key-0'), findsOneWidget);
      await tap(tester, 'layout-undo');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('The sale'), findsOneWidget);
    });

    testWidgets('back to the till\'s asks first, then sends nothing in its place', (tester) async {
      final o = await open(tester);
      await tap(tester, 'layout-menu');
      await tap(tester, 'layout-back');
      expect(find.text('Back to the till\'s Draught?'), findsOneWidget);
      expect(o.saves, isEmpty);
      await tap(tester, 'back-to-till-yes');
      expect(o.saves.single.$1, '/api/tap/layouts/tablet/7');
      expect(o.saves.single.$2['buttons'], isNull);
    });

    for (final (name, size, text) in [('a phone', const Size(390, 844), 1.0), ('an upright iPad', const Size(810, 1080), 1.0), ('a small phone with large letters', const Size(320, 640), 2.0)]) {
      testWidgets('$name: the library under the grid, everything still possible', (tester) async {
        final o = await open(tester, size: size, form: size.width < 600 ? 'phone' : 'tablet', text: text);
        expect(tester.getTopLeft(key('library-search')).dy, greaterThan(tester.getBottomLeft(key('layout-key-3')).dy));
        await tap(tester, 'library-function');
        await tap(tester, 'library-item-function-pay');
        await tap(tester, 'layout-space-1-2');
        await tap(tester, 'layout-key-0');
        await tester.scrollUntilVisible(key('key-remove'), 120, scrollable: find.descendant(of: key('key-panel'), matching: find.byType(Scrollable)).first);
        await tester.pumpAndSettle();
        await tap(tester, 'key-remove');
        await saveHere(tester);
        expect(o.saves.single.$1, '/api/tap/layouts/${size.width < 600 ? 'phone' : 'tablet'}/7');
        expect(sentAt(o, 1, 2), containsPair('functionKey', 'pay'));
        expect(sentAt(o, 0, 0), isNull);
      });
    }
  });
}
