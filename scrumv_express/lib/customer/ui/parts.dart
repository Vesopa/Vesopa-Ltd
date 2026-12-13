import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/money.dart';
import '../data/dish_photos.dart';
import '../data/models.dart';
import '../state/basket.dart';
import '../state/extras.dart';
import 'item_sheet.dart';

/// A dish's picture: the server's own if it has one, else the café's photo
/// of that dish, else a drawn card in the brand's colours that is plainly
/// not a photograph.
class DishImage extends ConsumerWidget {
  const DishImage({super.key, required this.item, this.radius = Brand.radius, this.fit = BoxFit.cover, this.background = Brand.white});
  final MenuItem item;
  final double radius;
  final BoxFit fit;
  final Color background;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = item.imageUrl == null ? null : ref.read(configProvider).absolute(item.imageUrl!).toString();
    final photo = photoFor(item);
    final Widget child;
    if (url != null) {
      child = Image.network(
        url,
        fit: fit,
        semanticLabel: item.name,
        errorBuilder: (_, _, _) => _Drawn(item: item),
      );
    } else if (photo != null) {
      child = Image.asset(
        photo.asset,
        fit: fit,
        semanticLabel: item.name,
        errorBuilder: (_, _, _) => _Drawn(item: item),
      );
    } else {
      child = _Drawn(item: item);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(
        color: background,
        child: SizedBox.expand(child: child),
      ),
    );
  }
}

/// No photo of this dish: a red card with the café's ball and the dish's
/// initials. Never another dish's photo.
class _Drawn extends StatelessWidget {
  const _Drawn({required this.item});
  final MenuItem item;
  @override
  Widget build(BuildContext context) {
    final words = item.name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0])).toList();
    final initials = words.take(2).map((w) => w[0].toUpperCase()).join();
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Brand.red, Brand.redDeep]),
        ),
        child: Stack(
          children: [
            Positioned(right: -18, bottom: -18, child: Icon(Icons.sports_rugby_rounded, size: 96, color: Brand.white.withValues(alpha: 0.14))),
            Center(
              child: Text(initials.isEmpty ? 'V' : initials, style: displayStyle(30, color: Brand.white, spacing: 1.5)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The heart: a favourite on this phone.
class FavouriteButton extends ConsumerWidget {
  const FavouriteButton({super.key, required this.item, this.size = 22, this.filledBackground = true});
  final MenuItem item;
  final double size;
  final bool filledBackground;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(favouritesProvider).contains(item.id);
    final icon = AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      transitionBuilder: (c, a) => ScaleTransition(
        scale: CurvedAnimation(parent: a, curve: Curves.elasticOut),
        child: c,
      ),
      child: Icon(on ? Icons.favorite_rounded : Icons.favorite_border_rounded, key: ValueKey(on), size: size, color: on ? Brand.red : Brand.black),
    );
    return Semantics(
      button: true,
      toggled: on,
      label: on ? 'Remove ${item.name} from favourites' : 'Add ${item.name} to favourites',
      child: Material(
        color: filledBackground ? Brand.white.withValues(alpha: 0.94) : Colors.transparent,
        shape: const CircleBorder(),
        elevation: filledBackground ? 1 : 0,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => ref.read(favouritesProvider.notifier).toggle(item.id),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: ExcludeSemantics(child: icon),
          ),
        ),
      ),
    );
  }
}

/// Opens a dish; answers true when something was added.
Future<void> openDish(BuildContext context, MenuItem item) async {
  if (!item.canOrder) return;
  final added = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ItemSheet(item: item),
  );
  if (added == true && context.mounted) _added(context, item);
}

/// Said, not shown: the basket bar's count jumps for everyone who can see
/// it, and a snack bar would sit on top of that very bar.
void _added(BuildContext context, MenuItem item) {
  SemanticsService.sendAnnouncement(View.of(context), '${item.name} added to your basket.', Directionality.of(context));
}

/// Straight into the basket for a dish with nothing to choose; the dish's
/// page for one with choices.
Future<void> quickAdd(BuildContext context, WidgetRef ref, MenuItem item) async {
  if (!item.quickAdd) return openDish(context, item);
  HapticFeedback.lightImpact();
  ref.read(basketProvider.notifier).add(BasketLine(item: item, qty: 1));
  _added(context, item);
}

/// Shrinks a touch when pressed: the small give a real button has.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, required this.onTap, this.label});
  final Widget child;
  final VoidCallback? onTap;
  final String? label;
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool down = false;
  @override
  Widget build(BuildContext context) => Semantics(
    button: widget.onTap != null,
    label: widget.label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => setState(() => down = true),
      onTapCancel: () => setState(() => down = false),
      onTapUp: (_) => setState(() => down = false),
      onTap: widget.onTap,
      child: AnimatedScale(scale: down ? 0.96 : 1, duration: const Duration(milliseconds: 120), child: widget.child),
    ),
  );
}

/// The round red add button on a dish card.
class AddButton extends ConsumerWidget {
  const AddButton({super.key, required this.item, this.size = 40});
  final MenuItem item;
  final double size;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    button: true,
    label: 'Add ${item.name}',
    child: Material(
      color: Brand.red,
      shape: const CircleBorder(),
      elevation: 2,
      shadowColor: Brand.red.withValues(alpha: 0.5),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => quickAdd(context, ref, item),
        child: SizedBox(
          width: size,
          height: size,
          child: const ExcludeSemantics(child: Icon(Icons.add_rounded, color: Brand.white)),
        ),
      ),
    ),
  );
}

