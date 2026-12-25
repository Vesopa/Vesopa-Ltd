import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import 'drop_api.dart';
import 'local.dart';
import 'orders.dart';

/// Whether this phone or iPad lets the app notify.
enum PushPermission {
  /// No notifications here (a web preview, a test, no Google Play services).
  unsupported,

  /// Never asked: asking shows the system's own question.
  ask,
  granted,
  denied,
}

class PushState {
  const PushState({this.permission = PushPermission.unsupported, this.on = true, this.live = false, this.orders = const {}});

  final PushPermission permission;

  /// The person's own switch in the app, kept on this device. On until they
  /// turn it off; nothing is asked or sent until they say yes to the system.
  final bool on;

  /// iPhone and iPad: Live Activities are allowed (the Lock Screen tracker).
  final bool live;

  /// Unfinished orders the server was asked to watch for this device: true for
  /// one it does, so notifications will come; false for one it could not be
  /// told of yet. An order that was never asked about is not here.
  final Map<String, bool> orders;

  bool get supported => permission != PushPermission.unsupported;
  bool get working => on && permission == PushPermission.granted;

  @override
  bool operator ==(Object other) =>
      other is PushState && other.permission == permission && other.on == on && other.live == live && mapEquals(other.orders, orders);

  @override
  int get hashCode => Object.hash(permission, on, live, orders.length);
}

/// The native half (ios/Runner/PushBridge.swift, android PushBridge.kt).
final pushChannelProvider = Provider<MethodChannel>((_) => const MethodChannel('vesopa_drop/push'));

/// The address the server's notifications reach this device at.
typedef _Device = ({String kind, String token});

/// Everything an order's live card shows; two that are equal look the same.
typedef _Card = ({
  int number,
  String restaurant,
  bool delivery,
  String key,
  String headline,
  String detail,
  int stage,
  int stages,
  String state,
});

/// The app's end of the channel. No call here throws: a device without the
/// native half, or one that refuses, simply has no answer.
class _Native {
  _Native(this._channel) {
    _channel.setMethodCallHandler(_heard);
  }

  final MethodChannel _channel;

  late final _taps = StreamController<String>.broadcast(onListen: _launched);
  final _arrivals = StreamController<String>.broadcast();
  String? _lastArrival;

  Future<void> Function(_Device device)? onToken;
  Future<void> Function(String order, String? token)? onCardToken;

  Stream<String> get taps => _taps.stream;
  Stream<String> get arrivals => _arrivals.stream;

  void dispose() {
    _channel.setMethodCallHandler(null);
    _taps.close();
    _arrivals.close();
  }

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (_) {
      return null;
    }
  }

  Future<({PushPermission permission, bool live})> status() async {
    final m = await _call<Map<Object?, Object?>>('status');
    return (permission: PushPermission.values.asNameMap()[m?['permission']] ?? PushPermission.unsupported, live: m?['live'] == true);
  }

  Future<bool> ask() async => await _call<bool>('ask') ?? false;

  /// Given up on after a while: with no internet the system may never answer.
  /// If it does later, it arrives as a replaced token.
  Future<_Device?> token() =>
      _call<Map<Object?, Object?>>('token').then(_device).timeout(const Duration(seconds: 30), onTimeout: () => null);

  Future<void> settings() => _call<void>('settings');

  /// True when a card shows it, false when none does, null when it failed.
  Future<bool?> live(String order, _Card c) => _call<bool>('live', {
    'order': order,
    'number': c.number,
    'restaurant': c.restaurant,
    'delivery': c.delivery,
    'key': c.key,
    'headline': c.headline,
    'detail': c.detail,
    'stage': c.stage,
    'stages': c.stages,
    'state': c.state,
  });

  Future<void> stopLive() => _call<void>('live.stop');

  Future<void> forget() => _call<void>('forget');

  /// Somebody is ready to open orders: the tap that launched the app, if one
  /// did. Asking also tells the native half to send later taps straight here.
  Future<void> _launched() async => _tapped(await _call<String>('opened'));

  /// Tokens are answered only once the server has them: iOS may be about to put
  /// the app to sleep, and waits for that answer (PushBridge.swift, `tell`).
  Future<void> _heard(MethodCall call) async {
    final a = call.arguments;
    switch (call.method) {
      case 'open':
        _tapped(a);
      case 'arrived':
        _arrived(a);
      case 'token':
        final d = _device(a);
        if (d != null) await onToken?.call(d);
      case 'live.token':
        if (a case {'order': final String order, 'token': final String? token}) await onCardToken?.call(order, token);
    }
  }

  static _Device? _device(Object? a) => switch (a) {
    {'kind': final String kind, 'token': final String token} when kind.isNotEmpty && token.isNotEmpty => (kind: kind, token: token),
    _ => null,
  };

  /// Only something that looks like an order's id is ever opened: a
  /// notification or a link must not be able to name anything else.
  static final _id = RegExp(r'^[A-Za-z0-9]{16,64}$');

  void _tapped(Object? order) {
    if (_taps.isClosed || order is! String || !_id.hasMatch(order)) return;
    _taps.add(order);
    // Its page may be open already, as it was before the phone was put away.
    _arrived(order);
  }

  void _arrived(Object? order) {
    if (_arrivals.isClosed || order is! String || order.isEmpty) return;
    // A provider tells its listeners only of a change, and two notifications
    // about one order are the same id twice: an empty one goes in between.
    if (order == _lastArrival) _arrivals.add('');
    _lastArrival = order;
    _arrivals.add(order);
  }
}

