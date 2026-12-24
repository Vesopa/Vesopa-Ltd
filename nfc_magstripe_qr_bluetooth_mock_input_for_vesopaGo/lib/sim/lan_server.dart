/// The reader's own little server on the venue's Wi-Fi, as the firmware's
/// setupWeb(): port 8787, announced by Bonjour as `_vesopago._tcp` with TXT
/// id, name, mode=reader. Vesopa Go goes here first (straight to the reader),
/// and to the Vesopa server when this does not answer.
///
///   GET  /ping        no secrets: id, name, fw, mode, busy, secure: 1
///   POST /v1/secure   {"n","c"} sealed with the pairing key (reader_crypto.dart):
///                     op ping | job | status | cancel
///   /job, /job/cancel 426: plain jobs are refused, as on firmware 0.4.0 and later
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nsd/nsd.dart' as nsd;

import 'reader.dart';
import 'reader_crypto.dart';

class LanServer {
  LanServer(this.reader);
  final SimReader reader;

  HttpServer? _http;
  nsd.Registration? _bonjour;
  LanSealer? _sealer;

  LanSealer? _sealerNow() {
    if (reader.localKey.isEmpty) return null;
    final s = _sealer;
    if (s != null && s.readerId == reader.readerId && _sealerKey == reader.localKey) return s;
    _sealerKey = reader.localKey;
    return _sealer = LanSealer(reader.localKey, reader.readerId);
  }

  String? _sealerKey;

  Future<String?> start() async {
    try {
      _http ??= await HttpServer.bind(InternetAddress.anyIPv4, localPort, shared: true);
      _http!.listen((req) => unawaited(_serve(req)), onError: (_) {});
      reader.lanUp = true;
      reader.lanError = null;
      await announce();
      reader.touchInfo();
      return null;
    } catch (e) {
      reader.lanUp = false;
      reader.lanError = '$e';
      reader.touchInfo();
      return 'The Wi-Fi link did not start: $e';
    }
  }

  /// Bonjour: Go finds the reader's address on the Wi-Fi by its id.
  Future<void> announce() async {
    final old = _bonjour;
    _bonjour = null;
    if (old != null) {
      try {
        await nsd.unregister(old);
      } catch (_) {}
    }
    try {
      Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
      _bonjour = await nsd.register(nsd.Service(
        name: 'vesopa-reader-${reader.readerId.substring(3).toLowerCase()}',
        type: '_vesopago._tcp',
        port: localPort,
        txt: {'id': b(reader.readerId), 'name': b(reader.readerName), 'mode': b('reader')},
      ));
      reader.log('announced on the Wi-Fi (Bonjour _vesopago._tcp, port $localPort)');
    } catch (e) {
      reader.log('Bonjour did not start ($e): Go will use the address it was given, or the Vesopa server');
    }
  }

  Future<void> stop() async {
    final r = _bonjour;
    _bonjour = null;
    if (r != null) {
      try {
        await nsd.unregister(r);
      } catch (_) {}
    }
    await _http?.close(force: true);
    _http = null;
    reader.lanUp = false;
  }

  Future<void> _send(HttpRequest req, int code, Object body) async {
    req.response
      ..statusCode = code
      ..headers.contentType = ContentType.json
      ..headers.set('Cache-Control', 'no-store')
      ..write(body is String ? body : jsonEncode(body));
    await req.response.close();
  }

  Future<void> _serve(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (path == '/ping' && req.method == 'GET') {
        return await _send(req, 200, {
          'ok': true,
          'id': reader.readerId,
          'name': reader.readerName,
          'fw': simFirmware,
          'mode': 'reader',
          'keyed': false,
          'busy': reader.waiting,
          'pn532': reader.nfcBoard,
          'secure': 1,
          'sim': true,
        });
      }
      if (path == '/v1/secure' && req.method == 'POST') return await _secure(req);
      if (path == '/job' || path == '/job/cancel') {
        return await _send(req, 426, {'error': 'This reader only takes encrypted requests. Update Vesopa Go.'});
      }
      return await _send(req, 404, {'error': 'Not here.'});
    } catch (_) {
      try {
        await _send(req, 500, {'error': 'The reader could not answer.'});
      } catch (_) {}
    }
  }

  Future<void> _secure(HttpRequest req) async {
    final sealer = _sealerNow();
    const other = {'error': 'This reader is paired to another Vesopa Go device.'};
    if (sealer == null) return _send(req, 401, other);
    Map<String, dynamic> env;
    try {
      final raw = await utf8.decoder.bind(req).join();
      if (raw.length > 4096) throw const FormatException();
      env = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return await _send(req, 400, {'error': 'Not sealed.'});
    }
    final n = '${env['n'] ?? ''}';
    final d = await sealer.open(n, '${env['c'] ?? ''}');
    if (d == null) return _send(req, 401, other);
    if (!LanSealer.fresh(d['ts'])) return _send(req, 400, {'error': 'That request is too old. Check the time on this device.'});
    final op = '${d['op'] ?? ''}';
    var code = 200;
    String out;
    switch (op) {
      case 'ping':
        out = jsonEncode({'ok': true, 'keyed': true, 'id': reader.readerId, 'fw': simFirmware, 'busy': reader.waiting, 'pn532': reader.nfcBoard});
      case 'job':
        final id = '${d['id'] ?? ''}';
        final kind = '${d['kind'] ?? ''}';
        final amount = d['amount_minor'] is num ? (d['amount_minor'] as num).toInt() : 0;
        if (id.length < 4 || id.length > 40 || !const {'pay', 'read', 'identify'}.contains(kind) || (kind == 'pay' && amount == 0)) {
          code = 400;
          out = '{"error":"Which job?"}';
        } else if (!reader.startJob(ReaderJob(
          id: id,
          kind: kind,
          amountMinor: amount,
          currency: '${d['currency'] ?? 'GBP'}',
          fromCloud: false,
          purpose: '${d['purpose'] ?? ''}',
          prompt: '${d['prompt'] ?? ''}',
        ))) {
          code = 409;
          out = '{"error":"The reader is busy with another payment."}';
        } else {
          out = reader.jobJson();
        }
      case 'status':
        if ('${d['id'] ?? ''}' != reader.job?.id) {
          code = 404;
          out = '{"error":"No such job."}';
        } else {
          out = reader.jobJson();
        }
      case 'cancel':
        reader.cancelJob('${d['id'] ?? ''}');
        out = '{"ok":true}';
      default:
        code = 400;
        out = '{"error":"What should the reader do?"}';
    }
    return await _send(req, code, await sealer.seal(n, out));
  }
}
