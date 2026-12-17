// The Settings and Account pages on a small phone with large text, and on an
// ordinary phone: no overflow anywhere, and pictures to look at.
//
// Owner, 2026-12-17, from an iPhone app on an iPad (about 320 points wide,
// large text): "too much texts, broken words, layouts". Every row here is
// laid out at 320 x 690 with the text at 1.3 (the most the app allows,
// main.dart maxTextScale), at 320 x 690 with the phone asking for 2.0 (which
// the app holds to 1.3), and at 390 x 844 at 1.0.
//
// The pictures go to build/layout_check/. For the club's own look (its red,
// Montserrat), run with the venue build's defines:
//
//   flutter test test/layout_check_test.dart --dart-define=VENUE_SPLASH_BG=8F0000
//     --dart-define=VENUE_SPLASH_DEEP=3F0000 --dart-define=VENUE_SPLASH_GLOW=C41414
//     --dart-define=VENUE_FONT=VenueFont --dart-define=VENUE_NATIVE_AUTH=true
//     --dart-define=VENUE_NAME="Pontardawe RFC"

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_loyalty/data/brand.dart';
import 'package:vesopa_loyalty/data/membership.dart';
import 'package:vesopa_loyalty/data/session.dart';
import 'package:vesopa_loyalty/data/venue_style.dart';
import 'package:vesopa_loyalty/main.dart' show clampTextScale;
import 'package:vesopa_loyalty/ui/account_page.dart';
import 'package:vesopa_loyalty/ui/home.dart';
import 'package:vesopa_loyalty/ui/settings_page.dart';
import 'package:vesopa_loyalty/ui/widgets.dart';

const _slug = 'pontardawe-rfc';

final _brand = VenueStyle.apply(Brand.fromJson({
  'slug': _slug,
  'name': 'Pontardawe RFC',
  'venue': 'Pontardawe RFC',
  'welcome': 'Welcome to the club. Your card, points and news in one place.',
  'colours': {'primary': '#8F0000', 'accent': '#FFD700', 'background': '#FFFFFF', 'text': '#111111'},
  'links': {'website': 'https://pontardawerfc.com', 'phone': '01792 862 000', 'facebook': 'https://facebook.com/x'},
  'address': 'Ynysderw Road, Pontardawe, Swansea SA8 4EG',
  'hours': 'Mon to Fri 6pm to 11pm, Sat and Sun 12 till late',
}, (u) => u));

final _account = <String, dynamic>{
  'name': 'Alex',
  'email': 'alex.member@example.com',
  'phone': '+447700900123',
  'phone_verified': true,
  'can_edit': true,
  'has_password': true,
  'methods': ['password', 'passkey', 'code'],
  'vesopa_linked': true,
  'passkeys': [
    {
      'id': 1,
      'provider': 'iCloud Keychain',
      'device': 'iPad · iOS 17.7',
      'created_at': '2026-10-25T10:00:00Z',
      'last_used_at': '2026-10-25T10:00:00Z',
    },
  ],
  'devices': [
    {'id': 1, 'label': 'iPad · iOS 17.7', 'platform': 'ios', 'current': true, 'last_seen_at': '2026-12-17T10:00:00Z'},
    {'id': 2, 'label': 'Xiaomi M2003J15SC · Android 12', 'platform': 'android', 'last_seen_at': '2026-12-14T10:00:00Z'},
  ],
};

final _notMember = <String, dynamic>{'state': 'none', 'member_number': '00002', 'plans_for_sale': []};

final _member = <String, dynamic>{
  'state': 'active',
  'expiry': '2027-08-31',
  'days_left': 257,
  'member_number': '00002',
  'joined_on': '2025-09-01',
  'payer': true,
  'plan': {'name': 'Senior Playing Member', 'term_months': 12, 'description': 'Full club membership, bar discounts'},
  'history': [
    {'kind': 'join', 'at': '2025-09-01T10:00:00Z', 'expiry_after': '2026-08-31', 'amount_minor': 4500, 'via': 'online'},
    {'kind': 'renew', 'at': '2026-08-20T10:00:00Z', 'expiry_after': '2027-08-31', 'amount_minor': 4500},
  ],
  'plans_for_sale': [],
};

class _SignedIn extends SessionNotifier {
  @override
  Future<String?> build() async => 'token';
}

/// The fonts the app draws with, so the pictures show words, not boxes.
Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  final material = '$root/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    var any = false;
    for (final f in files) {
      final file = File(f);
      if (!file.existsSync()) continue;
      any = true;
      loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    if (any) await loader.load();
  }

  final roboto = ['regular', 'medium', 'bold', 'black', 'light'].map((w) => '$material/roboto-$w.ttf').toList();
  for (final family in ['Roboto', 'CupertinoSystemText', 'CupertinoSystemDisplay', '.SF UI Text', '.SF UI Display', '.SF Pro Text']) {
    await load(family, roboto);
  }
  await load('MaterialIcons', ['$material/materialicons-regular.otf']);
  final venue = Directory('../PontardaweRFC/overlay/assets/venue/fonts');
  await load('VenueFont', [
    if (venue.existsSync())
      for (final f in venue.listSync()) if (f.path.endsWith('.ttf')) f.path,
  ]);
}

