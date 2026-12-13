import 'models.dart';

/// The café's own dish photographs (credit "Photo: Scrum Five", the owner's
/// pictures on scrumvcafe.site), matched by hand to the dishes on the Vesopa
/// menu (owner, 2026-12-13: "In the app only": the live Vesopa menu is not
/// changed). Matched by the dish's name, so a dish re-added on the tills
/// keeps its photo. A dish the server gives a picture of its own shows that
/// instead. A dish with no photo of its own shows a drawn placeholder, never
/// another dish's photo.
///
/// Where one Vesopa dish has several fillings (Wraps, Loaded Fries ...), the
/// photo is of one of them and says which: [pictured].
class DishPhoto {
  const DishPhoto(this.file, [this.description, this.pictured]);

  /// `assets/dishes/<file>.webp`
  final String file;

  /// The website's own description of this exact dish, for a dish the tills
  /// give none.
  final String? description;

  /// For a dish with several options: which one is in the photo.
  final String? pictured;

  String get asset => 'assets/dishes/$file.webp';
}

const _photos = <String, DishPhoto>{
  'the front row': DishPhoto(
    'front-row',
    'Toast, fried bread, 3 eggs, 3 bacon, 3 black pudding, 3 sausages, 3 hash browns, mushrooms, beans, tomatoes and sauté potatoes',
  ),
  'hooker': DishPhoto('hooker', 'Toast, 2 eggs, 2 bacon, 2 sausages, black pudding, mushrooms, hash brown, and beans or tinned tomatoes'),
  'scrum half': DishPhoto(
    'scrum-half',
    'Toast, egg, bacon, sausage, black pudding, mushrooms, hash brown, and beans or tinned tomatoes. Veggie option available',
  ),
  'american breakfast': DishPhoto('american-breakfast', 'Scrambled egg, 2 fluffy pancakes, smoked streaky bacon and maple syrup'),
  'steak and eggs': DishPhoto('steak-eggs', '8oz rump steak, 2 eggs, 2 hash browns and grilled tomatoes, with garlic butter or chimichurri'),
  'breakfast wrap': DishPhoto('breakfast-wrap', 'Sausage, bacon, scrambled egg and cheese, with hash brown puffs and beans'),
  'eggs benedict': DishPhoto('eggs-benedict', 'Toasted English muffin, two poached eggs and hollandaise, with ham, or mushrooms and avocado'),
  'with salmon': DishPhoto('eggs-benedict-salmon', 'Toasted English muffin, two poached eggs, hollandaise and smoked salmon'),
  'avocado eggs': DishPhoto('avocado-eggs', 'Smashed avocado on tiger bread toast with bacon, a poached egg and chilli sauce'),
  'breakfast roll': DishPhoto('breakfast-roll', 'Sausage patty, hash brown, streaky bacon, cheese and egg'),
  'toast (2 slices)': DishPhoto('toast'),
  'mushrooms on toast': DishPhoto('mushrooms-toast', 'Creamy garlic and herb mushrooms on toast with bacon and a poached egg'),
  'eggs on toast': DishPhoto('egg-toast'),
  'bacon bap': DishPhoto('bap'),
  'sausage bap': DishPhoto('bap'),
  'pancakes': DishPhoto('pancakes-bacon', null, 'Pictured: bacon and maple syrup'),
  'kids breakfast': DishPhoto('kids-breakfast', 'Pick any 5 items to build their breakfast'),
  'kids beans on toast': DishPhoto('kids-beans'),
  'kids scambled egg & toast': DishPhoto('kids-egg'),
  'kids sausages': DishPhoto('kids-sausage', 'With chips, and peas or beans'),
  'kids ham sandwich': DishPhoto('kids-sandwich', 'With cucumber sticks'),
  'kids chicken nuggets': DishPhoto('kids-nuggets', 'With chips, and peas or beans'),
  'kids pancakes': DishPhoto('kids-pancakes', 'With Nutella or maple syrup'),
  'dbl cheese burger': DishPhoto('burger-double', 'American style cheese, pickles, lettuce, tomato and burger sauce'),
  'dbl bacon cheese burger': DishPhoto('burger-double-bacon', 'American style cheese, bacon, pickles, lettuce, tomato and burger sauce'),
  'crispy chicken burger': DishPhoto('burger-chicken', 'American style cheese, chipotle mayo, lettuce, tomato and burger sauce'),
  'halloumi burger': DishPhoto('burger-halloumi', 'Avocado, garlic mayo, sweet chilli sauce, lettuce and tomato'),
  'jacket potato': DishPhoto('jacket-cheese-beans', null, 'Pictured: cheese and beans'),
  'wraps': DishPhoto('wrap-chicken', null, 'Pictured: crispy chicken strips with hot honey'),
  'loaded fries': DishPhoto('fries-hot-honey', null, 'Pictured: hot honey with crispy chicken strips'),
  'basket meal': DishPhoto('basket-wings', null, 'Pictured: sticky Korean chicken wings'),
  'chips': DishPhoto('side-chips'),
  'sweet potato fries': DishPhoto('side-sweet-fries'),
  'halloumi sticks': DishPhoto('side-halloumi'),
};

String _key(String name) => name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// The café's photo of this dish, or null when there is none.
DishPhoto? photoFor(MenuItem item) => _photos[_key(item.name)];

/// Every photo the app carries, for warming the image cache.
Iterable<DishPhoto> get allPhotos => _photos.values;

/// What the dish is, in words: the tills' own description first.
String? descriptionOf(MenuItem item) => item.description ?? photoFor(item)?.description;
