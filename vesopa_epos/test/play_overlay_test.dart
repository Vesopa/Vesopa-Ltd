// The till's small music player shows Spotify's covers as its design guidelines
// ask (owner, 2026-12-25): whole, 4 px corners, nothing on them, and Spotify's
// icon beside, 21 px or more with half its height clear.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_epos/ui/play_overlay.dart';

class _Now extends TillPlayNowNotifier {
  @override
  TillPlayNow build() => const TillPlayNow(
        connected: true,
        playing: true,
        item: {'id': 't1', 'name': 'Late Service', 'artists': ['The Night Kitchen'], 'image': 'https://i.scdn.co/image/1', 'duration_ms': 200000},
        device: {'name': 'Bar speaker'},
      );
}

void main() {
  for (final wide in [true, false]) {
    for (final look in Brightness.values) {
      testWidgets('the ${wide ? 'bar' : 'small box'} in ${look.name}: the cover whole, Spotify beside it', (t) async {
        SharedPreferences.setMockInitialValues({'play.bar.wide': wide});
        t.view.physicalSize = const Size(1280, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(ProviderScope(
          overrides: [tillPlayNowProvider.overrideWith(_Now.new)],
          child: MaterialApp(theme: ThemeData(brightness: look), home: Scaffold(body: TillPlayOverlay(navigator: GlobalKey(), child: const SizedBox.expand()))),
        ));
        await t.pumpAndSettle();
        final cover = find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage);
        final icon = find.byWidgetPredicate((w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName.contains('spotify-icon-${look == Brightness.dark ? 'white' : 'black'}'));
        expect(cover, findsOneWidget);
        expect(icon, findsOneWidget);
        expect(find.byType(ClipOval), findsNothing);
        expect(t.widget<Image>(cover).fit, BoxFit.contain);
        expect(t.widget<ClipRRect>(find.ancestor(of: cover, matching: find.byType(ClipRRect)).first).borderRadius, BorderRadius.circular(4));
        expect(t.getSize(icon).width, greaterThanOrEqualTo(21));
        expect(t.getRect(icon).left - t.getRect(cover).right, greaterThanOrEqualTo(t.getSize(icon).height / 2));
      });
    }
  }
}
