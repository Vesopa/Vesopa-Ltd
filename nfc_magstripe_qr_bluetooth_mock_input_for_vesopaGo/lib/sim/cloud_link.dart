/// The way through the Vesopa server, as the firmware's cloudTask() and
/// linkTick(): the live link first (one `wss://…/api/reader/ws` connection,
/// the reader token in the upgrade's Authorization header), else HTTPS:
/// hello every 10 s and a long poll for the next job.
///
///   reader -> {t:hello, fw, ip, port, roles:1} {t:log, lines} {t:result, id, ...} {t:tap, ...}
///   server -> {t:hello, cancel} {t:job, ...} {t:cancel, id} {t:config, role} {t:tap_result} {t:ack}
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'reader.dart';

class CloudLink {
  CloudLink(this.reader);
  final SimReader reader;

  WebSocket? _ws;
  bool _running = false;
  int _generation = 0;
  StreamSubscription<ReaderJob>? _finished;

  void start() {
    if (_running) return;
    _running = true;
    _finished ??= reader.jobFinished.stream.listen((_) => unawaited(_report()));
    unawaited(_loop(++_generation));
  }

  Future<void> stop() async {
    _running = false;
    _generation++;
    await _ws?.close();
    _ws = null;
    reader.liveLink = false;
    reader.cloudOk = false;
    reader.touchInfo();
  }

  Future<void> restart() async {
    await stop();
    start();
  }

  Map<String, String> get _auth => {'Authorization': 'Bearer ${reader.cloudToken}', 'Content-Type': 'application/json', 'Accept': 'application/json'};

