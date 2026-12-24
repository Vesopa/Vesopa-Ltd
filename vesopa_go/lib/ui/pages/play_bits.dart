// What the parts of Vesopa Play share: its colours, its card, heading, rows and
// slider, and artwork as Spotify and Apple ask for it.
//
// Spotify's design guidelines: the official logo (assets/play), artwork whole,
// with small rounded corners and nothing on top, and a link back to Spotify on
// every song. Apple Music: Apple's own icon, the name in full.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../theme.dart';
import '../tv.dart' show GoDevice;
import 'package:vesopa_go/l10n/tr.dart';

List<Map<String, dynamic>> playList(Object? v) => [for (final x in (v as List?) ?? const []) if (x is Map) Map<String, dynamic>.from(x)];

String playClock(int ms) {
  final s = (ms / 1000).floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

void playSay(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

/// Vesopa Play's own shades of Go's colours: read from across a bar, so every
/// word is 4.5:1 or better on its ground, in Day and in Night.
extension PlayColours on BuildContext {
  /// The accent as words or an icon. Day darkens it further than [GoColours.goLimeInk],
  /// which is 3.96:1 for lime.
  Color get playInk => goDark ? Tp.lime : Color.lerp(Tp.limeDeep, Colors.black, 0.26)!;

  /// Second words: the artist, what a screen shows.
  Color get playQuiet => goDark ? const Color(0xFFB4B5AC) : const Color(0xFF555A4A);
  Color get playLine => goDark ? Tp.inkLine : const Color(0xFFDDE1CF);

  /// A quiet ground inside a card: the service switch, the phone's speaker row.
  Color get playWell => goDark ? Tp.inkRaised : const Color(0xFFEBEEDF);

  /// How much larger than usual the person reads (1 is usual).
  double get playText => MediaQuery.textScalerOf(this).scale(16) / 16;
}

/// Vesopa Play's letters are written in a phone's sizes. On a tablet they were
/// far larger than the rest of Go (owner, 2026-12-24: "in iPad there are
/// problems with the fonts. It's too big"), so there they are drawn smaller,
/// the person's own text size still on top. What is touched keeps its size, and
/// a TV, read from across the room, keeps the large letters.
class PlaySized extends StatelessWidget {
  const PlaySized({super.key, required this.child});
  final Widget child;

  static const _tablet = 0.8;

  @override
  Widget build(BuildContext context) {
    final now = MediaQuery.textScalerOf(context);
    if (now is _Smaller || GoDevice.isTv || MediaQuery.sizeOf(context).shortestSide < 600) return child;
    return MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: _Smaller(now, _tablet)), child: child);
  }
}

class _Smaller extends TextScaler {
  const _Smaller(this.own, this.by);
  final TextScaler own;
  final double by;

  @override
  double scale(double fontSize) => own.scale(fontSize) * by;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => own.textScaleFactor * by;

  @override
  bool operator ==(Object other) => other is _Smaller && other.own == own && other.by == by;

  @override
  int get hashCode => Object.hash(own, by);
}

/// A sheet of Vesopa Play's, in its letters: a sheet is not inside the page.
Future<T?> playSheet<T>({required BuildContext context, required WidgetBuilder builder, bool showDragHandle = false, bool isScrollControlled = false, bool useSafeArea = false, BoxConstraints? constraints, Color? backgroundColor}) => showModalBottomSheet<T>(
      context: context,
      showDragHandle: showDragHandle,
      isScrollControlled: isScrollControlled,
      useSafeArea: useSafeArea,
      constraints: constraints,
      backgroundColor: backgroundColor,
      builder: (_) => PlaySized(child: Builder(builder: builder)),
    );

/// Artwork with rounded corners: a soft tile with a note while it loads or
/// when there is none, never an empty gap or a broken-image icon.
Widget playArt(String? url, double size, {bool loading = false, double? corner, String? label}) {
  final radius = BorderRadius.circular(corner ?? (size > 120 ? 14 : 6));
  Widget tile(Widget child) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(borderRadius: radius, color: const Color(0x1F9A9B93)),
        alignment: Alignment.center,
        child: child,
      );
  final note = tile(Icon(Icons.music_note_rounded, size: size * 0.4, color: Tp.muted));
  final img = url == null || url.isEmpty
      ? note
      : ClipRRect(
          borderRadius: radius,
          child: Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => note,
            loadingBuilder: (_, child, p) => p == null ? child : tile(SizedBox(width: size * 0.25, height: size * 0.25, child: const CircularProgressIndicator(strokeWidth: 2))),
          ),
        );
  final art = Semantics(image: label != null, label: label, excludeSemantics: true, child: img);
  if (!loading) return art;
  return Stack(alignment: Alignment.center, children: [
    art,
    Container(width: size, height: size, decoration: BoxDecoration(borderRadius: radius, color: const Color(0x88000000))),
    SizedBox(width: size * 0.3, height: size * 0.3, child: const CircularProgressIndicator(color: Colors.white, strokeWidth: 3)),
  ]);
}

Widget spotifyLogo(BuildContext context, {double height = 26}) => spotifyMark(context.goDark ? 'logo-white' : 'logo-black', height: height, label: tr('Spotify'));

/// Spotify's own file, in its own colour. The colour is given here too: the
/// files keep it in a style sheet, which flutter_svg leaves out, so the white
/// and the green ones came out black on black.
Widget spotifyMark(String file, {required double height, String? label}) => SvgPicture.asset(
      'assets/play/spotify-$file.svg',
      height: height,
      semanticsLabel: label,
      excludeFromSemantics: label == null,
      colorFilter: ColorFilter.mode(file.endsWith('white') ? Colors.white : file.endsWith('green') ? const Color(0xFF1ED760) : Colors.black, BlendMode.srcIn),
    );

