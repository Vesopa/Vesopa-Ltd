// Vesopa Play, Alexa (owner, 2026-12-22: "create the settings of Alexa inside
// Vesopa play settings", "follow venue choice").
//
// [AlexaSection] is the Alexa part of Vesopa Play: connect an Amazon account,
// what each Echo shows, how the screens look, movement and adverts. The back
// office and play.vesopa.com/alexa change the same settings (vesopa_server
// src/play_alexa.js).
//
// [AlexaAllowPage] is the other direction. The Alexa app opens
// https://play.vesopa.com/alexa/app when somebody enables the skill there, and
// on a phone with Go that address is Go itself (ui/deep_links.dart). Allow
// asks the back office for a code (POST /till/play/alexa/authorize) and hands
// it back to the Alexa app.
//
// Connect Alexa, pressed here, goes the way Spotify's does ([connectAlexa]):
// the Alexa app opens and asks, and the answer comes back to Go. No Vesopa
// sign-in and no venue to choose: this device is already in its venue. Without
// the Alexa app, Amazon's own sign-in asks instead.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../theme.dart';
import 'play_bits.dart';
import 'play_screens.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The same request on the web, for a device with no venue in Go.
const _webLink = 'https://backoffice.vesopaepos.com/alexa/link';

const _onScreen = Color(0xFFC6E24A); // Vesopa's lime, as an Echo's screen shows it

Color _colour(Object? hex, Color other) {
  final v = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch('${hex ?? ''}')?.group(1);
  return v == null ? other : Color(0xFF000000 | int.parse(v, radix: 16));
}

/// What the Alexa app asked for, when [uri] is its link into Go; else null.
Map<String, String>? alexaAsk(Uri uri) {
  if (uri.scheme != 'https' || uri.host != 'play.vesopa.com') return null;
  if (uri.path != '/alexa/app' && uri.path != '/alexa/app/') return null;
  return uri.queryParameters;
}

/// Amazon's answer to [connectAlexa], when [uri] is one; else null. The Alexa
/// app opens it at play.vesopa.com/alexa/app; a browser hands it over as
/// vesopago://alexa (vesopa_server src/alexa_site.js).
Map<String, String>? alexaAnswer(Uri uri) {
  final q = uri.queryParameters;
  if (alexaAsk(uri) == null && !(uri.scheme == 'vesopago' && uri.host == 'alexa')) return null;
  if (q.containsKey('client_id') || !q.containsKey('state')) return null;
  return q.containsKey('code') || q.containsKey('error') ? q : null;
}

/// Where connecting an Amazon account has got to.
enum AlexaStep { rest, asking, finishing, connected }

final alexaStep = ValueNotifier<AlexaStep>(AlexaStep.rest);

/// The last thing that went wrong, for the page to show; null when nothing has.
final alexaTrouble = ValueNotifier<String?>(null);

/// Opens Amazon's question. The answer may come back as a link into Go
/// (ui/deep_links.dart) or as the sign-in sheet's own; both end in
/// [finishAlexa]. [openApp] and [openSheet] are replaced in tests.
Future<void> connectAlexa(TapApi api, {Future<bool> Function(Uri)? openApp, Future<String> Function(String)? openSheet}) async {
  if (alexaStep.value == AlexaStep.finishing) return;
  alexaTrouble.value = null;
  alexaStep.value = AlexaStep.asking;
  try {
    final r = await api.post('/till/play/alexa/connect', const {});
    var opened = false;
    try {
      // Only an app may take it: a browser would show Amazon's web page and
      // lose the way back.
      opened = await (openApp ?? (u) => launchUrl(u, mode: LaunchMode.externalNonBrowserApplication))(Uri.parse('${r['app']}'));
    } on PlatformException {
      opened = false; // no Alexa app here
    }
    if (opened) return;
    final answer = Uri.parse(await (openSheet ?? (u) => FlutterWebAuth2.authenticate(url: u, callbackUrlScheme: 'vesopago'))('${r['web']}'));
    await finishAlexa(api, answer.queryParameters);
  } on PlatformException catch (e) {
    // Closed, or Go took the answer as a link while the sheet was open.
    if (alexaStep.value != AlexaStep.asking) return;
    alexaStep.value = AlexaStep.rest;
    if (e.code != 'CANCELED') alexaTrouble.value = tr('Amazon could not open here. Link an Echo with a code instead.');
  } on TapApiError catch (e) {
    alexaStep.value = AlexaStep.rest;
    alexaTrouble.value = e.message;
  }
}

