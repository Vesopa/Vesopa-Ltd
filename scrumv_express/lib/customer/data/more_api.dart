import '../../core/api.dart';
import '../../core/json.dart';

// ===========================================================================
// The club's loyalty scheme (owner, 2026-12-13: "Use the club's loyalty").
// The live Vesopa loyalty app for the venue (vesopa_server/src/loyalty_app.js):
// sign in with a code emailed to you, then your card's QR for the till,
// points and what they are worth. The tills scan the card; the app only
// shows it.
// ===========================================================================

class LoyaltyCard {
  const LoyaltyCard({
    this.name,
    this.email,
    this.cardNumber,
    required this.qr,
    required this.points,
    required this.pointsValueMinor,
    this.tier,
    this.scheme,
    this.schemeSummary,
    required this.visits,
    this.memberExpired = false,
    this.memberExpiry,
  });

  final String? name;
  final String? email;
  final String? cardNumber;
  final String qr;
  final int points;
  final int pointsValueMinor;
  final String? tier;
  final String? scheme;
  final String? schemeSummary;
  final int visits;
  final bool memberExpired;
  final DateTime? memberExpiry;

  factory LoyaltyCard.fromJson(Map<String, dynamic> j) {
    final s = asMap(j['scheme']);
    final m = asMap(j['membership']);
    return LoyaltyCard(
      name: asStringOrNull(j['name']),
      email: asStringOrNull(j['email']),
      cardNumber: asStringOrNull(j['card_number']),
      qr: asString(j['qr']),
      points: asInt(j['points']),
      pointsValueMinor: asInt(j['points_value_minor']),
      tier: asStringOrNull(j['tier']),
      scheme: asStringOrNull(s['name']),
      schemeSummary: asStringOrNull(s['summary']),
      visits: asInt(j['visits']),
      memberExpired: asBool(m['expired']),
      memberExpiry: asTime(m['expiry'] ?? j['membership_expiry']),
    );
  }
}

class LoyaltyTxn {
  const LoyaltyTxn({required this.kind, required this.points, this.note, this.at, required this.spendMinor});
  final String kind;
  final int points;
  final String? note;
  final DateTime? at;
  final int spendMinor;
  factory LoyaltyTxn.fromJson(Map<String, dynamic> j) => LoyaltyTxn(
    kind: asString(j['kind']),
    points: asInt(j['points']),
    note: asStringOrNull(j['note']),
    at: asTime(j['created_at']),
    spendMinor: asInt(j['spend_minor']),
  );
}

/// What signing in needs next.
enum VerifyNeeds { done, name }

class LoyaltyApi {
  LoyaltyApi(this.api, this.slug);
  final ApiClient api;
  final String slug;

  String get _app => '/loyalty/v1/app/${Uri.encodeComponent(slug)}';

  Future<({String name, String? welcome})> scheme() async {
    final j = await api.get(_app);
    return (name: asString(j['name'], 'Pontardawe RFC'), welcome: asStringOrNull(j['welcome']));
  }

  Future<int> sendCode(String email) async => asInt((await api.post('$_app/code', body: {'email': email}))['minutes'], 15);

  /// The token, or null when the scheme wants a name first (a new member).
  Future<String?> verify({required String email, required String code, String? name, required String platform}) async {
    try {
      final j = await api.post('$_app/verify', body: {'email': email, 'code': code, 'name': ?name, 'platform': platform});
      return asString(j['token']);
    } on ApiException catch (e) {
      if (e.status == 409 && e.body['needs_name'] == true) return null;
      rethrow;
    }
  }

  /// Ends this phone's session on the server, not just on the phone.
  Future<void> signOut(String token) async => api.post('/loyalty/v1/me/signout', token: token);

  /// Asks for the membership and its data to be deleted. Filed with Vesopa
  /// Auth, which runs every deletion and emails the member to confirm
  /// (vesopa_server/src/privacy_provider.js).
  Future<void> requestDeletion(String token) async => api.post('/loyalty/v1/me/deletion', token: token, body: {'mode': 'scheduled'});

  Future<LoyaltyCard> me(String token) async => LoyaltyCard.fromJson(await api.get('/loyalty/v1/me', token: token));

  Future<List<LoyaltyTxn>> history(String token) async {
    final j = await api.get('/loyalty/v1/me/history', token: token, query: {'limit': '20'});
    return asMaps(j['items'] ?? j['history']).map(LoyaltyTxn.fromJson).toList();
  }
}

