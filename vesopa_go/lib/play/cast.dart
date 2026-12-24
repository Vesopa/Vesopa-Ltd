import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_notice/go_notice.dart';
import 'package:vesopa_go/data/live_cast.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Google TVs and Chromecasts on the venue's Wi-Fi, and Vesopa's screens on
/// them (owner, 2026-12-20: "Chromecast option, like it should find the TV
/// automatically").
///
/// Found by Bonjour (`_googlecast._tcp`: Android's NSD, Apple's Bonjour, the
/// same native finders as Vesopa's own TVs, GoNsd, on the channel
/// com.vesopa.go/castfind; no multicast entitlement needed on iPhone and
/// iPad, only Local Network), then spoken to in Google
/// Cast's own protocol (Cast v2: TLS to port 8009, length-prefixed protobuf
/// CastMessages): launch Vesopa's receiver (Cast app [appId],
/// go.vesopa.com/app/cast/google) and hand it the screen to show.
///
/// On Android, Google's own Cast framework is asked first (CastBridge.kt; owner,
/// 2026-12-24), and tells of a TV joined from outside Go (Intent to Join).
/// Either way, a TV with Vesopa Go from the Play Store opens the app itself
/// (Cast Connect, CastScreenActivity.kt), and any other the web page.
class CastTv {
  const CastTv({required this.id, required this.name, required this.host, required this.port, this.model, this.video = true, this.group = false});
  final String id;
  final String name;
  final String host;
  final int port;
  final String? model;

  /// It has a screen: a speaker (Nest Mini, Chromecast Audio) and a group of
  /// speakers are found the same way, and cannot be given one of ours.
  final bool video;

  /// Several speakers made into one in Google Home.
  final bool group;

  /// It may have a Play Store. A Nest Hub and a Chromecast Ultra have none; plain
  /// "Chromecast" is said by old ones and by some with Google TV alike.
  bool get takesApps => video && !RegExp(r'^(google )?(nest|home) hub|^chromecast ultra$', caseSensitive: false).hasMatch((model ?? '').trim());

  @override
  bool operator ==(Object other) => other is CastTv && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

/// Where casting to a TV has got to.
enum CastPhase { idle, connecting, connected, lost }

class VesopaCast {
  VesopaCast._();

  /// What the cast button shows (ui/pages/play_cast_button.dart). It moves while a TV is being
  /// found or opened, and while a connection is lost (owner, 2026-12-22).
  static final phase = _Phase();
  static CastTv? _on;

  /// The TV showing Vesopa now, and which of its screens this device put there
  /// (null when another device did).
  static CastTv? get on => _on;
  static String? role;

  /// This device's cast on [on], as the server knows it: its live notification's
  /// buttons may change the screen with Go closed (data/live_cast.dart).
  static LiveCast? live;
  static Timer? _watch;
  static int _misses = 0;

  /// This device put [as] on [tv], for tests.
  @visibleForTesting
  static void debugOn(CastTv? tv, String? as) {
    live = null;
    _on = tv;
    role = as;
    phase.value = tv == null ? CastPhase.idle : CastPhase.connected;
  }

  /// [tv] is showing Vesopa: look at it now and then, so the button knows when
  /// it goes, comes back or is stopped with its own remote.
  static void _follow(CastTv tv) {
    _on = tv;
    _misses = 0;
    phase.value = CastPhase.connected;
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(seconds: 20), (_) => unawaited(_look(tv)));
  }

  static bool _looking = false;
  static Future<void> _look(CastTv tv) async {
    if (_looking || phase.value == CastPhase.connecting) return;
    _looking = true;
    bool? showing;
    try {
      final link = await _CastLink.open(tv);
      try {
        showing = await link.showing(appId).timeout(const Duration(seconds: 6));
      } finally {
        await link.close();
      }
    } catch (_) {
      showing = null; // it did not answer
    }
    _looking = false;
    if (_on == tv && phase.value != CastPhase.connecting) seen(showing);
    // A button of the notification may have chosen another screen meanwhile.
    final cast = live;
    if (showing != true || cast == null) return;
    final now = await GoNoticeChannel.role(cast.id);
    if (now != null && live == cast && _on == tv) _shows(now);
  }

  static void _shows(String now) {
    if (role == now) return;
    role = now;
    phase.again();
  }

  /// [cast] has just been put on [on] by this device: its notification shows at
  /// once, and the server keeps it right from here.
  static void begun(LiveCast cast) {
    live = cast;
    unawaited(cast.tell());
  }

