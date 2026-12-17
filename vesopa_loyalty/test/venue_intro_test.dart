import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_loyalty/ui/venue_intro.dart';

Widget _app(bool ready) => VenueIntro(
  ready: ready,
  child: const MaterialApp(home: Scaffold(body: Text('the app'))),
);

/// Time passing frame by frame, as it does on a phone.
Future<void> _wait(WidgetTester tester, Duration d) async {
  for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 50)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the crest waits for the branding, then lifts away', (tester) async {
    await tester.pumpWidget(_app(false));
    await _wait(tester, const Duration(seconds: 3));
    // Played through, but the app has nothing to show yet: still the crest.
    expect(find.byType(Image), findsOneWidget);

    await tester.pumpWidget(_app(true));
    await _wait(tester, const Duration(milliseconds: 400));
    expect(find.byType(Image), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('ready from the start: the opening is over in well under a second', (tester) async {
    await tester.pumpWidget(_app(true));
    await _wait(tester, const Duration(milliseconds: 300));
    expect(find.byType(Image), findsOneWidget);
    // Hold for the crest (at most 250 ms), play 650 ms, lift 220 ms.
    await _wait(tester, const Duration(milliseconds: 900));
    expect(find.byType(Image), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('a tap skips the rest of the opening', (tester) async {
    await tester.pumpWidget(_app(true));
    await _wait(tester, const Duration(milliseconds: 300));
    expect(find.byType(Image), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await _wait(tester, const Duration(milliseconds: 300));
    expect(find.byType(Image), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('opened again a moment later: no opening, the crest just lifts away', (tester) async {
    SharedPreferences.setMockInitialValues({
      'venue_intro_played_at': DateTime.now().subtract(const Duration(minutes: 2)).millisecondsSinceEpoch,
    });
    await tester.pumpWidget(_app(true));
    await _wait(tester, const Duration(milliseconds: 600));
    expect(find.byType(Image), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });
}
