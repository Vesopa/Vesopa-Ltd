/// Vesopa Reader on this till (owner, 2026-12-17): the third card option,
/// Dojo | Teya | Vesopa Reader. Two kinds of reader can be paired:
///
///  * **Vesopa Go**: a phone or tablet running Vesopa Go as a Card terminal;
///    the customer taps there and Go takes the card with Stripe Tap to Pay.
///    Paired with the 6-digit code Go shows. Payments run through
///    [GoTerminalProvider] exactly as before.
///  * **Vesopa Reader hardware**: the ESP32 + PN532 box. Paired by tapping a
///    card on it. Its payments are TESTS (no money moves): the till keeps
///    them as training sales.
///
/// The Vesopa server decides who may use it (The Vesopa Kitchen only for now)
/// and keeps the pairing: vesopa_server src/till_reader.js.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../data/terminal_identity.dart';
import '../main.dart';
import 'go_terminal_provider.dart';
import 'payment_provider.dart';
import 'teya_provider.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// The prefix a test payment on the reader hardware carries in the till's
/// records. Such a sale is a training sale: no money was taken.
const vesopaTestRefPrefix = 'vreadertest:';

bool isVesopaTestReference(String? ref) => ref != null && ref.startsWith(vesopaTestRefPrefix);

/// One Vesopa Reader: a Go device (`go`) or the hardware (`reader`).
class VesopaReaderInfo {
  const VesopaReaderInfo({
    required this.kind,
    required this.deviceId,
    required this.name,
    this.ready = true,
    this.why,
    this.busy = false,
    this.online = true,
  });

  final String kind;
  final String deviceId;
  final String name;
  final bool ready;
  final String? why;
  final bool busy;
  final bool online;

  bool get isGo => kind == 'go';

  /// The hardware takes test payments only.
  bool get testOnly => kind == 'reader';

  String get kindLabel => isGo ? tr('Vesopa Go · Tap to Pay') : tr('Vesopa Reader hardware · test payments only');

  factory VesopaReaderInfo.fromJson(Map<String, dynamic> j) => VesopaReaderInfo(
        kind: '${j['kind'] ?? 'go'}' == 'reader' ? 'reader' : 'go',
        deviceId: '${j['device_id'] ?? ''}',
        name: '${j['name'] ?? ''}'.isEmpty ? ('${j['kind']}' == 'reader' ? 'Vesopa Reader' : 'Vesopa Go') : '${j['name']}',
        ready: j['ready'] != false,
        why: j['why'] as String?,
        busy: j['busy'] == true,
        online: j['online'] != false,
      );

  Map<String, Object?> toJson() => {'kind': kind, 'device_id': deviceId, 'name': name};
}

/// What the server says about Vesopa Reader on this till.
class VesopaReaderState {
  const VesopaReaderState({this.allowed = false, this.active = false, this.paired, this.readers = const [], this.offline = false});

  /// Switched on for this venue (The Vesopa Kitchen for now).
  final bool allowed;

  /// This till's Card button goes to [paired].
  final bool active;
  final VesopaReaderInfo? paired;

  /// Readers awake in the venue now.
  final List<VesopaReaderInfo> readers;

  /// The server could not be asked: this is the copy kept on the till.
  final bool offline;

  factory VesopaReaderState.fromJson(Map<String, dynamic> j) => VesopaReaderState(
        allowed: j['allowed'] == true,
        active: j['active'] == true,
        paired: j['paired'] is Map ? VesopaReaderInfo.fromJson(Map<String, dynamic>.from(j['paired'] as Map)) : null,
        readers: [
          for (final r in j['readers'] as List? ?? const []) VesopaReaderInfo.fromJson(Map<String, dynamic>.from(r as Map)),
        ],
      );
}

/// A pairing refused or gone wrong, in a sentence for the clerk.
class VesopaReaderException implements Exception {
  VesopaReaderException(this.message, {this.status = 0});
  final String message;
  final int status;
  @override
  String toString() => message;
}

const _cacheKey = 'vesopa_reader_till';

