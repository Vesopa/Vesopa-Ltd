// Vesopa Play's now-playing bar on the till (owner, 2026-12-20: "same as
// Go"): a wide bar above the till's bottom keys by default, shrinks to a
// round album-art bubble, can be dragged anywhere (place and size are
// remembered), and its arrow opens a centre card with every control.
// It follows the venue's Spotify through /till/play/spotify/... .

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/play_api.dart';
import 'play_page.dart';
import 'theme.dart';
import 'package:vesopa_epos/l10n/tr.dart';

class TillPlayNow {
  const TillPlayNow({this.connected = false, this.playing = false, this.item, this.device, this.progressMs = 0, this.at, this.volume});
  final bool connected;
  final bool playing;
  final Map<String, dynamic>? item;
  final Map<String, dynamic>? device;
  final int progressMs;
  final DateTime? at;
  final int? volume;

  int get durationMs => (item?['duration_ms'] as num?)?.toInt() ?? 0;
  int positionAt(DateTime now) {
    if (!playing || at == null) return progressMs;
    final p = progressMs + now.difference(at!).inMilliseconds;
    return durationMs > 0 ? p.clamp(0, durationMs) : p;
  }
}

class TillPlayNowNotifier extends Notifier<TillPlayNow> {
  Timer? _timer;
  Timer? _volumeSend;

  @override
  TillPlayNow build() {
    final api = ref.watch(playApiProvider);
    _timer?.cancel();
    ref.onDispose(() { _timer?.cancel(); _volumeSend?.cancel(); });
    if (api.available) _timer = Timer(const Duration(seconds: 3), refresh);
    return const TillPlayNow();
  }

  PlayApi get _api => ref.read(playApiProvider);

  Future<void> refresh() async {
    _timer?.cancel();
    try {
      final p = await _api.get('/spotify/player');
      final device = p['device'] is Map ? Map<String, dynamic>.from(p['device'] as Map) : null;
      state = TillPlayNow(
        connected: true,
        playing: p['playing'] == true,
        item: p['item'] is Map ? Map<String, dynamic>.from(p['item'] as Map) : null,
        device: device,
        progressMs: (p['progress_ms'] as num?)?.toInt() ?? 0,
        at: DateTime.now(),
        volume: _volumeSend?.isActive == true ? state.volume : (device?['volume'] as num?)?.toInt(),
      );
      _timer = Timer(Duration(seconds: state.playing ? 5 : 15), refresh);
    } on PlayException catch (_) {
      state = const TillPlayNow();
      _timer = Timer(const Duration(seconds: 60), refresh);
    } catch (_) {
      _timer = Timer(const Duration(seconds: 30), refresh);
    }
  }

  Future<void> _do(String action, [Map<String, Object?> body = const {}]) async {
    await _api.action(action, body);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await refresh();
  }

  Future<void> toggle() => _do(state.playing ? 'pause' : 'play', {if (state.device != null) 'device_id': state.device!['id']});
  Future<void> next() => _do('next');
  Future<void> previous() => _do('previous');
  Future<void> seek(int ms) => _do('seek', {'position_ms': ms});
  void stepVolume(int by) {
    final v = ((state.volume ?? 50) + by).clamp(0, 100);
    state = TillPlayNow(connected: state.connected, playing: state.playing, item: state.item, device: state.device, progressMs: state.progressMs, at: state.at, volume: v);
    _volumeSend?.cancel();
    _volumeSend = Timer(const Duration(milliseconds: 300), () => _api.action('volume', {'volume': v}).catchError((Object _) => <String, dynamic>{}));
  }
}

final tillPlayNowProvider = NotifierProvider<TillPlayNowNotifier, TillPlayNow>(TillPlayNowNotifier.new);

final _pos = ValueNotifier<Offset?>(null);
final _wide = ValueNotifier<bool>(true);

