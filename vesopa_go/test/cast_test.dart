// Google Cast (owner, 2026-12-20): a TV from its Bonjour record, and the
// Cast v2 CastMessage that opens Vesopa's receiver, encoded and read back.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/play/cast.dart';

/// A pretend TV: it says what a real one says, and keeps what it was told.
class _Tv {
  _Tv(this.server, {this.oldApp = false, this.refuses = false, this.slow = false});
  final ServerSocket server;

  /// Vesopa Go on it is too old to be opened by casting; it opens nothing of
  /// ours; its screen listens a moment after it is open.
  final bool oldApp, refuses, slow;
  final told = <(String to, Map<String, dynamic> words)>[];
  bool listens = false;
  final early = <Map<String, dynamic>>[];

  static Future<_Tv> start({bool oldApp = false, bool refuses = false, bool slow = false}) async {
    final tv = _Tv(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), oldApp: oldApp, refuses: refuses, slow: slow);
    tv.server.listen(tv._hear);
    return tv;
  }

  void _hear(Socket s) {
    var bytes = <int>[];
    s.listen((d) {
      bytes.addAll(d);
      while (bytes.length >= 4) {
        final n = ByteData.sublistView(Uint8List.fromList(bytes.sublist(0, 4))).getUint32(0);
        if (bytes.length < 4 + n) break;
        final f = CastFrame.decode(Uint8List.fromList(bytes.sublist(4, 4 + n)))!;
        bytes = bytes.sublist(4 + n);
        final j = f.json!;
        told.add((f.destination, j));
        if (f.namespace == VesopaCast.namespace && !listens) early.add(j);
        if (j['type'] != 'LAUNCH') continue;
        final native = (j['supportedAppTypes'] as List).contains('ANDROID_TV');
        if (refuses || oldApp && native) {
          _say(s, {'type': 'LAUNCH_ERROR', 'reason': 'NOT_FOUND', 'requestId': j['requestId']});
          continue;
        }
        void status() => _say(s, {
              'type': 'RECEIVER_STATUS',
              'status': {
                'applications': [
                  {'appId': VesopaCast.appId, 'transportId': 'web-7', 'sessionId': 's', 'namespaces': [if (listens) {'name': VesopaCast.namespace}]},
                ],
              },
            });
        listens = !slow;
        status();
        if (slow) {
          Timer(const Duration(milliseconds: 400), () {
            listens = true;
            status();
          });
        }
      }
    }, onError: (_) {});
  }

  void _say(Socket s, Map<String, Object?> words) {
    final body = CastFrame(source: 'receiver-0', destination: '*', namespace: 'urn:x-cast:com.google.cast.receiver', payload: jsonEncode(words)).encode();
    s.add([...(ByteData(4)..setUint32(0, body.length)).buffer.asUint8List(), ...body]);
  }

  List<Object?> get launches => [for (final (_, w) in told) if (w['type'] == 'LAUNCH') (w['supportedAppTypes'] as List).join('+')];
  List<Map<String, dynamic>> get shown => [for (final (to, w) in told) if (to == 'web-7' && w['type'] == 'show') w];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sdk = MethodChannel('com.vesopa.go/castsdk');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const message = {'type': 'show', 'role': 'kitchen', 'token': 't', 'api': 'https://backoffice.vesopaepos.com'};
  const bar = CastTv(id: 'ab12', name: 'Bar TV', host: '192.168.1.40', port: 8009);

  Future<_Tv> tv({bool oldApp = false, bool refuses = false, bool slow = false}) async {
    final t = await _Tv.start(oldApp: oldApp, refuses: refuses, slow: slow);
    VesopaCast.debugConnect = (_) => Socket.connect(InternetAddress.loopbackIPv4, t.server.port);
    addTearDown(() async {
      VesopaCast.debugConnect = null;
      VesopaCast.debugOn(null, null);
      messenger.setMockMethodCallHandler(sdk, null);
      await t.server.close();
    });
    return t;
  }

  test('a TV is asked for the Vesopa Go app or the web page, and told the screen', () async {
    final t = await tv();
    await VesopaCast.show(bar, message);
    expect(t.launches, ['WEB+ANDROID_TV']);
    expect(t.shown.single, message);
    expect(VesopaCast.on, bar);
    expect(VesopaCast.role, 'kitchen');
  });

  test('a TV whose Vesopa Go is too old opens the web page instead', () async {
    final t = await tv(oldApp: true);
    await VesopaCast.show(bar, message);
    expect(t.launches, ['WEB+ANDROID_TV', 'WEB']);
    expect(t.shown.single, message);
  });

  test('a TV that opens neither says so once, as refused', () async {
    final t = await tv(refuses: true);
    await expectLater(VesopaCast.show(bar, message), throwsA(isA<CastFailure>().having((e) => e.refused, 'refused', isTrue)));
    expect(t.launches, ['WEB+ANDROID_TV', 'WEB']);
    expect(VesopaCast.phase.value, CastPhase.idle);
  });

  test('a screen still opening is not spoken to before it listens', () async {
    final t = await tv(slow: true);
    await VesopaCast.show(bar, message);
    expect(t.early, isEmpty);
    expect(t.shown.single, message);
  });

  test('Android: Google\'s framework is asked first, and Go speaks to the TV itself when that says no', () async {
    final t = await tv();
    final asked = <Map>[];
    messenger.setMockMethodCallHandler(sdk, (c) async {
      asked.add(c.arguments as Map);
      return true;
    });
    await VesopaCast.show(const CastTv(id: 'AB-12', name: 'Bar TV', host: '192.168.1.40', port: 8009), message);
    expect(asked.single, {'id': 'ab12', 'host': '192.168.1.40', 'port': 8009, 'message': jsonEncode(message)});
    expect(t.told, isEmpty, reason: 'opened once, not twice');
    messenger.setMockMethodCallHandler(sdk, (c) async => throw PlatformException(code: 'LATE'));
    await VesopaCast.show(bar, message);
    expect(t.shown.single, message);
  });

  test('Intent to Join: the TV Google opened is followed, under the name it was found by', () async {
    await tv();
    VesopaCast.listen();
    addTearDown(() => VesopaCast.tvs.value = const []);
    Future<void> say(String host) => messenger.handlePlatformMessage(sdk.name, const StandardMethodCodec().encodeMethodCall(MethodCall('joined', {'id': 'ab12', 'name': 'From Google', 'model': 'Google TV Streamer', 'host': host, 'port': 8009})), (_) {});
    VesopaCast.tvs.value = const [bar];
    await say('192.168.1.40');
    expect(VesopaCast.on!.name, 'Bar TV');
    expect(VesopaCast.tvs.value, hasLength(1));
    expect(VesopaCast.role, isNull, reason: 'which screen is on it is not known');
    VesopaCast.debugOn(null, null);
    VesopaCast.tvs.value = const [];
    await say('192.168.1.40');
    expect(VesopaCast.on!.name, 'From Google');
    expect(VesopaCast.tvs.value.single.port, 8009);
  });

  test('a TV from Bonjour: its own name, IPv4 first, its Cast id', () {
    final tv = VesopaCast.tvFrom('Google-TV-abc', {'fn': 'Bar TV', 'md': 'Chromecast with Google TV', 'id': 'abc123'}, ['fe80::1', '192.168.1.40'], 8009)!;
    expect(tv.name, 'Bar TV');
    expect(tv.host, '192.168.1.40');
    expect(tv.id, 'abc123');
    expect(tv.model, 'Chromecast with Google TV');
    expect(VesopaCast.tvFrom('x', const {}, const [], 8009), isNull);
    expect(VesopaCast.tvFrom('Lounge', const {}, ['10.0.0.9'], 8009)!.name, 'Lounge');
  });

  test('which TVs may have a Play Store', () {
    CastTv tv(String? model) => CastTv(id: 'x', name: 'x', host: 'h', port: 1, model: model);
    for (final m in ['Google TV Streamer', 'Chromecast', 'Chromecast HD', 'BRAVIA 4K VH2', null]) {
      expect(tv(m).takesApps, isTrue, reason: '$m');
    }
    for (final m in ['Google Nest Hub', 'Google Nest Hub Max', 'Google Home Hub', 'Nest Hub', 'Chromecast Ultra']) {
      expect(tv(m).takesApps, isFalse, reason: m);
    }
    expect(const CastTv(id: 'x', name: 'x', host: 'h', port: 1, video: false).takesApps, isFalse, reason: 'a speaker');
  });

  test('CastMessage: encoded as Cast v2 protobuf and read back', () {
    const f = CastFrame(source: 'sender-vesopa', destination: 'receiver-0', namespace: 'urn:x-cast:com.google.cast.receiver', payload: '{"type":"LAUNCH","appId":"A4D52737","requestId":1}');
    final bytes = f.encode();
    // protocol_version 0 first (field 1, varint), then source_id (field 2, length-delimited).
    expect(bytes.sublist(0, 3), [0x08, 0x00, 0x12]);
    final back = CastFrame.decode(bytes)!;
    expect(back.source, f.source);
    expect(back.destination, f.destination);
    expect(back.namespace, f.namespace);
    expect(back.json!['appId'], 'A4D52737');
    // A message the TV sends with a binary payload field (7) is still read.
    final withBinary = Uint8List.fromList([...bytes, 0x3A, 0x02, 0x01, 0x02]);
    expect(CastFrame.decode(withBinary)!.namespace, f.namespace);
    expect(CastFrame.decode(Uint8List.fromList([0x12, 0x40, 0x41])), isNull, reason: 'cut short');
  });
}
