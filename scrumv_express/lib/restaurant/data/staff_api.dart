import '../../core/api.dart';
import '../../core/json.dart';
import 'staff_models.dart';

/// Restaurant mode's calls (vesopa_server/src/delivery.js), plus the back
/// office's own Stock and Reports calls under a short session for managers.
class StaffApi {
  StaffApi(this.api);
  final ApiClient api;

  Future<({String issuer, String clientId})?> vesopaSignIn() async {
    final j = await api.get('/api/delivery/vesopa/enabled');
    if (!asBool(j['enabled'])) return null;
    return (issuer: asString(j['issuer']), clientId: asString(j['clientId']));
  }

  SignInResult _signedIn(Map<String, dynamic> j) {
    if (asBool(j['choose_site'])) {
      return SignInResult.choose(asMaps(j['sites']).map(Site.fromJson).toList(), asString(j['pick_token']));
    }
    final token = asStringOrNull(j['token']);
    if (token == null) throw const ApiException(500, 'The sign-in came back without a session. Please try again.');
    return SignInResult.done(token, StaffMe.fromJson(asMap(j['me'])));
  }

  Future<SignInResult> signIn(String idToken) async => _signedIn(await api.post('/api/delivery/staff/signin', body: {'id_token': idToken}));

  Future<SignInResult> pickSite(String pickToken, int officeId) async =>
      _signedIn(await api.post('/api/delivery/staff/signin/site', body: {'pick_token': pickToken, 'office_id': officeId}));

  Future<StaffMe> me(String token) async => StaffMe.fromJson(await api.get('/api/delivery/staff/me', token: token));

  Future<List<StaffOrder>> orders(String token, {bool history = false}) async {
    final j = await api.get('/api/delivery/staff/orders', token: token, query: history ? {'view': 'history'} : null);
    return asMaps(j['orders']).map(StaffOrder.fromJson).toList();
  }

  Future<void> move(String token, int id, String action, {String? note}) =>
      api.post('/api/delivery/staff/orders/$id/$action', token: token, body: {'note': ?note});

  Future<void> refund(String token, int id, String reason) =>
      api.post('/api/delivery/staff/orders/$id/refund', token: token, body: {'reason': reason});

  Future<List<Driver>> drivers(String token) async =>
      asMaps((await api.get('/api/delivery/staff/drivers', token: token))['drivers']).map(Driver.fromJson).toList();

  Future<void> assign(String token, int id, int? driverId) =>
      api.post('/api/delivery/staff/orders/$id/assign', token: token, body: {'driver_id': driverId});

  Future<void> pickup(String token, int id) => api.post('/api/delivery/staff/orders/$id/pickup', token: token);

  Future<void> delivered(String token, int id, {required bool cashCollected}) =>
      api.post('/api/delivery/staff/orders/$id/delivered', token: token, body: {'cash_collected': cashCollected});

  Future<void> failed(String token, int id, String reason) =>
      api.post('/api/delivery/staff/orders/$id/failed', token: token, body: {'reason': reason});

  Future<DeliverySettings> settings(String token) async =>
      DeliverySettings.fromJson(await api.get('/api/delivery/staff/settings', token: token));

  Future<DeliverySettings> saveSettings(String token, Map<String, Object?> changes) async =>
      DeliverySettings.fromJson(await api.put('/api/delivery/staff/settings', token: token, body: changes));

  Future<List<FeeProduct>> products(String token, String q) async =>
      asMaps((await api.get('/api/delivery/staff/products', token: token, query: {'q': q}))['products']).map(FeeProduct.fromJson).toList();

  Future<List<StaffMenuSection>> menu(String token) async =>
      asMaps((await api.get('/api/delivery/staff/menu', token: token))['sections']).map(StaffMenuSection.fromJson).toList();

  Future<void> setAvailable(String token, int itemId, bool available) =>
      api.post('/api/delivery/staff/menu/items/$itemId/available', token: token, body: {'available': available});

  /// A 12-hour back-office session for the Stock and Sales pages.
  /// The dish's price: the till product's own price, so tills and menu agree.
  Future<void> setPrice(String token, int itemId, int minor) =>
      api.put('/api/delivery/staff/menu/items/$itemId/price', token: token, body: {'price_minor': minor});

  Future<List<TeamMember>> team(String token) async =>
      asMaps((await api.get('/api/delivery/staff/team', token: token))['team']).map(TeamMember.fromJson).toList();

  Future<String> backOfficeSession(String token) async {
    final t = asStringOrNull((await api.post('/api/delivery/staff/session', token: token))['token']);
    if (t == null) throw const ApiException(500, 'The back office did not open a session. Please try again.');
    return t;
  }

  Future<List<StockRow>> stock(String boToken) async {
    final j = await api.get('/api/stock/availability', token: boToken);
    return asMaps(j['items']).map(StockRow.fromJson).toList();
  }

  Future<void> setSoldOut(String boToken, int plu, bool soldOut) =>
      api.post('/api/stock/sold-out', token: boToken, body: {'pluid': plu, 'sold_out': soldOut});

  /// [range] is 'today', 'yesterday', '7' or '30'.
  Future<Sales> sales(String boToken, String range) async {
    final query = switch (range) {
      'yesterday' => {'range': 'yesterday'},
      'today' => {'days': '1'},
      _ => {'days': range},
    };
    return Sales.fromJson(await api.get('/api/analytics/overview', token: boToken, query: query));
  }
}