String? _finished; // an answer that came both ways counts once

/// Amazon answered: the back office switches the skill on for that account.
Future<void> finishAlexa(TapApi api, Map<String, String> answer) async {
  final state = answer['state'];
  if (state == null || state == _finished) return;
  _finished = state;
  alexaTrouble.value = null;
  alexaStep.value = AlexaStep.finishing;
  try {
    final r = await api.post('/till/play/alexa/finish', {'state': state, if (answer['code'] != null) 'code': answer['code']});
    alexaStep.value = r['connected'] == true ? AlexaStep.connected : AlexaStep.rest;
  } on TapApiError catch (e) {
    alexaStep.value = AlexaStep.rest;
    alexaTrouble.value = e.message;
  }
}

/// The same request on the web page, for a device that is not in a venue.
Future<void> alexaOnTheWeb(Map<String, String> asked) =>
    launchUrl(Uri.parse(_webLink).replace(queryParameters: asked), mode: LaunchMode.externalApplication);

// ---------------------------------------------------------------------------
// The Vesopa Go icon joined to Alexa's.
// ---------------------------------------------------------------------------

/// Vesopa Go's icon and Alexa's, joined by a line. A light runs along it while
/// they are [connecting], and twice each time [found] goes up (an account or an
/// Echo has just connected); otherwise it rests (owner, 2026-12-22). Always
/// still when the device asks for less movement.
class AlexaPair extends StatefulWidget {
  const AlexaPair({super.key, this.size = 64, this.connecting = false, this.found = 0});
  final double size;
  final bool connecting;
  final int found;
  @override
  State<AlexaPair> createState() => _AlexaPairState();
}

class _AlexaPairState extends State<AlexaPair> with SingleTickerProviderStateMixin {
  late final AnimationController _run = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _move();
  }

  @override
  void didUpdateWidget(AlexaPair old) {
    super.didUpdateWidget(old);
    if (old.connecting != widget.connecting || old.found != widget.found) _move(news: widget.found > old.found);
  }

  void _move({bool news = false}) {
    _run.stop();
    _run.value = 0;
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (widget.connecting) {
      _run.repeat();
    } else if (news) {
      _run.repeat(count: 2).whenCompleteOrCancel(() {
        if (mounted && !widget.connecting) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  Widget _icon(String asset, {bool line = false}) => Container(
        width: widget.size,
        height: widget.size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: line ? Colors.white : Tp.inkDeep,
          borderRadius: BorderRadius.circular(widget.size * 0.23),
          border: line ? Border.all(color: const Color(0x2E9A9B93)) : null,
        ),
        child: Image.asset(asset, fit: BoxFit.cover),
      );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: tr('Vesopa Go and Alexa'),
      image: true,
      child: ExcludeSemantics(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _icon('assets/brand/go_mark.png'),
          SizedBox(
            width: widget.size * 0.6,
            height: widget.size,
            child: AnimatedBuilder(animation: _run, builder: (_, _) => CustomPaint(painter: _LinePainter(_run.isAnimating ? _run.value : null))),
          ),
          _icon('assets/play/alexa-logo.png', line: true),
        ]),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.t);
  final double? t;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final line = Paint()
      ..color = Tp.brandLime
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(3, y), Offset(size.width - 3, y), line);
    final at = t;
    if (at == null) return;
    final x = 3 + (size.width - 6) * Curves.easeInOut.transform(at);
    final fade = at < 0.15 ? at / 0.15 : (at > 0.85 ? (1 - at) / 0.15 : 1.0);
    canvas.drawCircle(Offset(x, y), 4, Paint()..color = Tp.brandLime.withValues(alpha: fade));
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.t != t;
}

// ---------------------------------------------------------------------------
// The Alexa part of Vesopa Play.
// ---------------------------------------------------------------------------

/// The Alexa settings, from Vesopa Play's settings or its screens.
Future<void> showAlexa(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AlexaPage()));

