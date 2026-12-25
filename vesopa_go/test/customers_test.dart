// Customers as drawn on 2026-12-24: the list and its filters, the person
// beside it on an iPad and on a page of their own on a phone, their visits
// where the back office can say, and Add to sale, on every size Go runs on.
//
// Also renders the pages to PNGs for a look (not goldens):
//   SHOTS=dir flutter test test/customers_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/lite_state.dart';
import 'package:vesopa_go/counter/ui/shell.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/customer.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/pages/customer_view.dart';
import 'package:vesopa_go/ui/pages/customers_page.dart';
import 'package:vesopa_go/ui/pages/member_sheet.dart';
import 'package:vesopa_go/ui/theme.dart';

const _clerk = Clerk(id: 1, name: 'Meirion', pin: '1234');
const _venue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);

String _id(int n) => '00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}';
String _day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// The back office's rows, as `/till/customers` answers them.
Map<String, Object?> _row(int n, String name, {String? number, String? phone, String? email, Object points = 0, String? expiry, Object? marketing = 0, int percent = 0}) => {
      'id': _id(n),
      'name': name,
      'phone': phone,
      'email': email,
      'card_number': number == null ? null : '9998$number',
      'member_number': number,
      'scheme_name': number == null ? null : 'Vesopa Kitchen Rewards',
      'points_balance': points,
      'membership_expiry': expiry,
      'discount_type': percent == 0 ? 'none' : 'percent',
      'discount_value': percent,
      'marketing_opt_in': ?marketing,
    };

final _people = [
  _row(1, 'Rhys Morgan', number: '01001', phone: '07700 900123', email: 'rhys@example.com', points: '1240.50000', expiry: '${DateTime.now().year + 1}-03-31', marketing: 1, percent: 10),
  _row(2, 'Sian Evans', number: '01014', phone: '07700 900456', points: '320.00000'),
  _row(3, 'Tomos Jones', number: '01022', email: 'tomos@example.com', points: 85),
  _row(4, 'Aisha Begum', number: '01031', phone: '07700 900789', points: 2010),
  _row(5, 'Gareth Price', number: '00988', phone: '07700 900321', expiry: _day(DateTime.now().subtract(const Duration(days: 40)))),
  _row(6, 'Nia Williams', phone: '07700 900654'),
];

class _FakeApi extends TapApi {
  final asked = <(String, String)>[];
  final looked = <String>[];
  final edits = <Object?>[];
  final visitsAsked = <String>[];
  final cardsSent = <String>[];
  TapApiError? cardFails;

  @override
  Future<void> sendCustomerCard(String id) async {
    if (cardFails != null) throw cardFails!;
    cardsSent.add(id);
  }

  List<Map<String, Object?>> people = _people;

  /// A back office from before the filter answers everybody.
  bool filters = true;
  bool down = false;

  /// null: a back office from before last visits.
  Map<String, dynamic>? visits = {
    'visits': [
      {'id': 'o3', 'closed_at': _at(0, 18, 21), 'table_number': 7, 'total_minor': 2460, 'items': [{'name': 'Flat white', 'quantity': 2}, {'name': 'Toastie', 'quantity': 1}, {'name': 'Welsh cakes', 'quantity': 1}], 'more_items': 0},
      {'id': 'o2', 'closed_at': _at(6, 12, 5), 'table_number': 7, 'total_minor': 2340, 'items': [{'name': 'Flat white', 'quantity': 2}, {'name': 'Toastie', 'quantity': 2}], 'more_items': 0},
      {'id': 'o1', 'closed_at': _at(14, 9, 30), 'table_number': null, 'total_minor': 1290, 'items': [{'name': 'Flat white', 'quantity': 1}, {'name': 'Welsh cakes', 'quantity': 1}], 'more_items': 3},
    ],
    'usual': 'Flat white',
  };
  bool visitsDown = false;