final _nativeProvider = Provider<_Native>((ref) {
  final native = _Native(ref.watch(pushChannelProvider));
  ref.onDispose(native.dispose);
  return native;
});

/// Live order notifications, the app's half (server: drop_push.js).
///
/// A device follows an ORDER, never an account, so guests get the same, and
/// signing out or deleting the account leaves an order on its way followed.
///
/// Two things can tell the person where an order is: the system's
/// notifications, sent by the server to a device that watches the order, and
/// the live card (a Live Activity on iPhone and iPad, an ongoing notification
/// on Android). Only the server can move a card once the app is closed, so an
/// order gets one only when the server watches it for this device. Without
/// permission, or while the server cannot be told, there is none: it would
/// stand on the Lock Screen and go on saying "Sent to the restaurant" when the
/// food is ready.
class PushNotifier extends AsyncNotifier<PushState> {
  static const _switchKey = 'drop_push_on';

  /// The last token given to the server, so that turning the switch off can
  /// take it back even when the system no longer gives it to us.
  static const _tokenKey = 'drop_push_token';

  static const _path = '/api/public/drop/push';

  /// An order nobody closed (never marked collected, say) is not followed for
  /// ever: opening an old one must not put a card on the Lock Screen.
  static const _recent = Duration(hours: 12);

  late _Native _native;
  late ApiClient _api;

  /// What [state] holds, readable after an await even if the app is closing.
  PushState? _now;
  int _looks = 0;

  _Device? _device;

  /// Unfinished orders looked at since the app started.
  final _followed = <String>{};

  /// Finished: nothing more to register or tell the server.
  final _ended = <String>{};

  /// Finished and the card told so: nothing more to do at all.
  final _over = <String>{};

  /// Order -> the token it is watched with on the server.
  final _watched = <String, String>{};
  final _watching = <String, Future<void>>{};

  /// Orders the server was asked to watch, whatever came of it.
  final _asked = <String>{};

  /// Order -> the step it was at when the server began to watch it, for the
  /// look that was waiting for that to compare with.
  final _began = <String, String>{};

  /// Order -> how often telling the server failed in a row, and the looks to
  /// let pass before the next try: none, then 1, 3, 7, up to about 5 minutes.
  /// A whole mobile network can share the connection the server counts by.
  final _failed = <String, ({int times, int pass})>{};

  final _shown = <String, _Card>{};
  Future<void> _cards = Future.value();

  /// Order -> its card's own token, null once closed; and the one the server has.
  final _cardTokens = <String, String?>{};
  final _cardTold = <String, String?>{};

  /// Turning off: here, and then on the server.
  Future<void> _turningOff = Future.value();
  Future<void> _takingBack = Future.value();
  int _turnedOff = 0;

