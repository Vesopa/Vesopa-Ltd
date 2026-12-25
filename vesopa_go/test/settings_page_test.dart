// Settings as one list of sections, cards included (owner, 2026-12-25): the
// menu has no Cards page, every row is there once, the Vesopa Reader's row says
// how the reader is, and both layouts fit every size Go runs on.
//
// Also renders the pages to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/settings_page_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/ui/sales_page.dart';
import 'package:vesopa_go/counter/ui/settings_page.dart';
import 'package:vesopa_go/counter/ui/shell.dart' show Shell;
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';
import 'package:vesopa_go/ui/pages/connection_page.dart';
import 'package:vesopa_go/ui/pages/member_sheet.dart';
import 'package:vesopa_go/ui/pages/vesopa_reader_page.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/vesopa_reader_tile.dart';

const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
// In a group with no keys at all; no group is every key.
const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234', permissions: '{}');
const _manager = Clerk(id: 2, name: 'Sian', pin: '4321');
const _reader = PairedReader(id: 'VR-A1B2C3', name: 'Bar reader', key: 'k');

class _FakeApi extends TapApi {
  List<Map<String, dynamic>> ours = const [];
  bool down = false;
  bool live = true;

  @override
  Future<List<Map<String, dynamic>>> readers() async {
    if (down) throw const TapApiError(0, 'Vesopa cannot be reached.');
    return ours;
  }

  @override
  Future<Map<String, dynamic>> stripeConfig() async => {'environment': live ? 'live' : 'test', 'ready': true};

  @override
  Future<Map<String, dynamic>> stripeReaders() async => {
        'readers': [
          {'id': 'tmr_1', 'label': 'Front desk', 'status': 'online', 'device_type': 'stripe_s700'},
        ],
      };

  @override
  Future<Map<String, dynamic>> getJson(String path) async => throw const TapApiError(404, 'not faked');
}