class VesopaReaderController extends AsyncNotifier<VesopaReaderState> {
  @override
  Future<VesopaReaderState> build() async {
    ref.watch(sessionProvider.select((s) => s.terminalToken));
    return _ask();
  }

  Future<VesopaReaderState> _ask() async {
    final token = ref.read(sessionProvider).terminalToken;
    if (token == null || token.isEmpty) return const VesopaReaderState();
    try {
      final till = await terminalDeviceId();
      final res = await http
          .get(
            Uri.parse('${ref.read(apiBaseProvider)}/api/till/vesopa-reader?till_id=${Uri.encodeQueryComponent(till)}'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return await _cached();
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final state = VesopaReaderState.fromJson(j);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode({
        'allowed': state.allowed,
        'active': state.active,
        'paired': state.paired?.toJson(),
      }));
      return state;
    } catch (_) {
      return _cached();
    }
  }

  /// Offline, the till still knows its reader (a Go terminal may answer over
  /// the local link).
  Future<VesopaReaderState> _cached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return const VesopaReaderState(offline: true);
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final s = VesopaReaderState.fromJson(j);
      return VesopaReaderState(allowed: s.allowed, active: s.active, paired: s.paired, offline: true);
    } catch (_) {
      return const VesopaReaderState(offline: true);
    }
  }

  Future<void> refresh() async {
    final next = await _ask();
    state = AsyncData(next);
  }

  Future<Map<String, dynamic>> _call(String method, String path, {Map<String, Object?>? body}) async {
    final token = ref.read(sessionProvider).terminalToken;
    if (token == null || token.isEmpty) {
      throw VesopaReaderException(tr('This till is not signed in to the back office.'));
    }
    final till = await terminalDeviceId();
    final uri = Uri.parse('${ref.read(apiBaseProvider)}$path');
    final headers = {'Authorization': tr('Bearer {0}', [token]), 'Content-Type': 'application/json'};
    final payload = jsonEncode({'till_id': till, 'till_name': ref.read(terminalNameProvider), ...?body});
    final http.Response res;
    try {
      res = await (switch (method) {
        'POST' => http.post(uri, headers: headers, body: payload),
        'DELETE' => http.delete(uri, headers: headers, body: payload),
        _ => http.get(uri.replace(queryParameters: {...uri.queryParameters, 'till_id': till}), headers: headers),
      })
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      throw VesopaReaderException(tr('Could not reach the Vesopa server. Check the internet connection.'));
    }
    Map<String, dynamic> j = const {};
    try {
      final d = jsonDecode(res.body);
      if (d is Map<String, dynamic>) j = d;
    } catch (_) {}
    if (res.statusCode >= 400) {
      throw VesopaReaderException('${j['error'] ?? 'The server refused (HTTP ${res.statusCode}).'}', status: res.statusCode);
    }
    return j;
  }

  /// Start pairing [reader]: a Go shows a code, the hardware waits for a tap.
  Future<void> startPairing(VesopaReaderInfo reader) =>
      _call('POST', '/api/till/vesopa-reader/pair', body: {'kind': reader.kind, 'device_id': reader.deviceId});

  /// The code typed from the Go screen.
  Future<void> confirmCode(VesopaReaderInfo reader, String code) async {
    await _call('POST', '/api/till/vesopa-reader/pair/confirm', body: {'device_id': reader.deviceId, 'code': code});
    await _paired();
  }

  /// Whether a card has been tapped on the hardware yet: 'waiting', 'paired'
  /// or 'expired' (with a message).
  Future<({String state, String? message})> tapStatus(VesopaReaderInfo reader) async {
    final j = await _call('GET', '/api/till/vesopa-reader/pair/status?device_id=${Uri.encodeQueryComponent(reader.deviceId)}');
    final s = '${j['state'] ?? 'waiting'}';
    if (s == 'paired') await _paired();
    return (state: s, message: j['message'] as String?);
  }

  Future<void> unpair() async {
    await _call('DELETE', '/api/till/vesopa-reader');
    await _paired();
  }

  /// Pairing moves the till's card provider too: everything that follows it
  /// asks again.
  Future<void> _paired() async {
    await refresh();
    ref.invalidate(teyaConfigProvider);
  }
}

