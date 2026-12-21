import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Teya's Windows ePOS SDK app, run by the till (2026-10-19).
///
/// Teya's rule (docs.teya.com, ePOS SDK overview): "Where an Android, Windows
/// or iOS SDK covers your platform, always use the SDK." On Windows the SDK is
/// an executable (TeyaEposIntegrationsApp.exe) that the till starts as a
/// sub-process and talks to over JSON-RPC on its standard input and output,
/// one JSON message per line. It handles the merchant's Teya sign-in, the
/// store and card machine link, token refresh and the payment itself.
///
/// It is 130 MB, so it is not in the till's installer: a till at a venue that
/// uses Teya downloads it the first time (from the address the Vesopa server
/// gives, Teya's own CDN), checks it is signed by Teya's certificate, and keeps
/// it under the till's local app data. Every other till never fetches it.
class TeyaSdkInfo {
  const TeyaSdkInfo({
    required this.clientId,
    required this.clientSecret,
    required this.production,
    required this.version,
    required this.url,
    required this.thumbprint,
    this.mode = 'login',
  });

  final String clientId;
  final String clientSecret;
  final bool production;
  final String version;
  final String url;

  /// SHA-1 thumbprint of Teya's signing certificate (signing_cert.cer).
  final String thumbprint;

  /// 'pairing' (Vesopa's Teya pairing app, 2026-12-11: setup shows a code the
  /// merchant types on the card machine) or 'login' (Teya sign-in, older).
  final String mode;

  bool get pairing => mode == 'pairing';

  static TeyaSdkInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    final win = j['windows'];
    if (win is! Map) return null;
    final id = '${j['client_id'] ?? ''}';
    final secret = '${j['client_secret'] ?? ''}';
    final url = '${win['url'] ?? ''}';
    if (id.isEmpty || secret.isEmpty || url.isEmpty) return null;
    return TeyaSdkInfo(
      clientId: id,
      clientSecret: secret,
      production: j['production'] == true,
      version: '${win['version'] ?? ''}',
      url: url,
      thumbprint: '${win['thumbprint'] ?? ''}'.toUpperCase(),
      mode: j['mode'] == 'pairing' ? 'pairing' : 'login',
    );
  }
}

class TeyaSdkException implements Exception {
  TeyaSdkException(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => message;
}

/// The running SDK app, one per till process.
class TeyaSdk {
  TeyaSdk._();
  static final TeyaSdk instance = TeyaSdk._();

  static const exeName = 'TeyaEposIntegrationsApp.exe';

  Process? _process;
  String? _initializedFor;
  int _nextId = 1;
  final _pending = <String, Completer<Map<String, dynamic>>>{};
  final _notifications = StreamController<Map<String, dynamic>>.broadcast();

  /// State changes: messages without an id, and the later answers to a
  /// subscription (Teya repeats the request's id on each of them).
  Stream<Map<String, dynamic>> get notifications => _notifications.stream;

  /// What the till's Settings shows about the SDK. Every change is also sent
  /// on [statusChanges], so a screen shows Teya stopping on its own.
  String _status = tr('Not started');
  String get status => _status;
  set status(String v) {
    _status = v;
    _statusChanges.add(v);
    log('status: $v');
  }

  /// A step log on this till, beside Teya's app (teya_sdk/till.log), so a
  /// start that never finishes can be traced (2026-12-11).
  static String? _logPath;
  static Future<void> _logQueue = Future.value();
  static void log(String line) {
    // One write at a time: Windows refuses a second open of the file.
    _logQueue = _logQueue.then((_) async {
      try {
        _logPath ??= '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}teya_sdk${Platform.pathSeparator}till.log';
        final f = File(_logPath!);
        await f.parent.create(recursive: true);
        if (await f.exists() && await f.length() > 512 * 1024) await f.writeAsString('');
        await f.writeAsString('${DateTime.now().toIso8601String()} $line\n', mode: FileMode.append, flush: true);
      } catch (_) {}
    });
  }

