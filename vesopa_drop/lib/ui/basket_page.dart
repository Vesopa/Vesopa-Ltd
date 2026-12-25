import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/basket.dart';
import '../data/drop_api.dart';
import '../data/models.dart';
import 'adaptive.dart';
import 'checkout_page.dart';
import 'parts.dart';

/// Asks before throwing the basket away.
Future<void> _emptyBasket(BuildContext context, WidgetRef ref) async {
  // Read first: a resize may take the pane away while the question is up.
  final basket = ref.read(basketProvider.notifier);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: Drop.paper,
      title: const Text(
        'Empty your basket?',
        style: TextStyle(color: Drop.ink, fontWeight: FontWeight.w700),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Keep it', style: TextStyle(color: Drop.ink)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          style: FilledButton.styleFrom(backgroundColor: Drop.ink, foregroundColor: Drop.lime),
          child: const Text('Empty it'),
        ),
      ],
    ),
  );
  if (ok == true) basket.clear();
}

void _toCheckout(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CheckoutPage()));

String _feeNote(OrderMode mode) => mode == OrderMode.delivery
    ? 'Any delivery fee is set by the restaurant and shown at checkout, before you pay.'
    : 'Collection: no delivery fee.';

/// The basket: one restaurant's order, each line with its extras and note,
/// change how many or take it out, delivery or collection, and the subtotal.
class BasketPage extends ConsumerWidget {
  const BasketPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = ref.watch(basketProvider);
    final mode = ref.watch(orderModeProvider);
    final restaurant = (ref.watch(restaurantsProvider).value ?? const <Restaurant>[]).where((r) => r.slug == b.slug).firstOrNull;
    final pad = MediaQuery.paddingOf(context);
    // One column, centred once the window is wider than it needs.
    final edge = max(pad.left, pad.right);
    final margin = max(16.0 + edge, (MediaQuery.sizeOf(context).width - Fit.form) / 2);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Drop.paper,
        appBar: inLineWith(
          margin - edge,
          AppBar(
            backgroundColor: Drop.paper,
            surfaceTintColor: Colors.transparent,
            foregroundColor: Drop.ink,
            leading: IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
            title: Text('Your basket', style: Drop.display(20, color: Drop.ink)),
            actions: [
              if (!b.isEmpty)
                TextButton(
                  onPressed: () => _emptyBasket(context, ref),
                  child: const Text(
                    'Empty',
                    style: TextStyle(color: Color(0xFF9B1C0C), fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ),
        body: b.isEmpty
            ? _Empty(onBrowse: () => Navigator.pop(context))
            : DefaultTextStyle.merge(
                style: const TextStyle(color: Drop.ink),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(margin, 4, margin, pad.bottom + 120),
                  children: [
                    Text(
                      b.restaurant ?? '',
                      style: const TextStyle(fontSize: 14, color: Color(0xFF5E5E57), fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    _Mode(
                      mode: mode,
                      restaurant: restaurant,
                      delivers: b.slug == null ? null : ref.watch(deliversProvider(b.slug!)),
                      deliveryMinutes: b.slug == null ? null : ref.watch(deliveryMinutesProvider(b.slug!)),
                      onChanged: (m) => ref.read(orderModeProvider.notifier).set(m),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE7E7E1)),
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < b.lines.length; i++) ...[
                            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16, color: Color(0xFFEDEDE8)),
                            _Line(line: b.lines[i], onQty: (q) => ref.read(basketProvider.notifier).setQty(i, q)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.add_rounded, color: Drop.limeInk),
                        label: const Text(
                          'Add more',
                          style: TextStyle(color: Drop.limeInk, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFE7E7E1)),
                      ),
                      child: Column(
                        crossAxisAlignment: Fit.of(context).wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                        children: [
                          _Sum('Subtotal', money(b.subtotalPence), bold: true),
                          const SizedBox(height: 8),
                          Text(_feeNote(mode), style: const TextStyle(fontSize: 13, color: Color(0xFF5E5E57), height: 1.4)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        bottomNavigationBar: b.isEmpty
            ? null
            : Container(
                padding: EdgeInsets.fromLTRB(margin, 12, margin, 12 + pad.bottom),
                decoration: const BoxDecoration(
                  color: Drop.paper,
                  border: Border(top: BorderSide(color: Color(0xFFE7E7E1))),
                ),
                child: FilledButton(
                  key: const Key('checkout'),
                  onPressed: () => _toCheckout(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: Drop.lime,
                    foregroundColor: Drop.ink,
                    minimumSize: const Size(double.infinity, 56),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                  child: Text(
                    'Go to checkout · ${money(b.subtotalPence)}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
      ),
    );
  }
}

class _Mode extends StatelessWidget {
  const _Mode({
    required this.mode,
    required this.restaurant,
    required this.onChanged,
    this.delivers,
    this.deliveryMinutes,
    this.dark = false,
  });

  final OrderMode mode;
  final Restaurant? restaurant;
  final ValueChanged<OrderMode> onChanged;
  final bool? delivers;
  final int? deliveryMinutes;

  /// In the black pane beside a menu.
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final words = dark ? Drop.softer : const Color(0xFF3A3A36);
    Widget tab(OrderMode m, String label, int? minutes) {
      final on = mode == m;
      void choose() {
        HapticFeedback.selectionClick();
        onChanged(m);
      }

      final face = AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        constraints: const BoxConstraints(minHeight: 44),
        padding: EdgeInsets.symmetric(vertical: 8, horizontal: dark ? 6 : 0),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? (dark ? Drop.white : Drop.ink) : Colors.transparent,
          borderRadius: BorderRadius.circular(dark ? 11 : 12),
        ),
        child: Text(
          minutes == null ? label : '$label · $minutes min',
          textAlign: dark ? TextAlign.center : null,
          style: TextStyle(fontSize: dark ? 13 : 14, fontWeight: FontWeight.w700, color: on ? (dark ? Drop.ink : Drop.lime) : words),
        ),
      );
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: InkWell(
            onTap: choose,
            borderRadius: BorderRadius.circular(dark ? 11 : 12),
            // The other half filling in says it was tapped; no ripple.
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            enableFeedback: false,
            child: face,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: dark ? const Color(0x12FFFFFF) : const Color(0xFFEDEDE8),
        borderRadius: BorderRadius.circular(dark ? 14 : 16),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            tab(OrderMode.delivery, delivers == false ? 'No delivery now' : 'Delivery', deliveryMinutes),
            tab(OrderMode.collection, 'Collection', restaurant?.collectionMinutes),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.line, required this.onQty, this.dark = false});

  final BasketLine line;
  final ValueChanged<int> onQty;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final l = line;
    final ink = dark ? Drop.white : null;
    final small = dark ? Drop.soft : const Color(0xFF5E5E57);
    final many = QtyStepper(value: l.qty, label: l.dish.name, dark: dark, onChanged: onQty);
    final price = Text(
      money(l.totalPence),
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: ink),
    );
    // Where there is room the prices line up above the subtotal; a phone, or
    // very large text, keeps each beside its own buttons.
    final column = (dark || Fit.of(context).wide) && MediaQuery.textScalerOf(context).scale(1) <= 1.4;
    return Padding(
      padding: dark ? const EdgeInsets.symmetric(vertical: 14) : EdgeInsets.fromLTRB(12, 12, column ? 16 : 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Picture(asset: l.dish.photoAsset, url: l.dish.imageUrl, label: l.dish.name, dark: dark),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.dish.name,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: ink),
                ),
                if (l.options.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(l.optionsText, style: TextStyle(fontSize: 12.5, color: small, height: 1.35)),
                ],
                if (l.note != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Note: ${l.note}',
                    style: TextStyle(fontSize: 12.5, color: small, fontStyle: FontStyle.italic),
                  ),
                ],
                const SizedBox(height: 8),
                if (column)
                  Row(
                    children: [
                      many,
                      const SizedBox(width: 8),
                      Expanded(
                        child: Align(alignment: Alignment.centerRight, child: price),
                      ),
                    ],
                  )
                else
                  Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 8, children: [many, price]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Sum extends StatelessWidget {
  const _Sum(this.label, this.value, {this.bold = false, this.color = Drop.ink});

  final String label;
  final String value;
  final bool bold;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final s = TextStyle(fontSize: bold ? 17 : 14, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: color);
    return Row(
      children: [
        Expanded(child: Text(label, style: s)),
        Text(value, style: s),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onBrowse});

  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.shopping_bag_outlined, size: 56, color: Drop.limeInk),
          const SizedBox(height: 14),
          Text('Your basket is empty', style: Drop.display(22, color: Drop.ink)),
          const SizedBox(height: 6),
          const Text('Add something tasty from a restaurant.', style: TextStyle(color: Color(0xFF5E5E57))),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: onBrowse,
            style: FilledButton.styleFrom(backgroundColor: Drop.ink, foregroundColor: Drop.lime, minimumSize: const Size(0, 48)),
            child: const Text('Browse restaurants'),
          ),
        ],
      ),
    ),
  );
}

/// The basket as a side pane beside a restaurant's menu on a wide window (the
/// approved iPad design): black, as tall and wide as the box it is given, the
/// lines scrolling between the title and the button.
class BasketPanel extends ConsumerStatefulWidget {
  const BasketPanel({super.key, this.slug});

