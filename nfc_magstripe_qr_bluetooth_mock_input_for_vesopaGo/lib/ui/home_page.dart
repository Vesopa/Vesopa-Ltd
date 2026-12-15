/// The sim's one screen: what Go is asking for now, and four tabs: the
/// venue's cards (tap, swipe, QR), bank cards for test payments, the history,
/// and the reader itself.
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../main.dart';
import '../sim/cards.dart';
import '../sim/reader.dart';
import '../version.dart';
import 'qr_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 4, vsync: this);
  final reader = Sim.reader;
  Timer? _clock;
  StreamSubscription<ReaderJob>? _jobs;

  @override
  void initState() {
    super.initState();
    reader.addListener(_changed);
    // A new job: buzz, and show the tab that answers it.
    _jobs = reader.jobStarted.stream.listen((j) {
      unawaited(HapticFeedback.heavyImpact());
      _tabs.animateTo(j.kind == 'pay' ? 1 : 0);
    });
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (reader.waiting && mounted) setState(() {});
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    reader.removeListener(_changed);
    _clock?.cancel();
    unawaited(_jobs?.cancel());
    _tabs.dispose();
    super.dispose();
  }

  void _say(String? why) {
    if (why == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(why)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Vesopa Reader Sim', style: TextStyle(fontWeight: FontWeight.w800)),
          Text('${reader.readerName} · ${reader.readerId} · v$simAppVersion ($simAppBuild)', style: Theme.of(context).textTheme.bodySmall),
        ]),
        bottom: TabBar(controller: _tabs, isScrollable: true, tabAlignment: TabAlignment.start, tabs: const [
          Tab(icon: Icon(Icons.badge_outlined), text: 'Cards'),
          Tab(icon: Icon(Icons.credit_card), text: 'Payments'),
          Tab(icon: Icon(Icons.history), text: 'History'),
          Tab(icon: Icon(Icons.contactless_outlined), text: 'Reader'),
        ]),
      ),
      body: Column(children: [
        _StatusStrip(reader: reader),
        if (reader.job != null) _JobPanel(reader: reader, onSay: _say),
        Expanded(
          child: TabBarView(controller: _tabs, children: [
            _CardsTab(reader: reader, onSay: _say),
            _PaymentsTab(reader: reader, onSay: _say),
            _HistoryTab(reader: reader),
            _ReaderTab(reader: reader, onSay: _say),
          ]),
        ),
      ]),
    );
  }
}

// ---- Status ------------------------------------------------------------------

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.reader});
  final SimReader reader;

  @override
  Widget build(BuildContext context) {
    Widget chip(IconData icon, String text, bool on, {bool warn = false}) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Chip(
            visualDensity: VisualDensity.compact,
            avatar: Icon(icon, size: 16, color: on ? vesopaLime : (warn ? Colors.orangeAccent : Colors.white38)),
            label: Text(text, style: const TextStyle(fontSize: 12)),
          ),
        );
    return SizedBox(
      height: 48,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
        chip(Icons.link, reader.paired ? 'Paired with Go' : 'Not paired', reader.paired, warn: !reader.paired),
        chip(Icons.bluetooth, reader.bleClients > 0 ? 'Go connected' : (reader.bleAdvertising ? 'Bluetooth: findable' : 'Bluetooth off'), reader.bleAdvertising || reader.bleClients > 0),
        chip(Icons.wifi, reader.lanUp ? 'Wi-Fi link ${reader.ip ?? ''}' : 'Wi-Fi link off', reader.lanUp && reader.ip != null),
        chip(Icons.cloud_outlined, reader.liveLink ? 'Vesopa: live' : (reader.cloudOk ? 'Vesopa: polling' : (reader.venue ? 'Vesopa: offline' : 'Vesopa: not joined')), reader.cloudOk),
        chip(Icons.nfc, reader.phoneNfc ? 'NFC on' : 'NFC: pretend only', reader.phoneNfc),
        if (reader.role != 'till') chip(Icons.sensor_door_outlined, 'Role: ${reader.role.replaceAll('_', ' ')}', true),
      ]),
    );
  }
}

