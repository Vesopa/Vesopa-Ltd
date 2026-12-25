// The now-playing bubble (owner, 2026-12-20): a small box with the cover that
// stays out of the way of selling and can be dragged anywhere (its place is
// remembered); tap it for a compact pill, the arrow for a centre card with
// every control. [PlayTopBarButton] is the same in the top bar.
//
// The cover is shown whole, with 4 px corners and nothing on it, and Spotify's
// icon stands beside it (owner, 2026-12-25; Spotify's design guidelines). It
// was cut into a circle, with no Spotify mark.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../play/play_notice.dart';
import '../../play/play_state.dart';
import '../../play/play_trouble.dart';
import '../theme.dart';
import 'play_bits.dart';
import 'play_controls.dart';
import 'play_library.dart';
import 'play_page.dart';
import 'play_speakers.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Where the bubble sits (fractions of the screen) and whether it is open.
final _bubblePos = ValueNotifier<Offset?>(null);
// Wide bar by default (owner, 2026-12-20: "I loved the expanded width view").
final _bubbleOpen = ValueNotifier<bool>(true);

const _bubbleWidth = 98.0;

/// A song's cover with Spotify's icon beside it: 22 px, with half of that
/// clear round it, as Spotify asks.
class SpotifyCover extends StatelessWidget {
  const SpotifyCover({required this.url, required this.size, super.key});
  final String? url;
  final double size;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        playArt(url, size, corner: 4),
        const SizedBox(width: 11),
        spotifyMark(context.goDark ? 'icon-white' : 'icon-black', height: 22, label: tr('Spotify')),
      ]);
}

class PlayOverlay extends StatefulWidget {
  const PlayOverlay({required this.child, required this.navigator, super.key});
  final Widget child;
  final GlobalKey<NavigatorState> navigator;
  @override
  State<PlayOverlay> createState() => _PlayOverlayState();
}