Future<void> _fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File(f.startsWith('.') ? f : '$root/bin/cache/artifacts/material_fonts/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  await load('Rubik', ['../vesopa_server/public/assets/fonts/rubik/rubik-400.ttf', '../vesopa_server/public/assets/fonts/rubik/rubik-700.ttf']);
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String? dir, String name) async {
  if (dir == null) return;
  await tester.runAsync(() async {
    await precacheImage(const AssetImage('assets/brand/go_mark.png'), key.currentContext!);
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  final dir = Platform.environment['SHOTS'];
  const phone = Size(393, 852);
  const ipad = Size(1180, 820);
  setUpAll(_fonts); // real letters, so what fits here fits on a device
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    VesopaReaders.debugReset();
  });

  Future<(_FakeApi, ProviderContainer)> open(
    WidgetTester tester,
    Size size, {
    SettingsLayout layout = SettingsLayout.twoSides,
    TargetPlatform platform = TargetPlatform.android,
    Clerk clerk = _clerk,
    Map<String, Object?> config = const {},
    PairedReader? reader,
    _FakeApi? fake,
    double text = 1,
    Brightness b = Brightness.light,
    GlobalKey? key,
    Widget? home,
    bool demo = false,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    if (reader != null) await VesopaReaders.save(reader);
    final api = fake ?? _FakeApi();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad({
      'staff': const [],
      'products': const [],
      'config': {
        'tap_provider': 'stripe',
        'card_machines': {'own': '', 'dojo': true, 'teya': false, 'stripe': true},
        'qr_pay': {'available': true},
        ...config,
      },
    }, venue: _venue, clerk: clerk);
    if (demo) box.read(tapProvider.notifier).startDemo();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        key: key ?? GlobalKey(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tp.theme(b, font: 'Rubik'),
          home: home ?? Scaffold(appBar: AppBar(title: const Text('Settings')), body: SettingsPage(layout: layout)),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return (api, box);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    debugDefaultTargetPlatformOverride = null;
  }

  // Not settle: something on a page may move for ever (a reader being asked).
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens a section from the list; on a phone that is a page.
  Future<void> section(WidgetTester tester, String id) async {
    final f = find.byKey(ValueKey('settings-$id'));
    await tester.scrollUntilVisible(f, 200, scrollable: find.descendant(of: find.byKey(const PageStorageKey('settings-list')), matching: find.byType(Scrollable)).first);
    await settle(tester);
    await tester.tap(f);
    await settle(tester);
  }

  /// The titles of the rows on show, scrolling [list] from its top to its end.
  Future<List<String>> titles(WidgetTester tester, String list) async {
    final seen = <int, String>{};
    final scroll = find.descendant(of: find.byKey(PageStorageKey('settings-$list')), matching: find.byType(Scrollable)).first;
    final position = tester.state<ScrollableState>(scroll).position;
    position.jumpTo(0);
    await tester.pump();
    while (true) {
      for (final e in find.descendant(of: scroll, matching: find.byWidgetPredicate((w) => w is ListTile && w.title is Text)).evaluate()) {
        final top = (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy + position.pixels;
        seen[top.round()] = ((e.widget as ListTile).title! as Text).data!;
      }
      if (position.pixels >= position.maxScrollExtent) return seen.values.toList();
      position.jumpTo((position.pixels + 200).clamp(0, position.maxScrollExtent));
      await tester.pump();
    }
  }

  const all = [
    'Control a screen or TV', 'Connect a screen or TV', 'Vesopa Play (Music)', 'No customer display yet', //
    'Card payments go through', 'Card reader', 'Send card payments to another device', 'Add a Vesopa Reader', 'Card payments and refunds',
    'Check a member\'s card', 'Check a gift card\'s balance', 'Read a staff card',
    'Receipt printer', 'Allergen alerts', 'Sounds', 'Keep the screen on', 'Full screen',
    'The Vesopa Kitchen', 'Refresh the menu and staff', 'Switch venue', 'Licences', 'Forget this device', 'Delete my Vesopa account',
  ];

  for (final (name, size, platform) in [
    ('an Android phone', phone, TargetPlatform.android),
    ('an iPhone', phone, TargetPlatform.iOS),
    ('an iPad', ipad, TargetPlatform.iOS),
  ]) {
    testWidgets('every row is there, once, on $name', (tester) async {
      await open(tester, size, layout: SettingsLayout.onePage, platform: platform);
      final rows = await titles(tester, 'all');
      for (final row in all) {
        expect(rows.where((r) => r == row), hasLength(1), reason: '$row on $name\n$rows');
      }
      expect(rows.toSet(), hasLength(rows.length), reason: 'a row twice: $rows');
      expect(rows, contains(platform == TargetPlatform.android ? 'Battery saving' : 'Keep working in the background'));
      expect(rows, isNot(contains('Tests for the payment companies')), reason: 'a manager\'s');
      expect(rows, isNot(contains('Vesopa AI')), reason: 'a manager\'s');
      if (name == 'an iPad') expect(rows.where((r) => r.contains('Tap to Pay')), isEmpty);
      await close(tester);
    });
  }

  testWidgets('a Bangladesh venue has its QR payment, not another country\'s cards', (tester) async {
    await open(tester, phone, layout: SettingsLayout.onePage, config: {
      'region': {
        'country': 'BD',
        'features': {
          'locked_go': ['kitchen', 'display', 'customers', 'gift_cards', 'ai'],
          'features': [{'id': 'tables', 'name': 'Tables'}],
        },
      },
    });
    final rows = await titles(tester, 'all');
    expect(rows, contains('QR Pay with BosheBoshe'));
    for (final gone in ['Card payments go through', 'Card reader', 'Send card payments to another device', 'Control a screen or TV', 'Connect a screen or TV', 'No customer display yet', 'Check a member\'s card', 'Check a gift card\'s balance']) {
      expect(rows, isNot(contains(gone)));
    }
    await close(tester);
  });

  testWidgets('the demo has nothing that needs a venue, and its own way out', (tester) async {
    await open(tester, phone, layout: SettingsLayout.onePage, demo: true);
    final rows = await titles(tester, 'all');
    expect(rows, containsAll(['Vesopa Play (Music)', 'Card payments and refunds', 'Licences', 'Leave the demo']));
    for (final gone in ['Forget this device', 'Delete my Vesopa account', 'Switch venue', 'Account checks', 'Add a Vesopa Reader', 'Control a screen or TV']) {
      expect(rows, isNot(contains(gone)));
    }
    await close(tester);
  });

  testWidgets('no Cards in the menu, and Settings is', (tester) async {
    await open(tester, phone, home: const Shell());
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await settle(tester);
    final menu = [for (final d in tester.widgetList<NavigationDrawerDestination>(find.byType(NavigationDrawerDestination, skipOffstage: false))) (d.label as Text).data];
    expect(menu, contains('Settings'));
    expect(menu, isNot(contains('Cards')));
    await close(tester);
  });

  testWidgets('the tests for the payment companies are a manager\'s, in About, in test mode', (tester) async {
    await open(tester, ipad, clerk: _manager, fake: _FakeApi()..live = false);
    await section(tester, 'about');
    expect(find.text('Tests for the payment companies'), findsOneWidget);
    await close(tester);
    await open(tester, ipad, clerk: _manager);
    await section(tester, 'about');
    expect(find.text('Licences'), findsOneWidget);
    expect(find.text('Tests for the payment companies'), findsNothing, reason: 'live');
    await close(tester);
  });

  testWidgets('a clerk with no permissions checks a member\'s card', (tester) async {
    await open(tester, phone);
    await section(tester, 'cards');
    final row = find.text('Check a member\'s card');
    await tester.scrollUntilVisible(row, 200, scrollable: find.descendant(of: find.byKey(const PageStorageKey('settings-cards')), matching: find.byType(Scrollable)).first);
    await settle(tester);
    await tester.tap(row);
    await settle(tester);
    expect(find.byType(MemberSheet), findsOneWidget);
    await close(tester);
  });

  testWidgets('card payments and refunds are the receipts, where a refund is recorded', (tester) async {
    await open(tester, ipad);
    await section(tester, 'cards');
    final row = find.text('Card payments and refunds');
    await tester.ensureVisible(row);
    await settle(tester);
    await tester.tap(row);
    await settle(tester);
    expect(find.byType(SalesPage), findsOneWidget);
    await close(tester);
  });

  testWidgets('the card reader is named, and online', (tester) async {
    await open(tester, ipad);
    await section(tester, 'cards');
    expect(find.textContaining('Front desk · Online', findRichText: true), findsOneWidget);
    await close(tester);
  });

  group('the Vesopa Reader', () {
    Finder says(String text) => find.descendant(of: find.byType(VesopaReaderTile), matching: find.textContaining(text, findRichText: true));

    testWidgets('none: the row adds one', (tester) async {
      await open(tester, ipad);
      await section(tester, 'cards');
      expect(says('Add a Vesopa Reader'), findsOneWidget);
      expect(says('Set one up over Bluetooth'), findsOneWidget);
      await close(tester);
    });

    testWidgets('through Vesopa: named, green, and the same on its own page', (tester) async {
      await open(tester, ipad, reader: _reader, fake: _FakeApi()..ours = [{'reader_id': _reader.id, 'name': 'Terrace reader', 'online': true, 'fw': '0.7.2'}]);
      await section(tester, 'cards');
      expect(says('Connected through Vesopa'), findsOneWidget);
      expect(says('Terrace reader · VR-A1B2C3'), findsOneWidget, reason: 'the name it has in the back office now');
      expect(tester.widget<StateLine>(find.descendant(of: find.byType(VesopaReaderTile), matching: find.byType(StateLine))).ok, isTrue);
      expect(find.descendant(of: find.byKey(const ValueKey('settings-cards')), matching: find.textContaining('Vesopa Reader connected', findRichText: true)), findsOneWidget);
      await tester.ensureVisible(find.byType(VesopaReaderTile));
      await settle(tester);
      await tester.tap(find.byType(VesopaReaderTile));
      await settle(tester);
      expect(find.byType(VesopaReaderPage), findsOneWidget);
      expect(find.textContaining('Connected through Vesopa', findRichText: true), findsOneWidget);
      expect(find.text('Reconnect over Bluetooth'), findsNothing);
      await close(tester);
    });

    testWidgets('not there: amber, and why; its page offers Bluetooth', (tester) async {
      await open(tester, ipad, reader: _reader, fake: _FakeApi()..down = true);
      await section(tester, 'cards');
      expect(says('Not reachable. Is it plugged in and on the Wi-Fi?'), findsOneWidget);
      expect(tester.widget<StateLine>(find.descendant(of: find.byType(VesopaReaderTile), matching: find.byType(StateLine))).ok, isFalse);
      await tester.ensureVisible(find.byType(VesopaReaderTile));
      await settle(tester);
      await tester.tap(find.byType(VesopaReaderTile));
      await settle(tester);
      expect(find.text('Reconnect over Bluetooth'), findsOneWidget);
      await close(tester);
    });

    testWidgets('every state has its words and its colour', (tester) async {
      await tester.pumpWidget(MaterialApp(theme: Tp.theme(Brightness.light), home: const Scaffold(body: VesopaReaderTile())));
      VesopaReaders.paired.value = const [_reader];
      for (final (reach, text, ok) in [
        (ReaderReach.checking, 'Checking…', null),
        (ReaderReach.wifi, 'Connected on this Wi-Fi', true),
        (ReaderReach.vesopa, 'Connected through Vesopa', true),
        (ReaderReach.otherDevice, 'Paired to another device. Add it again', false),
        (ReaderReach.offline, 'Not reachable. Is it plugged in and on the Wi-Fi?', false),
      ]) {
        VesopaReaders.link.value = ReaderLink(reach, id: _reader.id);
        await tester.pump();
        expect(says(text), findsOneWidget);
        expect(tester.widget<StateLine>(find.byType(StateLine)).ok, ok, reason: '$reach');
      }
    });

    testWidgets('on Network and hardware too, with the card reader by its name', (tester) async {
      await open(tester, ipad, platform: TargetPlatform.iOS, reader: _reader, home: const ConnectionPage(), fake: _FakeApi()..ours = [{'reader_id': _reader.id, 'name': 'Bar reader', 'online': true}]);
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Receipt printer'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Front desk · Online'), findsOneWidget);
      expect(find.text('Connected through Vesopa · Bar reader'), findsOneWidget);
      expect(find.textContaining('Apple'), findsNothing);
      await close(tester);
    });
  });

  group('two sides', () {
    testWidgets('an iPad has the section beside the list, the first one from the start', (tester) async {
      await open(tester, ipad);
      expect(find.byType(SegmentedButton<String>), findsOneWidget, reason: 'Language');
      await section(tester, 'printing');
      expect(find.text('Receipt printer'), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-printing')), findsOneWidget, reason: 'the list stays');
      await section(tester, 'network');
      expect(find.byType(ConnectionPage), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget, reason: 'no second bar');
      await close(tester);
    });

    testWidgets('a phone opens each on a page, and comes back to the list where it was', (tester) async {
      await open(tester, const Size(375, 667));
      final list = find.descendant(of: find.byKey(const PageStorageKey('settings-list')), matching: find.byType(Scrollable)).first;
      await section(tester, 'about');
      expect(find.text('Licences'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(0));
      expect(find.byKey(const ValueKey('settings-about')), findsOneWidget);
      await close(tester);
    });

    testWidgets('a section stays where it was when a page over it closes', (tester) async {
      await open(tester, const Size(1024, 500));
      await section(tester, 'cards');
      final row = find.text('Card payments and refunds');
      final pane = find.descendant(of: find.byKey(const PageStorageKey('settings-cards')), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(row, 150, scrollable: pane);
      await settle(tester);
      final was = tester.state<ScrollableState>(pane).position.pixels;
      await tester.tap(row);
      await settle(tester);
      await tester.pageBack();
      await settle(tester);
      expect(tester.state<ScrollableState>(pane).position.pixels, was);
      expect(was, greaterThan(0));
      await close(tester);
    });

    testWidgets('arrow keys go through the list and into a section', (tester) async {
      await open(tester, ipad);
      Focus.of(tester.element(find.text('Selling'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(tester);
      expect(find.byKey(const ValueKey('section-look')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(find.ancestor(of: find.byElementPredicate((e) => e == focused), matching: find.byKey(const ValueKey('section-look'))), findsOneWidget);
      await close(tester);
    });
  });

  group('it fits', () {
    const sizes = [Size(320, 568), phone, Size(852, 393), Size(768, 1024), Size(1024, 768), ipad, Size(1366, 1024)];
    for (final text in [1.0, 1.6]) {
      for (final lang in ['en', 'cy']) {
        testWidgets('both layouts, every size, letters at $text, in $lang', (tester) async {
          await tester.runAsync(() => Lang.setMine(lang == 'en' ? null : lang));
          for (final size in sizes) {
            for (final layout in SettingsLayout.values) {
              final where = '$size ${layout.name} $text $lang';
              await open(tester, size, layout: layout, text: text, clerk: _manager, reader: _reader, platform: TargetPlatform.iOS);
              expect(tester.takeException(), isNull, reason: where);
              if (layout == SettingsLayout.onePage) {
                await titles(tester, 'all');
                expect(tester.takeException(), isNull, reason: where);
              } else {
                for (final id in ['language', 'screens', 'cards', 'printing', 'network', 'selling', 'look', 'device', 'venue', 'about', 'leaving']) {
                  await section(tester, id);
                  expect(tester.takeException(), isNull, reason: '$where, $id');
                  if (id != 'network') await titles(tester, id);
                  expect(tester.takeException(), isNull, reason: '$where, $id');
                  if (size.width < 840) {
                    Navigator.of(tester.element(find.byType(AppBar).last)).pop();
                    await settle(tester);
                  }
                }
              }
              await tester.pumpWidget(const SizedBox());
            }
          }
          await tester.runAsync(() => Lang.setMine(null));
          await close(tester);
        });
      }
    }
  });

  testWidgets('pictures', (tester) async {
    if (dir == null) return;
    final fake = _FakeApi()..ours = [{'reader_id': _reader.id, 'name': 'Bar reader', 'online': true, 'fw': '0.7.2'}];
    for (final (name, size, layout, b) in [
      ('settings_two_sides_ipad', ipad, SettingsLayout.twoSides, Brightness.light),
      ('settings_two_sides_ipad_night', ipad, SettingsLayout.twoSides, Brightness.dark),
      ('settings_two_sides_phone', phone, SettingsLayout.twoSides, Brightness.light),
      ('settings_one_page_ipad', ipad, SettingsLayout.onePage, Brightness.light),
      ('settings_one_page_phone', phone, SettingsLayout.onePage, Brightness.light),
    ]) {
      final key = GlobalKey();
      await open(tester, size, layout: layout, b: b, clerk: _manager, reader: _reader, fake: fake, key: key, platform: TargetPlatform.iOS);
      if (layout == SettingsLayout.twoSides) {
        if (size == phone) await _shot(tester, key, dir, name);
        await section(tester, 'cards');
        if (size == ipad) {
          tester.state<ScrollableState>(find.descendant(of: find.byKey(const PageStorageKey('settings-list')), matching: find.byType(Scrollable)).first).position.jumpTo(0);
          await settle(tester);
        }
        await _shot(tester, key, dir, size == phone ? '${name}_cards' : name);
      } else {
        await _shot(tester, key, dir, name);
      }
      await close(tester);
    }
  });
}
