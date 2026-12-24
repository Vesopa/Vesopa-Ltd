/// Vesopa Play (owner, 2026-12-19): the venue's Spotify and Apple Music from
/// the till. The back office keeps the Spotify sign-in (vesopa_server
/// src/play.js); the till steers it through /till/play/... with its terminal
/// token, like Xero's till key (data/xero_api.dart).
///
/// [SoloistHost] makes this Windows till a Spotify Connect speaker with
/// Spotify Soloist: the till downloads Soloist from Spotify's own server (its
/// licence forbids shipping it inside our installer), runs it with the venue's
/// Soloist key, and talks to it on a loopback WebSocket. Soloist builds expire
/// after 90 days (exit code 10): the host fetches a new build and starts again.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../main.dart' show apiBaseProvider;
import 'session_controller.dart';
import 'package:vesopa_epos/l10n/tr.dart';

class PlayException implements Exception {
  PlayException(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => message;
}

class PlayApi {
  PlayApi({required this.apiBase, required this.terminalToken, http.Client? client}) : _client = client ?? http.Client();

  final String apiBase;
  final String? terminalToken;
  final http.Client _client;

  bool get available => (terminalToken ?? '').isNotEmpty;

  Future<Map<String, dynamic>> _send(String method, String path, [Map<String, Object?>? body]) async {
    if (!available) throw PlayException(tr('This till has no terminal token. Sign it in to the venue again.'));
    final req = http.Request(method, Uri.parse('$apiBase/till/play$path'))
      ..headers.addAll({
        'Authorization': 'Bearer $terminalToken',
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
      });
    if (body != null) req.body = jsonEncode(body);
    final http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 20)));
    } catch (_) {
      throw PlayException(tr('The till could not reach the back office.'));
    }
    Map<String, dynamic> j = {};
    try {
      final d = res.body.isEmpty ? null : jsonDecode(res.body);
      if (d is Map<String, dynamic>) j = d;
    } catch (_) {}
    if (res.statusCode >= 400) {
      throw PlayException((j['error'] as String?) ?? tr('The back office answered {0}.', [res.statusCode]), status: res.statusCode);
    }
    return j;
  }

  Future<Map<String, dynamic>> status() => _send('GET', '/status');
  Future<Map<String, dynamic>> get(String path) => _send('GET', path);
  Future<Map<String, dynamic>> action(String action, [Map<String, Object?> body = const {}]) => _send('PUT', '/spotify/$action', body);
  Future<Map<String, dynamic>> queue(String uri) => _send('POST', '/spotify/queue', {'uri': uri});
  Future<Map<String, dynamic>> link() => _send('POST', '/link', const {});
  Future<Map<String, dynamic>> soloist() => _send('GET', '/soloist');

  /// Connect with Spotify on this till (owner, 2026-12-20: "connect natively
  /// from everywhere"): Spotify's own sign-in page in the till's browser,
  /// answering this till on http://127.0.0.1:8888/spotify/callback (registered
  /// in the Spotify app), the way desktop apps sign in. No code, no QR.
  Future<Map<String, dynamic>> connectSpotifyHere() async {
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8888);
    } catch (_) {
      throw PlayException(tr('Another program on this till is using port 8888. Close it and try again.'));
    }
    try {
      final r = await _send('POST', '/spotify/connect', const {'via': 'local'});
      if (!await launchUrl(Uri.parse(r['url'] as String), mode: LaunchMode.externalApplication)) {
        throw PlayException(tr('The till could not open a browser for Spotify\'s sign-in.'));
      }
      final req = await server.firstWhere((q) => q.uri.path == '/spotify/callback').timeout(const Duration(minutes: 5));
      final q = req.uri.queryParameters;
      final ok = q['code'] != null;
      req.response
        ..headers.contentType = ContentType.html
        ..write('<!doctype html><meta charset="utf-8"><title>Vesopa Play</title>'
            '<body style="font-family:system-ui;background:#0B0E0A;color:#F2EFE6;display:grid;place-items:center;height:90vh">'
            '<div style="text-align:center"><h2 style="color:${ok ? '#A5C715' : '#ff8a7a'}">${ok ? 'Spotify connected' : 'Spotify was not connected'}</h2>'
            '<p>You can close this window and go back to the till.</p></div>');
      await req.response.close();
      if (!ok) throw PlayException(q['error'] == 'access_denied' ? tr('Spotify sign-in was cancelled.') : tr('Spotify did not connect.'));
      return _send('POST', '/spotify/finish', {'code': q['code'], 'state': q['state']});
    } on TimeoutException {
      throw PlayException(tr('Spotify sign-in timed out. Try again.'));
    } finally {
      await server.close(force: true);
    }
  }
}

