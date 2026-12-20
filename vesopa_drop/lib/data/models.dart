import 'pilot.dart';

/// Money as the server sends it: whole pence. Shown in pounds.
String money(int pence) {
  final neg = pence < 0;
  final p = pence.abs();
  return '${neg ? '-' : ''}£${p ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';
}

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
List<Map<String, dynamic>> _maps(Object? v) => v is List ? v.whereType<Map<String, dynamic>>().toList() : const [];

class Dish {
  const Dish({
    required this.id,
    required this.name,
    required this.pricePence,
    required this.section,
    this.description,
    this.imageUrl,
    this.photoAsset,
    this.popular = false,
    this.featured = false,
    this.available = true,
  });

  final int id;
  final String name;
  final int pricePence;
  final String section;
  final String? description;

  /// A picture the restaurant gave the server, made absolute.
  final String? imageUrl;

  /// A pilot photo carried in the app (see `pilot.dart`).
  final String? photoAsset;
  final bool popular;
  final bool featured;
  final bool available;

  bool get hasPhoto => imageUrl != null || photoAsset != null;
}

class Restaurant {
  const Restaurant({
    required this.slug,
    required this.name,
    required this.subtitle,
    required this.address,
    required this.sections,
    required this.dishes,
    required this.orderingOpen,
    required this.openNow,
    this.opens,
    this.closes,
    this.deliveryMinutes,
    this.collectionMinutes,
    this.coverAsset,
    this.coverUrl,
  });

  final String slug;
  final String name;
  final String subtitle;
  final String? address;
  final List<String> sections;
  final List<Dish> dishes;
  final bool orderingOpen;
  final bool openNow;
  final String? opens;
  final String? closes;
  final int? deliveryMinutes;
  final int? collectionMinutes;
  final String? coverAsset;
  final String? coverUrl;

  bool get canOrder => orderingOpen && openNow;

  /// "Breakfast · Lunch · Carvery": the restaurant's own menu sections.
  String get cuisines => sections.take(3).join(' · ');

  /// The Vesopa online menu for one venue (`GET /api/public/dinein/venue/:slug`).
  factory Restaurant.fromMenu(String slug, Map<String, dynamic> j, {required Uri base}) {
    final venue = (j['venue'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pilot = pilotVenues[slug];
    // Pictures are served from the venue's own menu address when it has one.
    final own = Uri.tryParse(_str(venue['base']) ?? '');
    final from = own != null && own.hasScheme ? own : base;
    String? absolute(String? path) => path == null ? null : from.resolve(path).toString();

    final sections = <String>[];
    final dishes = <Dish>[];
    final seen = <String>{};
    for (final s in _maps(j['sections'])) {
      final section = _str(s['name']) ?? 'Menu';
      final items = _maps(s['items']);
      if (items.isEmpty) continue;
      sections.add(section);
      for (final i in items) {
        final id = _int(i['id']);
        final name = _str(i['name']);
        // A dish listed in two sections (Kids Breakfast under Breakfast and
        // Kids) is one dish, whether the tills gave it one id or two.
        if (name == null || !seen.add('${name.toLowerCase()}|${_int(i['price_minor'])}')) continue;
        dishes.add(
          Dish(
            id: id,
            name: name,
            pricePence: _int(i['price_minor']),
            section: section,
            description: _str(i['description']),
            imageUrl: absolute(_str(i['image_url'])),
            photoAsset: pilot?.photoFor(slug, name),
            popular: i['popular'] == true,
            featured: i['featured'] == true,
            available: i['available'] != false && i['out_of_stock'] != true,
          ),
        );
      }
    }

    final schedule = (venue['schedule'] as Map?)?.cast<String, dynamic>() ?? const {};
    final today = (schedule['today'] as Map?)?.cast<String, dynamic>() ?? const {};
    final enforced = schedule['enforced'] == true;
    return Restaurant(
      slug: slug,
      name: pilot?.name ?? _str(venue['name']) ?? slug,
      subtitle: pilot?.subtitle ?? _str(venue['tagline']) ?? '',
      address: _str(venue['address']),
      sections: sections,
      dishes: dishes,
      orderingOpen: venue['ordering_open'] != false,
      openNow: !enforced || schedule['open'] == true,
      opens: today['closed'] == true ? null : _str(today['open']),
      closes: today['closed'] == true ? null : _str(today['close']),
      deliveryMinutes: venue['eta_minutes'] == null ? null : _int(venue['eta_minutes']),
      collectionMinutes: venue['collection_minutes'] == null ? null : _int(venue['collection_minutes']),
      coverAsset: pilot?.cover == null ? null : 'assets/pilot/$slug/${pilot!.cover}.webp',
      coverUrl: absolute(_str(venue['banner_url'])),
    );
  }
}
