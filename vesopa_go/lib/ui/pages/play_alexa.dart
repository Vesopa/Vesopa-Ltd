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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../theme.dart';
import 'play_page.dart' show linkEcho;
import 'package:vesopa_go/l10n/tr.dart';

/// Where connecting starts: Amazon asks the person there.
const alexaConnectUrl = 'https://play.vesopa.com/alexa';

/// The same request on the web, for a device with no venue in Go.
const _webLink = 'https://backoffice.vesopaepos.com/alexa/link';

const _screens = [('kitchen', 'Kitchen Display'), ('customer', 'Customer Display'), ('nowplaying', 'Now playing screen')];
const _onScreen = Color(0xFFC6E24A); // Vesopa's lime, as an Echo's screen shows it

List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v as List?) ?? const []) if (x is Map) Map<String, dynamic>.from(x)];

void _say(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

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

/// The same request on the web page, for a device that is not in a venue.
Future<void> alexaOnTheWeb(Map<String, String> asked) =>
    launchUrl(Uri.parse(_webLink).replace(queryParameters: asked), mode: LaunchMode.externalApplication);

// ---------------------------------------------------------------------------
// The Vesopa Go icon joined to Alexa's.
// ---------------------------------------------------------------------------

/// Vesopa Go's icon and Alexa's, with a light running along the line between
/// them. Still when the device asks for less movement.
class AlexaPair extends StatefulWidget {
  const AlexaPair({super.key, this.size = 64});
  final double size;
  @override
  State<AlexaPair> createState() => _AlexaPairState();
}

class _AlexaPairState extends State<AlexaPair> with SingleTickerProviderStateMixin {
  late final AnimationController _run = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _run.stop();
    } else if (!_run.isAnimating) {
      _run.repeat();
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
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: tr('Vesopa Go and Alexa'),
      image: true,
      child: ExcludeSemantics(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _icon('assets/brand/go_mark.png'),
          SizedBox(
            width: widget.size * 0.6,
            height: widget.size,
            child: AnimatedBuilder(animation: _run, builder: (_, _) => CustomPaint(painter: _LinePainter(still ? null : _run.value))),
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Amazon's page: the new connection is on the list.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.onChanged());
  }

  Future<bool> _post(String path, [Map<String, Object?> body = const {}]) async {
    var ok = false;
    try {
      await ref.read(apiProvider).post('/till/play/alexa/$path', body);
      ok = true;
    } on TapApiError catch (e) {
      if (mounted) _say(context, e.message);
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

  Future<void> _linkWithCode() async {
    final role = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(tr('What should this Echo show?'), style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        ),
        for (final (id, name) in _screens) ListTile(leading: const Icon(Icons.tv_rounded), title: Text(tr(name)), onTap: () => Navigator.pop(ctx, id)),
      ])),
    );
    if (role != null && mounted) await linkEcho(context, ref, role, widget.onChanged);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alexa;
    final titles = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800);
    if (a == null) {
      return ListView(padding: widget.padding, children: [Card(child: ListTile(leading: const Icon(Icons.cloud_off_rounded), title: Text(tr('Needs the newest back office.'))))]);
    }
    final accounts = _list(a['accounts']);
    final devices = _list(a['devices']);
    final settings = a['settings'] is Map ? {...Map<String, dynamic>.from(a['settings'] as Map), ..._pending} : null;
    final on = accounts.isNotEmpty || devices.isNotEmpty;
    return ListView(padding: widget.padding, children: [
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _hero(context, on),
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
          Expanded(child: Text(tr('Echo screens'), style: titles)),
          TextButton.icon(onPressed: _linkWithCode, icon: const Icon(Icons.pin_rounded, size: 18), label: Text(tr('Link with a code'))),
        ]),
        const SizedBox(height: 8),
        if (devices.isEmpty)
          Card(child: ListTile(leading: const Icon(Icons.tv_off_rounded), title: Text(tr('No Echo yet')), subtitle: Text(tr('On an Echo Show, say "Alexa, open Vesopa Screen" and choose what it shows.'))))
        else
          Card(child: Column(children: [for (final d in devices) _echo(d)])),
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
          ])),
        ],
        const SizedBox(height: 24),
        Text(tr('What to touch and say'), style: titles),
        const SizedBox(height: 8),
        Card(child: Column(children: [
          for (final (icon, text) in [
            (Icons.swipe_right_rounded, tr('Swipe an order right when it is ready. Tap it to open it, hold it to hear it.')),
            (Icons.touch_app_rounded, tr('On the song: tap to pause, tap twice to like, swipe for the next one, drag the line to move through it.')),
            (Icons.speaker_group_rounded, tr('Tap the speaker\'s name to play somewhere else. Groups made in Google Home or the Alexa app show there too.')),
            (Icons.mic_rounded, tr('Say "Alexa, ask Vesopa Screen what\'s next" or "to play some jazz".')),
          ])
            ListTile(leading: Icon(icon), title: Text(text, style: const TextStyle(fontSize: 15))),
        ])),
      ]))),
    ]);
  }

  Widget _hero(BuildContext context, bool on) => Card(
        clipBehavior: Clip.antiAlias,
        color: Tp.ink,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
          child: Column(children: [
            const AlexaPair(size: 72),
            const SizedBox(height: 18),
            Text(on ? tr('Alexa is connected') : tr('Vesopa Play on Alexa'), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFF5F5F0), fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
            const SizedBox(height: 6),
            Text(
              on ? tr('Say "Alexa, open Vesopa Screen" on any Echo Show.') : tr('Kitchen orders, a collection screen or the music on an Echo Show, by voice or touch.'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFB8B8AE), fontSize: 15),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('alexa-connect'),
              style: FilledButton.styleFrom(backgroundColor: on ? Tp.inkRaised : Tp.brandLime, foregroundColor: on ? const Color(0xFFF5F5F0) : const Color(0xFF10130A)),
              onPressed: () => launchUrl(Uri.parse(alexaConnectUrl), mode: LaunchMode.inAppBrowserView),
              icon: const Icon(Icons.link_rounded),
              label: Text(on ? tr('Connect another account') : tr('Connect Alexa')),
            ),
          ]),
        ),
      );

  Widget _echo(Map<String, dynamic> d) => ListTile(
        key: ValueKey('alexa-echo-${d['id']}'),
        leading: const Icon(Icons.tv_rounded),
        title: Text('${d['name'] ?? 'Echo Show'}', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: DropdownButton<String>(
            isExpanded: true, // large text shortens the name, never the row
            value: _screens.any((s) => s.$1 == d['role']) ? '${d['role']}' : null,
            isDense: true,
            underline: const SizedBox.shrink(),
            items: [for (final (id, name) in _screens) DropdownMenuItem(value: id, child: Text(tr(name), maxLines: 1, overflow: TextOverflow.ellipsis))],
            onChanged: (v) {
              if (v != null && v != d['role']) unawaited(_post('devices/${d['id']}', {'role': v}));
            },
          )),
        ),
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
                Text(about, style: const TextStyle(color: Tp.muted, fontSize: 13)),
              ]),
            ),
          ),
        ),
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
                const Center(child: AlexaPair(size: 80)),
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
                Text(tr('This works on every Echo on that Amazon account, for anyone who can speak to it. Disconnect at any time here, under Vesopa Play.'), textAlign: TextAlign.center, style: const TextStyle(color: Tp.muted)),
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
