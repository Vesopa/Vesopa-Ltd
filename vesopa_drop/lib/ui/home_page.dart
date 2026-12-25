import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import 'adaptive.dart';
import 'dish_sheet.dart';
import 'parts.dart';
import 'rail.dart';
import 'restaurant_page.dart';
import 'vesopa_mark.dart';

/// Home: where to deliver, search, delivery or collection, the restaurants on
/// Vesopa Drop and their popular dishes, all from the live Vesopa menus.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  /// On an iPad the page's content stops growing here and sits in the middle.
  static const double _widest = 1200;

  String _query = '';
  String? _section;
  final _typed = TextEditingController();
  final _box = FocusNode();

  /// The search box moves from under the title to beside it as the window
  /// widens: with this key it is the same box, with its words, its cursor and
  /// the keyboard still up.
  final _searchKey = GlobalKey();

  /// How far down the person last scrolled. In a window where the whole page
  /// fits there is nothing to scroll, so making it small again comes back
  /// here, not to the top.
  double _scrolledTo = 0;
  bool _restoring = false;
  (Size window, double width)? _laidOut;

  @override
  void dispose() {
    _typed.dispose();
    _box.dispose();
    super.dispose();
  }

  /// Called as the page is laid out. Under another page (a restaurant opened
  /// over it) it hears of the new window at once but only gets the new room
  /// when it is seen again, so both are watched. The keyboard changes neither.
  void _keepPlace(Size window, double width) {
    final now = (window, width);
    if (_laidOut != null && _laidOut != now) WidgetsBinding.instance.addPostFrameCallback((_) => _restoreScroll());
    _laidOut = now;
  }

  void _restoreScroll() {
    final search = _searchKey.currentContext;
    if (!mounted || search == null) return;
    final position = Scrollable.of(search, axis: Axis.vertical).position;
    final to = _scrolledTo.clamp(position.minScrollExtent, position.maxScrollExtent);
    if (to == position.pixels) return;
    _restoring = true;
    position.jumpTo(to);
    _restoring = false;
  }

  bool _onScrollEnd(ScrollEndNotification n) {
    if (!_restoring && n.depth == 0 && n.metrics.axis == Axis.vertical) _scrolledTo = n.metrics.pixels;
    return false;
  }

  /// The Search tab: this page from its top, with the search box ready to type
  /// in. After the frame, once the tab or the restaurant that was over this
  /// page has gone.
  void _startSearch() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _scrolledTo = 0;
    _restoreScroll();
    if (_box.hasFocus) {
      // Android's back puts the keyboard away and leaves the box chosen.
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    } else {
      _box.requestFocus();
    }
  });

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), width: toastWidth(context)));
  }

  void _addressHint() => _say('You can add your address at checkout.');

  void _searching(String text) {
    final query = text.trim().toLowerCase();
    // In a wide window the words above the box step aside for what it finds,
    // which starts at the top of the page.
    if (_query.isEmpty && query.isNotEmpty && Fit.of(context).wide) {
      _scrolledTo = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _restoreScroll());
    }
    setState(() => _query = query);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(shellTabProvider, (was, tab) {
      if (tab == ShellTab.search) {
        _startSearch();
      } else if (was == ShellTab.search) {
        _box.unfocus();
      }
    });
    final restaurants = ref.watch(restaurantsProvider);
    final pad = MediaQuery.paddingOf(context);
    final wide = Fit.of(context).wide;
    return LayoutBuilder(
      builder: (context, box) {
        _keepPlace(MediaQuery.sizeOf(context), box.maxWidth);
        // Beside the rail the page is narrower than the window, so the wide
        // layout measures the room it has been given.
        final edge = wide ? 32.0 : 20.0;
        final spare = box.maxWidth - pad.left - pad.right - 2 * edge - _widest;
        final gutter = wide && spare > 0 ? edge + spare / 2 : edge;
        final sides = EdgeInsets.only(left: pad.left + gutter, right: pad.right + gutter);
        final width = box.maxWidth - sides.horizontal;
        // The keyboard has made the page shorter than the window: what is left
        // of it is for what the search finds, not for the basket.
        final finding = wide && _query.isNotEmpty && MediaQuery.sizeOf(context).height - box.maxHeight > 120;
        return Stack(
          children: [
            const Positioned(top: -140, right: -120, child: _Glow()),
            RefreshIndicator(
              color: Drop.ink,
              backgroundColor: Drop.lime,
              onRefresh: () => ref.refresh(restaurantsProvider.future),
              child: NotificationListener<ScrollEndNotification>(
                onNotification: _onScrollEnd,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  slivers: [
                    SliverPadding(
                      padding: sides.copyWith(top: pad.top + (wide ? 30 : 14)),
                      sliver: SliverToBoxAdapter(child: wide ? _wideTop(width) : _top()),
                    ),
                    ...restaurants.when(
                      data: (list) => wide ? _wideContent(list, width, sides) : _content(list, sides),
                      loading: () => [
                        SliverPadding(
                          padding: sides,
                          sliver: SliverToBoxAdapter(child: _Loading(width: wide ? width : null)),
                        ),
                      ],
                      error: (e, _) => [
                        SliverPadding(
                          padding: sides,
                          sliver: SliverToBoxAdapter(
                            child: _Problem(message: '$e', onRetry: () => ref.invalidate(restaurantsProvider)),
                          ),
                        ),
                      ],
                    ),
                    // Room for the basket bar, and on a phone the tab bar under it.
                    SliverToBoxAdapter(child: SizedBox(height: pad.bottom + (wide ? 118 : 190))),
                  ],
                ),
              ),
            ),
            Positioned(
              left: pad.left + (wide ? edge : 16),
              right: pad.right + (wide ? edge : 16),
              bottom: wide ? pad.bottom + 16 : (pad.bottom > 0 ? pad.bottom : 16) + 66 + 12,
              child: finding ? const SizedBox.shrink() : BasketBar(showRestaurant: true, onTap: () => openBasket(context)),
            ),
          ],
        );
      },
    );
  }

  Widget get _search => _Search(
    key: _searchKey,
    controller: _typed,
    focus: _box,
    onChanged: _searching,
    onFilters: () => _say('Choose a section under the search box to narrow the list.'),
  );

  Widget _title(double size) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('VESOPA DROP', style: Drop.display(13, weight: 600, color: Drop.lime).copyWith(letterSpacing: 2.9)),
      const SizedBox(height: 6),
      Text.rich(
        TextSpan(
          children: [
            const TextSpan(text: 'Order It. Get It.\n'),
            TextSpan(
              text: 'Enjoy It.',
              style: Drop.display(size, color: Drop.lime, height: 1.05),
            ),
          ],
        ),
        style: Drop.display(size, height: 1.05),
      ),
    ],
  );

  Widget _top() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Header(onAddress: _addressHint),
      const SizedBox(height: 22),
      _title(34),
      const SizedBox(height: 18),
      _search,
      const SizedBox(height: 16),
      const _ModeToggle(),
    ],
  );

  /// The top of a wide window: the address and Delivery or Collection on one
  /// line, then the title with the search box beside it where there is room,
  /// under it where there is not (an upright iPad, or very large text).
  ///
  /// The title goes while something is typed, and the box moves up into its
  /// place: on an iPad on its side the keyboard leaves room for little else.
  Widget _wideTop(double width) {
    final text = _textScale(context);
    final header = _Header(onAddress: _addressHint, mark: false);
    final toggle = SizedBox(width: 248 * text, child: const _ModeToggle());
    final beside = width / text >= 800;
    final box = SizedBox(width: (width * .42).clamp(340, 480), child: _search);
    final searching = _query.isNotEmpty;
    if (searching && beside) {
      return Row(
        children: [
          Expanded(child: header),
          const SizedBox(width: 20),
          box,
          const SizedBox(width: 20),
          toggle,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (width / text >= 420)
          Row(
            children: [
              Expanded(child: header),
              const SizedBox(width: 16),
              toggle,
            ],
          )
        else ...[
          header,
          const SizedBox(height: 14),
          const _ModeToggle(),
        ],
        SizedBox(height: searching ? 18 : 26),
        if (beside)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: _title(46)),
              const SizedBox(width: 32),
              box,
            ],
          )
        else ...[
          if (!searching) ...[_title(42), const SizedBox(height: 20)],
          MaxWidth(width: _readable, alignment: Alignment.topLeft, child: _search),
        ],
      ],
    );
  }

  bool _matches(String s) => _query.isEmpty || s.toLowerCase().contains(_query);

  List<Restaurant> _shown(List<Restaurant> all) => [
    for (final r in all)
      if ((_section == null || r.sections.contains(_section)) &&
          (_matches(r.name) || r.sections.any(_matches) || r.dishes.any((d) => _matches(d.name))))
        r,
  ];

  /// The menu sections to choose from, in a row that scrolls sideways.
  Widget _sections(List<Restaurant> all, {required double height, required EdgeInsets padding}) {
    final sections = <String>{for (final r in all) ...r.sections}.toList();
    if (sections.isEmpty) return const SliverToBoxAdapter();
    return SliverToBoxAdapter(
      child: SizedBox(
        height: height,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: padding,
          children: [
            _Chip(label: 'All', selected: _section == null, onTap: () => setState(() => _section = null)),
            for (final s in sections)
              _Chip(label: s, selected: _section == s, onTap: () => setState(() => _section = _section == s ? null : s)),
          ],
        ),
      ),
    );
  }

  List<Widget> _content(List<Restaurant> all, EdgeInsets sides) {
    final shown = _shown(all);
    // Words are looked for on the whole menu: a search for "burger" only among
    // the popular dishes finds nothing.
    final asked = _query.isEmpty ? const <(Restaurant, Dish)>[] : _dishesFor(shown, 12);
    final dishes = asked.isNotEmpty
        ? asked
        : [
            for (final r in shown)
              for (final d in _popular(r))
                if (d.available && (_section == null || d.section == _section) && (_matches(d.name) || _matches(r.name))) (r, d),
          ];

    // The card rows are fixed-height strips, so they grow with the phone's
    // text size: a picture plus room for the words at that size.
    final text = MediaQuery.textScalerOf(context).scale(1);
    final restaurantRow = 136 + 64 * text;
    final dishRow = 104 + 26 + (52 * text > 48 ? 52 * text : 48.0);

    return [
      _sections(all, height: 18 + 36 * (text < 1.2 ? 1 : text / 1.2), padding: sides.copyWith(top: 18)),
      SliverToBoxAdapter(child: _Heading('Featured near you', sides: sides)),
      SliverToBoxAdapter(
        child: SizedBox(
          height: restaurantRow,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: sides,
            children: [
              for (final r in shown) _RestaurantCard(restaurant: r, onTap: () => openRestaurant(context, r.slug)),
              if (shown.isEmpty) const _Empty('No restaurant matches that yet.'),
              const _NextVenueCard(),
            ],
          ),
        ),
      ),
      if (dishes.isNotEmpty) ...[
        SliverToBoxAdapter(child: _Heading(asked.isEmpty ? 'Popular right now' : 'Matching dishes', sides: sides)),
        SliverToBoxAdapter(
          child: SizedBox(
            height: dishRow,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: sides,
              itemCount: dishes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _DishCard(dish: dishes[i].$2, onAdd: () => showDish(context, dishes[i].$1, dishes[i].$2)),
            ),
          ),
        ),
      ],
    ];
  }

  /// A wide window: cards in rows that fill the width. With a single
  /// restaurant on Vesopa Drop, one large card for it, beside its popular
  /// dishes when the window is wide enough; with more, a grid of them. A search
  /// has its own list instead.
  List<Widget> _wideContent(List<Restaurant> all, double width, EdgeInsets sides) {
    final text = _textScale(context);
    final searching = _query.isNotEmpty;
    final above = searching ? 14.0 : 24.0;
    return [
      _sections(
        all,
        height: above + 44 * (text < 1.2 ? 1 : text / 1.2),
        padding: sides.copyWith(top: above),
      ),
      SliverPadding(
        padding: sides,
        sliver: SliverList.list(children: searching ? _found(all, width, text) : _browsing(all, width, text)),
      ),
    ];
  }

  /// What a search found, the dishes first: short rows, so that a few of them,
  /// names, prices and all, fit above a keyboard. A restaurant found by its
  /// own name is one of them; those that only have what was asked for follow.
  List<Widget> _found(List<Restaurant> all, double width, double text) {
    final shown = _shown(all);
    final named = shown.where((r) => _matches(r.name)).toList();
    final others = shown.where((r) => !_matches(r.name)).toList();
    final dishes = _dishesFor(shown, 12);
    final columns = Fit.columns(width, min: 280 * text, most: 3);
    void see(Restaurant r) => openRestaurant(context, r.slug);
    return [
      if (shown.isEmpty) const Padding(padding: EdgeInsets.only(top: 18), child: _NoMatch()),
      if (named.isNotEmpty || dishes.isNotEmpty) _Heading(named.isEmpty ? 'Matching dishes' : 'Matches', top: 16),
      ..._rows(columns, width, gap: 12, [
        for (final r in named)
          (_) => _FoundTile(
            picture: Picture(asset: r.coverAsset, url: r.coverAsset == null ? r.coverUrl : null, label: r.name),
            name: r.name,
            note: r.canOrder ? 'See the menu' : 'Closed just now',
            icon: Icons.arrow_forward_rounded,
            onTap: () => see(r),
          ),
        for (final (r, d) in dishes)
          (_) => _FoundTile(
            picture: Picture(asset: d.photoAsset, url: d.imageUrl, label: d.name),
            name: d.name,
            note: money(d.pricePence),
            icon: Icons.add_rounded,
            onTap: () => showDish(context, r, d),
          ),
      ]),
      if (others.isNotEmpty) ...[
        _Heading(others.length == 1 ? 'Restaurant' : 'Restaurants'),
        if (all.length == 1)
          _Feature(restaurant: others.first, across: width / text >= 480, width: width, onTap: () => see(others.first))
        else
          ..._rows(Fit.columns(width, min: 236 * text).clamp(1, all.length + 1), width, [
            for (final r in others) (width) => _RestaurantCard(restaurant: r, cell: width, onTap: () => see(r)),
          ]),
      ],
    ];
  }

  List<Widget> _browsing(List<Restaurant> all, double width, double text) {
    final shown = _shown(all);
    final single = all.length == 1;
    final beside = single && _besideFits(width, text);
    final left = _featureWidth(width);
    const gap = _besideGap;

    final dishWidth = beside ? width - left - gap : width;
    final dishColumns = Fit.columns(dishWidth, min: (beside ? 160 : 180) * text, most: beside ? 3 : 4);
    // Whole rows, eight or nine dishes, so the grid ends in a straight line.
    final dishes = _dishesFor(shown, (8 / dishColumns).ceil() * dishColumns);
    final dishRows = _rows(dishColumns, dishWidth, [
      for (final (r, d) in dishes) (width) => _DishTile(dish: d, width: width, onTap: () => showDish(context, r, d)),
    ]);

    Widget feature({required bool across, required double width}) => shown.isEmpty
        ? const _NoMatch()
        : _Feature(restaurant: shown.first, across: across, width: width, onTap: () => openRestaurant(context, shown.first.slug));
    const featured = _Heading('Featured near you');
    const popular = _Heading('Popular right now');

    return [
      if (beside && dishes.isNotEmpty)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: left,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  featured,
                  feature(across: false, width: left),
                  const SizedBox(height: 16),
                  const _NextVenueStrip(),
                ],
              ),
            ),
            const SizedBox(width: gap),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [popular, ...dishRows]),
            ),
          ],
        )
      else ...[
        featured,
        if (single) ...[
          feature(across: width / text >= 480, width: width),
          const SizedBox(height: 16),
          const _NextVenueStrip(),
        ] else
          // As many columns as there are cards to fill them, counted before a
          // section is chosen so cards keep their size.
          ..._rows(Fit.columns(width, min: 236 * text).clamp(1, all.length + 1), width, [
            for (final r in shown) (width) => _RestaurantCard(restaurant: r, cell: width, onTap: () => openRestaurant(context, r.slug)),
            if (shown.isEmpty) (_) => const _Empty('No restaurant matches that yet.'),
            (_) => const _NextVenueCard(width: null),
          ]),
        if (dishes.isNotEmpty) ...[popular, ...dishRows],
      ],
    ];
  }

  /// Up to [most] dishes for a wide window, taking turns between the
  /// restaurants. The person's section and search choose the dishes first and
  /// the popular ones are picked from those, so the grid beside a restaurant
  /// is not left empty by a section with nothing marked popular. Words in the
  /// search box also find dishes with no photo.
  List<(Restaurant, Dish)> _dishesFor(List<Restaurant> shown, int most) {
    List<Dish> picks(Restaurant r) {
      final found = [
        for (final d in r.dishes)
          if (d.available && (_section == null || d.section == _section) && _matches(d.name)) d,
      ];
      final marked = found.where((d) => d.popular);
      final pictured = found.where((d) => !d.popular && d.hasPhoto);
      if (_query.isEmpty) return (marked.isNotEmpty ? marked : pictured).take(most).toList();
      return [...marked, ...pictured, ...found.where((d) => !d.popular && !d.hasPhoto)].take(most).toList();
    }

    final each = [for (final r in shown) (r, picks(r))];
    return [
      for (var i = 0; i < most; i++)
        for (final (r, dishes) in each)
          if (i < dishes.length) (r, dishes[i]),
    ].take(most).toList();
  }

  /// The restaurant's own "popular" dishes; with none marked, its dishes
  /// with a photo, so the row is never a wall of blank cards.
  static List<Dish> _popular(Restaurant r) {
    final marked = r.dishes.where((d) => d.popular).toList();
    if (marked.isNotEmpty) return marked.take(8).toList();
    return r.dishes.where((d) => d.hasPhoto).take(8).toList();
  }
}