  static String _at(int daysAgo, int hour, int minute) {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day - daysAgo, hour, minute).toUtc().toIso8601String();
  }

  @override
  Future<List<dynamic>> customers(String q, {String show = ''}) async {
    asked.add((q, show));
    if (down) throw const TapApiError(0, 'Vesopa cannot be reached.');
    final want = CustomerShow.values.firstWhere((s) => s.wire == show);
    return [
      for (final p in people)
        if ('${p['name']}'.toLowerCase().contains(q.toLowerCase()) && (!filters || want.holds(GoCustomer.fromJson(p)))) p,
    ];
  }

  @override
  Future<Map<String, dynamic>?> customerVisits(String id) async {
    visitsAsked.add(id);
    if (visitsDown) throw const TapApiError(0, 'Vesopa cannot be reached.');
    return visits;
  }

  @override
  Future<Member> member(String number) async {
    looked.add(number);
    final p = people.where((p) => p['id'] == number || p['card_number'] == number).firstOrNull;
    if (p == null) throw const TapApiError(404, 'No member holds that card');
    return Member.fromJson(p);
  }

  @override
  Future<Map<String, dynamic>> createCustomer({required String name, String phone = '', String email = '', bool marketing = false}) async {
    edits.add((name, phone, email, marketing));
    people = [...people, _row(9, name, number: '01099', phone: phone)];
    return {'id': _id(9)};
  }

  bool refuseEdit = false;
  @override
  Future<void> updateCustomer(String id, {required String name, String phone = '', String email = ''}) async {
    if (refuseEdit) throw const TapApiError(0, 'Vesopa cannot be reached.');
    edits.add((id, name, phone, email));
    people = [for (final p in people) p['id'] == id ? {...p, 'name': name, 'phone': phone, 'email': email} : p];
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => throw const TapApiError(404, 'not faked');
}

