import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/config.dart';
import '../core/api.dart';
import 'models.dart';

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
