/// Vesopa Reader: an ESP32 + PN532 NFC reader paired to this Go device
/// (owner, 2026-12-07: "Wi-Fi mode must needed from now on ... It should
/// connect with Bluetooth discovery from the Go app ... Vesopa Reader
/// Connect"). Firmware and protocol: vesopa_go/vesopa_reader/README.md.
///
/// Set up over Bluetooth (reader_ble.dart), then used over Wi-Fi: first
/// straight to the reader on the venue's network (found by Bonjour/NSD as
/// `_vesopago._tcp` with mode `reader`, port 8787), every request and answer
/// sealed with AES-256-GCM under a key made from the pairing key this device
/// gave it (reader_lan_crypto.dart; Go 1.2.80, reader firmware 0.4.0), else
/// through the Vesopa server over TLS (vesopa_server/src/vesopa_reader.js).
/// Nothing about a card crosses the Wi-Fi in the clear: a reader too old to
/// seal is used through the server. One reader per Go device.
///
/// Payments on it are TESTS (the owner's choice, 2026-12-07): no money moves
/// and nothing reaches a bank, because an ESP32 + PN532 is not a certified
/// payment terminal. The reader sends back the card's scheme, last four
/// digits and expiry only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../data/api.dart';
import '../remote/nsd.dart';
import '../ui/tv.dart' show GoDevice;
import 'reader_lan_crypto.dart';
import 'package:vesopa_go/l10n/tr.dart';

const _storeKey = 'vesopa_go_readers';

class PairedReader {
  const PairedReader({required this.id, required this.name, required this.key, this.host, this.port = 8787});

  factory PairedReader.fromJson(Map<String, dynamic> j) => PairedReader(
        id: '${j['id']}',
        name: _named('${j['name'] ?? 'Vesopa Reader'}'),
        key: '${j['key']}',
        host: j['host'] as String?,
        port: j['port'] is num ? (j['port'] as num).toInt() : 8787,
      );

  /// An iPad set up before Go knew it from an iPhone named its reader
  /// "iPhone ... reader".
  static String _named(String name) => GoDevice.isIpad && name.startsWith('iPhone (') ? 'iPad${name.substring('iPhone'.length)}' : name;

  final String id;
  final String name;

  /// The pairing key: what this device shows the reader on the Wi-Fi.
  final String key;
  final String? host;
  final int port;

  PairedReader copyWith({String? name, String? host, int? port}) =>
      PairedReader(id: id, name: name ?? this.name, key: key, host: host ?? this.host, port: port ?? this.port);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'key': key, 'host': host, 'port': port};
}

/// What the reader said about a card.
class ReaderResult {
  const ReaderResult(this.status, {this.scheme, this.last4, this.expiry, this.label, this.wallet = false, this.phone = false, this.uid, this.message, this.via, this.jobId,
      this.credentialType, this.tech, this.outcome, this.reason, this.holderKind, this.holderId});

  factory ReaderResult.fromJson(Object? j, {String? via, String? jobId}) {
    if (j is! Map) return ReaderResult('error', message: tr('The reader did not say.'), via: via);
    final c = j['card'] is Map ? Map<String, dynamic>.from(j['card'] as Map) : const <String, dynamic>{};
    final cr = j['credential'] is Map ? Map<String, dynamic>.from(j['credential'] as Map) : const <String, dynamic>{};
    final h = j['holder'] is Map ? Map<String, dynamic>.from(j['holder'] as Map) : const <String, dynamic>{};
    return ReaderResult(
      '${j['status'] ?? 'error'}',
      scheme: c['scheme'] as String?,
      last4: c['last4'] as String?,
      expiry: c['expiry'] as String?,
      label: c['label'] as String?,
      wallet: c['wallet'] == true,
      phone: c['phone'] == true,
      uid: c['uid'] as String?,
      message: j['message'] as String?,
      via: via,
      jobId: jobId,
      credentialType: cr['type'] as String?,
      tech: cr['tech'] as String?,
      outcome: j['outcome'] as String?,
      reason: j['reason'] as String?,
      holderKind: h['kind'] as String?,
      holderId: h['id'] as String?,
    );
  }

  // An identify job's answer (firmware 0.7.0; the server says who it is).
  /// uid, sun or phone
  final String? credentialType;
  final String? tech;

