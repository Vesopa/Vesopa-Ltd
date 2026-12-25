/// What Vesopa Drop knows about a restaurant before the server can say it
/// itself: today, only the pilot, Scrum V Café & Bistro.
///
/// The live Vesopa venue for the café is `pontardawe-rfc` (the club's tills),
/// so its name there is "Pontardawe RFC"; the owner's name for the café is
/// "Scrum V Café & Bistro" (owner, 2026-12-07). The dish photos are the café's
/// own ("Photo: Scrum Five"), the same files Scrum V Express carries, matched
/// by dish name. A dish with no photo gets a drawn card, never another dish's
/// photo. "With Salmon" has none on purpose: on the tills it is a £1.00 extra
/// for Eggs Benedict, and a whole meal's picture beside £1.00 would mislead.
/// When restaurants can upload their own pictures and names to Vesopa Drop,
/// this file goes.
class PilotVenue {
  const PilotVenue({
    required this.name,
    required this.subtitle,
    required this.photos,
    this.descriptions = const {},
    this.pictured = const {},
    this.cover,
  });

  final String name;
  final String subtitle;
  final Map<String, String> photos;

  /// The café's own description of a dish, from its website, for dishes the
  /// tills give none.
  final Map<String, String> descriptions;

  /// For a dish with several fillings, which one the photo shows.
  final Map<String, String> pictured;
  final String? cover;

  static String key(String dish) => dish.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  String? photoFor(String slug, String dish) {
    final file = photos[key(dish)];
    return file == null ? null : 'assets/pilot/$slug/$file.webp';
  }
}

const pilotVenues = <String, PilotVenue>{
  'pontardawe-rfc': PilotVenue(
    name: 'Scrum V Café & Bistro',
    subtitle: 'At Pontardawe RFC',
    cover: 'burger-double-bacon',
    photos: {
      'the front row': 'front-row',
      'hooker': 'hooker',
      'scrum half': 'scrum-half',
      'american breakfast': 'american-breakfast',
      'steak and eggs': 'steak-eggs',
      'breakfast wrap': 'breakfast-wrap',
      'eggs benedict': 'eggs-benedict',
      'avocado eggs': 'avocado-eggs',
      'breakfast roll': 'breakfast-roll',
      'toast (2 slices)': 'toast',
      'mushrooms on toast': 'mushrooms-toast',
      'eggs on toast': 'egg-toast',
      'bacon bap': 'bap',
      'sausage bap': 'bap',
      'pancakes': 'pancakes-bacon',
      'kids breakfast': 'kids-breakfast',
      'kids beans on toast': 'kids-beans',
      'kids scambled egg & toast': 'kids-egg',
      'kids sausages': 'kids-sausage',
      'kids ham sandwich': 'kids-sandwich',
      'kids chicken nuggets': 'kids-nuggets',
      'kids pancakes': 'kids-pancakes',
      'dbl cheese burger': 'burger-double',
      'dbl bacon cheese burger': 'burger-double-bacon',
      'crispy chicken burger': 'burger-chicken',
      'halloumi burger': 'burger-halloumi',
      'jacket potato': 'jacket-cheese-beans',
      'wraps': 'wrap-chicken',
      'loaded fries': 'fries-hot-honey',
      'basket meal': 'basket-wings',
      'chips': 'side-chips',
      'sweet potato fries': 'side-sweet-fries',
      'halloumi sticks': 'side-halloumi',
    },
    descriptions: {
      'the front row':
          'Toast, fried bread, 3 eggs, 3 bacon, 3 black pudding, 3 sausages, 3 hash browns, mushrooms, beans, tomatoes and sauté potatoes',
      'hooker': 'Toast, 2 eggs, 2 bacon, 2 sausages, black pudding, mushrooms, hash brown, and beans or tinned tomatoes',
      'scrum half':
          'Toast, egg, bacon, sausage, black pudding, mushrooms, hash brown, and beans or tinned tomatoes. Veggie option available',
      'american breakfast': 'Scrambled egg, 2 fluffy pancakes, smoked streaky bacon and maple syrup',
      'steak and eggs': '8oz rump steak, 2 eggs, 2 hash browns and grilled tomatoes, with garlic butter or chimichurri',
      'breakfast wrap': 'Sausage, bacon, scrambled egg and cheese, with hash brown puffs and beans',
      'eggs benedict': 'Toasted English muffin, two poached eggs and hollandaise, with ham, or mushrooms and avocado',
      'avocado eggs': 'Smashed avocado on tiger bread toast with bacon, a poached egg and chilli sauce',
      'breakfast roll': 'Sausage patty, hash brown, streaky bacon, cheese and egg',
      'mushrooms on toast': 'Creamy garlic and herb mushrooms on toast with bacon and a poached egg',
      'kids breakfast': 'Pick any 5 items to build their breakfast',
      'kids sausages': 'With chips, and peas or beans',
      'kids ham sandwich': 'With cucumber sticks',
      'kids chicken nuggets': 'With chips, and peas or beans',
      'kids pancakes': 'With Nutella or maple syrup',
      'dbl cheese burger': 'American style cheese, pickles, lettuce, tomato and burger sauce',
      'dbl bacon cheese burger': 'American style cheese, bacon, pickles, lettuce, tomato and burger sauce',
      'crispy chicken burger': 'American style cheese, chipotle mayo, lettuce, tomato and burger sauce',
      'halloumi burger': 'Avocado, garlic mayo, sweet chilli sauce, lettuce and tomato',
    },
    pictured: {
      'pancakes': 'Pictured: bacon and maple syrup',
      'jacket potato': 'Pictured: cheese and beans',
      'wraps': 'Pictured: crispy chicken strips with hot honey',
      'loaded fries': 'Pictured: hot honey with crispy chicken strips',
      'basket meal': 'Pictured: sticky Korean chicken wings',
    },
  ),
};
