// The venue's screens on the Vesopa Play page: each Google TV and each Echo
// with a small live picture of what it shows (play_picture.dart), its name, its
// job in words, and three keys that change it with one tap: Customer Display,
// Kitchen Display, Music. A tap on the picture has the rest (play_screens.dart).
//
// On a tablet it is one short line at the foot of the page, each screen's name
// and what it shows, and opens upwards over the covers (owner, 2026-12-24: "can
// screens be collapsed at first showing short in the iPad").

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../play/cast.dart';
import '../../play/play_state.dart';
import 'play_alexa.dart' show showAlexa;
import '../theme.dart';
import 'play_bits.dart';
import 'play_covers.dart' show PlayTitle;
import 'play_picture.dart';
import 'play_screens.dart';
import 'play_speakers.dart' show PlayBusy;
import 'package:vesopa_go/l10n/tr.dart';

class ScreensPanel extends ConsumerStatefulWidget {
  const ScreensPanel({super.key, required this.alexa, required this.asked, required this.onChanged, required this.down, this.foot, this.look = 0, this.find, this.showing});

  /// The short line at the foot of a page this wide a margin, that opens.
  final double? foot;

  /// The height of that line: two rows of letters, however large.
  static double footHeight(BuildContext context) => math.max(60, 40 * context.playText + 14);

  /// One under another (a phone); else side by side, each in its own place.
  final bool down;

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
  bool _open = false;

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

  Future<void> _put(CastTv tv, String role) async {
    final now = await setForTv(context, ref, tv, role, tills: playList(widget.alexa?['tills']), busy: (moving) {
      if (mounted) setState(() => _moving = moving ? '${tv.id} $role' : null);
    });
    if (now == true && mounted) setState(() => _lit.add(tv.id));
  }