  /// ok (a holder, active), refused (blocked or lost), unknown (not linked, or a phone)
  final String? outcome;
  final String? reason;
  final String? holderKind;
  final String? holderId;

  bool get isPhoneTap => credentialType == 'phone' || reason == 'phone';

  /// The job's id: the Stripe test-mode run of an approved payment is found by it.
  final String? jobId;

  /// What the server may hear about the card (no card number is ever here).
  Map<String, Object?> get cardJson => {
        if (scheme != null) 'scheme': scheme,
        if (last4 != null) 'last4': last4,
        if (expiry != null) 'expiry': expiry,
        if (wallet) 'wallet': true,
      };

  /// approved, declined, cancelled, timeout, error, read
  final String status;
  final String? scheme;
  final String? last4;
  final String? expiry;
  final String? label;
  final bool wallet;

  /// A phone or watch held to the reader: its id is new on every tap, so it
  /// is never a member, staff or gift card number.
  final bool phone;
  final String? uid;
  final String? message;

  /// `wifi` (straight to the reader) or `vesopa` (through the server).
  final String? via;

  bool get approved => status == 'approved';

  static const _names = {
    'visa': 'Visa', 'mastercard': 'Mastercard', 'maestro': 'Maestro', 'amex': 'American Express',
    'discover': 'Discover', 'jcb': 'JCB', 'unionpay': 'UnionPay', 'diners': 'Diners Club',
  };

  /// "Visa •••• 0119, expires 12/29, on a phone or watch"
  String get cardText {
    final parts = <String>[
      '${_names[scheme] ?? (label ?? 'Card')}${last4 == null ? '' : ' •••• $last4'}',
      if (expiry != null) 'expires $expiry',
      if (wallet) 'on a phone or watch',
    ];
    return parts.join(', ');
  }
}

/// An approved test payment's run in Stripe's sandbox (owner, 2026-12-08).
class ReaderStripeTest {
  const ReaderStripeTest(this.state, {this.id, this.message});
  factory ReaderStripeTest.fromJson(Object? j) => j is Map
      ? ReaderStripeTest('${j['state'] ?? 'unknown'}', id: j['id'] as String?, message: j['message'] as String?)
      : const ReaderStripeTest('none');

  /// pending, succeeded, refunded, error (or Stripe's own status), none
  final String state;
  final String? id;
  final String? message;
}

/// A reader's firmware update, as the Vesopa server sees it (firmware 0.10.0;
/// vesopa_server/src/reader_firmware.js).
class ReaderUpdate {
  const ReaderUpdate({this.latest, this.available = false, this.overWifi = false, this.auto = false, this.state, this.note});

  /// Null from a server that does not do updates, or has no release to give.
  static ReaderUpdate? fromJson(Object? j) => j is Map && j['latest'] is String
      ? ReaderUpdate(
          latest: j['latest'] as String,
          available: j['available'] == true,
          overWifi: j['over_wifi'] == true,
          auto: j['auto'] == true,
          state: j['state'] as String?,
          note: j['note'] as String?,
        )
      : null;

  final String? latest;
  final bool available;

  /// False: laid out for one version only, so it needs a USB cable once.
  final bool overWifi;
  final bool auto;

  /// wanted, sent, done, failed; null when nothing was asked for
  final String? state;
  final String? note;

  bool get busy => state == 'wanted' || state == 'sent';
  bool get canStart => available && overWifi && !busy;

  String get text {
    if (state == 'wanted') return note == null ? tr('The update starts when the reader is not in use.') : tr('The update did not finish. Trying again soon.');
    if (state == 'sent') return tr('Updating now. It takes about a minute: do not unplug the reader.');
    if (available && !overWifi) return tr('This reader needs the new version once by USB cable. After that it updates over the Wi-Fi.');
    if (available && state == 'failed') return tr('The last update did not work and the reader kept its old version.');
    if (available) return tr('Version {0} is ready. The reader cannot take cards for about a minute.', [latest]);
    return tr('This reader has the newest version.');
  }
}

/// How this device's reader can be reached, as the last check found it.
enum ReaderReach { none, checking, wifi, vesopa, otherDevice, offline }