class AlexaPage extends ConsumerStatefulWidget {
  const AlexaPage({super.key});
  @override
  ConsumerState<AlexaPage> createState() => _AlexaPageState();
}

class _AlexaPageState extends ConsumerState<AlexaPage> {
  Map<String, dynamic>? _alexa;
  bool _asked = false;
  Timer? _again; // a new Echo appears by itself

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    playNudge.addListener(_nudged);
    _again = Timer.periodic(const Duration(seconds: 10), (_) => _load());
  }

  @override
  void dispose() {
    _again?.cancel();
    playNudge.removeListener(_nudged);
    super.dispose();
  }

  void _nudged() {
    if (const {'screens', 'settings'}.contains(playNudge.value.what)) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final a = await ref.read(apiProvider).getJson('/till/play/alexa');
      if (mounted) setState(() => _alexa = a);
    } catch (_) {
      // Asked again in ten seconds; an older back office has no Alexa.
    }
    if (mounted && !_asked) setState(() => _asked = true);
  }

  @override
  Widget build(BuildContext context) => Theme(
        // The accent as words is 1.9:1 on Day's white: its darker ink instead.
        data: Theme.of(context).copyWith(textButtonTheme: TextButtonThemeData(style: (Theme.of(context).textButtonTheme.style ?? const ButtonStyle()).copyWith(foregroundColor: WidgetStatePropertyAll(context.playInk)))),
        child: Scaffold(
          appBar: AppBar(toolbarHeight: 64, titleSpacing: 4, title: Text(tr('Alexa'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.4))),
          body: !_asked ? const Center(child: CircularProgressIndicator()) : AlexaSection(alexa: _alexa, onChanged: _load, padding: EdgeInsets.all(MediaQuery.sizeOf(context).width >= 840 ? 28 : 16)),
        ),
      );
}

class AlexaSection extends ConsumerStatefulWidget {
  const AlexaSection({super.key, required this.alexa, required this.onChanged, required this.padding});
  final Map<String, dynamic>? alexa;
  final Future<void> Function() onChanged;
  final EdgeInsets padding;
  @override
  ConsumerState<AlexaSection> createState() => _AlexaSectionState();
}

class _AlexaSectionState extends ConsumerState<AlexaSection> with WidgetsBindingObserver {
  /// A change on its way to the back office, shown at once.
  Map<String, Object> _pending = const {};
  int _found = 0; // accounts and Echos that arrived while this was open
  Timer? _waiting;

  static Set<String> _ids(Map<String, dynamic>? a) => {
        for (final x in playList(a?['accounts'])) 'account ${x['id']}',
        for (final x in playList(a?['devices'])) 'echo ${x['id']}',
      };

  void _stepped() {
    if (alexaStep.value == AlexaStep.connected) {
      alexaStep.value = AlexaStep.rest;
      unawaited(widget.onChanged());
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    alexaStep.addListener(_stepped);
  }

  @override
  void didUpdateWidget(AlexaSection old) {
    super.didUpdateWidget(old);
    if (old.alexa == null || widget.alexa == null) return;
    final had = _ids(old.alexa);
    if (_ids(widget.alexa).any((id) => !had.contains(id))) _found++;
  }

  @override
  void dispose() {
    _waiting?.cancel();
    alexaStep.removeListener(_stepped);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back in Go: the new connection is on the list. Back without an answer (the
  /// Alexa app was left another way), it stops waiting after a moment.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(widget.onChanged());
    _waiting?.cancel();
    _waiting = Timer(const Duration(seconds: 4), () {
      if (alexaStep.value == AlexaStep.asking) alexaStep.value = AlexaStep.rest;
    });
  }

  Future<bool> _post(String path, [Map<String, Object?> body = const {}]) async {
    var ok = false;
    try {
      await ref.read(apiProvider).post('/till/play/alexa/$path', body);
      ok = true;
    } on TapApiError catch (e) {
      if (mounted) playSay(context, e.message);
    }
    await widget.onChanged();
    return ok;
  }

  Future<void> _set(String key, Object value) async {
    setState(() => _pending = {..._pending, key: value});
    await _post('settings', {key: value});
    if (mounted) setState(() => _pending = {..._pending}..remove(key));
  }

  Future<bool> _sure(String title, String text, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
          ],
        ),
      ) ??
      false;