  final _statusChanges = StreamController<String>.broadcast();
  Stream<String> get statusChanges => _statusChanges.stream;

  /// Teya's SDK app version from the initialize answer.
  String? appVersion;

  /// The last lines Teya's app wrote to its error output, for diagnostics.
  final List<String> errorTail = [];

  /// Store and card machine from the last successful setup.
  Map<String, dynamic>? store;
  Map<String, dynamic>? terminal;

  bool get running => _process != null;

  Future<Directory> _home(String version) async {
    final base = await getApplicationSupportDirectory();
    return Directory(
      '${base.path}${Platform.pathSeparator}teya_sdk${Platform.pathSeparator}$version',
    );
  }

  Future<String?> _findExe(Directory dir) async {
    if (!await dir.exists()) return null;
    await for (final f in dir.list(recursive: true)) {
      if (f is File && f.path.toLowerCase().endsWith(exeName.toLowerCase()))
        return f.path;
    }
    return null;
  }

  /// The thumbprint of the certificate that signed [path], read by Windows.
  ///
  /// Windows' check runs in PowerShell, which took 10 seconds to several
  /// minutes to start on a busy till or one with a slow network drive, and
  /// every start of Teya's app paid it (2026-12-14). So the answer is kept per
  /// file content: the SHA-256 of the exact bytes Windows checked, in memory
  /// and in teya_sdk/verified.json. The same bytes skip PowerShell; a changed
  /// file (any byte) is checked by Windows again.
  static final _checked = <String, String>{};

  static Future<String> signerThumbprint(String path) async {
    String? hash;
    try {
      hash = sha256.convert(await File(path).readAsBytes()).toString();
      final known = _checked[hash] ?? (await _verifiedOnDisk())[hash];
      if (known != null && known.isNotEmpty) {
        _checked[hash] = known;
        log('signature: $known (same file Windows checked before)');
        return known;
      }
    } catch (_) {}
    final thumb = await _readThumbprint(path);
    if (hash != null && thumb.isNotEmpty) {
      _checked[hash] = thumb;
      await _saveVerified(hash, thumb);
    }
    return thumb;
  }

  static Future<File> _verifiedFile() async => File(
      '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}teya_sdk${Platform.pathSeparator}verified.json');

  static Future<Map<String, String>> _verifiedOnDisk() async {
    try {
      final f = await _verifiedFile();
      if (!await f.exists()) return const {};
      final d = jsonDecode(await f.readAsString());
      return d is Map ? d.map((k, v) => MapEntry('$k', '$v')) : const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<void> _saveVerified(String hash, String thumb) async {
    try {
      final f = await _verifiedFile();
      await f.parent.create(recursive: true);
      final all = {...await _verifiedOnDisk(), hash: thumb};
      // A handful of SDK versions at most; keep the newest few.
      final keep = all.entries.toList().reversed.take(5);
      await f.writeAsString(jsonEncode(Map.fromEntries(keep)), flush: true);
    } catch (_) {}
  }

  static Future<String> _readThumbprint(String path) async {
    final escaped = path.replaceAll("'", "''");
    log('signature check: $path');
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      tr('(Get-AuthenticodeSignature -LiteralPath \'{0}\').SignerCertificate.Thumbprint', [escaped]),
    ]).timeout(const Duration(seconds: 90), onTimeout: () {
      log('signature check timed out');
      throw TeyaSdkException(tr('Windows did not finish checking Teya\'s signature. Try again.'));
    });
    log('signature: ${'${r.stdout}'.trim()} (exit ${r.exitCode})');
    return '${r.stdout}'.trim().toUpperCase();
  }

  /// The install and the start in progress, so a second caller waits for
  /// the first instead of running its own beside it. The till starts Teya in
  /// the background as it opens and again when a card is taken or Set up Teya
  /// is pressed; two installs at once deleted each other's download folder
  /// ("being used by another process", 2026-10-20).
  final _installing = <String, Future<String>>{};
  Future<void>? _starting;

