import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/basket.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import 'adaptive.dart';
import 'basket_page.dart';
import 'dish_sheet.dart';
import 'parts.dart';
import 'rail.dart';

void openRestaurant(BuildContext context, String slug) {
  HapticFeedback.selectionClick();
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RestaurantPage(slug: slug)));
}

void openBasket(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BasketPage(), fullscreenDialog: true));

/// One restaurant: its picture, whether it is open, delivery and collection
/// times, and its live menu by section, on white (the approved design).
///
/// A phone-width window has the phone design. A wide one (the approved iPad
/// design) has the side rail, the menu as a grid of cards with a search, and,
/// when there is room, the basket beside it.
class RestaurantPage extends ConsumerStatefulWidget {
  const RestaurantPage({super.key, required this.slug});

  final String slug;

  @override
  ConsumerState<RestaurantPage> createState() => _RestaurantPageState();
}

/// Where the person is on the menu, in terms that mean the same in every
/// layout: how far [into] a section, 0 to 1. No section: above the first one.
typedef _Place = ({String? section, double into});

class _RestaurantPageState extends ConsumerState<RestaurantPage> {
  static const _top = (section: null, into: 0.0);

  final _keys = <String, GlobalKey>{};
  final _end = GlobalKey();
  final _scroll = ScrollController();
  String? _section;
  bool _collapsed = false;

  // Wide windows only. All of it is kept while the window is narrow, so
  // widening it again brings the search back as it was.
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchField = GlobalKey();
  String _query = '';
  bool _wide = false;

  /// The sections on the page just now: all of them, or those a search found.
  List<String> _shown = const [];
  _Place _place = _top;
  _Place _beforeSearch = _top;

