/// Sending a fired bill to the kitchen *screens*, as opposed to its printers.
///
/// The other half of [KitchenPrinting]. Which stations come here rather than
/// out on paper is a back-office setting — see [KitchenDelivery] — and nothing
/// about the routing itself changes: the same six stations, set on the same
/// products, in the same place.
///
/// One ticket per fire, not one per station. A printer needs a ticket each
/// because paper cannot be filtered; a screen can, so everything that fired
/// travels once and each screen draws the lines for the stations it watches.
/// That is what makes one order one card on a small kitchen's single screen,
/// and the same order appear on both the grill and the fryer screens — carrying
/// only their own lines — in a large one.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'lan/lan_service.dart';

import 'local/database.dart';
import 'modifier_layout.dart';
import 'package:vesopa_epos/l10n/tr.dart';


/// One item on a kitchen ticket.
class KitchenTicketLine {
  const KitchenTicketLine({
    this.isModifier = false,
    required this.id,
    required this.quantity,
    required this.name,
    required this.stations,
    this.note,
    this.pluId,
  });

  final String id;
  final double quantity;
  final String name;

  /// Which product this is, so the server can take an allergen snapshot for
  /// the board.
  ///
  /// The till does not send the allergens themselves. It could — it holds the
  /// catalogue — but a ticket queued on a till that has been offline since
  /// Tuesday would then carry Tuesday's declaration, and a declaration about
  /// food is the last thing that should be served from a stale cache. The PLU
  /// is stable; the server reads what the catalogue says at the moment the
  /// ticket lands. See src/kitchen.js.
  final int? pluId;

  /// The modifier, shown in red on the board: "no tomato", "extra sausage".
  /// The one thing on the card that is not the recipe, and the reason a ticket
  /// gets read at all.
  final String? note;

  /// The screen-bound stations this line goes to. Only those: a line that also
  /// goes to a printer carries the printer's station in its routing, but there
  /// is no screen watching it and listing it here would leave the ticket open
  /// forever, waiting to be bumped by nobody.
  final Set<String> stations;

  /// Whether this line is an answer about the line above it — "Rare", "Dash
  /// Coke" — rather than a dish of its own. Drawn under its item on the board,
  /// the way a note already is.
  final bool isModifier;

  Map<String, dynamic> toJson() => {
    'id': id,
    'quantity': quantity,
    'name': name,
    if (pluId != null) 'plu_id': pluId,
    if (note != null && note!.isNotEmpty) 'note': note,
    if (isModifier) 'is_modifier': true,
    'stations': stations.join(','),
  };

  factory KitchenTicketLine.fromJson(Map<String, dynamic> j) =>
      KitchenTicketLine(
        id: j['id'] as String,
        quantity: (j['quantity'] as num).toDouble(),
        name: j['name'] as String,
        pluId: (j['plu_id'] as num?)?.toInt(),
        note: j['note'] as String?,
        isModifier: j['is_modifier'] == true || j['is_modifier'] == 1,
        stations: {
          for (final s in '${j['stations'] ?? ''}'.split(','))
            if (s.trim().isNotEmpty) s.trim(),
        },
      );
}

/// A bill as the kitchen sees it.
class KitchenTicket {
  const KitchenTicket({
    required this.id,
    required this.office,
    required this.orderId,
    required this.kind,
    required this.placedAt,
    required this.lines,
    this.ticketNo,
    this.tableNumber,
    this.roomName,
    this.staffName,
    this.covers,
    this.note,
    this.terminal,
  });

  /// Minted here, and the server's idempotency key — exactly as an order id is.
  /// A till retrying after a dropped connection re-sends the same id and the
  /// kitchen does not get the order twice, which matters more here than it does
  /// for a sale: a duplicated sale is a figure to correct, a duplicated ticket
  /// is food that gets cooked.
  final String id;

  final String office;
  final String orderId;

  /// What a chef reads out and a clerk can find. See [shortRef].
  final String? ticketNo;

  /// sale | table | reprint.
  final String kind;

  /// When the till fired it, not when it reached the server. The two differ by
  /// the length of an outage, and the board's elapsed clock counts from this
  /// one — a ticket held up by the network is *late*, and hiding that is the
  /// one thing a kitchen board must not do.
  final DateTime placedAt;

