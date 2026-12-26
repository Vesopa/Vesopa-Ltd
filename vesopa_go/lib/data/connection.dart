/// Whether the back office can be reached, said the calm way its own pages say
/// it (vesopa_server public/v2.js, "Connection"): slow, reconnecting, offline,
/// back. Watched from the app's own requests, so nothing extra runs while all
/// is well; lib/ui/connection_bar.dart draws it.
///
///   slow          a request took over 4 seconds; selling goes on
///   reconnecting  the back office does not answer (no reply, 502, 503, 504)
///   offline       this device has no network at all
///   back          it answers again: what was on screen is read again
///
/// Nothing is said too early. A phone's network needs a moment after sleep, so
/// what fails as the app comes to the front is asked again quietly first; and
/// one lost request at any other time is only believed when /health fails too.
library;

import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'session.dart' show apiProvider;

enum Line { ok, slow, reconnecting, offline, back }

@immutable
class Connection {
  const Connection({this.line = Line.ok, this.backs = 0, this.reads = 0, this.sent = 0, this.nudges = 0});
  final Line line;

  /// How often it has come back: the menu, the bills and the rest are read again.
  final int backs;

  /// How often a page that got no answer asks again by itself ([whenBack]): each
  /// time it comes back, and for one request lost while it never went.
  final int reads;

  /// Sales that had waited and have gone, said while it is [Line.back].
  final int sent;

  /// Touches turned away while it was down: the bar answers each one.
  final int nudges;

  bool get down => line == Line.reconnecting || line == Line.offline;

  Connection _now(Line line, {int? backs, int? reads, int sent = 0, int nudges = 0}) =>
      Connection(line: line, backs: backs ?? this.backs, reads: reads ?? this.reads, sent: sent, nudges: nudges);
}

final connectionProvider = NotifierProvider<GoConnection, Connection>(GoConnection.new);

/// For a page that says "Try again" only because nothing could be reached:
/// called in its build, [again] runs by itself each time the connection is
/// back, and once more when a request was lost and the next one is answered.
void whenBack(WidgetRef ref, VoidCallback again) =>
    ref.listen(connectionProvider.select((c) => c.reads), (_, _) => again());

/// No answer, or only from the server in front of the back office while that
/// restarts: the connection, not something the back office said.
bool unreached(int status) => status == 0 || (status >= 502 && status <= 504);

/// No network on this device at all: Vesopa's name could not be looked up, or
/// there is nothing to send it over (the codes are iOS's, then Android's).
bool noNetwork(Object? why) =>
    why is SocketException &&
    (why.message.contains('Failed host lookup') || const {50, 51, 65, 100, 101, 113}.contains(why.osError?.errorCode));

class GoConnection extends Notifier<Connection> {
  static const slowAfter = Duration(seconds: 4);
  static const _slowFor = Duration(milliseconds: 3500);
  static const _slowAgain = Duration(minutes: 1);
  static const _backFor = Duration(seconds: 2);
  static const _lostAgain = Duration(seconds: 30);

  /// While it is down, how often it is asked, and how long an answer may take.
  static const _every = Duration(seconds: 3);
  static const _wait = Duration(seconds: 5);