  Future<void> _disconnect(Map<String, dynamic> a) async {
    if (await _sure(tr('Disconnect {0}?', ['Alexa']), tr('Every Echo on that Amazon account stops showing this venue straight away.'), tr('Disconnect'))) {
      await _post('accounts/${a['id']}/disconnect');
    }
  }

  Future<void> _unlink(Map<String, dynamic> d) async {
    if (await _sure(tr('Unlink {0}?', ['${d['name']}']), tr('It stops showing this venue straight away.'), tr('Unlink'))) {
      await _post('devices/${d['id']}/unlink');
    }
  }

  Future<void> _rename(Map<String, dynamic> d) async {
    final name = await showDialog<String>(context: context, builder: (_) => _NameDialog(name: '${d['name'] ?? ''}'));
    if (name != null && name.trim().isNotEmpty) await _post('devices/${d['id']}', {'name': name.trim()});
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alexa;
    final titles = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800);
    if (a == null) {
      return ListView(padding: widget.padding, children: [Card(child: ListTile(leading: const Icon(Icons.cloud_off_rounded), title: Text(tr('Needs the newest back office.'))))]);
    }
    final accounts = playList(a['accounts']);
    final devices = playList(a['devices']);
    final settings = a['settings'] is Map ? {...Map<String, dynamic>.from(a['settings'] as Map), ..._pending} : null;
    final on = accounts.isNotEmpty || devices.isNotEmpty;
    return ListView(padding: widget.padding, children: [
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListenableBuilder(listenable: Listenable.merge([alexaStep, alexaTrouble]), builder: (context, _) => _hero(context, on, accounts.isNotEmpty)),
        if (accounts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(child: Column(children: [
            for (final x in accounts)
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: Text(tr('Amazon account connected')),
                subtitle: Text([x['linked_by'], '${x['linked_at'] ?? ''}'.split('T').first].where((v) => '${v ?? ''}'.isNotEmpty).join(' · ')),
                trailing: TextButton(key: ValueKey('alexa-disconnect-${x['id']}'), onPressed: () => _disconnect(x), child: Text(tr('Disconnect'))),
              ),
          ])),
        ],
        const SizedBox(height: 24),
        Row(children: [
          Expanded(child: Text(tr('Your Echos'), style: titles)),
          TextButton.icon(onPressed: () => linkEchoWithCode(context, ref, widget.onChanged), icon: const Icon(Icons.pin_rounded, size: 18), label: Text(tr('Link with a code'))),
        ]),
        const SizedBox(height: 8),
        if (devices.isEmpty)
          Card(child: ListTile(leading: const Icon(Icons.tv_off_rounded), title: Text(tr('No Echo yet')), subtitle: Text(tr('Say "Alexa, open Vesopa Screen" to each Echo once. It appears here, and you choose what it shows.'))))
        else
          Card(child: Column(children: [for (final d in devices) _echo(d, playList(a['tills']))])),
        if (settings != null) ...[
          const SizedBox(height: 24),
          Text(tr('How the screens look'), style: titles),
          const SizedBox(height: 10),
          _looks(a, settings),
          const SizedBox(height: 12),
          Card(child: Column(children: [
            SwitchListTile(
              key: const ValueKey('alexa-motion'),
              value: settings['motion'] != false,
              onChanged: (v) => _set('motion', v),
              title: Text(tr('Movement')),
              subtitle: Text(tr('New orders slide in and the icon draws itself')),
            ),
            SwitchListTile(
              key: const ValueKey('alexa-adverts'),
              value: settings['adverts'] != false,
              onChanged: (v) => _set('adverts', v),
              title: Text(tr('Adverts')),
              subtitle: Text(tr('Your customer display adverts play on Echos too')),
            ),
            if (settings.containsKey('sounds'))
              SwitchListTile(
                key: const ValueKey('alexa-sounds'),
                value: settings['sounds'] != false,
                onChanged: (v) => _set('sounds', v),
                title: Text(tr('New order bell')),
                subtitle: Text(tr('A Kitchen Display rings once when an order comes in')),
              ),
            if (settings.containsKey('locked'))
              SwitchListTile(
                key: const ValueKey('alexa-locked'),
                value: settings['locked'] == true,
                onChanged: (v) => _set('locked', v),
                title: Text(tr('Lock the customer display')),
                subtitle: Text(tr('Nobody can change a customer\'s Echo by speaking to it')),
              ),
          ])),
        ],
        const SizedBox(height: 24),
        Text(tr('Say it your way'), style: titles),
        const SizedBox(height: 8),
        const _OwnWords(),
        const SizedBox(height: 24),
        Text(tr('What to touch and say'), style: titles),
        const SizedBox(height: 8),
        Card(child: Column(children: [
          for (final (icon, text) in [
            (Icons.swipe_right_rounded, tr('Swipe an order right when it is ready. Tap it to open it, hold it to hear it.')),
            (Icons.touch_app_rounded, tr('On the song: tap to pause, tap twice to like, swipe for the next one, drag the line to move through it.')),
            (Icons.speaker_group_rounded, tr('Tap the speaker\'s name to play somewhere else. Groups made in Google Home or the Alexa app show there too.')),
          ])
            ListTile(leading: Icon(icon), title: Text(text, style: const TextStyle(fontSize: 16))),
          const _WhatToSay(),
        ])),
      ]))),
    ]);
  }

  Widget _hero(BuildContext context, bool on, bool account) {
    final busy = alexaStep.value != AlexaStep.rest;
    final trouble = alexaTrouble.value;
    return Card(
        clipBehavior: Clip.antiAlias,
        color: Tp.ink,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
          child: Column(children: [
            AlexaPair(size: 72, connecting: busy, found: _found),
            const SizedBox(height: 18),
            Text(busy ? tr('Connecting Alexa…') : on ? tr('Alexa is connected') : tr('Vesopa Play on Alexa'), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFF5F5F0), fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
            const SizedBox(height: 6),
            Text(
              busy ? tr('Say yes in the Alexa app. It brings you back here.') : on ? tr('Say "Alexa, open Vesopa Screen" on any Echo Show.') : tr('Kitchen orders, a collection screen or the music on an Echo Show, by voice or touch.'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFB8B8AE), fontSize: 15),
            ),
            if (trouble != null) ...[
              const SizedBox(height: 14),
              Text(trouble, key: const ValueKey('alexa-trouble'), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFFB4A8), fontSize: 15, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('alexa-connect'),
              style: FilledButton.styleFrom(
                backgroundColor: account ? Tp.inkRaised : Tp.brandLime,
                foregroundColor: account ? const Color(0xFFF5F5F0) : const Color(0xFF10130A),
                disabledBackgroundColor: Tp.inkRaised,
                disabledForegroundColor: const Color(0xFFB8B8AE),
              ),
              // While the Alexa app has the question it can be asked again.
              onPressed: alexaStep.value == AlexaStep.finishing ? null : () => connectAlexa(ref.read(apiProvider)),
              icon: const Icon(Icons.link_rounded),
              label: Text(account ? tr('Connect another account') : tr('Connect Alexa')),
            ),
          ]),
        ),
      );
  }

  Widget _echo(Map<String, dynamic> d, List<Map<String, dynamic>> tills) => EchoTile(
        device: d,
        tills: tills,
        onChanged: widget.onChanged,
        trailing: PopupMenuButton<String>(
          onSelected: (v) => v == 'name' ? _rename(d) : _unlink(d),
          itemBuilder: (_) => [
            PopupMenuItem(value: 'name', child: Text(tr('Rename'))),
            PopupMenuItem(value: 'unlink', child: Text(tr('Unlink'))),
          ],
        ),
      );

  Widget _looks(Map<String, dynamic> a, Map<String, dynamic> settings) {
    final venue = Map<String, dynamic>.from((a['venue_look'] as Map?) ?? const {});
    final name = ref.watch(tapProvider).venue?.name ?? tr('This venue');
    final own = settings['look'] == 'venue';
    final motion = settings['motion'] != false;
    final logo = '${venue['logo'] ?? ''}';
    return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: _LookCard(
        key: const ValueKey('alexa-look-vesopa'),
        title: 'Vesopa',
        about: tr('The Vesopa Go icon and lime'),
        accent: _onScreen,
        venue: name,
        motion: motion,
        selected: !own,
        onTap: () => _set('look', 'vesopa'),
      )),
      const SizedBox(width: 12),
      Expanded(child: _LookCard(
        key: const ValueKey('alexa-look-venue'),
        title: tr('Your venue'),
        about: tr('Your own logo and colour'),
        accent: _colour(venue['accent'], _onScreen),
        venue: name,
        logo: logo.startsWith('https://') ? logo : null,
        own: true,
        motion: motion,
        selected: own,
        onTap: () => _set('look', 'venue'),
      )),
    ]));
  }
}