  /// The page is scrolling itself (a section was chosen, or the window was
  /// resized), so where it passes is not where the person is.
  bool _moving = false;
  int _move = 0;
  (WindowSize, double, double, bool)? _laidOut;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scrolled);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _scrolled() {
    if (!_scroll.hasClients) return;
    // The name shows in the phone's top bar only once the photo has scrolled away.
    final c = _scroll.offset > 180;
    if (c != _collapsed) setState(() => _collapsed = c);
    if (_moving) return;
    _place = _placeNow() ?? _place;
    if (!_wide || _shown.isEmpty) return;
    final s = _sectionInView();
    if (s != _section) setState(() => _section = s);
  }

  /// The scroll offset at which a heading sits right under the pinned bars.
  double? _startOf(GlobalKey? key) {
    final sliver = key?.currentContext?.findRenderObject();
    if (sliver is! RenderSliver || !sliver.attached || sliver.geometry == null) return null;
    return RenderAbstractViewport.of(sliver).getOffsetToReveal(sliver, 0).offset;
  }

  _Place? _placeNow() {
    final at = _scroll.offset;
    final starts = [
      for (final s in _shown)
        if (_startOf(_keys[s]) case final start?) (section: s, start: start),
    ];
    if (starts.isEmpty) return null;
    final first = starts.first.start;
    if (at < first - .5) return (section: null, into: (at / first).clamp(0.0, 1.0));
    final i = starts.lastIndexWhere((s) => s.start <= at + .5);
    final from = starts[i].start;
    final to = i + 1 < starts.length ? starts[i + 1].start : _startOf(_end) ?? from;
    return (section: starts[i].section, into: to > from ? ((at - from) / (to - from)).clamp(0.0, 1.0) : 0.0);
  }

  double? _offsetOf(_Place place) {
    if (_shown.isEmpty) return 0;
    final first = _startOf(_keys[_shown.first]);
    if (first == null) return null;
    if (place.section == null) return first * place.into;
    final i = _shown.indexOf(place.section!);
    // Its section is not among those a search found: the start of the results.
    if (i < 0) return first;
    final from = _startOf(_keys[_shown[i]]) ?? first;
    final to = (i + 1 < _shown.length ? _startOf(_keys[_shown[i + 1]]) : _startOf(_end)) ?? from;
    return from + (to - from) * place.into;
  }

  /// The section to light up: the one whose dishes are at the top. At the very
  /// end it is the last one, which can be too short ever to reach the top.
  String _sectionInView() {
    final position = _scroll.position;
    if (position.maxScrollExtent > 0 && position.pixels >= position.maxScrollExtent - 1) return _shown.last;
    return _shown.lastWhere((s) => (_startOf(_keys[s]) ?? double.infinity) <= position.pixels + 90, orElse: () => _shown.first);
  }

  /// Puts [place] back under the pinned bars once the new layout is on the
  /// screen. Sections further down are only measured as they come near, so it
  /// looks again after it has moved.
  void _goTo(_Place place, {int tries = 4}) {
    final move = ++_move;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || move != _move) return;
      // A glide to a section that was under way when the window changed was
      // going to the old layout's offset: stop it here.
      final gliding = _moving;
      _moving = false;
      final to = _offsetOf(place);
      if (to == null) return;
      final position = _scroll.position;
      final at = to.clamp(position.minScrollExtent, position.maxScrollExtent);
      if (gliding || (at - position.pixels).abs() >= 1) {
        _moving = true;
        _scroll.jumpTo(at);
        _moving = false;
        if (tries > 1) {
          _goTo(place, tries: tries - 1);
          WidgetsBinding.instance.scheduleFrame();
        }
      }
    });
  }

  /// Called while laying out. The same dishes stay in front of the person
  /// when the window changes size, though they sit at another offset.
  void _fitChanged((WindowSize, double, double, bool) fit) {
    final was = _laidOut;
    _laidOut = fit;
    if (was == null || was == fit) return;
    // Back to a wide window with a search still in the box: clearing it goes
    // to where the person has scrolled since.
    if (fit.$1.wide && !was.$1.wide && _query.isNotEmpty) _beforeSearch = _place;
    _section = _place.section ?? _shown.firstOrNull;
    _goTo(_place);
  }

  void _jump(String section) {
    HapticFeedback.selectionClick();
    setState(() => _section = section);
    if (_wide) {
      unawaited(_glideTo(section));
      return;
    }
    final ctx = _keys[section]?.currentContext;
    if (ctx != null) {
      final reduce = MediaQuery.disableAnimationsOf(context);
      Scrollable.ensureVisible(
        ctx,
        duration: reduce ? Duration.zero : const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      );
    }
  }

  Future<void> _glideTo(String section) async {
    final place = (section: section, into: 0.0);
    final to = _offsetOf(place);
    if (to == null) return;
    final position = _scroll.position;
    final at = to.clamp(position.minScrollExtent, position.maxScrollExtent);
    final move = ++_move;
    _place = place;
    if (!MediaQuery.disableAnimationsOf(context)) {
      _moving = true;
      await _scroll.animateTo(at, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic);
      if (!mounted || move != _move) return;
      _moving = false;
      // A finger stopped it on the way: that is where the person wants to be.
      if ((_scroll.offset - at).abs() > 1) return _scrolled();
    }
    _goTo(place);
  }

  void _searching(String text) {
    final query = text.trim();
    if (query == _query) return;
    if (_query.isEmpty) _beforeSearch = _place;
    if (query.isEmpty) {
      // The whole menu again, where it was before the search.
      _place = _beforeSearch;
      setState(() {
        _query = query;
        _section = _place.section;
      });
      _goTo(_place);
      return;
    }
    setState(() => _query = query);
    // The matches start at the top of the list, not wherever the menu was.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      setState(() => _section = _shown.firstOrNull);
      final results = (section: _shown.firstOrNull, into: 0.0);
      final first = _offsetOf(results);
      if (_moving || (first != null && _scroll.offset > first)) {
        _place = results;
        _goTo(results);
      } else {
        _place = _placeNow() ?? _top;
      }
    });
  }

  void _clearSearch() {
    _search.clear();
    _searching('');
  }

  /// Every word typed is somewhere in [text], in any order.
  bool _says(String text) {
    final said = text.toLowerCase();
    return _query.toLowerCase().split(RegExp(r'\s+')).every(said.contains);
  }

  bool _found(Dish d) => _query.isEmpty || _says('${d.name} ${d.description ?? ''}');

  Future<void> _refresh() async {
    final list = await ref.refresh(restaurantsProvider.future);
    final r = list.where((x) => x.slug == widget.slug).firstOrNull;
    if (r == null) return;
    final gone = ref.read(basketProvider.notifier).reconcile(r);
    if (gone.isNotEmpty && mounted) toast(context, 'No longer available, taken out of your basket: ${gone.join(', ')}');
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(restaurantsProvider).value ?? const <Restaurant>[];
    final r = list.where((x) => x.slug == widget.slug).firstOrNull;
    if (r == null) {
      return Scaffold(
        appBar: AppBar(backgroundColor: Drop.ink),
        body: const Center(child: Text('This restaurant is not available right now.')),
      );
    }
    final basket = ref.watch(basketProvider);
    final mode = ref.watch(orderModeProvider);
    final delivers = ref.watch(deliversProvider(r.slug));
    final deliveryMinutes = ref.watch(deliveryMinutesProvider(r.slug));
    final window = Fit.of(context);
    final wide = window.wide;
    final beside = window == WindowSize.expanded;

    // Always the same place in the tree, so turning the iPad or resizing the
    // window keeps the menu's scroll, its search and everything else.
    final menu = Theme(
      data: Theme.of(context).copyWith(
        textTheme: Theme.of(context).textTheme.apply(bodyColor: Drop.ink, displayColor: Drop.ink),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final pad = MediaQuery.paddingOf(context);
          final showBar = !beside && !basket.isEmpty && basket.slug == r.slug;
          final text = MediaQuery.textScalerOf(context).scale(1);
          // A window as short as this (a phone on its side) has no room to
          // spare for a pinned name and search; the sections stay pinned.
          final tall = MediaQuery.sizeOf(context).height >= 600 * text.clamp(1.0, 1.6);
          _wide = wide;
          // Two sections with one name are one here: their dishes come together.
          final sections = r.sections.toSet().toList();
          _shown = wide
              ? [
                  for (final s in sections)
                    if (r.inSection(s).any(_found)) s,
                ]
              : sections;
          _fitChanged((window, box.maxWidth, text, tall));
          final edge = math.max(box.maxWidth >= 560 ? 32.0 : 24.0, (box.maxWidth - 1200) / 2);
          final sides = EdgeInsets.only(left: edge + pad.left, right: edge + pad.right);

          return Stack(
            children: [
              // Under the status bar, black like the rail, so its white
              // time and battery can be read right across.
              Padding(
                padding: EdgeInsets.only(top: wide ? pad.top : 0),
                child: ColoredBox(
                  color: Drop.paper,
                  child: RefreshIndicator(
                    color: Drop.lime,
                    backgroundColor: Drop.ink,
                    onRefresh: _refresh,
                    child: CustomScrollView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                      keyboardDismissBehavior: wide ? ScrollViewKeyboardDismissBehavior.onDrag : ScrollViewKeyboardDismissBehavior.manual,
                      slivers: [
                        if (wide)
                          ..._wideMenu(
                            r,
                            basket: basket,
                            mode: mode,
                            delivers: delivers,
                            deliveryMinutes: deliveryMinutes,
                            sides: sides,
                            width: box.maxWidth - sides.horizontal,
                            text: text,
                            tall: tall,
                            basketBeside: beside,
                          )
                        else
                          ..._phoneMenu(
                            r,
                            basket: basket,
                            mode: mode,
                            delivers: delivers,
                            deliveryMinutes: deliveryMinutes,
                            width: box.maxWidth,
                            text: text,
                          ),
                        SliverToBoxAdapter(
                          key: _end,
                          // The keyboard covers the foot of a wide window rather
                          // than squeezing the rail and the basket.
                          child: Builder(
                            builder: (context) =>
                                SizedBox(height: pad.bottom + (showBar ? 110 : 40) + (wide ? MediaQuery.viewInsetsOf(context).bottom : 0)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: wide ? sides.left : 16,
                right: wide ? sides.right : 16,
                bottom: pad.bottom + 16,
                child: showBar ? BasketBar(onTap: () => openBasket(context)) : const SizedBox.shrink(),
              ),
            ],
          );
        },
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: wide ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: wide ? Drop.ink : Drop.paper,
        resizeToAvoidBottomInset: !wide,
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Tab on a keyboard goes through the rail, then the menu, then the
            // basket, rather than across all three.
            if (wide) FocusTraversalGroup(child: const DropRail()),
            Expanded(
              key: const ValueKey('menu'),
              child: FocusTraversalGroup(
                child: Builder(
                  // The rail and the basket keep clear of the window's sides themselves.
                  builder: (context) => MediaQuery.removePadding(context: context, removeLeft: wide, removeRight: beside, child: menu),
                ),
              ),
            ),
            if (beside)
              SizedBox(
                width: Fit.sidePane + MediaQuery.paddingOf(context).right,
                child: BasketPanel(slug: r.slug),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _phoneMenu(
    Restaurant r, {
    required Basket basket,
    required OrderMode mode,
    required bool? delivers,
    required int? deliveryMinutes,
    required double width,
    required double text,
  }) => [
    SliverAppBar(
      expandedHeight: 250,
      pinned: true,
      stretch: true,
      backgroundColor: Drop.paper,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: false,
      leading: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: _RoundButton(icon: Icons.arrow_back_rounded, label: 'Back', onTap: () => Navigator.of(context).maybePop()),
      ),
      leadingWidth: 64,
      title: AnimatedOpacity(
        opacity: _collapsed ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Text(
          r.name,
          style: const TextStyle(color: Drop.ink, fontWeight: FontWeight.w700, fontSize: 17),
        ),
      ),
      flexibleSpace: FlexibleSpaceBar(stretchModes: const [StretchMode.zoomBackground], background: _cover(r)),
    ),
    SliverToBoxAdapter(
      child: _Header(restaurant: r, mode: mode, delivers: delivers, deliveryMinutes: deliveryMinutes),
    ),
    SliverPersistentHeader(
      pinned: true,
      delegate: _Tabs(sections: _shown, selected: _section ?? _shown.firstOrNull, onTap: _jump, height: 52 * text.clamp(1.0, 1.4)),
    ),
    for (final s in _shown) ...[
      SliverToBoxAdapter(
        key: _keys.putIfAbsent(s, GlobalKey.new),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
          child: Semantics(
            header: true,
            child: Text(s, style: Drop.display(21, color: Drop.ink)),
          ),
        ),
      ),
      SliverPadding(
        key: _listKey(s, 1, width, text),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.separated(
          itemCount: r.inSection(s).length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            final d = r.inSection(s)[i];
            return _DishRow(
              dish: d,
              inBasket: basket.slug == r.slug ? basket.countOf(d.id) : 0,
              // The basket bar sliding in, with its count, says it was added.
              onTap: () => showDish(context, r, d),
            );
          },
        ),
      ),
    ],
  ];

  /// A list measures its rows as they pass and remembers where each one was.
  /// After a resize or a new search those places are wrong, and scrolling back
  /// up over them can leave the list hunting for its own top: it starts afresh
  /// instead. Only the rows are new; nothing the person did is kept in them.
  Key _listKey(String section, int columns, double width, double text) => ValueKey((section, columns, width, text, _wide ? _query : ''));

  Widget _cover(Restaurant r, {double? radius}) {
    final photo = Picture(asset: r.coverAsset, url: r.coverAsset == null ? r.coverUrl : null, label: r.name, dark: false);
    return Hero(
      tag: 'cover-${r.slug}',
      child: radius == null ? photo : ClipRRect(borderRadius: BorderRadius.circular(radius), child: photo),
    );
  }

  List<Widget> _wideMenu(
    Restaurant r, {
    required Basket basket,
    required OrderMode mode,
    required bool? delivers,
    required int? deliveryMinutes,
    required EdgeInsets sides,
    required double width,
    required double text,
    required bool tall,
    required bool basketBeside,
  }) {
    final columns = Fit.columns(width, min: 208 * text.clamp(1.0, 1.5), most: 6);
    const gap = 16.0;
    final card = (width - gap * (columns - 1)) / columns;
    // 150 at the design's size; a wider card has a taller photo, so it is
    // never a thin strip.
    final photo = (card * .62).clamp(150.0, 200.0);
    final title = _WideTitle(
      name: r.name,
      sides: sides,
      width: width,
      text: text,
      onBack: () => Navigator.of(context).maybePop(),
      search: _SearchBox(key: _searchField, controller: _search, focus: _searchFocus, onChanged: _searching, onClear: _clearSearch),
    );
    final pills = _Pills(
      sections: _shown,
      selected: _shown.contains(_section) ? _section : _shown.firstOrNull,
      sides: sides,
      onTap: _jump,
      // With the name scrolled away in a short window, the way back is here.
      onBack: !tall && _place.section != null ? () => Navigator.of(context).maybePop() : null,
    );

    return [
      SliverToBoxAdapter(
        child: Padding(
          // In line with the name, which stands beside the back button.
          padding: sides + const EdgeInsets.only(top: 24, left: 44 + _WideTitle.gap),
          child: _OpenLine(
            restaurant: r,
            // The basket beside the menu says these, unless it is another restaurant's.
            times: basketBeside && !basket.isEmpty && basket.slug != r.slug
                ? _facts(r, mode: mode, delivers: delivers, deliveryMinutes: deliveryMinutes)
                : const [],
          ),
        ),
      ),
      if (tall) PinnedHeaderSliver(child: title) else SliverToBoxAdapter(child: title),
      // A search shows its matches straight under the box, not behind the
      // keyboard. With the basket beside it, the menu starts right under the
      // name (the approved design): the hours are in the line above it, and
      // the delivery and collection times on the basket's switch.
      if (_query.isEmpty && (!basketBeside || !r.canOrder || r.offer != null))
        SliverToBoxAdapter(
          child: Padding(
            padding: sides + EdgeInsets.only(top: basketBeside ? 2 : 6, bottom: 8),
            child: _WideFacts(
              restaurant: r,
              width: width,
              text: text,
              cover: basketBeside ? null : _cover(r, radius: 24),
              mode: mode,
              delivers: delivers,
              deliveryMinutes: deliveryMinutes,
            ),
          ),
        ),
      if (_shown.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: sides + const EdgeInsets.symmetric(vertical: 40),
            child: _query.isEmpty
                ? const Text('There is nothing on this menu just now.', style: TextStyle(fontSize: 15, color: Color(0xFF5E5E57)))
                : _NothingFound(query: _query, onClear: _clearSearch),
          ),
        )
      else
        PinnedHeaderSliver(child: pills),
      for (final s in _shown) ...[
        SliverToBoxAdapter(
          key: _keys.putIfAbsent(s, GlobalKey.new),
          child: Padding(
            padding: sides + const EdgeInsets.only(top: 14, bottom: 14),
            child: Semantics(
              header: true,
              child: Text(s, style: Drop.display(22, color: Drop.ink)),
            ),
          ),
        ),
        _grid(r, s, key: _listKey(s, columns, width, text), basket: basket, sides: sides, columns: columns, gap: gap, photo: photo),
      ],
    ];
  }

  /// One section's dishes. Rows rather than a grid of fixed-height tiles, so
  /// a card grows with the person's text size.
  Widget _grid(
    Restaurant r,
    String section, {
    required Key key,
    required Basket basket,
    required EdgeInsets sides,
    required int columns,
    required double gap,
    required double photo,
  }) {
    final dishes = r.inSection(section).where(_found).toList();
    // The cans and crisps have no photos at all: a wall of empty pictures
    // says less than a short card.
    final pictures = r.inSection(section).any((d) => d.hasPhoto);
    return SliverPadding(
      key: key,
      padding: sides,
      sliver: SliverList.builder(
        itemCount: (dishes.length / columns).ceil(),
        itemBuilder: (_, row) => Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = row * columns; i < (row + 1) * columns; i++) ...[
                  if (i > row * columns) SizedBox(width: gap),
                  Expanded(
                    child: i >= dishes.length
                        ? const SizedBox.shrink()
                        : _DishCard(
                            dish: dishes[i],
                            inBasket: basket.slug == r.slug ? basket.countOf(dishes[i].id) : 0,
                            photo: pictures ? photo : null,
                            // Found by what is in it, so the card says what is in it.
                            describe: _query.isNotEmpty && !_says(dishes[i].name),
                            onTap: () {
                              _searchFocus.unfocus();
                              showDish(context, r, dishes[i]);
                            },
                          ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The wide window's top bar: back, the restaurant's name and the menu search.
class _WideTitle extends StatelessWidget {
  const _WideTitle({
    required this.name,
    required this.sides,
    required this.width,
    required this.text,
    required this.onBack,
    required this.search,
  });

  static const gap = 14.0;

  final String name;
  final EdgeInsets sides;
  final double width;
  final double text;
  final VoidCallback onBack;
  final Widget search;

  @override
  Widget build(BuildContext context) {
    // Room for the longest pilot name on one line, and the search: from an
    // iPad mini on its side, with the basket beside the menu.
    final beside = width >= 628 * text.clamp(1.0, 1.6);
    final title = Row(
      children: [
        _RoundButton(icon: Icons.arrow_back_rounded, label: 'Back', circle: true, onTap: onBack),
        const SizedBox(width: gap),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Drop.display(32, color: Drop.ink, height: 1.15),
            ),
          ),
        ),
        if (beside) ...[const SizedBox(width: 12), SizedBox(width: width >= 690 ? 300 : 240, child: search)],
      ],
    );
    return Container(
      color: Drop.paper,
      padding: sides + const EdgeInsets.only(top: 10, bottom: 10),
      child: beside ? title : Column(children: [title, const SizedBox(height: 12), search]),
    );
  }
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({super.key, required this.controller, required this.focus, required this.onChanged, required this.onClear});

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  static OutlineInputBorder _border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: BorderSide(color: color, width: width),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) => TextField(
      key: const Key('menu-search'),
      controller: controller,
      focusNode: focus,
      onChanged: onChanged,
      autocorrect: false,
      textInputAction: TextInputAction.search,
      cursorColor: Drop.ink,
      style: const TextStyle(fontSize: 15, letterSpacing: 0, color: Drop.ink),
      decoration: InputDecoration(
        filled: true,
        fillColor: Colors.white,
        hoverColor: const Color(0x05000000),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 13),
        hintText: 'Search this menu',
        hintStyle: const TextStyle(fontSize: 15, letterSpacing: 0, color: Color(0xFF5E5E57)),
        prefixIcon: const Padding(
          padding: EdgeInsets.only(left: 14, right: 8),
          child: Icon(Icons.search_rounded, size: 22, color: Color(0xFF5E5E57)),
        ),
        prefixIconConstraints: const BoxConstraints(minHeight: 44),
        suffixIcon: value.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: onClear,
                icon: const Icon(Icons.close_rounded, size: 20, color: Drop.ink),
              ),
        enabledBorder: _border(const Color(0xFFE7E7E1)),
        focusedBorder: _border(Drop.ink, 1.5),
      ),
    ),
  );
}

class _NothingFound extends StatelessWidget {
  const _NothingFound({required this.query, required this.onClear});

  final String query;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const Icon(Icons.search_off_rounded, size: 44, color: Drop.limeInk),
      const SizedBox(height: 12),
      Semantics(
        liveRegion: true,
        child: Text(
          'Nothing on this menu matches “$query”.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, height: 1.4, fontWeight: FontWeight.w600, color: Drop.ink),
        ),
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('menu-search-clear'),
        onPressed: onClear,
        style: FilledButton.styleFrom(backgroundColor: Drop.ink, foregroundColor: Drop.lime, minimumSize: const Size(0, 48)),
        child: const Text('Show the whole menu', textAlign: TextAlign.center),
      ),
    ],
  );
}

/// The cover picture and what a person needs to know before ordering, side by
/// side: the menu itself starts in the top half of the window. Without a
/// [cover], only what is out of the ordinary: closed, or an offer.
class _WideFacts extends StatelessWidget {
  const _WideFacts({
    required this.restaurant,
    required this.width,
    required this.text,
    required this.cover,
    required this.mode,
    this.delivers,
    this.deliveryMinutes,
  });

  final Restaurant restaurant;
  final double width;
  final double text;
  final Widget? cover;
  final OrderMode mode;
  final bool? delivers;
  final int? deliveryMinutes;

  static const _height = 208.0;

  @override
  Widget build(BuildContext context) {
    final r = restaurant;
    final facts = _facts(r, mode: mode, delivers: delivers, deliveryMinutes: deliveryMinutes);
    final cover = this.cover;
    // No wider than twice its height, or the food is cut off above and below.
    final picture = math.min(width * .62, _height * 2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!r.canOrder) ...[_ClosedLine(restaurant: r), SizedBox(height: cover == null ? 4 : 12)],
        if (cover == null)
          const SizedBox.shrink()
        else if (width >= 500 * text)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: picture,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: _height),
                    // Not in the row's height sums, or the photo's own size would set them.
                    child: Stack(children: [Positioned.fill(child: cover)]),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, f) in facts.indexed) ...[if (i > 0) const SizedBox(height: 8), Expanded(child: f)],
                    ],
                  ),
                ),
              ],
            ),
          )
        else ...[
          SizedBox(height: (width * .36).clamp(150.0, 220.0), width: double.infinity, child: cover),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final (i, f) in facts.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: f)],
            ],
          ),
        ],
        if (r.offer != null) ...[SizedBox(height: cover == null ? 0 : 12), _OfferLine(r.offer!)],
      ],
    );
  }
}