  /// The server said something of a TV while Go is open.
  static void heard(LiveCast cast) {
    final tv = _on;
    if (live?.id != cast.id || tv == null) return;
    if (cast.on) {
      _shows(cast.role);
    } else {
      unawaited(_look(tv));
    }
  }

  /// One look at the TV: true it shows Vesopa, false it shows something else,
  /// null it did not answer. One silence is a Wi-Fi hiccup, two is lost, and
  /// after three minutes it is let go.
  @visibleForTesting
  static void seen(bool? showing) {
    _misses = showing == null ? _misses + 1 : 0;
    if (showing == true) {
      phase.value = CastPhase.connected;
    } else if (showing == false || _misses >= 9) {
      // It shows something else now. One that only stopped answering may still
      // be on: the server, which it talks to by itself, says when it is not.
      if (showing == false && _on != null) unawaited(GoNoticeChannel.over(tv: _on!.name));
      live = null;
      _watch?.cancel();
      _on = null;
      role = null;
      phase.value = CastPhase.idle;
    } else if (_misses >= 2) {
      phase.value = CastPhase.lost;
    }
  }

  /// Vesopa's Google Cast receiver (cast.google.com/publish, "Vesopa").
  static const appId = 'A4D52737';
  static const namespace = 'urn:x-cast:com.vesopa.go';

  /// A pretend TV, in tests.
  @visibleForTesting
  static Future<Socket> Function(CastTv tv)? debugConnect;

  /// Google's Cast framework on Android (CastBridge.kt).
  static const _sdk = MethodChannel('com.vesopa.go/castsdk');

  /// What Google's framework says from outside: a TV joined from Google's own
  /// notification or Google Home, or its session over.
  static void listen() {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return;
    _sdk.setMethodCallHandler((call) async {
      final tv = _on;
      if (call.method == 'ended' && tv != null) unawaited(_look(tv));
      if (call.method == 'joined' && call.arguments is Map) {
        final a = call.arguments as Map;
        final id = '${a['id'] ?? ''}', host = '${a['host'] ?? ''}', port = a['port'] is num ? (a['port'] as num).toInt() : 8009;
        // Under the name and id it was found by, or it would be listed twice.
        final known = tvs.value.where((t) => t.id == id || t.host == host && t.port == port).firstOrNull;
        if (known == null && (id.isEmpty || host.isEmpty)) return null;
        final joined = known ?? CastTv(id: id, name: '${a['name'] ?? ''}', host: host, port: port, model: '${a['model'] ?? ''}');
        if (known == null) tvs.value = [...tvs.value, joined];
        if (_on != joined) {
          role = null; // another device put it there
          _follow(joined);
        }
      }
      return null;
    });
  }

  /// Through Google's framework. False when it is not there (iPhone, no Google
  /// Play services) or did not open the TV: Go then speaks to the TV itself.
  static Future<bool> _bySdk(CastTv tv, Map<String, Object?> message) async {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return false;
    try {
      return await _sdk.invokeMethod<bool>('show', {'id': tv.id.replaceAll('-', '').toLowerCase(), 'host': tv.host, 'port': tv.port, 'message': jsonEncode(message)}).timeout(const Duration(seconds: 24)) == true;
    } catch (_) {
      return false;
    }
  }

  static bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static const _finder = MethodChannel('com.vesopa.go/castfind');

  /// The TVs and cast speakers the last search found, so a page opens with them
  /// already there.
  static final tvs = ValueNotifier<List<CastTv>>(const []);

  static Future<List<CastTv>>? _search;
  static final _heard = <String, CastTv>{};
  static final _tell = <void Function(CastTv tv)>[];

  /// The TVs that answer within [wait]. [onFound] is told of each as it
  /// answers. The page and the cast sheet may both look: the second joins the
  /// search already going, as the phone's own finder does one at a time.
  static Future<List<CastTv>> find({Duration wait = const Duration(seconds: 4), void Function(CastTv tv)? onFound}) async {
    if (!supported) return const [];
    if (onFound != null) {
      if (_search != null) _heard.values.toList().forEach(onFound);
      _tell.add(onFound);
    }
    try {
      return await (_search ??= _find(wait).whenComplete(() => _search = null));
    } finally {
      _tell.remove(onFound);
    }
  }

