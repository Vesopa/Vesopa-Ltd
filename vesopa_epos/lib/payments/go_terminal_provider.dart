/// Card payments on a Vesopa Go card terminal (2026-11-16).
///
/// The owner: a phone running Vesopa Go "to use as only Terminal, can be
/// connected from other till". This is the till's half: it sends the amount to
/// the phone the venue chose in Settings, the customer taps on the phone, and
/// the phone says how it went. The phone takes the card through the venue's
/// own gateway exactly as a tap on it always has; this till records the
/// tender. The wire is vesopa_server src/go_terminal.js.
///
/// It reuses the card screen and the checks built for Teya and Barclaycard
/// ([CloudStatusCard]): a status that can be looked up on the Vesopa server, a
/// cancel the clerk can ask for, and "not confirmed" when nobody can say.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../data/lan/lan_link.dart' show LanUnavailable;
import '../data/lan/lan_service.dart';
import '../data/terminal_identity.dart';
import '../main.dart';
import 'payment_provider.dart';
import 'teya_provider.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// The prefix such a payment's reference carries in the till's records.
const goTerminalRefPrefix = 'goterm:';

bool isGoTerminalReference(String? ref) => ref != null && ref.startsWith(goTerminalRefPrefix);

/// The card terminal this till sends its card payments to.
class GoTerminalChoice {
  const GoTerminalChoice(this.deviceId, this.name);
  final String deviceId;
  final String name;
}

const _idKey = 'go_card_terminal_id';
const _nameKey = 'go_card_terminal_name';

/// Which card terminal this till uses. The back office decides (2026-12-15,
/// Devices › Vesopa Go devices › Card terminals); the till's own Settings
/// writes the same pairing. The copy on this till is only for when the
/// server cannot be reached.
class GoTerminalChoiceController extends AsyncNotifier<GoTerminalChoice?> {
  @override
  Future<GoTerminalChoice?> build() async {
    final local = await _local();
    final fromServer = await _fromServer();
    if (fromServer == null) return local;
    final choice = fromServer.$1;
    await _keep(choice);
    return choice;
  }

