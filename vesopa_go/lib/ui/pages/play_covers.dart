// The covers of Vesopa Play: recently played, favourites and playlists. Square,
// whole, 4 px corners and nothing on top of them, as Spotify asks; one tap plays.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/api.dart';
import '../../play/play_trouble.dart';
import 'play_bits.dart';
import 'package:vesopa_go/l10n/tr.dart';

class PlayCover {
  const PlayCover({required this.name, this.about = '', this.image, this.on = false, required this.play});
  final String name;

  /// The artist or the owner, for a screen reader.
  final String about;
  final String? image;

  /// It is what plays now.
  final bool on;
  final Future<void> Function() play;
}

/// One part of the covers; a tap on its name shows them all.
class PlayShelf {
  const PlayShelf({required this.name, required this.covers, this.onAll});
  final String name;
  final List<PlayCover> covers;
  final VoidCallback? onAll;
}

/// The parts side by side, each two covers deep, with the artist under each
/// name where [height] has the room.
class CoverColumns extends StatelessWidget {
  const CoverColumns({super.key, required this.shelves, required this.gap, this.height});
  final List<PlayShelf> shelves;
  final double gap;

  /// The height there is for them, where all is to be in sight at once.
  final double? height;

  /// Besides the covers: their heading; each row's name and gap.
  static const _head = 48.0, _row = 34.0 + 8;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const between = 20.0;
        final each = (box.maxWidth - gap * (shelves.length - 1)) / shelves.length;
        var across = ((each + between) / 213).round().clamp(2, 8);
        final full = (each - between * (across - 1)) / across;
        final fit = height == null ? double.infinity : (height! - _head) / 2 - _row;
        final size = math.min(full, math.max(108.0, fit));
        final artists = height != null && fit - size >= 34 * context.playText;
        across = math.max(across, ((each + 14) / (size + 14)).floor());
        // Smaller covers still reach both edges of their part.
        final apart = (each - size * across) / (across - 1) - 0.01;
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, s) in shelves.indexed) ...[
            if (i > 0) SizedBox(width: gap),
            SizedBox(
              width: each,
              child: FocusTraversalGroup(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ShelfName(s),
                  Wrap(spacing: apart, runSpacing: artists ? 18 : 8, children: [for (final c in s.covers.take(across * 2)) CoverTile(c, size: size, artist: artists)]),
                ]),
              ),
            ),
          ],
        ]);
      });
}

/// One part under another, each a row that slides sideways.
class CoverRows extends StatelessWidget {
  const CoverRows({super.key, required this.shelves, required this.size, required this.edge});
  final List<PlayShelf> shelves;
  final double size;

  /// The page's own margin: the row runs on through it.
  final double edge;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final s in shelves)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: FocusTraversalGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(padding: EdgeInsets.symmetric(horizontal: edge), child: ShelfName(s)),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: edge),
                  clipBehavior: Clip.none,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final (i, c) in s.covers.indexed) ...[if (i > 0) const SizedBox(width: 14), CoverTile(c, size: size)],
                  ]),
                ),
              ]),
            ),
          ),
      ]);
}

class ShelfName extends StatelessWidget {
  const ShelfName(this.shelf, {super.key});
  final PlayShelf shelf;

  @override
  Widget build(BuildContext context) => PlayTitle(shelf.name, onTap: shelf.onAll, hint: tr('Shows all of them'));
}

/// The name of a part of the page; with [onTap], the way to all of it.
class PlayTitle extends StatelessWidget {
  const PlayTitle(this.text, {super.key, this.onTap, this.hint, this.trailing});
  final String text;
  final VoidCallback? onTap;
  final String? hint;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final words = Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text(text, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.2, height: 1.25))),
      if (onTap != null) Icon(Icons.chevron_right_rounded, size: 26, color: context.playQuiet),
    ]);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              container: true,
              header: true,
              button: onTap != null,
              hint: onTap == null ? null : hint,
              child: onTap == null
                  ? words
                  : InkWell(borderRadius: BorderRadius.circular(8), onTap: onTap, child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48, minWidth: 48), child: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: words))),
            ),
          ),
        ),
        ?trailing,
      ]),
    );
  }
}

