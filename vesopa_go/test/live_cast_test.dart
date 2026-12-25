// The live notification while a TV shows Vesopa (lib/data/live_cast.dart): the
// server's message read, the words in English and Welsh, a piece of the bar for
// each order, and what is drawn with Go open or closed; never on an iPhone.
import 'dart:convert';

import 'package:audio_service/audio_service.dart' show MediaAction;
import 'package:firebase_messaging/firebase_messaging.dart' show RemoteMessage;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_notice/go_notice.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/config/constants.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/go_notify.dart';
import 'package:vesopa_go/data/go_push.dart';
import 'package:vesopa_go/data/live_cast.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/play/cast.dart';
import 'package:vesopa_go/play/play_notice.dart';
import 'package:vesopa_go/play/play_state.dart';
import 'package:vesopa_go/ui/pages/play_screens.dart';

const _acts = {'kitchen': 'k.1', 'customer': 'c.1', 'nowplaying': 'n.1', 'stop': 's.1'};
final _sent = DateTime.fromMillisecondsSinceEpoch(1766600000000);

/// Exactly what vesopa_server/src/go_live.js sends: strings only.
Map<String, String> _message({String on = '1', String role = 'kitchen', String ready = '2', String making = '3'}) =>
    {'kind': 'live.cast', 'id': 'cast1', 'on': on, 'tv': 'Counter TV', 'role': role, 'since': '1766599000', 'ready': ready, 'making': making, 'act': on == '1' ? jsonEncode(_acts) : '{}'};