class _JobPanel extends StatelessWidget {
  const _JobPanel({required this.reader, required this.onSay});
  final SimReader reader;
  final void Function(String?) onSay;

  @override
  Widget build(BuildContext context) {
    final j = reader.job!;
    final t = Theme.of(context).textTheme;
    final waiting = j.state == JobState.waiting;
    final left = jobLimit - DateTime.now().difference(j.started);
    final status = j.result?['status'] as String?;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      color: waiting ? vesopaLime.withValues(alpha: 0.18) : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: waiting ? vesopaLime : Colors.white12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(waiting ? Icons.contactless : (status == 'approved' || status == 'read' ? Icons.check_circle : Icons.info_outline),
                color: waiting ? vesopaLime : null),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(waiting ? 'Go is asking: ${j.title}' : 'Last job: ${j.title}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  waiting
                      ? '${j.prompt} · ${left.inSeconds.clamp(0, 60)} s · ${j.fromCloud ? 'via Vesopa server' : 'via Wi-Fi'}'
                      : 'Answered: $status${j.result?['message'] != null ? ' · ${j.result!['message']}' : ''}',
                  style: t.bodySmall,
                ),
              ]),
            ),
          ]),
          if (waiting)
            Wrap(spacing: 4, children: [
              Text(
                j.kind == 'pay' ? 'Pick a bank card on Payments, or hold an NFC card to this phone.' : 'Tap or swipe a card below, show its QR, or hold an NFC card to this phone.',
                style: t.bodySmall?.copyWith(color: Colors.white70),
              ),
              TextButton(onPressed: () => reader.answer('cancelled', 'Cancelled on the reader'), child: const Text('Cancel')),
              TextButton(onPressed: () => reader.answer('timeout', 'No card was tapped.'), child: const Text('Time out')),
              TextButton(onPressed: () => reader.answer('error', 'Card read failed. Try again.'), child: const Text('Read error')),
            ]),
        ]),
      ),
    );
  }
}

// ---- Cards -------------------------------------------------------------------

class _CardsTab extends StatefulWidget {
  const _CardsTab({required this.reader, required this.onSay});
  final SimReader reader;
  final void Function(String?) onSay;

  @override
  State<_CardsTab> createState() => _CardsTabState();
}

class _CardsTabState extends State<_CardsTab> {
  CardKind? _filter;
  bool _loading = false;

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final why = await Sim.refreshCards();
    if (!mounted) return;
    setState(() => _loading = false);
    widget.onSay(why ?? 'Cards loaded from ${CardBook.venueName ?? 'the venue'}.');
  }

  Future<void> _add() async {
    final c = await showDialog<TestCard>(context: context, builder: (_) => const _AddCardDialog());
    if (c == null) return;
    await CardBook.addMine(c);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final all = [...CardBook.mine, ...CardBook.venue];
    final kinds = {for (final c in all) c.kind}.toList()..sort((a, b) => a.index.compareTo(b.index));
    final shown = [for (final c in all) if (_filter == null || c.kind == _filter) c];
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 96), children: [
        Row(children: [
          Expanded(
            child: Text(
              CardBook.venue.isEmpty
                  ? (widget.reader.venue ? 'Pull down to load the Kitchen\'s cards.' : 'Pair with Vesopa Go first (Cards › Vesopa Reader Connect › Add a reader), then the Kitchen\'s cards load here.')
                  : '${CardBook.venue.length} cards from ${CardBook.venueName ?? 'the venue'}${CardBook.mine.isEmpty ? '' : ', ${CardBook.mine.length} of yours'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (_loading) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          IconButton(tooltip: 'Load the venue\'s cards again', onPressed: _loading ? null : _refresh, icon: const Icon(Icons.refresh)),
          IconButton(tooltip: 'Add a card number', onPressed: _add, icon: const Icon(Icons.add_card)),
        ]),
        if (kinds.length > 1)
          Wrap(spacing: 6, children: [
            ChoiceChip(label: const Text('All'), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
            for (final k in kinds) ChoiceChip(label: Text(kindLabel(k)), selected: _filter == k, onSelected: (_) => setState(() => _filter = k)),
          ]),
        const SizedBox(height: 8),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              const Icon(Icons.style_outlined, size: 48),
              const SizedBox(height: 8),
              const Text('No cards yet', textAlign: TextAlign.center),
              const SizedBox(height: 8),
              FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add a card number')),
            ]),
          ),
        for (final c in shown) _CardTile(card: c, reader: widget.reader, onSay: widget.onSay, onChanged: () => setState(() {})),
      ]),
    );
  }
}

