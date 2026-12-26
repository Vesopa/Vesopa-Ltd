// The connection bar and the selling that waits under it (lib/ui/connection_bar.dart,
// lib/ui/go_frame.dart). The page stays there to be read and scrolled; what
// would change something is turned away (owner, 2026-10-27: no orders while
// the back office cannot be reached; 2026-12-24: no box and no "Try again").
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/ui/card_pay_screen.dart';
import 'package:vesopa_go/counter/ui/settings_page.dart';
import 'package:vesopa_go/counter/ui/start_pages.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/connection.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/modes/device_mode.dart';
import 'package:vesopa_go/ui/connection_bar.dart';
import 'package:vesopa_go/ui/go_frame.dart';
import 'package:vesopa_go/ui/theme.dart';

const _clerk = Clerk(id: 1, name: 'Sam', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
const _product = Product(id: 'p1', name: 'Coffee', priceMinor: 250, category: 'c1');

/// Says it is this mode, whatever was chosen.
class _Mode extends DeviceModeController {
  _Mode(this.mode);
  final DeviceMode mode;
  @override
  DeviceModeState build() => DeviceModeState(loaded: true, mode: mode);
}

/// A selling page: products that go on the bill, a line that is swiped off, a
/// long list, a field, and the ways out.
class _Sale extends ConsumerWidget {
  const _Sale(this.bill);
  final String bill;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Sale')),
        drawer: NavigationDrawer(children: [
          ListTile(title: const Text('Menu line'), onTap: () => Navigator.of(context).pop()),
        ]),
        body: Column(children: [
          const TextField(key: ValueKey('note')),
          Dismissible(
            key: const ValueKey('line'),
            confirmDismiss: (_) async {
              ref.read(tapProvider.notifier).addLine(bill, _product);
              return false;
            },
            child: const SizedBox(height: 60, width: double.infinity, child: Text('Swipe me')),
          ),
          Expanded(
            child: ListView(children: [
              for (var i = 0; i < 40; i++)
                ListTile(
                  title: Text('Product $i'),
                  onTap: () => ref.read(tapProvider.notifier).addLine(bill, _product),
                  onLongPress: () => ref.read(tapProvider.notifier).addLine(bill, _product),
                ),
            ]),
          ),
        ]),
      );
}