/// A white (or, at night, near-black) card with a hairline.
class PlayCard extends StatelessWidget {
  const PlayCard({super.key, required this.child, this.padding = EdgeInsets.zero});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: context.goCard,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: BorderSide(color: context.playLine)),
        child: SizedBox(width: double.infinity, child: Padding(padding: padding, child: child)),
      );
}

/// A part's name, and what can be done with all of it.
class PlayHead extends StatelessWidget {
  const PlayHead(this.text, {super.key, this.action, this.icon, this.onAction});
  final String text;
  final String? action;
  final IconData? icon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(text, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.2)))),
          if (action != null)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: context.playInk,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.only(left: 8),
                textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              onPressed: onAction,
              child: Row(mainAxisSize: MainAxisSize.min, children: [if (icon != null) ...[Icon(icon, size: 22), const SizedBox(width: 6)], Text(action!)]),
            ),
        ]),
      );
}

/// A speaker, or anything else in a list: a picture, its name, a word about it,
/// and at the end what a tap does.
class PlayRow extends StatelessWidget {
  const PlayRow({super.key, required this.icon, required this.title, this.about, this.trailing, this.onTap, this.lit = false, this.star = false});
  final IconData icon;
  final String title;
  final String? about;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Its icon in the accent: this one is playing.
  final bool lit;
  final bool star;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // Large letters on a narrow page: what a tap does goes underneath.
        final under = trailing != null && box.maxWidth < 300 * context.playText;
        return Semantics(
          container: true,
          button: onTap != null,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(children: [
                  Icon(icon, size: 26, color: lit ? context.playInk : context.playQuiet),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                        if (star) ...[const SizedBox(width: 6), Icon(Icons.star_rounded, size: 18, color: context.playInk, semanticLabel: tr('Favourite'))],
                      ]),
                      if (about != null) Text(about!, style: TextStyle(fontSize: 15, color: context.playQuiet)),
                      if (under) Padding(padding: const EdgeInsets.only(top: 6), child: trailing),
                    ]),
                  ),
                  if (trailing != null && !under) ...[const SizedBox(width: 12), trailing!],
                ]),
              ),
            ),
          ),
        );
      });
}

/// Rows with a hairline between them.
List<Widget> playRows(BuildContext context, List<Widget> rows) => [
      for (final (i, r) in rows.indexed) ...[if (i > 0) Divider(height: 1, thickness: 1, color: context.playLine), r],
    ];

/// A line to drag: the place in the song, or how loud. A remote's left and
/// right move it, and up and down go on to the next thing (a plain [Slider]
/// takes all four).
class PlaySlider extends StatelessWidget {
  const PlaySlider({super.key, required this.label, required this.words, required this.value, required this.max, required this.onChanged, this.onChangeEnd, this.thick = false});
  final String label;
  final bool thick;

  /// The value as a screen reader says it.
  final String Function(double v) words;
  final double value;
  final double max;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          label: label,
          child: SizedBox(
            height: 48,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(navigationMode: NavigationMode.directional),
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: thick ? 12 : 6,
                  padding: EdgeInsets.zero,
                  activeTrackColor: Tp.lime,
                  inactiveTrackColor: context.goDark ? const Color(0xFF44443F) : context.playLine,
                  thumbColor: context.goDark ? Colors.white : context.playInk,
                  overlayColor: Tp.lime.withValues(alpha: 0.2),
                  thumbShape: RoundSliderThumbShape(enabledThumbRadius: thick ? 13 : 9, disabledThumbRadius: thick ? 10 : 7, elevation: 0, pressedElevation: 0),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
                ),
                child: Slider(value: value.clamp(0, max).toDouble(), max: max, onChanged: onChanged, onChangeEnd: onChangeEnd, semanticFormatterCallback: words),
              ),
            ),
          ),
        ),
      );
}

/// The heart on the playing song: liked in the venue's Spotify library.
class LikeButton extends ConsumerStatefulWidget {
  const LikeButton({super.key, required this.id, this.size = 24});
  final String id;
  final double size;
  @override
  ConsumerState<LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends ConsumerState<LikeButton> {
  bool? _saved;
  String? _for;

  Future<void> _check() async {
    _for = widget.id;
    try {
      final r = await ref.read(apiProvider).getJson('/till/play/spotify/saved?ids=${widget.id}');
      if (mounted && _for == widget.id) setState(() => _saved = (r['saved'] as Map?)?[widget.id] == true);
    } on TapApiError catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_for != widget.id) {
      _saved = null;
      _check();
    }
    return IconButton(
      tooltip: _saved == true ? tr('Remove from Liked Songs') : tr('Add to Liked Songs'),
      iconSize: widget.size,
      icon: Icon(_saved == true ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _saved == true ? context.playInk : null),
      onPressed: _saved == null
          ? null
          : () async {
              final want = !_saved!;
              setState(() => _saved = want);
              try {
                await ref.read(apiProvider).put('/till/play/spotify/${want ? 'save' : 'unsave'}', {'id': widget.id});
              } on TapApiError catch (e) {
                if (mounted) {
                  setState(() => _saved = !want);
                  playSay(this.context, e.status == 403 ? tr('Connect Spotify again once to allow adding to the library.') : e.message);
                }
              }
            },
    );
  }
}