/// How much larger than usual the words are, never less than 1: a layout
/// that fits at the usual size needs that much more room.
double _textScale(BuildContext context) => math.max(1, MediaQuery.textScalerOf(context).scale(1));

/// The search box and a message stop growing here.
const double _readable = 720;

/// The only restaurant's large card has the dishes beside it from an 11-inch
/// iPad on its side; in a narrower window, or with larger text, under it.
bool _besideFits(double width, double text) => width / text >= 940;
double _featureWidth(double width) => (width * .42).clamp(380.0, 500.0).roundToDouble();
const double _besideGap = 28;

/// A picture's side: within its limits, and on a whole point, so no bright
/// line of the photo shows along the edge of a shade drawn over it.
double _photo(double size, double least, double most) => size.clamp(least, most).roundToDouble();

/// Cards in rows of [columns], each told its own width; the cards in a row are
/// as tall as the tallest, however long the words or large the text.
List<Widget> _rows(int columns, double width, List<Widget Function(double width)> cards, {double gap = 16}) {
  final cell = (width - gap * (columns - 1)) / columns;
  return [
    for (var i = 0; i < cards.length; i += columns)
      Padding(
        padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var c = i; c < i + columns; c++) ...[
                if (c > i) SizedBox(width: gap),
                Expanded(child: c < cards.length ? cards[c](cell) : const SizedBox.shrink()),
              ],
            ],
          ),
        ),
      ),
  ];
}

