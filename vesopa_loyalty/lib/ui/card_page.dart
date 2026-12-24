import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/brand.dart';
import '../data/api.dart';
import '../data/card_poster.dart';
import '../data/session.dart';
import '../platform/native_auth.dart';
import '../platform/nfc.dart';
import '../platform/wallet.dart';
import '../data/venue_style.dart';
import 'widgets.dart';

/// The card: a QR code the till scans, and what is on it.
///
/// The QR is the card number — exactly what a plastic loyalty card or the
/// Wallet pass carries — so every till that reads a card reads this.
///
/// IT TURNS OVER, like the card it stands in for. The front is the thing
/// somebody holds up at a counter and nothing else; the back is everything they
/// would otherwise have had to go looking for — what their points are worth,
/// how far to the next tier, the number in a form they can read out on the
/// telephone. Putting that on the front would crowd the one job the front has.
class CardPage extends ConsumerWidget {
  const CardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brand = ref.watch(brandProvider).requireValue;
    final me = ref.watch(meProvider);
    return me.when(
      loading: () => const Center(child: CircularProgressIndicator.adaptive()),
      error: (e, _) => LoadFailed(error: e, onRetry: () => ref.invalidate(meProvider)),
      data: (m) => RefreshIndicator.adaptive(
        onRefresh: () => ref.refresh(meProvider.future),
        child: _PosterPhase(
          builder: (context, look) => LayoutBuilder(
            builder: (context, box) {
              /*
               * WIDE SCREENS PUT THE CARD BESIDE THE FACTS, not under them.
               *
               * On a laptop the old single column left the card marooned in the
               * middle of a very wide page with everything below the fold. The
               * break is at 900: below it a phone or a narrow window, above it
               * there is genuinely room for two columns.
               */
              final wide = box.maxWidth >= 900;
              final card = _FlipCard(brand: brand, me: m, look: look);
              // A tablet held upright: one column, but with the summary tiles.
              final roomy = box.maxWidth >= 600;
              final facts = _Facts(brand: brand, me: m, tiles: wide || roomy);
              if (!wide) {
                final cardWidth = box.maxWidth >= 600 ? 520.0 : 440.0;
                final placed = Entrance(child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: cardWidth), child: card)));
                final rest = <Widget>[
                  Entrance(delay: const Duration(milliseconds: 120), child: _AddToWallet(maxWidth: cardWidth)),
                  const SizedBox(height: 18),
                  if (roomy) ...[
                    Entrance(
                      delay: const Duration(milliseconds: 170),
                      child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: _Summary(brand: brand, me: m))),
                    ),
                    const SizedBox(height: 18),
                  ],
                  Entrance(
                    delay: const Duration(milliseconds: 220),
                    child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: cardWidth), child: facts)),
                  ),
                ];
                if (look == null) {
                  return ListView(padding: const EdgeInsets.all(20), children: [placed, ...rest]);
                }
                /*
                 * THE POSTER CARD STANDS ON ITS OWN COLOUR. The picture's top
                 * and bottom are the card's colour (black at night, paper white
                 * by day), and so is the band it sits in, edge to edge, fading
                 * into the page under it: the card reads as part of the page,
                 * as the pass does in Wallet. The buttons and the facts stay on
                 * the page's own colour, where their words were made to read.
                 */
                return ListView(
                  padding: const EdgeInsets.only(bottom: 20),
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 600),
                      color: look.background,
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                      child: placed,
                    ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 600),
                      height: 28,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [look.background, look.background.withValues(alpha: 0)],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rest),
                    ),
                  ],
                );
              }
              /*
               * AN IPAD (or a laptop) IS NOT A BIG PHONE. The card takes the
               * left, as large as it reads well, and the right is the member's
               * own summary: who they are, their numbers as tiles, then the
               * facts. Both columns sit in the middle of the screen's height
               * rather than leaving a page of empty space under them.
               */
              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight - 64),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1180),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            flex: 11,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Entrance(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 540), child: card)),
                                const Entrance(delay: Duration(milliseconds: 120), child: _AddToWallet(maxWidth: 540)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 40),
                          Expanded(
                            flex: 10,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Entrance(delay: const Duration(milliseconds: 140), child: _Summary(brand: brand, me: m)),
                                const SizedBox(height: 20),
                                Entrance(delay: const Duration(milliseconds: 240), child: facts),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Which look the poster card is in, kept in step with the sun.
///
/// [builder] gets null where the build has no poster pictures (the Kitchen,
/// the Store app, the browser, most venues): the card is then exactly what
/// it always was. Otherwise it gets the night or the day look, worked out
/// when the page opens, again at the next sunrise or sunset (checked at least
/// every quarter of an hour, so a clock change or a sleeping phone cannot
/// leave it out for long), and again whenever the app comes back to the front.
class _PosterPhase extends StatefulWidget {
  const _PosterPhase({required this.builder});

  final Widget Function(BuildContext context, PosterLook? look) builder;

  @override
  State<_PosterPhase> createState() => _PosterPhaseState();
}

class _PosterPhaseState extends State<_PosterPhase> with WidgetsBindingObserver {
  bool _available = CardPoster.known ?? false;
  PosterLook _look = CardPoster.lookAt();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (CardPoster.known == null) {
      CardPoster.available.then((ok) {
        if (!mounted || !ok) return;
        setState(() => _available = true);
        _arm();
      });
    } else if (_available) {
      _arm();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _available) _arm();
  }

  void _arm() {
    _timer?.cancel();
    final now = CardPoster.clock();
    final look = CardPoster.lookAt(now);
    if (look.phase != _look.phase) setState(() => _look = look);
    // A few seconds past the change, so the sum on the far side of it
    // already says the new phase; never more than fifteen minutes ahead.
    var wait = CardPoster.nextChange(now).difference(now) + const Duration(seconds: 5);
    if (wait > const Duration(minutes: 15)) wait = const Duration(minutes: 15);
    _timer = Timer(wait, () {
      if (mounted) _arm();
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _available ? _look : null);
}

/// The card, and the turn.
///
/// A real half-turn rather than a cross-fade: the point of the gesture is that
/// somebody believes there is a back, and a fade does not say "there is more
/// here" — it says "that changed". The trick is to swap the face exactly at
/// the halfway point, where the card is edge-on and neither is visible, and to
/// flip the back's matrix so its text is not mirrored.
class _FlipCard extends StatefulWidget {
  const _FlipCard({required this.brand, required this.me, this.look});

  final Brand brand;
  final Map<String, dynamic> me;

  /// The poster card's look, where the build has one.
  final PosterLook? look;

  @override
  State<_FlipCard> createState() => _FlipCardState();
}

class _FlipCardState extends State<_FlipCard> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    // Long enough to read as a card turning, short enough not to be in the way
    // of somebody at a till with a queue behind them.
    duration: const Duration(milliseconds: 520),
  );

  bool get _showingBack => _turn.value > 0.5;

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  void _flip() {
    if (_turn.isAnimating) return;
    HapticFeedback.selectionClick();
    _showingBack ? _turn.reverse() : _turn.forward();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: _showingBack ? 'Card details. Tap to show the code.' : 'Your code. Tap to turn the card over.',
      child: GestureDetector(
        onTap: _flip,
        child: AnimatedBuilder(
          animation: _turn,
          builder: (context, _) {
            // Eased so the card slows as it lands rather than stopping dead.
            final t = Curves.easeInOutCubic.transform(_turn.value);
            final angle = t * math.pi;
            final back = t > 0.5;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                // A little perspective, or the turn reads as a horizontal
                // squash rather than something with a thickness.
                ..setEntry(3, 2, 0.0012)
                ..rotateY(angle),
              child: back
                  // The back is drawn into an already-rotated space, so it is
                  // flipped again to come out the right way round.
                  ? Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()..rotateY(math.pi),
                      child: _Back(brand: widget.brand, me: widget.me, look: widget.look),
                    )
                  : widget.look != null
                      ? _PosterFront(brand: widget.brand, me: widget.me, look: widget.look!)
                      : _Front(brand: widget.brand, me: widget.me),
            );
          },
        ),
      ),
    );
  }
}