/// A card that can be tapped (the button), swiped (drag it sideways like a
/// stripe through a reader), shown as a QR, or checked on the server.
class _CardTile extends StatefulWidget {
  const _CardTile({required this.card, required this.reader, required this.onSay, required this.onChanged});
  final TestCard card;
  final SimReader reader;
  final void Function(String?) onSay;
  final VoidCallback onChanged;

  @override
  State<_CardTile> createState() => _CardTileState();
}

class _CardTileState extends State<_CardTile> {
  double _drag = 0;

  Color get _tone => switch (widget.card.kind) {
        CardKind.gift => const Color(0xFF7A3E9D),
        CardKind.staff => const Color(0xFF1F5F8B),
        CardKind.gym => const Color(0xFFB4541A),
        CardKind.membership => const Color(0xFF8B6B12),
        CardKind.loyalty => vesopaDeepLime,
        CardKind.other => const Color(0xFF444A42),
      };

  void _send(ReadVia via) {
    unawaited(HapticFeedback.mediumImpact());
    widget.onSay(widget.reader.present(widget.card, via));
  }

  Future<void> _check() async {
    final c = widget.card;
    final office = CardBook.venueName;
    if (office == null) return widget.onSay('Load the venue\'s cards first.');
    final server = widget.reader.server;
    final path = c.kind == CardKind.gift
        ? '/api/gift-cards/lookup?office=${Uri.encodeQueryComponent(office)}&code=${Uri.encodeQueryComponent(c.number)}'
        : '/api/loyalty/card?office=${Uri.encodeQueryComponent(office)}&number=${Uri.encodeQueryComponent(c.number)}';
    String text;
    try {
      final res = await http.get(Uri.parse('$server$path'), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 10));
      final j = jsonDecode(res.body);
      if (res.statusCode != 200) {
        text = j is Map && j['error'] != null ? '${j['error']}' : 'Not found (${res.statusCode})';
      } else if (c.kind == CardKind.gift) {
        final bal = (j['available_minor'] ?? j['balance_minor'] ?? 0) as num;
        text = '${money(bal.toInt(), '${j['currency'] ?? 'GBP'}')} on the card${j['expired'] == true ? ', expired' : ''} (${j['status'] ?? 'active'})';
      } else {
        text = '${j['name'] ?? 'Member'}: ${j['points_balance'] ?? j['points'] ?? 0} points${j['membership_expiry'] != null ? ', member to ${j['membership_expiry']}' : ''}';
      }
    } catch (e) {
      text = 'Could not check it: $e';
    }
    widget.onSay(text);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.card;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        // A swipe: drag the card sideways, like a stripe through a reader.
        onHorizontalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dx).clamp(-120.0, 120.0)),
        onHorizontalDragEnd: (d) {
          final swiped = _drag.abs() > 80 || d.velocity.pixelsPerSecond.dx.abs() > 900;
          setState(() => _drag = 0);
          if (swiped) _send(ReadVia.swipe);
        },
        onHorizontalDragCancel: () => setState(() => _drag = 0),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          transform: Matrix4.translationValues(_drag, 0, 0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(colors: [_tone, Color.lerp(_tone, Colors.black, 0.45)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // The magnetic stripe.
            Container(height: 14, margin: const EdgeInsets.only(top: 12), color: Colors.black87),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 6, 4),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.number, style: t.titleLarge?.copyWith(color: Colors.white, fontFamily: 'monospace', letterSpacing: 1.5)),
                    Text(c.subtitle, style: t.bodySmall?.copyWith(color: Colors.white70)),
                    if (!c.numberPassesServer)
                      Text('Read jobs via the server send tag id ${c.uid}', style: t.labelSmall?.copyWith(color: Colors.white54)),
                  ]),
                ),
                if (c.mine)
                  IconButton(
                    tooltip: 'Remove',
                    color: Colors.white70,
                    onPressed: () async {
                      await CardBook.removeMine(c.number);
                      widget.onChanged();
                    },
                    icon: const Icon(Icons.delete_outline),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: vesopaInk),
                  onPressed: () => _send(ReadVia.tap),
                  icon: const Icon(Icons.contactless),
                  label: const Text('Tap'),
                ),
                const SizedBox(width: 6),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => _send(ReadVia.swipe),
                  icon: const Icon(Icons.swipe),
                  label: const Text('Swipe'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => QrPage(card: c))),
                  icon: const Icon(Icons.qr_code_2),
                  label: const Text('QR'),
                ),
                const Spacer(),
                if (c.kind != CardKind.staff)
                  IconButton(tooltip: 'Check it on the server', color: Colors.white, onPressed: _check, icon: const Icon(Icons.search)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _AddCardDialog extends StatefulWidget {
  const _AddCardDialog();

  @override
  State<_AddCardDialog> createState() => _AddCardDialogState();
}

class _AddCardDialogState extends State<_AddCardDialog> {
  final _number = TextEditingController();
  final _name = TextEditingController();
  CardKind? _kind;

  @override
  Widget build(BuildContext context) {
    final guess = CardBook.guess(_number.text.trim());
    final kind = _kind ?? guess;
    return AlertDialog(
      title: const Text('Add a card number'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _number,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Card number', helperText: 'Staff 9999…, loyalty 9998…, gift 9878… by default'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<CardKind>(
            initialValue: kind,
            decoration: const InputDecoration(labelText: 'Kind'),
            items: [for (final k in CardKind.values) DropdownMenuItem(value: k, child: Text(kindLabel(k)))],
            onChanged: (k) => setState(() => _kind = k),
          ),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Label (optional)')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final n = _number.text.trim().replaceAll(RegExp(r'^[;%B]+|\?.*$'), '');
            if (n.length < 4) return;
            Navigator.pop(context, TestCard(kind: kind, number: n, name: _name.text.trim().isEmpty ? null : _name.text.trim(), mine: true));
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}

// ---- Payments ----------------------------------------------------------------

class _PaymentsTab extends StatelessWidget {
  const _PaymentsTab({required this.reader, required this.onSay});
  final SimReader reader;
  final void Function(String?) onSay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 96), children: [
      Text(
        'Test payments only: the real Vesopa Reader is not a certified terminal, so nothing reaches a bank. '
        'Start one in Go (Card, or the Vesopa Reader Training key), then pick a card here.',
        style: t.bodySmall,
      ),
      const SizedBox(height: 8),
      for (final c in bankCards)
        Card(
          child: ListTile(
            leading: Icon(c.wallet ? Icons.phone_iphone : Icons.credit_card, color: c.declines ? Colors.redAccent : vesopaLime),
            title: Text(c.title),
            subtitle: Text('${c.declines ? 'Declines' : 'Approves'} · expires ${c.expiry}'),
            trailing: const Icon(Icons.contactless),
            onTap: () {
              unawaited(HapticFeedback.mediumImpact());
              onSay(reader.payWith(c));
            },
          ),
        ),
    ]);
  }
}