  bool get _on => _now?.on ?? false;
  bool get _working => _now?.working ?? false;

  @override
  Future<PushState> build() async {
    final native = _native = ref.watch(_nativeProvider)
      ..onToken = _tokenReplaced
      ..onCardToken = _cardToken;
    _api = ref.watch(apiClientProvider);
    ref.onDispose(
      () => native
        ..onToken = null
        ..onCardToken = null,
    );
    final on = await _readSwitch();
    final seen = await native.status();
    // Turned off with no internet: the server still has to be told.
    if (!on) unawaited(_takeBack(await _savedToken()));
    final now = _now = PushState(permission: seen.permission, on: on, live: seen.live);
    // An order from before the app was closed: telling the server may not have
    // got through then, or the system may have changed the token since.
    if (now.working) unawaited(_watchRecent());
    return now;
  }

  /// The orders whose notification or live card the person taps, starting with
  /// the one that launched the app. To be listened to once there is a page on
  /// screen to open them over.
  Stream<String> get taps => ref.read(_nativeProvider).taps;

  /// Turn order notifications on: asks the system if it never has. False when
  /// the answer was no (then only the system's Settings can change it).
  Future<bool> turnOn() async {
    if (!await _ready() || !_now!.supported) return false;
    _failed.clear();
    await _switch(true);
    _looks++; // a look already on its way is older than this answer
    var seen = await _native.status();
    var permission = seen.permission;
    if (permission == PushPermission.ask) {
      final yes = await _native.ask();
      seen = await _native.status();
      permission = yes ? PushPermission.granted : seen.permission;
    }
    _looks++;
    _set(permission: permission, live: seen.live);
    // Not waited for: the switch should not hang on the internet.
    if (_working) unawaited(_watchRecent());
    return permission == PushPermission.granted;
  }

  /// Off here before it returns; the server is told as soon as it can be.
  Future<void> turnOff() => _turningOff = _turnOff();

  Future<void> _turnOff() async {
    if (!await _ready()) return;
    _turnedOff++;
    await _switch(false);
    _watched.clear();
    _asked.clear();
    _followed.clear();
    _cardTokens.clear();
    _cardTold.clear();
    _set();
    // After any card still being drawn, so none is left behind.
    final cleared = _cards = _cards.then((_) async {
      await _native.stopLive();
      _shown.clear();
    });
    // None kept: no order was ever followed, and the server has nothing.
    unawaited(_takeBack(await _savedToken() ?? _device?.token));
    _device = null;
    await cleared;
    await _native.forget();
  }

  Future<void> openSettings() => ref.read(_nativeProvider).settings();

  /// Look again (the person may just have been in Settings).
  Future<void> refresh() async {
    if (!await _ready()) return;
    final look = ++_looks;
    final seen = await _native.status();
    if (look != _looks) return;
    final worked = _working;
    _set(permission: seen.permission, live: seen.live);
    // Also when the server could not be told of one, whose page may be closed.
    if (_working && (!worked || _failed.isNotEmpty)) await _watchRecent();
    if (_on) return;
    // Turned off with no internet, and the app never closed since: the server
    // is still to be told. Once it is, no token is kept and this does nothing.
    final token = await _savedToken();
    if (!_on) unawaited(_takeBack(token));
  }

  /// Called with every fresh look at an order: follows it on the server once,
  /// and starts, moves or ends its live card. Never throws, never asks.
  Future<void> follow(TrackedOrder order) async {
    final id = order.publicId;
    if (id.isEmpty || !await _ready() || !_on || !_now!.supported) return;
    if (order.finished) {
      _ended.add(id);
      _followed.remove(id);
      _failed.remove(id);
      _set();
      await _card(order);
      return;
    }
    final placed = order.placedAt;
    if (placed != null && DateTime.now().difference(placed) > _recent) return;
    _followed.add(id);
    _began.remove(id);
    final watching = _watch(id);
    // A new card waits for the server's yes; one that is there does not have to.
    if (!_shown.containsKey(id)) await watching;
    if (!_ended.contains(id) && (_shown.containsKey(id) || _watched.containsKey(id))) await _card(order);
    await watching;
    // The first time, getting this far can take seconds, and many restaurants
    // accept by themselves in less. The server counts what it had by then as
    // told, so nothing else would say so: the open page looks again at once.
    final began = _began.remove(id);
    if (began != null && began != order.stageKey) _native._arrived(id);
  }