  /// Download and unpack the SDK app when this till does not have it yet.
  Future<String> install(
    TeyaSdkInfo info, {
    void Function(String)? onStatus,
  }) {
    final running = _installing[info.version];
    if (running != null) return running;
    // A block, not an arrow: remove() returns the stored future, which is
    // this one, and whenComplete waits for a future its action returns, so
    // the arrow made the install wait for itself forever (fixed 2026-12-11:
    // a till stuck on "Teya installed").
    final f = _install(info, onStatus: onStatus).whenComplete(() {
      _installing.remove(info.version);
    });
    _installing[info.version] = f;
    return f;
  }

  Future<String> _install(
    TeyaSdkInfo info, {
    void Function(String)? onStatus,
  }) async {
    final dir = await _home(info.version);
    final have = await _findExe(dir);
    if (have != null &&
        (info.thumbprint.isEmpty ||
            await signerThumbprint(have) == info.thumbprint)) {
      return have;
    }
    void say(String s) {
      status = s;
      onStatus?.call(s);
    }

    say('Downloading Teya (about 75 MB, once)…');
    // Folders from a download that was interrupted (the till closed, or an
    // older build's clash): cleared when they can be, skipped when a file in
    // one is still held.
    try {
      await for (final e in dir.parent.list()) {
        if (e is Directory && e.path.startsWith('${dir.path}.download')) {
          try {
            await e.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
    // A folder of its own for this download.
    final tmp = Directory('${dir.path}.download-$pid-${DateTime.now().millisecondsSinceEpoch}');
    await tmp.create(recursive: true);
    final zip = File('${tmp.path}${Platform.pathSeparator}sdk.zip');
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(info.url));
      final res = await req.close();
      if (res.statusCode != 200)
        throw TeyaSdkException(
          tr('Teya\'s download answered {0}. Try again later.', [res.statusCode]),
        );
      await res.pipe(zip.openWrite());
    } on TeyaSdkException {
      rethrow;
    } catch (e) {
      throw TeyaSdkException(tr('Could not download Teya: {0}', [e]));
    } finally {
      client.close(force: true);
    }

    say('Unpacking Teya…');
    // The download holds signing_cert.cer and the distributable zip; the
    // distributable holds the app folder.
    Future<void> expand(String zipPath, String into) async {
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        tr('Expand-Archive -LiteralPath \'{0}\' -DestinationPath \'{1}\' -Force', [zipPath.replaceAll("'", "''"), into.replaceAll("'", "''")]),
      ]);
      if (r.exitCode != 0)
        throw TeyaSdkException(
          tr('Could not unpack Teya: {0}', ['${r.stderr}'.trim()]),
        );
    }

    final outer = '${tmp.path}${Platform.pathSeparator}outer';
    await expand(zip.path, outer);
    String? inner;
    await for (final f in Directory(outer).list(recursive: true)) {
      if (f is File && f.path.toLowerCase().endsWith('.zip')) inner = f.path;
    }
    final app = '${tmp.path}${Platform.pathSeparator}app';
    if (inner != null) {
      await expand(inner, app);
    } else {
      await Directory(outer).rename(app);
    }
    final exe = await _findExe(Directory(app));
    if (exe == null)
      throw TeyaSdkException(tr('The Teya download did not contain the Teya app.'));

    // Teya sign the executable; a file that is not theirs is never run.
    if (info.thumbprint.isNotEmpty) {
      say('Checking Teya\'s signature…');
      final got = await signerThumbprint(exe);
      if (got != info.thumbprint) {
        await tmp.delete(recursive: true);
        throw TeyaSdkException(
          tr('The Teya download is not signed by Teya, so it was not used.'),
        );
      }
    }
    if (await dir.exists()) await dir.delete(recursive: true);
    await Directory(app).rename(dir.path);
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
    final placed = await _findExe(dir);
    if (placed == null)
      throw TeyaSdkException(tr('Teya could not be installed on this till.'));
    say('Teya installed');
    return placed;
  }

