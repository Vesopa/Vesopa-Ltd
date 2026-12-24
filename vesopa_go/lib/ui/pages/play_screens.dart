// Screens and speakers (owner, 2026-12-23: "cast icon should show the GOOGLE TV
// and Alexa all devices. Tapping a screen device like Alexa Show and TV should
// give options to choose Customer Display and Kitchen Screen").
//
// One sheet, from the cast button: the Google TVs and Chromecasts on this
// Wi-Fi, the venue's Echos, and the speakers its Spotify can play on. A TV or an
// Echo with a screen is then asked what it should show; an Echo with none (Pop,
// Dot) plays the music or rings for new orders.
//
// Alexa gives a skill no list of a home's Echos: one is here from the first
// time it is told "Alexa, open Customer Display". That one skill does every
// screen (owner, 2026-12-23).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/constants.dart' show apiBase;
import '../../data/api.dart';
import '../../data/go_push.dart';
import '../../data/live_cast.dart';
import '../../data/session.dart';
import '../../play/cast.dart';
import '../../play/play_state.dart';
import '../../play/play_trouble.dart';
import '../theme.dart';
import 'play_alexa.dart' show showAlexa;
import 'play_bits.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// What a screen can show, and what an Echo with no screen can do.
const screenRoles = [
  ('customer', 'Customer Display', Icons.storefront_rounded),
  ('kitchen', 'Kitchen Display', Icons.soup_kitchen_rounded),
  ('nowplaying', 'Music', Icons.music_note_rounded),
];
const speakerRoles = [
  ('nowplaying', 'Music', Icons.music_note_rounded),
  ('sounds', 'Order sounds', Icons.notifications_active_rounded),
];

/// What people say to Alexa for a screen, after "Alexa,": English in every
/// language (vesopa_server alexa/vesopa-play). The one skill is opened as
/// Customer Display, and asked for the others.
String alexaSays(Object? role) => switch (role) {
      'kitchen' => 'ask Customer Display to open Kitchen Display',
      'nowplaying' => 'ask Customer Display to open Display Music',
      'sounds' => 'ask Customer Display for order sounds',
      _ => 'open Customer Display',
    };

/// The venue's Echos, one for each that stands in it (owner, 2026-12-23: "I
/// have only one Echo Show 5. Why is there showing 3?"). A newer back office
/// joins an Echo's three names into one in `echos`; what it does now is laid
/// out here as `devices` had it, so everything below reads one shape:
///   id (the name open on it now, for a new role), echo (its key), name, screen,
///   role, skill, last_seen, ringing, shows, till, names.
List<Map<String, dynamic>> playEchos(Map<String, dynamic>? alexa) {
  if (alexa?['echos'] is! List) return playList(alexa?['devices']);
  return [
    for (final e in playList(alexa!['echos']))
      {
        ...e,
        ...(e['now'] is Map ? Map<String, dynamic>.from(e['now'] as Map) : const <String, dynamic>{}),
        'echo': e['key'],
        'name': e['name'],
        'till': e['till'],
      },
  ];
}

/// The same Echo whichever of its names is open.
String echoKey(Map<String, dynamic> d) => '${d['echo'] ?? d['id']}';

/// An older back office does not say: those were all Echo Shows.
bool echoHasScreen(Map<String, dynamic> d) => d['screen'] != false;

/// An Echo's screen asks for news every few seconds, so one that has asked in
/// the last minute is showing the venue now.
bool echoOn(Map<String, dynamic> d) {
  if (d['ringing'] == true) return true;
  if (!echoHasScreen(d)) return false;
  final seen = DateTime.tryParse('${d['last_seen'] ?? ''}');
  return seen != null && DateTime.now().difference(seen).inSeconds < 60;
}

/// What an Echo does, in words, or what is left to do.
String echoDoes(Map<String, dynamic> d) {
  final screen = echoHasScreen(d);
  final name = [for (final (id, name, _) in screen ? screenRoles : speakerRoles) if (id == d['role']) tr(name)].firstOrNull;
  if (name == null) return tr('Choose what it shows');
  if (d['role'] == 'sounds' && d['ringing'] != true) return '$name · ${tr('say "Alexa, {0}" to it to start', [alexaSays('sounds')])}';
  return name;
}