  final int? tableNumber;
  final String? roomName;
  final String? staffName;
  final int? covers;
  final String? note;

  /// The till that fired it (2026-11-04). The server and the screens place
  /// the ticket in that till's site, so a venue's kitchens each get their own
  /// sites' orders.
  final String? terminal;

  final List<KitchenTicketLine> lines;

  /// The same ticket, naming the till that fired it.
  KitchenTicket from(String? till) => KitchenTicket(
    id: id,
    office: office,
    orderId: orderId,
    kind: kind,
    placedAt: placedAt,
    lines: lines,
    ticketNo: ticketNo,
    tableNumber: tableNumber,
    roomName: roomName,
    staffName: staffName,
    covers: covers,
    note: note,
    terminal: till,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'office': office,
    'order_id': orderId,
    if (ticketNo != null) 'ticket_no': ticketNo,
    'kind': kind,
    'placed_at': placedAt.toUtc().toIso8601String(),
    if (tableNumber != null) 'table_number': tableNumber,
    if (roomName != null) 'room_name': roomName,
    if (staffName != null) 'staff_name': staffName,
    if (covers != null) 'covers': covers,
    if (note != null && note!.isNotEmpty) 'note': note,
    if (terminal != null) 'terminal': terminal,
    'lines': lines.map((l) => l.toJson()).toList(),
  };