// ---- History -----------------------------------------------------------------

class _HistoryTab extends StatelessWidget {
  const _HistoryTab({required this.reader});
  final SimReader reader;

  @override
  Widget build(BuildContext context) {
    if (reader.events.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('What Go asks for and what the sim sends shows here.', textAlign: TextAlign.center)));
    }
    String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')}';
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: reader.events.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final e = reader.events[i];
        return ListTile(
          dense: true,
          leading: Icon(e.ok ? Icons.check_circle_outline : Icons.error_outline, color: e.ok ? vesopaLime : Colors.orangeAccent),
          title: Text(e.text),
          subtitle: e.detail == null ? null : Text(e.detail!),
          trailing: Text(hm(e.at), style: Theme.of(context).textTheme.labelSmall),
        );
      },
    );
  }
}

// ---- Reader ------------------------------------------------------------------

class _ReaderTab extends StatelessWidget {
  const _ReaderTab({required this.reader, required this.onSay});
  final SimReader reader;
  final void Function(String?) onSay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget row(String k, String v) => ListTile(dense: true, title: Text(k), trailing: Text(v, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)));
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 96), children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Add this sim to Vesopa Go', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('1. On the iPhone, open Vesopa Go signed in to The Vesopa Kitchen.\n'
                '2. Cards › Vesopa Reader Connect › Add a reader. Keep this phone close.\n'
                '3. Pick "Vesopa Reader", then the Wi-Fi (any: this phone uses its own).\n'
                '4. Go pairs it. The Kitchen\'s cards then load on the Cards tab.\n'
                'Best with both phones on the same Wi-Fi: then card numbers go straight across. Otherwise everything goes through the Vesopa server.'),
          ]),
        ),
      ),
      Card(
        child: Column(children: [
          row('App version', '$simAppVersion ($simAppBuild)'),
          row('Reader id', reader.readerId),
          row('Name', reader.readerName),
          row('Firmware (copied)', simFirmware),
          row('Paired with a Go device', reader.paired ? 'Yes' : 'No'),
          row('Joined a venue', reader.venue ? (CardBook.venueName ?? 'Yes') : 'No'),
          row('Server', reader.server.replaceFirst('https://', '')),
          row('Wi-Fi', reader.ssid.isEmpty ? '-' : reader.ssid),
          row('This phone\'s address', reader.ip ?? '-'),
          row('Live link', reader.liveLink ? 'Open' : (reader.cloudOk ? 'Polling' : 'Closed')),
          row('Role (back office)', reader.role),
        ]),
      ),
      SwitchListTile(
        title: const Text('NFC board answering'),
        subtitle: const Text('Off: Go hears the reader\'s NFC board is not answering, as with a loose wire.'),
        value: reader.nfcBoard,
        onChanged: (v) {
          reader.nfcBoard = v;
          reader.touchInfo();
        },
      ),
      for (final e in Sim.problems.entries)
        ListTile(leading: const Icon(Icons.warning_amber, color: Colors.orangeAccent), title: Text(e.key), subtitle: Text(e.value)),
      if (reader.cloudError != null && reader.venue)
        ListTile(leading: const Icon(Icons.cloud_off), title: const Text('Vesopa server'), subtitle: Text(reader.cloudError!)),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: () async {
          final yes = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('Forget the pairing?'),
              content: const Text('Like holding the reader\'s BOOT button for 5 seconds: it forgets the Wi-Fi, the venue and the Go device. Add it again from Vesopa Go afterwards.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Forget')),
              ],
            ),
          );
          if (yes == true) {
            await reader.forget();
            onSay('Forgotten. Add it again from Vesopa Go.');
          }
        },
        icon: const Icon(Icons.restart_alt),
        label: const Text('Forget pairing (BOOT 5 s)'),
      ),
    ]);
  }
}