/// A bold red label: "Club favourite", "Sold out", "Free delivery".
class Badge2 extends StatelessWidget {
  const Badge2(this.text, {super.key, this.dark = false, this.light = false, this.icon});
  final String text;
  final bool dark;
  final bool light;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final bg = light
        ? Brand.white
        : dark
        ? Brand.black
        : Brand.red;
    final fg = light ? Brand.red : Brand.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(40)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              text.toUpperCase(),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: Brand.display, fontSize: 11.5, fontWeight: FontWeight.w700, color: fg, letterSpacing: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}

/// A heading over a row of cards, with an optional "See all".
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.subtitle, this.action, this.onAction});
  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 26, 12, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(header: true, child: Text(title.toUpperCase(), style: displayStyle(22, spacing: 0.8))),
              if (subtitle != null) ...[const SizedBox(height: 2), Text(subtitle!, style: const TextStyle(color: Brand.grey, fontSize: 13.5))],
            ],
          ),
        ),
        if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
      ],
    ),
  );
}

/// A tall dish card for the rows on Home.
class DishCard extends StatelessWidget {
  const DishCard({super.key, required this.item, this.badge, this.width = 196});
  final MenuItem item;
  final String? badge;
  final double width;

  @override
  Widget build(BuildContext context) {
    final soldOut = !item.canOrder;
    return SizedBox(
      width: width,
      child: Pressable(
        label: '${item.name}, ${money(item.priceMinor)}',
        onTap: soldOut ? null : () => openDish(context, item),
        child: Container(
          decoration: BoxDecoration(color: Brand.white, borderRadius: BorderRadius.circular(Brand.radius), boxShadow: Brand.shadow),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 4 / 3,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Opacity(
                        opacity: soldOut ? 0.5 : 1,
                        child: DishImage(item: item, radius: Brand.radius),
                      ),
                    ),
                    if (badge != null || soldOut)
                      Positioned(
                        left: 10,
                        top: 10,
                        right: 52,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Badge2(soldOut ? 'Sold out' : badge!, dark: soldOut),
                        ),
                      ),
                    Positioned(right: 6, top: 6, child: FavouriteButton(item: item, size: 20)),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          item.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, height: 1.2),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(money(item.priceMinor), style: displayStyle(19, color: Brand.red)),
                          ),
                          if (!soldOut) AddButton(item: item, size: 36),
                        ],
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

/// A row of dish cards that scrolls sideways.
class DishRow extends StatelessWidget {
  const DishRow({super.key, required this.items, this.badgeOf});
  final List<MenuItem> items;
  final String? Function(MenuItem)? badgeOf;
  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    return SizedBox(
      height: 262 + 40 * (scale - 1),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 14),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, i) => DishCard(item: items[i], badge: badgeOf?.call(items[i])),
      ),
    );
  }
}

/// A grey block that shimmers while something loads.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});
  final Widget child;
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: c,
      builder: (_, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment(-1.5 + 3 * c.value, 0),
          end: Alignment(-0.5 + 3 * c.value, 0),
          colors: const [Color(0xFFECE9E5), Color(0xFFF8F7F5), Color(0xFFECE9E5)],
        ).createShader(r),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class Bone extends StatelessWidget {
  const Bone({super.key, this.width, required this.height, this.radius = 14});
  final double? width;
  final double height;
  final double radius;
  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(color: const Color(0xFFECE9E5), borderRadius: BorderRadius.circular(radius)),
  );
}

/// The menu loading: the shape of what is coming, shimmering.
class MenuSkeleton extends StatelessWidget {
  const MenuSkeleton({super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading the menu',
    child: Shimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: [
          const Bone(height: 168, radius: 24),
          const SizedBox(height: 24),
          SizedBox(
            height: 92,
            child: ListView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              children: List.generate(4, (_) => const Padding(padding: EdgeInsets.only(right: 12), child: Bone(width: 72, height: 92))),
            ),
          ),
          const SizedBox(height: 24),
          const Bone(width: 180, height: 24),
          const SizedBox(height: 14),
          Row(
            children: const [
              Expanded(child: Bone(height: 230)),
              SizedBox(width: 14),
              Expanded(child: Bone(height: 230)),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Nothing here (yet): said kindly, with the next thing to do.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.text, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String text;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: const BoxDecoration(color: Brand.redWash, shape: BoxShape.circle),
            child: Icon(icon, size: 46, color: Brand.red),
          ),
          const SizedBox(height: 18),
          Text(title.toUpperCase(), textAlign: TextAlign.center, style: displayStyle(22)),
          const SizedBox(height: 8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Brand.grey, fontSize: 15, height: 1.4),
          ),
          if (action != null) ...[const SizedBox(height: 20), FilledButton(onPressed: onAction, child: Text(action!))],
        ],
      ),
    ),
  );
}

/// Fades and lifts a child in, once, a little after [delay].
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.child, this.delay = Duration.zero});
  final Widget child;
  final Duration delay;
  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  // The delay is the start of the animation's own interval, not a timer, so
  // nothing is left waiting when the page goes away.
  late final total = widget.delay + const Duration(milliseconds: 420);
  late final c = AnimationController(vsync: this, duration: total)..forward();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    final start = widget.delay.inMicroseconds / total.inMicroseconds;
    final a = CurvedAnimation(
      parent: c,
      curve: Interval(start, 1, curve: Curves.easeOutCubic),
    );
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(a),
        child: widget.child,
      ),
    );
  }
}