class _Api extends TapApi {
  _Api(this.answer);
  final Map<String, dynamic> answer;
  final posts = <(String, Map<String, Object?>)>[];
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    posts.add((path, body));
    return path.endsWith('/cast/token') ? answer : const {'ok': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final drawn = <(String, Object?)>[];
  String? shownRole;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    drawn.clear();
    shownRole = null;
    messenger.setMockMethodCallHandler(GoNoticeChannel.channel, (c) async {
      if (c.method == 'role') return shownRole;
      drawn.add((c.method, c.method == 'show' ? jsonDecode(c.arguments as String) : c.arguments));
      return c.method == 'show' ? true : null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(GoNoticeChannel.channel, null);
    VesopaCast.debugOn(null, null);
  });

  LiveCast cast(int ready, int making) => LiveCast.from(_message(ready: '$ready', making: '$making'), sent: _sent)!;

  test('the orders in words: none, one, all the same, and some of each', () async {
    await Lang.load();
    expect(cast(2, 3).title, 'Kitchen Display on Counter TV');
    expect([for (final (r, m) in [(0, 0), (1, 0), (0, 1), (3, 0), (0, 4), (2, 3)]) cast(r, m).orders],
        ['No orders waiting', '1 order, ready', '1 order, being made', '3 orders, all ready', '4 orders, all being made', '5 orders: 2 ready, 3 being made']);
    expect([cast(0, 0).chip, cast(0, 1).chip, cast(2, 1).chip], ['', '1 order', '3 orders']);
    await Lang.setMine('cy');
    expect(cast(2, 3).title, 'Sgrin y Gegin ar Counter TV');
    for (final (r, m) in [(0, 0), (1, 0), (0, 1), (3, 0), (0, 4), (2, 3)]) {
      expect(cast(r, m).orders, isNot(contains('order')), reason: '$r $m');
    }
    expect((cast(2, 3).notice['buttons'] as Map).values, ['Cegin', 'Cwsmer', 'Cerddoriaeth', 'Stopio']);
    await Lang.setMine(null);
  });

  test('a piece of the bar for each order, at most twelve, and neither kind lost', () {
    expect(LiveCast.pieces(0, 0), (0, 0));
    expect(LiveCast.pieces(2, 3), (2, 3));
    expect(LiveCast.pieces(5, 7), (5, 7));
    expect(LiveCast.pieces(10, 20), (4, 8));
    expect(LiveCast.pieces(1, 99), (1, 11));
    expect(LiveCast.pieces(99, 1), (11, 1));
    expect(LiveCast.pieces(40, 0), (12, 0));
    expect(LiveCast.pieces(0, 40), (0, 12));
  });

  test('the server\'s message is read; anything else is not one', () {
    final c = LiveCast.from(_message(), sent: _sent)!;
    expect([c.id, c.on, c.tv, c.role, c.since, c.ready, c.making, c.at], ['cast1', true, 'Counter TV', 'kitchen', 1766599000, 2, 3, 1766600000000]);
    expect(c.act, _acts);
    expect(LiveCast.from({'kind': 'sales', 'id': 'sale-1'}), isNull);
    expect(LiveCast.from(const {}), isNull);
    expect(LiveCast.from({'kind': 'live.cast'}), isNull);
    final odd = LiveCast.from({'kind': 'live.cast', 'id': 'x', 'on': '1', 'act': 'not json', 'ready': 'many'})!;
    expect([odd.act, odd.ready, odd.orders, odd.chip], [const <String, String>{}, null, '', '']);
    expect(odd.at, 1, reason: 'the server\'s, never mistaken for this phone\'s own');
  });

  test('Go closed: the message is drawn, in the venue\'s language, and taken away when the TV is off', () async {
    SharedPreferences.setMockInitialValues({'vesopa_venue_lang': 'cy'});
    await goBackgroundMessage(RemoteMessage(data: _message(), sentTime: _sent));
    final (method, notice) = drawn.single;
    expect(method, 'show');
    final n = notice! as Map;
    expect([n['id'], n['role'], n['since'], n['at'], n['api'], n['act']], ['cast1', 'kitchen', 1766599000, 1766600000000, apiBase, _acts]);
    expect([n['about'], n['text'], n['chip'], n['readyParts'], n['makingParts']], ['Ar y teledu', '5 archeb: 2 yn barod, 3 yn cael eu paratoi', '5 archeb', 2, 3]);
    expect((n['titles'] as Map).keys, ['kitchen', 'customer', 'nowplaying']);
    drawn.clear();
    await goBackgroundMessage(RemoteMessage(data: _message(on: '0'), sentTime: _sent));
    expect(drawn.single.$1, 'over');
    expect(drawn.single.$2, {'id': 'cast1', 'tv': null, 'at': 1766600000000});
    drawn.clear();
    await goBackgroundMessage(const RemoteMessage(data: {'kind': 'sales', 'id': 'sale-1'}));
    expect(drawn, isEmpty, reason: 'Android shows an ordinary one itself');
    SharedPreferences.setMockInitialValues({});
    await Lang.load();
  });

  test('its switch off: nothing is drawn, what is there goes, and it can come back', () async {
    addTearDown(() => GoNotify.set(GoNotify.tv, true));
    SharedPreferences.setMockInitialValues({'go_notify_tv': false});
    await goBackgroundMessage(RemoteMessage(data: _message(), sentTime: _sent));
    expect(drawn.single.$1, 'over');
    expect(drawn.single.$2, {'id': 'cast1', 'tv': null, 'at': 1766600000000});
    // This phone puts a screen on the TV meanwhile: the TV is on, and nothing is
    // drawn. 0 would close it for good, as if it was swiped away.
    drawn.clear();
    final begun = LiveCast.begun({'id': 'cast1', 'act': _acts}, tv: 'Counter TV', role: 'kitchen')!;
    await begun.tell();
    expect(drawn.single.$1, 'over');
    expect((drawn.single.$2! as Map)['at'], greaterThan(0));
    drawn.clear();
    await GoNotify.set(GoNotify.tv, true);
    await begun.tell();
    expect(drawn.single.$1, 'show');
  });

  test('an iPhone draws nothing here: the server has its Live Activity', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await cast(1, 1).tell();
    VesopaCast.begun(cast(1, 1));
    await GoNoticeChannel.over(tv: 'Counter TV');
    expect(await GoNoticeChannel.role('cast1'), isNull);
    GoPush.listenWhileClosed();
    expect(drawn, isEmpty);
  });