final vesopaReaderProvider =
    AsyncNotifierProvider<VesopaReaderController, VesopaReaderState>(VesopaReaderController.new);

/// This till's card route when Vesopa Reader is its card provider, else null.
final vesopaReaderCardProvider = Provider<TeyaCard?>((ref) {
  final s = ref.watch(vesopaReaderProvider).value;
  final paired = s?.paired;
  if (s == null || !s.allowed || !s.active || paired == null) return null;
  final token = ref.watch(sessionProvider).terminalToken;
  if (token == null || token.isEmpty) return null;
  final apiBase = ref.watch(apiBaseProvider);
  final tillName = ref.watch(terminalNameProvider);
  if (paired.isGo) {
    return GoTerminalProvider(
      apiBase: apiBase,
      token: token,
      deviceId: paired.deviceId,
      deviceName: paired.name,
      tillName: tillName,
      lan: goTerminalLan(paired.deviceId),
    );
  }
  return VesopaHardwareProvider(apiBase: apiBase, token: token, readerId: paired.deviceId, readerName: paired.name);
});

/// Card payments on the Vesopa Reader hardware: TESTS, no money moves
/// (vesopa_server src/vesopa_reader.js). An approved one comes back with a
/// [vesopaTestRefPrefix] reference, and the payment screen keeps the sale as
/// a training sale.
class VesopaHardwareProvider implements CloudStatusCard {
  VesopaHardwareProvider({
    required this.apiBase,
    required this.token,
    required this.readerId,
    required this.readerName,
    this.every = const Duration(milliseconds: 500),
    http.Client? client,
  }) : _http = client ?? http.Client();

  final String apiBase;
  final String token;
  final String readerId;
  final String readerName;
  final Duration every;
  final http.Client _http;

  @override
  String get brand => tr('Vesopa Reader');

  @override
  String get method => 'card';

  /// Always a test: the clerk's screen says so.
  @override
  bool get sandbox => true;

  @override
  String get terminalId => readerId;

  @override
  String? get terminalName => readerName;

  @override
  void Function(String? progress, String message)? onProgress;

  @override
  void Function(bool accepted, String message)? onCancelAnswered;

  @override
  void Function(String url)? onPayLink;

  String? _job;
  bool _cancelRequested = false;
  bool _abandoned = false;

  @override
  void requestCancel() => _cancelRequested = true;

  @override
  void stopWaiting() {
    _cancelRequested = true;
    _abandoned = true;
  }

  Map<String, String> get _headers => {'Authorization': tr('Bearer {0}', [token]), 'Content-Type': 'application/json'};

  Future<Map<String, dynamic>> _send(String method, String path, {Object? body}) async {
    final uri = Uri.parse('$apiBase$path');
    final http.Response res;
    try {
      res = await (method == 'POST' ? _http.post(uri, headers: _headers, body: jsonEncode(body ?? {})) : _http.get(uri, headers: _headers))
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      throw TeyaException(tr('Could not reach the Vesopa server. Check the internet connection.'));
    }
    Map<String, dynamic> j = const {};
    try {
      final d = jsonDecode(res.body);
      if (d is Map<String, dynamic>) j = d;
    } catch (_) {}
    if (res.statusCode >= 400) throw TeyaException('${j['error'] ?? 'The reader refused (HTTP ${res.statusCode}).'}', status: res.statusCode);
    return j;
  }