  /// False when the app is closing.
  Future<bool> _ready() async {
    try {
      await future;
      return _now != null && ref.mounted;
    } catch (_) {
      return false;
    }
  }

  /// Tells the screens what changed, and which orders are watched by now.
  void _set({PushPermission? permission, bool? on, bool? live}) {
    final was = _now!;
    final now = PushState(
      permission: permission ?? was.permission,
      on: on ?? was.on,
      live: live ?? was.live,
      orders: {
        for (final id in _asked)
          if (!_ended.contains(id)) id: _device != null && _watched[id] == _device!.token,
      },
    );
    _now = now;
    if (ref.mounted) state = AsyncData(now);
  }

  Future<void> _switch(bool on) async {
    _set(on: on);
    try {
      await (await SharedPreferences.getInstance()).setBool(_switchKey, on);
    } catch (_) {}
  }

  Future<bool> _readSwitch() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_switchKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  // ---- The server's half -------------------------------------------------

  /// Orders placed from this device lately and any looked at since the app
  /// started. The server says which are finished, and keeps nothing for them.
  Future<void> _watchRecent() async {
    final since = DateTime.now().subtract(_recent);
    final mine = await _mine();
    for (final id in {
      ..._followed,
      for (final o in mine)
        if (o.publicId.isNotEmpty && o.placedAt.isAfter(since)) o.publicId,
    }) {
      // One on its way may still carry the token before this one.
      await _watching[id];
      await _watch(id);
    }
  }