/// The menu's sections as pills, always under the wide window's top bar. The
/// one being read is filled in, and kept in sight.
class _Pills extends StatefulWidget {
  const _Pills({required this.sections, required this.selected, required this.sides, required this.onTap, this.onBack});

  final List<String> sections;
  final String? selected;
  final EdgeInsets sides;
  final ValueChanged<String> onTap;
  final VoidCallback? onBack;

  @override
  State<_Pills> createState() => _PillsState();
}

class _PillsState extends State<_Pills> {
  final _keys = <String, GlobalKey>{};
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _reveal(animate: false);
  }

  @override
  void didUpdateWidget(_Pills old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected || old.sides != widget.sides) _reveal();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal({bool animate = true}) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final pill = _keys[widget.selected]?.currentContext?.findRenderObject();
    if (!mounted || !_scroll.hasClients || pill == null) return;
    // Only this row: Scrollable.ensureVisible would scroll the menu as well.
    _scroll.position.ensureVisible(
      pill,
      alignment: .5,
      duration: animate && !MediaQuery.disableAnimationsOf(context) ? const Duration(milliseconds: 260) : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  });

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Container(
        color: Drop.paper,
        width: double.infinity,
        child: Row(
          children: [
            if (widget.onBack != null)
              Padding(
                padding: EdgeInsets.only(left: widget.sides.left),
                child: _RoundButton(icon: Icons.arrow_back_rounded, label: 'Back', circle: true, onTap: widget.onBack!),
              ),
            Expanded(
              child: SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.fromLTRB(widget.onBack == null ? widget.sides.left : 12, 6, widget.sides.right, 8),
                child: Row(
                  children: [
                    for (final (i, s) in widget.sections.indexed) ...[
                      if (i > 0) const SizedBox(width: 8),
                      _Pill(key: _keys.putIfAbsent(s, GlobalKey.new), label: s, on: s == widget.selected, onTap: () => widget.onTap(s)),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      // The cards fade out under the pills instead of being cut off.
      const Positioned(
        left: 0,
        right: 0,
        bottom: -10,
        height: 10,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Drop.paper, Color(0x00F6F6F3)]),
            ),
          ),
        ),
      ),
    ],
  );
}