  Future<void> _echo(Map<String, dynamic> d, String role) async {
    setState(() => _moving = '${echoKey(d)} $role');
    await setForEcho(context, ref, d, role, playList(widget.alexa?['tills']), widget.onChanged);
    if (mounted) setState(() => _moving = null);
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

  _ScreenCard echoCard(Map<String, dynamic> d, List<Map<String, dynamic>> tills) => _ScreenCard(
          key: ValueKey('play-echo-${echoKey(d)}'),
          id: echoKey(d),
          name: '${d['name'] ?? 'Echo Show'}',
          does: echoWords(d, tills),
          asks: '${d['role'] ?? ''}'.isEmpty,
          on: echoOn(d),
          moving: _moving,
          role: '${d['role'] ?? ''}'.isEmpty ? screenNew : '${d['role']}',
          // One that follows a single till comes with that till's own bill.
          screen: d['shows'] is Map ? Map<String, dynamic>.from(d['shows'] as Map) : _screen('${d['role']}'),
          onTap: () => chooseForEcho(context, ref, d, tills, widget.onChanged),
          onRole: (role) => _echo(d, role),
          down: widget.down,
        );

  @override
  Widget build(BuildContext context) {
    final here = VesopaCast.on;
    final all = [if (here != null && !_tvs.contains(here)) here, ..._tvs];
    var idle = 0;
    final tvs = [for (final tv in all) if (_on(tv) || idle++ < _idle) tv];
    final echos = playEchos(widget.alexa).where(echoHasScreen).toList();
    final tills = playList(widget.alexa?['tills']);
    final unlinked = widget.alexa != null && echos.isEmpty && playList(widget.alexa?['accounts']).isEmpty;
    // The Echos first: a TV is found some seconds later, and must not move them.
    final cards = [
      for (final d in echos) echoCard(d, tills),
      for (final tv in tvs)
        _ScreenCard(
          key: ValueKey('play-tv-${tv.id}'),
          id: tv.id,
          name: tv.name,
          does: !_on(tv)
              ? tr('Choose what it shows')
              : here == tv && VesopaCast.role != null
                  ? [for (final (id, name, _) in screenRoles) if (id == VesopaCast.role) tr(name)].firstOrNull ?? 'Vesopa'
                  : 'Vesopa',
          on: _on(tv),
          moving: _moving,
          role: !_on(tv) ? screenOff : here == tv ? VesopaCast.role ?? screenOther : screenOther,
          screen: here == tv && VesopaCast.role != null ? _screen(VesopaCast.role!) : const {},
          onTap: () => _tv(tv),
          onRole: (role) => _put(tv, role),
          down: widget.down,
        ),
    ];
    final plain = TextStyle(fontSize: 16, height: 1.35, color: context.playQuiet);
    final more = all.length - tvs.length;
    final add = IconButton(key: const ValueKey('play-add'), constraints: const BoxConstraints.tightFor(width: 48, height: 48), iconSize: 30, tooltip: tr('Add a screen'), onPressed: _add, icon: Icon(Icons.add_rounded, color: context.playInk));
    final parts = [
      if (cards.isNotEmpty)
        widget.down
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, c) in cards.indexed) ...[if (i > 0) const SizedBox(height: 22), c]])
            : LayoutBuilder(builder: (context, box) {
                // Never sliding: a card pushed aside lay over the speakers
                // (owner's iPad, 2026-12-24). Those without room go below.
                const gap = 20.0;
                final least = 158 * context.playText.clamp(1.0, 1.5);
                final across = ((box.maxWidth + gap) / (least + gap)).floor().clamp(1, 5);
                final width = (box.maxWidth - gap * (across - 1)) / across - 0.01;
                return Wrap(spacing: gap, runSpacing: 20, children: [for (final c in cards) SizedBox(width: math.min(width, widget.foot == null ? 300 : 236), child: c)]);
              }),
      if (more > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: context.playInk, minimumSize: const Size(48, 48), padding: EdgeInsets.zero, textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
            onPressed: _add,
            child: Text(tr('More TVs ({0})', [more])),
          ),
        ),
      if (cards.isEmpty || widget.asked && widget.alexa == null || unlinked)
        PlayCard(
          padding: const EdgeInsets.all(4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (cards.isEmpty && !widget.asked) const Padding(padding: EdgeInsets.all(24), child: Center(child: PlayBusy())),
            if (cards.isEmpty && widget.asked)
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
    ];
    if (widget.foot case final edge?) return _foot(context, edge, cards, more, add, parts);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [PlayTitle(tr('Screens'), trailing: add), ...parts]);
  }

  /// The line, and over it, once it is opened, everything.
  Widget _foot(BuildContext context, double edge, List<_ScreenCard> cards, int more, Widget add, List<Widget> parts) {
    void turn() => setState(() => _open = !_open);
    final line = SizedBox(
      height: ScreensPanel.footHeight(context),
      child: Row(children: [
        Expanded(
          child: Semantics(
            container: true,
            button: true,
            expanded: _open,
            hint: _open ? tr('Closes the screens') : tr('Opens the screens'),
            child: InkWell(
              key: const ValueKey('play-screens'),
              borderRadius: BorderRadius.circular(12),
              onTap: turn,
              child: SizedBox(
                height: ScreensPanel.footHeight(context),
                child: Row(children: [
                  Text(tr('Screens'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.2)),
                  const SizedBox(width: 24),
                  // Each has a third of the line and keeps it.
                  Expanded(
                    child: _open || cards.isEmpty
                        ? Text(cards.isEmpty ? tr('No screens yet') : '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: context.playQuiet))
                        : LayoutBuilder(builder: (context, box) {
                            final fit = (box.maxWidth / (180 * context.playText.clamp(0.8, 2.0))).floor().clamp(1, 4);
                            // The ones that are on are always among them.
                            final first = [...cards.where((c) => c.on), ...cards.where((c) => !c.on)].take(fit).toSet();
                            final left = cards.length + more - first.length;
                            return Row(children: [
                              for (final c in cards)
                                if (first.contains(c)) SizedBox(width: (box.maxWidth - (left > 0 ? 44 : 0)) / fit - 0.01, child: _Short(c)),
                              if (left > 0) SizedBox(width: 44, child: Text('+$left', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: context.playQuiet))),
                            ]);
                          }),
                  ),
                ]),
              ),
            ),
          ),
        ),
        add,
        IconButton(
          key: const ValueKey('play-screens-turn'),
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          iconSize: 30,
          tooltip: _open ? tr('Closes the screens') : tr('Opens the screens'),
          onPressed: turn,
          icon: AnimatedRotation(turns: _open ? 0.5 : 0, duration: const Duration(milliseconds: 220), child: const Icon(Icons.expand_less_rounded)),
        ),
      ]),
    );
    return Material(
      color: context.goDark ? Tp.inkCard : Colors.white,
      elevation: _open ? 12 : 0,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.vertical(top: Radius.circular(20)), side: BorderSide(color: context.playLine)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(edge, 0, edge - 10, 0),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          line,
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _open
                ? ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.52),
                    child: SingleChildScrollView(padding: const EdgeInsets.only(right: 10, bottom: 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: parts)),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ]),
      ),
    );
  }
}