/// The paired reader's live state: one for its own page, Settings and Network
/// and hardware, so they always say the same ([VesopaReaders.link]).
class ReaderLink {
  const ReaderLink(this.reach, {this.id, this.fw, this.nfcBoard = true, this.cloud});

  final ReaderReach reach;

  /// The reader this is about; null when none is paired.
  final String? id;
  final String? fw;

  /// False when the reader says its NFC board does not answer.
  final bool nfcBoard;

  /// What the Vesopa server last said of it (`GET /api/go/readers`); null when
  /// it has not heard of it, or could not be asked.
  final Map<String, dynamic>? cloud;

  bool get ready => reach == ReaderReach.wifi || reach == ReaderReach.vesopa;

  /// Green when it works, amber when it does not, null while nobody knows.
  bool? get ok => reach == ReaderReach.none || reach == ReaderReach.checking ? null : ready;

  String get text => switch (reach) {
        ReaderReach.none => tr('Set one up over Bluetooth'),
        ReaderReach.checking => tr('Checking…'),
        ReaderReach.wifi => tr('Connected on this Wi-Fi'),
        ReaderReach.vesopa => tr('Connected through Vesopa'),
        ReaderReach.otherDevice => tr('Paired to another device. Add it again'),
        ReaderReach.offline => tr('Not reachable. Is it plugged in and on the Wi-Fi?'),
      };

  ReaderLink withUpdate(Object? update) => ReaderLink(reach, id: id, fw: fw, nfcBoard: nfcBoard, cloud: {...?cloud, 'update': update});
}

/// This device's readers, and the way to them.
class VesopaReaders {
  VesopaReaders._();