/// Shared skin, so the two faces are unmistakably the same card.
class _Face extends StatelessWidget {
  const _Face({required this.brand, required this.child, this.look});

  final Brand brand;
  final Widget child;

  /// The poster card's look: the back is then the same size as the poster,
  /// in the phase's own colour.
  final PosterLook? look;

  @override
  Widget build(BuildContext context) {
    final look = this.look;
    if (look != null) return _poster(look);
    if (!VenueStyle.enabled) return _plain();
    // A venue app's card is its club colour, moving, with a fine light edge.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: VenueStyle.club.withValues(alpha: 0.38), blurRadius: 28, offset: const Offset(0, 12))],
      ),
      child: ClubGradient(
        radius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          constraints: const BoxConstraints(minHeight: 430),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: child,
        ),
      ),
    );
  }

  /// The back of the poster card: the picture's own colour, the poster's
  /// shape. It scrolls only if a long scheme description will not fit.
  Widget _poster(PosterLook look) => AspectRatio(
    aspectRatio: 4 / 5,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
      decoration: BoxDecoration(
        color: look.background,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: look.text.withValues(alpha: 0.12)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: look.dark ? 0.5 : 0.08), blurRadius: 28, offset: const Offset(0, 6))],
      ),
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(child: child),
          ),
        ),
      ),
    ),
  );

  Widget _plain() => Container(
    padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
    constraints: const BoxConstraints(minHeight: 430),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [brand.primary, Color.lerp(brand.primary, Colors.black, 0.28)!],
      ),
      boxShadow: [BoxShadow(color: brand.primary.withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 10))],
    ),
    child: child,
  );
}

