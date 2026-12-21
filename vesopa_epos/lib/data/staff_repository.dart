import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'local/database.dart';
import 'till_permissions.dart';
import 'lan/lan_catalogue.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Why a staff list could not be pulled, in words a manager standing at the
/// till can act on.
class StaffSyncFailed implements Exception {
  StaffSyncFailed(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The venue's staff, and the PIN check that signs them on.
///
/// Two rules shape this class:
///
///  1. **The check is local.** A till that could only verify a PIN online would
///     stop selling the moment the broadband dropped — with the idle lock on,
///     it would not even open. So the list is cached in SQLite and every check
///     reads the cache.
///
///  2. **The pull is authenticated.** The rest of the till's sync uses public
///     `?office=` routes, which is fine for a product list and not remotely
///     fine for credentials. This one route goes out with the terminal token
///     from commissioning, so knowing a venue's contact email is not enough to
///     download its PINs.
class StaffRepository {
  StaffRepository({
    required this.apiBase,
    required this.db,
    required this.terminalToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String apiBase;
  final AppDatabase db;

  /// Null on a terminal commissioned before v1.3.1.0.
  final String? terminalToken;

  final http.Client _client;

  /// Every member of staff who may sign on, as the till last saw them.
  Future<List<StaffData>> all() =>
      (db.select(db.staff)..orderBy([(s) => OrderingTerm(expression: s.pluid)]))
          .get();

  Future<bool> get isEmpty async => (await all()).isEmpty;

  /// Pull the list and replace the cache.
  ///
  /// Replaced wholesale rather than merged: someone removed in the back office
  /// must stop being able to sign on, and a merge would leave their row (and
  /// their PIN) working on the terminal indefinitely.
  ///
  /// The write is a single transaction, so a failure part-way cannot leave the
  /// till with an empty staff table and no way in.
  Future<void> sync({Duration timeout = const Duration(seconds: 10)}) async {
    final token = terminalToken;
    if (token == null) {
      throw StaffSyncFailed(
        tr('This terminal was set up before staff sign-on existed. Sign the till in again from Settings to enable it.'),
      );
    }

    final http.Response res;
    try {
      // The back office, or the main till's copy when it cannot be reached.
      res = await LanCatalogue.instance.fetch(
        'staff',
        () => _client
            .get(
              // `features=training`: this till keeps a trainee's sales to itself
              // (data/training_mode.dart), so the back office may send training
              // accounts. A till that does not say so is never given one.
              Uri.parse('$apiBase/till/staff?features=training'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(timeout),
      );
    } catch (e) {
      throw StaffSyncFailed(
        tr('Could not reach the back office to update the staff list.\n\n{0}', [e]),
      );
    }

    if (res.statusCode == 401) {
      throw StaffSyncFailed(
        (jsonDecode(res.body) as Map<String, dynamic>)['error'] as String? ??
            tr('This terminal needs to be signed in again.'),
      );
    }
    if (res.statusCode != 200) {
      throw StaffSyncFailed(tr('The back office refused the staff list.'));
    }

    final rows = (jsonDecode(res.body) as List)
        .cast<Map<String, dynamic>>()
        // A row with no PIN cannot be signed on with, and would otherwise match
        // an empty entry on the pad.
        .where((r) => (r['pin'] as String?)?.trim().isNotEmpty ?? false)
        .toList();

    // The screen each clerk starts on (Nicki, Pontardawe RFC, 2026-10-15),
    // kept beside the staff table rather than in it, so no database migration
    // stands between an older till and its staff list. See defaultScreenFor.
    try {
      final screens = <String, int>{
        for (final r in rows)
          if (r['default_screen_id'] is num)
            '${(r['id'] as num).toInt()}': (r['default_screen_id'] as num).toInt(),
      };
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_screensKey, jsonEncode(screens));
    } catch (_) {
      // A preference that will not save costs the starting screen, nothing else.
    }

    await db.transaction(() async {
      await db.delete(db.staff).go();
      for (final r in rows) {
        await db.into(db.staff).insert(
              StaffData(
                id: (r['id'] as num).toInt(),
                pluid: (r['pluid'] as num?)?.toInt() ?? 0,
                name: (r['name'] as String?)?.trim().isNotEmpty ?? false
                    ? (r['name'] as String).trim()
                    : 'Staff ${r['id']}',
                pin: (r['pin'] as String).trim(),
                // Absent from a server that predates swipe cards, and empty for
                // anybody who has not been handed one. Both mean the same thing
                // here — no card — which is why this is a string and not a
                // nullable one.
                swipeCard: (r['swipe_card'] as String?)?.trim() ?? '',
                // Empty for anybody in no group, and for every row from a
                // server that predates permission groups. Both mean the same
                // thing — every key — which is why this is a string and not a
                // nullable one, exactly as `swipeCard` above.
                permissions: TillPermissions.encode(
                  r['permissions'],
                  grouped: r['permission_group_id'] != null,
                ),
                // A training account. Absent from an older server, which has
                // none to send -- so false, which is the truth there.
                training: r['training'] == true,
              ),
              mode: InsertMode.insertOrReplace,
            );
      }
    });
  }

  /// The roles a new member of staff can be given.
  ///
  /// Permission groups by name. The switches inside one already travel with the
  /// staff list, so there is nothing here worth a second copy of them — this is
  /// only what fills the picker on the form.
  ///
  /// An empty list is a real answer: a venue whose back office predates
  /// permission groups has no roles, and everybody it employs is unrestricted.
  /// The form draws without the field rather than refusing to open.
  Future<List<({int id, String name})>> permissionGroups({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final token = terminalToken;
    if (token == null) return const [];
    try {
      final res = await _client
          .get(
            Uri.parse('$apiBase/till/permission-groups'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(timeout);
      if (res.statusCode != 200) return const [];
      return (jsonDecode(res.body) as List)
          .cast<Map<String, dynamic>>()
          .map((r) => (id: (r['id'] as num).toInt(), name: r['name'] as String))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Take somebody on, from the till.
  ///
  /// "Ability to add staff members from the function screen." A new starter
  /// arrives at four on a Friday and cannot ring anything up until somebody
  /// with a back-office login has been found, which in a venue with one manager
  /// and no office computer means they cannot start.
  ///
  /// **Refused with no network, never queued.** A member of staff created
  /// locally would be somebody the other till has never heard of, holding a PIN
  /// nothing has checked for uniqueness against the venue — so they could sign
  /// on at the bar and not at the counter, and two people could end up sharing
  /// four digits with every sale attributed to whichever row was found first.
  /// Being told to wait is a worse minute and a better afternoon.
  ///
  /// Returns the new row's id, which the caller needs to hand a card to.
  Future<int> create({
    required String name,
    int? permissionGroupId,
    String? pin,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final token = terminalToken;
    if (token == null) {
      throw StaffSyncFailed(
        tr('This terminal was set up before staff sign-on existed. Sign the till in again from Settings to add staff here.'),
      );
    }

    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$apiBase/till/staff'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'name': name,
              'permission_group_id': permissionGroupId,
              'pin': pin,
            }),
          )
          .timeout(timeout);
    } catch (e) {
      throw StaffSyncFailed(
        'Could not reach the back office, so nobody was added. Staff have to '
        'be created where the whole venue can see them — otherwise they could '
        'sign on at this till and nowhere else.\n\n$e',
      );
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 201) {
      // The server's own words. It is the one that knows whose PIN this
      // already is, and naming them is the whole use of the message.
      throw StaffSyncFailed(
        body['error'] as String? ?? tr('The back office refused that.'),
      );
    }

    // Pull the list straight away, so the person who has just been added can
    // sign on without waiting for whatever would have refreshed it next.
    try {
      await sync(timeout: timeout);
    } on StaffSyncFailed {
      // They exist in the back office, which is what matters. The next sync
      // will bring them down.
    }
    return (body['id'] as num).toInt();
  }

  /// Who this PIN belongs to, or null if it belongs to nobody.
  ///
  /// Cache first, server second — and only on a miss.
  ///
  /// The cache is the fast path and the offline path: an equality check against a
  /// handful of local rows, so the overwhelmingly common case (someone who has
  /// signed on before) costs no network at all and works with the broadband down.
  ///
  /// A miss is the interesting case. It means either a wrong PIN, or a member of
  /// staff added in the back office moments ago whose row has not reached this
  /// terminal — and those are indistinguishable from the cache alone. Guessing
  /// "wrong PIN" is what made a newly added person unable to sign on until
  /// something else happened to refresh the list. So a miss re-pulls the list and
  /// checks once more.
  ///
  /// One round trip, only when it can change the answer, and the cache is left
  /// current afterwards. A genuinely wrong PIN costs that same round trip, which
  /// is the right way round: mistyping is rare, and being unable to sign on is
  /// worse than waiting a moment to be told.
  Future<StaffData?> byPin(String pin) async {
    final trimmed = pin.trim();
    if (trimmed.isEmpty) return null;

    final cached = await _cachedByPin(trimmed);
    if (cached != null) return cached;

    // Nothing to gain from asking when this terminal cannot ask.
    if (terminalToken == null) return null;

    try {
      await sync(timeout: const Duration(seconds: 5));
    } on StaffSyncFailed {
      // Offline, or the token has been revoked. The cache already said no, and
      // that is the best answer available.
      return null;
    }
    return _cachedByPin(trimmed);
  }

  /// Whether [typed] is exactly somebody's PIN, so a pad can sign on without
  /// an Enter key (owner, 2026-12-16: PINs are 1 to 8 digits, like Newbridge).
  ///
  /// PINs are unique per venue, so an exact match is one person. Where
  /// somebody else's longer PIN starts with these digits (1 and 12), this
  /// waits [pinPause] before saying yes; a pad that sees another digit typed
  /// meanwhile ignores the answer, so both people can sign on. Local first and
  /// offline-safe. Only when no PIN on this till could still become a match is
  /// the list pulled, at most every 20 s, for somebody added in the back office
  /// moments ago.
  Future<bool> isWholePin(String typed) async {
    final pin = typed.trim();
    if (pin.isEmpty || !RegExp(r'^\d+$').hasMatch(pin)) return false;
    final exact = await _cachedByPin(pin) != null;
    final longer = await (db.select(db.staff)
          ..where((s) => s.pin.like('$pin%') & s.pin.equals(pin).not())
          ..limit(1))
        .get();
    if (exact) {
      if (longer.isNotEmpty) await Future<void>.delayed(pinPause);
      return true;
    }
    if (longer.isNotEmpty) return false;
    if (terminalToken == null) return false;
    final last = _lastPinRefresh;
    final now = DateTime.now();
    if (last != null && now.difference(last) < const Duration(seconds: 20)) {
      return false;
    }
    _lastPinRefresh = now;
    try {
      await sync(timeout: const Duration(seconds: 3));
    } on StaffSyncFailed {
      return false;
    } catch (_) {
      return false;
    }
    return await _cachedByPin(pin) != null;
  }

  /// When [isWholePin] last pulled the list. Static: the repository can be
  /// rebuilt by its provider, and the throttle is per till, not per object.
  static DateTime? _lastPinRefresh;

  /// How long a pad waits for another digit when a PIN is also the start of
  /// a longer one.
  static const pinPause = Duration(milliseconds: 1200);

  /// The local half of [byPin]. The back office refuses to issue two people the
  /// same PIN, which is what makes a single match the right answer here rather
  /// than a guess between candidates.
  Future<StaffData?> _cachedByPin(String pin) =>
      (db.select(db.staff)..where((s) => s.pin.equals(pin))).getSingleOrNull();

  /// Who this swipe card belongs to, or null if it belongs to nobody.
  ///
  /// The same shape as [byPin] and for the same reasons — cache first, one
  /// re-pull on a miss, and never more than that. A card issued in the back
  /// office moments ago and a card that belongs to nobody are indistinguishable
  /// from the cache alone, and guessing "unknown card" is what would leave
  /// somebody standing at a till unable to sign on with the card they were
  /// handed thirty seconds earlier.
  ///
  /// Empty is refused outright rather than looked up. Every member of staff
  /// without a card has an empty column, so an empty needle would match the
  /// first of them — and a reader that sent nothing would sign somebody on.
  Future<StaffData?> byCard(String cardNumber) async {
    final trimmed = cardNumber.trim();
    if (trimmed.isEmpty) return null;

    final cached = await _cachedByCard(trimmed);
    if (cached != null) return cached;

    if (terminalToken == null) return null;

    try {
      await sync(timeout: const Duration(seconds: 5));
    } on StaffSyncFailed {
      // Offline, or the token has been revoked. The cache already said no, and
      // that is the best answer available — which is the whole point of caching
      // the card alongside the PIN.
      return null;
    }
    return _cachedByCard(trimmed);
  }

  /// The local half of [byCard].
  ///
  /// `getSingleOrNull` throws where two rows match, so this takes the first of
  /// them instead: two people sharing a card number is a back-office mistake,
  /// and refusing to sign anybody on — with an exception, mid-service — is a
  /// worse answer than signing on the first of the two and letting the venue
  /// notice.
  Future<StaffData?> _cachedByCard(String cardNumber) async {
    final rows =
        await (db.select(db.staff)
              ..where((s) => s.swipeCard.equals(cardNumber))
              ..limit(1))
            .get();
    return rows.isEmpty ? null : rows.first;
  }
}

const _screensKey = 'staff_default_screens';

/// The programmed screen [staffId] starts on when they sign on, or null to
/// stay wherever the till is. Set per person in the back office (Staff,
/// "Starts on"): Carys on Draughts, Abi on Food.
Future<int?> defaultScreenFor(int staffId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_screensKey);
    if (raw == null || raw.isEmpty) return null;
    final map = jsonDecode(raw);
    final v = map is Map ? map['$staffId'] : null;
    return v is num ? v.toInt() : null;
  } catch (_) {
    return null;
  }
}
