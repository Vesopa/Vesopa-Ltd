/// Xero, from the till (2026-12-15): whether the venue's takings are reaching
/// its Xero organisation, and a key to send or resend a finished day.
///
/// The back office does everything else (vesopa_server/src/xero.js): the
/// connection, the accounts and the nightly send. The till never holds a Xero
/// token; it asks the back office with its terminal token, like every other
/// `/till/*` call (see data/events_api.dart, whose shape this copies).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../main.dart';
import 'session_controller.dart';
import 'package:vesopa_epos/l10n/tr.dart';

class XeroException implements Exception {
  XeroException(this.message, {this.status});

  final String message;
  final int? status;

  @override
  String toString() => message;
}

String? _text(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int? _int(Object? v) => switch (v) {
  num n => n.toInt(),
  String s => int.tryParse(s),
  _ => null,
};

/// One day (of one site) as the back office last left it.
@immutable
class XeroDay {
  const XeroDay({
    required this.day,
    required this.status,
    this.siteId = 0,
    this.grossMinor,
    this.paidMinor,
    this.message,
    this.creditNote = false,
  });

  /// `YYYY-MM-DD`, the trading day.
  final String day;

  /// sent | held | failed | empty | removed
  final String status;
  final int siteId;
  final int? grossMinor;
  final int? paidMinor;
  final String? message;
  final bool creditNote;

  bool get sent => status == 'sent';
  bool get needsLook => status == 'held' || status == 'failed' || status == 'removed';

  String get label => switch (status) {
    'sent' => tr('Sent'),
    'held' => tr('Needs a look'),
    'failed' => tr('Failed'),
    'empty' => tr('No sales'),
    'removed' => tr('Removed in Xero'),
    _ => status,
  };

  static XeroDay? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final day = _text(raw['day']);
    if (day == null) return null;
    return XeroDay(
      day: day.length >= 10 ? day.substring(0, 10) : day,
      status: _text(raw['status']) ?? 'unknown',
      siteId: _int(raw['site_id']) ?? 0,
      grossMinor: _int(raw['gross_minor']),
      paidMinor: _int(raw['paid_minor']),
      message: _text(raw['message']),
      creditNote: raw['type'] == 'ACCRECCREDIT',
    );
  }
}

@immutable
class XeroStatus {
  const XeroStatus({
    required this.connected,
    this.lost = false,
    this.organisation,
    this.lastError,
    this.mapped = false,
    this.days = const [],
  });

  final bool connected;

  /// Was connected, and Xero has since refused (disconnected in Xero, or the
  /// sign-in expired): the till says so until the back office reconnects.
  final bool lost;
  final String? organisation;
  final String? lastError;
  final bool mapped;

  /// Newest first, at most a week.
  final List<XeroDay> days;

  static const off = XeroStatus(connected: false);

  /// The most recent day that had sales, or null.
  XeroDay? get latest {
    for (final d in days) {
      if (d.status != 'empty') return d;
    }
    return null;
  }

  bool get anyNeedsLook => days.any((d) => d.needsLook);

  static XeroStatus fromJson(Object? raw) {
    if (raw is! Map) return off;
    final list = raw['days'];
    return XeroStatus(
      connected: raw['connected'] == true,
      lost: raw['status'] == 'expired',
      organisation: _text(raw['organisation']),
      lastError: _text(raw['last_error']),
      mapped: raw['mapped'] == true,
      days: [
        if (list is List)
          for (final d in list) ?XeroDay.fromJson(d),
      ],
    );
  }
}

class XeroRepository {
  XeroRepository({
    required this.apiBase,
    required this.terminalToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String apiBase;
  final String? terminalToken;
  final http.Client _client;

  bool get available => (terminalToken ?? '').isNotEmpty;

  Map<String, String> _headers({bool json = false}) => {
    'Authorization': tr('Bearer {0}', [terminalToken ?? '']),
    if (json) 'Content-Type': 'application/json',
  };

  static Object? _decode(http.Response res) {
    try {
      return jsonDecode(res.body);
    } catch (_) {
      return null;
    }
  }

  /// The venue's Xero state. A back office without Xero (404), or a till with
  /// no token, reads as "not connected": the key simply does not show.
  Future<XeroStatus> status() async {
    if (!available) return XeroStatus.off;
    final http.Response res;
    try {
      res = await _client
          .get(Uri.parse('$apiBase/till/xero/status'), headers: _headers())
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      return XeroStatus.off;
    }
    if (res.statusCode != 200) return XeroStatus.off;
    return XeroStatus.fromJson(_decode(res));
  }

  /// Send (or resend) [day], `YYYY-MM-DD`; yesterday when null. [force] sends
  /// a day the back office held because it did not add up.
  Future<List<XeroDay>> send({String? day, bool force = false}) async {
    if (!available) {
      throw XeroException(tr('This till has no terminal token. Sign it in to the venue again.'));
    }
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$apiBase/till/xero/send'),
            headers: _headers(json: true),
            body: jsonEncode({'day': ?day, 'force': force}),
          )
          .timeout(const Duration(seconds: 60));
    } catch (_) {
      throw XeroException(tr('The till could not reach the back office. Nothing was sent.'));
    }
    final decoded = _decode(res);
    if (res.statusCode >= 400) {
      throw XeroException(
        (decoded is Map ? _text(decoded['error']) : null) ??
            tr('The back office refused that ({0}).', [res.statusCode]),
        status: res.statusCode,
      );
    }
    final list = decoded is Map ? decoded['results'] : null;
    return [
      if (list is List)
        for (final d in list) ?XeroDay.fromJson(d),
    ];
  }
}

final xeroRepositoryProvider = Provider<XeroRepository>(
  (ref) => XeroRepository(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionControllerProvider).value?.terminalToken,
  ),
);

/// Refreshed by invalidating it (after a send, or when End of Day opens).
final xeroStatusProvider = FutureProvider<XeroStatus>(
  (ref) => ref.watch(xeroRepositoryProvider).status(),
);