class _Glow extends StatelessWidget {
  const _Glow();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: SizedBox(
      width: 340,
      height: 340,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [Color(0x47A5C715), Color(0x00A5C715)], stops: [0, .7]),
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.onAddress, this.mark = true});

  final VoidCallback onAddress;

  /// The Vesopa mark on the right; the rail of a wide window has it already.
  final bool mark;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          button: true,
          label: 'Deliver to: set your address',
          child: InkWell(
            onTap: onAddress,
            borderRadius: BorderRadius.circular(12),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Deliver to',
                    style: TextStyle(fontSize: 12, color: Drop.soft, fontWeight: FontWeight.w500),
                  ),
                  SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Set your address',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                      SizedBox(width: 6),
                      Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: Drop.lime),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      if (mark)
        Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [BoxShadow(color: Color(0x40A5C715), blurRadius: 20, offset: Offset(0, 6))],
          ),
          child: const VesopaMark(width: 28),
        ),
    ],
  );
}

class _Search extends StatelessWidget {
  const _Search({super.key, required this.controller, required this.focus, required this.onChanged, required this.onFilters});

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onFilters;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: TextField(
          key: const Key('search'),
          controller: controller,
          focusNode: focus,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 15),
          cursorColor: Drop.lime,
          decoration: InputDecoration(
            hintText: 'Search dishes or restaurants',
            hintStyle: const TextStyle(color: Drop.soft),
            prefixIcon: const Icon(Icons.search_rounded, color: Drop.soft),
            filled: true,
            fillColor: const Color(0x12FFFFFF),
            contentPadding: const EdgeInsets.symmetric(vertical: 15),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0x1AFFFFFF)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0x1AFFFFFF)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Drop.lime),
            ),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Material(
        color: Drop.lime,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onFilters,
          borderRadius: BorderRadius.circular(16),
          child: const SizedBox(
            width: 50,
            height: 50,
            child: Icon(Icons.tune_rounded, color: Drop.ink, semanticLabel: 'Filters'),
          ),
        ),
      ),
    ],
  );
}