  /// Runs an approved test payment again in Stripe's sandbox and waits for
  /// it (up to 20 s). Through the server it starts by itself; on the Wi-Fi
  /// Go reports it first.
  static Future<ReaderStripeTest> stripeTest(TapApi api, PairedReader r, ReaderResult result, int amountMinor) async {
    final jobId = result.jobId;
    if (!result.approved || jobId == null) return const ReaderStripeTest('none');
    try {
      if (result.via == 'wifi') {
        await api.readerStripeTest(r.id, jobId: jobId, amountMinor: amountMinor, card: result.cardJson);
      }
      final until = DateTime.now().add(const Duration(seconds: 20));
      var st = const ReaderStripeTest('none');
      while (DateTime.now().isBefore(until)) {
        final j = (await api.readerJobStatus(r.id, jobId))['job'];
        st = ReaderStripeTest.fromJson(j is Map && j['result'] is Map ? (j['result'] as Map)['stripe'] : null);
        if (st.state != 'pending' && st.state != 'none') return st;
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
      return st.state == 'none' ? ReaderStripeTest('error', message: tr('Stripe test mode did not answer in time.')) : st;
    } on TapApiError catch (e) {
      return ReaderStripeTest('error', message: e.message);
    }
  }

  /// Who is this card? An identify tap (firmware 0.7.0) through Vesopa: [purpose]
  /// member, loyalty, staff, enrol or any.
  static Future<ReaderResult> identify(TapApi api, PairedReader r, {required String purpose, String? prompt, void Function(String prompt, String via)? onPrompt, Future<void>? cancel}) =>
      run(api, r, kind: 'identify', purpose: purpose, prompt: prompt, onPrompt: onPrompt, cancel: cancel, limit: const Duration(seconds: 60));

  static final paired = ValueNotifier<List<PairedReader>>(const []);

  /// Reader id -> found on this Wi-Fi just now (Bonjour), by address.
  static final onWifi = ValueNotifier<Map<String, String>>(const {});

  /// How the paired reader is doing ([check]).
  static final link = ValueNotifier<ReaderLink>(const ReaderLink(ReaderReach.none));

  static Future<void>? _restored;
  static bool _searched = false;
  static const _store = FlutterSecureStorage();

  /// The paired reader, read from this device's storage and nothing more: as
  /// Go opens, so a card can be tapped on it from the first page. It does not
  /// look on the Wi-Fi, which is what makes an iPhone ask about the local
  /// network.
  static Future<void> restore() => _restored ??= _restore();

  /// The paired reader, and (once) a look for it on the Wi-Fi.
  static Future<void> load() async {
    await restore();
    if (_searched) return;
    _searched = true;
    unawaited(GoNsd.discover(_found));
  }

  static Future<void> _restore() async {
    try {
      final raw = await _store.read(key: _storeKey);
      if (raw != null && raw.isNotEmpty) {
        paired.value = [
          for (final r in (jsonDecode(raw) as List)) if (r is Map) PairedReader.fromJson(Map<String, dynamic>.from(r)),
        ];
        _linkFollows();
      }
    } catch (e) {
      debugPrint(tr('go.reader: could not read the paired readers: {0}', [e]));
    }
  }

  static Future<void>? _checkingNow;

  /// As Go opens, for the next test.
  @visibleForTesting
  static void debugReset() {
    _restored = _checkingNow = null;
    _searched = false;
    paired.value = const [];
    link.value = const ReaderLink(ReaderReach.none);
  }

  /// Asks the paired reader on the Wi-Fi, and Vesopa, whether it is there, and
  /// keeps the answer in [link]. One check at a time: whoever asks during one
  /// waits for that one.
  static Future<void> check(TapApi api) => _checkingNow ??= _check(api).whenComplete(() => _checkingNow = null);

  static Future<void> _check(TapApi api) async {
    final r = current;
    _linkFollows();
    if (r == null) return;
    final asked = _fromVesopa(api, r.id);
    final heard = await ping(r);
    final cloud = await asked;
    // Another reader, or none, since the question was asked.
    final now = current;
    if (now?.id != r.id) return _check(api);
    link.value = ReaderLink(
      heard?['keyed'] == true
          ? ReaderReach.wifi
          : cloud?['online'] == true
              ? ReaderReach.vesopa
              : heard != null
                  ? ReaderReach.otherDevice
                  : ReaderReach.offline,
      id: r.id,
      fw: (heard?['fw'] ?? cloud?['fw']) as String?,
      nfcBoard: heard?['pn532'] != false,
      cloud: cloud,
    );
    // Renamed in the back office, or moved on the Wi-Fi: this device follows.
    final name = PairedReader._named('${cloud?['name'] ?? ''}'.trim());
    final renamed = name.isNotEmpty && name != now!.name;
    final local = cloud?['local'];
    final moved = heard == null && local is Map && local['ip'] is String && local['ip'] != now!.host;
    if (!renamed && !moved) return;
    try {
      await save(now.copyWith(
        name: renamed ? name : null,
        host: moved ? local['ip'] as String : null,
        port: moved ? (local['port'] as num?)?.toInt() : null,
      ));
    } catch (e) {
      debugPrint('go.reader: could not keep the reader: $e');
    }
  }

  static Future<Map<String, dynamic>?> _fromVesopa(TapApi api, String id) async {
    try {
      return (await api.readers()).where((x) => x['reader_id'] == id).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  /// A reader just paired, changed or forgotten: nothing said of the last one
  /// stays.
  static void _linkFollows() {
    if (link.value.id == current?.id) return;
    link.value = current == null ? const ReaderLink(ReaderReach.none) : ReaderLink(ReaderReach.checking, id: current!.id);
  }

  static void _found(NsdScreen f) {
    if (f.mode != 'reader') return;
    onWifi.value = {...onWifi.value, f.id: f.host};
    final i = paired.value.indexWhere((r) => r.id == f.id);
    if (i >= 0 && (paired.value[i].host != f.host || paired.value[i].port != f.port)) {
      unawaited(save(paired.value[i].copyWith(host: f.host, port: f.port)));
    }
  }

  /// Look on the Wi-Fi again (Bonjour).
  static Future<void> rediscover() => GoNsd.discover(_found);

  static Future<void> _write(List<PairedReader> list) async {
    paired.value = list;
    _linkFollows();
    await _store.write(key: _storeKey, value: jsonEncode([for (final r in list) r.toJson()]));
  }

  /// Keeps one reader: one reader per Go device, so a new one replaces any other.
  static Future<void> save(PairedReader r) => _write([r]);

  static Future<void> forget(String id) => _write([for (final r in paired.value) if (r.id != id) r]);

  static PairedReader? get current => paired.value.isEmpty ? null : paired.value.first;

  /// A new pairing key: 32 random hex characters.
  static String newKey() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  // ---- Talking to it ---------------------------------------------------------

  static Uri _url(PairedReader r, String path) => Uri.parse('http://${r.host}:${r.port}$path');

  static final _crypto = <String, ReaderLanCrypto>{};
  static ReaderLanCrypto _sealer(PairedReader r) =>
      _crypto.putIfAbsent('${r.id}|${r.key}', () => ReaderLanCrypto(r.key, r.id));

  /// One request to the reader on the Wi-Fi, sealed (op: ping, job, status,
  /// cancel). Its answer opened, with `_status`; null when the reader does not
  /// answer, or answers with something this device did not seal.
  static Future<Map<String, dynamic>?> _secure(PairedReader r, String op, [Map<String, dynamic> fields = const {}, Duration timeout = const Duration(seconds: 2)]) async {
    if (r.host == null || r.host!.isEmpty) return null;
    try {
      final sealer = _sealer(r);
      final sealed = await sealer.seal({'op': op, ...fields});
      final res = await http
          .post(_url(r, '/v1/secure'), headers: {'Content-Type': 'application/json', 'Accept': 'application/json'}, body: jsonEncode(sealed.envelope))
          .timeout(timeout);
      final j = res.body.isEmpty ? null : jsonDecode(res.body);
      // Refused before it was opened (another device's key, too old, an older reader): plain.
      final opened = j is Map && j.containsKey('c') ? await sealer.open(j, sealed.nonce) : null;
      if (j is Map && j.containsKey('c') && opened == null) return null;
      final m = opened ?? (j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{});
      m['_status'] = res.statusCode;
      return m;
    } catch (_) {
      return null;
    }
  }

  /// Is it there on the Wi-Fi? Its /ping (no secrets in it), with `keyed`
  /// true only when it opened a request this device sealed. Null when it does
  /// not answer.
  static Future<Map<String, dynamic>?> ping(PairedReader r) async {
    if (r.host == null || r.host!.isEmpty) return null;
    Map<String, dynamic> m;
    try {
      final res = await http.get(_url(r, '/ping'), headers: {'Accept': 'application/json'}).timeout(const Duration(milliseconds: 1500));
      final j = jsonDecode(res.body);
      m = j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
    } catch (_) {
      return null;
    }
    // A reader too old to seal (firmware before 0.4.0) is used through Vesopa only.
    final sealed = m['secure'] == 1 ? await _secure(r, 'ping', const {}, const Duration(milliseconds: 1500)) : null;
    m['keyed'] = sealed != null && sealed['_status'] == 200 && sealed['keyed'] == true;
    return m;
  }

  /// Readers still being told that a job is off, by reader id.
  static final _lettingGo = <String, Future<void>>{};

  /// Cancel (owner, 2026-12-25: "sometimes the cancel button is not working"):
  /// it was said to the reader once, and lost when the reader was busy reading.
  /// Now the clerk has their answer at once, and the reader is told until it
  /// has heard. A new job waits for that, so it is not answered "busy".
  static void _letGo(TapApi api, PairedReader r, String id, {required bool wifi}) {
    Future<void> tell() async {
      for (var i = 0; i < 12; i++) {
        if (wifi) {
          final a = await _secure(r, 'cancel', {'id': id});
          if (a != null && a['_status'] == 200) return;
        } else {
          try {
            await api.cancelReaderJob(r.id, id);
            return;
          } on TapApiError catch (e) {
            if (e.status == 404) return;
          } catch (_) {
            // no network for a moment
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }

    late final Future<void> telling;
    telling = tell().whenComplete(() {
      if (identical(_lettingGo[r.id], telling)) _lettingGo.remove(r.id);
    });
    _lettingGo[r.id] = telling;
  }

  /// Asks the reader to read a card (`read`) or take a TEST payment (`pay`),
  /// on the Wi-Fi first and through Vesopa when that does not answer.
  /// [onPrompt] hears what the reader is asking for ("Tap a card or phone",
  /// "Unlock the phone ..."); [cancel] completing stops it.
  static Future<ReaderResult> run(
    TapApi api,
    PairedReader r, {
    required String kind,
    int amountMinor = 0,
    void Function(String prompt, String via)? onPrompt,
    Future<void>? cancel,
    Duration limit = const Duration(seconds: 70),
    String? purpose,
    String? prompt,
  }) async {
    // No time left (the card sheet passes what remains of its own window): start nothing, so the
    // reader is not left holding a job nobody waits for.
    if (limit <= Duration.zero) return ReaderResult('timeout', message: tr('No card was tapped.'));
    final id = const Uuid().v4();
    var cancelled = false;
    final pressed = Completer<void>();
    unawaited(cancel?.then((_) {
      cancelled = true;
      pressed.complete();
    }));
    // A turn of the loops below, cut short by Cancel.
    Future<void> turn(int ms) => Future.any([Future<void>.delayed(Duration(milliseconds: ms)), pressed.future]);
    ReaderResult off(String via) => ReaderResult('cancelled', message: tr('Cancelled'), via: via, jobId: id);
    // A cancel that has already happened lands here, before anything is started.
    await Future<void>.delayed(Duration.zero);
    if (cancelled) return ReaderResult('cancelled', message: tr('Cancelled'));
    // The last job was cancelled a moment ago: the reader lets go of it first.
    final before = _lettingGo[r.id];
    if (before != null) await Future.any([before, Future<void>.delayed(const Duration(seconds: 3)), pressed.future]);
    if (cancelled) return off('');
    final until = DateTime.now().add(limit);

    // 1. Straight to it on the venue's Wi-Fi. Not for identify: who a card belongs to is the
    // server's to say, so that tap goes through Vesopa (the live link: about as quick).
    final started = kind == 'identify' ? null : await _secure(r, 'job', {'id': id, 'kind': kind, 'amount_minor': amountMinor, 'currency': 'GBP'});
    if (started != null && started['_status'] == 200) {
      if (!cancelled) onPrompt?.call('${started['prompt'] ?? 'Tap a card or phone'}', 'wifi');
      var misses = 0;
      while (DateTime.now().isBefore(until)) {
        await turn(400);
        final s = cancelled ? null : await Future.any([_secure(r, 'status', {'id': id}), pressed.future.then((_) => null)]);
        if (cancelled) {
          _letGo(api, r, id, wifi: true);
          return off('wifi');
        }
        if (s == null || s['_status'] != 200) {
          if (++misses >= 8) return ReaderResult('error', message: tr('Lost the reader on the Wi-Fi. Check it is plugged in.'), via: 'wifi');
          continue;
        }
        misses = 0;
        if (s['state'] == 'done') return ReaderResult.fromJson(s['result'], via: 'wifi', jobId: id);
        if (s['prompt'] is String) onPrompt?.call(s['prompt'] as String, 'wifi');
      }
      // Out of time: let the reader go, as the server path does.
      _letGo(api, r, id, wifi: true);
      return ReaderResult('timeout', message: tr('No card was tapped.'), via: 'wifi');
    }
    if (started != null && started['_status'] == 401) {
      return ReaderResult('error', message: tr('This reader is paired to another device. Add it again in Settings, Vesopa Reader.'));
    }
    if (started != null && (started['_status'] == 409 || started['_status'] == 503)) {
      return ReaderResult('error', message: '${started['error'] ?? 'The reader is busy.'}', via: 'wifi');
    }

    // 2. Through the Vesopa server.
    try {
      await api.readerJob(r.id, id: id, kind: kind, amountMinor: amountMinor, purpose: purpose, prompt: prompt);
    } on TapApiError catch (e) {
      return ReaderResult('error', message: e.message, via: 'vesopa');
    }
    if (!cancelled) onPrompt?.call(kind == 'pay' ? tr('Tap a card or phone') : (prompt ?? tr('Tap a card')), 'vesopa');
    while (DateTime.now().isBefore(until)) {
      await turn(800);
      if (cancelled) {
        _letGo(api, r, id, wifi: false);
        return off('vesopa');
      }
      try {
        final j = (await api.readerJobStatus(r.id, id))['job'];
        if (j is Map && j['state'] == 'done') return ReaderResult.fromJson(j['result'], via: 'vesopa', jobId: id);
      } on TapApiError catch (e) {
        if (e.status == 404) return ReaderResult('error', message: tr('The reader lost the job.'), via: 'vesopa');
      }
    }
    _letGo(api, r, id, wifi: false);
    return ReaderResult('timeout', message: tr('No card was tapped.'), via: 'vesopa');
  }
}