void main() {
  const phone = Size(390, 844), ipad = Size(1024, 1366);
  late Object? fails;
  late ProviderContainer box;
  late String bill;
  final bar = find.byKey(const ValueKey('connection-bar'));

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    fails = null;
  });
  tearDown(() => Lang.setMine('en'));

  int onBill() => box.read(tapProvider).bills[bill]!.lines.fold(0, (n, l) => n + l.quantity);
  Connection now() => box.read(connectionProvider);

  Future<void> open(WidgetTester tester, {Size size = phone, DeviceMode mode = DeviceMode.epos, double text = 1, bool still = false, Widget? page}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher
      ..textScaleFactorTestValue = text
      ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: still);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final api = TapApi(
      base: 'https://x',
      client: MockClient((req) async => fails == null ? http.Response(jsonEncode({'ok': true}), 200) : throw fails!),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(api), deviceModeProvider.overrideWith(() => _Mode(mode))],
      child: Consumer(builder: (context, ref, _) {
        box = ProviderScope.containerOf(context, listen: false);
        return const SizedBox();
      }),
    ));
    final go = box.read(tapProvider.notifier);
    await tester.pump(const Duration(seconds: 1)); // the start of the app, with nobody signed in
    go.debugLoad(const {'staff': [], 'products': [], 'config': {}}, venue: _venue, clerk: _clerk);
    await tester.pump();
    api.token = 't';
    bill = go.openTab('Sale').id;
    final home = page ?? _Sale(bill);
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(api), deviceModeProvider.overrideWith(() => _Mode(mode))],
      child: MaterialApp(
        theme: Tp.theme(Brightness.light),
        navigatorKey: goNavigator,
        home: home,
        builder: (context, child) => ConnectionBar(child: mode == DeviceMode.epos ? GoFrame(child: child!) : child!),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    await api.getJson('/till/products'); // running
    await tester.pump();
  }

  Future<void> down(WidgetTester tester, [Object why = const SocketException('Connection refused')]) async {
    fails = why;
    await box.read(apiProvider).getJson('/till/products').then((_) {}, onError: (Object _) {});
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> back(WidgetTester tester) async {
    fails = null;
    await tester.pump(const Duration(seconds: 3));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) => tester.pumpWidget(const SizedBox());

  testWidgets('down, it slides up over the page with no button, and back it turns green and goes', (tester) async {
    await open(tester);
    expect(bar, findsNothing);
    await down(tester);
    expect(find.text('Trying to reconnect'), findsOneWidget);
    expect(find.text('Selling waits, nothing is lost'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Waiting for the back office'), findsNothing);
    expect(find.text('Product 1').hitTestable(), findsOneWidget, reason: 'the page is there to be read');
    final b = tester.getRect(bar);
    expect(b.bottom, lessThan(844 - 60), reason: 'clear of the keys along the bottom');

    await down(tester, const SocketException("Failed host lookup: 'x'"));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('You\'re offline'), findsOneWidget);
    expect(find.text('It carries on when the Wi-Fi is back'), findsOneWidget);

    await back(tester);
    expect(find.text('You\'re back online'), findsOneWidget);
    expect((tester.widget<AnimatedContainer>(bar).decoration as BoxDecoration).color, const Color(0xFF1E7B3A));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    expect(bar, findsNothing);
    await close(tester);
  });

  testWidgets('a tap, a long press or a swipe while down adds nothing, and the bar says why; the list still scrolls', (tester) async {
    await open(tester);
    await tester.tap(find.text('Product 1'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(onBill(), 1, reason: 'selling works while all is well');

    await down(tester);
    await tester.tap(find.text('Product 1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(onBill(), 1);
    expect(now().nudges, 1);
    expect(find.text('Selling waits until you\'re back online'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2600));
    expect(find.text('Selling waits until you\'re back online'), findsNothing);
    expect(find.text('Selling waits, nothing is lost'), findsOneWidget);

    await tester.longPress(find.text('Product 2'));
    await tester.pump();
    expect((onBill(), now().nudges), (1, 2));
    await tester.drag(find.text('Swipe me'), const Offset(300, 0));
    await tester.pump(const Duration(seconds: 1));
    expect((onBill(), now().nudges), (1, 3));

    await tester.drag(find.text('Product 5'), const Offset(0, -300));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Product 1').hitTestable(), findsNothing, reason: 'it scrolled');
    expect((onBill(), now().nudges), (1, 3));

    await back(tester);
    await tester.tap(find.text('Product 8'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(onBill(), 2, reason: 'and sells again');
    await tester.pump(const Duration(seconds: 3));
    await close(tester);
  });

  testWidgets('with one finger resting on the screen, the next one\'s tap is turned away too', (tester) async {
    await open(tester);
    await down(tester);
    for (final first in ['Product 1', 'Swipe me']) {
      final thumb = await tester.startGesture(tester.getCenter(find.text(first)));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Product 2'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Product 3'));
      await tester.pump(const Duration(milliseconds: 500));
      await thumb.up();
      await tester.pump(const Duration(seconds: 1));
    }
    expect((onBill(), now().nudges), (0, 6));
    // Two at once, one of them on a way out, which opens the menu and nothing else.
    final thumb = await tester.startGesture(tester.getCenter(find.text('Product 1')));
    await tester.tap(find.byType(DrawerButton));
    await thumb.up();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Menu line'), findsOneWidget);
    expect(onBill(), 0);
    await close(tester);
  });

  testWidgets('a card reader being waited for keeps its Cancel, and a page its own Back key', (tester) async {
    await open(tester);
    await down(tester);
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    AlertDialog box(BuildContext c, String key) => AlertDialog(actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(key))]);
    showDialog<void>(context: goNavigator.currentContext!, barrierDismissible: false, builder: (c) => box(c, 'Cancel')).ignore();
    await settle();
    await tester.tap(find.text('Cancel'));
    await settle();
    expect(find.text('Cancel'), findsNothing);
    expect(now().nudges, 0);

    showDialog<void>(context: goNavigator.currentContext!, builder: (c) => box(c, 'Take it off')).ignore();
    await settle();
    await tester.tap(find.text('Take it off'));
    await settle();
    expect(find.text('Take it off'), findsOneWidget, reason: 'a question that can wait does');
    expect(now().nudges, 1);
    await tester.tapAt(const Offset(10, 400));
    await settle();

    goNavigator.currentState!
        .push(MaterialPageRoute<void>(
          builder: (c) => Scaffold(appBar: AppBar(leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(c))), body: const Text('A page')),
        ))
        .ignore();
    await settle();
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await settle();
    expect(find.text('A page'), findsNothing);
    await close(tester);
  });

  testWidgets('the menu, Back and an open sheet still work while down', (tester) async {
    await open(tester);
    await down(tester);
    await tester.tap(find.byType(DrawerButton));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Menu line'), findsOneWidget);
    await tester.tap(find.text('Menu line'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Menu line'), findsNothing);

    goNavigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(), body: const Text('A page'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('A page'), findsNothing);

    var pressed = 0;
    showDialog<void>(
      context: goNavigator.currentContext!,
      builder: (_) => WorksOffline(child: AlertDialog(content: TextButton(onPressed: () => pressed++, child: const Text('Read it')))),
    ).ignore();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Read it'));
    await tester.tapAt(const Offset(10, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(pressed, 1);
    expect(find.text('Read it'), findsNothing);
    expect(now().nudges, 0);
    await close(tester);
  });

  testWidgets('a payment on its screen keeps its Cancel, and Settings works', (tester) async {
    await open(tester);
    await down(tester);
    var cancelled = 0;
    goNavigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => CardPayScreen(amountMinor: 1000, heading: 'Card machine', machine: true, onCancel: () => cancelled++),
    )).ignore();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('cancel-payment')));
    await tester.pump(const Duration(milliseconds: 400));
    expect((cancelled, now().nudges), (1, 0));
    goNavigator.currentState!.pop();
    await tester.pump(const Duration(seconds: 1));

    goNavigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: SettingsPage()))).ignore();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('settings-language')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Cymraeg'), findsWidgets, reason: 'the row opened');
    expect(now().nudges, 0);
    await close(tester);
  });

  testWidgets('Enter or OK on a remote is a tap too, and typing is not', (tester) async {
    await open(tester);
    await down(tester);
    Focus.of(tester.element(find.text('Product 1'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect((onBill(), now().nudges), (0, 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(now().nudges, 2);
    tester.state<EditableTextState>(find.byType(EditableText)).widget.focusNode.requestFocus();
    await tester.pump();
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.space), isFalse, reason: 'left to the field');
    expect(now().nudges, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(now().nudges, 3, reason: 'Enter would send what was typed');
    await close(tester);
  });

  testWidgets('VoiceOver hears each state once, and presses nothing that changes the sale', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    tester.takeAnnouncements();
    await down(tester);
    expect([for (final a in tester.takeAnnouncements()) a.message], ['Trying to reconnect. Selling waits, nothing is lost']);
    await tester.pump(const Duration(seconds: 9));
    expect(tester.takeAnnouncements(), isEmpty);
    final row = tester.getSemantics(find.text('Product 1')).getSemanticsData();
    expect(row.hasAction(SemanticsAction.tap), isFalse);
    await back(tester);
    expect([for (final a in tester.takeAnnouncements()) a.message], ['You\'re back online']);
    expect(tester.getSemantics(find.text('Product 1')).getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeAnnouncements(), isEmpty);
    await close(tester);
    handle.dispose();
  });

  testWidgets('with less motion it fades where it stands', (tester) async {
    await open(tester, still: true);
    fails = const SocketException('Connection refused');
    await box.read(apiProvider).getJson('/till/products').then((_) {}, onError: (Object _) {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final early = tester.getRect(bar);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getRect(bar), early);
    await tester.tap(find.text('Product 1'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getRect(bar).center.dx, closeTo(early.center.dx, 0.01), reason: 'no shake');
    expect(find.text('Selling waits until you\'re back online'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await close(tester);
  });

  testWidgets('a customer display says it small, and nothing about selling, slow or back', (tester) async {
    await open(tester, mode: DeviceMode.display, page: const Scaffold(body: Text('Adverts')));
    box.read(connectionProvider.notifier).heard('/x', 200, const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 500));
    expect(bar, findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await down(tester);
    expect(find.text('Reconnecting…'), findsOneWidget);
    expect(find.textContaining('Selling'), findsNothing);
    expect(tester.getSize(bar).height, lessThan(48));
    await back(tester);
    expect(bar, findsNothing);
    await close(tester);
  });

  testWidgets('a kitchen says the board stays, and a card terminal that payments wait', (tester) async {
    await open(tester, mode: DeviceMode.kitchen, page: const Scaffold(body: Text('Board')));
    await down(tester);
    expect(find.text('The board stays as it is'), findsOneWidget);
    await close(tester);
    fails = null;
    await open(tester, mode: DeviceMode.terminal, page: const Scaffold(body: Text('Terminal')));
    await down(tester);
    expect(find.text('Card payments wait until it is back'), findsOneWidget);
    await close(tester);
  });

  testWidgets('on the PIN page it stands under the keys, which still sign a clerk on', (tester) async {
    for (final size in const [phone, Size(375, 667), Size(844, 390)]) {
      await open(tester, size: size, page: const LiteLockPage());
      box.read(tapProvider.notifier).lock();
      await tester.pump(const Duration(milliseconds: 300));
      await down(tester);
      final r = tester.getRect(bar);
      // On its side the pad scrolls; the last row is read at the end of it.
      if (size.height < 400) {
        await tester.drag(find.text('5'), const Offset(0, -300));
        await tester.pump(const Duration(milliseconds: 300));
      }
      for (final key in [find.text('8'), find.text('0'), find.byIcon(Icons.backspace_outlined)]) {
        expect(tester.getRect(key).overlaps(r), isFalse, reason: '$key at $size: ${tester.getRect(key)}, the bar $r');
      }
      await back(tester);
      await close(tester);
    }
  });

  testWidgets('a screen with nothing to show waits, asks by itself, and has the bar to itself', (tester) async {
    var asked = 0;
    await open(tester, mode: DeviceMode.kitchen, page: Scaffold(body: ConnectionWait(words: 'Orders appear here when it is back.', again: () => asked++)));
    await down(tester);
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.byType(ButtonStyleButton), findsNothing);
    expect(bar, findsNothing, reason: 'the page says it already');
    await tester.pump(const Duration(seconds: 5));
    expect(asked, greaterThan(0));
    final before = asked;
    await back(tester);
    expect(asked, greaterThan(before));
    await close(tester);
  });

  for (final (name, size) in const [('phone', phone), ('iPad', ipad), ('phone on its side', Size(844, 390)), ('small phone', Size(320, 568))]) {
    for (final (words, scale, lang) in const [('normal text', 1.0, 'en'), ('large text', 2.0, 'en'), ('large Welsh text', 2.0, 'cy')]) {
      testWidgets('it fits: $name, $words', (tester) async {
        await open(tester, size: size, text: scale, page: const Scaffold(body: SizedBox.expand()));
        if (lang == 'cy') {
          await tester.runAsync(Lang.load);
          await Lang.setMine('cy');
        }
        void fits() {
          final r = tester.getRect(bar);
          expect(r.left, greaterThanOrEqualTo(16));
          expect(r.right, lessThanOrEqualTo(size.width - 16));
          expect(r.top, greaterThan(0));
          expect(r.width, lessThanOrEqualTo(420));
          expect(r.center.dx, closeTo(size.width / 2, 1));
        }

        box.read(connectionProvider.notifier).heard('/x', 200, const Duration(seconds: 6));
        await tester.pump(const Duration(milliseconds: 600));
        fits();
        await tester.pump(const Duration(seconds: 4));
        await down(tester);
        await tester.pump(const Duration(milliseconds: 300));
        fits();
        await tester.tapAt(size.center(Offset.zero));
        await tester.pump(const Duration(milliseconds: 600));
        fits();
        await down(tester, const SocketException("Failed host lookup: 'x'"));
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 300));
        fits();
        await back(tester);
        fits();
        await tester.pump(const Duration(seconds: 3));
        await close(tester);
      });
    }
  }
}