class _ModeToggle extends ConsumerWidget {
  const _ModeToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(anyDeliversProvider) == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) ref.read(orderModeProvider.notifier).noDeliveryAnywhere();
      });
    }
    final mode = ref.watch(orderModeProvider);
    Widget tab(OrderMode m, String label) {
      final on = mode == m;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              ref.read(orderModeProvider.notifier).set(m);
            },
            borderRadius: BorderRadius.circular(11),
            // The white half sliding over says it was tapped; no ripple.
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            enableFeedback: false,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? Drop.white : Colors.transparent, borderRadius: BorderRadius.circular(11)),
              child: Text(
                label,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? Drop.ink : Drop.softer),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0x0FFFFFFF), borderRadius: BorderRadius.circular(14)),
      child: Material(
        type: MaterialType.transparency,
        child: Row(children: [tab(OrderMode.delivery, 'Delivery'), tab(OrderMode.collection, 'Collection')]),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Drop.lime : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? Drop.lime : const Color(0x24FFFFFF)),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: selected ? Drop.ink : const Color(0xFFE6E6E0)),
          ),
        ),
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.sides = EdgeInsets.zero, this.top = 24});

  final String text;
  final EdgeInsets sides;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: sides.copyWith(top: top, bottom: 12),
    child: Semantics(header: true, child: Text(text, style: Drop.display(20, weight: 600))),
  );
}

