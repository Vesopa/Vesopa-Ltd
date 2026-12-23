// The venue's screens on the Vesopa Play page: each Google TV and each Echo
// with a small live picture of what it shows (play_picture.dart), its name and
// its job. Tap one to change it (play_screens.dart).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../play/cast.dart';
import '../../play/play_state.dart';
import 'play_alexa.dart' show showAlexa;
import 'play_bits.dart';
import 'play_picture.dart';
import 'play_screens.dart';
import 'play_speakers.dart' show PlayBusy;
import 'package:vesopa_go/l10n/tr.dart';

class ScreensPanel extends ConsumerStatefulWidget {
  const ScreensPanel({super.key, required this.alexa, required this.asked, required this.onChanged, this.look = 0, this.find, this.showing});

  /// GET /till/play/alexa; null before it answers, or from an older back office.
  final Map<String, dynamic>? alexa;
  final bool asked;
  final Future<void> Function() onChanged;

  /// Goes up when the page is pulled down: the TVs are looked for again.
  final int look;

  /// Finds the TVs, and asks one whether Vesopa is on it. Replaced in tests.
  final Future<List<CastTv>> Function(void Function(CastTv) onFound)? find;
  final Future<bool> Function(CastTv)? showing;

  @override
  ConsumerState<ScreensPanel> createState() => _ScreensPanelState();
}

class _ScreensPanelState extends ConsumerState<ScreensPanel> {
  /// TVs showing nothing of ours that are listed; the sheet has the rest.
  static const _idle = 3;
  List<CastTv> _tvs = const [];
  final _lit = <String>{};
  CastTv? _followed = VesopaCast.on;
  String? _moving;
  bool _looking = false;

  bool get _cast => widget.find != null || VesopaCast.supported;

  @override
  void initState() {
    super.initState();
    VesopaCast.phase.addListener(_drawn);
    if (widget.find == null) {
      _tvs = VesopaCast.tvs.value.where((t) => t.video).toList();
      VesopaCast.tvs.addListener(_found);
    }
    unawaited(_lookForTvs());
  }

  @override
  void didUpdateWidget(ScreensPanel old) {
    super.didUpdateWidget(old);
    if (old.look != widget.look) unawaited(_lookForTvs());
  }

  @override
  void dispose() {
    VesopaCast.phase.removeListener(_drawn);
    VesopaCast.tvs.removeListener(_found);
    super.dispose();
  }

  /// The TV that was followed has been let go (its own remote, or lost): it is
  /// not on now, whatever it answered when the page opened.
  void _drawn() {
    if (!mounted) return;
    if (VesopaCast.on == null) _lit.remove(_followed?.id);
    setState(() => _followed = VesopaCast.on);
  }

  /// The cast sheet may have found more.
  void _found() => _show(VesopaCast.tvs.value);

  /// All at once, not one by one: the list does not jump under a finger.
  void _show(List<CastTv> found) {
    if (!mounted) return;
    final tvs = found.where((t) => t.video).toList(); // speakers are under Speakers
    setState(() => _tvs = tvs);
    for (final tv in tvs) {
      if (VesopaCast.on == tv) continue;
      unawaited((widget.showing ?? VesopaCast.showing)(tv).then((on) {
        if (mounted && on != _lit.contains(tv.id)) setState(() => on ? _lit.add(tv.id) : _lit.remove(tv.id));
      }));
    }
  }

  Future<void> _lookForTvs() async {
    if (!_cast || _looking) return;
    _looking = true;
    final find = widget.find;
    if (find == null) {
      await VesopaCast.find(); // answered through [_found]
    } else {
      final found = await find((_) {});
      _show(found);
      VesopaCast.tvs.value = found;
    }
    _looking = false;
    if (mounted) setState(() {});
  }

  bool _on(CastTv tv) => VesopaCast.on == tv || _lit.contains(tv.id);

  Future<void> _tv(CastTv tv) async {
    final now = await chooseForTv(context, ref, tv, on: _on(tv), tills: playList(widget.alexa?['tills']), busy: (moving) {
      if (mounted) setState(() => _moving = moving ? tv.id : null);
    });
    if (now != null && mounted) setState(() => now ? _lit.add(tv.id) : _lit.remove(tv.id));
  }

  Future<void> _add() async {
    await showScreens(context);
    await widget.onChanged();
  }

  /// What the back office says that screen shows; the song from here, where it
  /// is newer.
  Map<String, dynamic> _screen(String role) {
    final s = Map<String, dynamic>.from(((widget.alexa?['screens'] as Map?)?[role] as Map?) ?? const {});
    if (role != 'nowplaying') return s;
    final now = ref.watch(playNowProvider);
    final item = now.item;
    if (item == null) return s;
    return {...s, 'line1': item['name'], 'line2': ((item['artists'] as List?) ?? const []).join(', '), 'image': item['image'], 'playing': now.playing};
  }