/// ...and, with several tills, whose bill it shows.
String echoWords(Map<String, dynamic> d, List<Map<String, dynamic>> tills) {
  final till = tills.length > 1 && d['role'] == 'customer' ? [for (final t in tills) if (t['device'] == d['till']) '${t['name']}'].firstOrNull : null;
  return [echoDoes(d), ?till].join(' · ');
}

/// The picture for a kind of speaker in Spotify's list.
IconData speakerIcon(String type) => switch (type.toLowerCase()) {
      'computer' => Icons.computer_rounded,
      'smartphone' => Icons.smartphone_rounded,
      'tablet' => Icons.tablet_rounded,
      'tv' => Icons.tv_rounded,
      'castaudio' || 'castvideo' => Icons.cast_rounded,
      _ => Icons.speaker_rounded,
    };

/// One name however it is written, to know a speaker found in two ways.
String speakerName(Object? name) => '${name ?? ''}'.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

class OnNow extends StatelessWidget {
  const OnNow({super.key, this.small = false});

  /// The dot alone, where there is no room for its words; they are read out.
  final bool small;
  @override
  Widget build(BuildContext context) => small
      ? Semantics(label: tr('On now'), child: Container(width: 9, height: 9, decoration: const BoxDecoration(color: Tp.brandLime, shape: BoxShape.circle)))
      : Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 9, height: 9, decoration: const BoxDecoration(color: Tp.brandLime, shape: BoxShape.circle)),
        const SizedBox(width: 7),
        Text(tr('On now'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: context.playInk)),
      ]);
}

/// The sheet behind the cast button.
Future<void> showScreens(BuildContext context) => playSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => const ScreensSheet(),
    );

class ScreensSheet extends ConsumerStatefulWidget {
  const ScreensSheet({super.key, this.find, this.showing});

  /// Finds the TVs, and asks one whether Vesopa is on it. Replaced in tests.
  final Future<List<CastTv>> Function(void Function(CastTv) onFound)? find;
  final Future<bool> Function(CastTv)? showing;
  @override
  ConsumerState<ScreensSheet> createState() => _ScreensSheetState();
}

class _ScreensSheetState extends ConsumerState<ScreensSheet> {
  final _tvs = <CastTv>[];
  final _lit = <String>{}; // TVs showing Vesopa
  bool _looking = false;
  Map<String, dynamic>? _alexa;
  List<Map<String, dynamic>> _speakers = const [];
  String? _moving; // a TV being opened, or a speaker being changed
  String? _note; // said here: a snack bar would be under the sheet
  Timer? _again;

