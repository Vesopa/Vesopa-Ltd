/// The live notification while a TV shows one of Vesopa's screens (owner,
/// 2026-12-24): what the server says of that TV, and the words for it.
///
/// Android only. The server's data message (vesopa_server/src/go_live.js) is read
/// here, with Go open or closed (go_push.dart), and drawn natively with the words
/// this makes, in Go's own language (packages/go_notice). On iPhone and iPad the
/// server updates a Live Activity instead, and none of this is used.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:go_notice/go_notice.dart';
import 'package:vesopa_go/config/constants.dart' show apiBase;
import 'package:vesopa_go/data/go_notify.dart';
import 'package:vesopa_go/l10n/tr.dart';

@immutable
class LiveCast {
  const LiveCast({required this.id, required this.tv, required this.role, required this.since, this.on = true, this.ready, this.making, this.act = const {}, this.at = 0});

  /// The cast's own id: the same TV given another screen keeps it.
  final String id;
  final String tv;

  /// kitchen, customer or nowplaying.
  final String role;

  /// Unix seconds.
  final int since;

  /// False when the TV is off, or shows something else.
  final bool on;

  /// The orders, or null when nobody has said yet.
  final int? ready, making;

  /// What each button sends to the server: signed there, for this TV only.
  final Map<String, String> act;

  /// When the server said it, in milliseconds; 0 is this phone.
  final int at;

  /// The server's data message, or null for any other.
  static LiveCast? from(Map<String, dynamic> data, {DateTime? sent}) {
    if (data['kind'] != 'live.cast') return null;
    final id = '${data['id'] ?? ''}';
    if (id.isEmpty) return null;
    int? whole(String key) => int.tryParse('${data[key] ?? ''}');
    return LiveCast(
      id: id,
      on: '${data['on']}' == '1',
      tv: '${data['tv'] ?? ''}',
      role: '${data['role'] ?? ''}',
      since: whole('since') ?? 0,
      ready: whole('ready'),
      making: whole('making'),
      act: _acts(data['act']),
      at: sent?.millisecondsSinceEpoch ?? 1,
    );
  }

  /// This phone has just put [role] on [tv], and [answer] is what the server
  /// said to it. Null from a server that does not know of these yet.
  static LiveCast? begun(Map<String, dynamic> answer, {required String tv, required String role, DateTime? now}) {
    final id = '${answer['id'] ?? ''}';
    final act = _acts(answer['act']);
    if (id.isEmpty || act.isEmpty) return null;
    return LiveCast(id: id, tv: tv, role: role, since: (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000, act: act);
  }

  static Map<String, String> _acts(Object? raw) {
    var said = raw;
    if (said is String) {
      try {
        said = jsonDecode(said);
      } catch (_) {
        return const {};
      }
    }
    return said is Map ? {for (final e in said.entries) if (e.value is String && e.value != '') '${e.key}': e.value as String} : const {};
  }

  static Map<String, String> get _names => {'kitchen': tr('Kitchen Display'), 'customer': tr('Customer Display'), 'nowplaying': tr('Music')};

  /// "Kitchen Display on Counter TV".
  String titleFor(String role) => tr('{0} on {1}', [_names[role] ?? 'Vesopa', tv]);
  String get title => titleFor(role);

  /// "5 orders: 2 ready, 3 being made".
  String get orders {
    final r = ready, m = making;
    if (r == null || m == null) return '';
    final all = r + m;
    if (all == 0) return tr('No orders waiting');
    if (all == 1) return r == 1 ? tr('1 order, ready') : tr('1 order, being made');
    if (m == 0) return tr('{0} orders, all ready', [all]);
    if (r == 0) return tr('{0} orders, all being made', [all]);
    return tr('{0} orders: {1} ready, {2} being made', [all, r, m]);
  }

  /// In the bar at the top of the phone: "3 orders", or nothing.
  String get chip {
    final all = (ready ?? 0) + (making ?? 0);
    return all == 0 ? '' : all == 1 ? tr('1 order') : tr('{0} orders', [all]);
  }

  /// The bar's pieces, (ready, being made): one for each order, and past
  /// [most] in proportion, with neither kind lost.
  static (int, int) pieces(int ready, int making, {int most = 12}) {
    final all = ready + making;
    if (all <= most) return (ready, making);
    final r = (most * ready / all).round().clamp(ready > 0 ? 1 : 0, making > 0 ? most - 1 : most);
    return (r, most - r);
  }

  /// All that is drawn, words and all: a button changes it with Go closed.
  Map<String, Object?> get notice {
    final (r, m) = pieces(ready ?? 0, making ?? 0);
    return {
      'id': id,
      'tv': tv,
      'role': role,
      'since': since,
      'at': at,
      'api': apiBase,
      'act': act,
      'about': tr('On the TV'),
      'titles': {for (final r in _names.keys) r: titleFor(r)},
      'text': orders,
      'chip': chip,
      'readyParts': r,
      'makingParts': m,
      'buttons': {'kitchen': tr('Kitchen'), 'customer': tr('Customer'), 'nowplaying': tr('Music'), 'stop': tr('Stop')},
      'wait': tr('One moment…'),
      'no': tr('No answer. Check the internet, then press it again.'),
      'late': tr('These buttons have run out. Choose the TV again in Vesopa Go.'),
    };
  }

  /// Shows it, or takes it away when the TV is off, or its switch in Settings is
  /// (go_notify.dart). Switched off it is not closed for good (0, "this phone
  /// did"): it may be switched on again while the TV is still on.
  Future<void> tell() async {
    if (on && GoNotify.on(GoNotify.tv)) {
      await GoNoticeChannel.show(notice);
    } else {
      await GoNoticeChannel.over(id: id, at: on && at == 0 ? DateTime.now().millisecondsSinceEpoch : at);
    }
  }
}