final playApiProvider = Provider<PlayApi>(
  (ref) => PlayApi(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// Whether the venue has Vesopa Play on and a service connected: the
/// Functions key shows only then. A back office without Play reads as off.
final playStatusProvider = FutureProvider<Map<String, dynamic>?>((ref) async {
  try {
    return await ref.watch(playApiProvider).status();
  } catch (_) {
    return null;
  }
});

// ---------------------------------------------------------------------------
// Spotify Soloist: the till as a speaker (Windows only)
// ---------------------------------------------------------------------------

/// What the till's own Soloist is doing, for the Play page.
class SoloistState {
  const SoloistState({this.phase = 'off', this.message, this.loggedIn = false, this.playback});
  final String phase; // off | downloading | starting | running | error
  final String? message;
  final bool loggedIn;
  final Map<String, dynamic>? playback;
  SoloistState copyWith({String? phase, String? message, bool? loggedIn, Map<String, dynamic>? playback}) => SoloistState(
      phase: phase ?? this.phase, message: message ?? this.message, loggedIn: loggedIn ?? this.loggedIn, playback: playback ?? this.playback);
}

class SoloistHost extends Notifier<SoloistState> {
  static const _download = 'https://soloist-builds.spotifycdn.com/soloist_release_windows_x86_64.zip';
  Process? _proc;
  WebSocketChannel? _ws;
  bool _wanted = false;
  int _failures = 0;

  @override
  SoloistState build() {
    ref.onDispose(stop);
    return const SoloistState();
  }

  static bool get supported => Platform.isWindows;

  Future<Directory> _home() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}soloist');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  Future<File?> _findExe(Directory home) async {
    final bin = Directory('${home.path}${Platform.pathSeparator}bin');
    if (!bin.existsSync()) return null;
    await for (final f in bin.list(recursive: true)) {
      if (f is File && f.path.toLowerCase().endsWith('soloist.exe')) return f;
    }
    return null;
  }

  /// Fetch Spotify Soloist from Spotify and unpack it (Windows' own tar reads zip).
  Future<File> _install(Directory home) async {
    state = state.copyWith(phase: 'downloading', message: tr('Getting Spotify Soloist from Spotify…'));
    final zip = File('${home.path}${Platform.pathSeparator}soloist.zip');
    final res = await http.get(Uri.parse(_download)).timeout(const Duration(minutes: 5));
    if (res.statusCode != 200) throw PlayException(tr('Spotify did not send Soloist ({0}).', [res.statusCode]));
    await zip.writeAsBytes(res.bodyBytes, flush: true);
    final bin = Directory('${home.path}${Platform.pathSeparator}bin');
    if (bin.existsSync()) bin.deleteSync(recursive: true);
    bin.createSync(recursive: true);
    final r = await Process.run('tar', ['-xf', zip.path, '-C', bin.path]);
    zip.deleteSync();
    if (r.exitCode != 0) throw PlayException(tr('Spotify Soloist could not be unpacked: {0}', [r.stderr]));
    final exe = await _findExe(home);
    if (exe == null) throw PlayException(tr('Spotify Soloist was not in the download.'));
    return exe;
  }

  /// Start (or keep) the till's speaker, named [deviceName] in Spotify.
  Future<void> start(PlayApi api, String deviceName) async {
    if (!supported) return;
    _wanted = true;
    if (_proc != null) return;
    try {
      final s = await api.soloist();
      final key = s['key'] as String?;
      if (key == null || key.isEmpty) {
        state = SoloistState(phase: 'error', message: tr('No Spotify Soloist key yet. An admin pastes it in the back office, under Vesopa Play (Music).'));
        return;
      }
      final home = await _home();
      final exe = await _findExe(home) ?? await _install(home);
      final data = Directory('${home.path}${Platform.pathSeparator}data')..createSync(recursive: true);
      state = state.copyWith(phase: 'starting', message: tr('Starting the till speaker…'));
      final proc = await Process.start(exe.path, ['-n', deviceName, '-k', key, '-D', data.path, '--ws', '127.0.0.1:0'],
          workingDirectory: exe.parent.path);
      _proc = proc;
      proc.stdout.drain<void>();
      proc.stderr.drain<void>();
      unawaited(proc.exitCode.then((code) => _exited(code, api, deviceName, home)));
      unawaited(_connect(data));
    } catch (e) {
      state = SoloistState(phase: 'error', message: '$e');
    }
  }

  Future<void> _exited(int code, PlayApi api, String deviceName, Directory home) async {
    _proc = null;
    _ws?.sink.close();
    _ws = null;
    if (!_wanted) {
      state = const SoloistState();
      return;
    }
    if (code == 10) {
      // The build reached its 90 days: fetch the current one.
      final bin = Directory('${home.path}${Platform.pathSeparator}bin');
      if (bin.existsSync()) bin.deleteSync(recursive: true);
      state = state.copyWith(phase: 'downloading', message: tr('Spotify Soloist expired: getting the new build…'));
      return start(api, deviceName);
    }
    _failures++;
    state = SoloistState(phase: 'error', message: tr('The till speaker stopped (code {0}). Trying again…', [code]));
    await Future<void>.delayed(Duration(seconds: (_failures * 10).clamp(10, 120)));
    if (_wanted) return start(api, deviceName);
  }

  Future<void> _connect(Directory data) async {
    final portFile = File('${data.path}${Platform.pathSeparator}ws.port');
    for (var i = 0; i < 40 && _proc != null; i++) {
      if (portFile.existsSync()) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!portFile.existsSync()) return;
    final port = int.tryParse(portFile.readAsStringSync().trim());
    if (port == null) return;
    final ws = WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:$port'));
    _ws = ws;
    _failures = 0;
    state = state.copyWith(phase: 'running', message: tr('This till is a Spotify speaker.'));
    ws.stream.listen((raw) {
      Map<String, dynamic> m;
      try {
        m = Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
      } catch (_) {
        return;
      }
      switch (m['type']) {
        case 'auth_state':
          state = state.copyWith(loggedIn: m['logged_in'] == true,
              message: m['logged_in'] == true
                  ? tr('This till is a Spotify speaker.')
                  : tr('First time only: open Spotify on a phone on this Wi-Fi, tap the speaker icon and choose this till. Then it plays by itself.'));
        case 'playback_state':
          state = state.copyWith(playback: m);
        case 'error':
          state = state.copyWith(message: '${m['message']}');
      }
    }, onDone: () => _ws = null, onError: (_) => _ws = null);
    command('get_state');
  }

  /// A Soloist WebSocket command, e.g. command('play', {'uri': 'spotify:playlist:…'}).
  void command(String name, [Map<String, Object?> fields = const {}]) {
    _ws?.sink.add(jsonEncode({'type': 'command', 'command': name, ...fields}));
  }

  void stop() {
    _wanted = false;
    _ws?.sink.close();
    _ws = null;
    _proc?.kill();
    _proc = null;
    state = const SoloistState();
  }
}

final soloistHostProvider = NotifierProvider<SoloistHost, SoloistState>(SoloistHost.new);

/// The till's own Play setting: be a speaker or not, and its name in Spotify.
class TillSpeakerPrefs {
  static Future<File> _file() async => File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}vesopa_play.json');

  static Future<({bool on, String name})> read(String fallbackName) async {
    try {
      final j = jsonDecode(await (await _file()).readAsString()) as Map;
      return (on: j['speaker'] == true, name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : fallbackName);
    } catch (_) {
      return (on: false, name: fallbackName);
    }
  }

  static Future<void> write({required bool on, required String name}) async =>
      (await _file()).writeAsString(jsonEncode({'speaker': on, 'name': name}));
}
