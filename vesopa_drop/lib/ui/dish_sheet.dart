import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/basket.dart';
import '../data/models.dart';
import 'adaptive.dart';
import 'checkout_page.dart';
import 'parts.dart';

/// Opens a dish: its photo, what is in it, allergens, the restaurant's own
/// extras, a note for the kitchen and how many. Answers whether it was added.
///
/// A sheet on a phone-sized window, a card in the middle of a wider one. One
/// route draws both, so a resize while it is open keeps every choice.
Future<bool> showDish(BuildContext context, Restaurant restaurant, Dish dish) async {
  HapticFeedback.selectionClick();
  final added = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    // The whole window, so the card can stand in the middle of it.
    constraints: const BoxConstraints(),
    builder: (_) => DishSheet(restaurant: restaurant, dish: dish),
  );
  return added == true;
}

class DishSheet extends ConsumerStatefulWidget {
  const DishSheet({super.key, required this.restaurant, required this.dish});

  final Restaurant restaurant;
  final Dish dish;

  @override
  ConsumerState<DishSheet> createState() => _DishSheetState();
}

class _DishSheetState extends ConsumerState<DishSheet> {
  final _chosen = <int>{};
  final _note = TextEditingController();
  int _qty = 1;
  bool _tried = false;

  /// The card says what is still to choose; the sheet, as ever, in a toast.
  String? _problem;

  /// The extras and the note, moved whole between the sheet and the card.
  final _choices = GlobalKey();
  final _cardScroll = ScrollController();
  _Shape? _shape;

  Dish get d => widget.dish;

  @override
  void dispose() {
    _note.dispose();
    _cardScroll.dispose();
    super.dispose();
  }

  int get _each =>
      d.pricePence + [for (final g in d.addOns) ...g.options].where((o) => _chosen.contains(o.plu)).fold(0, (a, o) => a + o.pricePence);

  void _toggle(AddOnGroup g, AddOnOption o) {
    HapticFeedback.selectionClick();
    setState(() {
      if (g.single) {
        for (final x in g.options) {
          _chosen.remove(x.plu);
        }
        _chosen.add(o.plu);
      } else if (!_chosen.remove(o.plu)) {
        final n = g.options.where((x) => _chosen.contains(x.plu)).length;
        if (g.max == 0 || n < g.max) _chosen.add(o.plu);
      }
      if (_problem != null) _problem = optionsProblem(d.addOns, _chosen);
    });
  }