  /// Start the SDK app (installing it first if needed) and initialize it.
  /// A start already under way is waited for, not run twice.
  Future<void> start(
    TeyaSdkInfo info, {
    required String version,
    String? eposInstanceId,
    void Function(String)? onStatus,
  }) async {
    final key = '${info.clientId}|${info.production}|${info.version}';
    if (_process != null && _initializedFor == key) return;
    final running = _starting;
    if (running != null) {
      onStatus?.call(status);
      log('start: waiting for the start already under way');
      try {
        await running.timeout(const Duration(minutes: 3));
      } catch (e) {
        log('start: the earlier start did not finish: $e');
        if (identical(_starting, running)) _starting = null;
      }
      if (_process != null && _initializedFor == key) return;
    }
    final f = _start(info, key: key, version: version, eposInstanceId: eposInstanceId, onStatus: onStatus);
    _starting = f;
    try {
      await f;
    } catch (e) {
      log('start failed: $e');
      rethrow;
    } finally {
      if (identical(_starting, f)) _starting = null;
    }
  }

  Future<void> _start(
    TeyaSdkInfo info, {
    required String key,
    required String version,
    String? eposInstanceId,
    void Function(String)? onStatus,
  }) async {
    await stop();
    final exe = await install(info, onStatus: onStatus);
    // An SDK app left over from a till that did not close cleanly would
    // hold the link files: stop it before starting ours.
    log('start: installed at $exe');
    try {
      await Process.run('taskkill', ['/IM', exeName, '/F']).timeout(const Duration(seconds: 15));
    } catch (e) {
      log('taskkill: $e');
    }
    status = tr('Starting Teya…');
    onStatus?.call(status);
    final p = await Process.start(
      exe,
      const [],
      workingDirectory: File(exe).parent.path,
    );
    log('started Teya app, pid ${p.pid}');
    _process = p;
    // Line by line from the raw bytes, never `utf8.decoder` on the stream:
    // Teya's Java app writes "£" and "·" (in receiptText) in the Windows code
    // page, and one bad UTF-8 byte made the decoder drop the whole SUCCESSFUL
    // answer, so the till never saw an approval (2026-12-14).
    teyaLines(p.stdout).listen(_onLine, onDone: _onExit, onError: (Object e) => log('stdout: $e'));
    teyaLines(p.stderr).listen((l) {
      if (l.trim().isEmpty) return;
      errorTail.add(l.length > 300 ? l.substring(0, 300) : l);
      if (errorTail.length > 40) errorTail.removeAt(0);
    }, onError: (_) {});
    unawaited(p.exitCode.then((_) => _onExit()));
    final r = await call('initialize', {
      'requesterId': 'vesopa-epos',
      'requesterVersion': version,
      'isProductionEnv': info.production,
      'clientId': info.clientId,
      'clientSecret': info.clientSecret,
      if (eposInstanceId != null && eposInstanceId.isNotEmpty)
        'eposInstanceId': eposInstanceId,
    }, const Duration(seconds: 60));
    if (r['type'] != 'initialize->ack')
      throw TeyaSdkException(tr('Teya did not start properly.'));
    appVersion = '${r['integrationsAppVersion'] ?? r['integrations_app_version'] ?? ''}';
    log('initialized, Teya app $appVersion, ${info.pairing ? 'pairing' : 'sign-in'}, ${info.production ? 'live' : 'sandbox'}');
    _initializedFor = key;
    status = tr('Teya started');
    onStatus?.call(status);
  }