class _Front extends StatelessWidget {
  const _Front({required this.brand, required this.me});

  final Brand brand;
  final Map<String, dynamic> me;

  @override
  Widget build(BuildContext context) {
    final on = Brand.onColour(brand.primary);
    final theme = Theme.of(context);
    // The membership number, the card without its prefix: card 999800001 is
    // member 00001. The full card number is on the back.
    final memberNumber = me['member_number'] as String?;
    final number = memberNumber != null && memberNumber.isNotEmpty
        ? 'Member $memberNumber'
        : (me['card_number'] as String?) ?? (me['member_no'] != null ? 'Member ${me['member_no']}' : '');
    final points = (me['points'] as num?)?.toInt() ?? 0;
    final scheme = (me['scheme'] as Map?)?.cast<String, dynamic>();
    final schemeName = scheme?['name'] as String?;
    final schemeColour = hexColour(scheme?['colour'] as String?) ?? brand.accent;
    return _Face(
      brand: brand,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  (me['name'] as String?) ?? '',
                  style: theme.textTheme.titleLarge?.copyWith(color: on, fontWeight: FontWeight.w800),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (schemeName != null && schemeName.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: schemeColour,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.6)),
                  ),
                  child: Text(
                    schemeName,
                    style: TextStyle(color: Brand.onColour(schemeColour), fontWeight: FontWeight.w800, fontSize: 12),
                  ),
                ),
              if (me['tier'] != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: brand.accent, borderRadius: BorderRadius.circular(99)),
                  child: Text(
                    '${me['tier']}',
                    style: TextStyle(color: Brand.onColour(brand.accent), fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: Semantics(
                label: 'Your membership QR code',
                child: QrImageView(
                  data: '${me['qr']}',
                  size: 210,
                  backgroundColor: Colors.white,
                  errorCorrectionLevel: QrErrorCorrectLevel.M,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            number,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              color: on,
              letterSpacing: 3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            'Show this at the till',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: on.withValues(alpha: 0.8)),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('$points', style: theme.textTheme.displaySmall?.copyWith(color: on, fontWeight: FontWeight.w900)),
              const SizedBox(width: 8),
              Text(points == 1 ? 'point' : 'points', style: theme.textTheme.titleMedium?.copyWith(color: on)),
            ],
          ),
          if (points > 0)
            Text(
              'worth ${money((me['points_value_minor'] as num?)?.toInt() ?? 0)}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: on.withValues(alpha: 0.9)),
            ),
          const SizedBox(height: 12),
          _Hint(on: on, icon: Icons.flip_camera_android, text: 'Tap the card to turn it over'),
        ],
      ),
    );
  }
}

/// The front of the poster card: the picture of the ground filling the card,
/// the crest and the club's name at the top left and the points at the top
/// right in the calm band above the floodlights, the code on white over the
/// pitch, and the member's name large in the plain band at the bottom with a
/// line under it, like Apple's poster passes.
///
/// Everything is placed as a share of the card's size, because the picture's
/// bands are: the top ~14% and the bottom ~20% are the card's own colour, and
/// the pitch is about 52%–76% of the way down.
class _PosterFront extends StatelessWidget {
  const _PosterFront({required this.brand, required this.me, required this.look});