class _RestaurantCard extends StatelessWidget {
  const _RestaurantCard({required this.restaurant, required this.onTap, this.cell});

  final Restaurant restaurant;
  final VoidCallback onTap;

  /// Its width in a wide window's grid, which it fills; null in the phone's
  /// sideways strip, where the card has its own size.
  final double? cell;

  @override
  Widget build(BuildContext context) {
    final r = restaurant;
    final cell = this.cell;
    return Padding(
      padding: EdgeInsets.only(right: cell == null ? 12 : 0),
      child: Material(
        color: Drop.card,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: cell ?? 272,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Drop.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: cell == null ? 136 : _photo(cell * .54, 136, 240),
                  width: double.infinity,
                  child: _Cover(restaurant: r),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(14, 11, 14, cell == null ? 0 : 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [r.cuisines, r.subtitle].where((s) => s.isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: Drop.soft),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A restaurant's picture, with the time for the chosen way to order, or that
/// it is closed. Fills the box it is given.
class _Cover extends ConsumerWidget {
  const _Cover({required this.restaurant});

  final Restaurant restaurant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = restaurant;
    final mode = ref.watch(orderModeProvider);
    final delivers = ref.watch(deliversProvider(r.slug));
    final minutes = mode == OrderMode.delivery ? ref.watch(deliveryMinutesProvider(r.slug)) : r.collectionMinutes;
    final pill = minutes != null ? '$minutes min' : (mode == OrderMode.delivery && delivers == false ? 'Collection only' : null);
    return Stack(
      fit: StackFit.expand,
      children: [
        Hero(
          tag: 'cover-${r.slug}',
          child: Picture(asset: r.coverAsset, url: r.coverAsset == null ? r.coverUrl : null, label: r.name),
        ),
        if (!r.canOrder)
          Container(
            color: const Color(0xB30B0B0A),
            alignment: Alignment.center,
            child: Text(
              r.opens == null ? 'Closed today' : 'Closed · opens ${r.opens}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
        if (r.canOrder && pill != null) Positioned(right: 10, bottom: 10, child: _Pill(pill, dark: true)),
      ],
    );
  }
}

/// The only restaurant on Vesopa Drop, in a wide window: a large card, with
/// the picture on top, or [across] with the words beside it.
class _Feature extends StatelessWidget {
  const _Feature({required this.restaurant, required this.across, required this.width, required this.onTap});

  final Restaurant restaurant;
  final bool across;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = restaurant;
    final words = Padding(
      padding: EdgeInsets.all(across ? 24 : 20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r.name, style: Drop.display(across && width >= 640 ? 28 : 24, height: 1.15)),
          const SizedBox(height: 8),
          if (r.cuisines.isNotEmpty) Text(r.cuisines, style: const TextStyle(fontSize: 14, color: Drop.softer, height: 1.45)),
          for (final line in [r.subtitle, if (r.canOrder && r.closes != null) 'Open until ${r.closes}'])
            if (line.isNotEmpty) Text(line, style: const TextStyle(fontSize: 14, color: Drop.soft, height: 1.45)),
          const SizedBox(height: 18),
          Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
            decoration: BoxDecoration(color: Drop.lime, borderRadius: BorderRadius.circular(14)),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    'See the menu',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Drop.ink),
                  ),
                ),
                SizedBox(width: 6),
                Icon(Icons.arrow_forward_rounded, size: 20, color: Drop.ink),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      child: Material(
        color: Drop.card,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 220),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Drop.line),
            ),
            child: across
                ? IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: _photo(width * .46, 200, 520),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: _photo(width * .28, 220, 300)),
                            child: Stack(
                              children: [Positioned.fill(child: _Cover(restaurant: r))],
                            ),
                          ),
                        ),
                        Expanded(child: words),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: _photo(width * .6, 220, 320),
                        child: _Cover(restaurant: r),
                      ),
                      words,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.dark = false});

  final String text;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: dark ? const Color(0xC70B0B0A) : Drop.lime, borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: dark ? Drop.white : Drop.ink),
    ),
  );
}