  Future<void> _add() async {
    final problem = optionsProblem(d.addOns, _chosen);
    if (problem != null) {
      final card = _shape != _Shape.sheet;
      setState(() {
        _tried = true;
        _problem = card ? problem : null;
      });
      HapticFeedback.heavyImpact();
      // A toast would be behind the card's dimmed page.
      if (!card) toast(context, problem);
      return;
    }
    final basket = ref.read(basketProvider.notifier);
    if (basket.wouldReplace(widget.restaurant.slug)) {
      final other = ref.read(basketProvider).restaurant ?? 'another restaurant';
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
          backgroundColor: Drop.paper,
          title: const Text(
            'Start a new basket?',
            style: TextStyle(color: Drop.ink, fontWeight: FontWeight.w700),
          ),
          content: Text(
            'Your basket has food from $other. Each restaurant sends its own order, so adding this clears it.',
            style: const TextStyle(color: Color(0xFF3A3A36), height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep it', style: TextStyle(color: Drop.ink)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              style: FilledButton.styleFrom(backgroundColor: Drop.ink, foregroundColor: Drop.lime),
              child: const Text('New basket'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final options = [
      for (final g in d.addOns)
        for (final o in g.options)
          if (_chosen.contains(o.plu)) o,
    ];
    basket.add(
      widget.restaurant,
      BasketLine(dish: d, qty: _qty, options: options, note: _note.text.trim().isEmpty ? null : _note.text.trim()),
    );
    HapticFeedback.mediumImpact();
    if (mounted) Navigator.pop(context, true);
  }

  /// Where the choices start, from the top of what they scroll in: negative
  /// once they have been scrolled past.
  double? _choicesTop() {
    final box = _choices.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final view = RenderAbstractViewport.maybeOf(box);
    return view == null ? null : box.localToGlobal(Offset.zero, ancestor: view as RenderObject).dy;
  }

  /// The sheet and the card have different things above the choices, so the
  /// same scroll offset is not the same place: put the choices back where the
  /// person had them.
  void _keepPlace(_Shape now) {
    if (_shape != null && _shape != now) {
      final top = _choicesTop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _choices.currentContext == null) return;
        final position = Scrollable.maybeOf(_choices.currentContext!)?.position;
        final moved = _choicesTop();
        if (position == null || top == null || moved == null) return;
        position.jumpTo(top < 0 ? (position.pixels + moved - top).clamp(0, position.maxScrollExtent).toDouble() : 0);
      });
    }
    _shape = now;
  }

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final width = min(760.0, window.width - 48);
    // The photo goes beside the choices where there is width for both, or
    // where a short window has no height to put it above them.
    final beside = d.hasPhoto && (width >= 680 || window.height < 620);
    final shape = !Fit.forWidth(window.width).wide
        ? _Shape.sheet
        : beside
        ? _Shape.beside
        : _Shape.above;
    _keepPlace(shape);

    return DefaultTextStyle.merge(
      style: const TextStyle(color: Drop.ink),
      child: Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(primary: Drop.ink, onPrimary: Drop.lime, surface: Drop.paper, onSurface: Drop.ink),
          textTheme: Theme.of(context).textTheme.apply(bodyColor: Drop.ink, displayColor: Drop.ink),
        ),
        child: shape == _Shape.sheet ? _sheet() : _card(shape, width),
      ),
    );
  }

  /// The least the sheet can be and still show the button and a line of the note.
  static const _leastSheet = 140.0;

  Widget _sheet() {
    final size = d.addOns.isEmpty ? .72 : .9;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return LayoutBuilder(
      builder: (_, box) {
        // The keyboard pushes the sheet up, and only makes it shorter once it is
        // at the top: the note being typed and the button stay in view.
        final up = min(keyboard, max(0.0, box.maxHeight - _leastSheet));
        return Padding(
          padding: EdgeInsets.only(bottom: up),
          child: DraggableScrollableSheet(
            initialChildSize: up == 0 ? size : min(1, size * box.maxHeight / (box.maxHeight - up)),
            minChildSize: .4,
            maxChildSize: 1,
            expand: false,
            builder: _sheetBody,
          ),
        );
      },
    );
  }

  Widget _sheetBody(BuildContext context, ScrollController scroll) => Container(
    decoration: const BoxDecoration(
      color: Drop.paper,
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        Expanded(
          child: ListView(
            controller: scroll,
            padding: EdgeInsets.zero,
            children: [
              Stack(
                children: [
                  _photo(height: d.hasPhoto ? 230 : 120),
                  Positioned(
                    top: 10,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        width: 40,
                        height: 5,
                        decoration: BoxDecoration(color: const Color(0x66000000), borderRadius: BorderRadius.circular(3)),
                      ),
                    ),
                  ),
                  Positioned(top: 14, right: 14, child: _close()),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [..._title(26), ..._about(), _choose()]),
              ),
            ],
          ),
        ),
        _foot(MediaQuery.paddingOf(context).bottom),
      ],
    ),
  );

  Widget _card(_Shape shape, double width) {
    final window = MediaQuery.sizeOf(context);
    final under = max(MediaQuery.viewInsetsOf(context).bottom, MediaQuery.paddingOf(context).bottom);
    return Stack(
      fit: StackFit.expand,
      children: [
        // The card's sheet covers the page's own barrier, so it closes on a
        // tap outside the card itself.
        GestureDetector(behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: () => Navigator.pop(context, false)),
        Padding(
          padding: EdgeInsets.fromLTRB(24, 16, 24, 16 + under),
          child: AtLeast(
            height: 180,
            child: Center(
              child: LayoutBuilder(
                builder: (_, box) {
                  final height = min(window.height * .9, box.maxHeight);
                  return Material(
                    color: Drop.paper,
                    borderRadius: BorderRadius.circular(28),
                    clipBehavior: Clip.antiAlias,
                    child: shape == _Shape.beside ? _beside(width, height) : _above(min(width, 600), height),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The photo and what the dish is in a column of their own; its name, the
  /// choices and the button in the other, the button always along the bottom.
  /// The photo is square, never a tall strip: most are wide pictures of a whole
  /// plate. The card is as tall as the taller column, so what is said about
  /// allergens is only cut off, to be scrolled to, in a short window.
  Widget _beside(double width, double height) {
    final left = (width * .4).clamp(240.0, 300.0);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width, maxHeight: min(height, 800), minHeight: min(height, 500)),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: left,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(right: BorderSide(color: Color(0xFFE7E7E1))),
                ),
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _photo(height: height < 640 ? left * .75 : left),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: _about()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 14, 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: height < 420
                                        ? [
                                            Text(
                                              '${d.name} · ${money(d.pricePence)}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Drop.display(18, color: Drop.ink),
                                            ),
                                          ]
                                        : _title(24),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              _close(),
                            ],
                          ),
                        ),
                        Flexible(
                          child: SingleChildScrollView(
                            controller: _cardScroll,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: _choose(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _foot(0),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One column, the photo on top. It stays put, and the x with it, while
  /// there is height for that and the choices.
  Widget _above(double width, double height) {
    // Tall enough for most of a wide picture; a short window needs the height.
    final tall = !d.hasPhoto
        ? 120.0
        : height >= 340 + 320
        ? 340.0
        : 260.0;
    final stays = height - tall >= 320;
    final photo = Stack(
      children: [
        _photo(height: tall),
        Positioned(top: 14, right: 14, child: _close()),
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width, maxHeight: height),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (stays) photo,
          Flexible(
            child: SingleChildScrollView(
              controller: _cardScroll,
              child: Column(
                children: [
                  if (!stays) photo,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [..._title(26), ..._about(), _choose()]),
                  ),
                ],
              ),
            ),
          ),
          _foot(0),
        ],
      ),
    );
  }

  Widget _photo({double? height}) => SizedBox(
    height: height,
    width: double.infinity,
    child: Picture(asset: d.photoAsset, url: d.imageUrl, label: d.name, dark: false),
  );

  Widget _close() => Material(
    color: const Color(0xE6FFFFFF),
    shape: const CircleBorder(),
    child: IconButton(
      tooltip: 'Close',
      icon: const Icon(Icons.close_rounded, color: Drop.ink),
      onPressed: () => Navigator.pop(context, false),
    ),
  );

  List<Widget> _title(double size) => [
    Text(d.name, style: Drop.display(size, color: Drop.ink)),
    const SizedBox(height: 6),
    Text(
      money(d.pricePence),
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Drop.ink),
    ),
  ];

  List<Widget> _about() => [
    if (d.description != null) ...[
      const SizedBox(height: 10),
      Text(d.description!, style: const TextStyle(fontSize: 15, height: 1.45, color: Color(0xFF3A3A36))),
    ],
    if (d.pictured != null) ...[
      const SizedBox(height: 6),
      Text(d.pictured!, style: const TextStyle(fontSize: 13, color: Color(0xFF5E5E57))),
    ],
    if (d.diet != null || d.calories != null || (d.left != null && d.left! <= 10)) ...[
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (d.diet != null) _Tag(d.diet!),
          if (d.calories != null) _Tag('${d.calories} kcal'),
          if (d.left != null && d.left! <= 10) _Tag('Only ${d.left} left'),
        ],
      ),
    ],
    const SizedBox(height: 16),
    _Allergens(dish: d),
  ];

  Widget _choose() => Column(
    key: _choices,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final g in d.addOns) _Group(group: g, chosen: _chosen, onTap: (o) => _toggle(g, o), warn: _tried),
      const SizedBox(height: 18),
      const Text('Note for the kitchen', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      TextField(
        key: const Key('note'),
        controller: _note,
        maxLength: 200,
        maxLines: 2,
        minLines: 1,
        textCapitalization: TextCapitalization.sentences,
        style: const TextStyle(color: Drop.ink),
        decoration: InputDecoration(
          hintText: 'For example: no onions, sauce on the side',
          hintStyle: const TextStyle(color: Color(0xFF8A8A83)),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFE7E7E1)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFE7E7E1)),
          ),
        ),
      ),
      const SizedBox(height: 16),
    ],
  );

  Widget _foot(double inset) => Container(
    padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + inset),
    decoration: const BoxDecoration(
      color: Drop.paper,
      border: Border(top: BorderSide(color: Color(0xFFE7E7E1))),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_problem != null && _shape != _Shape.sheet)
          Semantics(
            liveRegion: true,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                _problem!,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF8A1A0B)),
              ),
            ),
          ),
        if (widget.restaurant.canOrder && d.available)
          Row(
            children: [
              QtyStepper(value: _qty, min: 1, label: d.name, onChanged: (v) => setState(() => _qty = v)),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const Key('add'),
                  onPressed: _add,
                  style: FilledButton.styleFrom(
                    backgroundColor: Drop.ink,
                    foregroundColor: Drop.lime,
                    minimumSize: const Size(0, 54),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: FittedBox(
                    child: Text('Add $_qty · ${money(_each * _qty)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
            ],
          )
        else
          Container(
            constraints: const BoxConstraints(minHeight: 54),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: const Color(0xFFE7E7E1), borderRadius: BorderRadius.circular(16)),
            child: Text(
              !d.available
                  ? 'Sold out for now'
                  : widget.restaurant.opens == null
                  ? 'Closed today'
                  : 'Closed now · opens ${widget.restaurant.opens}',
              style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF3A3A36)),
            ),
          ),
      ],
    ),
  );
}

