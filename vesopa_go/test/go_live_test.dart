// The live boxes' tokens (lib/data/go_live.dart): to the server once, again
// when iOS changes them, with what stands on the Lock Screen each time Go is
// opened, nothing on Android, quiet with an older server, and everything gone at
// sign-out.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/go_live.dart';

const _channel = MethodChannel('com.vesopa.go/live');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What the server was sent, as "path body".
  late List<(String, Map<String, Object?>)> sent;

  /// What the phone was asked.
  late List<MethodCall> asked;

  /// The server's answers, the last one for good.
  late List<int> answers;
  late Object? listened;

  TapApi server() => TapApi(
        base: 'https://office.test',
        client: MockClient((req) async {
          expect(req.headers['Authorization'], 'Bearer venue-token');
          sent.add((req.url.path, jsonDecode(req.body) as Map<String, Object?>));
          final status = answers.length > 1 ? answers.removeAt(0) : answers.first;
          if (status == 0) throw Exception('no connection');
          return http.Response(status < 300 ? '{"ok":true}' : '{"error":"no"}', status);
        }),
      )..token = 'venue-token';

  /// iOS says something (LiveBridge.swift tell).
  Future<void> phone(String method, Object? args) => messenger.handlePlatformMessage(
      _channel.name, _channel.codec.encodeMethodCall(MethodCall(method, args)), (_) {});

  GoLive live({bool ios = true}) => GoLive(channel: _channel, ios: ios, waits: const [Duration.zero, Duration.zero]);

  setUp(() {
    sent = [];
    asked = [];
    answers = [201];
    listened = {
      'start': {'orders': 'aa01', 'cast': 'bb01'},
    };
    messenger.setMockMethodCallHandler(_channel, (call) async {
      asked.add(call);
      return call.method == 'listen' ? listened : null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  test('the tokens go once, as agreed, and the bridge gets what it needs to send by itself', () async {
    final go = live();
    final api = server();
    await go.signedIn(api, 'fcm-1');
    await go.signedIn(api, 'fcm-1'); // a clerk signing on again
    expect(asked.first.method, 'listen');
    expect(asked.first.arguments, {'api': 'https://office.test', 'venue': 'venue-token', 'fcm': 'fcm-1'});
    expect(sent, hasLength(1));
    expect(sent.single.$1, '/api/push/live');
    expect(sent.single.$2, {
      'token': 'fcm-1',
      'platform': 'ios',
      'start': {'orders': 'aa01', 'cast': 'bb01'},
    });
  });

  test('again when iOS changes them, or the phone gets a new FCM token', () async {
    final go = live();
    final api = server();
    await go.signedIn(api, 'fcm-1');
    await phone('start', {'orders': 'aa01', 'cast': 'bb01'});
    expect(sent, hasLength(1));
    await phone('start', {'orders': 'aa02', 'cast': 'bb01'});
    expect(sent, hasLength(2));
    expect(sent.last.$2['start'], {'orders': 'aa02', 'cast': 'bb01'});
    listened = {
      'start': {'orders': 'aa02', 'cast': 'bb01'},
    };
    await go.signedIn(api, 'fcm-2');
    expect(sent, hasLength(3));
    expect(sent.last.$2['token'], 'fcm-2');
  });

  test("a box's own token, a box that already ran, and one swiped away", () async {
    listened = {
      'start': {'orders': 'aa01'},
      'boxes': {'cast': 'cc01'},
    };
    final go = live();
    await go.signedIn(server(), 'fcm-1');
    expect(sent.first.$2['boxes'], {'cast': 'cc01'}, reason: 'a box whose token has not come yet is left out');
    expect(sent.last.$1, '/api/push/live/activity');
    expect(sent.last.$2, {'token': 'fcm-1', 'kind': 'cast', 'update': 'cc01'});
    await phone('activity', {'kind': 'orders', 'update': 'dd01'});
    await phone('activity', {'kind': 'orders', 'update': 'dd01'});
    expect(sent, hasLength(3));
    await phone('activity', {'kind': 'orders', 'update': null});
    expect(sent.last.$2, {'token': 'fcm-1', 'kind': 'orders', 'update': null});
    // The next box, and it is swiped away too.
    await phone('activity', {'kind': 'orders', 'update': 'dd02'});
    await phone('activity', {'kind': 'orders', 'update': null, 'was': 'dd02'});
    expect(sent.skip(4).map((e) => e.$2['update']), ['dd02', null]);
    expect(sent.last.$2, {'token': 'fcm-1', 'kind': 'orders', 'update': null, 'was': 'dd02'});
  });

  test('what stands on the Lock Screen goes with the start tokens, none included, each time Go is opened', () async {
    listened = {
      'start': {'orders': 'aa01', 'cast': 'bb01'},
      'boxes': {'orders': 'dd01', 'cast': null},
    };
    final go = live();
    final api = server();
    await go.signedIn(api, 'fcm-1');
    expect(sent.map((e) => e.$1), ['/api/push/live', '/api/push/live/activity']);
    expect(sent.first.$2, {
      'token': 'fcm-1',
      'platform': 'ios',
      'start': {'orders': 'aa01', 'cast': 'bb01'},
      'boxes': {'orders': 'dd01', 'cast': null},
    });
    expect(sent.last.$2, {'token': 'fcm-1', 'kind': 'orders', 'update': 'dd01'});
    // Opened again with the same box: said again, and its own token once.
    await phone('boxes', listened);
    expect(sent.skip(2).map((e) => e.$1), ['/api/push/live']);
    // The box is gone, and nothing was heard of it: the server must know.
    await phone('boxes', {
      'start': <String, String>{},
      'boxes': {'orders': null, 'cast': null},
    });
    expect(sent.last.$2, {'token': 'fcm-1', 'platform': 'ios', 'boxes': {'orders': null, 'cast': null}});
  });

  test('what stands goes again after no answer, and an older server stays quiet about it', () async {
    listened = {
      'start': {'orders': 'aa01'},
      'boxes': {'orders': null},
    };
    answers = [0];
    final go = live();
    final api = server();
    await go.signedIn(api, 'fcm-1');
    expect(sent, hasLength(3));
    answers = [201];
    await go.signedIn(api, 'fcm-1');
    expect(sent, hasLength(4));
    answers = [404];
    await go.signedIn(api, 'fcm-1');
    expect(sent, hasLength(5));
  });

  test('an older server (404) is asked once and not again', () async {
    answers = [404];
    final go = live();
    final api = server();
    await go.signedIn(api, 'fcm-1');
    await go.signedIn(api, 'fcm-1');
    expect(sent, hasLength(1));
  });

  test('no answer: tried again at once, and at the next sign-on if it still fails', () async {
    answers = [0, 503, 201];
    final go = live();
    final api = server();
    await go.signedIn(api, 'fcm-1');
    expect(sent, hasLength(3));
    await go.signedIn(api, 'fcm-1');
    expect(sent, hasLength(3), reason: 'the third try was taken');

    final other = live();
    answers = [0];
    await other.signedIn(api, 'fcm-1');
    expect(sent, hasLength(6));
    answers = [201];
    await other.signedIn(api, 'fcm-1');
    expect(sent, hasLength(7));
  });

  test('sign-out ends the boxes, and nothing is sent after it', () async {
    final go = live();
    final api = server();
    await go.signedIn(api, 'fcm-1');
    await go.signedOut();
    expect(asked.last.method, 'stop');
    await phone('start', {'orders': 'aa09'});
    await phone('activity', {'kind': 'orders', 'update': 'dd09'});
    expect(sent, hasLength(1));
    // Signed in again, perhaps to another venue: the tokens go again.
    await go.signedIn(api, 'fcm-1');
    expect(sent, hasLength(2));
  });

  test('nothing on Android, before iOS 17.2, or in a build without the bridge', () async {
    await live(ios: false).signedIn(server(), 'fcm-1');
    await live(ios: false).signedOut();
    expect(asked, isEmpty);
    listened = null;
    await live().signedIn(server(), 'fcm-1');
    messenger.setMockMethodCallHandler(_channel, null);
    await live().signedIn(server(), 'fcm-1');
    await live().signedOut();
    expect(sent, isEmpty);
  });

  test('not signed in to a venue: nothing', () async {
    await live().signedIn(server()..token = null, 'fcm-1');
    expect(asked, isEmpty);
    expect(sent, isEmpty);
  });
}
