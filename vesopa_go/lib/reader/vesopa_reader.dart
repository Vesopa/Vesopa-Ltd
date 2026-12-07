/// Vesopa Reader: an ESP32 + PN532 NFC reader paired to this Go device
/// (owner, 2026-12-07: "Wi-Fi mode must needed from now on ... It should
/// connect with Bluetooth discovery from the Go app ... Vesopa Reader
/// Connect"). Firmware and protocol: vesopa_go/vesopa_reader/README.md.
///
/// Set up over Bluetooth (reader_ble.dart), then used over Wi-Fi: first
/// straight to the reader on the venue's network (found by Bonjour/NSD as
/// `_vesopago._tcp` with mode `reader`, port 8787, keyed with the pairing key
/// this device gave it), else through the Vesopa server
/// (vesopa_server/src/vesopa_reader.js). One reader per Go device.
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

const _storeKey = 'vesopa_go_readers';

class PairedReader {
  const PairedReader({required this.id, required this.name, required this.key, this.host, this.port = 8787});

  factory PairedReader.fromJson(Map<String, dynamic> j) => PairedReader(
        id: '${j['id']}',
        name: '${j['name'] ?? 'Vesopa Reader'}',
        key: '${j['key']}',
        host: j['host'] as String?,
        port: j['port'] is num ? (j['port'] as num).toInt() : 8787,
      );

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
  const ReaderResult(this.status, {this.scheme, this.last4, this.expiry, this.label, this.wallet = false, this.phone = false, this.uid, this.message, this.via});

  factory ReaderResult.fromJson(Object? j, {String? via}) {
    if (j is! Map) return ReaderResult('error', message: 'The reader did not say.', via: via);
    final c = j['card'] is Map ? Map<String, dynamic>.from(j['card'] as Map) : const <String, dynamic>{};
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
    );
  }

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

/// This device's readers, and the way to them.
class VesopaReaders {
  VesopaReaders._();

  static final paired = ValueNotifier<List<PairedReader>>(const []);

  /// Reader id -> found on this Wi-Fi just now (Bonjour), by address.
  static final onWifi = ValueNotifier<Map<String, String>>(const {});

  static bool _loaded = false;
  static const _store = FlutterSecureStorage();

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await _store.read(key: _storeKey);
      if (raw != null && raw.isNotEmpty) {
        paired.value = [
          for (final r in (jsonDecode(raw) as List)) if (r is Map) PairedReader.fromJson(Map<String, dynamic>.from(r)),
        ];
      }
    } catch (e) {
      debugPrint('go.reader: could not read the paired readers: $e');
    }
    unawaited(GoNsd.discover(_found));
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

  static Future<Map<String, dynamic>?> _local(PairedReader r, String method, String path, {Object? body, Duration timeout = const Duration(seconds: 2)}) async {
    if (r.host == null || r.host!.isEmpty) return null;
    try {
      final req = http.Request(method, _url(r, path))
        ..headers['Authorization'] = 'Bearer ${r.key}'
        ..headers['Accept'] = 'application/json';
      if (body != null) {
        req.headers['Content-Type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      final res = await http.Response.fromStream(await req.send().timeout(timeout));
      final j = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body);
      final m = j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
      m['_status'] = res.statusCode;
      return m;
    } catch (_) {
      return null;
    }
  }

  /// Is it there on the Wi-Fi? Its /ping, or null when it does not answer.
  static Future<Map<String, dynamic>?> ping(PairedReader r) => _local(r, 'GET', '/ping', timeout: const Duration(milliseconds: 1500));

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
  }) async {
    final id = const Uuid().v4();
    var cancelled = false;
    unawaited(cancel?.then((_) => cancelled = true));
    final until = DateTime.now().add(limit);

    // 1. Straight to it on the venue's Wi-Fi.
    final started = await _local(r, 'POST', '/job', body: {'id': id, 'kind': kind, 'amount_minor': amountMinor, 'currency': 'GBP'});
    if (started != null && started['_status'] == 200) {
      onPrompt?.call('${started['prompt'] ?? 'Tap a card or phone'}', 'wifi');
      var misses = 0;
      var cancelSent = false;
      while (DateTime.now().isBefore(until)) {
        if (cancelled && !cancelSent) {
          cancelSent = true;
          await _local(r, 'POST', '/job/cancel?id=$id');
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
        final s = await _local(r, 'GET', '/job?id=$id');
        if (s == null || s['_status'] != 200) {
          if (++misses >= 8) return const ReaderResult('error', message: 'Lost the reader on the Wi-Fi. Check it is plugged in.', via: 'wifi');
          continue;
        }
        misses = 0;
        if (s['state'] == 'done') return ReaderResult.fromJson(s['result'], via: 'wifi');
        if (s['prompt'] is String) onPrompt?.call(s['prompt'] as String, 'wifi');
      }
      return const ReaderResult('timeout', message: 'No card was tapped.', via: 'wifi');
    }
    if (started != null && started['_status'] == 401) {
      return const ReaderResult('error', message: 'This reader is paired to another device. Add it again from Vesopa Reader Connect.');
    }
    if (started != null && (started['_status'] == 409 || started['_status'] == 503)) {
      return ReaderResult('error', message: '${started['error'] ?? 'The reader is busy.'}', via: 'wifi');
    }

    // 2. Through the Vesopa server.
    try {
      await api.readerJob(r.id, id: id, kind: kind, amountMinor: amountMinor);
    } on TapApiError catch (e) {
      return ReaderResult('error', message: e.message, via: 'vesopa');
    }
    onPrompt?.call(kind == 'pay' ? 'Tap a card or phone' : 'Tap a card', 'vesopa');
    var cancelSent = false;
    while (DateTime.now().isBefore(until)) {
      if (cancelled && !cancelSent) {
        cancelSent = true;
        try {
          await api.cancelReaderJob(r.id, id);
        } on TapApiError {
          // asked again on the next turn of the loop
          cancelSent = false;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
      try {
        final j = (await api.readerJobStatus(r.id, id))['job'];
        if (j is Map && j['state'] == 'done') return ReaderResult.fromJson(j['result'], via: 'vesopa');
      } on TapApiError catch (e) {
        if (e.status == 404) return ReaderResult('error', message: 'The reader lost the job.', via: 'vesopa');
      }
    }
    try {
      await api.cancelReaderJob(r.id, id);
    } on TapApiError {
      // it runs out on the server by itself
    }
    return const ReaderResult('timeout', message: 'No card was tapped.', via: 'vesopa');
  }
}
