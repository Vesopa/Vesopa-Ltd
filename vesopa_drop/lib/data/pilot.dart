/// What Vesopa Drop knows about a restaurant before the server can say it
/// itself: today, only the pilot, Scrum V Café & Bistro.
///
/// The live Vesopa venue for the café is `pontardawe-rfc` (the club's tills),
/// so its name there is "Pontardawe RFC"; the owner's name for the café is
/// "Scrum V Café & Bistro" (owner, 2026-12-07). The dish photos are the café's
/// own ("Photo: Scrum Five"), the same files Scrum V Express carries, matched
/// by dish name. A dish with no photo gets a drawn card, never another dish's
/// photo. When restaurants can upload their own pictures and names to Vesopa
/// Drop, this file goes.
class PilotVenue {
  const PilotVenue({required this.name, required this.subtitle, required this.photos, this.cover});

  final String name;
  final String subtitle;
  final Map<String, String> photos;
  final String? cover;

  String? photoFor(String slug, String dish) {
    final file = photos[dish.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ')];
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
      'with salmon': 'eggs-benedict-salmon',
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
  ),
};