class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: on,
    button: true,
    child: Material(
      color: on ? Drop.ink : Colors.white,
      shape: StadiumBorder(side: BorderSide(color: on ? Drop.ink : const Color(0xFFE7E7E1))),
      child: InkWell(
        key: Key('section-$label'),
        onTap: onTap,
        customBorder: const StadiumBorder(),
        hoverColor: const Color(0x0D000000),
        focusColor: on ? const Color(0x33FFFFFF) : const Color(0x26A5C715),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? Drop.white : Drop.ink),
            ),
          ),
        ),
      ),
    ),
  );
}

/// One dish in the wide window's grid.
class _DishCard extends StatefulWidget {
  const _DishCard({required this.dish, required this.inBasket, required this.photo, required this.describe, required this.onTap});

  final Dish dish;
  final int inBasket;

  /// How tall the photo is; null for a section without photos.
  final double? photo;
  final bool describe;
  final VoidCallback onTap;

  @override
  State<_DishCard> createState() => _DishCardState();
}

class _DishCardState extends State<_DishCard> {
  bool _pointed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.dish;
    final out = !d.available;
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.2;
    final badge = widget.inBasket == 0
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(color: Drop.lime, borderRadius: BorderRadius.circular(999)),
            child: Text(
              '${widget.inBasket}×',
              semanticsLabel: '${widget.inBasket} in your basket',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Drop.ink),
            ),
          );
    return Semantics(
      button: true,
      child: Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: _focused
              ? const BorderSide(color: Drop.ink, width: 2)
              : badge != null
              ? const BorderSide(color: Drop.lime, width: 2)
              : BorderSide(color: _pointed ? Drop.softer : const Color(0xFFE7E7E1)),
        ),
        child: InkWell(
          key: Key('dish-${d.id}'),
          onTap: widget.onTap,
          hoverColor: const Color(0x05000000),
          focusColor: Colors.transparent,
          onHover: (on) => setState(() => _pointed = on),
          onFocusChange: (on) => setState(() => _focused = on && FocusManager.instance.highlightMode == FocusHighlightMode.traditional),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.photo != null)
                SizedBox(
                  height: widget.photo,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Opacity(
                        opacity: out ? .45 : 1,
                        child: Picture(asset: d.photoAsset, url: d.imageUrl, label: d.name, dark: false),
                      ),
                      if (badge != null) Positioned(left: 12, top: 12, child: badge),
                    ],
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.name,
                        maxLines: large ? 3 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          letterSpacing: 0,
                          fontWeight: FontWeight.w600,
                          color: out ? const Color(0xFF5E5E57) : Drop.ink,
                        ),
                      ),
                      if (widget.describe && d.description != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          d.description!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, height: 1.35, color: Color(0xFF5E5E57)),
                        ),
                      ],
                      const Spacer(),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                out ? 'Sold out' : money(d.pricePence),
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: out ? const Color(0xFF9B1C0C) : Drop.ink,
                                ),
                              ),
                            ),
                            if (widget.photo == null && badge != null) Padding(padding: const EdgeInsets.only(right: 8), child: badge),
                            if (!out)
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(color: Drop.ink, borderRadius: BorderRadius.circular(14)),
                                child: Icon(Icons.add_rounded, size: 24, color: Drop.lime, semanticLabel: 'Add ${d.name}'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap, this.circle = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// On paper rather than over a photo: a white circle with a line around it.
  final bool circle;

  @override
  Widget build(BuildContext context) {
    if (!circle) return _overPhoto();
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Material(
        color: Colors.white,
        shape: const CircleBorder(side: BorderSide(color: Color(0xFFE7E7E1))),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          hoverColor: const Color(0x0D000000),
          focusColor: const Color(0x40A5C715),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 22, color: Drop.ink, semanticLabel: label),
          ),
        ),
      ),
    );
  }

  Widget _overPhoto() => Center(
    child: Material(
      color: const Color(0xE6FFFFFF),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, color: Drop.ink, semanticLabel: label),
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.restaurant, required this.mode, this.delivers, this.deliveryMinutes});

  final Restaurant restaurant;
  final OrderMode mode;
  final bool? delivers;
  final int? deliveryMinutes;

  @override
  Widget build(BuildContext context) {
    final r = restaurant;
    final facts = _facts(r, mode: mode, delivers: delivers, deliveryMinutes: deliveryMinutes);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _OpenLine(restaurant: r),
          const SizedBox(height: 10),
          Text(r.name, style: Drop.display(28, color: Drop.ink)),
          if (r.offer != null) ...[const SizedBox(height: 10), _OfferLine(r.offer!)],
          if (!r.canOrder) ...[const SizedBox(height: 10), _ClosedLine(restaurant: r)],
          const SizedBox(height: 14),
          Row(
            children: [
              for (final (i, f) in facts.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: f)],
            ],
          ),
        ],
      ),
    );
  }
}