class _PlayOverlayState extends State<PlayOverlay> {
  static const _key = 'play.bubble.pos';
  static const _openKey = 'play.bubble.open';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_key);
      if (v != null && v.contains(',')) {
        final parts = v.split(',');
        _bubblePos.value = Offset(double.tryParse(parts[0]) ?? 0.5, double.tryParse(parts[1]) ?? 0.88);
      }
      final open = p.getBool(_openKey);
      if (open != null) _bubbleOpen.value = open;
    });
    _bubbleOpen.addListener(_saveOpen);
  }

  void _saveOpen() => SharedPreferences.getInstance().then((p) => p.setBool(_openKey, _bubbleOpen.value));

  @override
  void dispose() {
    _bubbleOpen.removeListener(_saveOpen);
    super.dispose();
  }

  void _save(Offset f) => SharedPreferences.getInstance().then((p) => p.setString(_key, '${f.dx.toStringAsFixed(3)},${f.dy.toStringAsFixed(3)}'));

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Stack(children: [
      widget.child,
      // Android's "Vesopa Play" media notification follows what plays.
      Consumer(builder: (context, ref, _) {
        PlayNotice.follow(ref);
        return const SizedBox.shrink();
      }),
      ValueListenableBuilder<bool>(
        valueListenable: playPageOpen,
        builder: (context, onPage, _) => onPage
            ? const SizedBox.shrink()
            : ValueListenableBuilder<Offset?>(
                valueListenable: _bubblePos,
                builder: (context, pos, _) => ValueListenableBuilder<bool>(
                  valueListenable: _bubbleOpen,
                  builder: (context, open, _) {
                    final size = mq.size;
                    // The wide bar fits the screen, up to 620 wide.
                    final w = open ? (size.width - 24).clamp(0, 620).toDouble() : _bubbleWidth;
                    const h = 64.0;
                    // First place: centred, just above the bottom buttons.
                    final f = pos ?? Offset(open ? 0.5 : 0.97, ((size.height - 150 - h) / (size.height - h)).clamp(0.0, 1.0));
                    final left = ((size.width - w) * f.dx).clamp(8.0, size.width - w - 8.0);
                    final top = ((size.height - h) * f.dy).clamp(mq.padding.top + 8.0, size.height - h - mq.padding.bottom - 8.0);
                    return Positioned(
                      left: left,
                      top: top,
                      width: w,
                      child: GestureDetector(
                        onPanUpdate: (d) {
                          final nl = ((left + d.delta.dx) / (size.width - w)).clamp(0.0, 1.0);
                          final nt = ((top + d.delta.dy) / (size.height - h)).clamp(0.0, 1.0);
                          _bubblePos.value = Offset(nl, nt);
                        },
                        onPanEnd: (_) { if (_bubblePos.value != null) _save(_bubblePos.value!); },
                        child: _NowBubble(open: open, onOpenPage: () => widget.navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const PlayPage()))),
                      ),
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}

class _NowBubble extends ConsumerWidget {
  const _NowBubble({required this.open, required this.onOpenPage});
  final bool open;
  final VoidCallback onOpenPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playNowProvider);
    final item = now.item;
    if (!now.connected || item == null || (!now.playing && !open)) return const SizedBox.shrink();
    final n = ref.read(playNowProvider.notifier);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final art = item['image'] as String?;
    if (!open) {
      // The bubble: the cover and Spotify's icon, a lime edge. Tap to open.
      return Semantics(
        button: true,
        label: tr('Now playing: {0}', [item['name']]),
        child: GestureDetector(
          onTap: () => _bubbleOpen.value = true,
          child: Container(
            height: 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: dark ? Tp.inkRaised : Colors.white,
              border: Border.all(color: Tp.brandLime, width: 3),
              boxShadow: const [BoxShadow(blurRadius: 10, color: Color(0x55000000))],
            ),
            child: SpotifyCover(url: art, size: 46),
          ),
        ),
      );
    }
    // The pill: compact, collapse to the bubble, or the arrow for the full card.
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      color: dark ? Tp.inkRaised : Colors.white,
      child: SizedBox(
        height: 64,
        child: Row(children: [
          const SizedBox(width: 9),
          GestureDetector(onTap: () => _bubbleOpen.value = false, child: SpotifyCover(url: art, size: 46)),
          const SizedBox(width: 11),
          Expanded(
            child: GestureDetector(
              onTap: () => showPlayCard(context, onOpenPage),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${item['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text([((item['artists'] as List?) ?? const []).join(', '), if (now.device != null) 'on ${now.device!['name']}'].join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Tp.muted, fontSize: 12)),
              ]),
            ),
          ),
          IconButton(visualDensity: VisualDensity.compact, onPressed: () => n.toggle(), icon: Icon(now.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
          IconButton(visualDensity: VisualDensity.compact, onPressed: () => n.next(), icon: const Icon(Icons.skip_next_rounded)),
          IconButton(visualDensity: VisualDensity.compact, tooltip: tr('All controls'), onPressed: () => showPlayCard(context, onOpenPage), icon: const Icon(Icons.open_in_full_rounded)),
          // On a phone the song needs the room: tapping the cover makes it small.
          if (MediaQuery.sizeOf(context).width >= 480)
            IconButton(visualDensity: VisualDensity.compact, tooltip: tr('Make small'), onPressed: () => _bubbleOpen.value = false, icon: const Icon(Icons.close_fullscreen_rounded)),
          const SizedBox(width: 4),
        ]),
      ),
    );
  }
}

/// The centre card with every control: art, song, slider, back / play /
/// next, volume, the speaker, Library, Search and the heart.
Future<void> showPlayCard(BuildContext context, VoidCallback onOpenPage) => showDialog<void>(
      context: context,
      builder: (_) => _PlayCard(onOpenPage: onOpenPage),
    );

class _PlayCard extends ConsumerStatefulWidget {
  const _PlayCard({required this.onOpenPage});
  final VoidCallback onOpenPage;
  @override
  ConsumerState<_PlayCard> createState() => _PlayCardState();
}

class _PlayCardState extends ConsumerState<_PlayCard> {
  Timer? _tick;
  double? _drag;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } on TapApiError catch (e) {
      if (mounted) playSay(context, playWords(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(playNowProvider);
    final n = ref.read(playNowProvider.notifier);
    final item = now.item;
    final dur = now.durationMs;
    final pos = _drag?.round() ?? now.positionAt(DateTime.now());
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              spotifyLogo(context, height: 22),
              const Spacer(),
              IconButton(tooltip: tr('Close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
            if (item != null) ...[
              playArt(item['image'] as String?, 220),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${item['name']}', style: Theme.of(context).textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(((item['artists'] as List?) ?? const []).join(', '), style: const TextStyle(color: Tp.muted)),
                ])),
                if (item['id'] != null) LikeButton(id: '${item['id']}'),
              ]),
              if (item['link'] != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => launchUrl(Uri.parse(item['link'] as String), mode: LaunchMode.externalApplication),
                    child: Text(tr('PLAY ON SPOTIFY')),
                  ),
                ),
              if (dur > 0) ...[
                Slider(
                  value: pos.clamp(0, dur).toDouble(),
                  max: dur.toDouble(),
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) { setState(() => _drag = null); _guard(() => n.seek(v.round())); },
                ),
                Row(children: [Text(playClock(pos), style: const TextStyle(color: Tp.muted, fontSize: 12)), const Spacer(), Text(playClock(dur), style: const TextStyle(color: Tp.muted, fontSize: 12))]),
              ],
            ] else
              Padding(padding: EdgeInsets.all(24), child: Text(tr('Nothing playing.'))),
            const SizedBox(height: 8),
            PlayButtons(
              centred: true,
              playing: now.playing,
              onPlay: () => _guard(n.toggle),
              onBack: () => _guard(n.previous),
              onNext: () => _guard(n.next),
              skipWhy: item == null ? tr('Play something first.') : null,
              modeWhy: now.device == null ? tr('Choose a speaker first.') : null,
              shuffle: now.shuffle,
              onShuffle: (on) => _guard(() => n.setShuffle(on)),
              repeat: now.repeat,
              onRepeat: (to) => _guard(() => n.setRepeat(to)),
            ),
            const PlayVolume(),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
              OutlinedButton.icon(
                onPressed: () => showPlaySpeakers(context),
                icon: const Icon(Icons.speaker_group_rounded),
                label: Text(now.device == null ? tr('Choose a speaker') : '${now.device!['name']}'),
              ),
              OutlinedButton.icon(onPressed: () => showPlayLibrary(context), icon: const Icon(Icons.library_music_rounded), label: Text(tr('Library'))),
              OutlinedButton.icon(onPressed: () => showPlaySearch(context), icon: const Icon(Icons.search_rounded), label: Text(tr('Search'))),
              TextButton(onPressed: () { Navigator.pop(context); widget.onOpenPage(); }, child: Text(tr('Open Vesopa Play'))),
            ]),
          ]),
        ),
      ),
    );
  }
}


/// Vesopa Play in the top bar, before the till light (owner, 2026-12-20):
/// the cover with Spotify's icon while music plays, opening the centre card
/// with every control. A phone's bar has room for a note only, and so has a
/// pause. Shown once Spotify is connected.
class PlayTopBarButton extends ConsumerWidget {
  const PlayTopBarButton({required this.onOpenPage, super.key});
  final VoidCallback onOpenPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playNowProvider);
    if (!now.connected) return const SizedBox.shrink();
    final art = now.playing && MediaQuery.sizeOf(context).width >= 600 ? (now.item?['image'] as String?) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: now.item == null ? tr('Vesopa Play') : tr('Now playing: {0}', [now.item!['name']]),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => now.item == null ? onOpenPage() : showPlayCard(context, onOpenPage),
          child: Container(
            height: 40,
            width: art == null ? 40 : null,
            padding: EdgeInsets.only(left: art == null ? 0 : 3, right: art == null ? 0 : 9),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: now.playing ? Tp.brandLime : Colors.transparent, width: 2)),
            child: art == null ? const Icon(Icons.queue_music_rounded, size: 26) : Center(widthFactor: 1, child: SpotifyCover(url: art, size: 30)),
          ),
        ),
      ),
    );
  }
}