  static Future<List<CastTv>> _find(Duration wait) async {
    final found = _heard..clear();
    _finder.setMethodCallHandler((call) async {
      if (call.method != 'found' || call.arguments is! Map) return null;
      final a = Map<String, dynamic>.from(call.arguments as Map);
      final txt = a['txt'] is Map ? {for (final e in (a['txt'] as Map).entries) '${e.key}': '${e.value}'} : const <String, String>{};
      final tv = tvFrom('${a['service'] ?? ''}', txt, ['${a['host'] ?? ''}'].where((h) => h.isNotEmpty).toList(), a['port'] is num ? (a['port'] as num).toInt() : 0);
      if (tv != null) {
        found[tv.id] = tv;
        for (final tell in _tell.toList()) {
          tell(tv);
        }
      }
      return null;
    });
    try {
      await _finder.invokeMethod<bool>('discover');
      await Future<void>.delayed(wait);
    } catch (_) {
      // No Wi-Fi, or Local Network refused: no TVs.
    } finally {
      try {
        await _finder.invokeMethod<bool>('stop');
      } catch (_) {}
    }
    final list = found.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    tvs.value = list;
    return list;
  }

  /// A TV from its Bonjour record: `fn` is the name people gave it, `md` the
  /// model, `id` its Cast id. IPv4 first (a raw IPv6 link-local address is not
  /// always reachable from an app).
  @visibleForTesting
  static CastTv? tvFrom(String service, Map<String, String> txt, List<String> addresses, int port) {
    if (addresses.isEmpty || port <= 0) return null;
    final v4 = addresses.where((a) => InternetAddress.tryParse(a)?.type == InternetAddressType.IPv4);
    final host = v4.isNotEmpty ? v4.first : addresses.first;
    final name = (txt['fn'] ?? '').trim().isNotEmpty ? txt['fn']!.trim() : service;
    final model = txt['md'] ?? '';
    // `ca`, what it can do: bit 0 is video out, bit 5 a group of speakers.
    final can = int.tryParse(txt['ca'] ?? '');
    final group = can != null && can & 32 != 0 || model == 'Google Cast Group';
    final soundOnly = RegExp(r'^(google home( mini)?|google nest (mini|audio|wifi)|nest (mini|audio)|chromecast audio)$', caseSensitive: false);
    return CastTv(
      id: (txt['id'] ?? '').isNotEmpty ? txt['id']! : service,
      name: name,
      host: host,
      port: port,
      model: txt['md'],
      video: !group && (can != null ? can & 1 != 0 : !soundOnly.hasMatch(model.trim())),
      group: group,
    );
  }