Future<void> _fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File('$root/bin/cache/artifacts/material_fonts/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  // The Vesopa Kitchen's own lettering, a good deal wider than Roboto.
  final rubik = FontLoader('Rubik');
  for (final f in ['400', '700']) {
    rubik.addFont(Future.value(ByteData.view(File('../vesopa_server/public/assets/fonts/rubik/rubik-$f.ttf').readAsBytesSync().buffer)));
  }
  await rubik.load();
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
  setUpAll(_fonts); // real letters, so what fits here fits on a device
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  Future<(_FakeApi, ProviderContainer)> open(
    WidgetTester tester,
    Size size, {
    Brightness b = Brightness.light,
    GlobalKey? key,
    _FakeApi? fake,
    double text = 1,
    String font = 'Rubik',
    bool pushed = false,
    Widget? home,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final api = fake ?? _FakeApi();
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    box.read(tapProvider.notifier).debugLoad(const {'staff': [], 'products': [], 'config': {}}, venue: _venue, clerk: _clerk);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: box,
      child: RepaintBoundary(
        key: key ?? GlobalKey(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Tp.theme(b, font: font),
          initialRoute: pushed ? '/customers' : '/',
          routes: {
            '/': (_) => home ?? (pushed ? const Scaffold(body: Text('The sale')) : const Scaffold(body: CustomersPage())),
            '/customers': (_) => Scaffold(appBar: AppBar(), body: const CustomersPage()),
          },
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return (api, box);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  const phone = Size(393, 852);
  const ipad = Size(1180, 820);
  Finder rows() => find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key! as ValueKey).value}'.startsWith('customer-0000'));

  group('the list', () {
    testWidgets('everybody, with their number, points, and why somebody cannot go on a sale', (tester) async {
      await open(tester, phone);
      expect(rows(), findsNWidgets(6));
      for (final words in ['Rhys Morgan', '01001 · 07700 900123', '01022 · tomos@example.com', 'No card yet · 07700 900654', 'Scan their code']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      expect(find.textContaining('1,240', findRichText: true), findsOneWidget);
      // On Gareth and on the filter; on Nia and on the filter.
      expect(find.text('Ended'), findsNWidgets(2));
      expect(find.text('No card'), findsNWidgets(2));
    });

    for (final old in [false, true]) {
      testWidgets('the filters${old ? ', with a back office that does not know them' : ''}', (tester) async {
        final (api, _) = await open(tester, phone, fake: _FakeApi()..filters = !old);
        for (final (show, names) in [
          ('members', ['Rhys Morgan', 'Sian Evans', 'Tomos Jones', 'Aisha Begum']),
          ('noCard', ['Nia Williams']),
          ('ended', ['Gareth Price']),
          ('all', ['Rhys Morgan', 'Nia Williams', 'Gareth Price']),
        ]) {
          await tap(tester, 'customers-show-$show');
          expect(rows(), findsNWidgets(show == 'all' ? 6 : names.length), reason: show);
          for (final n in names) {
            expect(find.text(n), findsOneWidget, reason: '$show: $n');
          }
        }
        expect(api.asked.map((a) => a.$2), ['', 'members', 'no_card', 'ended', '']);
      });
    }

    testWidgets('a search, nobody found, and cleared again', (tester) async {
      final (api, _) = await open(tester, phone);
      await tester.enterText(find.byKey(const ValueKey('customers-search')), 'sian');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(rows(), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('customers-search')), 'zzz');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(find.text('Nobody matches'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      expect(rows(), findsNWidgets(6));
      expect(api.asked.map((a) => a.$1), ['', 'sian', 'zzz', '']);
    });

    testWidgets('a back office that cannot be reached says so, and can be asked again', (tester) async {
      final (api, _) = await open(tester, phone, fake: _FakeApi()..down = true);
      expect(find.text('Vesopa cannot be reached.'), findsOneWidget);
      expect(find.textContaining('No customers yet'), findsNothing);
      api.down = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(rows(), findsNWidgets(6));
    });

    testWidgets('fifty is all the back office answers, and the page says so', (tester) async {
      final (_, _) = await open(tester, phone, fake: _FakeApi()..people = [for (var i = 1; i <= 50; i++) _row(i, 'Person $i', number: '$i')]);
      await tester.scrollUntilVisible(find.textContaining('The first 50 by name'), 800, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('The first 50 by name'), findsOneWidget);
    });

    testWidgets('the keyboard up: the search keeps the focus and the scan key moves beside it', (tester) async {
      await open(tester, phone);
      final scan = find.byKey(const ValueKey('customers-scan'));
      expect(tester.getSize(scan).width, greaterThan(300));
      await tester.showKeyboard(find.byKey(const ValueKey('customers-search')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 500);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(scan, findsOneWidget);
      expect(tester.getSize(scan).width, 52);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Check a card says whose it is, with nobody put on a sale', (tester) async {
    final (_, box) = await open(tester, phone);
    await tester.tap(find.byKey(const ValueKey('customers-check')));
    // Not settled: the page keeps moving while it waits for a card.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(MemberSheet), findsOneWidget);
    expect(box.read(tapProvider).bills, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  group('one customer', () {
    testWidgets('beside the list on an iPad, the first chosen, then whoever is tapped', (tester) async {
      final (api, _) = await open(tester, ipad);
      for (final words in ['01001 · Vesopa Kitchen Rewards', 'rhys@example.com', 'Happy to hear about offers', '10% off', 'Their own discount', 'The Vesopa Kitchen', '1,240']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      expect(find.text('01001 · to March ${DateTime.now().year + 1}'), findsOneWidget);
      await tap(tester, 'customer-${_id(2)}');
      expect(find.text('01014 · Vesopa Kitchen Rewards'), findsOneWidget);
      expect(find.text('Not signed up for offers'), findsNothing); // she gave no email
      expect(api.visitsAsked, [_id(1), _id(2)]);
      // No page was opened over the list.
      expect(rows(), findsNWidgets(6));
    });

    testWidgets('their QR is the one their Wallet card shows, not the short number', (tester) async {
      await open(tester, ipad);
      CustomerCard card() => tester.widget(find.byType(CustomerCard));
      expect(find.byType(QrImageView), findsOneWidget);
      expect(card().customer.code, '999801001');
      expect(const GoCustomer(id: 'the-id', name: 'x', memberNumber: '00041').code, 'the-id');
    });

    testWidgets('on a phone, a page of their own with Call and Email', (tester) async {
      await open(tester, phone);
      await tap(tester, 'customer-${_id(1)}');
      for (final words in ['Rhys Morgan', '10% off', 'Call', 'Email', 'Last visits', 'Add to sale', 'Edit']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      final opened = <String>[];
      final before = CustomerView.launch;
      addTearDown(() => CustomerView.launch = before);
      // A phone with a mail app, and an iPad that cannot make calls.
      CustomerView.launch = (uri) async {
        opened.add('$uri');
        return uri.scheme == 'mailto';
      };
      await tap(tester, 'customer-email');
      expect(find.byType(SnackBar), findsNothing);
      await tap(tester, 'customer-call');
      expect(opened, ['mailto:rhys@example.com', 'tel:07700900123']);
      expect(find.text('This device cannot make calls. Their number is 07700 900123.'), findsOneWidget);
    });

    for (final phone in [true, false]) {
      testWidgets('Send their card asks first, with the address, on ${phone ? 'a phone' : 'an iPad'}', (tester) async {
        final (api, box) = await open(tester, phone ? const Size(393, 852) : const Size(1180, 820));
        if (phone) {
          await tester.tap(find.text('Rhys Morgan').first);
          await tester.pumpAndSettle();
        }
        Future<void> send() async {
          await tester.ensureVisible(find.byKey(const ValueKey('customer-send')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('customer-send')));
          await tester.pumpAndSettle();
          expect(find.textContaining('rhys@example.com'), findsWidgets);
        }

        await send();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(api.cardsSent, isEmpty);
        await send();
        await tester.tap(find.byKey(const ValueKey('customer-send-yes')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(api.cardsSent, hasLength(1));
        expect(find.text('Their card is on its way to rhys@example.com'), findsOneWidget);
        // In, then its four seconds, then out.
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        api.cardFails = const TapApiError(404, 'Not found');
        await send();
        await tester.tap(find.byKey(const ValueKey('customer-send-yes')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('The back office cannot send cards yet.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
        box.dispose();
      });
    }

    testWidgets('nothing to call or write to: no key for it, and Edit is offered', (tester) async {
      await open(tester, ipad, fake: _FakeApi()..people = [_row(1, 'Madonna')]);
      expect(find.text('No mobile or email yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('customer-call')), findsNothing);
      expect(find.text('They need a loyalty card before they can go on a sale.'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('their last visits, and what they usually have', (tester) async {
      await open(tester, ipad);
      for (final words in ['Last visits', 'Usually has Flat white', '2 Flat white, Toastie, Welsh cakes', 'Today 18:21 · Table 7', '£24.60', 'Flat white, Welsh cakes and 3 more', '£12.90']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      // A sale with no table is the counter's: nothing says they took it away.
      expect(find.textContaining('· Counter'), findsOneWidget);
    });

    testWidgets('an older back office has no visits: nothing is said of them', (tester) async {
      final (api, _) = await open(tester, ipad, fake: _FakeApi()..visits = null);
      expect(api.visitsAsked, isNotEmpty);
      expect(find.text('Last visits'), findsNothing);
      expect(find.text('Rhys Morgan'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('no visits yet says so, and a lost connection can be asked again', (tester) async {
      final (api, _) = await open(tester, ipad, fake: _FakeApi()..visits = {'visits': const [], 'usual': null});
      expect(find.textContaining('None yet.'), findsOneWidget);
      api.visitsDown = true;
      await tap(tester, 'customer-${_id(2)}');
      expect(find.text('Their last visits could not be fetched.'), findsOneWidget);
      api.visitsDown = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('None yet.'), findsOneWidget);
    });

    testWidgets('five visits at first, then all of them', (tester) async {
      final many = {
        'visits': [for (var i = 0; i < 12; i++) {'id': 'v$i', 'closed_at': _FakeApi._at(i + 2, 12, 0), 'table_number': i, 'total_minor': 100 + i, 'items': const [], 'more_items': 0}],
        'usual': null,
      };
      await open(tester, ipad, fake: _FakeApi()..visits = many);
      expect(find.textContaining('· Table'), findsNWidgets(5));
      await tap(tester, 'customer-all-visits');
      expect(find.textContaining('· Table'), findsNWidgets(12));
      expect(find.textContaining('Usually has'), findsNothing);
    });
  });

  group('add to sale', () {
    testWidgets('a member goes on, found by their id, and both pages close', (tester) async {
      final (api, box) = await open(tester, phone, pushed: true);
      await tap(tester, 'customer-${_id(1)}');
      await tap(tester, 'customer-add');
      expect(api.looked, [_id(1)]);
      final sale = box.read(currentSaleProvider)!;
      expect(box.read(tapProvider).bills[sale]!.member!.name, 'Rhys Morgan');
      expect(find.text('Rhys Morgan is on the sale · 1240 points'), findsOneWidget);
      expect(find.text('The sale'), findsOneWidget);
      expect(find.byType(CustomersPage), findsNothing);
    });

    testWidgets('on an iPad too', (tester) async {
      final (_, box) = await open(tester, ipad, pushed: true);
      await tap(tester, 'customer-${_id(4)}');
      await tap(tester, 'customer-add');
      expect(box.read(tapProvider).bills[box.read(currentSaleProvider)!]!.member!.name, 'Aisha Begum');
      expect(find.text('The sale'), findsOneWidget);
    });

    testWidgets('an ended membership is refused, and so is somebody with no card', (tester) async {
      final (api, box) = await open(tester, phone, pushed: true);
      for (final (n, words) in [(5, "Gareth Price's membership has run out. Renew it before they use it."), (6, 'Nia Williams has no loyalty card yet.')]) {
        await tap(tester, 'customer-${_id(n)}');
        await tap(tester, 'customer-add');
        expect(find.text(words), findsOneWidget);
        expect(find.byKey(const ValueKey('customer-add')), findsOneWidget, reason: 'still on their page');
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(api.looked, isEmpty);
      expect(box.read(currentSaleProvider), isNull);
    });
  });

  group('new and edit', () {
    testWidgets('a new customer needs a name, and is then the one on show', (tester) async {
      final (api, _) = await open(tester, ipad);
      await tap(tester, 'customers-new');
      await tap(tester, 'customer-save');
      expect(find.text('Type their name first'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('customer-name')), 'Mair Lloyd');
      await tester.enterText(find.byKey(const ValueKey('customer-phone')), '07700 900999');
      await tester.tap(find.text('Happy to hear about offers').last);
      await tap(tester, 'customer-save');
      expect(api.edits, [('Mair Lloyd', '07700 900999', '', true)]);
      expect(find.byKey(const ValueKey('customer-save')), findsNothing);
      expect(find.text('01099 · Vesopa Kitchen Rewards'), findsOneWidget);
    });

    testWidgets('a change shows on their page, and a refused one keeps what was typed', (tester) async {
      final (api, _) = await open(tester, phone, fake: _FakeApi()..refuseEdit = true);
      await tap(tester, 'customer-${_id(1)}');
      await tap(tester, 'customer-edit');
      await tester.enterText(find.byKey(const ValueKey('customer-name')), 'Rhys Morgan-Davies');
      await tap(tester, 'customer-save');
      expect(find.text('Vesopa cannot be reached.'), findsOneWidget);
      expect(find.text('Rhys Morgan-Davies'), findsOneWidget);
      api.refuseEdit = false;
      await tap(tester, 'customer-save');
      expect(api.edits, [(_id(1), 'Rhys Morgan-Davies', '07700 900123', 'rhys@example.com')]);
      expect(find.byKey(const ValueKey('customer-save')), findsNothing);
      expect(find.text('Rhys Morgan-Davies'), findsOneWidget);
    });
  });

  group('it fits', () {
    const sizes = [Size(320, 568), Size(375, 667), phone, Size(568, 320), Size(852, 393), Size(768, 1024), Size(834, 1194), Size(1024, 768), ipad, Size(1366, 1024)];
    for (final text in [1.0, 1.3, 1.6]) {
      for (final font in ['Rubik', 'Roboto']) {
        testWidgets('every size, letters at $text in $font', (tester) async {
          for (final size in sizes) {
            for (final b in Brightness.values) {
              final where = '$size ${b.name} $text $font';
              final long = _row(7, 'Bartholomew Featherstonehaugh-Llewellyn', number: '01234', phone: '07700 900777', email: 'bartholomew.featherstonehaugh-llewellyn@example.com', points: 1234567, expiry: '2099-09-30', percent: 15);
              await open(tester, size, b: b, text: text, font: font, fake: _FakeApi()..people = [long, ..._people]);
              expect(tester.takeException(), isNull, reason: where);
              final wide = find.byType(CustomerView).evaluate().isNotEmpty;
              for (final n in [7, 5, 6]) {
                await tester.scrollUntilVisible(find.byKey(ValueKey('customer-${_id(n)}')), n == 7 ? -100 : 100, scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first);
                await tap(tester, 'customer-${_id(n)}');
                expect(tester.takeException(), isNull, reason: '$where, person $n');
                for (final e in find.bySubtype<ButtonStyleButton>().evaluate()) {
                  expect((e.renderObject! as RenderBox).size.height, greaterThanOrEqualTo(48), reason: '$where: ${e.widget}');
                }
                if (!wide) {
                  await tester.pageBack();
                  await tester.pumpAndSettle();
                }
              }
              await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
              await tester.pumpAndSettle();
              await tap(tester, 'customers-new');
              expect(tester.takeException(), isNull, reason: '$where, the form');
              await tester.pumpWidget(const SizedBox());
            }
          }
        });
      }
    }

    testWidgets('the four filters stay on one line beside somebody, and on a phone', (tester) async {
      for (final size in [const Size(834, 1194), const Size(768, 1024), phone, ipad]) {
        await open(tester, size);
        final tops = {for (final s in CustomerShow.values) tester.getTopLeft(find.byKey(ValueKey('customers-show-${s.name}'))).dy};
        expect(tops, hasLength(1), reason: '$size');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('and in Welsh', (tester) async {
      SharedPreferences.setMockInitialValues({'vesopa_lang': 'cy'});
      await tester.runAsync(Lang.load);
      addTearDown(() => Lang.setMine(null));
      for (final size in [const Size(320, 568), phone, const Size(768, 1024), ipad]) {
        await open(tester, size, text: 1.3);
        expect(find.text('Cwsmeriaid'), findsOneWidget);
        if (find.byType(CustomerView).evaluate().isEmpty) await tap(tester, 'customer-${_id(1)}');
        expect(find.text('Ymweliadau diwethaf'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$size');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  testWidgets('in Go itself: one heading, and the name bar without a second one', (tester) async {
    final key = GlobalKey();
    final (_, box) = await open(tester, phone, key: key, home: const Shell());
    // Sell, Tables, Bills, Customers.
    box.read(shellPageProvider.notifier).go(3);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(find.byType(CustomersPage), findsOneWidget);
    expect(find.text('Customers'), findsOneWidget);
    await _shot(tester, key, dir, 'customers-phone-in-go');
    await tester.pumpWidget(const SizedBox());
  });

  group('pictures', () {
    for (final b in Brightness.values) {
      testWidgets(b.name, (tester) async {
        final key = GlobalKey();
        await open(tester, ipad, b: b, key: key);
        await _shot(tester, key, dir, 'customers-ipad-${b.name}');
        await tap(tester, 'customers-new');
        await _shot(tester, key, dir, 'customers-ipad-new-${b.name}');
        await tester.pumpWidget(const SizedBox());

        await open(tester, phone, b: b, key: key);
        await _shot(tester, key, dir, 'customers-phone-${b.name}');
        await tap(tester, 'customer-${_id(1)}');
        await _shot(tester, key, dir, 'customer-phone-${b.name}');
        await tap(tester, 'customer-edit');
        await _shot(tester, key, dir, 'customer-phone-edit-${b.name}');
        await tester.pumpWidget(const SizedBox());

        await open(tester, const Size(834, 1194), b: b, key: key);
        await tap(tester, 'customer-${_id(6)}');
        await _shot(tester, key, dir, 'customers-ipad-upright-${b.name}');
        await tester.pumpWidget(const SizedBox());

        await open(tester, const Size(320, 568), b: b, key: key, text: 1.6);
        await tap(tester, 'customer-${_id(1)}');
        await _shot(tester, key, dir, 'customer-small-phone-large-letters-${b.name}');
        await tester.pumpWidget(const SizedBox());

        await open(tester, const Size(852, 393), b: b, key: key);
        await _shot(tester, key, dir, 'customers-phone-on-its-side-${b.name}');
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('the back office', () {
    TapApi api(FutureOr<http.Response> Function(http.Request) answer) => TapApi(base: 'https://office.test', client: MockClient((r) async => answer(r)))
      ..token = 't'
      ..office = 'venue@example.com';

    test('the paths, with the filter only when there is one', () async {
      final seen = <String>[];
      final a = api((r) {
        seen.add('${r.method} ${r.url.path}?${r.url.query}');
        return http.Response(r.url.path.endsWith('visits') ? '{"visits": [], "usual": null}' : '[]', 200);
      });
      await a.customers('');
      await a.customers('sian', show: 'ended');
      expect(await a.customerVisits('a b'), {'visits': const [], 'usual': null});
      expect(seen, [
        'GET /till/customers?office=venue%40example.com',
        'GET /till/customers?office=venue%40example.com&q=sian&show=ended',
        'GET /till/customers/a%20b/visits?office=venue%40example.com',
      ]);
    });

    test('404 is a back office without visits; anything else is a failure', () async {
      expect(await api((_) => http.Response('<h1>Not found</h1>', 404)).customerVisits('x'), isNull);
      await expectLater(api((_) => http.Response('{"error": "away"}', 500)).customerVisits('x'), throwsA(isA<TapApiError>()));
    });

    test('the days, as they are said', () {
      final now = DateTime(2026, 12, 24, 9);
      expect(visitDay(DateTime(2026, 12, 24, 18, 21), now: now), 'Today 18:21');
      expect(visitDay(DateTime(2026, 12, 23, 23, 59), now: now), 'Yesterday 23:59');
      expect(visitDay(DateTime(2026, 12, 9, 12), now: now), '9 December');
      expect(visitDay(DateTime(2025, 5, 9, 12), now: now), '9 May 2025');
      expect([grouped(85), grouped(1240), grouped(1234567)], ['85', '1,240', '1,234,567']);
    });
  });
}