  Future<List<MyOrder>> _mine() async {
    try {
      return await ref.read(myOrdersProvider.future);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _watch(String id) => _watching[id] ??= _register(id).whenComplete(() {
    _watching.remove(id);
    // Not while nothing may be sent: then the server was not asked at all.
    if (_working) _asked.add(id);
    _set();
  });

  /// Once per order and token. What fails is tried again on a later look.
  Future<void> _register(String id) async {
    // Turned off and on again: the server is told in that order too.
    await _turningOff;
    await _takingBack;
    if (!_working || _ended.contains(id)) return;
    if (_failed[id] case final f? when f.pass > 0) {
      _failed[id] = (times: f.times, pass: f.pass - 1);
      return;
    }
    final turnedOff = _turnedOff;
    if (_device == null) {
      final given = await _native.token();
      _device ??= given; // a new one may have come by itself meanwhile
    }
    final device = _device;
    if (device == null || !_working || turnedOff != _turnedOff) return;
    if (_watched[id] != device.token) {
      final before = await _saveToken(device.token);
      try {
        final answer = await _api.post('$_path/watch', body: {'kind': device.kind, 'token': device.token, 'order': id});
        if (answer['key'] case final String key) _began[id] = key;
        if (answer['finished'] == true) {
          _ended.add(id);
          _failed.remove(id);
          return;
        }
      } catch (_) {
        return _failedOnce(id);
      } finally {
        // The token before this one is dead; its orders need not wait for the
        // server to find that out.
        if (before != null) unawaited(_post('off', {'token': before}));
      }
      if (turnedOff != _turnedOff) {
        // Turned off while this was on its way, and it may have arrived last:
        // taken back. On again by now: that watches it anew by itself.
        if (!_on) await _takeBack(device.token);
        return;
      }
      _watched[id] = device.token;
      _cardTold.remove(id);
    }
    // A card from before the app was closed says its token at the start, before
    // the order is watched again.
    while (_working && _watched[id] == device.token && _cardTokens.containsKey(id)) {
      final token = _cardTokens[id];
      if (_cardTold.containsKey(id) && _cardTold[id] == token) break;
      final status = await _post('live', {'token': device.token, 'order': id, 'live_token': token});
      if (status == 404) _watched.remove(id); // not watched after all: from the start again
      if (status != 200) return _failedOnce(id);
      _cardTold[id] = token;
    }
    _failed.remove(id);
  }

  void _failedOnce(String id) {
    final times = math.min((_failed[id]?.times ?? 0) + 1, 6);
    _failed[id] = (times: times, pass: (1 << (times - 1)) - 1);
  }

  /// 200, or what the server said instead (0: no answer).
  Future<int> _post(String what, Map<String, dynamic> body) async {
    try {
      await _api.post('$_path/$what', body: body);
      return 200;
    } on ApiException catch (e) {
      return e.status;
    } catch (_) {
      return 0;
    }
  }

  /// Every order of this device off the server. If that does not get through,
  /// the token stays kept and it is tried again when the app next starts or
  /// comes back to the front.
  Future<void> _takeBack(String? token) => _takingBack = _takingBack.then((_) => _forgetUs(token));

  Future<void> _forgetUs(String? token) async {
    if (token == null || await _post('off', {'token': token}) != 200 || _on) return;
    try {
      await (await SharedPreferences.getInstance()).remove(_tokenKey);
    } catch (_) {}
  }

  Future<String?> _savedToken() async {
    try {
      return (await SharedPreferences.getInstance()).getString(_tokenKey);
    } catch (_) {
      return null;
    }
  }

  /// Keeps the token about to be given to the server; answers the one before
  /// it, when that was another.
  Future<String?> _saveToken(String token) async {
    final before = await _savedToken();
    if (before == token) return null;
    try {
      await (await SharedPreferences.getInstance()).setString(_tokenKey, token);
    } catch (_) {}
    return before;
  }

  Future<void> _tokenReplaced(_Device device) async {
    if (!await _ready() || !_working || device == _device) return;
    _device = device;
    _failed.clear();
    await _watchRecent();
  }

  // ---- The live card -----------------------------------------------------

  /// One at a time, in the order they were asked for.
  Future<void> _card(TrackedOrder order) => _cards = _cards.then((_) => _move(order));

  Future<void> _move(TrackedOrder o) async {
    final id = o.publicId;
    if (!_on || _over.contains(id)) return;
    final last = _shown[id];
    final name = o.venueName ?? await _nameOf(id);
    final card = (
      number: o.number,
      restaurant: name ?? 'The restaurant',
      delivery: o.isDelivery,
      key: o.stageKey,
      headline: o.headline,
      detail: o.detailAt(name),
      // Refused or cancelled: the bar stays where the person last saw it,
      // unless the order's own times say it got further since.
      stage: o.stopped && last != null && (o.stage < 2 || last.stage > o.stage) ? last.stage : o.stage,
      stages: o.stages,
      state: o.liveState,
    );
    if (card == last) return;
    final showing = await _native.live(id, card);
    // Null is a failure: the next look tries again, and so it does while the
    // device shows no card: not allowed yet, or closed by the person, which the
    // native half remembers and leaves closed.
    if (showing == null) return;
    if (o.finished) {
      _over.add(id);
      _shown.remove(id);
    } else if (showing) {
      _shown[id] = card;
    }
  }

  /// The restaurant's name as the order was placed with it.
  Future<String?> _nameOf(String id) async {
    for (final o in await _mine()) {
      if (o.publicId == id && o.restaurant.isNotEmpty) return o.restaurant;
    }
    return null;
  }

  Future<void> _cardToken(String order, String? token) async {
    if (!await _ready() || !_on || _ended.contains(order)) return;
    // Gone, by the person or for its age: the next look asks for it again, and
    // the native half knows which it was.
    if (token == null) _shown.remove(order);
    _cardTokens[order] = token;
    await _watch(order);
  }
}

final pushProvider = AsyncNotifierProvider<PushNotifier, PushState>(PushNotifier.new);

/// An order's public id each time a notification about it arrives while the
/// app is open, or is tapped, so its page can look again at once. An empty id
/// means nothing: it only keeps two about the same order apart.
final pushArrivalsProvider = StreamProvider<String>((ref) => ref.watch(_nativeProvider).arrivals);