/// Open or closed, today's hours, and the restaurant's own line about itself.
class _OpenLine extends StatelessWidget {
  const _OpenLine({required this.restaurant, this.times = const []});

  final Restaurant restaurant;

  /// Delivery and collection times to say here too.
  final List<_Fact> times;

  @override
  Widget build(BuildContext context) {
    final r = restaurant;
    final open = r.canOrder;
    final hours = r.opens != null && r.closes != null ? '${r.opens}–${r.closes}' : null;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(color: open ? Drop.lime : const Color(0xFFE7E7E1), borderRadius: BorderRadius.circular(999)),
          child: Text(
            open ? 'OPEN' : 'CLOSED',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: .5,
              color: open ? Drop.ink : const Color(0xFF3A3A36),
            ),
          ),
        ),
        Text(
          [
            ?hours,
            for (final t in times)
              if (t.label != _until) '${t.label} ${t.value.toLowerCase()}',
            if (r.subtitle.isNotEmpty) r.subtitle,
          ].join(' · '),
          style: const TextStyle(fontSize: 13, color: Color(0xFF5E5E57), fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

class _OfferLine extends StatelessWidget {
  const _OfferLine(this.offer);

  final Offer offer;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: Drop.ink, borderRadius: BorderRadius.circular(12)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.local_offer_rounded, size: 16, color: Drop.lime),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            offer.text,
            style: const TextStyle(color: Drop.lime, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

class _ClosedLine extends StatelessWidget {
  const _ClosedLine({required this.restaurant});

  final Restaurant restaurant;

  @override
  Widget build(BuildContext context) {
    final r = restaurant;
    return Text(
      r.opens == null ? 'Closed today. You can still look at the menu.' : 'Opens at ${r.opens}. You can still look at the menu.',
      style: const TextStyle(fontSize: 14, color: Color(0xFF5E5E57)),
    );
  }
}

const _until = 'Open until';

/// Delivery and collection times and when it shuts: beside each other on a
/// phone, down the side of the picture on a wide window.
List<_Fact> _facts(Restaurant r, {required OrderMode mode, bool? delivers, int? deliveryMinutes}) => [
  if (delivers != null)
    _Fact(deliveryMinutes != null ? '$deliveryMinutes min' : 'Not now', 'Delivery', on: mode == OrderMode.delivery && delivers == true),
  if (r.collectionMinutes != null) _Fact('${r.collectionMinutes} min', 'Collection', on: mode == OrderMode.collection),
  _Fact(r.closes == null ? '—' : r.closes!, _until),
];

class _Fact extends StatelessWidget {
  const _Fact(this.value, this.label, {this.on = false});

  final String value;
  final String label;
  final bool on;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 220),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: on ? Drop.lime : const Color(0xFFE7E7E1), width: on ? 2 : 1),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Drop.ink),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF5E5E57))),
      ],
    ),
  );
}

