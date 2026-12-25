// The screen programming page as pictures: beside the grid on an iPad on its
// side, under it upright and on a phone, Night and Day.
//
//   FLUTTER_ROOT=<sdk> flutter test store_shots/editor_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/layout_editor.dart';
import 'package:vesopa_go/ui/theme.dart';

import 'shots.dart';

const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);

Map<String, Object?> _p(int plu, String name, double price, String dept, {bool out = false}) =>
    {'pluid': plu, 'product_name': name, 'price': price, 'department_name': dept, 'out_of_stock': out ? 1 : 0};

final _raw = <String, dynamic>{
  'staff': <Object>[],
  'products': [
    _p(101, 'Carling', 4.6, 'Draught'),
    _p(102, 'Madri Excepcional', 5.4, 'Draught'),
    _p(103, 'Guinness', 5.6, 'Draught'),
    _p(104, 'Aspall Cyder', 5.2, 'Draught'),
    _p(105, 'Cloudy Lemonade', 3.1, 'Draught'),
    _p(201, 'Gordon\'s Gin', 3.9, 'Spirits'),
    _p(202, 'Welsh Dragon Whisky', 4.5, 'Spirits'),
    _p(301, 'House Burger', 13.5, 'Food'),
    _p(302, 'Fish and Chips', 14.25, 'Food'),
    _p(303, 'Sticky Toffee Pudding', 6.95, 'Food'),
    for (final (i, n) in ['Lime', 'Tonic', 'Cola'].indexed) {..._p(900 + i, n, 0.4, 'Mixers'), 'is_modifier': 1},
  ],
  'modifiers': {
    'groups': [
      {'id': 4, 'name': 'Which mixer?', 'screen_id': 90, 'min_select': 1},
    ],
    'products': <String, Object>{},
  },
  'screens': [
    {
      'id': 7, 'name': 'Draught', 'surface': 'sale', 'rows': 5, 'cols': 6,
      'buttons': [
        {'row': 0, 'col': 0, 'colSpan': 2, 'rowSpan': 2, 'kind': 'product', 'pluId': 101, 'fill': '#a5c715'},
        {'row': 0, 'col': 2, 'kind': 'product', 'pluId': 102},
        {'row': 0, 'col': 3, 'kind': 'product', 'pluId': 103, 'fill': '#111827'},
        {'row': 1, 'col': 2, 'kind': 'product', 'pluId': 104, 'fill': '#f4633a'},
        {'row': 1, 'col': 3, 'kind': 'product', 'pluId': 999},
        {'row': 2, 'col': 0, 'kind': 'product', 'pluId': 201, 'label': 'Gin', 'fill': '#4ba3f5'},
        {'row': 2, 'col': 1, 'kind': 'modifier', 'modifierGroupId': 4, 'fill': '#a435b0'},
        {'row': 0, 'col': 5, 'kind': 'page', 'targetScreenId': 8, 'fill': '#7c4a21'},
        {'row': 1, 'col': 5, 'kind': 'page', 'targetScreenId': 9, 'fill': '#7c4a21'},
        {'row': 4, 'col': 0, 'kind': 'function', 'functionKey': 'covers'},
        {'row': 4, 'col': 1, 'kind': 'function', 'functionKey': 'open_drawer'},
        {'row': 4, 'col': 2, 'kind': 'function', 'functionKey': 'print_bill'},
        {'row': 3, 'col': 4, 'colSpan': 2, 'kind': 'blank'},
      ],
    },
    {'id': 8, 'name': 'Spirits', 'surface': 'sale', 'rows': 5, 'cols': 6, 'buttons': [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 201}]},
    {'id': 9, 'name': 'Food', 'surface': 'sale', 'rows': 5, 'cols': 6, 'buttons': <Object>[]},
    {'id': 90, 'name': 'Mixers', 'surface': 'modifier', 'rows': 1, 'cols': 3, 'buttons': [for (var i = 0; i < 3; i++) {'row': 0, 'col': i, 'kind': 'product', 'pluId': 900 + i}]},
  ],
  'config': {'till': {'home_screen_id': 7}},
};