  bool get _cast => widget.find != null || VesopaCast.supported;
  TapApi get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    playNudge.addListener(_nudged);
    VesopaCast.phase.addListener(_drawn);
    unawaited(_lookForTvs());
    _load();
    _again = Timer.periodic(const Duration(seconds: 10), (_) => _load());
  }

  @override
  void dispose() {
    _again?.cancel();
    playNudge.removeListener(_nudged);
    VesopaCast.phase.removeListener(_drawn);
    super.dispose();
  }

  void _drawn() {
    if (mounted) setState(() {});
  }

  void _tell(String words) {
    if (mounted) setState(() => _note = words);
  }

  void _nudged() {
    if (!const {'orders', 'bill'}.contains(playNudge.value.what)) _load();
  }

  void _load() {
    unawaited(_echos());
    unawaited(_spotify());
  }

  Future<void> _echos() async {
    try {
      final a = await _api.getJson('/till/play/alexa');
      if (mounted) setState(() => _alexa = a);
    } catch (_) {}
  }

  Future<void> _spotify() async {
    try {
      final d = await _api.getJson('/till/play/spotify/devices');
      if (mounted) setState(() => _speakers = playList(d['devices']));
    } catch (_) {} // Spotify not connected: no speakers here
  }

  Future<void> _lookForTvs() async {
    if (!_cast || _looking) return;
    setState(() {
      _looking = true;
      _tvs.clear();
    });
    void found(CastTv tv) {
      if (!mounted || _tvs.contains(tv)) return;
      setState(() => _tvs.add(tv));
      unawaited((widget.showing ?? VesopaCast.showing)(tv).then((on) {
        if (mounted) setState(() => on ? _lit.add(tv.id) : _lit.remove(tv.id));
      }));
    }

    final all = await (widget.find ?? (f) => VesopaCast.find(onFound: f))(found);
    all.forEach(found);
    if (mounted) setState(() => _looking = false);
  }

  Future<void> _tv(CastTv tv) async {
    final now = await chooseForTv(context, ref, tv, on: VesopaCast.on == tv || _lit.contains(tv.id), tills: playList(_alexa?['tills']), say: _tell, busy: (moving) {
      if (mounted) setState(() { _moving = moving ? tv.id : null; if (moving) _note = null; });
    });
    if (now != null && mounted) setState(() => now ? _lit.add(tv.id) : _lit.remove(tv.id));
  }

  Future<void> _play(Map<String, dynamic> d) async {
    setState(() => _moving = '${d['id']}');
    final why = await playOnSpeaker(context, ref, d);
    if (why != null && why.isNotEmpty) _tell(why);
    await _spotify();
    if (mounted) setState(() => _moving = null);
  }

  @override
  Widget build(BuildContext context) {
    final echos = playEchos(_alexa);
    final tvs = _tvs.where((t) => t.video).toList();
    final heard = {for (final d in _speakers) speakerName(d['name'])};
    final sounds = _tvs.where((t) => !t.video && !heard.contains(speakerName(t.name))).toList();
    final screens = echos.where(echoHasScreen).toList();
    final silent = echos.where((d) => !echoHasScreen(d)).toList();
    final head = Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800);
    Widget title(String text, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 2),
          child: SizedBox(height: 40, child: Row(children: [Expanded(child: Text(text, style: head)), ?trailing])),
        );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 16), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            child: Text(tr('Screens and speakers'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          ),
          if (_note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Semantics(liveRegion: true, child: Text(_note!, key: const ValueKey('screens-note'), style: TextStyle(fontSize: 16, color: context.playInk, fontWeight: FontWeight.w700))),
            ),
          if (_cast) ...[
            title(tr('TVs'), trailing: _looking
                ? const Padding(padding: EdgeInsets.all(10), child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)))
                : IconButton(onPressed: _lookForTvs, icon: const Icon(Icons.refresh_rounded, size: 20), tooltip: tr('Look again'))),
            for (final tv in tvs)
              ListTile(
                key: ValueKey('screen-tv-${tv.id}'),
                leading: const Icon(Icons.tv_rounded),
                title: Text(tv.name),
                subtitle: Text([
                  if (VesopaCast.on == tv) for (final (id, name, _) in screenRoles) if (id == VesopaCast.role) tr(name),
                  tv.model ?? tr('Google Cast'),
                ].join(' · ')),
                trailing: _moving == tv.id ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)) : VesopaCast.on == tv || _lit.contains(tv.id) ? const OnNow() : const Icon(Icons.chevron_right_rounded),
                onTap: _moving == null ? () => _tv(tv) : null,
              ),
            if (tvs.isEmpty)
              ListTile(
                leading: const Icon(Icons.tv_off_rounded, color: Tp.muted),
                title: Text(_looking ? tr('Looking for TVs…') : tr('No TV found')),
                subtitle: _looking ? null : Text(tr('Check the TV is on and on the same Wi-Fi. On iPhone and iPad, allow Local Network for Vesopa Go in Settings.')),
              ),
          ],
          title(tr('Echo screens')),
          for (final d in screens) EchoTile(device: d, tills: playList(_alexa?['tills']), onChanged: _echos, say: _tell),
          if (screens.isEmpty)
            ListTile(
              leading: const Icon(Icons.tv_off_rounded, color: Tp.muted),
              title: Text(tr('No Echo yet')),
              subtitle: Text(tr('Say "Alexa, open Customer Display" to an Echo Show. It appears here, and you choose what it shows.')),
            ),
          if (_alexa != null) ...[
            ListTile(
              key: const ValueKey('screens-code'),
              leading: const Icon(Icons.pin_rounded),
              title: Text(tr('Link an Echo with a code')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => linkEchoWithCode(context, ref, _echos),
            ),
            ListTile(
              key: const ValueKey('screens-alexa'),
              leading: const Icon(Icons.tune_rounded),
              title: Text(tr('Alexa settings')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showAlexa(context),
            ),
          ],
          if (silent.isNotEmpty || _speakers.isNotEmpty || sounds.isNotEmpty) title(tr('Speakers')),
          for (final d in silent) EchoTile(device: d, tills: const [], onChanged: _echos, say: _tell),
          for (final d in _speakers)
            ListTile(
              key: ValueKey('screen-speaker-${d['id']}'),
              leading: Icon(speakerIcon('${d['type']}'), color: d['asleep'] == true ? Tp.muted : null),
              title: Text('${d['name']}'),
              subtitle: Text(d['active'] == true ? tr('Playing') : d['asleep'] == true ? tr('Asleep') : tr('Tap to play here')),
              trailing: _moving == '${d['id']}' ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)) : d['active'] == true ? const Icon(Icons.graphic_eq_rounded, color: Tp.brandLime) : d['asleep'] == true ? WakeButton(onPressed: _moving == null ? () => _play(d) : null) : null,
              onTap: d['active'] == true || d['restricted'] == true || _moving != null ? null : () => _play(d),
            ),
          for (final t in sounds)
            ListTile(
              key: ValueKey('screen-cast-${t.id}'),
              leading: Icon(t.group ? Icons.speaker_group_rounded : Icons.speaker_rounded),
              title: Text(t.name),
              subtitle: Text(tr('Play to it once from the Spotify app, then choose it here.')),
            ),
        ]),
      ),
    );
  }
}

