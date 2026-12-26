/// What must reach the back office even if the wifi drops: finished sales and
/// kitchen tickets. Kept on the phone (shared_preferences) until the server
/// takes them, and sent again with the same id, which both endpoints treat as
/// the same thing (a sale twice is one sale; a ticket twice is one ticket).
///
/// Each thing is its venue's, and only that venue's sign-in ever sends it
/// (2026-12-25): the server files a sale under whoever is signed in. What is
/// left when a device signs out waits here until it signs in there again.
///
/// Card payments are never queued: a tap needs Dojo there and then, and the
/// app says so rather than pretending.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

class Outbox {
  Outbox(this.api);
  final TapApi api;

  static const _key = 'vesopa_go_outbox';
  Future<void>? _sending;

  /// As last written: what there is to send when the store will not open.
  List<Map<String, dynamic>> _last = const [];

  Future<List<Map<String, dynamic>>> _read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return [];
      return [for (final e in jsonDecode(raw) as List) Map<String, dynamic>.from(e as Map)];
    } catch (_) {
      return [..._last];
    }
  }

  Future<void> _write(List<Map<String, dynamic>> items) async {
    _last = items;
    try {
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(items));
    } catch (_) {
      // no storage (tests, a full phone): it still goes while Go runs
    }
  }

  /// Changes take turns: a sale, its points and its voucher are queued in one
  /// go, and each wrote over the one before.
  Future<void> _turn = Future.value();
  Future<void> _change(List<Map<String, dynamic>> Function(List<Map<String, dynamic>> items) to) =>
      _turn = _turn.then((_) async => _write(to(await _read())));

  /// The venue [item] was made at: older versions wrote it only in the body.
  static String _venueOf(Map<String, dynamic> item) {
    final body = item['body'] as Map?;
    return '${item['office'] ?? body?['office'] ?? body?['email'] ?? ''}'.trim().toLowerCase();
  }

  bool _ours(Map<String, dynamic> item) => api.office != null && _venueOf(item) == api.office!.trim().toLowerCase();

  /// How many of the signed-in venue's are waiting.
  Future<int> pending() async {
    await _turn;
    return (await _read()).where(_ours).length;
  }

  /// The sales still waiting, by their ids.
  Future<Set<String>> sales() async {
    await _turn;
    return {for (final e in await _read()) if (e['path'] == '/till/orders') '${(e['body'] as Map?)?['id']}'};
  }

  /// What an older version queued without a venue is [office]'s, the one
  /// signed in when this version first starts.
  Future<void> adopt(String office) => _change((items) => [
        for (final e in items) _venueOf(e).isEmpty ? {...e, 'office': office} : e,
      ]);

  /// Queue [body] for [path] and try to send everything.
  Future<void> add(String path, Map<String, Object?> body) async {
    await keep(path, body);
    await flush();
  }

  /// Queue it only: done once it is on the device.
  Future<void> keep(String path, Map<String, Object?> body) {
    final item = {'path': path, 'body': body, 'office': ?api.office, 'at': DateTime.now().toIso8601String()};
    return _change((items) => [...items, item]);
  }

  /// A kitchen order this old is not worth cooking, as on the till: it is let go.
  static const _ticketLife = Duration(hours: 12);

  static bool _stale(Map<String, dynamic> item) {
    if (item['path'] != '/till/kitchen/tickets') return false;
    final at = DateTime.tryParse('${item['at'] ?? ''}');
    return at != null && DateTime.now().difference(at) > _ticketLife;
  }

  /// Send what is waiting, oldest first. With no connection, or the server down,
  /// it stops there. One the server itself fails on (a 500) stays for next time
  /// and the rest still go: a single ticket it could not store used to hold back
  /// every order and sale after it (2026-12-23).
  Future<void> flush() => _sending ??= _send().whenComplete(() => _sending = null);

  /// Not this item's fault: no connection, a sign-in the venue no longer takes,
  /// or a venue on hold. It stays, and so does everything behind it.
  static bool _notNow(int status) => const {0, 401, 402, 408, 429}.contains(status) || (status > 500 && status < 600);

  Future<void> _send() async {
    final tried = <String>{}; // each once a go, even if the phone cannot save
    while (true) {
      // Read each time: something may have been added while the last was sent,
      // or the device signed in somewhere else.
      await _turn;
      final item = (await _read()).where((e) => _ours(e) && !tried.contains(_mark(e))).firstOrNull;
      if (item == null) return;
      tried.add(_mark(item));
      if (!_stale(item)) {
        try {
          await api.post(item['path'] as String, Map<String, Object?>.from(item['body'] as Map));
        } on TapApiError catch (e) {
          // 409 duplicate: the server already has it. Other 4xx: it never will.
          if (_notNow(e.status)) return;
          if (e.status == 500) continue;
        }
      }
      await _change((items) => [for (final e in items) if (_mark(e) != _mark(item)) e]);
    }
  }

  static String _mark(Map<String, dynamic> item) => '${item['path']} ${(item['body'] as Map?)?['id']} ${item['at']}';
}