/// The sheet of a phone-sized window, or the card of a wider one, with the
/// photo above the choices or beside them.
enum _Shape { sheet, above, beside }

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: const Color(0xFFEDF2D6), borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Drop.limeInk),
    ),
  );
}

/// UK law asks for allergen information to be available. An empty list from
/// the tills is never shown as "no allergens": it may only mean nobody filled
/// it in, so the person is asked to check with the restaurant.
class _Allergens extends StatelessWidget {
  const _Allergens({required this.dish});

  final Dish dish;

  @override
  Widget build(BuildContext context) {
    final listed = dish.allergens.isNotEmpty;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: listed ? Colors.white : const Color(0xFFFFF6DD),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: listed ? const Color(0xFFE7E7E1) : const Color(0xFFF0DFA8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 20, color: listed ? Drop.ink : const Color(0xFF7A4B00)),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'Allergens: ',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text: listed
                        ? 'contains ${dish.allergens.join(', ').toLowerCase()}.'
                        : 'not listed for this dish. If you have an allergy, please ask the restaurant before ordering.',
                  ),
                  if (dish.mayContain.isNotEmpty) TextSpan(text: ' May contain ${dish.mayContain.join(', ').toLowerCase()}.'),
                ],
              ),
              style: TextStyle(fontSize: 13.5, height: 1.4, color: listed ? Drop.ink : const Color(0xFF5A3A00)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.group, required this.chosen, required this.onTap, required this.warn});

  final AddOnGroup group;
  final Set<int> chosen;
  final ValueChanged<AddOnOption> onTap;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final g = group;
    final n = g.options.where((o) => chosen.contains(o.plu)).length;
    final short = n < g.min;
    final rule = g.single && g.min == 1
        ? 'Choose 1'
        : g.min > 0
        ? (g.max > 0 ? 'Choose ${g.min} to ${g.max}' : 'Choose at least ${g.min}')
        : (g.max > 0 ? 'Optional · up to ${g.max}' : 'Optional');
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(g.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
              Container(
                // Only large text reaches this: it wraps, and the name keeps its
                // room beside the photo, or some of it across a phone.
                constraints: BoxConstraints(maxWidth: Fit.of(context).wide ? 160 : MediaQuery.sizeOf(context).width - 80),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: warn && short ? const Color(0xFFFFE1DC) : (g.min > 0 ? Drop.ink : const Color(0xFFE7E7E1)),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  g.min > 0 && !short ? 'Done' : rule,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: warn && short ? const Color(0xFF9B1C0C) : (g.min > 0 ? Drop.lime : const Color(0xFF3A3A36)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE7E7E1)),
            ),
            child: Column(
              children: [
                for (var i = 0; i < g.options.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 52, color: Color(0xFFEDEDE8)),
                  _Option(
                    option: g.options[i],
                    single: g.single,
                    on: chosen.contains(g.options[i].plu),
                    full: !g.single && g.max > 0 && n >= g.max,
                    onTap: () => onTap(g.options[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.option, required this.single, required this.on, required this.full, required this.onTap});

  final AddOnOption option;
  final bool single;
  final bool on;
  final bool full;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final off = full && !on;
    return Semantics(
      checked: on,
      inMutuallyExclusiveGroup: single,
      enabled: !off,
      child: InkWell(
        onTap: off ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: on ? Drop.ink : Colors.white,
                    shape: single ? BoxShape.circle : BoxShape.rectangle,
                    borderRadius: single ? null : BorderRadius.circular(7),
                    border: Border.all(color: on ? Drop.ink : (off ? const Color(0xFFDADAD3) : const Color(0xFFB9B9B1)), width: 2),
                  ),
                  child: on ? Icon(single ? Icons.circle : Icons.check_rounded, size: single ? 9 : 16, color: Drop.lime) : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(option.name, style: TextStyle(fontSize: 15, color: off ? const Color(0xFFA3A39C) : Drop.ink)),
                ),
                if (option.pricePence != 0)
                  Text(
                    '+${money(option.pricePence)}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: off ? const Color(0xFFA3A39C) : const Color(0xFF3A3A36),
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