  /// The reader's job as the state the card screen understands.
  static TeyaPaymentState stateOf(String id, Map<String, dynamic> job) {
    final result = job['result'] is Map ? Map<String, dynamic>.from(job['result'] as Map) : null;
    final status = '${result?['status'] ?? ''}';
    final done = job['state'] == 'done' && result != null;
    final outcome = switch (status) {
      'approved' => 'paid',
      'declined' => 'declined',
      'cancelled' => 'cancelled',
      'timeout' => 'expired',
      _ => done ? 'failed' : 'waiting',
    };
    final card = result?['card'] is Map ? Map<String, dynamic>.from(result!['card'] as Map) : const <String, dynamic>{};
    final last4 = card['last4'] as String?;
    return TeyaPaymentState(
      id: id,
      status: outcome == 'paid' ? 'SUCCESSFUL' : outcome.toUpperCase(),
      progress: job['state'] == 'sent' ? 'waitingForCard' : null,
      reason: outcome.toUpperCase(),
      finalState: done,
      outcome: outcome,
      message: switch (outcome) {
        'paid' => tr('Test payment approved. No money was taken{0}.', [last4 == null ? '' : tr(' (card ending {0})', [last4])]),
        'declined' => tr('Not approved{0}', [result?['message'] == null ? '' : ': ${result!['message']}']),
        'cancelled' => tr('Cancelled. No money was taken.'),
        'expired' => tr('No card was tapped in time.'),
        'failed' => '${result?['message'] ?? 'The reader could not read the card.'}',
        _ => job['state'] == 'sent' ? tr('Ask the customer to tap their card on the Vesopa Reader.') : tr('Waking the Vesopa Reader…'),
      },
      gatewayPaymentId: id,
      cardLast4: last4,
      cardBrand: card['scheme'] as String?,
    );
  }

  @override
  Future<TeyaPaymentState> status(String id, {int waitSeconds = 1}) async {
    final j = await _send('GET', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/${Uri.encodeComponent(id)}');
    return stateOf(id, Map<String, dynamic>.from(j['job'] as Map? ?? const {}));
  }

  @override
  Future<PaymentResult> take(int amountMinor, {String? orderId, bool manual = false, int cashbackMinor = 0}) async {
    _cancelRequested = false;
    _abandoned = false;
    final id = const Uuid().v4().replaceAll('-', '').substring(0, 24);
    _job = id;
    onProgress?.call(null, tr('Sending to {0}…', [readerName]));
    try {
      await _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs', body: {
        'id': id,
        'kind': 'pay',
        'amount_minor': amountMinor,
        'currency': 'GBP',
      });
    } on TeyaException catch (e) {
      return PaymentResult(
        approved: false,
        amountMinor: amountMinor,
        message: e.message,
        outcome: CardOutcome.failed,
        acquirerStatus: 'NOT_SENT',
      );
    }
    var cancelSent = false;
    var failures = 0;
    var last = '';
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (DateTime.now().isBefore(deadline)) {
      if (_cancelRequested && !cancelSent) {
        cancelSent = true;
        try {
          await _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/$id/cancel');
          onCancelAnswered?.call(true, tr('Asked the reader to stop.'));
        } on TeyaException catch (e) {
          onCancelAnswered?.call(false, e.message);
        }
      }
      if (_abandoned) break;
      await Future<void>.delayed(every);
      TeyaPaymentState st;
      try {
        st = await status(id);
        failures = 0;
      } on TeyaException catch (e) {
        failures += 1;
        if (e.status == 404 || failures > 20) break;
        continue;
      }
      final key = '${st.status}|${st.message}';
      if (key != last) {
        last = key;
        onProgress?.call(st.progress ?? st.status, st.message);
      }
      if (st.finalState) {
        final outcome = switch (st.outcome) {
          'paid' => CardOutcome.approved,
          'declined' => CardOutcome.declined,
          'cancelled' => CardOutcome.cancelled,
          _ => CardOutcome.failed,
        };
        return PaymentResult(
          approved: st.paid,
          amountMinor: amountMinor,
          reference: st.paid ? '$vesopaTestRefPrefix$readerId:$id' : null,
          sessionId: id,
          message: st.message,
          outcome: outcome,
          acquirerStatus: st.status,
          cardLast4: st.cardLast4,
          cardType: st.cardBrand,
        );
      }
    }
    return PaymentResult(
      approved: false,
      amountMinor: amountMinor,
      sessionId: _job,
      message: tr('No answer from {0}. It was a test payment: no money was taken.', [readerName]),
      outcome: CardOutcome.failed,
    );
  }

  /// Nothing to give back: no money was taken.
  @override
  Future<({bool ok, String message, String? refundId})> refund(String reference, int amountMinor) async =>
      (ok: true, message: tr('That was a test payment on the Vesopa Reader: no money was taken, so there is nothing to refund.'), refundId: null);
}