  /// The restaurant whose menu it is beside. Until something is in the basket,
  /// the delivery and collection times are that restaurant's.
  final String? slug;

  @override
  ConsumerState<BasketPanel> createState() => _BasketPanelState();
}

class _BasketPanelState extends ConsumerState<BasketPanel> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// A dish just added goes under the others: bring it into view, as nothing
  /// else here says it was added.
  void _showLast() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(end);
    } else {
      _scroll.animateTo(end, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  });

  @override
  Widget build(BuildContext context) {
    final b = ref.watch(basketProvider);
    final mode = ref.watch(orderModeProvider);
    final slug = b.slug ?? widget.slug;
    final restaurant = (ref.watch(restaurantsProvider).value ?? const <Restaurant>[]).where((r) => r.slug == slug).firstOrNull;
    ref.listen(basketProvider, (was, now) {
      if (was != null && !was.isEmpty && was.slug == now.slug && now.lines.length > was.lines.length) _showLast();
    });
    final pad = MediaQuery.paddingOf(context);
    final left = 20.0, right = 20.0 + pad.right;

    final ways = _Mode(
      mode: mode,
      restaurant: restaurant,
      delivers: slug == null ? null : ref.watch(deliversProvider(slug)),
      deliveryMinutes: slug == null ? null : ref.watch(deliveryMinutesProvider(slug)),
      onChanged: (m) => ref.read(orderModeProvider.notifier).set(m),
      dark: true,
    );

    final note = Text(_feeNote(mode), style: const TextStyle(fontSize: 12.5, color: Drop.soft, height: 1.4));

    return FocusTraversalGroup(
      child: Material(
        color: Drop.ink,
        child: LayoutBuilder(
          builder: (context, box) {
            // Short: the line about the fee scrolls with the dishes, so there
            // is still room to see them.
            final tall = box.maxHeight >= 560;
            return AtLeast(
              height: 320 + pad.top + pad.bottom,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(left, pad.top + 24, right - 12, 0),
                    child: Row(
                      children: [
                        // As tall as the button, so the title never moves.
                        const SizedBox(height: 48),
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Semantics(header: true, child: Text('Your basket', style: Drop.display(24))),
                          ),
                        ),
                        if (!b.isEmpty)
                          IconButton(
                            tooltip: 'Empty basket',
                            onPressed: () => _emptyBasket(context, ref),
                            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                            icon: const Icon(Icons.delete_outline_rounded, size: 22, color: Color(0xFFFF8A7A)),
                          ),
                      ],
                    ),
                  ),
                  // Here before there is anything in the basket too, so nothing
                  // moves when the first dish is added.
                  Padding(
                    padding: EdgeInsets.fromLTRB(left, 2, right, 14),
                    child: Text(
                      b.restaurant ?? restaurant?.name ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, color: Drop.soft, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (b.isEmpty) ...[
                    Padding(padding: EdgeInsets.fromLTRB(left, 0, right, 0), child: ways),
                    Expanded(child: _PanelEmpty(padding: EdgeInsets.fromLTRB(left, 12, right, pad.bottom + 24))),
                  ] else ...[
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        padding: EdgeInsets.fromLTRB(left, 0, right, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ways,
                            const SizedBox(height: 4),
                            for (var i = 0; i < b.lines.length; i++) ...[
                              if (i > 0) const Divider(height: 1, color: Drop.line),
                              _Line(line: b.lines[i], dark: true, onQty: (q) => ref.read(basketProvider.notifier).setQty(i, q)),
                            ],
                            if (!tall) note,
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: EdgeInsets.fromLTRB(left, 14, right, 20 + pad.bottom),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Drop.line)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Sum('Subtotal', money(b.subtotalPence), bold: true, color: Drop.white),
                          if (tall) ...[const SizedBox(height: 6), note],
                          const SizedBox(height: 14),
                          FilledButton(
                            key: const Key('checkout'),
                            onPressed: () => _toCheckout(context),
                            style: FilledButton.styleFrom(
                              backgroundColor: Drop.lime,
                              foregroundColor: Drop.ink,
                              minimumSize: const Size(double.infinity, 58),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                            ),
                            child: const Text('Go to checkout', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PanelEmpty extends StatelessWidget {
  const _PanelEmpty({required this.padding});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      primary: false,
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 88,
            height: 88,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: Color(0x12FFFFFF), shape: BoxShape.circle),
            child: const Icon(Icons.shopping_bag_outlined, size: 38, color: Drop.lime),
          ),
          const SizedBox(height: 18),
          Text('Your basket is empty', textAlign: TextAlign.center, style: Drop.display(19)),
          const SizedBox(height: 6),
          const Text(
            'Add something tasty from the menu.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.45, color: Drop.soft),
          ),
        ],
      ),
    ),
  );
}