  void _onLine(String line) {
    final text = line.trim();
    if (text.isEmpty) return;
    Map<String, dynamic> j;
    try {
      final d = jsonDecode(text);
      if (d is! Map<String, dynamic>) return;
      j = d;
    } catch (_) {
      return; // a log line
    }
    final id = j['id'];
    final result = j['result'];
    if (id == null) {
      if (result is Map<String, dynamic>) _notifications.add(result);
      return;
    }
    final c = _pending.remove('$id');
    if (c == null || c.isCompleted) {
      // Teya answers a subscription (makePaymentAndSubscribe,
      // subscribeToPayment, printCustom*) again and again under the request's
      // own id: the first answer completes the call, and every later one
      // (IN_PROGRESS, SUCCESSFUL, PRINTED, ...) is a state change. Dropping
      // them left the till waiting after the card machine had approved
      // (2026-12-14: SUCCESSFUL at 21:34:48 never reached the payment screen).
      if (result is Map<String, dynamic>) _notifications.add(result);
      return;
    }
    final err = j['error'];
    if (err is Map) {
      c.completeError(
        TeyaSdkException(
          '${err['message'] ?? 'Teya refused the request.'}',
          code: (err['code'] as num?)?.toInt(),
        ),
      );
    } else {
      c.complete(result is Map<String, dynamic> ? result : <String, dynamic>{});
    }
  }

  /// Tests: feed one line as if Teya's app had written it, after registering
  /// [awaitingId] as a call in flight.
  @visibleForTesting
  Future<Map<String, dynamic>>? debugLine(String line, {String? awaitingId}) {
    Future<Map<String, dynamic>>? f;
    if (awaitingId != null) {
      final c = Completer<Map<String, dynamic>>();
      _pending[awaitingId] = c;
      f = c.future;
    }
    _onLine(line);
    return f;
  }

  void _onExit() {
    if (_process == null) return;
    _process = null;
    _initializedFor = null;
    status = tr('Teya stopped');
    for (final c in _pending.values) {
      if (!c.isCompleted)
        c.completeError(TeyaSdkException(tr('Teya stopped unexpectedly.')));
    }
    _pending.clear();
  }

  /// Call a method and wait for its answer. Setup can show Teya's sign-in
  /// screens, so it has no practical time limit.
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? params,
    Duration timeout = const Duration(seconds: 30),
  ]) => _call(method, params, timeout);

  Future<Map<String, dynamic>> _call(
    String method,
    Map<String, dynamic>? params,
    Duration timeout,
  ) async {
    final p = _process;
    if (p == null) throw TeyaSdkException(tr('Teya is not running on this till.'));
    final id = '${_nextId++}';
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    // ASCII only ("£" as £): the same bytes in any code page Teya's app
    // reads its input with.
    p.stdin.writeln(
      asciiJson({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': ?params,
      }),
    );
    await p.stdin.flush();
    return c.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw TeyaSdkException(tr('Teya did not answer in time.'));
      },
    );
  }

  /// Link this till to a card machine. With pairing credentials Teya's app
  /// shows a pairing code (the merchant enters it on the card machine: Menu,
  /// POS integrations, Integrated mode, Enter pairing code); with sign-in
  /// credentials it shows Teya's sign-in, store and card machine screens.
  /// Once linked it answers SUCCESS at once, without any screen.
  Future<Map<String, dynamic>> setup() async {
    final r = await _call('setup', null, const Duration(minutes: 30));
    if (r['response'] == 'SUCCESS') {
      store = r['store'] as Map<String, dynamic>?;
      terminal = r['terminal'] as Map<String, dynamic>?;
      status = tr('Ready');
    }
    return r;
  }

  /// Forget the store and card machine but keep the sign-in. With pairing,
  /// the merchant has to pair again: the next setup shows a new code.
  Future<void> clearDeviceLink() async {
    await _call('clearDeviceLink', null, const Duration(seconds: 30));
    store = null;
    terminal = null;
    status = tr('Not paired');
  }

  /// Forget everything Teya's app holds on this till.
  Future<void> clearUserAuth() async {
    await _call('clearUserAuth', null, const Duration(seconds: 30));
    store = null;
    terminal = null;
    status = tr('Not paired');
  }

  /// The card machines of the linked store (forceRefresh asks Teya again).
  Future<List<Map<String, dynamic>>> getTerminals({bool forceRefresh = true}) async {
    final r = await _call('getTerminals', {'forceRefresh': forceRefresh}, const Duration(seconds: 30));
    if (r['failureReason'] != null) {
      throw TeyaSdkException('${r['debugErrorMessage'] ?? r['failureReason']}');
    }
    final list = r['terminals'];
    return list is List ? list.whereType<Map<String, dynamic>>().toList() : const [];
  }

  /// Print on the card machine's own printer (Teya's custom template).
  /// [rows] follow Teya's row types: item, items, spacer, divider, table.
  /// Answers the final printing state: PRINTED or FAILED.
  Future<Map<String, dynamic>> printCustomTemplate(List<Map<String, dynamic>> rows) async {
    final first = await _call('printCustomTemplate', {'rows': rows}, const Duration(seconds: 60));
    return _untilPrinted(first);
  }

  Future<Map<String, dynamic>> _untilPrinted(Map<String, dynamic> first) async {
    const finals = {'PRINTED', 'FAILED'};
    if (finals.contains(first['status'])) return first;
    final receiptId = first['receiptId'];
    final done = await notifications
        .where((n) => '${n['type']}'.contains('onPrintingStateChanged') &&
            (receiptId == null || n['receiptId'] == receiptId) &&
            finals.contains(n['status']))
        .first
        .timeout(const Duration(minutes: 2), onTimeout: () => {'status': 'FAILED', 'printFailure': 'OTHER', 'errorMessage': tr('The card machine did not finish printing in time.')});
    return done;
  }

  Future<void> stop() async {
    final p = _process;
    _process = null;
    _initializedFor = null;
    if (p != null) {
      try {
        p.kill();
      } catch (_) {}
    }
  }
}