  /// Whether [tv] shows Vesopa now, for one another device or an earlier run of
  /// Go put it on. Such a TV is then followed as this device's own.
  static Future<bool> showing(CastTv tv) async {
    try {
      final link = await _CastLink.open(tv);
      try {
        final on = await link.showing(appId).timeout(const Duration(seconds: 5));
        if (on && _on == null && phase.value == CastPhase.idle) _follow(tv);
        return on;
      } finally {
        await link.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Takes Vesopa off [tv]; it goes back to its own home screen.
  static Future<void> stop(CastTv tv) async {
    final link = await _CastLink.open(tv);
    try {
      await link.stop(appId).timeout(const Duration(seconds: 8), onTimeout: () => throw CastFailure(tr('The TV did not answer in time. Check it is on and on the same Wi-Fi.')));
    } finally {
      await link.close();
    }
    unawaited(GoNoticeChannel.over(tv: tv.name));
    if (_on == tv) {
      _watch?.cancel();
      live = null;
      _on = null;
      role = null;
      phase.value = CastPhase.idle;
    }
  }

  /// Opens Vesopa's receiver on [tv] and sends it [message] (JSON). Throws a
  /// [CastFailure] with words a clerk can act on.
  static Future<void> show(CastTv tv, Map<String, Object?> message, {Duration timeout = const Duration(seconds: 20)}) async {
    final before = _on;
    phase.value = CastPhase.connecting;
    var opened = false;
    try {
      if (!await _bySdk(tv, message)) {
        final link = await _CastLink.open(tv);
        try {
          await link.launch(appId, namespace, message).timeout(timeout, onTimeout: () => throw CastFailure(tr('The TV did not answer in time. Check it is on and on the same Wi-Fi.')));
        } finally {
          await link.close();
        }
      }
      opened = true;
      live = null; // [begun] says which cast this is, when the server knows of it
      role = message['role'] as String?;
    } finally {
      if (opened) {
        _follow(tv);
      } else {
        // The TV that was already showing Vesopa still is.
        phase.value = before == null ? CastPhase.idle : CastPhase.connected;
      }
    }
  }
}

/// [VesopaCast.phase]: it also tells when only the screen on the TV changed.
class _Phase extends ValueNotifier<CastPhase> {
  _Phase() : super(CastPhase.idle);
  void again() => notifyListeners();
}

class CastFailure implements Exception {
  const CastFailure(this.message, {this.refused = false});

  /// The TV was reached and would not open Vesopa's screen: Google lets a TV do
  /// that only once Cast app [VesopaCast.appId] is published (cast.google.com/publish),
  /// or for a TV whose serial number is registered there.
  final bool refused;
  final String message;
  @override
  String toString() => message;
}

/// One Cast v2 connection to a TV.
class _CastLink {
  _CastLink(this._socket) {
    _sub = _socket.listen(_onBytes, onError: (Object _) => _fail(tr('The TV closed the connection.')), onDone: () => _fail(tr('The TV closed the connection.')));
  }

  static const _sender = 'sender-vesopa';
  static const _nsConnection = 'urn:x-cast:com.google.cast.tp.connection';
  static const _nsHeartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const _nsReceiver = 'urn:x-cast:com.google.cast.receiver';

  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final _buffer = BytesBuilder(copy: false);
  final _inbox = StreamController<CastFrame>.broadcast();
  int _request = 0;

  static Future<_CastLink> open(CastTv tv) async {
    try {
      // A Cast device's certificate is its own, signed by Google's device CA,
      // not a web one; the connection is on the venue's own Wi-Fi.
      return _CastLink(await (VesopaCast.debugConnect?.call(tv) ?? SecureSocket.connect(tv.host, tv.port, timeout: const Duration(seconds: 8), onBadCertificate: (_) => true)));
    } on SocketException {
      throw CastFailure(tr('Could not reach {0}. Check it is on and on the same Wi-Fi as this device.', [tv.name]));
    } on HandshakeException {
      throw CastFailure(tr('{0} would not open a Cast connection.', [tv.name]));
    }
  }

  void _fail(String why) {
    if (!_inbox.isClosed) _inbox.addError(CastFailure(why));
  }

  void _send(String destination, String ns, Map<String, Object?> payload) {
    final body = CastFrame(source: _sender, destination: destination, namespace: ns, payload: jsonEncode(payload)).encode();
    final head = ByteData(4)..setUint32(0, body.length);
    _socket.add([...head.buffer.asUint8List(), ...body]);
  }

  void _onBytes(Uint8List data) {
    _buffer.add(data);
    var bytes = _buffer.takeBytes();
    while (bytes.length >= 4) {
      final n = ByteData.sublistView(bytes, 0, 4).getUint32(0);
      if (bytes.length < 4 + n) break;
      final frame = CastFrame.decode(bytes.sublist(4, 4 + n));
      bytes = bytes.sublist(4 + n);
      if (frame == null) continue;
      if (frame.namespace == _nsHeartbeat && frame.json?['type'] == 'PING') {
        _send(frame.source, _nsHeartbeat, const {'type': 'PONG'});
        continue;
      }
      if (!_inbox.isClosed) _inbox.add(frame);
    }
    if (bytes.isNotEmpty) _buffer.add(bytes);
  }

  Future<void> launch(String appId, String ns, Map<String, Object?> message) async {
    _send('receiver-0', _nsConnection, const {'type': 'CONNECT'});
    Map app;
    try {
      app = await _open(appId, ns, const ['WEB', 'ANDROID_TV']);
    } on CastFailure catch (e) {
      if (!e.refused) rethrow;
      // Vesopa Go is on the TV and would not open (an old one): the web page.
      app = await _open(appId, ns, const ['WEB']);
    }
    final transport = '${app['transportId']}';
    _send(transport, _nsConnection, const {'type': 'CONNECT'});
    _send(transport, ns, message);
    // Give the message a moment on the wire before the socket closes.
    await Future<void>.delayed(const Duration(milliseconds: 600));
  }

  /// Opens [appId] as one of [types]: the web page, or the app on the TV. Done
  /// when it listens on [ns]; a TV that never says so is spoken to anyway.
  Future<Map> _open(String appId, String ns, List<String> types) async {
    final opened = Completer<Map>();
    Timer? late;
    final sub = _inbox.stream.listen((f) {
      final j = f.json;
      if (j == null || f.namespace != _nsReceiver || opened.isCompleted) return;
      if (j['type'] == 'LAUNCH_ERROR') return opened.completeError(CastFailure(tr('This TV does not open Vesopa by casting yet.'), refused: true));
      final apps = j['status'] is Map ? (j['status'] as Map)['applications'] : null;
      final app = apps is List ? apps.whereType<Map>().where((a) => a['appId'] == appId && a['transportId'] != null).firstOrNull : null;
      if (app == null) return;
      final heard = app['namespaces'];
      if (heard is! List || heard.any((n) => n is Map && n['name'] == ns)) return opened.complete(app);
      late?.cancel();
      late = Timer(const Duration(seconds: 6), () => opened.isCompleted ? null : opened.complete(app));
    }, onError: (Object e) => opened.isCompleted ? null : opened.completeError(e));
    _send('receiver-0', _nsReceiver, {'type': 'LAUNCH', 'appId': appId, 'supportedAppTypes': types, 'requestId': ++_request});
    try {
      return await opened.future;
    } finally {
      late?.cancel();
      await sub.cancel();
    }
  }

  /// Whether the TV has [appId] open now.
  Future<bool> showing(String appId) async {
    final status = _inbox.stream.firstWhere((f) => f.namespace == _nsReceiver && f.json?['type'] == 'RECEIVER_STATUS');
    _send('receiver-0', _nsConnection, const {'type': 'CONNECT'});
    _send('receiver-0', _nsReceiver, {'type': 'GET_STATUS', 'requestId': ++_request});
    final s = (await status).json!['status'];
    final apps = s is Map ? s['applications'] : null;
    return apps is List && apps.any((a) => a is Map && a['appId'] == appId);
  }

  Future<void> stop(String appId) async {
    Future<Map?> running() async {
      final status = _inbox.stream.firstWhere((f) => f.namespace == _nsReceiver && f.json?['type'] == 'RECEIVER_STATUS');
      _send('receiver-0', _nsReceiver, {'type': 'GET_STATUS', 'requestId': ++_request});
      final s = (await status).json!['status'];
      final apps = s is Map ? s['applications'] : null;
      return apps is List ? apps.whereType<Map>().where((a) => a['appId'] == appId).firstOrNull : null;
    }

    _send('receiver-0', _nsConnection, const {'type': 'CONNECT'});
    final app = await running();
    if (app == null) return;
    _send('receiver-0', _nsReceiver, {'type': 'STOP', 'sessionId': '${app['sessionId']}', 'requestId': ++_request});
    await Future<void>.delayed(const Duration(milliseconds: 600));
  }

  Future<void> close() async {
    await _sub.cancel();
    await _inbox.close();
    try {
      await _socket.close();
    } catch (_) {}
  }
}

/// A Cast v2 CastMessage (cast_channel.proto), with only the fields Vesopa
/// uses: protocol_version (1), source_id (2), destination_id (3),
/// namespace (4), payload_type (5, STRING) and payload_utf8 (6).
@visibleForTesting
class CastFrame {
  const CastFrame({required this.source, required this.destination, required this.namespace, required this.payload});
  final String source;
  final String destination;
  final String namespace;
  final String payload;

  Map<String, dynamic>? get json {
    try {
      final v = jsonDecode(payload);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  Uint8List encode() {
    final out = BytesBuilder();
    void varint(int v) {
      while (v >= 0x80) {
        out.addByte((v & 0x7F) | 0x80);
        v >>= 7;
      }
      out.addByte(v);
    }

    void text(int field, String s) {
      final b = utf8.encode(s);
      varint(field << 3 | 2);
      varint(b.length);
      out.add(b);
    }

    varint(1 << 3);
    varint(0); // CASTV2_1_0
    text(2, source);
    text(3, destination);
    text(4, namespace);
    varint(5 << 3);
    varint(0); // STRING
    text(6, payload);
    return out.toBytes();
  }

  static CastFrame? decode(Uint8List b) {
    var i = 0;
    int varint() {
      var shift = 0, v = 0;
      while (i < b.length) {
        final c = b[i++];
        v |= (c & 0x7F) << shift;
        if (c < 0x80) return v;
        shift += 7;
      }
      throw FormatException(tr('cut short'));
    }

    final strings = <int, String>{};
    try {
      while (i < b.length) {
        final key = varint();
        final field = key >> 3, wire = key & 7;
        switch (wire) {
          case 0:
            varint();
          case 2:
            final n = varint();
            if (i + n > b.length) return null;
            if (field >= 2 && field <= 6) strings[field] = utf8.decode(b.sublist(i, i + n), allowMalformed: true);
            i += n;
          case 5:
            i += 4;
          case 1:
            i += 8;
          default:
            return null;
        }
      }
    } on FormatException {
      return null;
    }
    return CastFrame(source: strings[2] ?? '', destination: strings[3] ?? '', namespace: strings[4] ?? '', payload: strings[6] ?? '');
  }
}