class WakeButton extends StatelessWidget {
  const WakeButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(72, 48), padding: const EdgeInsets.symmetric(horizontal: 18), shape: const StadiumBorder(), side: BorderSide(color: context.goDark ? const Color(0xFF77786F) : const Color(0xFF858B74))),
        onPressed: onPressed,
        child: Text(tr('Wake')),
      );
}

/// Plays on a speaker from Spotify's list. One that is asleep is tried first,
/// since some wake by themselves. Neither Spotify nor Amazon lets an app wake
/// the others, so then it shows what to say to it, watches for it, and plays
/// there as soon as it is awake. Null when it plays there, '' when the person
/// gave up, else what went wrong.
Future<String?> playOnSpeaker(BuildContext context, WidgetRef ref, Map<String, dynamic> d) async {
  final player = ref.read(playNowProvider.notifier);
  try {
    await player.transfer('${d['id']}');
    return null;
  } on TapApiError catch (e) {
    if (d['asleep'] != true || e.status != 404) return playWords(e);
  }
  if (!context.mounted) return '';
  final awake = await showDialog<String>(context: context, builder: (_) => WakeDialog(speaker: d));
  if (awake == null) return '';
  try {
    await player.transfer(awake);
    return null;
  } on TapApiError catch (e) {
    return playWords(e);
  }
}

/// "Say this to it": closes with the speaker's id once Spotify can see it.
class WakeDialog extends ConsumerStatefulWidget {
  const WakeDialog({super.key, required this.speaker});
  final Map<String, dynamic> speaker;
  @override
  ConsumerState<WakeDialog> createState() => _WakeDialogState();
}

class _WakeDialogState extends ConsumerState<WakeDialog> {
  late final Timer _watch = Timer.periodic(const Duration(seconds: 3), (_) => _look());
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _watch;
  }

  @override
  void dispose() {
    _watch.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    if (_asking) return;
    _asking = true;
    try {
      final d = await ref.read(apiProvider).getJson('/till/play/spotify/devices');
      // An Echo may come back with another id, under the same name.
      final awake = playList(d['devices']).where((x) => x['asleep'] != true && (x['id'] == widget.speaker['id'] || x['name'] == widget.speaker['name'])).firstOrNull;
      if (awake != null && mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        _watch.cancel();
        Navigator.of(context).pop('${awake['id']}');
      }
    } catch (_) {
      // Asked again in three seconds.
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = const {'computer', 'smartphone', 'tablet'}.contains('${widget.speaker['type']}'.toLowerCase());
    return AlertDialog(
      title: Text(tr('Wake {0}', ['${widget.speaker['name']}'])),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(app ? tr('Open Spotify on it.') : tr('If it is an Echo, say to it:')),
        if (!app) ...[
          const SizedBox(height: 10),
          const Text('"Alexa, Spotify Connect"', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Text(tr('For another speaker, open Spotify and play to it once.'), style: TextStyle(color: context.playQuiet)),
        ],
        const SizedBox(height: 20),
        Row(children: [
          const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 12),
          Expanded(child: Text(tr('The music moves there as soon as it wakes.'))),
        ]),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel')))],
    );
  }
}