// ===========================================================================
// Group baskets (owner, 2026-12-13: "Shared basket by link"):
// vesopa_server/src/dinein_groups.js. The host checks out once, through the
// ordinary checkout, and it becomes one order.
// ===========================================================================

class GroupLine {
  const GroupLine({required this.itemId, required this.name, required this.qty, required this.unitMinor, this.note, required this.isModifier});
  final int? itemId;
  final String name;
  final int qty;
  final int unitMinor;
  final String? note;
  final bool isModifier;
}

class GroupMember {
  const GroupMember({
    required this.id,
    required this.name,
    required this.host,
    required this.you,
    required this.lines,
    required this.subtotalMinor,
    this.problem,
    this.items = const [],
  });
  final int id;
  final String name;
  final bool host;
  final bool you;
  final List<GroupLine> lines;
  final int subtotalMinor;
  final String? problem;

  /// Your own lines as you sent them (only for you), to rebuild your basket.
  final List<Map<String, dynamic>> items;

  int get count => lines.where((l) => !l.isModifier).fold(0, (a, l) => a + l.qty);
}

class GroupView {
  const GroupView({
    required this.code,
    required this.status,
    required this.venueName,
    required this.members,
    required this.totalMinor,
    this.orderPublicId,
    this.message,
    required this.youHost,
  });
  final String code;
  final String status;
  final String venueName;
  final List<GroupMember> members;
  final int totalMinor;
  final String? orderPublicId;
  final String? message;
  final bool youHost;

  bool get open => status == 'open';
  bool get ordered => status == 'ordered';
  bool get closed => status == 'closed';
  GroupMember? get me => members.where((m) => m.you).firstOrNull;
  int get count => members.fold(0, (a, m) => a + m.count);

  factory GroupView.fromJson(Map<String, dynamic> j) => GroupView(
    code: asString(j['code']),
    status: asString(j['status'], 'open'),
    venueName: asString(asMap(j['venue'])['name']),
    totalMinor: asInt(j['total_minor']),
    orderPublicId: asStringOrNull(j['order_public_id']),
    message: asStringOrNull(j['message']),
    youHost: asBool(asMap(j['you'])['host']),
    members: asMaps(j['members'])
        .map(
          (m) => GroupMember(
            id: asInt(m['id']),
            name: asString(m['name']),
            host: asBool(m['host']),
            you: asBool(m['you']),
            subtotalMinor: asInt(m['subtotal_minor']),
            problem: asStringOrNull(m['problem']),
            items: asMaps(m['items']),
            lines: asMaps(m['lines'])
                .map(
                  (l) => GroupLine(
                    itemId: asIntOrNull(l['item_id']),
                    name: asString(l['name']),
                    qty: asInt(l['qty'], 1),
                    unitMinor: asInt(l['unit_minor']),
                    note: asStringOrNull(l['note']),
                    isModifier: asBool(l['is_modifier']),
                  ),
                )
                .toList(),
          ),
        )
        .toList(),
  );
}

class GroupApi {
  GroupApi(this.api, this.slug);
  final ApiClient api;
  final String slug;

  String _g(String code) => '/api/public/dinein/group/${Uri.encodeComponent(code)}';

  Future<({String code, String key})> start(String name) async {
    final j = await api.post('/api/public/dinein/venue/${Uri.encodeComponent(slug)}/group', body: {'name': name});
    return (code: asString(j['code']), key: asString(j['key']));
  }

  Future<({String code, String key})> join(String code, String name) async {
    final j = await api.post('${_g(code)}/join', body: {'name': name});
    return (code: asString(j['code']), key: asString(j['key']));
  }

  Future<GroupView> view(String code, String key) async => GroupView.fromJson(await api.get(_g(code), headers: {'X-Group-Key': key}));

  Future<GroupView> setLines(String code, String key, List<Map<String, dynamic>> lines) async =>
      GroupView.fromJson(await api.put('${_g(code)}/lines', body: {'key': key, 'lines': lines}));

  Future<GroupView> act(String code, String key, String action) async => GroupView.fromJson(await api.post('${_g(code)}/$action', body: {'key': key}));

  Future<void> leave(String code, String key) => api.post('${_g(code)}/leave', body: {'key': key});
}
