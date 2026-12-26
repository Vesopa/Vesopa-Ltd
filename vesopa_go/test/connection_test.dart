// The connection (lib/data/connection.dart): what is said, when, and that a
// lost request or a phone waking up says nothing (owner, 2026-12-24: "every
// time I come back there's showing WiFi connection button").
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/connection.dart';
import 'package:vesopa_go/data/session.dart';

/// A back office that answers, or fails as [fails] says.
class Office {
  Object? fails;
  int status = 200;

  /// The next requests that get no answer, whatever [fails] says.
  int lose = 0;
  Duration takes = Duration.zero;
  final asked = <String>[];

  late final api = TapApi(
    base: 'https://x',
    client: MockClient((req) async {
      asked.add(req.url.path);
      if (takes > Duration.zero) await Future<void>.delayed(takes);
      if (lose > 0) {
        lose--;
        throw const SocketException('Connection reset');
      }
      if (fails != null) throw fails!;
      return http.Response(jsonEncode({'ok': true}), status);
    }),
  )..token = 't';
}

const noName = SocketException("Failed host lookup: 'back office'");

void main() {
  late Office office;
  late ProviderContainer box;
  late List<Line> said;

  GoConnection it() => box.read(connectionProvider.notifier);
  Connection now() => box.read(connectionProvider);
  Future<void> ask([String path = '/till/products']) => office.api.getJson(path).then((_) {}, onError: (Object _) {});

  Future<void> open(WidgetTester tester) async {
    office = Office();
    said = [];
    // In a scope of the test's own tree, so its timers go with it.
    await tester.pumpWidget(ProviderScope(
      overrides: [apiProvider.overrideWithValue(office.api)],
      child: Consumer(builder: (context, ref, _) {
        ref.watch(connectionProvider);
        box = ProviderScope.containerOf(context, listen: false);
        return const SizedBox();
      }),
    ));
    box.listen(connectionProvider, (was, now) {
      if (was?.line != now.line) said.add(now.line);
    });
  }

  /// Opened and answered once: normal use.
  Future<void> running(WidgetTester tester) async {
    await open(tester);
    await ask();
    office.asked.clear();
  }

  testWidgets('one lost request says nothing: /health is asked at once, and answers', (tester) async {
    await running(tester);
    office.lose = 1;
    await ask();
    await tester.pump();
    expect(office.asked, ['/till/products', '/health']);
    await tester.pump(const Duration(seconds: 30));
    expect(said, isEmpty);
    expect(now().backs, 0, reason: 'the menu and the bills are not read again for one lost request');
  });

  testWidgets('a page whose one request was lost asks again by itself, but not over and over', (tester) async {
    await running(tester);
    var reads = 0;
    box.listen(connectionProvider.select((c) => c.reads), (_, _) => reads++);
    office.lose = 1;
    await ask();
    await tester.pump();
    expect((reads, now().backs), (1, 0));
    // One that is never answered, though the back office is there.
    for (var s = 0; s < 60; s++) {
      it().heard('/api/till/stripe/readers', 503, Duration.zero);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(said, isEmpty);
    expect(reads, inInclusiveRange(2, 4));
    // The bar does not count it twice when the line really goes and comes.
    reads = 0;
    office.fails = noName;
    await ask();
    await tester.pump();
    office.fails = null;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(minutes: 2));
    expect((reads, now().backs), (1, 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('what was being read as the phone was put away is read again in front', (tester) async {
    await running(tester);
    it().away();
    office.lose = 1;
    await ask(); // the phone went to sleep on it
    await tester.pump(const Duration(minutes: 5));
    expect(now().reads, 0, reason: 'nothing is read out of sight');
    it().front();
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(said, isEmpty);
    expect(now().reads, 1);
    // And one that only gives up once the first has been answered.
    it().away();
    it().front();
    await tester.pump(const Duration(seconds: 1));
    office.lose = 1;
    await ask();
    await tester.pump();
    expect(now().reads, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('not when the back office itself says no', (tester) async {
    await running(tester);
    for (final s in [400, 403, 404, 500]) {
      office.status = s;
      await ask();
    }
    await tester.pump(const Duration(seconds: 5));
    expect(said, isEmpty);
    expect(office.asked.where((p) => p == '/health'), isEmpty);
  });

  testWidgets('502, 503 and 504 are the back office restarting: reconnecting, asked every 3 seconds, then back', (tester) async {
    for (final s in [502, 503, 504]) {
      await running(tester);
      office.status = s;
      await ask();
      await tester.pump();
      expect(said, [Line.reconnecting], reason: '$s');
      office.asked.clear();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      expect(office.asked, ['/health', '/health']);
      office.status = 200;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(now().line, Line.back);
      expect(now().backs, 1);
      await tester.pump(const Duration(milliseconds: 1900));
      expect(now().line, Line.back);
      await tester.pump(const Duration(milliseconds: 200));
      expect(said, [Line.reconnecting, Line.back, Line.ok]);
      office.asked.clear();
      await tester.pump(const Duration(seconds: 30));
      expect(office.asked, isEmpty, reason: 'nothing is asked while all is well');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no network on the device is offline, and changes as the network does', (tester) async {
    await running(tester);
    office.fails = noName;
    await ask();
    await tester.pump();
    expect(now().line, Line.offline);
    office.fails = const SocketException('Connection refused', osError: OSError('Connection refused', 111));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(now().line, Line.reconnecting);
    office.fails = const SocketException('', osError: OSError('Network is unreachable', 101));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(now().line, Line.offline);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('coming to the front with the first three requests failing says nothing, and reads again', (tester) async {
    await running(tester);
    it().away();
    office.fails = noName;
    await tester.pump(const Duration(minutes: 5));
    it().front();
    await tester.pump(); // the first
    await tester.pump(const Duration(milliseconds: 500)); // the second
    await tester.pump(const Duration(seconds: 1)); // the third
    office.fails = null;
    expect(office.asked, ['/health', '/health', '/health']);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 10));
    expect(said, isEmpty);
    expect(now().backs, 1, reason: 'what failed while it woke up is read again');
  });

  testWidgets('still nothing after about six seconds: reconnecting', (tester) async {
    await running(tester);
    it().away();
    office.fails = const SocketException('Connection refused');
    it().front();
    for (var ms = 0; ms < 6000; ms += 100) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(said, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(said, [Line.reconnecting]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a network that never answers is said after seven', (tester) async {
    await running(tester);
    it().away();
    office.takes = const Duration(minutes: 1);
    it().front();
    for (var s = 0; s < 6; s++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(said, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(said, [Line.reconnecting]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('left while it was down: back in front it says nothing, and all is read again', (tester) async {
    await running(tester);
    office.fails = noName;
    await ask();
    await tester.pump();
    expect(now().line, Line.offline);
    it().away();
    office.asked.clear();
    await tester.pump(const Duration(minutes: 1));
    expect(office.asked, isEmpty, reason: 'nothing is asked out of sight');
    office.fails = null;
    said.clear();
    it().front();
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(said, [Line.ok]);
    expect(now().backs, 1);
  });

  testWidgets('down, the front asks at once', (tester) async {
    await running(tester);
    it().away();
    office.asked.clear();
    it().front();
    await tester.pump();
    expect(office.asked, ['/health']);
  });

  testWidgets('a slow answer is said for 3.5 seconds, once a minute at most', (tester) async {
    await running(tester);
    void slow() => it().heard('/till/products', 200, const Duration(milliseconds: 4100));
    slow();
    expect(now().line, Line.slow);
    expect(now().down, isFalse, reason: 'selling goes on');
    await tester.pump(const Duration(milliseconds: 3400));
    expect(now().line, Line.slow);
    await tester.pump(const Duration(milliseconds: 200));
    expect(now().line, Line.ok);
    slow();
    expect(now().line, Line.ok);
    await tester.pump(const Duration(minutes: 1));
    slow();
    expect(now().line, Line.slow);
    await tester.pump(const Duration(seconds: 4));
    it().heard('/till/products', 200, const Duration(milliseconds: 3900));
    expect(said, [Line.slow, Line.ok, Line.slow, Line.ok]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a card machine being waited for is not a slow connection', (tester) async {
    await running(tester);
    final took = <String, Duration>{};
    office.api.onEnd = (path, status, d, [why]) => took[path] = d;
    await office.api.teyaStatus('pay1');
    await ask();
    expect(took['/api/till/teya/payments/pay1?wait=15'], Duration.zero);
    expect(took['/till/products'], greaterThan(Duration.zero));
  });

  testWidgets('the sales that waited are counted as they go', (tester) async {
    await running(tester);
    office.fails = noName;
    await ask();
    await tester.pump();
    office.fails = null;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect((now().line, now().sent), (Line.back, 0));
    await office.api.post('/till/orders', {'id': 'a'});
    await office.api.post('/till/kitchen/tickets', {'id': 'k'});
    await office.api.post('/till/orders', {'id': 'b'});
    expect((now().line, now().sent), (Line.back, 2));
    office.status = 500;
    await office.api.post('/till/orders', {'id': 'd'}).then((_) {}, onError: (Object _) {});
    expect(now().sent, 2, reason: 'one the back office could not store still waits');
    office.status = 409;
    await office.api.post('/till/orders', {'id': 'a'}).then((_) {}, onError: (Object _) {});
    expect(now().sent, 3, reason: 'it already had this one');
    office.status = 200;
    await tester.pump(const Duration(seconds: 3));
    await office.api.post('/till/orders', {'id': 'c'});
    expect((now().line, now().sent), (Line.ok, 0));
  });

  testWidgets('before signing in, and once signed out, nothing is asked or said', (tester) async {
    await running(tester);
    office.api.token = null;
    office.fails = noName;
    await ask();
    await tester.pump(const Duration(seconds: 10));
    expect(said, isEmpty);
    expect(office.asked, ['/till/products']);

    office.api.token = 't';
    await ask();
    await tester.pump();
    expect(now().line, Line.offline);
    office.api.token = null;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(now().line, Line.ok);
    office.asked.clear();
    await tester.pump(const Duration(seconds: 30));
    expect(office.asked, isEmpty);
  });
}
