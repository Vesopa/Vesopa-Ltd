/// Small pieces the receipts and the refund share: the choice pills, the dark
/// key, the red a refund is written in, and the round icon beside a line of
/// what happened.
library;

import 'package:flutter/material.dart';
import 'package:vesopa_go/ui/theme.dart';

/// Money going back, readable on both grounds: the app's red is made for fills
/// and is too pale for words on a light card.
Color refundInk(BuildContext context) => Color.lerp(Tp.danger, context.goDark ? Colors.white : Colors.black, context.goDark ? 0.25 : 0.18)!;

/// The page's lettering, set as the design has it: Material spaces its body
/// letters out, which costs a row its last word on a phone.
TextTheme receiptLetters(BuildContext context) {
  final t = Theme.of(context).textTheme;
  return t.copyWith(
    bodyLarge: t.bodyLarge?.copyWith(letterSpacing: 0),
    bodyMedium: t.bodyMedium?.copyWith(letterSpacing: 0),
    bodySmall: t.bodySmall?.copyWith(letterSpacing: 0),
  );
}

/// A page's title beside its way back.
TextStyle? receiptHeading(BuildContext context) => Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 20);

/// The soft ground of what is chosen: the accent, thinned over the page.
Color chosenTint(BuildContext context) => Tp.lime.withValues(alpha: context.goDark ? 0.2 : 0.25);

/// The dark key (light in Night): what you came to do, when it is not the next
/// step of a sale, which is lime.
ButtonStyle darkKey(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return OutlinedButton.styleFrom(
    backgroundColor: scheme.onSurface,
    foregroundColor: scheme.surface,
    disabledBackgroundColor: context.goDisabledFill,
    disabledForegroundColor: context.goMuted,
    side: BorderSide.none,
    minimumSize: const Size(48, Tp.target),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
  );
}

/// The plain key beside it.
ButtonStyle plainKey(BuildContext context) => OutlinedButton.styleFrom(
      backgroundColor: context.goCard,
      minimumSize: const Size(48, Tp.target),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
    );

/// One of a few choices: a pill, dark when chosen.
class ChoicePill extends StatelessWidget {
  const ChoicePill({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.onSurface : context.goCard,
        shape: StadiumBorder(side: BorderSide(color: selected ? scheme.onSurface : scheme.outlineVariant, width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 8),
              // As wide as its words, the words in the middle of its height.
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(label,
                      style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: selected ? scheme.surface : scheme.onSurface)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A line of what happened to a sale: a round icon, what, and when, where and who.
class HappenedRow extends StatelessWidget {
  const HappenedRow({super.key, required this.icon, required this.title, required this.detail, this.red = false});
  final IconData icon;
  final String title;
  final String detail;
  final bool red;

  @override
  Widget build(BuildContext context) {
    final t = receiptLetters(context);
    final ink = red ? refundInk(context) : Theme.of(context).colorScheme.onSurface;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(color: context.goRaised, shape: BoxShape.circle),
        child: Icon(icon, size: 20, color: ink),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700, color: ink)),
          if (detail.isNotEmpty) Text(detail, style: t.bodyMedium?.copyWith(color: context.goMuted)),
        ]),
      ),
    ]);
  }
}

/// Facts on one line, the last left off when there is no room for it: a whole
/// line of fewer words reads better than a name cut in half.
class OneLine extends StatelessWidget {
  const OneLine(this.parts, {super.key, this.style});
  final List<String> parts;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        var full = DefaultTextStyle.of(context).style.merge(style);
        // The device's own Bold Text setting makes every word wider.
        if (MediaQuery.boldTextOf(context)) full = full.copyWith(fontWeight: FontWeight.bold);
        final painter = TextPainter(textDirection: Directionality.of(context), textScaler: MediaQuery.textScalerOf(context), maxLines: 1);
        var n = parts.length;
        for (; n > 1; n--) {
          painter
            ..text = TextSpan(text: parts.take(n).join(' · '), style: full)
            ..layout();
          if (painter.width <= box.maxWidth) break;
        }
        painter.dispose();
        return Text(parts.take(n).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: style, semanticsLabel: parts.join(', '));
      });
}