  Future<void> _loop(int gen) async {
    var backoff = 2;
    var lastFail = '';
    while (_running && gen == _generation) {
      if (!reader.venue) {
        reader.cloudOk = false;
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      // 1. The live link.
      final why = await _openLink();
      if (why == null) {
        backoff = 2;
        lastFail = '';
        await _whileLinkOpen(gen);
        if (!_running || gen != _generation) return;
        reader.log('live link closed: opening it again');
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      if (why != lastFail) {
        reader.log(why.contains('401')
            ? 'the Vesopa server no longer knows this reader: pair it again (Vesopa Go, Vesopa Reader Connect)'
            : 'live link not open ($why): asking the Vesopa server every few seconds instead');
        lastFail = why;
      }
      reader.cloudError = why;
      // 2. HTTPS until the link can open again.
      final until = DateTime.now().add(Duration(seconds: backoff));
      while (_running && gen == _generation && DateTime.now().isBefore(until)) {
        await _pollOnce();
      }
      backoff = backoff < 60 ? backoff * 2 : 60;
    }
  }

  Future<String?> _openLink() async {
    try {
      final url = '${reader.server.replaceFirst('https://', 'wss://').replaceFirst('http://', 'ws://')}/api/reader/ws';
      final ws = await WebSocket.connect(url, headers: {'Authorization': 'Bearer ${reader.cloudToken}'}).timeout(const Duration(seconds: 12));
      ws.pingInterval = const Duration(seconds: 20);
      _ws = ws;
      reader.liveLink = true;
      reader.cloudOk = true;
      reader.cloudError = null;
      reader.log('live link to the Vesopa server open (TLS): jobs arrive at once');
      _hello();
      reader.touchInfo();
      return null;
    } on WebSocketException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  void _send(Map<String, Object?> m) {
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {}
  }

  void _hello() => _send({'t': 'hello', 'fw': simFirmware, 'ip': reader.ip ?? '', 'port': localPort, 'roles': 1});

  Future<void> _whileLinkOpen(int gen) async {
    final ws = _ws;
    if (ws == null) return;
    final done = Completer<void>();
    final sub = ws.listen(
      (m) {
        if (m is String) _onText(m);
      },
      onDone: () => done.isCompleted ? null : done.complete(),
      onError: (_) => done.isCompleted ? null : done.complete(),
      cancelOnError: true,
    );
    final tick = Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
    var helloAt = DateTime.now();
    final hello = Timer.periodic(const Duration(seconds: 2), (_) {
      if (DateTime.now().difference(helloAt) > const Duration(seconds: 10)) {
        helloAt = DateTime.now();
        _hello();
      }
    });
    await done.future;
    tick.cancel();
    hello.cancel();
    await sub.cancel();
    _ws = null;
    reader.liveLink = false;
    reader.cloudOk = false;
    reader.touchInfo();
  }

  DateTime _tapSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _tapSent;

  /// Log lines, a finished job, and always-on taps up the link.
  void _tick() {
    final lines = reader.takeLogs();
    if (lines.isNotEmpty) _send({'t': 'log', 'lines': lines});
    unawaited(_report());
    if (reader.tapQueue.isNotEmpty) {
      final head = reader.tapQueue.first;
      final now = DateTime.now();
      if (head['id'] != _tapSent || now.difference(_tapSentAt) > const Duration(seconds: 5)) {
        _send(head);
        _tapSent = head['id'] as String?;
        _tapSentAt = now;
      }
    }
  }

  void _onText(String text) {
    Map<String, dynamic> m;
    try {
      m = Map<String, dynamic>.from(jsonDecode(text) as Map);
    } catch (_) {
      return;
    }
    switch ('${m['t'] ?? ''}') {
      case 'job':
        _takeJob(m);
      case 'cancel':
        reader.cancelJob('${m['id'] ?? ''}');
      case 'hello':
        for (final c in (m['cancel'] as List? ?? const [])) {
          reader.cancelJob('$c');
        }
      case 'config':
        final role = '${m['role'] ?? 'till'}';
        if (role != reader.role) {
          reader.role = role;
          reader.log('role: $role${role == 'till' ? ' (waits for Vesopa Go)' : ' (listening for taps)'}');
          reader.note('Back office set the role: $role', detail: role == 'till' ? 'Waits for jobs from Go' : 'Taps go to the server without Go asking');
        }
      case 'tap_result':
        if (m['retry'] != true) reader.tapAnswered('${m['id'] ?? ''}', '${m['outcome'] ?? 'unknown'}', m['message'] as String?);
      case 'error':
        reader.log('the Vesopa server refused a result: ${m['error'] ?? '?'}');
        reader.note('The server refused the answer', detail: '${m['error'] ?? ''}', ok: false);
    }
  }

  void _takeJob(Map<String, dynamic> j) {
    final id = '${j['id'] ?? ''}';
    final ok = reader.startJob(ReaderJob(
      id: id,
      kind: '${j['kind'] ?? 'pay'}',
      amountMinor: j['amount_minor'] is num ? (j['amount_minor'] as num).toInt() : 0,
      currency: '${j['currency'] ?? 'GBP'}',
      fromCloud: true,
      purpose: '${j['purpose'] ?? ''}',
      prompt: '${j['prompt'] ?? ''}',
    ));
    if (!ok) {
      final busy = {'status': 'error', 'message': 'The reader is busy with another payment.'};
      if (_ws != null) {
        _send({'t': 'result', 'id': id, ...busy});
      } else {
        unawaited(_post('/api/reader/jobs/$id/result', busy));
      }
    }
  }

  bool _reporting = false;

  /// A finished job from the server goes back to it.
  Future<void> _report() async {
    final j = reader.job;
    if (_reporting || j == null || j.state != JobState.done || !j.fromCloud || j.reported || j.result == null) return;
    _reporting = true;
    try {
      if (_ws != null) {
        _send({'t': 'result', 'id': j.id, ...j.result!});
        j.reported = true;
      } else {
        final code = await _post('/api/reader/jobs/${j.id}/result', j.result!);
        if (code == 200 || code == 404 || code == 400) j.reported = true;
        if (code == 400) reader.note('The server refused the answer', detail: 'HTTP 400', ok: false);
      }
    } finally {
      _reporting = false;
    }
  }

  Future<int> _post(String path, Map<String, Object?> body) async {
    try {
      final res = await http.post(Uri.parse('${reader.server}$path'), headers: _auth, body: jsonEncode(body)).timeout(const Duration(seconds: 10));
      return res.statusCode;
    } catch (_) {
      return -1;
    }
  }

  DateTime _helloAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// One turn of the HTTPS way: hello now and then, logs, a result, the next job.
  Future<void> _pollOnce() async {
    try {
      if (DateTime.now().difference(_helloAt) > const Duration(seconds: 10)) {
        _helloAt = DateTime.now();
        final res = await http
            .post(Uri.parse('${reader.server}/api/reader/hello'), headers: _auth, body: jsonEncode({'fw': simFirmware, 'ip': reader.ip ?? '', 'port': localPort}))
            .timeout(const Duration(seconds: 10));
        reader.cloudOk = res.statusCode == 200;
        if (res.statusCode == 200) {
          final r = jsonDecode(res.body);
          if (r is Map) {
            for (final c in (r['cancel'] as List? ?? const [])) {
              reader.cancelJob('$c');
            }
            if (r['config'] is Map) _onText(jsonEncode({'t': 'config', ...(r['config'] as Map)}));
          }
        } else if (res.statusCode == 401) {
          reader.cloudError = 'The Vesopa server no longer knows this reader: pair it again.';
        }
        reader.touchInfo();
      }
      final lines = reader.takeLogs();
      if (lines.isNotEmpty) await _post('/api/reader/logs', {'lines': lines});
      await _report();
      if (reader.waiting) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return;
      }
      final res = await http.get(Uri.parse('${reader.server}/api/reader/jobs?wait=5'), headers: _auth).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        reader.cloudOk = true;
        final r = jsonDecode(res.body);
        if (r is Map && r['job'] is Map) _takeJob(Map<String, dynamic>.from(r['job'] as Map));
      } else {
        reader.cloudOk = false;
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    } catch (_) {
      reader.cloudOk = false;
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }
}