  factory KitchenTicket.fromJson(Map<String, dynamic> j) => KitchenTicket(
    id: j['id'] as String,
    office: j['office'] as String,
    orderId: j['order_id'] as String,
    ticketNo: j['ticket_no'] as String?,
    kind: j['kind'] as String? ?? 'sale',
    placedAt: DateTime.parse(j['placed_at'] as String).toLocal(),
    tableNumber: (j['table_number'] as num?)?.toInt(),
    roomName: j['room_name'] as String?,
    staffName: j['staff_name'] as String?,
    covers: (j['covers'] as num?)?.toInt(),
    note: j['note'] as String?,
    terminal: j['terminal'] as String?,
    lines: ((j['lines'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .map(KitchenTicketLine.fromJson)
        .toList(),
  );

  /// A short, sayable reference for an order, from its UUID.
  ///
  /// The till has no running order number and inventing one would need a
  /// counter that survives a reinstall, agrees across four terminals, and does
  /// not restart at 1 every morning in the middle of a service. The last six
  /// hex characters of the id do the actual job — "is this the ticket you
  /// mean?" across a pass, and something a clerk can search for — without any
  /// of that machinery.
  static String shortRef(String orderId) {
    final clean = orderId.replaceAll('-', '');
    if (clean.length <= 6) return clean.toUpperCase();
    return clean.substring(clean.length - 6).toUpperCase();
  }
}

/// What one send did.
class KitchenScreenResult {
  const KitchenScreenResult({
    required this.stations,
    this.delivered = false,
    this.queued = false,
    this.error,
  });

  /// The screen-bound stations this ticket was for.
  final Set<String> stations;

  /// It reached the server, and so the screens.
  final bool delivered;

  /// It did not, and is being kept to try again. Not a failure the clerk needs
  /// to act on — see [KitchenScreenSender.flush].
  final bool queued;

  final String? error;

  /// One line for the till's status chip.
  String get summary {
    if (delivered) return tr('Sent to the kitchen screens.');
    if (queued) {
      return tr('Kitchen screens are unreachable — the ticket will be sent when the link comes back.');
    }
    return tr('Could not reach the kitchen screens: {0}', [error ?? 'unknown error']);
  }
}

/// Posts tickets to the back office, and keeps the ones that did not land.
///
/// **The queue is not the outbox, and deliberately.** A sale that fails to reach
/// the server waits in the till's Drift outbox indefinitely, because unrecorded
/// money is a problem that stays a problem. A kitchen ticket is the opposite: a
/// ticket delivered forty minutes late is worse than one never delivered,
/// because somebody will cook it, and the customer it was for left before it
/// arrived.
///
/// So this queue is small, lives in preferences, and throws away anything older
/// than [ttl]. It survives a restart and a flaky minute of network. It does not
/// survive a service, and it is not supposed to.
/// The local link's channel for kitchen tickets (lan/lan_link.dart).
const kitchenLanChannel = 'kitchen';

/// How one post of a ticket went.
enum KitchenPost {
  /// The server has it (2xx; 200 is "already had it").
  delivered,

  /// Not now: no network, a timeout, the server restarting (5xx), or asked
  /// to slow down (408, 429). Kept and tried again.
  retry,

  /// The server understood it and said no (any other 4xx). Dropped.
  rejected,
}

/// Whether a status from the back office is worth trying again (bug hunt
/// 2026-12-10, id 21): 5xx is nginx answering while the server restarts on a
/// deploy, or a database blip; 408 and 429 are "not now". Anything else in
/// the 4xx range is a real no.
KitchenPost kitchenPostFor(int status) {
  if (status >= 200 && status < 300) return KitchenPost.delivered;
  if (status >= 500 || status == 408 || status == 429) return KitchenPost.retry;
  if (status >= 400) return KitchenPost.rejected;
  // 1xx/3xx: nothing a ticket post should get. Kept, not lost.
  return KitchenPost.retry;
}

class KitchenScreenSender {
  KitchenScreenSender({
    required this.apiBase,
    required this.office,
    this.terminal,
    this.terminalToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String apiBase;
  final String office;

  /// This till's name, stamped on every ticket it sends (2026-11-04).
  final String? terminal;

  /// The till's terminal token, sent so the back office knows the ticket is
  /// this venue's own till (1.16.66). Null on a till signed in before tokens.
  final String? terminalToken;
  final http.Client _client;

  static const _queueKey = 'vesopa_kitchen_queue';

  /// How long a ticket is worth retrying for. Ten minutes is roughly how long a
  /// kitchen will still recognise an order as one it has not started.
  static const ttl = Duration(minutes: 10);

  /// Bounded so a terminal that has been off the network for an hour cannot
  /// fill its preferences with food nobody is going to cook.
  static const _maxQueued = 300;

  /// A ticket the local link put on the screens is being cooked whatever the
  /// internet does, so it is only waiting to be recorded: kept through a whole
  /// outage and sent when the internet is back (2026-11-02). [ttl] protects a
  /// kitchen from food nobody wants; this one has already had it.
  static const ttlOnLink = Duration(hours: 12);

  /// Every read-modify-write of the queue runs one at a time, on every sender
  /// in the app (the provider can rebuild one while another is mid-flush).
  ///
  /// The flush used to write back the list it had read before posting, so a
  /// ticket queued while it was posting was overwritten and never cooked (bug
  /// hunt 2026-12-10, id 20).
  static Future<void> _lock = Future.value();

  static Future<T> _locked<T>(Future<T> Function() body) {
    final result = _lock.then((_) => body());
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// One flush at a time; a second asked for while one runs waits for it.
  static Future<void>? _flushing;

  /// After a failed try the queue waits a little longer each time before the
  /// next flush hammers a server that is restarting: 5 s, 10 s, 20 s, up to a
  /// minute. A new ticket still goes straight away.
  static int _failures = 0;
  static DateTime? _notBefore;

  @visibleForTesting
  static void resetForTest() {
    _lock = Future.value();
    _flushing = null;
    _failures = 0;
    _notBefore = null;
  }

  static void _backOff() {
    _failures++;
    final seconds = (5 * (1 << (_failures - 1).clamp(0, 4))).clamp(5, 60);
    _notBefore = DateTime.now().add(Duration(seconds: seconds));
  }

  static void _recovered() {
    _failures = 0;
    _notBefore = null;
  }

  /// Send [ticket], queueing it if the server cannot be reached.
  ///
  /// Never throws. By the time this runs the sale is recorded or the table is
  /// saved, and a kitchen screen that is switched off must not be able to undo
  /// either.
  Future<KitchenScreenResult> send(KitchenTicket ticket) async {
    if (ticket.terminal == null && terminal != null) ticket = ticket.from(terminal);
    final stations = {for (final l in ticket.lines) ...l.stations};
    if (ticket.lines.isEmpty || stations.isEmpty) {
      return KitchenScreenResult(stations: const {});
    }

    // Straight to the kitchen screens over the venue's own network as well
    // (2026-10-27): there in milliseconds, and there when the internet is not.
    // The screens match it to the back office's copy by its id.
    final onLink = LanService.instance.publish(
      kitchenLanChannel,
      {'op': 'ticket', 'ticket': ticket.toJson()},
      log: true,
    );

    KitchenPost outcome;
    Object? error;
    try {
      outcome = await _post(ticket);
    } catch (e) {
      outcome = KitchenPost.retry;
      error = e;
    }
    switch (outcome) {
      case KitchenPost.delivered:
        _recovered();
        // A ticket got through, so the link is up: anything waiting can go now
        // rather than at the next fire, which on a quiet table service could be
        // an hour away.
        // Errors are swallowed rather than left to reach the zone: this is
        // best-effort catch-up and an unhandled one takes the isolate down on
        // some platforms.
        unawaited(flush().catchError((Object _) {}));
        return KitchenScreenResult(stations: stations, delivered: true);
      case KitchenPost.rejected:
        return KitchenScreenResult(
          stations: stations,
          error: tr('the back office rejected it'),
        );
      case KitchenPost.retry:
        // Kept and tried again: a 502 while the server restarts used to lose
        // the ticket for good (bug hunt 2026-12-10, id 21).
        await _queue(ticket, onLink: onLink);
        return KitchenScreenResult(
          stations: stations,
          // On the screens already when the local link carried it.
          delivered: onLink,
          queued: true,
          error: error == null ? tr('the back office is busy') : '$error',
        );
    }
  }

  /// Try everything that is waiting, dropping whatever has gone stale.
  ///
  /// Called after a successful send and from the sync service when the link
  /// comes back. Silent: this runs in the background and there is nobody to
  /// tell.
  Future<void> flush() {
    final running = _flushing;
    if (running != null) return running;
    final next = _flushOnce().whenComplete(() => _flushing = null);
    _flushing = next;
    return next;
  }

  Future<void> _flushOnce() async {
    final wait = _notBefore;
    if (wait != null && DateTime.now().isBefore(wait)) return;

    final prefs = await SharedPreferences.getInstance();
    final queued = await _locked(() async => _read(prefs));
    if (queued.isEmpty) return;

    final now = DateTime.now();
    // Only these ids leave the queue: delivered, refused, or too old. The
    // queue is read again before they are taken out, so a ticket queued while
    // this was posting stays (id 20).
    final done = <String>{};

    for (final entry in queued) {
      // Too old to be worth cooking. Dropped rather than sent.
      if (now.difference(entry.ticket.placedAt) > entry.ttl) {
        done.add(entry.ticket.id);
        continue;
      }
      KitchenPost outcome;
      try {
        outcome = await _post(entry.ticket);
      } catch (_) {
        outcome = KitchenPost.retry;
      }
      if (outcome == KitchenPost.retry) {
        // Still unreachable, or the server is not ready. Keep this one and
        // everything after it, and stop: the rest will fail the same way, and
        // hammering a server from every till in the venue is how a back
        // office that is merely slow becomes a back office that is down.
        _backOff();
        break;
      }
      // Delivered, or refused for good (the server understood us and said
      // no), so it is not retried forever.
      if (outcome == KitchenPost.delivered) _recovered();
      done.add(entry.ticket.id);
    }

    if (done.isEmpty) return;
    await _locked(() async {
      final current = _read(prefs)..removeWhere((e) => done.contains(e.ticket.id));
      await _write(prefs, current);
    });
  }

  /// How many tickets are waiting. Shown on the till's kitchen settings card so
  /// a manager can see the backlog rather than guess at it.
  Future<int> pending() async {
    final prefs = await SharedPreferences.getInstance();
    return _read(prefs).where((e) {
      return DateTime.now().difference(e.ticket.placedAt) <= e.ttl;
    }).length;
  }

  Future<KitchenPost> _post(KitchenTicket ticket) async {
    final token = terminalToken;
    final res = await _client
        .post(
          Uri.parse('$apiBase/till/kitchen/tickets'),
          headers: {
            'Content-Type': 'application/json',
            if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode(ticket.toJson()),
        )
        // Short, and shorter than the sale push. Nobody is waiting on this and
        // the ticket is queued on failure, so a slow server should give the
        // clerk their screen back rather than hold it.
        .timeout(const Duration(seconds: 5));

    // 2xx of any flavour. 200 is "already had it" — which is a success, and the
    // whole point of the ticket id being the idempotency key.
    return kitchenPostFor(res.statusCode);
  }

  Future<void> _queue(KitchenTicket ticket, {bool onLink = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await _locked(() async {
      final queued = _read(prefs)
        ..removeWhere((e) => e.ticket.id == ticket.id)
        ..add(_QueuedTicket(ticket, onLink: onLink));

      // Oldest first out, because the oldest is the one closest to being useless.
      while (queued.length > _maxQueued) {
        queued.removeAt(0);
      }
      await _write(prefs, queued);
    });
  }

  List<_QueuedTicket> _read(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(_queueKey);
      if (raw == null || raw.isEmpty) return [];
      return (jsonDecode(raw) as List)
          .cast<Map<String, dynamic>>()
          .map((j) => _QueuedTicket(KitchenTicket.fromJson(j), onLink: j['on_link'] == true))
          .toList();
    } catch (_) {
      // A corrupt queue must not stop the till firing the *next* ticket, and
      // there is nothing in it worth recovering by hand.
      return [];
    }
  }

  Future<void> _write(SharedPreferences prefs, List<_QueuedTicket> queue) async {
    if (queue.isEmpty) {
      await prefs.remove(_queueKey);
      return;
    }
    await prefs.setString(
      _queueKey,
      jsonEncode([
        for (final e in queue) {...e.ticket.toJson(), if (e.onLink) 'on_link': true},
      ]),
    );
  }
}

class _QueuedTicket {
  const _QueuedTicket(this.ticket, {this.onLink = false});
  final KitchenTicket ticket;

  /// Already on the kitchen screens over the local link.
  final bool onLink;

  Duration get ttl => onLink ? KitchenScreenSender.ttlOnLink : KitchenScreenSender.ttl;
}

/// Compose the ticket for one fire.
///
/// Split out of the sender so the shape of a ticket is decided in one place and
/// can be tested without a server: given an order, its lines, the routing and
/// which stations are on screens, this is the ticket that goes.
KitchenTicket buildKitchenTicket({
  required String id,
  required String office,
  required Order order,
  required List<OrderLine> lines,
  required Map<String, Set<String>> routesByLine,
  required Set<String> screenStations,
  required String kind,
  String? roomName,
  String? staffName,
}) {
  final ticketLines = <KitchenTicketLine>[];

  // In reading order, so `seq` on the server puts each answer straight after
  // the dish it belongs to. A kitchen reads a ticket top to bottom.
  for (final line in orderWithModifiers(
    lines,
    idOf: (l) => l.id,
    parentOf: (l) => l.parentLineId,
  )) {
    final routed = routesByLine[line.id] ?? const <String>{};
    final onScreens = routed.intersection(screenStations);
    // Nothing on a screen watches this item. It still prints, if it is routed
    // to a printer — that is the other half of the fire — but it does not
    // belong on this ticket.
    if (onScreens.isEmpty) continue;

    ticketLines.add(
      KitchenTicketLine(
        id: line.id,
        quantity: line.quantity,
        name: line.name,
        pluId: line.pluId,
        note: line.notes,
        isModifier: line.parentLineId != null,
        stations: onScreens,
      ),
    );
  }

  return KitchenTicket(
    id: id,
    office: office,
    orderId: order.id,
    ticketNo: KitchenTicket.shortRef(order.id),
    kind: kind,
    // The moment the clerk pressed the key, not the moment the POST is made.
    placedAt: DateTime.now(),
    tableNumber: order.tableNumber,
    roomName: roomName,
    staffName: staffName ?? order.staffName,
    covers: order.covers,
    note: order.notes,
    lines: ticketLines,
  );
}