/// A look to choose, on a small Echo Show: a kitchen with two orders. The
/// second slides in when Movement is on.
class _LookCard extends StatelessWidget {
  const _LookCard({super.key, required this.title, required this.about, required this.accent, required this.venue, required this.motion, required this.selected, required this.onTap, this.logo, this.own = false});
  final String title;
  final String about;
  final Color accent;
  final String venue;
  final String? logo;
  final bool own;
  final bool motion;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context) || !motion;
    Widget order(String number, Color colour) => Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: const Color(0xFF20201D), borderRadius: BorderRadius.circular(5), border: Border.all(color: colour)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(number, style: TextStyle(color: colour, fontSize: 13, height: 1.1, fontWeight: FontWeight.w800)),
            const SizedBox(height: 5),
            for (final w in const [0.8, 0.5])
              FractionallySizedBox(widthFactor: w, child: Container(height: 3, margin: const EdgeInsets.only(bottom: 4), color: const Color(0x66F5F5F0))),
          ]),
        );
    final words = Text(venue, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFFB8B8AE), fontSize: 10));
    return Semantics(
      button: true,
      selected: selected,
      label: '$title. $about',
      child: ExcludeSemantics(
        child: Card(
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: selected ? Tp.brandLime : const Color(0x339A9B93), width: selected ? 2 : 1)),
          child: InkWell(
            onTap: selected ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AspectRatio(
                  aspectRatio: 1.7,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: Tp.ink, borderRadius: BorderRadius.circular(8)),
                    child: Column(children: [
                      Row(children: [
                        if (!own) ...[ClipRRect(borderRadius: BorderRadius.circular(3), child: Image.asset('assets/brand/go_mark.png', width: 14, height: 14)), const SizedBox(width: 5)],
                        Text(tr('Orders'), style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: logo == null
                              ? words
                              : Align(alignment: Alignment.centerRight, child: Image.network(logo!, height: 16, fit: BoxFit.contain, errorBuilder: (_, _, _) => words)),
                        ),
                      ]),
                      const SizedBox(height: 7),
                      Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: order('12', Tp.amber)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey(still),
                            tween: Tween(begin: still ? 1 : 0, end: 1),
                            duration: Duration(milliseconds: still ? 0 : 650),
                            curve: Curves.easeOutCubic,
                            builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(24 * (1 - v), 0), child: child)),
                            child: order('13', accent),
                          ),
                        ),
                      ])),
                    ]),
                  ),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800))),
                  Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined, size: 20, color: selected ? Tp.brandLime : Tp.muted),
                ]),
                Text(about, style: TextStyle(color: context.playQuiet, fontSize: 14)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// What staff can say to an Echo: Alexa's own words, so they stay English.
class _WhatToSay extends StatelessWidget {
  const _WhatToSay();

  static const _words = [
    '"Alexa, ask Vesopa Screen to show the kitchen display"',
    '"Alexa, ask Vesopa Screen to show the customer display"',
    '"Alexa, ask Vesopa Screen what\'s next"',
    '"Alexa, tell Vesopa Screen order 12 is ready"',
    '"Alexa, ask Vesopa Screen how many orders are waiting"',
  ];

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(Icons.mic_rounded),
        title: Text(tr('What to say'), style: const TextStyle(fontSize: 16)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final w in _words) Padding(padding: const EdgeInsets.only(top: 6), child: Text(w, style: TextStyle(fontSize: 16, color: context.goText))),
          const SizedBox(height: 10),
          Text(tr('The bill shows as the till rings it up, with its total'), style: const TextStyle(fontSize: 15)),
          Text(tr('Orders ready for collection appear by themselves'), style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 8),
        ]),
      );
}

