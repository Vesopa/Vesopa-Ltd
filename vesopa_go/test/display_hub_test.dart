// The link to this device's customer displays when the device leaves its venue
// while the link is still being made (2026-12-25): it must not come up as the
// old venue's.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/display/data/display_hub.dart';

void main() {
  test('left while the link was being made: it is dropped, and the next venue\'s is its own', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final asked = Completer<void>();
    final slow = Completer<void>();
    final hellos = <String>[];
    var first = true;
    server.listen((req) async {
      if (first) {
        first = false;
        asked.complete();
        await slow.future;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      ws.listen((m) => hellos.add('${(jsonDecode('$m') as Map)['token']}'), onError: (Object _) {});
    });
    final hub = GoDisplayHub.instance;
    addTearDown(hub.leaveVenue);
    final base = 'http://127.0.0.1:${server.port}';
    hub.configure(apiBase: base, token: 'the Arms', device: 'go-1', name: 'iPhone');
    await asked.future;
    hub.leaveVenue();
    hub.configure(apiBase: base, token: 'the Inn', device: 'go-1', name: 'iPhone');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    slow.complete();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(hellos, ['the Inn']);
    expect(hub.connected, isTrue);
  });
}
