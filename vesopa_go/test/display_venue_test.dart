// A customer display whose device goes to another venue (2026-12-25): the old
// venue's adverts, words, bill and till are gone from the screen at once, and
// its credential is never used at the new one.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/lan/lan_service.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/data/terminal_sync.dart';
import 'package:vesopa_go/display/ui/display_mode_page.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';

const _arms = 'arms@venue.test', _inn = 'inn@venue.test';

/// A credential as the back office signs one: the venue is in its middle.
String _credential(String office) => 'h.${base64Url.encode(utf8.encode(jsonEncode({'scope': 'display', 'office': office}))).replaceAll('=', '')}.s';

class _Api extends TapApi {
  int asked = 0;
  @override
  Future<Map<String, dynamic>> goModeToken(String mode, {String? deviceName}) async {
    asked++;
    return {'token': _credential(office!), 'office': office};
  }

  @override
  Future<void> releaseOwnSeat() async {}
}

void main() {
  late _Api api;
  late ProviderContainer box;
  late List<String> adverts; // whose were asked for
  Completer<void>? slow;

  http.Response venues(String office) => http.Response(
      jsonEncode({
        'adverts': [
          {'url': 'https://x/$office.png', 'kind': 'image', 'seconds': 10},
        ],
      }),
      200);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// The adverts on the screen.
  Set<String> showing(WidgetTester tester) => {
        for (final i in tester.widgetList<Image>(find.byType(Image)))
          if (i.image case final NetworkImage n) n.url,
      };

  Future<void> open(WidgetTester tester, Map<String, Object> kept, Future<void> Function() test) async {
    Journal.persist = false;
    VesopaReaders.debugReset();
    SharedPreferences.setMockInitialValues(kept);
    FlutterSecureStorage.setMockInitialValues({
      'vesopa_go_token': 'token $_arms',
      'vesopa_go_device': 'phone-1',
      'vesopa_go_venue': jsonEncode(const Venue(name: 'The Arms', office: _arms, mode: VenueMode.connected).toJson()),
    });
    adverts = [];
    slow = null;
    api = _Api();
    final client = MockClient((req) async {
      if (!req.url.path.endsWith('/api/display/adverts')) return http.Response('{}', 404);
      final office = (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(req.headers['Authorization']!.split('.')[1])))) as Map)['office'] as String;
      adverts.add(office);
      if (slow != null && office == _arms) await slow!.future;
      return venues(office);
    });
    await http.runWithClient(() async {
      box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
      box.read(tapProvider);
      await settle(tester);
      await tester.pumpWidget(UncontrolledProviderScope(container: box, child: const MaterialApp(home: DisplayModePage())));
      await settle(tester);
      await test();
      await tester.pumpWidget(const SizedBox());
      box.dispose();
      stopTerminalSettingsPush();
      await tester.runAsync(LanService.instance.leaveVenue);
      await tester.pump(const Duration(minutes: 11)); // the wait for the next look at the adverts
    }, () => client);
  }

  Future<void> move(WidgetTester tester, String office, String name) async {
    unawaited(box.read(tapProvider.notifier).moved({
      'terminalToken': 'token $office',
      'user': {'officeEmail': office, 'officeName': name},
    }));
    await settle(tester);
  }

  testWidgets('another venue: its own adverts and till, and the old venue\'s again on the way back', (tester) async {
    await open(tester, {
      'go_display_token': _credential(_arms),
      'display.remote_pairing': '{"terminal":"till-1","terminalName":"Bar till"}',
      'go_display_welcome_text': 'Welcome to The Arms',
      'go_display_idle_seconds': 1,
    }, () async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
      await settle(tester);
      expect(showing(tester), {'https://x/$_arms.png'});
      expect(api.asked, 0);

      await move(tester, _inn, 'The Inn');
      expect(adverts.last, _inn);
      expect(showing(tester), isNot(contains('https://x/$_arms.png')));
      expect(find.textContaining('The Arms'), findsNothing);
      expect(find.textContaining('Bar till'), findsNothing);
      expect(api.asked, 1, reason: 'a credential of its own');
      final p = await SharedPreferences.getInstance();
      expect(p.getString('go_display_token'), _credential(_inn));
      expect(p.getString('display.remote_pairing'), isNull);

      await move(tester, _arms, 'The Arms');
      expect(api.asked, 1, reason: 'The Arms\' was kept');
      expect(p.getString('display.remote_pairing'), contains('Bar till'));
      expect(showing(tester), {'https://x/$_arms.png'});
    });
  });

  testWidgets('adverts asked for before the move never reach the screen after it', (tester) async {
    await open(tester, {
      'go_display_token': _credential(_inn),
      for (final office in [_arms, _inn]) ...{
        'display.remote_pairing@$office': '{"terminal":"t","terminalName":"A till"}',
        'go_display_idle_seconds@$office': 1,
      },
    }, () async {
      // Kept by an older version from the venue before: not used, asked anew.
      expect(adverts, [_arms]);
      expect(api.asked, 1);

      final wait = slow = Completer<void>();
      await move(tester, _inn, 'The Inn');
      await move(tester, _arms, 'The Arms'); // asks, and waits
      await move(tester, _inn, 'The Inn');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
      wait.complete();
      await settle(tester);
      expect(adverts, [_arms, _inn, _arms, _inn]);
      expect(showing(tester), {'https://x/$_inn.png'});
    });
  });
}