class CoverTile extends StatefulWidget {
  const CoverTile(this.cover, {super.key, required this.size, this.artist = false});
  final PlayCover cover;
  final double size;

  /// The artist (or the owner) on a line of its own.
  final bool artist;
  @override
  State<CoverTile> createState() => _CoverTileState();
}

class _CoverTileState extends State<CoverTile> {
  bool _starting = false, _focus = false;

  Future<void> _play() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await widget.cover.play();
    } on TapApiError catch (e) {
      if (mounted) playSay(context, playWords(e));
    } on PlatformException catch (e) {
      if (mounted) playSay(context, e.message ?? tr('Apple Music could not play that.'));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cover;
    return Semantics(
      container: true,
      button: true,
      selected: c.on,
      label: [c.name, if (c.about.isNotEmpty) c.about].join(', '),
      hint: tr('Play'),
      onTap: _play,
      excludeSemantics: true,
      child: SizedBox(
        width: widget.size,
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: _play,
          onFocusChange: (v) => setState(() => _focus = v),
          child: Stack(clipBehavior: Clip.none, children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              playArt(c.image, widget.size, corner: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 34),
                child: Row(children: [
                  if (_starting) const Padding(padding: EdgeInsets.only(right: 7), child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2.5))) else if (c.on) Padding(padding: const EdgeInsets.only(right: 5), child: PlayingBars(size: 20, colour: context.playInk)),
                  Expanded(child: Text(_starting ? tr('Starting…') : c.name, maxLines: context.playText > 1.2 ? 2 : 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w700))),
                ]),
              ),
              if (widget.artist) Text(c.about.isEmpty ? ' ' : c.about, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, height: 1.2, color: context.playQuiet)),
            ]),
            // A remote's place is drawn round the cover, never on it.
            if (_focus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional)
              Positioned(left: -6, right: -6, top: -6, bottom: -4, child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), border: Border.all(color: context.playInk, width: 3))))),
          ]),
        ),
      ),
    );
  }
}

/// While the first covers are on their way: still, quiet tiles.
class CoversComing extends StatelessWidget {
  const CoversComing({super.key, required this.size, required this.count});
  final double size;
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
        label: tr('Loading the music'),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Row(children: [for (var i = 0; i < count; i++) Padding(padding: const EdgeInsets.fromLTRB(0, 48, 20, 34), child: Container(width: size, height: size, decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), color: context.playWell)))]),
        ),
      );
}

/// Five bars that move while music plays there; still when the device asks for
/// less movement, and when it is paused.
class PlayingBars extends StatefulWidget {
  const PlayingBars({super.key, required this.size, required this.colour, this.moving = true});
  final double size;
  final Color colour;
  final bool moving;
  @override
  State<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<PlayingBars> with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  void _set() {
    final go = widget.moving && !MediaQuery.disableAnimationsOf(context);
    if (go && !_spin.isAnimating) unawaited(_spin.repeat());
    if (!go) _spin.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _set();
  }

  @override
  void didUpdateWidget(PlayingBars old) {
    super.didUpdateWidget(old);
    _set();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: RepaintBoundary(child: CustomPaint(size: Size.square(widget.size), painter: _Bars(_spin, widget.colour))));
}

class _Bars extends CustomPainter {
  _Bars(this.at, this.colour) : super(repaint: at);
  final Animation<double> at;
  final Color colour;
  static const _rest = [0.3, 0.62, 1.0, 0.62, 0.3];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = colour;
    final w = size.width / 9;
    for (var i = 0; i < 5; i++) {
      // Out and back within one turn, each bar a little after the last.
      final t = (at.value + i * 0.17) % 1;
      final swing = t < 0.5 ? t * 2 : 2 - t * 2;
      final h = size.height * 0.88 * _rest[i] * (at.value == 0 ? 1 : 0.55 + 0.45 * swing);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(w * (i * 2 + 0.5), size.height / 2), width: w, height: h), Radius.circular(w / 2)), paint);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.colour != colour;
}