  /// Coming to the front: the quiet tries, and when to say so all the same,
  /// for a network that takes a request and never answers it.
  static const _quiet = [Duration(milliseconds: 500), Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 3)];
  static const _late = Duration(seconds: 7);

  late TapApi _api;
  Timer? _next;
  Timer? _limit;
  Timer? _hide;
  Timer? _slowRest;
  Timer? _lostRest;
  bool _away = false;
  bool _asking = false;

  /// Something else was answered while /health was being asked.
  bool _meanwhile = false;

  /// Just opened, or just come to the front, and nothing has answered yet.
  bool _waking = true;
  int _tries = 0;

  /// Something failed that no bar told of: read again all the same, once it answers.
  bool _again = false;

  /// A request was lost out of sight, or by itself while the rest is answered:
  /// the page that asked may stand there with its "Try again".
  bool _lost = false;

  /// What the last failure was.
  Line _how = Line.reconnecting;

  @override
  Connection build() {
    _api = ref.watch(apiProvider)..onEnd = heard;
    ref.onDispose(() {
      for (final t in [_next, _limit, _hide, _slowRest, _lostRest]) {
        t?.cancel();
      }
    });
    return const Connection();
  }

  /// How a request went, from TapApi: status 0 for no answer, and [why].
  void heard(String path, int status, Duration took, [Object? why]) {
    // Signed out, or not signed in yet: those pages say it themselves.
    if (!ref.mounted || _api.token == null) return;
    if (unreached(status)) _how = noNetwork(why) ? Line.offline : Line.reconnecting;
    if (path == '/health') return; // [_ask] reads its own answer
    if (unreached(status)) {
      if (_waking && !_away) {
        _again = true;
      } else {
        _lost = true;
      }
      if (_away || state.down || _asking || (_next?.isActive ?? false)) return;
      if (_waking) _limit ??= Timer(_late, _fell);
      unawaited(_ask());
      return;
    }
    if (_away) return;
    _meanwhile = true;
    _answered();
    // Sent only if it was taken: a new one, or one it already had.
    if (path == '/till/orders' && state.line == Line.back && (status < 300 || status == 409)) {
      state = state._now(Line.back, sent: state.sent + 1);
      _hideAfter(_backFor);
    }
    if (took >= slowAfter && state.line == Line.ok && _slowRest == null) {
      _restSlow(_slowAgain);
      _say(Line.slow);
      _hideAfter(_slowFor);
    }
  }

  /// The app is out of sight: nothing is asked, and what fails there says nothing.
  void away() {
    _away = true;
    _next?.cancel();
    _limit?.cancel();
    _limit = null;
  }

  /// Back in front: asked at once, and nothing said for the first seconds.
  void front() {
    if (!_away) return;
    _away = false;
    _waking = true;
    _tries = 0;
    if (state.down) _again = true;
    _say(Line.ok);
    _lostRest?.cancel();
    _lostRest = null;
    // A request the phone slept through was not a slow one.
    if (_slowRest == null) _restSlow(const Duration(seconds: 20));
    if (_api.token == null) return;
    _limit?.cancel();
    _limit = Timer(_late, _fell);
    unawaited(_ask());
  }

  /// A touch that would have changed something was turned away.
  void nudge() {
    if (state.down) state = state._now(state.line, nudges: state.nudges + 1);
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    _meanwhile = false;
    var answered = false;
    try {
      await _api.getJson('/health').timeout(_wait);
      answered = true;
    } on TapApiError catch (e) {
      answered = !unreached(e.status);
    } on TimeoutException {
      _how = Line.reconnecting;
    } catch (_) {}
    _asking = false;
    if (!ref.mounted || _away) return;
    if (_api.token == null) return _say(Line.ok); // signed out meanwhile
    answered || _meanwhile ? _answered() : _missed();
  }

  void _missed() {
    if (state.down) {
      _say(_how);
      _askIn(_every);
    } else if (_waking && _tries < _quiet.length) {
      _again = true;
      _askIn(_quiet[_tries++]);
    } else {
      _fell();
    }
  }

  void _fell() {
    _limit?.cancel();
    _limit = null;
    _waking = false;
    _hide?.cancel();
    if (_api.token == null) return;
    _say(_how);
    _askIn(_every);
  }

  void _answered() {
    _next?.cancel();
    _limit?.cancel();
    _limit = null;
    final wasDown = state.down;
    final again = wasDown || _again;
    _waking = _again = false;
    if (!again) return _readLost();
    _lost = false;
    state = state._now(wasDown ? Line.back : state.line, backs: state.backs + 1, reads: state.reads + 1);
    if (wasDown) _hideAfter(_backFor);
  }

  /// Not over and over, for something that is never answered.
  void _readLost() {
    if (!_lost || _away || state.down || _lostRest != null) return;
    _lost = false;
    state = state._now(state.line, reads: state.reads + 1, sent: state.sent);
    _lostRest = Timer(_lostAgain, () {
      _lostRest = null;
      _readLost();
    });
  }

  void _say(Line line) {
    if (line != state.line) state = state._now(line);
  }

  void _askIn(Duration wait) {
    _next?.cancel();
    _next = Timer(wait, () => unawaited(_ask()));
  }

  void _hideAfter(Duration time) {
    _hide?.cancel();
    _hide = Timer(time, () => _say(Line.ok));
  }

  void _restSlow(Duration time) {
    _slowRest?.cancel();
    _slowRest = Timer(time, () => _slowRest = null);
  }
}