/// "Alexa, show me the customer display", with no skill named: Alexa lets a
/// person teach it that, in a routine, but not a skill. The words to copy.
class _OwnWords extends StatelessWidget {
  const _OwnWords();

  static const _pairs = [
    ('show me the customer display', 'ask Vesopa Screen to show the customer display'),
    ('show me the kitchen screen', 'ask Vesopa Screen to show the kitchen screen'),
  ];

  @override
  Widget build(BuildContext context) {
    Widget copy(String label, String words) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(color: context.playQuiet, fontSize: 14)),
              Text(words, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ])),
            IconButton(
              tooltip: tr('Copy'),
              icon: const Icon(Icons.copy_rounded, size: 20),
              onPressed: () {
                unawaited(Clipboard.setData(ClipboardData(text: words)));
                playSay(context, tr('Copied'));
              },
            ),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('It already knows "Alexa, ask Vesopa Screen to show the customer display". To say just "Alexa, show me the customer display", make a routine once in the Alexa app: More, Routines, +.'), style: const TextStyle(fontSize: 15)),
          for (final (say, does) in _pairs) ...[
            const Divider(height: 28),
            copy(tr('When you say (Voice)'), say),
            copy(tr('Alexa will (Add action, Customised)'), does),
          ],
          const SizedBox(height: 10),
          Text(tr('Under "Hear Alexa from", choose the device you speak to.'), style: TextStyle(color: context.playQuiet, fontSize: 14)),
        ]),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});
  final String name;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('Name this Echo')),
        content: TextField(controller: _name, autofocus: true, maxLength: 60, textCapitalization: TextCapitalization.sentences, onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, _name.text), child: Text(tr('Save'))),
        ],
      );
}