final _shot = GlobalKey();

Widget _app(Widget page, {Map<String, dynamic>? membership, bool dark = false}) => ProviderScope(
  retry: (_, _) => null,
  overrides: [
    brandProvider.overrideWithValue(AsyncData(_brand)),
    sessionProvider.overrideWith(_SignedIn.new),
    accountProvider.overrideWithValue(AsyncData(_account)),
    meProvider.overrideWithValue(const AsyncData({'name': 'Alex'})),
    membershipProvider.overrideWithValue(AsyncData(membership ?? _notMember)),
    deletionProvider.overrideWithValue(const AsyncData(null)),
  ],
  child: RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: VenueStyle.enabled ? VenueStyle.forBrightness(_brand, Brightness.light).theme() : _brand.theme(),
      darkTheme: VenueStyle.enabled ? VenueStyle.forBrightness(_brand, Brightness.dark).theme() : null,
      themeMode: dark && VenueStyle.enabled ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => clampTextScale(child ?? const SizedBox.shrink()),
      home: page,
    ),
  ),
);

/// The account page as the app shows it: under the bar, on its tab.
class _AccountTab extends StatelessWidget {
  const _AccountTab();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      titleSpacing: 12,
      title: Row(
        children: [
          VenueLogo(brand: _brand, size: 34),
          const SizedBox(width: 10),
          const Expanded(child: VenueTitle(name: 'Pontardawe RFC')),
        ],
      ),
      actions: [
        IconButton(onPressed: () {}, icon: const Icon(Icons.notifications_none)),
        IconButton(onPressed: () {}, icon: const Icon(Icons.settings_outlined)),
        const SizedBox(width: 4),
      ],
    ),
    body: const SafeArea(child: AccountPage()),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _save(WidgetTester tester, String name) async {
  final boundary = _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final dir = Directory('build/layout_check')..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// Down the page a screen at a time, a picture of each, so every row is
/// built and laid out (an overflow fails the test on its own).
Future<void> _walk(WidgetTester tester, String name) async {
  await _settle(tester);
  final list = find.byType(Scrollable).first;
  for (var page = 1; page <= 8; page++) {
    await _save(tester, '${name}_$page');
    final position = tester.state<ScrollableState>(list).position;
    if (position.pixels >= position.maxScrollExtent - 1) break;
    position.jumpTo((position.pixels + position.viewportDimension * 0.85).clamp(0, position.maxScrollExtent));
    await _settle(tester);
  }
}

void main() {
  setUpAll(_loadFonts);

  const sizes = [
    (name: '320x690_1.3', size: Size(320, 690), scale: 1.3),
    (name: '320x690_2.0', size: Size(320, 690), scale: 2.0),
    (name: '390x844_1.0', size: Size(390, 844), scale: 1.0),
  ];

  for (final s in sizes) {
    group(s.name, () {
      setUp(() {
        SharedPreferences.setMockInitialValues({'loyalty_venue_slug': _slug, 'loyalty_token_$_slug': 'token'});
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      });
      tearDown(() => debugDefaultTargetPlatformOverride = null);

      Future<void> sized(WidgetTester tester) async {
        tester.view.physicalSize = s.size * 2;
        tester.view.devicePixelRatio = 2;
        tester.platformDispatcher.textScaleFactorTestValue = s.scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }

      testWidgets('Settings', (tester) async {
        await sized(tester);
        await tester.pumpWidget(_app(const SettingsPage()));
        await _walk(tester, 'settings_${s.name}');
        // Never more than the app allows, whatever the phone asks for.
        final scale = MediaQuery.textScalerOf(tester.element(find.text('Settings').first)).scale(10) / 10;
        expect(scale, lessThanOrEqualTo(1.3 + 1e-9));
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('Account', (tester) async {
        await sized(tester);
        await tester.pumpWidget(_app(const _AccountTab()));
        await _walk(tester, 'account_${s.name}');
        // The venue's name whole or shortened, never cut off with "…".
        expect(find.textContaining('…'), findsNothing);
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('Settings, dark', (tester) async {
        await sized(tester);
        await tester.pumpWidget(_app(const SettingsPage(), dark: true));
        await _walk(tester, 'settings_dark_${s.name}');
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('Account, a member', (tester) async {
        await sized(tester);
        await tester.pumpWidget(_app(const _AccountTab(), membership: _member));
        await _walk(tester, 'account_member_${s.name}');
        debugDefaultTargetPlatformOverride = null;
      });
    });
  }

  test('short dates', () {
    final now = DateTime(2026, 12, 17);
    expect(shortDate('2026-10-25T10:00:00Z', now: now), '25 Oct');
    expect(shortDate('2025-10-25', now: now), '25 Oct 2025');
    expect(shortDate(null, now: now), '');
  });

  test('the venue name gets shorter a word at a time', () {
    expect(VenueTitle.candidates('Pontardawe RFC'), ['Pontardawe RFC', 'Pontardawe']);
    expect(VenueTitle.candidates('The Crown'), ['The Crown']);
  });
}