  final Brand brand;
  final Map<String, dynamic> me;
  final PosterLook look;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final points = (me['points'] as num?)?.toInt() ?? 0;
    final name = ((me['name'] as String?) ?? '').trim();
    final memberNumber = me['member_number'] as String?;
    final scheme = (me['scheme'] as Map?)?.cast<String, dynamic>();
    final since = DateTime.tryParse('${me['member_since'] ?? ''}');
    // Under the name, as the wallet cards set it: small labels over the
    // values in one row (owner, 2026-12-18, picked B of three layouts after
    // the iPad cut the line short). The middle one, the longest, gives way.
    final tier = (me['tier'] as String?)?.trim() ?? '';
    final schemeName = (scheme?['name'] as String?)?.trim() ?? '';
    final columns = <(String, String)>[
      if (memberNumber != null && memberNumber.isNotEmpty)
        ('MEMBER', memberNumber)
      else if ((me['card_number'] as String?)?.isNotEmpty ?? false)
        ('CARD', '${me['card_number']}'),
      if (tier.isNotEmpty) ('TIER', tier) else if (schemeName.isNotEmpty) ('SCHEME', schemeName),
      if (since != null) ('SINCE', '${since.year}'),
    ];
    return AspectRatio(
      aspectRatio: 4 / 5,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final h = box.maxHeight;
          // Type is sized against a card 340 wide, the size on most phones.
          final s = w / 340;
          final qrSide = w * 0.42;
          final radius = BorderRadius.circular(22);
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: look.dark ? 0.5 : 0.08), blurRadius: 28, offset: const Offset(0, 6))],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedContainer(duration: const Duration(milliseconds: 600), color: look.background),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 600),
                    child: Image.asset(
                      look.asset,
                      key: ValueKey(look.asset),
                      fit: BoxFit.cover,
                      width: w,
                      height: h,
                      gaplessPlayback: true,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                  // A fine edge, so the card holds its shape on a band of its
                  // own colour.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(color: look.text.withValues(alpha: 0.12)),
                    ),
                  ),
                  Positioned(
                    left: w * 0.06,
                    right: w * 0.06,
                    top: h * 0.035,
                    child: Row(
                      children: [
                        Image.asset(
                          'assets/venue/crest.png',
                          width: 34 * s,
                          height: 34 * s,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                        SizedBox(width: 9 * s),
                        Expanded(
                          child: Text(
                            brand.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: base.copyWith(color: look.text, fontSize: 16 * s, fontWeight: FontWeight.w800, height: 1.1),
                          ),
                        ),
                        SizedBox(width: 8 * s),
                        Semantics(
                          label: '$points ${points == 1 ? 'point' : 'points'}',
                          excludeSemantics: true,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                'POINTS',
                                style: base.copyWith(color: look.label, fontSize: 10 * s, fontWeight: FontWeight.w700, letterSpacing: 1.4, height: 1.2),
                              ),
                              Text(
                                '$points',
                                style: base.copyWith(
                                  color: look.text,
                                  fontSize: 24 * s,
                                  fontWeight: FontWeight.w900,
                                  height: 1.1,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: (w - qrSide) / 2,
                    top: h * 0.62 - qrSide / 2,
                    width: qrSide,
                    height: qrSide,
                    child: Container(
                      padding: EdgeInsets.all(qrSide * 0.06),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(qrSide * 0.09),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 14, offset: const Offset(0, 4))],
                      ),
                      child: Semantics(
                        label: 'Your membership QR code',
                        child: QrImageView(
                          data: '${me['qr']}',
                          padding: EdgeInsets.zero,
                          backgroundColor: Colors.white,
                          errorCorrectionLevel: QrErrorCorrectLevel.M,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: w * 0.07,
                    right: w * 0.07,
                    bottom: h * 0.04,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: base.copyWith(color: look.text, fontSize: 24 * s, fontWeight: FontWeight.w800, height: 1.15),
                        ),
                        SizedBox(height: 5 * s),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final (i, (label, value)) in columns.indexed) ...[
                              if (i > 0) SizedBox(width: 14 * s),
                              Flexible(
                                // The tier or scheme may be long; the number
                                // and the year never are.
                                flex: label == 'TIER' || label == 'SCHEME' ? 1 : 0,
                                fit: FlexFit.loose,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      label,
                                      maxLines: 1,
                                      style: base.copyWith(color: look.label, fontSize: 8.5 * s, fontWeight: FontWeight.w700, letterSpacing: 1.1, height: 1.2),
                                    ),
                                    SizedBox(height: 2 * s),
                                    Text(
                                      value,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: base.copyWith(color: look.text, fontSize: 12.5 * s, fontWeight: FontWeight.w700, height: 1.2),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const Spacer(),
                            SizedBox(width: 8 * s),
                            // Contactless: the card can be held to the bar's reader as well as
                            // scanned (owner, 2026-12-17), only on a device with NFC
                            // (owner, 2026-12-18: not on an iPad).
                            FutureBuilder<bool>(
                              future: DeviceTap.can(),
                              builder: (context, nfc) => nfc.data == true
                                  ? _TapIcon(
                                      memberNumber: memberNumber ?? '',
                                      child: Padding(
                                        padding: EdgeInsets.only(right: 6 * s),
                                        child: Icon(Icons.contactless, size: 16 * s, color: look.label.withValues(alpha: 0.85)),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            Icon(Icons.flip_camera_android, size: 15 * s, color: look.label.withValues(alpha: 0.85)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The back: what the points are worth, how far to the next thing, and the
/// number written so somebody can read it down a telephone.
/// The contactless icon, tappable (owner, 2026-12-18: "Tap to open the NFC
/// there"). On an iPhone it opens Apple Wallet at this card, which is what the
/// bar's reader reads; a card not yet in Wallet gets a note to add it first.
/// On Android it says how to tap. Its own tap, so the card does not flip.
class _TapIcon extends StatelessWidget {
  const _TapIcon({required this.memberNumber, required this.child});

  final String memberNumber;
  final Widget child;

  Future<void> _tap(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final iPhone = defaultTargetPlatform == TargetPlatform.iOS;
    if (iPhone && await AppleWallet.open(memberNumber)) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(iPhone
            ? 'Add your card to Apple Wallet (below the card), then tap here to open it and hold your iPhone near the reader.'
            : 'Hold the back of your phone near the reader at the bar.'),
      ));
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Contactless card: open it to hold near the reader',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _tap(context),
          child: child,
        ),
      );
}

class _Back extends StatelessWidget {
  const _Back({required this.brand, required this.me, this.look});

  final Brand brand;
  final Map<String, dynamic> me;
  final PosterLook? look;

  /// The card number in fours. A long run of digits read aloud goes wrong at
  /// about the sixth one; in groups it does not.
  static String _grouped(String value) {
    final digits = value.replaceAll(RegExp(r'\s'), '');
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i += 1) {
      if (i > 0 && i % 4 == 0) out.write(' ');
      out.write(digits[i]);
    }
    return out.toString();
  }

  @override
  Widget build(BuildContext context) {
    final on = look?.text ?? Brand.onColour(brand.primary);
    // The small words: the phase's label colour on the poster card.
    final label = look?.label;
    final theme = Theme.of(context);
    final points = (me['points'] as num?)?.toInt() ?? 0;
    final worth = (me['points_value_minor'] as num?)?.toInt() ?? 0;
    final minRedeem = brand.minRedeem;
    final number = (me['card_number'] as String?) ?? '';
    final memberNumber = me['member_number'] as String?;
    final scheme = (me['scheme'] as Map?)?.cast<String, dynamic>();
    final short = minRedeem > points ? minRedeem - points : 0;

    return _Face(
      brand: brand,
      look: look,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your card', style: theme.textTheme.titleLarge?.copyWith(color: on, fontWeight: FontWeight.w800)),
          const SizedBox(height: 18),
          if (number.isNotEmpty) ...[
            Text('Card number', style: theme.textTheme.bodySmall?.copyWith(color: label ?? on.withValues(alpha: 0.75))),
            SelectableText(
              _grouped(number),
              style: theme.textTheme.titleMedium?.copyWith(
                color: on,
                letterSpacing: 2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (memberNumber != null && memberNumber.isNotEmpty)
            _BackRow(on: on, labelColour: label, label: 'Member number', value: memberNumber),
          if (scheme?['name'] != null)
            _BackRow(on: on, labelColour: label, label: 'Scheme', value: '${scheme!['name']}'),
          if ((scheme?['summary'] as String?)?.isNotEmpty ?? false)
            _BackRow(on: on, labelColour: label, label: 'Your rewards', value: '${scheme!['summary']}'),
          _BackRow(on: on, labelColour: label, label: 'Points', value: '$points'),
          _BackRow(on: on, labelColour: label, label: 'Worth', value: money(worth)),
          if (minRedeem > 0)
            _BackRow(
              on: on,
              labelColour: label,
              label: 'Spend from',
              value: '$minRedeem point${minRedeem == 1 ? '' : 's'}',
            ),
          if (short > 0) ...[
            const SizedBox(height: 14),
            /*
             * The one genuinely useful sentence on this side. "You have 340
             * points" means nothing to most people; "60 more and you can spend
             * them" is the thing that brings somebody back on a Tuesday.
             */
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: on.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$short more point${short == 1 ? '' : 's'} and you can start spending them.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: on),
              ),
            ),
          ] else if (minRedeem > 0) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: on.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'You have enough to spend. Just say so at the till.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: on),
              ),
            ),
          ],
          const Spacer(),
          if (me['member_since'] != null)
            Center(
              child: Text(
                'Member since ${when(me['member_since'], time: false)}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: label ?? on.withValues(alpha: 0.75)),
              ),
            ),
          const SizedBox(height: 10),
          _Hint(on: on, icon: Icons.flip_camera_android, text: 'Tap to go back to your code'),
        ],
      ),
    );
  }
}

/// Add to Apple Wallet under the card on an iPhone that has Wallet, and Add
/// to Google Wallet on Android, iPhone and iPad (where the club issues it).
///
/// Nothing at all anywhere else: no gap, no disabled button. The pass carries
/// the same code as the card above, and once added it is on the lock screen
/// at the till and on a paired Apple Watch without opening the app.
class _AddToWallet extends ConsumerStatefulWidget {
  const _AddToWallet({this.maxWidth = 440});

  /// The card's own width, so the button lines up under it.
  final double maxWidth;

  @override
  ConsumerState<_AddToWallet> createState() => _AddToWalletState();
}

class _AddToWalletState extends ConsumerState<_AddToWallet> with WidgetsBindingObserver {
  // Google's button, when the club's server can issue the card: Android,
  // iPhone and iPad.
  late final bool _google = GoogleWallet.available && (ref.read(brandProvider).value?.googleWallet ?? false);
  // Apple Wallet: iPhone only (asked of PassKit).
  late final bool _ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  late final Future<bool> _available = _ios ? AppleWallet.available() : Future.value(false);
  var _busy = false;

  /// The card is in Apple Wallet already: "Wallet added", and no button to
  /// add it again (owner, 2026-10-23). Asked of Wallet itself, so a card taken
  /// out of Wallet brings the button back.
  var _inWallet = false;

  String get _key => '${ref.read(meProvider).value?['member_number'] ?? ''}';

  /// Google Wallet, as the club's server knows it from Google's own save and
  /// delete callbacks (owner, 2026-11-20: "once walletpass is added ... show
  /// that wallet added like Apple"), and the Google account linked for it.
  bool _googleSaved = false;
  bool _googleLinked = false;
  String? _googleEmail;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_ios) {
      AppleWallet.contains(_key).then((there) {
        if (mounted && there) setState(() => _inWallet = true);
      });
    }
    if (_google) unawaited(_googleStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Google Wallet: Google tells the club within seconds, so ask
  /// now and again shortly after.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_google) return;
    unawaited(_googleStatus());
    for (final s in const [3, 8]) {
      Future.delayed(Duration(seconds: s), () {
        if (mounted && !_googleSaved) unawaited(_googleStatus());
      });
    }
  }

  Future<void> _googleStatus() async {
    try {
      final st = await ref.read(apiProvider).googleWalletStatus();
      if (!mounted) return;
      setState(() {
        _googleSaved = st.saved ?? false;
        _googleLinked = st.linked ?? false;
        _googleEmail = st.email;
      });
    } catch (_) {
      // Unknown: the button stays, as before.
    }
  }

  /// A Google account first (owner, 2026-11-20: "must be Google Account
  /// linked in order to use Add to Google Wallet"): Google's own sign-in
  /// sheet where the app has it. Where it has not (an iPhone or iPad without
  /// the club's iOS Google client), Google Wallet's save page asks for the
  /// account itself, and the save links it. False when the member cancelled.
  Future<bool> _linkGoogle({bool again = false}) async {
    if (_googleLinked && !again) return true;
    if (!NativeAuth.google) return true;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final idToken = await NativeAuth.googleIdToken();
      if (idToken == null) return false;
      final email = await ref.read(apiProvider).linkGoogle(idToken);
      if (mounted) {
        setState(() {
          _googleLinked = true;
          _googleEmail = email;
        });
      }
      return true;
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Your Google account could not be linked. Please try again.')));
    }
    return false;
  }

  /// The server signs the card at Google, Google Wallet saves it.
  Future<void> _addGoogle() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (!await _linkGoogle()) return;
      final link = await ref.read(apiProvider).googleWalletLink();
      final opened = await launchUrl(link, mode: LaunchMode.externalApplication);
      if (!opened) {
        messenger.showSnackBar(const SnackBar(content: Text('Google Wallet could not be opened on this phone.')));
      }
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Your card could not be added to Google Wallet.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final pass = await ref.read(apiProvider).applePass();
      final outcome = await AppleWallet.add(pass, key: _key.isEmpty ? null : _key);
      if (outcome == WalletOutcome.added) {
        messenger.showSnackBar(const SnackBar(content: Text('Your card is in Apple Wallet.')));
      }
      if (outcome != WalletOutcome.cancelled && mounted) setState(() => _inWallet = true);
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on PlatformException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message ?? 'Your card could not be added to Apple Wallet.')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Your card could not be added to Apple Wallet.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _googleButton() {
    final theme = Theme.of(context);
    final on = theme.colorScheme.onSurface;
    if (_googleSaved) {
      // In Google Wallet: said once, with the way to it, as Apple's.
      return Column(mainAxisSize: MainAxisSize.min, children: [
        Semantics(
          label: 'Added to Google Wallet.',
          excludeSemantics: true,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.check_circle_rounded, size: 20, color: on.withValues(alpha: 0.85)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Added to Google Wallet',
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: on.withValues(alpha: 0.85)),
              ),
            ),
          ]),
        ),
        TextButton(
          onPressed: () => launchUrl(Uri.parse('https://wallet.google.com/'), mode: LaunchMode.externalApplication),
          child: const Text('Open Google Wallet'),
        ),
      ]);
    }
    final note = !NativeAuth.google
        ? null
        : _googleLinked
            ? (_googleEmail == null ? 'Your Google account is linked.' : 'Saves to $_googleEmail')
            : 'You will link your Google account first.';
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Stack(
        alignment: Alignment.center,
        children: [
          GoogleWalletButton(onPressed: _busy ? null : _addGoogle),
          if (_busy)
            const IgnorePointer(
              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator.adaptive(strokeWidth: 2.5)),
            ),
        ],
      ),
      if (note != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(
              child: Text(note, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
            if (_googleLinked)
              TextButton(
                onPressed: _busy ? null : () => _linkGoogle(again: true),
                child: const Text('Change'),
              ),
          ]),
        ),
    ]);
  }

  Widget _boxed(Widget child) => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: widget.maxWidth), child: child)),
      );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _available,
      builder: (context, snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        final apple = snap.data == true;
        final theme = Theme.of(context);
        final parts = <Widget>[];
        if (apple && _inWallet) {
          final on = theme.colorScheme.onSurface;
          parts.add(Semantics(
            label: 'Wallet added. Your card is in Apple Wallet.',
            excludeSemantics: true,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.check_circle_rounded, size: 20, color: on.withValues(alpha: 0.85)),
                const SizedBox(width: 8),
                Text(
                  'Wallet added',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: on.withValues(alpha: 0.85)),
                ),
              ],
            ),
          ));
        } else if (apple) {
          parts.add(Stack(
            alignment: Alignment.center,
            children: [
              AppleWalletButton(onPressed: _add, radius: 16),
              if (_busy && !_google)
                const IgnorePointer(
                  child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator.adaptive(strokeWidth: 2.5)),
                ),
            ],
          ));
        }
        if (_google) {
          if (parts.isNotEmpty) parts.add(const SizedBox(height: 12));
          parts.add(_googleButton());
        }
        // An iPad (or an iPhone where Wallet is switched off) cannot take an
        // Apple pass and the club offers no Google one: say so where the
        // button would be, rather than nothing (owner, 2026-10-25).
        if (parts.isEmpty && _ios) {
          final iPad = MediaQuery.sizeOf(context).shortestSide >= 600;
          return _boxed(Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.info_outline, size: 20, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  iPad
                      ? 'Apple Wallet is not available on iPad. Open this app on your iPhone to add your card.'
                      : 'Apple Wallet is not available on this iPhone, so your card cannot be added to it.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ));
        }
        if (parts.isEmpty) return const SizedBox.shrink();
        return _boxed(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: parts));
      },
    );
  }
}