// ---------------------------------------------------------------------------
// "Connect Alexa?": the Alexa app asked, and Go answers.
// ---------------------------------------------------------------------------

class AlexaAllowPage extends ConsumerStatefulWidget {
  const AlexaAllowPage({super.key, required this.asked, this.open});
  final Map<String, String> asked;

  /// Opens the answer (the Alexa app claims the address). Replaced in tests.
  final Future<bool> Function(Uri url)? open;
  @override
  ConsumerState<AlexaAllowPage> createState() => _AlexaAllowPageState();
}

class _AlexaAllowPageState extends ConsumerState<AlexaAllowPage> {
  bool _busy = false;
  String? _error;

  Future<void> _answer(bool allow) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final r = await ref.read(apiProvider).post('/till/play/alexa/authorize', {...widget.asked, 'allow': allow});
      final url = Uri.parse('${r['url']}');
      final opened = await (widget.open ?? (Uri u) => launchUrl(u, mode: LaunchMode.externalApplication))(url);
      if (!mounted) return;
      if (opened) {
        Navigator.of(context).pop();
      } else {
        setState(() => _error = tr('The Alexa app did not open. Start again there.'));
      }
    } on TapApiError catch (e) {
      if (!mounted) return;
      if (allow) {
        setState(() => _error = e.message);
      } else {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final venue = ref.watch(tapProvider).venue?.name ?? '';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(child: AlexaPair(size: 80, connecting: _busy)),
                const SizedBox(height: 28),
                Text(tr('Connect {0} to Alexa?', [venue]), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                const SizedBox(height: 20),
                Card(child: Column(children: [
                  for (final (icon, text) in [
                    (Icons.soup_kitchen_rounded, tr('Show kitchen orders and mark them ready')),
                    (Icons.storefront_rounded, tr('Show order numbers to collect, and your adverts')),
                    (Icons.graphic_eq_rounded, tr('Play and change the venue\'s music')),
                  ])
                    ListTile(leading: Icon(icon), title: Text(text)),
                ])),
                const SizedBox(height: 12),
                Text(tr('This works on every Echo on that Amazon account, for anyone who can speak to it. Disconnect at any time here, under Vesopa Play.'), textAlign: TextAlign.center, style: TextStyle(color: context.playQuiet)),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Tp.danger, fontWeight: FontWeight.w600)),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  key: const ValueKey('alexa-allow'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: _busy ? null : () => _answer(true),
                  child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(tr('Allow')),
                ),
                const SizedBox(height: 8),
                TextButton(
                  key: const ValueKey('alexa-cancel'),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : () => _answer(false),
                  child: Text(tr('Cancel')),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