String _clock(int ms) {
  final s = (ms / 1000).floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

const _smallWidth = 104.0;

/// A song's cover, whole, with 4 px corners and nothing on it, and Spotify's
/// icon beside it: 22 px with half of that clear round it (owner, 2026-12-25;
/// Spotify's design guidelines). It was cut into a circle, with no mark.
class TillSpotifyCover extends StatelessWidget {
  const TillSpotifyCover({required this.url, required this.size, super.key});
  final String? url;
  final double size;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          width: size,
          height: size,
          child: url == null
              ? const Icon(Icons.music_note)
              : ClipRRect(borderRadius: BorderRadius.circular(4), child: Image.network(url!, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.music_note))),
        ),
        const SizedBox(width: 11),
        Image.asset(Theme.of(context).brightness == Brightness.dark ? 'assets/play/spotify-icon-white.png' : 'assets/play/spotify-icon-black.png', width: 22, height: 22, semanticLabel: tr('Spotify')),
      ]);
}

/// Over every till screen: the bar or the bubble.
class TillPlayOverlay extends StatefulWidget {
  const TillPlayOverlay({required this.child, required this.navigator, super.key});
  final Widget child;
  final GlobalKey<NavigatorState> navigator;
  @override
  State<TillPlayOverlay> createState() => _TillPlayOverlayState();
}