  Future<GoTerminalChoice?> _local() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_idKey);
    if (id == null || id.isEmpty) return null;
    return GoTerminalChoice(id, prefs.getString(_nameKey) ?? 'Card terminal');
  }

  Future<void> _keep(GoTerminalChoice? choice) async {
    final prefs = await SharedPreferences.getInstance();
    if (choice == null) {
      await prefs.remove(_idKey);
      await prefs.remove(_nameKey);
    } else {
      await prefs.setString(_idKey, choice.deviceId);
      await prefs.setString(_nameKey, choice.name);
    }
  }

  /// The back office's answer, or null when it could not be asked (offline,
  /// not signed in). A record of `null` means "no terminal for this till".
  Future<(GoTerminalChoice?,)?> _fromServer() async {
    try {
      final token = ref.read(sessionProvider).terminalToken;
      if (token == null || token.isEmpty) return null;
      final till = await terminalDeviceId();
      final res = await http
          .get(Uri.parse('${ref.read(apiBaseProvider)}/api/go/terminal/links'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final links = (jsonDecode(res.body) as Map<String, dynamic>)['links'] as List? ?? const [];
      for (final l in links) {
        final m = Map<String, dynamic>.from(l as Map);
        final tills = (m['tills'] as List? ?? const []).map((e) => '$e');
        if (m['mode'] != 'standalone' && tills.contains(till)) {
          return (GoTerminalChoice('${m['device_id']}', '${m['name'] ?? 'Card terminal'}'),);
        }
      }
      return (null,);
    } catch (_) {
      return null;
    }
  }

  /// Ask the back office again (Settings opened, a `go-terminal.links` push).
  Future<void> refresh() async {
    final fromServer = await _fromServer();
    if (fromServer == null) return;
    await _keep(fromServer.$1);
    state = AsyncData(fromServer.$1);
  }

  /// This till's Settings: use [choice] (or none). Saved in the back office
  /// too, so both show the same; kept here if the server cannot be reached.
  Future<void> set(GoTerminalChoice? choice) async {
    final before = state.value;
    state = AsyncData(choice);
    await _keep(choice);
    try {
      final token = ref.read(sessionProvider).terminalToken;
      if (token == null || token.isEmpty) return;
      final till = await terminalDeviceId();
      final device = choice?.deviceId ?? before?.deviceId;
      if (device == null) return;
      await http
          .put(
            Uri.parse('${ref.read(apiBaseProvider)}/api/go/terminal/links/${Uri.encodeComponent(device)}/till'),
            headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
            body: jsonEncode({'till_id': till, 'use': choice != null}),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      // Offline: this till still uses it; the back office catches up next time.
    }
  }
}

final goTerminalChoiceProvider =
    AsyncNotifierProvider<GoTerminalChoiceController, GoTerminalChoice?>(GoTerminalChoiceController.new);

/// One card terminal awake in the venue.
class GoTerminalSeen {
  const GoTerminalSeen({required this.deviceId, required this.name, this.ready = true, this.busy = false, this.why});
  final String deviceId;
  final String name;
  final bool ready;
  final bool busy;
  final String? why;

  factory GoTerminalSeen.fromJson(Map<String, dynamic> j) => GoTerminalSeen(
    deviceId: '${j['device_id'] ?? ''}',
    name: '${j['name'] ?? 'Card terminal'}',
    ready: j['ready'] != false,
    busy: j['busy'] == true,
    why: j['why'] as String?,
  );
}

/// The venue's card terminals awake now. Empty when the till is not signed in.
Future<List<GoTerminalSeen>> goTerminalsAwake({required String apiBase, required String? token, http.Client? client}) async {
  if (token == null || token.isEmpty) return const [];
  final res = await (client ?? http.Client())
      .get(Uri.parse('$apiBase/api/go/terminals'), headers: {'Authorization': 'Bearer $token'})
      .timeout(const Duration(seconds: 10));
  if (res.statusCode != 200) return const [];
  final body = jsonDecode(res.body) as Map<String, dynamic>;
  return [
    for (final t in body['terminals'] as List? ?? const []) GoTerminalSeen.fromJson(Map<String, dynamic>.from(t as Map)),
  ];
}

/// This till's card route when a card terminal has been chosen, else null.
final goTerminalTillProvider = Provider<GoTerminalProvider?>((ref) {
  final choice = ref.watch(goTerminalChoiceProvider).value;
  if (choice == null) return null;
  final token = ref.watch(sessionProvider).terminalToken;
  if (token == null || token.isEmpty) return null;
  return GoTerminalProvider(
    apiBase: ref.watch(apiBaseProvider),
    token: token,
    deviceId: choice.deviceId,
    deviceName: choice.name,
    tillName: ref.watch(terminalNameProvider),
    lan: goTerminalLan(choice.deviceId),
  );
});

/// A call to the card terminal over the venue's local link.
typedef GoTerminalLanCall = Future<Object?> Function(String method, Map<String, Object?> data, Duration timeout);

/// The local link to [deviceId]'s Vesopa Go. Whether this till is on the link
/// is asked at each call (it comes and goes); off it, the call throws and the
/// server is used.
GoTerminalLanCall goTerminalLan(String deviceId) => (method, data, timeout) {
      final link = LanService.instance;
      if (!link.linked) throw LanUnavailable(tr('Not on the local link'));
      return link.call('go-$deviceId', method, data, timeout: timeout);
    };

class GoTerminalProvider implements CloudStatusCard {
  GoTerminalProvider({
    required this.apiBase,
    required this.token,
    required this.deviceId,
    required this.deviceName,
    this.tillName,
    this.every = const Duration(seconds: 1),
    this.lanEvery = const Duration(milliseconds: 300),
    this.lan,
    http.Client? client,
  }) : _http = client ?? http.Client();

  final String apiBase;
  final String token;
  final String deviceId;
  final String deviceName;
  final String? tillName;

  /// How often the terminal is asked where it has got to.
  final Duration every;

  /// The same over the local link, where a question costs a millisecond.
  final Duration lanEvery;

  /// The venue's local link to this terminal (`go-<device id>`), or null when
  /// this till is not on it. Tried first; the server is the fallback.
  final GoTerminalLanCall? lan;
  final http.Client _http;

  @override
  String get brand => tr('Vesopa Go');

  @override
  String get method => 'card';

  /// The phone's own gateway decides live or test; the till cannot tell.
  @override
  bool get sandbox => false;

  @override
  String get terminalId => deviceId;

  @override
  String? get terminalName => deviceName;

  @override
  void Function(String? progress, String message)? onProgress;

  @override
  void Function(bool accepted, String message)? onCancelAnswered;

  @override
  void Function(String url)? onPayLink;

  bool _cancelRequested = false;
  bool _cancelSent = false;
  bool _abandoned = false;

  @override
  void requestCancel() => _cancelRequested = true;

  @override
  void stopWaiting() {
    _cancelRequested = true;
    _abandoned = true;
  }

  Map<String, String> get _headers => {
    'Authorization': tr('Bearer {0}', [token]),
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  Future<Map<String, dynamic>> _send(String method, String path, {Object? body}) async {
    final uri = Uri.parse('$apiBase$path');
    final http.Response res;
    try {
      res = await (method == 'POST'
              ? _http.post(uri, headers: _headers, body: jsonEncode(body ?? {}))
              : _http.get(uri, headers: _headers))
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw TeyaException(tr('The Vesopa server did not answer in time.'));
    } catch (_) {
      throw TeyaException(tr('Could not reach the Vesopa server. Check the internet connection.'));
    }
    Map<String, dynamic> json = const {};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {}
    if (res.statusCode >= 400) {
      throw TeyaException('${json['error'] ?? 'The card terminal refused the request (HTTP ${res.statusCode}).'}', status: res.statusCode);
    }
    return json;
  }

  /// The words for each step the phone reports, as the till's clerk reads them.
  static String wordsFor(String status, String? step) {
    if (status == 'waiting') return tr('Waking the card terminal…');
    return switch (step) {
      'waitingForCard' => tr('Ask the customer to hold their card or phone to the card terminal.'),
      'pin' => tr('The customer is entering their PIN.'),
      'confirming' => tr('Authorising with the bank.'),
      'cancelling' => tr('Cancelling on the card terminal…'),
      _ => tr('Getting the card terminal ready…'),
    };
  }

  /// The server's request as the state the card screen already understands.
  static TeyaPaymentState stateOf(Map<String, dynamic> r) {
    final status = '${r['status'] ?? 'waiting'}';
    final uncertain = r['uncertain'] == true;
    final done = const {'paid', 'declined', 'cancelled', 'failed', 'expired'}.contains(status);
    return TeyaPaymentState(
      id: '${r['id'] ?? ''}',
      status: status == 'paid' ? 'SUCCESSFUL' : status.toUpperCase(),
      progress: r['step'] as String?,
      reason: uncertain ? tr('UNCERTAIN') : status.toUpperCase(),
      // A failure nobody can vouch for is not final: the clerk must check.
      finalState: done && !uncertain,
      outcome: status,
      message: (r['message'] as String?) ?? (done ? '' : wordsFor(status, r['step'] as String?)),
      gatewayPaymentId: r['payment_id'] as String?,
    );
  }

  @override
  Future<TeyaPaymentState> status(String id, {int waitSeconds = 1}) async =>
      stateOf(await _send('GET', '/api/go/terminal/requests/${Uri.encodeComponent(id)}'));

  @override
  Future<PaymentResult> take(
    int amountMinor, {
    String? orderId,
    bool manual = false,
    int cashbackMinor = 0,
  }) async {
    _cancelRequested = false;
    _cancelSent = false;
    _abandoned = false;
    onProgress?.call(null, tr('Sending to {0}…', [deviceName]));
    // Named here, so the same payment sent over the local link and then the
    // server is still one payment (src/go_terminal.js).
    final id = const Uuid().v4();
    final ask = <String, Object?>{
      'id': id,
      'device_id': deviceId,
      'amount_minor': amountMinor,
      'reference': orderId,
      'from': tillName ?? tr('Till'),
    };

    // 1. The venue's own network first (2026-12-15): milliseconds, and no
    //    internet needed. Not reachable that way: the server, same id.
    var local = false;
    final lanCall = lan;
    if (lanCall != null) {
      try {
        final r = await lanCall('term.pay', ask, const Duration(seconds: 3));
        if (r is Map && r['error'] != null) {
          if (r['gone'] != true) {
            // The terminal itself said no: nothing was taken.
            return PaymentResult(
              approved: false,
              amountMinor: amountMinor,
              message: '${r['error']}',
              outcome: r['busy'] == true ? CardOutcome.busy : CardOutcome.failed,
              acquirerStatus: 'NOT_SENT',
            );
          }
        } else if (r is Map) {
          local = true;
        }
      } catch (_) {
        // Not on the local link just now.
      }
    }
    if (!local) {
      try {
        final created = await _send('POST', '/api/go/terminal/pay', body: ask);
        if ('${created['id'] ?? ''}'.isEmpty) throw TeyaException(tr('The card terminal did not take the request.'));
      } on TeyaException catch (e) {
        // Refused before the phone heard of it: nothing was taken.
        return PaymentResult(
          approved: false,
          amountMinor: amountMinor,
          message: e.message,
          outcome: e.status == 409 ? CardOutcome.busy : CardOutcome.failed,
          acquirerStatus: 'NOT_SENT',
        );
      }
    }

    var last = '';
    var failures = 0;
    var lanFailures = 0;
    final deadline = DateTime.now().add(const Duration(minutes: 6));
    while (DateTime.now().isBefore(deadline)) {
      if (_cancelRequested && !_cancelSent) {
        _cancelSent = true;
        var asked = false;
        if (local && lanCall != null) {
          try {
            await lanCall('term.cancel', {'id': id}, const Duration(seconds: 3));
            asked = true;
            onCancelAnswered?.call(true, tr('Asked the card terminal to stop.'));
          } catch (_) {}
        }
        if (!asked) {
          try {
            final r = await _send('POST', '/api/go/terminal/requests/${Uri.encodeComponent(id)}/cancel');
            final stopped = r['status'] == 'cancelled';
            onCancelAnswered?.call(true, stopped ? tr('Cancelled. No money was taken.') : tr('Asked the card terminal to stop.'));
            if (stopped) {
              return PaymentResult(
                approved: false,
                amountMinor: amountMinor,
                sessionId: id,
                message: tr('Cancelled. No money was taken.'),
                outcome: CardOutcome.cancelled,
              );
            }
          } on TeyaException catch (e) {
            onCancelAnswered?.call(false, e.message);
          }
        }
      }
      if (_abandoned) break;
      await Future<void>.delayed(local ? lanEvery : every);
      TeyaPaymentState? st;
      if (local && lanCall != null) {
        try {
          final r = await lanCall('term.status', {'id': id}, const Duration(seconds: 2));
          if (r is Map && r['status'] != 'unknown' && r['error'] == null) {
            st = stateOf(Map<String, dynamic>.from(r));
            lanFailures = 0;
          } else {
            lanFailures = 3;
          }
        } catch (_) {
          lanFailures += 1;
        }
        // The local link went: the terminal reports to the server as well,
        // so the payment is followed there from now on.
        if (lanFailures >= 3) local = false;
        if (st == null) continue;
      } else {
        try {
          st = await status(id);
          failures = 0;
        } on TeyaException catch (e) {
          failures += 1;
          if (e.status == 404 || failures > 30) break;
          continue;
        }
      }
      final key = '${st.status}|${st.progress}|${st.message}';
      if (key != last) {
        last = key;
        onProgress?.call(st.progress ?? st.status, st.message);
      }
      if (st.finalState) return await _withCard(_result(st, amountMinor), st);
      if (st.reason == 'UNCERTAIN') break;
    }
    return PaymentResult(
      approved: false,
      amountMinor: amountMinor,
      sessionId: id,
      message: tr('No answer from {0}. Look at its screen before trying again: the payment may have gone through.', [deviceName]),
      uncertainty: PaymentUncertainty.checkTerminal,
      outcome: CardOutcome.unknown,
    );
  }

  PaymentResult _result(TeyaPaymentState st, int amountMinor) {
    final outcome = switch (st.outcome) {
      'paid' => CardOutcome.approved,
      'declined' => CardOutcome.declined,
      'cancelled' => CardOutcome.cancelled,
      'expired' => CardOutcome.failed,
      _ => CardOutcome.failed,
    };
    return PaymentResult(
      approved: st.paid,
      amountMinor: amountMinor,
      reference: st.paid ? '$goTerminalRefPrefix${st.gatewayPaymentId ?? st.id}' : null,
      sessionId: st.id,
      message: st.message.isEmpty ? outcome.title : st.message,
      outcome: outcome,
      acquirerStatus: st.status,
    );
  }

  /// The card's scheme, last four and the bank's code for the till's receipt,
  /// from the venue's Stripe (the phone's Tap to Pay payment). Missing details
  /// never stop a paid result.
  Future<PaymentResult> _withCard(PaymentResult r, TeyaPaymentState st) async {
    final pi = st.gatewayPaymentId;
    if (!r.approved || pi == null || !pi.startsWith('pi_')) return r;
    try {
      final j = await _send('GET', '/api/till/stripe/payments/${Uri.encodeComponent(pi)}');
      final card = j['card'];
      if (card is! Map) return r;
      return r.copyWith(
        cardType: card['brand'] as String?,
        cardLast4: card['last4'] as String?,
        authCode: card['auth_code'] as String?,
      );
    } catch (_) {
      return r;
    }
  }

  /// A Stripe Tap to Pay payment is refunded from here through the venue's
  /// Stripe (no card needed). Any other gateway: on the phone that took it.
  @override
  Future<({bool ok, String message, String? refundId})> refund(String reference, int amountMinor) async {
    final pi = reference.startsWith(goTerminalRefPrefix) ? reference.substring(goTerminalRefPrefix.length) : reference;
    if (!pi.startsWith('pi_')) {
      return (
        ok: false,
        message: tr('This card payment was taken on a Vesopa Go card terminal. Refund it on that device: Recent payments on the terminal.'),
        refundId: null,
      );
    }
    try {
      final r = await _send('POST', '/api/till/stripe/refunds', body: {
        'payment_intent': pi,
        'amount_minor': amountMinor,
        'reference': 'till refund',
      });
      final ok = r['status'] == 'succeeded' || r['status'] == 'pending';
      return (
        ok: ok,
        message: ok ? tr('Refunded to the card.') : tr('Stripe did not refund it ({0}).', [r['status']]),
        refundId: r['id'] as String?,
      );
    } on TeyaException catch (e) {
      return (ok: false, message: e.message, refundId: null);
    }
  }
}
