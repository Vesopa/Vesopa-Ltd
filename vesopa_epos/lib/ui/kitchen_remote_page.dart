import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/kitchen_remote.dart';
import '../main.dart' show apiBaseProvider, servedByProvider, sessionProvider;
import 'theme.dart';
import 'widgets/pos_message.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// The till's client for its venue's kitchen.
final kitchenRemoteProvider = Provider<KitchenRemote>(
  (ref) => KitchenRemote(
    apiBase: ref.watch(apiBaseProvider),
    terminalToken: ref.watch(sessionProvider).terminalToken,
  ),
);

/// Open the kitchen remote: the screen's settings, and the orders on it.
Future<void> showKitchenRemote(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute(builder: (_) => const KitchenRemotePage()));

/// Running the kitchen screen from the till (2026-10-17).
///
/// For a kitchen screen on a TV that nobody can touch: "The problem mate not
/// touch screen". The top is the screen's size and touch, the rest is the
/// board with the keys the screen would have: Done, Rush and Recall.
class KitchenRemotePage extends ConsumerStatefulWidget {
  const KitchenRemotePage({super.key});

  @override
  ConsumerState<KitchenRemotePage> createState() => _KitchenRemotePageState();
}

class _KitchenRemotePageState extends ConsumerState<KitchenRemotePage> {
  List<RemoteTicket>? _tickets;
  String? _error;
  final Set<String> _busy = {};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    // The screens push to each other; the till asks every few seconds, which
    // is quick enough for a page somebody is looking at.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final tickets = await ref.read(kitchenRemoteProvider).board();
      if (mounted) setState(() {
        _tickets = tickets;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> _act(RemoteTicket t, Future<void> Function() action) async {
    setState(() => _busy.add(t.id));
    try {
      await action();
      await _load();
    } catch (e) {
      if (mounted) {
        PosMessenger.error(context, '$e'.replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(t.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final remote = ref.watch(kitchenRemoteProvider);
    final by = ref.watch(servedByProvider);
    final tickets = _tickets;
    final open = tickets?.where((t) => t.open).toList() ?? const [];
    final done = tickets?.where((t) => !t.open).toList() ?? const [];

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Kitchen Screen')),
        actions: [
          IconButton(
            tooltip: tr('Refresh'),
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: !remote.canUse
          ? _Notice(
              tr('This till needs to be signed in again before it can run the kitchen screen.'),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const KitchenScreenSettingsCard(),
                const SizedBox(height: 14),
                // What the kitchen screen shows, for one nobody touches.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(tr('Show on the kitchen screen:'), style: TextStyle(fontWeight: FontWeight.w700)),
                    for (final t in [('open', tr('Open orders')), ('counts', tr('Counts')), ('stock', tr('Stock')), ('completed', tr('Completed'))])
                      OutlinedButton(
                        onPressed: () async {
                          try {
                            await remote.showTab(t.$1);
                            if (context.mounted) PosMessenger.info(context, tr('Kitchen screen: {0}', [t.$2]));
                          } catch (e) {
                            if (context.mounted) PosMessenger.error(context, '$e'.replaceFirst('Bad state: ', ''));
                          }
                        },
                        child: Text(t.$2),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  tr('On the kitchen screen now ({0})', [open.length]),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                if (_error != null) _Notice(_error!),
                if (tickets == null && _error == null)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                if (tickets != null && open.isEmpty)
                  _Notice(tr('Nothing waiting in the kitchen.')),
                for (final t in open)
                  _TicketRow(
                    ticket: t,
                    busy: _busy.contains(t.id),
                    primaryLabel: tr('Done'),
                    primaryIcon: Icons.check,
                    onPrimary: () => _act(t, () => remote.bump(t.id, by: by)),
                    onRush: () => _act(t, () => remote.rush(t.id, !t.rushed)),
                  ),
                if (done.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text(
                    tr('Completed in the last hour ({0})', [done.length]),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  for (final t in done)
                    _TicketRow(
                      ticket: t,
                      busy: _busy.contains(t.id),
                      primaryLabel: tr('Recall'),
                      primaryIcon: Icons.undo,
                      onPrimary: () => _act(t, () => remote.recall(t.id, by: by)),
                    ),
                ],
              ],
            ),
    );
  }
}

class _TicketRow extends StatelessWidget {
  const _TicketRow({
    required this.ticket,
    required this.busy,
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onPrimary,
    this.onRush,
  });

  final RemoteTicket ticket;
  final bool busy;
  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback onPrimary;
  final VoidCallback? onRush;

  @override
  Widget build(BuildContext context) {
    final age = ticket.placedAt == null
        ? ''
        : '${DateTime.now().difference(ticket.placedAt!).inMinutes} min';
    final items = ticket.lines
        .where((l) => !l.isModifier)
        .map((l) => '${l.quantity % 1 == 0 ? l.quantity.toInt() : l.quantity} ${l.name}')
        .join(', ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: ticket.rushed ? Pos.red.withValues(alpha: 0.08) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      ticket.title,
                      if (ticket.ticketNo != null) 'Order ${ticket.ticketNo}',
                      if (age.isNotEmpty) age,
                      if (ticket.rushed) 'RUSH',
                    ].join('  ·  '),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    items,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              )
            else ...[
              if (onRush != null)
                OutlinedButton(
                  onPressed: onRush,
                  child: Text(ticket.rushed ? tr('Unrush') : tr('Rush')),
                ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: onPrimary,
                icon: Icon(primaryIcon),
                label: Text(primaryLabel),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(110, 48),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The kitchen screens' size, zoom and touch: the venue's default and each
/// named screen. On the Kitchen Screen page and in the till's settings.
class KitchenScreenSettingsCard extends ConsumerStatefulWidget {
  const KitchenScreenSettingsCard({super.key});

  @override
  ConsumerState<KitchenScreenSettingsCard> createState() =>
      _KitchenScreenSettingsCardState();
}

class _KitchenScreenSettingsCardState
    extends ConsumerState<KitchenScreenSettingsCard> {
  KitchenDisplaySettings? _settings;
  String? _error;

  /// -1 is the venue's default; otherwise a named screen's id.
  int _target = -1;
  bool _saving = false;

  final _note = TextEditingController();
  bool _noteFilled = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// The kitchen widgets and the note are venue-wide, whichever screen is
  /// chosen above.
  Future<void> _saveWidgets({List<String>? tiles, String? note}) async {
    setState(() => _saving = true);
    try {
      await ref.read(kitchenRemoteProvider).setVenue(tiles: tiles, note: note);
      await _load();
      if (note != null && mounted) PosMessenger.info(context, tr('Sent to the kitchen screen.'));
    } catch (e) {
      if (mounted) PosMessenger.error(context, '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await ref.read(kitchenRemoteProvider).display();
      if (mounted) setState(() {
        _settings = s;
        _error = null;
        if (!_noteFilled) {
          _note.text = s.note;
          _noteFilled = true;
        }
        if (_target != -1 && !s.screens.any((x) => x.id == _target)) _target = -1;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Bad state: ', ''));
    }
  }

  KitchenScreenEntry? get _screen {
    final s = _settings;
    if (s == null || _target == -1) return null;
    for (final x in s.screens) {
      if (x.id == _target) return x;
    }
    return null;
  }

  /// What the chosen target actually draws with, the venue's filled in.
  KitchenDisplay get _effective {
    final venue = _settings!.venue;
    final own = _screen?.display;
    return KitchenDisplay(
      tvSize: own?.tvSize ?? venue.tvSize,
      zoom: own?.zoom ?? venue.zoom,
      touch: own?.touch ?? venue.touch,
    );
  }

  /// Name the chosen kitchen, set its sites, or add a kitchen (2026-11-04).
  Future<void> _kitchen(Future<void> Function(KitchenRemote r) act) async {
    setState(() => _saving = true);
    try {
      await act(ref.read(kitchenRemoteProvider));
      await _load();
    } catch (e) {
      if (mounted) PosMessenger.error(context, '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _askName(String title, String initial) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 80,
          decoration: InputDecoration(hintText: tr('Main kitchen, Lounge kitchen, Pizza oven')),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('Save'))),
        ],
      ),
    ).whenComplete(c.dispose);
  }

  Future<void> _save({String? tvSize, int? zoom, bool? touch, bool useVenue = false}) async {
    final remote = ref.read(kitchenRemoteProvider);
    setState(() => _saving = true);
    try {
      if (_target == -1) {
        await remote.setVenue(tvSize: tvSize, zoom: zoom, touch: touch);
      } else {
        await remote.setScreen(
          _target,
          tvSize: tvSize,
          zoom: zoom,
          touch: touch,
          useVenue: useVenue,
        );
      }
      await _load();
    } catch (e) {
      if (mounted) PosMessenger.error(context, '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.tv),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('Kitchen screen size and touch'),
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                if (_saving)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tr('Changes show on the kitchen screen straight away. For a TV, pick its size; turn touch off when nobody can tap it, and run it from here instead.'),
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            if (_error != null) _Notice(_error!),
            if (s == null && _error == null)
              const Center(child: CircularProgressIndicator()),
            if (s != null) ...[
              if (s.screens.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(tr('All screens (venue default)')),
                      selected: _target == -1,
                      onSelected: (_) => setState(() => _target = -1),
                    ),
                    for (final x in s.screens)
                      ChoiceChip(
                        label: Text(x.name),
                        selected: _target == x.id,
                        onSelected: (_) => setState(() => _target = x.id),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 18),
                      label: Text(tr('Add a kitchen')),
                      onPressed: _saving
                          ? null
                          : () async {
                              final name = await _askName(tr('New kitchen'), '');
                              if (name != null && name.isNotEmpty) await _kitchen((r) => r.addScreen(name));
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ] else ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.add),
                    label: Text(tr('Add a named kitchen')),
                    onPressed: _saving
                        ? null
                          : () async {
                              final name = await _askName(tr('New kitchen'), '');
                              if (name != null && name.isNotEmpty) await _kitchen((r) => r.addScreen(name));
                            },
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_screen case final k?) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(k.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.edit, size: 18),
                      label: Text(tr('Rename')),
                      onPressed: _saving
                          ? null
                          : () async {
                              final name = await _askName(tr('Rename kitchen'), k.name);
                              if (name != null && name.isNotEmpty && name != k.name) {
                                await _kitchen((r) => r.nameScreen(k.id, name: name));
                              }
                            },
                    ),
                  ],
                ),
                if (s.sites.isNotEmpty) ...[
                  Text(tr('Sites it cooks for'), style: TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    k.sites.isEmpty
                        ? tr('Every site. Tick sites to send only their orders here.')
                        : tr('Orders from these sites\' tills come to {0}.', [k.name]),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final site in s.sites)
                        FilterChip(
                          label: Text(site.name),
                          selected: k.sites.contains(site.id),
                          onSelected: _saving
                              ? null
                              : (on) => _kitchen((r) => r.nameScreen(k.id, sites: {
                                    for (final id in k.sites)
                                      if (id != site.id) id,
                                    if (on) site.id,
                                  })),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              ],
              if (_screen != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _screen!.display.usesVenue
                              ? tr('{0} uses the venue default.', [_screen!.name])
                              : tr('{0} has its own settings.', [_screen!.name]),
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                      if (!_screen!.display.usesVenue)
                        TextButton(
                          onPressed: _saving ? null : () => _save(useVenue: true),
                          child: Text(tr('Use venue default')),
                        ),
                    ],
                  ),
                ),
              Text(tr('Screen size'), style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in kitchenTvSizes.entries)
                    ChoiceChip(
                      label: Text(tr(e.value)),
                      selected: _effective.tvSize == e.key,
                      onSelected: _saving ? null : (_) => _save(tvSize: e.key),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(tr('Zoom'), style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(width: 12),
                  IconButton.filledTonal(
                    tooltip: tr('Smaller'),
                    icon: const Icon(Icons.remove),
                    onPressed: _saving || (_effective.zoom ?? 100) <= 50
                        ? null
                        : () => _save(zoom: ((_effective.zoom ?? 100) - 10).clamp(50, 300)),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      '${_effective.zoom ?? 100}%',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: tr('Bigger'),
                    icon: const Icon(Icons.add),
                    onPressed: _saving || (_effective.zoom ?? 100) >= 300
                        ? null
                        : () => _save(zoom: ((_effective.zoom ?? 100) + 10).clamp(50, 300)),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _saving || _effective.zoom == 100 ? null : () => _save(zoom: 100),
                    child: Text(tr('Reset')),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Touch screen')),
                subtitle: Text(
                  _effective.touch ?? true
                      ? tr('Staff can tap the screen, and this till can run it too.')
                      : tr('Fingers do nothing on the screen; a mouse still works, and this till runs it.'),
                ),
                value: _effective.touch ?? true,
                onChanged: _saving ? null : (on) => _save(touch: on),
              ),
              const Divider(height: 28),
              Text(tr('Kitchen widgets'), style: TextStyle(fontWeight: FontWeight.w700)),
              Text(
                tr('Along the top of every kitchen screen. All off unless you turn them on.'),
                style: TextStyle(fontSize: 12.5),
              ),
              for (final id in (s.tilesSupported.isEmpty ? kitchenTileNames.keys.toList() : s.tilesSupported))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(kitchenTileNames[id] ?? id),
                  value: s.tiles.contains(id),
                  onChanged: _saving
                      ? null
                      : (on) {
                          final order = s.tilesSupported.isEmpty ? kitchenTileNames.keys.toList() : s.tilesSupported;
                          _saveWidgets(tiles: [
                            for (final t in order)
                              if (t == id ? on == true : s.tiles.contains(t)) t,
                          ]);
                        },
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _note,
                      maxLength: 160,
                      decoration: InputDecoration(
                        labelText: tr('Note from the front'),
                        hintText: tr('86 salmon'),
                        helperText: tr('Shown when the note widget is on. Empty to clear.'),
                      ),
                      onSubmitted: (v) => _saveWidgets(note: v.trim()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _saving ? null : () => _saveWidgets(note: _note.text.trim()),
                    child: Text(tr('Send')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(text, style: const TextStyle(fontSize: 14)),
  );
}
