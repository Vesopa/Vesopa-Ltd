import '../../core/api.dart';
import '../../core/json.dart';
import 'models.dart';

/// The customer's side of Vesopa online ordering for one venue
/// (vesopa_server/src/dinein.js and src/delivery.js). Prices are only ever
/// worked out by the server; the app sends dish ids and quantities.
class CustomerApi {
  CustomerApi(this.api, this.slug);

  final ApiClient api;
  final String slug;

  String get _venue => '/api/public/dinein/venue/${Uri.encodeComponent(slug)}';

  Future<Menu> menu() async => Menu.fromJson(await api.get(_venue));

  Future<DeliveryInfo> delivery() async => DeliveryInfo.fromJson(await api.get('$_venue/delivery'));

  Future<PostcodeCheck> checkPostcode(String postcode) async => PostcodeCheck.fromJson(await api.post('$_venue/delivery/check', body: {'postcode': postcode}));

  Future<PlacedOrder> placeDelivery({
    required String name,
    required String phone,
    required Address address,
    required String pay,
    required List<Map<String, dynamic>> lines,
    String? note,
    String? token,
    ({String code, String key})? group,
    String? idempotencyKey,
  }) async => PlacedOrder.fromJson(
    await api.post(
      '$_venue/delivery/order',
      token: token,
      headers: {'Idempotency-Key': ?idempotencyKey},
      body: {
        if (group != null) 'group_code': group.code,
        if (group != null) 'group_key': group.key,
        'name': name,
        'phone': phone,
        'address': address.toJson(),
        if (address.instructions != null) 'instructions': address.instructions,
        'pay': pay,
        'lines': lines,
        if (note != null && note.isNotEmpty) 'note': note,
      },
    ),
  );

  Future<PlacedOrder> placeCollection({
    required String name,
    required String phone,
    required List<Map<String, dynamic>> lines,
    String? collectAt,
    String? note,
    String? token,
    ({String code, String key})? group,
    String? idempotencyKey,
  }) async => PlacedOrder.fromJson(
    await api.post(
      '$_venue/order',
      token: token,
      headers: {'Idempotency-Key': ?idempotencyKey},
      body: {
        if (group != null) 'group_code': group.code,
        if (group != null) 'group_key': group.key,
        'name': name,
        'phone': phone,
        'lines': lines,
        if (collectAt != null && collectAt.isNotEmpty) 'collect_at': collectAt,
        if (note != null && note.isNotEmpty) 'note': note,
      },
    ),
  );

  Future<TrackedOrder> track(String publicId) async => TrackedOrder.fromJson(await api.get('/api/public/dinein/order/${Uri.encodeComponent(publicId)}'));

  Future<void> cancel(String publicId) async => api.post('/api/public/dinein/order/${Uri.encodeComponent(publicId)}/cancel');

  // -------------------------------------------------------------- accounts

  Future<({String token, Account account})> register({required String email, required String password, String? name, String? phone}) async {
    final j = await api.post('/api/public/dinein/account/register', body: {'slug': slug, 'email': email, 'password': password, 'name': ?name, 'phone': ?phone});
    return (token: asString(j['token']), account: Account.fromJson(asMap(j['account'])));
  }

  Future<({String token, Account account})> signIn({required String email, required String password}) async {
    final j = await api.post('/api/public/dinein/account/login', body: {'slug': slug, 'email': email, 'password': password});
    return (token: asString(j['token']), account: Account.fromJson(asMap(j['account'])));
  }

  Future<List<PastOrder>> orders(String token) async =>
      asMaps((await api.get('/api/public/dinein/account/orders', token: token))['orders']).map(PastOrder.fromJson).toList();

  Future<List<Address>> addresses(String token) async =>
      asMaps((await api.get('/api/public/dinein/account/addresses', token: token))['addresses']).map(Address.fromJson).toList();

  Future<void> addAddress(String token, Address a) => api.post('/api/public/dinein/account/addresses', token: token, body: a.toJson());

  Future<void> deleteAddress(String token, int id) => api.delete('/api/public/dinein/account/addresses/$id', token: token);

  Future<void> deleteAccount(String token, String password) => api.post('/api/public/dinein/account/delete', token: token, body: {'password': password});
}