  test('shown the moment this phone casts; a server that knows nothing of it shows none', () async {
    const tv = CastTv(id: 'ab', name: 'Counter TV', host: '192.168.1.40', port: 8009);
    expect(LiveCast.begun(const {'token': 't', 'role': 'kitchen'}, tv: 'Counter TV', role: 'kitchen'), isNull);
    VesopaCast.debugOn(tv, 'kitchen');
    final now = DateTime.fromMillisecondsSinceEpoch(1766600005000);
    VesopaCast.begun(LiveCast.begun({'id': 'cast1', 'act': _acts}, tv: 'Counter TV', role: 'kitchen', now: now)!);
    final n = drawn.single.$2! as Map;
    expect([n['at'], n['since'], n['text'], n['readyParts']], [0, 1766600005, '', 0]);
    // A button of it, then the server's word for it, while Go is open.
    var told = 0;
    void hear() => told++;
    VesopaCast.phase.addListener(hear);
    addTearDown(() => VesopaCast.phase.removeListener(hear));
    VesopaCast.heard(LiveCast.from(_message(role: 'customer'), sent: _sent)!);
    expect([VesopaCast.role, told], ['customer', 1]);
    VesopaCast.heard(LiveCast.from({..._message(role: 'kitchen'), 'id': 'another'}, sent: _sent)!);
    expect(VesopaCast.role, 'customer', reason: 'another TV\'s');
    // The TV shows something else now: its notification goes.
    drawn.clear();
    VesopaCast.seen(false);
    expect(drawn.single.$2, {'id': null, 'tv': 'Counter TV', 'at': 0});
    expect(VesopaCast.live, isNull);
  });

  testWidgets('casting names the TV and this device, and keeps the cast\'s id', (tester) async {
    const tv = CastTv(id: 'ab', name: 'Counter TV', host: '192.168.1.40', port: 8009);
    messenger.setMockMethodCallHandler(const MethodChannel('com.vesopa.go/castsdk'), (c) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('com.vesopa.go/castsdk'), null));
    for (final (answer, shows) in [(<String, dynamic>{'token': 'T', 'role': 'kitchen', 'id': 'cast1', 'act': _acts}, true), (<String, dynamic>{'token': 'T', 'role': 'kitchen'}, false)]) {
      final api = _Api(answer);
      late WidgetRef ref;
      late BuildContext context;
      await tester.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [apiProvider.overrideWithValue(api)], child: MaterialApp(home: Consumer(builder: (c, r, _) {
        (context, ref) = (c, r);
        return const Scaffold();
      }))));
      drawn.clear();
      expect(await castTo(context, ref, tv, 'kitchen', say: (_) {}), isTrue);
      expect(api.posts.single.$1, '/till/play/cast/token');
      expect(api.posts.single.$2, {'role': 'kitchen', 'tv': 'Counter TV', 'platform': 'android'});
      expect(VesopaCast.live?.id, shows ? 'cast1' : null);
      expect(drawn.map((d) => d.$1), shows ? ['show'] : isEmpty, reason: 'an older server: cast as before, and no notification');
      VesopaCast.seen(false); // the TV shows something else: nothing follows it any more
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('the music\'s own notification names the TV and can stop it, after back, play and next', () {
    const tv = CastTv(id: 'ab', name: 'Counter TV', host: 'h', port: 1);
    const song = PlayNow(connected: true, playing: true, item: {'uri': 'u', 'name': 'Late Service', 'artists': ['The Night Kitchen']});
    VesopaCast.debugOn(tv, 'kitchen');
    expect(musicOnTv(), isNull, reason: 'the TV shows the orders, not the music');
    VesopaCast.debugOn(tv, 'nowplaying');
    expect(musicOnTv(), tv);
    final (words, controls) = playNotice(song, tv: tv);
    expect(words.artist, 'The Night Kitchen · Counter TV');
    expect([for (final c in controls) c.action], [MediaAction.skipToPrevious, MediaAction.pause, MediaAction.skipToNext, MediaAction.custom]);
    expect([controls.last.label, controls.last.customAction!.name], ['Stop showing', 'stop_showing']);
    final (plain, usual) = playNotice(song);
    expect([plain.artist, usual.length], ['The Night Kitchen', 3], reason: 'as it always was');
  });
}