/// One Echo: tap it to choose what it does.
class EchoTile extends ConsumerWidget {
  const EchoTile({super.key, required this.device, required this.tills, required this.onChanged, this.trailing, this.say});
  final Map<String, dynamic> device;
  final List<Map<String, dynamic>> tills;
  final Future<void> Function() onChanged;
  final Widget? trailing;
  final void Function(String)? say;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = device;
    final waiting = echoHasScreen(d) && '${d['role'] ?? ''}'.isEmpty;
    return ListTile(
      key: ValueKey('alexa-echo-${d['id']}'),
      leading: Icon(echoHasScreen(d) ? Icons.tablet_rounded : Icons.speaker_rounded),
      title: Row(children: [
        Flexible(child: Text('${d['name'] ?? 'Echo Show'}', maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (echoOn(d)) ...[const SizedBox(width: 10), const OnNow()],
      ]),
      subtitle: Text(echoWords(d, tills), style: waiting ? TextStyle(color: context.playInk, fontWeight: FontWeight.w700) : null),
      trailing: trailing ?? const Icon(Icons.chevron_right_rounded),
      onTap: () => chooseForEcho(context, ref, d, tills, onChanged, say: say),
    );
  }
}

/// What this Echo should do. A screen changes within a few seconds.
Future<void> chooseForEcho(BuildContext context, WidgetRef ref, Map<String, dynamic> d, List<Map<String, dynamic>> tills, Future<void> Function() onChanged, {void Function(String)? say}) async {
  say ??= (t) { if (context.mounted) playSay(context, t); };
  final screen = echoHasScreen(d);
  final pick = await _options(
    context,
    title: '${d['name'] ?? 'Echo Show'}',
    about: screen ? tr('What should this Echo show?') : tr('This Echo has no screen. Order sounds ring a bell for each new order.'),
    roles: screen ? screenRoles : speakerRoles,
    current: '${d['role'] ?? ''}',
    // The exact words, beside each choice.
    says: (role) => screen || role == 'sounds' ? tr('Say "Alexa, {0}"', [alexaSays(role)]) : null,
  );
  if (pick == null || !context.mounted) return;
  await setForEcho(context, ref, d, pick, tills, onChanged, say: say);
}

/// Gives an Echo its new job, and says what is left to do by voice.
Future<void> setForEcho(BuildContext context, WidgetRef ref, Map<String, dynamic> d, String pick, List<Map<String, dynamic>> tills, Future<void> Function() onChanged, {void Function(String)? say}) async {
  say ??= (t) { if (context.mounted) playSay(context, t); };
  final screen = echoHasScreen(d);
  final till = screen ? await _whichTill(context, pick, tills, now: d['till'] as String?) : '';
  if (till == null || !context.mounted) return;
  try {
    await ref.read(apiProvider).post('/till/play/alexa/devices/${d['id']}', {'role': pick, if (pick == 'customer' && tills.length > 1) 'till': till});
    if (pick == 'sounds') {
      say(tr('Now say "Alexa, {0}" to that Echo to start the order sounds.', [alexaSays(pick)]));
    } else if (screen && !echoOn(d)) {
      say(tr('Saved. Say "Alexa, {0}" to that Echo to show it.', [alexaSays(pick)]));
    }
  } on TapApiError catch (e) {
    say(e.message);
  }
  await onChanged();
}

/// What this TV should show, or that it should stop. True when Vesopa is now on
/// it, false when it was taken off, null when nothing changed. [busy] is told
/// while the TV is being opened.
Future<bool?> chooseForTv(BuildContext context, WidgetRef ref, CastTv tv, {required bool on, required List<Map<String, dynamic>> tills, void Function(bool)? busy, void Function(String)? say}) async {
  final pick = await _options(context, title: tv.name, about: tv.model ?? tr('Google Cast'), roles: screenRoles, current: VesopaCast.on == tv ? VesopaCast.role : null, extra: [
    if (on) ('stop', 'Stop showing', Icons.stop_screen_share_rounded),
    if (tv.takesApps) ('app', 'Get the Vesopa Go app on this TV', Icons.shop_rounded),
  ]);
  if (pick == null || !context.mounted) return null;
  if (pick == 'app') {
    await offerTvApp(context, tv, refused: false);
    return null;
  }
  if (pick == 'stop') {
    try {
      // The server too, so that the notification of this TV goes at once on an iPhone as well.
      final stop = VesopaCast.on == tv ? VesopaCast.live?.act['stop'] : null;
      if (stop != null) unawaited(ref.read(apiProvider).post('/live/act', {'t': stop}).then((_) {}, onError: (Object _) {}));
      await VesopaCast.stop(tv);
      return false;
    } on CastFailure catch (e) {
      if (say != null) {
        say(e.message);
      } else if (context.mounted) {
        playSay(context, e.message);
      }
      return null;
    }
  }
  return setForTv(context, ref, tv, pick, tills: tills, busy: busy, say: say);
}

/// Puts one of the venue's screens on a TV. True when it is on, null when not.
Future<bool?> setForTv(BuildContext context, WidgetRef ref, CastTv tv, String pick, {required List<Map<String, dynamic>> tills, void Function(bool)? busy, void Function(String)? say}) async {
  final till = await _whichTill(context, pick, tills);
  if (till == null || !context.mounted) return null;
  busy?.call(true);
  final opened = await castTo(context, ref, tv, pick, till: till, say: say);
  busy?.call(false);
  return opened ? true : null;
}

/// Things to choose, the one in use ticked.
Future<String?> _options(BuildContext context, {required String title, required String about, required List<(String, String, IconData)> roles, String? current, String? Function(String role)? says, List<(String, String, IconData)> extra = const []}) => playSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(about, style: TextStyle(fontSize: 15, color: ctx.playQuiet)),
              ]),
            ),
            for (final (id, name, icon) in roles)
              ListTile(
                key: ValueKey('show-$id'),
                minTileHeight: 60,
                leading: Icon(icon),
                title: Text(tr(name), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                subtitle: says?.call(id) == null ? null : Text(says!(id)!, style: TextStyle(fontSize: 15, color: ctx.playQuiet)),
                trailing: id == current ? const Icon(Icons.check_circle_rounded, color: Tp.brandLime) : null,
                onTap: () => Navigator.pop(ctx, id),
              ),
            if (extra.isNotEmpty) const Divider(),
            for (final (id, name, icon) in extra) ListTile(key: ValueKey('show-$id'), minTileHeight: 56, leading: Icon(icon), title: Text(tr(name)), onTap: () => Navigator.pop(ctx, id)),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );

/// With several tills, whose bill a Customer Display shows: its device, '' for
/// the last one touched, null when the question was closed.
Future<String?> _whichTill(BuildContext context, String role, List<Map<String, dynamic>> tills, {String? now}) async {
  if (role != 'customer' || tills.length < 2) return '';
  return _options(
    context,
    title: tr('Whose bill?'),
    about: tr('The bill of the till beside this screen'),
    current: now ?? '',
    roles: [
      for (final t in tills) ('${t['device']}', '${t['name']}', Icons.point_of_sale_rounded),
      ('', 'Any till, the last one used', Icons.all_inclusive_rounded),
    ],
  );
}

/// Puts [role] on [tv]: Vesopa's Cast receiver, given a token for this venue and
/// screen by the back office. True when it is on.
Future<bool> castTo(BuildContext context, WidgetRef ref, CastTv tv, String role, {String till = '', void Function(String)? say}) async {
  say ??= (t) { if (context.mounted) playSay(context, t); };
  final name = _roleName(role);
  try {
    // Which TV and which phone, for its live notification (data/live_cast.dart).
    final platform = switch (defaultTargetPlatform) { TargetPlatform.android => 'android', TargetPlatform.iOS => 'ios', _ => null };
    final r = await ref.read(apiProvider).post('/till/play/cast/token', {'role': role, if (till.isNotEmpty) 'till': till, 'tv': tv.name, 'fcm': ?GoPush.token, 'platform': ?platform});
    await VesopaCast.show(tv, {'type': 'show', 'role': role, 'token': '${r['token']}', 'api': apiBase});
    final live = LiveCast.begun(r, tv: tv.name, role: role);
    if (live != null) VesopaCast.begun(live);
    say(tr('{0} is on {1}.', [name, tv.name]));
    return true;
  } on TapApiError catch (e) {
    say(e.message);
  } on CastFailure catch (e) {
    if (!e.refused || !context.mounted) {
      say(e.message);
    } else {
      await offerTvApp(context, tv);
    }
  } catch (_) {
    say(tr('Could not reach {0}. Check it is on and on the same Wi-Fi.', [tv.name]));
  }
  return false;
}