class _NextVenueCard extends StatelessWidget {
  const _NextVenueCard({this.width = 196});

  /// Null fills the cell of a grid.
  final double? width;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: const Color(0x73A5C715), width: 1.5),
    ),
    // With very large text the words shrink to fit rather than spill out.
    child: const FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 162,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded, color: Drop.lime, size: 30),
            SizedBox(height: 8),
            Text(
              'More restaurants soon',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 4),
            Text(
              'Restaurants on Vesopa EPOS join here',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Drop.soft, height: 1.4),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The same news as [_NextVenueCard], as a strip under the large card.
class _NextVenueStrip extends StatelessWidget {
  const _NextVenueStrip();

  @override
  Widget build(BuildContext context) => MergeSemantics(
    // Read out as one thing, in its place: left to itself, its words become the
    // name of everything around it.
    child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0x73A5C715), width: 1.5),
      ),
      child: const Row(
        children: [
          Icon(Icons.add_rounded, color: Drop.lime, size: 30),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('More restaurants soon', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                SizedBox(height: 2),
                Text('Restaurants on Vesopa EPOS join here', style: TextStyle(fontSize: 13, color: Drop.soft, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// A dish in a wide window's grid: the whole card opens it.
class _DishTile extends StatelessWidget {
  const _DishTile({required this.dish, required this.width, required this.onTap});

  final Dish dish;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    void open() {
      HapticFeedback.lightImpact();
      onTap();
    }

    return Semantics(
      button: true,
      label: '${dish.name}, ${money(dish.pricePence)}',
      onTap: open,
      excludeSemantics: true,
      child: Material(
        color: Drop.card,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Drop.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: _photo(width * .64, 104, 190),
                  child: Picture(asset: dish.photoAsset, url: dish.imageUrl, label: dish.name),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                  child: Text(
                    dish.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.25),
                  ),
                ),
                // A name on two lines makes its whole row taller: prices and
                // buttons stay in line along the bottom.
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 10, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          money(dish.pricePence),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Drop.lime),
                        ),
                      ),
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: Drop.lime, borderRadius: BorderRadius.circular(14)),
                        child: const Icon(Icons.add_rounded, color: Drop.ink),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Something a search found, in a wide window: its picture at the side, so a
/// row of these is not much taller than its button. The whole of it opens.
class _FoundTile extends StatelessWidget {
  const _FoundTile({required this.picture, required this.name, required this.note, required this.icon, required this.onTap});

  final Widget picture;
  final String name;
  final String note;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    void open() {
      HapticFeedback.lightImpact();
      onTap();
    }

    return Semantics(
      button: true,
      label: '$name, $note',
      onTap: open,
      excludeSemantics: true,
      child: Material(
        color: Drop.card,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Drop.line),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 96,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 88),
                    child: Stack(children: [Positioned.fill(child: picture)]),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.25),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          note,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Drop.lime),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Center(
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: Drop.lime, borderRadius: BorderRadius.circular(14)),
                    child: Icon(icon, color: Drop.ink),
                  ),
                ),
                const SizedBox(width: 14),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DishCard extends StatelessWidget {
  const _DishCard({required this.dish, required this.onAdd});

  final Dish dish;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Container(
    width: 164,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Drop.card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Drop.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 104,
          width: double.infinity,
          child: Picture(asset: dish.photoAsset, url: dish.imageUrl, label: dish.name),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dish.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      money(dish.pricePence),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Drop.lime),
                    ),
                  ],
                ),
              ),
              Material(
                color: Drop.lime,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onAdd();
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(Icons.add_rounded, color: Drop.ink, semanticLabel: 'Add ${dish.name}'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: 220,
    margin: const EdgeInsets.only(right: 12),
    alignment: Alignment.center,
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Drop.soft),
    ),
  );
}