class _BackRow extends StatelessWidget {
  const _BackRow({required this.on, required this.label, required this.value, this.labelColour});

  final Color on;
  final String label;
  final String value;

  /// The label's own colour (the poster card's), else [on] a little faded.
  final Color? labelColour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: labelColour ?? on.withValues(alpha: 0.8))),
          const SizedBox(width: 12),
          // Flexible, because a scheme's rewards are a sentence, not a number.
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.titleMedium?.copyWith(color: on, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.on, required this.icon, required this.text});

  final Color on;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(icon, size: 15, color: on.withValues(alpha: 0.7)),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: on.withValues(alpha: 0.7)),
        ),
      ),
    ],
  );
}

class _Facts extends StatelessWidget {
  const _Facts({required this.brand, required this.me, this.tiles = false});

  final Brand brand;
  final Map<String, dynamic> me;

  /// The visits are already on a tile beside it (_Summary).
  final bool tiles;

  @override
  Widget build(BuildContext context) {
    final membership = (me['membership'] as Map?) ?? const {};
    final expiry = membership['expiry'] ?? me['membership_expiry'];
    final expired = membership['expired'] == true;
    final rows = <(IconData, String, String)>[
      if (!tiles) (Icons.event_repeat, 'Visits', '${me['visits'] ?? 0}'),
      if (me['last_visit'] != null) (Icons.history, 'Last visit', when(me['last_visit'], time: false)),
      if (me['member_since'] != null) (Icons.card_membership, 'Member since', when(me['member_since'], time: false)),
      if (expiry != null)
        (expired ? Icons.event_busy : Icons.event_available, expired ? 'Membership ran out' : 'Membership until', when(expiry, time: false)),
      if (brand.minRedeem > 0) (Icons.redeem, 'Spend points from', '${brand.minRedeem} point${brand.minRedeem == 1 ? '' : 's'}'),
    ];
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final ink = theme.colorScheme.onSurface;
    // The venue's text colour on a shade of the venue's background, and the
    // venue's icon colour: every one of these three is the venue's to set.
    // Read from the theme, so a venue app in the device's dark mode has them
    // in its dark shades.
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHigh,
      child: Column(
        children: [
          for (final (icon, label, value) in rows)
            ListTile(
              dense: true,
              leading: Icon(icon, color: theme.iconTheme.color),
              title: Text(label, style: text.bodyLarge?.copyWith(color: ink)),
              trailing: Text(
                value,
                style: text.bodyLarge?.copyWith(color: ink, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }
}

/// The member's own summary beside the card on an iPad: a greeting, and their
/// numbers as tiles big enough to read across a table.
class _Summary extends StatelessWidget {
  const _Summary({required this.brand, required this.me});

  final Brand brand;
  final Map<String, dynamic> me;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hour = DateTime.now().hour;
    final hello = hour < 12 ? 'Good morning' : (hour < 18 ? 'Good afternoon' : 'Good evening');
    final first = ((me['name'] as String?) ?? '').trim().split(RegExp(r'\s+')).first;
    final tiles = <(IconData, String, String)>[
      (Icons.stars_rounded, 'Points', '${(me['points'] as num?)?.toInt() ?? 0}'),
      (Icons.event_repeat, 'Visits', '${me['visits'] ?? 0}'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(first.isEmpty ? hello : '$hello, $first', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(brand.welcome.isEmpty ? brand.name : brand.welcome,
            style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, box) {
            final w = (box.maxWidth - 14) / 2;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final (icon, label, value) in tiles)
                  SizedBox(
                    width: w,
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, color: theme.iconTheme.color, size: 26),
                          const SizedBox(height: 12),
                          Text(value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 2),
                          Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