class _Tabs extends SliverPersistentHeaderDelegate {
  _Tabs({required this.sections, required this.selected, required this.onTap, required this.height});

  final List<String> sections;
  final String? selected;
  final ValueChanged<String> onTap;
  final double height;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Container(
    color: Drop.paper,
    child: Column(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final s in sections)
                Semantics(
                  selected: s == selected,
                  button: true,
                  child: InkWell(
                    onTap: () => onTap(s),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: s == selected ? Drop.lime : Colors.transparent, width: 3)),
                      ),
                      child: Text(
                        s,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: s == selected ? FontWeight.w700 : FontWeight.w500,
                          color: s == selected ? Drop.ink : const Color(0xFF5E5E57),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFFE7E7E1)),
      ],
    ),
  );

  @override
  bool shouldRebuild(covariant _Tabs old) => old.selected != selected || old.sections != sections || old.height != height;
}

class _DishRow extends StatelessWidget {
  const _DishRow({required this.dish, required this.inBasket, required this.onTap});

  final Dish dish;
  final int inBasket;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = dish;
    final out = !d.available;
    return Opacity(
      opacity: out ? .55 : 1,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: inBasket > 0 ? Drop.lime : const Color(0xFFE7E7E1), width: inBasket > 0 ? 2 : 1),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4, right: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (inBasket > 0)
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(color: Drop.lime, borderRadius: BorderRadius.circular(999)),
                                child: Text(
                                  '$inBasket×',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Drop.ink),
                                ),
                              ),
                            Flexible(
                              child: Text(
                                d.name,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Drop.ink),
                              ),
                            ),
                          ],
                        ),
                        if (d.description != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            d.description!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, height: 1.35, color: Color(0xFF5E5E57)),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          out ? 'Sold out' : money(d.pricePence),
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: out ? const Color(0xFF9B1C0C) : Drop.ink),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: 96,
                  height: 84,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Picture(asset: d.photoAsset, url: d.imageUrl, label: d.name, dark: false),
                      ),
                      if (!out)
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(color: Drop.ink, borderRadius: BorderRadius.circular(10)),
                            child: Icon(Icons.add_rounded, size: 20, color: Drop.lime, semanticLabel: 'Add ${d.name}'),
                          ),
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
