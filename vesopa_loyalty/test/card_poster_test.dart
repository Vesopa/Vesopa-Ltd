// The poster card (lib/ui/card_page.dart, lib/data/card_poster.dart): where
// the build carries the pictures the card is the poster, front and back,
// without overflowing on a small phone; where it does not, it is the card it
// always was.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_loyalty/data/brand.dart';
import 'package:vesopa_loyalty/data/card_poster.dart';
import 'package:vesopa_loyalty/data/session.dart';
import 'package:vesopa_loyalty/platform/nfc.dart';
import 'package:vesopa_loyalty/ui/card_page.dart';

const _brand = Brand(
  slug: 'pontardawe-rfc',
  name: 'Pontardawe RFC',
  venue: 'Pontardawe RFC',
  welcome: '',
  primary: Color(0xFF8F0000),
  accent: Color(0xFFC41414),
  background: Colors.white,
  text: Colors.black,
  minRedeem: 500,
);

final _me = <String, dynamic>{
  'name': 'Alex Example',
  'qr': '188100427316',
  'card_number': '188100427316',
  'member_number': '00042',
  'points': 1240,
  'points_value_minor': 1240,
  'tier': 'Full member',
  'member_since': '2019-08-01',
  'visits': 37,
  'scheme': {'name': 'Members', 'summary': 'A point for every pound spent at the bar and in the kitchen.'},
};

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      brandProvider.overrideWith((ref) async => _brand),
      meProvider.overrideWith((ref) async => _me),
    ],
    // As the app: the card page opens once the venue has loaded.
    child: MaterialApp(
      home: Scaffold(
        body: Consumer(builder: (context, ref, _) => ref.watch(brandProvider).hasValue ? const CardPage() : const SizedBox()),
      ),
    ),
  ));
  // The venue, then the member, then the cards' entrances.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  tearDown(CardPoster.reset);
  tearDown(() => DeviceTap.debugSet(null));

  for (final size in const [Size(320, 640), Size(390, 844), Size(800, 1100), Size(1300, 900)]) {
    testWidgets('with the pictures, the poster front and back at ${size.width.toInt()} wide', (tester) async {
      CardPoster.reset(known: true);
      await _pump(tester, size);
      expect(find.text('POINTS'), findsOneWidget);
      expect(find.text('1240'), findsWidgets);
      expect(find.text('Alex Example'), findsOneWidget);
      expect(find.text('SINCE'), findsOneWidget);
      expect(find.text('2019'), findsOneWidget);
      expect(find.text('Tap the card to turn it over'), findsNothing);
      // The back.
      await tester.tap(find.text('POINTS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Your card'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('without the pictures, the card it always was', (tester) async {
    CardPoster.reset(known: false);
    await _pump(tester, const Size(390, 844));
    expect(find.text('POINTS'), findsNothing);
    expect(find.text('Tap the card to turn it over'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Owner, 2026-12-18 (iPad): the line under the name was cut off, and the
  // contactless mark showed on an iPad, which has no NFC.
  for (final nfc in const [false, true]) {
    testWidgets('the columns under the name are whole, contactless mark ${nfc ? 'on an NFC phone' : 'hidden without NFC'}', (tester) async {
      CardPoster.reset(known: true);
      DeviceTap.debugSet(nfc);
      _me['tier'] = 'Vice President';
      addTearDown(() => _me['tier'] = 'Full member');
      await _pump(tester, const Size(1000, 750));
      expect(find.byIcon(Icons.contactless), nfc ? findsOneWidget : findsNothing);
      // Wallet-style columns under the name (owner picked B). The number and
      // the year are never shortened; the tier is the one that gives way, and
      // only in the test font, whose every letter is a full square.
      expect(find.text('Vice President'), findsOneWidget);
      for (final t in ['MEMBER', '00042', 'TIER', 'SINCE', '2019']) {
        final f = find.text(t);
        expect(f, findsOneWidget, reason: t);
        final paragraph = tester.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText)));
        expect(paragraph.didExceedMaxLines, isFalse, reason: t);
      }
      expect(tester.takeException(), isNull);
    });
  }
  // Owner, 2026-12-18: "Tap to open the NFC there". The icon has its own tap
  // (Wallet on an iPhone; here, Android's note), and the card does not flip.
  testWidgets('tapping the contactless mark says how to tap, card stays put', (tester) async {
    CardPoster.reset(known: true);
    DeviceTap.debugSet(true);
    await _pump(tester, const Size(390, 844));
    await tester.tap(find.byIcon(Icons.contactless));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Hold the back of your phone near the reader at the bar.'), findsOneWidget);
    expect(find.text('Your card'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