void main() {
  setUpAll(loadShotFonts);

  Future<void> open(WidgetTester tester, Size size, {Brightness b = Brightness.dark, String form = 'tablet', double text = 1, Map<String, dynamic> extra = const {}}) async {
    SharedPreferences.setMockInitialValues({});
    shotSize(tester, size);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(TapApi())]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad({..._raw, ...extra}, venue: _venue, clerk: _clerk);
    final screen = box.read(tapProvider).config.screens.byId(7)!;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tp.theme(b, font: 'Roboto'),
          routes: {'/': (_) => const Scaffold(), '/edit': (_) => LayoutEditorPage(screen: screen, form: form)},
          initialRoute: '/edit',
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('an iPad on its side', (tester) async {
    await open(tester, ipad);
    await shot(tester, 'editor_ipad');
    await tap(tester, key('library-function'));
    await tap(tester, key('library-item-function-void'));
    await shot(tester, 'editor_ipad_placing');
    await tap(tester, key('layout-space-3-3'));
    await tap(tester, key('layout-key-0'));
    await shot(tester, 'editor_ipad_key');
    // The library's Void, held over an empty space.
    await tap(tester, key('key-close'));
    await tap(tester, key('library-page'));
    final g = await tester.startGesture(tester.getCenter(key('library-item-page-8')));
    await tester.pump(const Duration(milliseconds: 300));
    await g.moveTo(tester.getCenter(key('layout-space-3-2')));
    await tester.pump(const Duration(milliseconds: 100));
    await shot(tester, 'editor_ipad_drag');
    await g.up();
    await tester.pumpAndSettle();
    await tap(tester, key('layout-save'));
    await shot(tester, 'editor_ipad_save');
  });

  testWidgets('an iPad on its side, Day', (tester) async {
    await open(tester, ipad, b: Brightness.light);
    await tap(tester, key('library-question'));
    await shot(tester, 'editor_ipad_day');
    await tap(tester, key('layout-key-4'));
    await shot(tester, 'editor_ipad_day_key');
  });

  testWidgets('an iPad upright', (tester) async {
    await open(tester, ipadUp);
    await shot(tester, 'editor_ipadup');
    await tap(tester, key('layout-key-5'));
    await shot(tester, 'editor_ipadup_key');
  });

  testWidgets('a phone', (tester) async {
    await open(tester, phone, form: 'phone');
    await shot(tester, 'editor_phone');
    await tap(tester, key('layout-key-1'));
    await shot(tester, 'editor_phone_key');
  });

  testWidgets('a small phone with large letters', (tester) async {
    await open(tester, const Size(320, 640), form: 'phone', text: 2);
    await shot(tester, 'editor_small');
    await tap(tester, key('layout-key-1'));
    await shot(tester, 'editor_small_key');
  });

  testWidgets('every till, asked again; and the suggestion sheet in large letters', (tester) async {
    await open(tester, ipad, extra: {
      'config': {
        ..._raw['config'] as Map,
        'layouts': {'phone': {'7': [{'row': 0, 'col': 0, 'kind': 'product', 'pluId': 101}]}},
      },
    });
    await tap(tester, key('layout-save'));
    await tap(tester, key('save-everywhere'));
    await shot(tester, 'editor_ipad_sure');
    await tester.pumpWidget(const SizedBox());
    await open(tester, const Size(320, 640), form: 'phone', text: 2);
    await tap(tester, key('layout-menu'));
    await tap(tester, key('layout-suggest'));
    await shot(tester, 'editor_small_suggest');
    await tester.pumpWidget(const SizedBox());
    await open(tester, const Size(320, 640), form: 'phone', text: 2);
    await tap(tester, key('layout-save'));
    await shot(tester, 'editor_small_save');
  });

  // The largest page and the thinnest one, with long names on them.
  for (final (name, size, rows, cols) in [('big', ipad, 10, 10), ('bigphone', phone, 10, 10), ('row', ipad, 1, 8), ('rowphone', phone, 1, 8)]) {
    testWidgets('$rows by $cols: $name', (tester) async {
      final products = _raw['products'] as List;
      await open(tester, size, form: size == phone ? 'phone' : 'tablet', extra: {
        'products': [...products, _p(400, 'Penderyn Myth Single Malt Welsh Whisky 35ml', 6.5, 'Spirits')],
        'screens': [
          {
            'id': 7, 'name': 'Everything behind the front bar', 'surface': 'sale', 'rows': rows, 'cols': cols,
            'buttons': [
              for (var i = 0; i < rows * cols; i++)
                if (i % 7 != 5)
                  {'row': i ~/ cols, 'col': i % cols, 'kind': 'product', 'pluId': [400, 101, 102, 201, 302, 303][i % 6], if (i.isEven) 'fill': ['#a5c715', '#4ba3f5', '#7c4a21'][i % 3]},
            ],
          },
        ],
      });
      await tap(tester, key('layout-key-0'));
      await shot(tester, 'editor_$name');
    });
  }
}