class _TillPlayOverlayState extends State<TillPlayOverlay> {
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final v = p.getString('play.bar.pos');
      if (v != null && v.contains(',')) {
        final parts = v.split(',');
        _pos.value = Offset(double.tryParse(parts[0]) ?? 0.5, double.tryParse(parts[1]) ?? 0.86);
      }
      final w = p.getBool('play.bar.wide');
      if (w != null) _wide.value = w;
    });
    _wide.addListener(_saveWide);
  }

  @override
  void dispose() {
    _wide.removeListener(_saveWide);
    super.dispose();
  }

  void _saveWide() => SharedPreferences.getInstance().then((p) => p.setBool('play.bar.wide', _wide.value));

  void _openPage() => widget.navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const PlayPage()));

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Stack(children: [
      widget.child,
      ValueListenableBuilder<Offset?>(
        valueListenable: _pos,
        builder: (context, pos, _) => ValueListenableBuilder<bool>(
          valueListenable: _wide,
          builder: (context, wide, _) {
            final w = wide ? (size.width - 24).clamp(0, 640).toDouble() : _smallWidth;
            const h = 68.0;
            // First place: centred, just above the till's bottom keys.
            final f = pos ?? Offset(wide ? 0.5 : 0.97, ((size.height - 170 - h) / (size.height - h)).clamp(0.0, 1.0));
            final left = ((size.width - w) * f.dx).clamp(8.0, size.width - w - 8.0);
            final top = ((size.height - h) * f.dy).clamp(8.0, size.height - h - 8.0);
            return Positioned(
              left: left,
              top: top,
              width: w,
              child: GestureDetector(
                onPanUpdate: (d) => _pos.value = Offset(((left + d.delta.dx) / (size.width - w)).clamp(0.0, 1.0), ((top + d.delta.dy) / (size.height - h)).clamp(0.0, 1.0)),
                onPanEnd: (_) {
                  final v = _pos.value;
                  if (v != null) SharedPreferences.getInstance().then((p) => p.setString('play.bar.pos', '${v.dx.toStringAsFixed(3)},${v.dy.toStringAsFixed(3)}'));
                },
                child: _TillBar(wide: wide, onOpenPage: _openPage),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

class _TillBar extends ConsumerWidget {
  const _TillBar({required this.wide, required this.onOpenPage});
  final bool wide;
  final VoidCallback onOpenPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(tillPlayNowProvider);
    final item = now.item;
    if (!now.connected || item == null || !now.playing) return const SizedBox.shrink();
    final n = ref.read(tillPlayNowProvider.notifier);
    final art = item['image'] as String?;
    if (!wide) {
      return GestureDetector(
        onTap: () => _wide.value = true,
        child: Container(
          height: 66,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: Theme.of(context).colorScheme.surface,
            border: Border.all(color: Pos.brand, width: 3),
            boxShadow: const [BoxShadow(blurRadius: 10, color: Color(0x55000000))],
          ),
          child: TillSpotifyCover(url: art, size: 52),
        ),
      );
    }
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      color: Theme.of(context).colorScheme.surface,
      child: SizedBox(
        height: 68,
        child: Row(children: [
          const SizedBox(width: 10),
          GestureDetector(onTap: () => _wide.value = false, child: TillSpotifyCover(url: art, size: 50)),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: () => showTillPlayCard(context, onOpenPage),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${item['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text([((item['artists'] as List?) ?? const []).join(', '), if (now.device != null) 'on ${now.device!['name']}'].join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Pos.graphite)),
              ]),
            ),
          ),
          IconButton(iconSize: 30, onPressed: () => n.toggle(), icon: Icon(now.playing ? Icons.pause : Icons.play_arrow)),
          IconButton(iconSize: 30, onPressed: () => n.next(), icon: const Icon(Icons.skip_next)),
          IconButton(tooltip: tr('All controls'), onPressed: () => showTillPlayCard(context, onOpenPage), icon: const Icon(Icons.open_in_full)),
          IconButton(tooltip: tr('Make small'), onPressed: () => _wide.value = false, icon: const Icon(Icons.close_fullscreen)),
          const SizedBox(width: 6),
        ]),
      ),
    );
  }
}

/// The centre card with every control.
Future<void> showTillPlayCard(BuildContext context, VoidCallback onOpenPage) =>
    showDialog<void>(context: context, builder: (_) => _TillPlayCard(onOpenPage: onOpenPage));

class _TillPlayCard extends ConsumerStatefulWidget {
  const _TillPlayCard({required this.onOpenPage});
  final VoidCallback onOpenPage;
  @override
  ConsumerState<_TillPlayCard> createState() => _TillPlayCardState();
}

class _TillPlayCardState extends ConsumerState<_TillPlayCard> {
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
    } on PlayException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(tillPlayNowProvider);
    final n = ref.read(tillPlayNowProvider.notifier);
    final item = now.item;
    final dur = now.durationMs;
    final pos = _drag?.round() ?? now.positionAt(DateTime.now());
    final art = item?['image'] as String?;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Image.asset(Theme.of(context).brightness == Brightness.dark ? 'assets/play/spotify-logo-white.png' : 'assets/play/spotify-logo-black.png', height: 24, semanticLabel: tr('Spotify')),
              const Spacer(),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
            if (item != null) ...[
              if (art != null) ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(art, width: 240, height: 240, fit: BoxFit.contain)),
              const SizedBox(height: 14),
              Text('${item['name']}', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
              Text(((item['artists'] as List?) ?? const []).join(', '), style: const TextStyle(color: Pos.graphite)),
              if (item['link'] != null)
                TextButton(onPressed: () => launchUrl(Uri.parse(item['link'] as String), mode: LaunchMode.externalApplication), child: Text(tr('PLAY ON SPOTIFY'))),
              if (dur > 0) ...[
                Slider(
                  value: pos.clamp(0, dur).toDouble(),
                  max: dur.toDouble(),
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) { setState(() => _drag = null); _guard(() => n.seek(v.round())); },
                ),
                Row(children: [Text(_clock(pos)), const Spacer(), Text(_clock(dur))]),
              ],
            ],
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(iconSize: 44, onPressed: () => _guard(n.previous), icon: const Icon(Icons.skip_previous)),
              const SizedBox(width: 12),
              IconButton.filled(iconSize: 56, onPressed: () => _guard(n.toggle), icon: Icon(now.playing ? Icons.pause : Icons.play_arrow)),
              const SizedBox(width: 12),
              IconButton(iconSize: 44, onPressed: () => _guard(n.next), icon: const Icon(Icons.skip_next)),
            ]),
            if (now.device != null && now.device!['supports_volume'] != false)
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton.filledTonal(iconSize: 30, onPressed: () => n.stepVolume(-10), icon: const Icon(Icons.volume_down)),
                SizedBox(width: 70, child: Text('${now.volume ?? '–'}%', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18))),
                IconButton.filledTonal(iconSize: 30, onPressed: () => n.stepVolume(10), icon: const Icon(Icons.volume_up)),
              ]),
            const SizedBox(height: 10),
            Wrap(spacing: 10, children: [
              OutlinedButton.icon(
                onPressed: () { Navigator.pop(context); widget.onOpenPage(); },
                icon: const Icon(Icons.speaker_group),
                label: Text(now.device == null ? tr('Choose a speaker') : '${now.device!['name']}'),
              ),
              FilledButton.tonalIcon(
                onPressed: () { Navigator.pop(context); widget.onOpenPage(); },
                icon: const Icon(Icons.library_music),
                label: Text(tr('Library and search')),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