/// JSON with every character outside ASCII written as \uXXXX, so the bytes
/// mean the same whatever code page the other side reads them in.
String asciiJson(Object? value) {
  final s = jsonEncode(value);
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r < 0x80) {
      b.writeCharCode(r);
    } else if (r <= 0xFFFF) {
      b.write('\\u${r.toRadixString(16).padLeft(4, '0')}');
    } else {
      final v = r - 0x10000;
      b.write('\\u${(0xD800 + (v >> 10)).toRadixString(16)}\\u${(0xDC00 + (v & 0x3FF)).toRadixString(16)}');
    }
  }
  return b.toString();
}

/// Text lines from a process's raw output. Each line is read as UTF-8 and,
/// when that fails, as Windows-1252 (what Teya's Java app uses for "£" and
/// "·" on a UK Windows): a bad byte costs nothing, never the whole line.
Stream<String> teyaLines(Stream<List<int>> bytes) async* {
  var pending = <int>[];
  await for (final chunk in bytes) {
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      if (chunk[i] == 10) {
        pending.addAll(chunk.sublist(start, i));
        yield decodeTeyaLine(pending);
        pending = <int>[];
        start = i + 1;
      }
    }
    pending.addAll(chunk.sublist(start));
  }
  if (pending.isNotEmpty) yield decodeTeyaLine(pending);
}

/// One line's bytes: UTF-8, else Windows-1252. A trailing CR is dropped.
String decodeTeyaLine(List<int> line) {
  final bytes = line.isNotEmpty && line.last == 13 ? line.sublist(0, line.length - 1) : line;
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return String.fromCharCodes(bytes.map((b) => _cp1252[b] ?? b));
  }
}

// Windows-1252's characters in 0x80..0x9F; the rest match Latin-1.
const _cp1252 = <int, int>{
  0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026,
  0x86: 0x2020, 0x87: 0x2021, 0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160,
  0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018, 0x92: 0x2019,
  0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014,
  0x98: 0x02DC, 0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153,
  0x9E: 0x017E, 0x9F: 0x0178,
};