/// A TV can have the Vesopa Go app itself (owner, 2026-12-24: "why it's not
/// going to the play store if not installed?"): from its menu, or by itself when
/// it was [refused] what was cast to it. Casting cannot open the Play Store on a
/// TV: from the app's page here it can be sent to the TV, or it is looked for
/// there.
Future<void> offerTvApp(BuildContext context, CastTv tv, {bool refused = true, Future<bool> Function(Uri)? open}) => playSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(header: true, child: Text(tr('Put Vesopa Go on {0}', [tv.name]), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            const SizedBox(height: 8),
            Text(refused ? tr('This TV does not open Vesopa by casting yet. A Google TV or Android TV can have the Vesopa Go app instead.') : tr('For a Google TV or Android TV. You do not need it to show a screen from here: casting works without it.'), style: const TextStyle(fontSize: 16, height: 1.35)),
            const SizedBox(height: 12),
            for (final step in [
              tr('1. Open the Play Store here with the TV\'s Google account, and install Vesopa Go on the TV. Or look for "Vesopa Go" in the Play Store on the TV.'),
              tr('2. Open Vesopa Go on the TV and sign in.'),
              tr('3. Choose Kitchen Display or Customer Display.'),
            ])
              Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(step, style: const TextStyle(fontSize: 16, height: 1.35))),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 8, children: [
              FilledButton.icon(
                key: const ValueKey('tv-app-store'),
                onPressed: () => (open ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication))(Uri.parse('https://play.google.com/store/apps/details?id=com.vesopa.go')),
                icon: const Icon(Icons.shop_rounded),
                label: Text(tr('Open the Play Store')),
              ),
              OutlinedButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Not now'))),
            ]),
          ]),
        ),
      ),
    );

String _roleName(String role) => [for (final (id, name, _) in screenRoles) if (id == role) tr(name)].firstOrNull ?? role;

/// Which screen a new Echo is for, then the code to say to it.
Future<void> linkEchoWithCode(BuildContext context, WidgetRef ref, Future<void> Function() onChanged) async {
  final role = await _options(context, title: tr('What should this Echo show?'), about: tr('It can be changed at any time.'), roles: screenRoles);
  if (role != null && context.mounted) await linkEcho(context, ref, role, onChanged);
}

/// A six-digit code the Echo Show is told once: "Alexa, open Customer Display",
/// then the code, which is for the venue and the screen it was made for.
Future<void> linkEcho(BuildContext context, WidgetRef ref, String role, Future<void> Function() onChanged) async {
  try {
    final r = await ref.read(apiProvider).post('/till/play/alexa/link', {'role': role});
    if (!context.mounted) return;
    final say = '${r['say'] ?? 'Customer Display'}';
    final code = '${r['code']}';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Link an Echo Show: {0}', [_roleName(role)])),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('1. On the Echo Show, say "Alexa, open {0}".', [say])),
          const SizedBox(height: 6),
          Text(tr('2. When it asks for the code, say these six numbers:')),
          const SizedBox(height: 12),
          Center(child: SelectableText(code.split('').join(' '), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 4))),
          const SizedBox(height: 8),
          Text(tr('The code works for 15 minutes. If Alexa does not know that name, enable the skill in the Alexa app first.'), style: TextStyle(color: ctx.playQuiet, fontSize: 14)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Done')))],
      ),
    );
    await onChanged();
  } on TapApiError catch (e) {
    if (context.mounted) playSay(context, e.message);
  }
}
