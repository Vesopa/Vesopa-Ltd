import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../data/basket.dart';
import '../data/models.dart';
import 'adaptive.dart';

/// A dish or restaurant picture: the app's own pilot photo, else the
/// restaurant's uploaded one, else a drawn card with its initial, never
/// another dish's photo.
class Picture extends StatelessWidget {
  const Picture({super.key, this.asset, this.url, required this.label, this.dark = true});

  final String? asset;
  final String? url;
  final String label;
  final bool dark;

  /// The most pixels across a restaurant's own upload is decoded at. A photo
  /// straight from a camera is 4000 or more: tens of megabytes each, for a
  /// card a few hundred wide. One size for every card, so the same picture is
  /// decoded once and flies from card to page without loading again. Smaller
  /// pictures are left as they are, never blown up.
  static const decodeWidth = 1600;

  @override
  Widget build(BuildContext context) {
    final fallback = Drawn(label: label, dark: dark);
    if (asset != null) {
      return Image.asset(asset!, fit: BoxFit.cover, semanticLabel: label, errorBuilder: (_, _, _) => fallback);
    }
    if (url != null) {
      return Image.network(url!, fit: BoxFit.cover, cacheWidth: decodeWidth, semanticLabel: label, errorBuilder: (_, _, _) => fallback);
    }
    return fallback;
  }
}

class Drawn extends StatelessWidget {
  const Drawn({super.key, required this.label, this.dark = true});

  final String label;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
    color: dark ? const Color(0xFF22231C) : const Color(0xFFEDF2D6),
    alignment: Alignment.center,
    child: Text(
      label.isEmpty ? '·' : label.characters.first.toUpperCase(),
      style: Drop.display(30, color: dark ? Drop.lime : Drop.limeInk),
      semanticsLabel: label,
    ),
  );
}

void toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2), width: toastWidth(context)));
}

/// A message at the bottom fills a phone; in a wide window it is a card.
double? toastWidth(BuildContext context) => Fit.of(context).wide ? 440 : null;

/// The black bar along the bottom while a basket has something in it:
/// how many, and the running total. Grows in with a little bounce. In a wide
/// window it is a card in the middle of the box it is given, not a stripe.
class BasketBar extends ConsumerWidget {
  const BasketBar({super.key, required this.onTap, this.showRestaurant = false});

  final VoidCallback onTap;
  final bool showRestaurant;

  static const double maxWidth = 560;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Align(
    // Only as tall as the bar, and nothing beside it: taps there reach the page.
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: Fit.of(context).wide ? maxWidth : double.infinity),
      child: _bar(ref.watch(basketProvider)),
    ),
  );

  Widget _bar(Basket b) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      transitionBuilder: (child, a) => SlideTransition(
        position: Tween(begin: const Offset(0, 1.4), end: Offset.zero).animate(a),
        child: child,
      ),
      child: b.isEmpty
          ? const SizedBox.shrink(key: ValueKey('none'))
          : Semantics(
              key: const ValueKey('bar'),
              button: true,
              label: 'View basket, ${b.count} ${b.count == 1 ? 'item' : 'items'}, ${money(b.subtotalPence)}',
              excludeSemantics: true,
              child: Material(
                color: Drop.ink,
                elevation: 10,
                shadowColor: Colors.black54,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  key: const Key('basket-bar'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onTap();
                  },
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 62),
                    padding: const EdgeInsets.fromLTRB(10, 10, 18, 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Drop.line),
                    ),
                    child: Row(
                      children: [
                        TweenAnimationBuilder<double>(
                          key: ValueKey(b.count),
                          tween: Tween(begin: 0.6, end: 1),
                          duration: const Duration(milliseconds: 420),
                          curve: Curves.elasticOut,
                          builder: (_, s, child) => Transform.scale(scale: s, child: child),
                          child: Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: Drop.lime, borderRadius: BorderRadius.circular(12)),
                            child: Text(
                              '${b.count}',
                              style: const TextStyle(color: Drop.ink, fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'View basket',
                                style: TextStyle(color: Drop.white, fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                              if (showRestaurant && b.restaurant != null)
                                Text(
                                  b.restaurant!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Drop.soft, fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                        Text(money(b.subtotalPence), style: Drop.display(17, color: Drop.white)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// − 2 +, for a quantity.
class QtyStepper extends StatelessWidget {
  const QtyStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 99,
    this.dark = false,
    this.label = '',
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int min;
  final int max;
  final bool dark;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ink = dark ? Drop.white : Drop.ink;
    Widget btn(IconData icon, String tip, int to, bool on) => IconButton(
      tooltip: tip,
      onPressed: on
          ? () {
              HapticFeedback.selectionClick();
              onChanged(to);
            }
          : null,
      icon: Icon(icon, size: 20),
      color: ink,
      disabledColor: ink.withValues(alpha: .3),
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    );
    return Container(
      decoration: BoxDecoration(
        color: dark ? const Color(0x14FFFFFF) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: dark ? Drop.line : const Color(0xFFE7E7E1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn(value - 1 <= 0 && min == 0 ? Icons.delete_outline_rounded : Icons.remove_rounded, 'Fewer $label', value - 1, value > min),
          Semantics(
            label: '$value $label',
            child: SizedBox(
              width: 26,
              child: Text(
                '$value',
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: ink),
              ),
            ),
          ),
          btn(Icons.add_rounded, 'More $label', value + 1, value < max),
        ],
      ),
    );
  }
}