  @override
  Widget build(BuildContext context) {
    final here = VesopaCast.on;
    final all = [if (here != null && !_tvs.contains(here)) here, ..._tvs];
    var idle = 0;
    final tvs = [for (final tv in all) if (_on(tv) || idle++ < _idle) tv];
    final echos = playEchos(widget.alexa).where(echoHasScreen).toList();
    final tills = playList(widget.alexa?['tills']);
    final unlinked = widget.alexa != null && echos.isEmpty && playList(widget.alexa?['accounts']).isEmpty;
    final rows = [
      for (final tv in tvs)
        _ScreenRow(
          key: ValueKey('play-tv-${tv.id}'),
          name: tv.name,
          does: !_on(tv)
              ? tr('Choose what it shows')
              : here == tv && VesopaCast.role != null
                  ? [for (final (id, name, _) in screenRoles) if (id == VesopaCast.role) tr(name)].firstOrNull ?? 'Vesopa'
                  : 'Vesopa',
          on: _on(tv),
          busy: _moving == tv.id,
          role: !_on(tv) ? screenOff : here == tv ? VesopaCast.role ?? screenOther : screenOther,
          screen: here == tv && VesopaCast.role != null ? _screen(VesopaCast.role!) : const {},
          onTap: _moving == null ? () => _tv(tv) : null,
        ),
      for (final d in echos)
        _ScreenRow(
          key: ValueKey('play-echo-${echoKey(d)}'),
          name: '${d['name'] ?? 'Echo Show'}',
          does: echoWords(d, tills),
          asks: '${d['role'] ?? ''}'.isEmpty,
          on: echoOn(d),
          role: '${d['role'] ?? ''}'.isEmpty ? screenNew : '${d['role']}',
          // One that follows a single till comes with that till's own bill.
          screen: d['shows'] is Map ? Map<String, dynamic>.from(d['shows'] as Map) : _screen('${d['role']}'),
          onTap: () => chooseForEcho(context, ref, d, tills, widget.onChanged),
        ),
      if (all.length > tvs.length)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          title: Text(tr('More TVs ({0})', [all.length - tvs.length]), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          trailing: Icon(Icons.chevron_right_rounded, color: context.playQuiet),
          onTap: _add,
        ),
    ];
    final plain = TextStyle(fontSize: 16, height: 1.35, color: context.playQuiet);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PlayHead(tr('Screens'), action: tr('Add'), icon: Icons.add_rounded, onAction: _add),
      PlayCard(
        padding: const EdgeInsets.all(4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ...rows,
          if (rows.isEmpty && !widget.asked) const Padding(padding: EdgeInsets.all(24), child: Center(child: PlayBusy())),
          if (rows.isEmpty && widget.asked)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('No screens yet'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(tr('Show the Customer Display, the Kitchen Display or the music on a Google TV, a Chromecast or an Echo Show'), style: plain),
                if (_looking) Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Looking for TVs…'), style: plain)),
              ]),
            ),
          if (widget.asked && widget.alexa == null) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 14), child: Text(tr('Echos need the newest back office.'), style: plain)),
          if (unlinked)
            ListTile(
              key: const ValueKey('play-connect-alexa'),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/play/alexa-logo.png', width: 36, height: 36, excludeFromSemantics: true)),
              title: Text(tr('Connect Alexa'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              subtitle: Text(tr('For an Echo Show in the kitchen or on the counter'), style: TextStyle(fontSize: 15, color: context.playQuiet)),
              trailing: Icon(Icons.chevron_right_rounded, color: context.playQuiet),
              onTap: () async {
                await showAlexa(context);
                await widget.onChanged();
              },
            ),
        ]),
      ),
    ]);
  }
}

class _ScreenRow extends StatelessWidget {
  const _ScreenRow({super.key, required this.name, required this.does, required this.on, required this.role, required this.screen, required this.onTap, this.busy = false, this.asks = false});
  final String name;
  final String does;
  final bool on;
  final bool busy;

  /// It waits for somebody to choose.
  final bool asks;
  final String role;
  final Map<String, dynamic> screen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 400;
        final under = box.maxWidth < 260 * context.playText;
        final picture = ScreenPicture(role: role, screen: screen, width: under ? 176 : wide ? 136 : 112);
        final words = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(does, maxLines: under ? 4 : 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, height: 1.25, fontWeight: asks ? FontWeight.w700 : null, color: asks ? context.playInk : context.playQuiet)),
          if (on) const Padding(padding: EdgeInsets.only(top: 3), child: OnNow()),
        ]);
        return Semantics(
          container: true,
          button: onTap != null,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
              child: Row(children: [
                if (!under) ...[picture, const SizedBox(width: 16)],
                Expanded(child: under ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [picture, const SizedBox(height: 10), words]) : words),
                const SizedBox(width: 8),
                if (busy) const PlayBusy() else Icon(Icons.chevron_right_rounded, color: context.playQuiet),
              ]),
            ),
          ),
        );
      });
}
