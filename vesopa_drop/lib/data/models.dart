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
List<String> _strs(Object? v) => v is List ? [for (final x in v) ?_str(x)] : const [];

List<AddOnGroup> _groups(Object? v) => [
  for (final g in _maps(v))
    if (_maps(g['options']).isNotEmpty)
      AddOnGroup(
        id: _int(g['id']),
        name: _str(g['name']) ?? 'Extras',
        min: _int(g['min_select']),
        max: _int(g['max_select']),
        options: [
          for (final o in _maps(g['options']))
            AddOnOption(
              plu: _int(o['plu_id']),
              name: _str(o['name']) ?? '',
              pricePence: _int(o['price_minor']),
              allergens: _strs(o['allergens']),
            ),
        ],
      ),
];

/// One choice in a group of extras ("Extra Bacon", "No Toast").
class AddOnOption {
  const AddOnOption({required this.plu, required this.name, required this.pricePence, this.allergens = const []});

  /// The tills' product number: what the order sends.
  final int plu;
  final String name;
  final int pricePence;
  final List<String> allergens;
}

/// A group of extras with the restaurant's own rules: choose at least [min]
/// and at most [max] (0 = no limit).
class AddOnGroup {
  const AddOnGroup({required this.id, required this.name, required this.min, required this.max, required this.options});

  final int id;
  final String name;
  final int min;
  final int max;
  final List<AddOnOption> options;

  bool get single => max == 1;
}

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
    this.addOns = const [],
    this.allergens = const [],
    this.mayContain = const [],
    this.diet,
    this.calories,
    this.left,
    this.pictured,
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
  final List<AddOnGroup> addOns;

  /// The 14 UK allergens the restaurant listed for the dish. An empty list
  /// is never shown as "no allergens": the person is told to ask instead.
  final List<String> allergens;
  final List<String> mayContain;
  final String? diet;
  final int? calories;

  /// How many are left, when the restaurant counts stock.
  final int? left;

  /// For a dish with several fillings, which one the photo shows.
  final String? pictured;

  bool get hasPhoto => imageUrl != null || photoAsset != null;
}

/// The restaurant's own offer, as Vesopa online ordering applies it
/// (dinein.js offerOf/discountFor): a percentage off when the dishes come to
/// at least the minimum spend, taken off before delivery fees and minimums.
class Offer {
  const Offer({required this.percent, this.minSpendPence = 0, this.label});

  static Offer? fromJson(Object? j) {
    if (j is! Map) return null;
    final percent = _int(j['percent']);
    if (percent <= 0) return null;
    return Offer(percent: percent.clamp(0, 90), minSpendPence: _int(j['min_spend_minor']), label: _str(j['label']));
  }

  final int percent;
  final int minSpendPence;
  final String? label;

  int discountFor(int subtotal) => subtotal < minSpendPence ? 0 : (subtotal * percent) ~/ 100;

  String get text => label ?? (minSpendPence > 0 ? '$percent% off over ${money(minSpendPence)}' : '$percent% off');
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
    this.collectionOpen = true,
    this.onlinePay = false,
    this.onlinePayRequired = false,
    this.onlineDemo = false,
    this.phone,
    this.offer,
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
  final bool collectionOpen;

  /// The restaurant takes cards online, through its own provider.
  final bool onlinePay;
  final bool onlinePayRequired;

  /// Card payments are in test mode: said plainly, as no food would come.
  final bool onlineDemo;
  final String? phone;
  final Offer? offer;

  bool get canOrder => orderingOpen && openNow;

  Dish? dish(int id) => dishes.where((d) => d.id == id).firstOrNull;

  /// The dishes of one menu section, in the restaurant's order.
  List<Dish> inSection(String section) => [
    for (final d in dishes)
      if (d.section == section) d,
  ];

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
            description: _str(i['description']) ?? pilot?.descriptions[PilotVenue.key(name)],
            imageUrl: absolute(_str(i['image_url'])),
            photoAsset: pilot?.photoFor(slug, name),
            popular: i['popular'] == true,
            featured: i['featured'] == true,
            available: i['available'] != false && i['out_of_stock'] != true,
            addOns: _groups(i['add_ons']),
            allergens: _strs(i['allergens']),
            mayContain: _strs(i['may_contain']),
            diet: _str(i['diet']),
            calories: i['calories'] == null ? null : _int(i['calories']),
            left: i['left'] == null ? null : _int(i['left']),
            pictured: pilot?.pictured[PilotVenue.key(name)],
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
      collectionOpen: venue['collection_open'] != false,
      onlinePay: venue['online_pay'] == true,
      onlinePayRequired: venue['online_pay_required'] == true,
      onlineDemo: venue['online_demo'] == true,
      phone: _str(venue['phone']),
      offer: Offer.fromJson(venue['offer']),
    );
  }
}