/// Where the only restaurant's large card would be, when the search or the
/// section leaves it out.
class _NoMatch extends StatelessWidget {
  const _NoMatch();

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 140),
    padding: const EdgeInsets.all(24),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Drop.card,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Drop.line),
    ),
    child: const Text(
      'No restaurant matches that yet.',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 15, color: Drop.soft),
    ),
  );
}

/// Shapes where the restaurants will be, while the live menus load.
class _Loading extends StatelessWidget {
  const _Loading({this.width});

  /// The room there is in a wide window; null on a phone.
  final double? width;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading restaurants',
    child: width == null
        ? Padding(
            padding: const EdgeInsets.only(top: 34),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bone(160, 22),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(flex: 3, child: _bone(double.infinity, 190)),
                    const SizedBox(width: 12),
                    Expanded(child: _bone(double.infinity, 190)),
                  ],
                ),
              ],
            ),
          )
        : _page(width!, _textScale(context)),
  );

  /// The page as it will be: the sections, then the large card with the dishes
  /// beside it or under it, so little moves when the menus arrive.
  Widget _page(double width, double text) {
    final beside = _besideFits(width, text);
    final left = _featureWidth(width);
    final feature = [_bone(180, 22), const SizedBox(height: 14), _bone(double.infinity, beside ? left : 240)];
    final dishes = [
      _bone(180, 22),
      const SizedBox(height: 14),
      ..._rows(3, width, [for (var i = 0; i < 6; i++) (_) => _bone(double.infinity, 200)]),
    ];
    Widget column(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: column([
        Row(
          children: [
            for (final w in const [48.0, 92.0, 70.0, 84.0, 60.0])
              Padding(padding: const EdgeInsets.only(right: 8), child: _bone(w, 44, radius: 22)),
          ],
        ),
        const SizedBox(height: 27),
        if (beside)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: left, child: column(feature)),
              const SizedBox(width: _besideGap),
              Expanded(child: column(dishes)),
            ],
          )
        else ...[
          ...feature,
          const SizedBox(height: 32),
          ...dishes,
        ],
      ]),
    );
  }

  static Widget _bone(double w, double h, {double radius = 18}) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(color: const Color(0x0FFFFFFF), borderRadius: BorderRadius.circular(radius)),
  );
}

class _Problem extends StatelessWidget {
  const _Problem({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 32),
    child: MaxWidth(
      width: _readable,
      alignment: Alignment.topLeft,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Drop.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Drop.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('We couldn\'t load the restaurants', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(message, style: const TextStyle(color: Drop.softer, height: 1.4)),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                backgroundColor: Drop.lime,
                foregroundColor: Drop.ink,
                minimumSize: const Size(0, 48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: const Text('Try again', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    ),
  );
}
