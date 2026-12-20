import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/config.dart';
import '../core/api.dart';
import 'models.dart';
import 'orders.dart';

/// Vesopa Drop's reads from the Vesopa server.
///
/// Every restaurant is a Vesopa venue with online ordering, so its menu,
/// prices, sold-out dishes and hours are the tills' own, live. Orders placed
/// later go through the same Vesopa online-ordering routes, which is what puts
/// them on the venue's tills and kitchen screens.
class DropApi {
  DropApi(this.api, this.config);

  final ApiClient api;
  final AppConfig config;

  Future<Restaurant> restaurant(String slug) async =>
      Restaurant.fromMenu(slug, await api.get('/api/public/dinein/venue/${Uri.encodeComponent(slug)}'), base: Uri.parse(config.apiBase));

  String _venue(String slug) => '/api/public/dinein/venue/${Uri.encodeComponent(slug)}';

  Future<DeliveryInfo> delivery(String slug) async => DeliveryInfo.fromJson(await api.get('${_venue(slug)}/delivery'));

  Future<PostcodeCheck> checkPostcode(String slug, String postcode) async =>
      PostcodeCheck.fromJson(await api.post('${_venue(slug)}/delivery/check', body: {'postcode': postcode}));

  /// A delivery order: the same route Scrum V Express uses, so it reaches the
  /// restaurant's tills and kitchen screens as a Vesopa online order. The
  /// Idempotency-Key makes a retry after a lost answer place it only once.
  Future<PlacedOrder> placeDelivery(
    String slug, {
    required String name,
    required String phone,
    required Address address,
    required String pay,
    required List<Map<String, dynamic>> lines,
    String? note,
    required String idempotencyKey,
  }) async => PlacedOrder.fromJson(
    await api.post(
      '${_venue(slug)}/delivery/order',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {
        'name': name,
        'phone': phone,
        'address': address.toJson(),
        'instructions': ?address.instructions,
        'pay': pay,
        'lines': lines,
        if (note != null && note.isNotEmpty) 'note': note,
      },
    ),
  );

  Future<PlacedOrder> placeCollection(
    String slug, {
    required String name,
    required String phone,
    required List<Map<String, dynamic>> lines,
    String? pay,
    String? note,
    required String idempotencyKey,
  }) async => PlacedOrder.fromJson(
    await api.post(
      '${_venue(slug)}/order',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {'name': name, 'phone': phone, 'lines': lines, 'pay': ?pay, if (note != null && note.isNotEmpty) 'note': note},
    ),
  );

  Future<TrackedOrder> track(String publicId) async =>
      TrackedOrder.fromJson(await api.get('/api/public/dinein/order/${Uri.encodeComponent(publicId)}'));

  /// A link the server gave as a path, made absolute on this server.
  Uri absolute(String pathOrUrl) {
    final u = Uri.parse(pathOrUrl);
    return u.hasScheme ? u : Uri.parse(config.apiBase).resolve(pathOrUrl);
  }

  /// Every restaurant this build lists. One that cannot be reached is left
  /// out rather than failing the whole list; if none can be, the first
  /// failure is what the person is told.
  Future<List<Restaurant>> restaurants() async {
    final results = await Future.wait(
      config.venues.map((slug) async {
        try {
          return (restaurant: await restaurant(slug), error: null);
        } on ApiException catch (e) {
          return (restaurant: null, error: e);
        }
      }),
    );
    final found = [for (final r in results) ?r.restaurant];
    if (found.isEmpty) {
      final error = results.map((r) => r.error).whereType<ApiException>().firstOrNull;
      if (error != null) throw error;
    }
    return found;
  }
}

final configProvider = Provider<AppConfig>((ref) => AppConfig.fromEnvironment);

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(configProvider).apiBase));

final dropApiProvider = Provider<DropApi>((ref) => DropApi(ref.watch(apiClientProvider), ref.watch(configProvider)));

/// Not retried by itself: the client already tries a read twice, and after
/// that the person sees what went wrong and a Try again button.
final restaurantsProvider = FutureProvider<List<Restaurant>>((ref) => ref.watch(dropApiProvider).restaurants(), retry: (_, _) => null);

enum OrderMode { delivery, collection }

class OrderModeNotifier extends Notifier<OrderMode> {
  @override
  OrderMode build() => OrderMode.delivery;

  void set(OrderMode m) => state = m;
}

final orderModeProvider = NotifierProvider<OrderModeNotifier, OrderMode>(OrderModeNotifier.new);

final deliveryInfoProvider = FutureProvider.family<DeliveryInfo, String>(
  (ref, slug) => ref.watch(dropApiProvider).delivery(slug),
  retry: (_, _) => null,
);