/// One screen in the short line: what it shows as a sign, its name, its job.
class _Short extends StatelessWidget {
  const _Short(this.c);
  final _ScreenCard c;

  @override
  Widget build(BuildContext context) {
    final sign = [for (final (r, _, icon) in screenRoles) if (r == c.role) icon].firstOrNull ?? Icons.cast_rounded;
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: Row(children: [
        Stack(clipBehavior: Clip.none, children: [
          Icon(sign, size: 24, color: c.on ? context.playInk : context.playQuiet),
          if (c.on) const Positioned(right: -4, top: -3, child: OnNow(small: true)),
        ]),
        const SizedBox(width: 10),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w700)),
            Text(c.role == screenOff ? tr('Choose') : c.does, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, height: 1.2, fontWeight: c.asks ? FontWeight.w700 : null, color: c.asks ? context.playInk : context.playQuiet)),
          ]),
        ),
      ]),
    );
  }
}

class _ScreenCard extends StatelessWidget {
  const _ScreenCard({super.key, required this.id, required this.name, required this.does, required this.on, required this.role, required this.screen, required this.onTap, required this.onRole, required this.moving, required this.down, this.asks = false});
  final String id, name, does, role;
  final bool on, down;

  /// It waits for somebody to choose.
  final bool asks;
  final Map<String, dynamic> screen;

  /// The screen and the job on their way: its id, a space, the job.
  final String? moving;
  final VoidCallback onTap;
  final ValueChanged<String> onRole;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // On a phone the keys stand beside the name while both fit.
        final beside = down && box.maxWidth >= 160 + 176 * context.playText.clamp(1.0, 2.0);
        final words = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, height: 1.2, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Wrap(spacing: 9, runSpacing: 2, children: [
            Text(does, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, height: 1.25, fontWeight: asks ? FontWeight.w700 : null, color: asks ? context.playInk : context.playQuiet)),
            if (on) const OnNow(),
          ]),
        ]);
        final keys = _Keys(id: id, role: role, moving: moving, onRole: onRole);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            container: true,
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: moving == null ? onTap : null,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ScreenPicture(role: role, screen: screen, width: box.maxWidth),
                if (!beside) Padding(padding: const EdgeInsets.only(top: 8), child: ConstrainedBox(constraints: BoxConstraints(minHeight: down ? 0 : 44 * context.playText), child: words)),
              ]),
            ),
          ),
          SizedBox(height: beside ? 10 : 9),
          if (beside) Row(children: [Expanded(child: words), const SizedBox(width: 10), SizedBox(width: 156, child: keys)]) else ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: keys),
        ]);
      });
}

/// Customer Display, Kitchen Display, Music: one tap, the one in use filled.
class _Keys extends StatelessWidget {
  const _Keys({required this.id, required this.role, required this.moving, required this.onRole});
  final String id, role;
  final String? moving;
  final ValueChanged<String> onRole;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: context.playWell, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          for (final (r, name, icon) in screenRoles)
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                selected: r == role,
                label: tr(name),
                onTap: () => onRole(r),
                excludeSemantics: true,
                child: Tooltip(
                  message: tr(name),
                  child: Material(
                    key: ValueKey('set-$id-$r'),
                    color: r == role ? context.playInk : Colors.transparent,
                    borderRadius: BorderRadius.circular(11),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(11),
                      onTap: moving != null || r == role ? null : () => onRole(r),
                      child: SizedBox(
                        height: 48,
                        child: Center(
                          child: moving == '$id $r'
                              ? const PlayBusy()
                              : Icon(icon, size: 26, color: r == role ? (context.goDark ? Tp.ink : Colors.white) : context.playQuiet),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}
