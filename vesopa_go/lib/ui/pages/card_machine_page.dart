/// The card machine, as the till's card machine page: the venue's Dojo
/// machines with their status, which one this device sends payments to
/// (switch at any time, mid-service included), and Dojo's details as the till
/// shows them (environment, software house id, reseller id).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/api.dart';
import '../../data/connection.dart';
import '../../data/session.dart';
import '../../payments/payment_service.dart';
import '../../payments/teya_machine.dart';
import '../../payments/teya_sdk_mobile.dart';
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

const _machineKey = 'go_card_machine';

/// This device's card machine (a Dojo terminal id), or null for the venue's.
Future<String?> deviceMachine() async {
  try {
    final v = (await SharedPreferences.getInstance()).getString(_machineKey);
    return v == null || v.isEmpty ? null : v;
  } catch (_) {
    return null;
  }
}

Future<void> setDeviceMachine(String? id) async {
  try {
    final p = await SharedPreferences.getInstance();
    id == null ? await p.remove(_machineKey) : await p.setString(_machineKey, id);
  } catch (_) {}
}

class CardMachinePage extends ConsumerStatefulWidget {
  const CardMachinePage({super.key});
  @override
  ConsumerState<CardMachinePage> createState() => _CardMachinePageState();
}

class _CardMachinePageState extends ConsumerState<CardMachinePage> {
  Map<String, dynamic>? _list;
  String? _mine;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    final mine = await deviceMachine();
    try {
      final list = ref.read(tapProvider).demo
          ? {'environment': 'sandbox', 'default_terminal_id': 'tm_demo1', 'terminals': [
              {'id': 'tm_demo1', 'tid': '1234 5678', 'status': tr('Available')},
              {'id': 'tm_demo2', 'tid': '8765 4321', 'status': tr('Available')},
            ]}
          : await ref.read(apiProvider).terminals();
      if (mounted) {
        setState(() {
          _list = list;
          _mine = mine;
          _error = list['error'] as String?;
        });
      }
    } on TapApiError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _mine = mine;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_error != null) _load();
    });
    final t = Theme.of(context).textTheme;
    final config = ref.watch(tapProvider.select((s) => s.config));
    // A Teya venue's machines are Teya's (back office, Card Payments).
    if (config.teya.any || config.teya.sdk != null) return const TeyaMachinesPage();
    final terms = [for (final x in (_list?['terminals'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    final venueDefault = _list?['default_terminal_id'] as String?;
    final current = _mine ?? venueDefault;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.verified_user_rounded, color: context.goLimeInk),
                const SizedBox(width: 10),
                Text(tr('Dojo'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const Spacer(),
                Chip(label: Text(config.environment == 'live' ? tr('Live') : tr('Sandbox')), backgroundColor: config.environment == 'live' ? Tp.green.withValues(alpha: 0.25) : Tp.amber.withValues(alpha: 0.25)),
              ]),
              const SizedBox(height: 8),
              _Fact(tr('Software house ID'), config.softwareHouseId),
              _Fact(tr('Reseller ID'), config.resellerId),
              _Fact(tr('This device'), current == null ? 'The venue\'s machine (none set)' : (_mine == null ? 'The venue\'s machine' : 'Its own choice')),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Text(tr('Card machines'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const Spacer(),
          if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) else IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger))),
        for (final m in terms)
          Card(
            child: ListTile(
              leading: Icon(Icons.point_of_sale_rounded, color: m['status'] == 'Available' ? Tp.green : Tp.amber),
              title: Text(m['tid'] == null ? '${m['id']}' : tr('Machine {0}', [m['tid']]), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text([
                '${m['status'] ?? 'Unknown'}',
                if (m['id'] == venueDefault) 'the venue\'s default',
              ].join(' · ')),
              trailing: m['id'] == current
                  ? Chip(avatar: Icon(Icons.check_rounded, size: 18), label: Text(tr('In use here')))
                  : FilledButton.tonal(
                      onPressed: () async {
                        await setDeviceMachine('${m['id']}');
                        await _load();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Card payments on this device now go to {0}', [m['tid'] ?? m['id']]))));
                        }
                      },
                      child: Text(tr('Use this one')),
                    ),
            ),
          ),
        if (_mine != null)
          TextButton.icon(
            onPressed: () async {
              await setDeviceMachine(null);
              await _load();
            },
            icon: const Icon(Icons.undo_rounded),
            label: Text(tr('Use the venue\'s default machine')),
          ),
        if (!_busy && terms.isEmpty && _error == null)
          Padding(padding: const EdgeInsets.all(16), child: Text(tr('No card machine is free at the moment. Check it is switched on and online.'), style: t.bodyMedium)),
      ]),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 160, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: SelectableText(value.isEmpty ? '–' : value, style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: Tp.tabular))),
        ]),
      );
}

/// A Teya venue's card machines (the back office's Teya store): which one
/// this device sends payments to, switchable at any time, as on the till.
class TeyaMachinesPage extends ConsumerStatefulWidget {
  const TeyaMachinesPage({super.key});
  @override
  ConsumerState<TeyaMachinesPage> createState() => _TeyaMachinesPageState();
}

class _TeyaMachinesPageState extends ConsumerState<TeyaMachinesPage> {
  TeyaSettings? _teya;
  String? _mine;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    final mine = await deviceTeyaMachine();
    try {
      final j = await ref.read(apiProvider).teyaConfig();
      if (mounted) {
        setState(() {
          _teya = TeyaSettings.fromJson(j);
          _mine = mine;
          _error = j['terminals_error'] as String?;
        });
      }
    } on TapApiError catch (e) {
      if (mounted) {
        setState(() {
          _teya = ref.read(tapProvider).config.teya;
          _mine = mine;
          _error = e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_error != null) _load();
    });
    final t = Theme.of(context).textTheme;
    final TeyaSettings teya = _teya ?? ref.watch(tapProvider.select<TeyaSettings>((s) => s.config.teya));
    final current = _mine ?? teya.machineId;
    // Teya's own SDK on this device: paired by a code, no machine list.
    if (teya.mobileSdk) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [TeyaPairingCard(teya: teya)]),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        // Set to Teya, but Teya's SDK on phones is not certified for this
        // venue's live account yet: the back office's machine is used.
        if (teya.sdk != null && !teya.sdk!.mobile)
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: Text(tr('Pairing on this device is coming')),
              subtitle: Text(tr('Teya is certifying Vesopa Go on Android and iPhone. Until then this device takes Teya payments on the machine the back office chose below.')),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.verified_user_rounded, color: context.goLimeInk),
                const SizedBox(width: 10),
                Text(tr('Teya'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const Spacer(),
                Chip(
                  label: Text(teya.environment == 'live' ? tr('Live') : tr('Sandbox')),
                  backgroundColor: teya.environment == 'live' ? Tp.green.withValues(alpha: 0.25) : Tp.amber.withValues(alpha: 0.25),
                ),
              ]),
              const SizedBox(height: 8),
              _Fact(tr('Store'), teya.storeName ?? ''),
              _Fact(tr('This device'), current == null ? 'No machine chosen' : (_mine == null ? 'The machine the back office chose' : 'Its own choice')),
              const SizedBox(height: 6),
              Text(tr('The customer taps or inserts the card on the Teya machine. Teya\'s Tap to Pay on a phone is only in Teya\'s own app.'),
                  style: t.bodySmall),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Text(tr('Card machines'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const Spacer(),
          if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) else IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger))),
        for (final m in teya.terminals)
          Card(
            child: ListTile(
              leading: const Icon(Icons.point_of_sale_rounded, color: Tp.green),
              title: Text('${(m['name'] ?? '').toString().isNotEmpty ? m['name'] : m['id']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text([
                if ((m['serial'] ?? '').toString().isNotEmpty) 'Serial ${m['serial']}',
                if (m['id'] == teya.machineId) 'the back office\'s choice',
              ].join(' · ')),
              trailing: m['id'] == current
                  ? Chip(avatar: Icon(Icons.check_rounded, size: 18), label: Text(tr('In use here')))
                  : FilledButton.tonal(
                      onPressed: () async {
                        await setDeviceTeyaMachine('${m['id']}');
                        await _load();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Card payments on this device now go to {0}', [m['name'] ?? m['id']]))));
                        }
                      },
                      child: Text(tr('Use this one')),
                    ),
            ),
          ),
        if (_mine != null)
          TextButton.icon(
            onPressed: () async {
              await setDeviceTeyaMachine(null);
              await _load();
            },
            icon: const Icon(Icons.undo_rounded),
            label: Text(tr('Use the back office\'s machine')),
          ),
        if (!_busy && teya.terminals.isEmpty && _error == null)
          Padding(padding: const EdgeInsets.all(16), child: Text(tr('The Teya store has no card machines yet. Add one in Teya, then pick it here.'), style: t.bodyMedium)),
      ]),
    );
  }
}


/// Teya's own SDK on this phone or tablet (2026-12-17): which machine it is
/// paired with, Pair (Teya shows a code to type on the card machine), Unpair,
/// a test payment in the sandbox, and Teya's log for support.
class TeyaPairingCard extends ConsumerStatefulWidget {
  const TeyaPairingCard({super.key, required this.teya});
  final TeyaSettings teya;
  @override
  ConsumerState<TeyaPairingCard> createState() => _TeyaPairingCardState();
}

class _TeyaPairingCardState extends ConsumerState<TeyaPairingCard> {
  TeyaPairing? _pairing;
  String? _error;
  bool _busy = true;
  String? _testResult;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final p = await ref.read(tapProvider.notifier).teyaStart();
      if (mounted) {
        setState(() {
          _pairing = p;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Teya could not start on this device: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pair() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref.read(tapProvider.notifier).teyaPair();
      if (!mounted) return;
      setState(() {
        if (r != null && r.ok) _pairing = r.pairing;
        _error = r == null || r.ok ? null : (r.reason == 'UserCanceled' ? 'Pairing was cancelled.' : 'Pairing failed: ${r.message ?? r.reason}');
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Pairing failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unpair() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Unpair the card machine?')),
        content: Text(tr('This device stops taking Teya payments until it is paired again with a new code.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep it'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Unpair'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    await ref.read(tapProvider.notifier).teyaUnpair();
    await _load();
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _testResult = 'Sent £1.00 to the card machine…';
    });
    final o = await TeyaMobileSdk.instance.take(amountMinor: 100, billRef: 'test');
    if (!mounted) return;
    setState(() {
      _busy = false;
      _testResult = switch (o.result) {
        PayResult.paid => 'Approved (${o.paymentId}). Sandbox: no money moved.',
        _ => '${o.result.name}: ${o.message ?? ''}',
      };
    });
  }

  Future<void> _logs() async {
    final text = await TeyaMobileSdk.instance.logs();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Teya log')),
        content: SizedBox(width: 520, child: SingleChildScrollView(child: SelectableText(text.isEmpty ? tr('Nothing yet.') : text))),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Close')))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final teya = widget.teya;
    final live = teya.sdk?.production ?? teya.environment == 'live';
    final p = _pairing;
    final paired = p?.paired ?? false;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.verified_user_rounded, color: context.goLimeInk),
            const SizedBox(width: 10),
            Text(tr('Teya'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const Spacer(),
            Chip(
              label: Text(live ? tr('Live') : tr('Sandbox')),
              backgroundColor: live ? Tp.green.withValues(alpha: 0.25) : Tp.amber.withValues(alpha: 0.25),
            ),
          ]),
          const SizedBox(height: 8),
          _Fact(tr('Connection'), 'Teya SDK on this device (pairing code)'),
          _Fact(tr('Card machine'), paired ? (p!.terminalName ?? p.terminalId ?? '') : 'Not paired'),
          if (paired && (p!.serialNumber ?? '').isNotEmpty) _Fact(tr('Serial'), p.serialNumber!),
          if (paired && (p!.storeName ?? '').isNotEmpty) _Fact(tr('Teya store'), p.storeName!),
          const SizedBox(height: 10),
          Text(
            paired
                ? tr('Card payments on this device go to this machine. The customer taps or inserts the card on it.')
                : tr('Tap Pair: Teya shows a code. On the card machine go to Menu, POS integrations, turn on Integrated mode, then Enter pairing code and type it. Pairing finishes by itself.'),
            style: t.bodyMedium,
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger))),
          if (_testResult != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_testResult!, style: t.bodyMedium)),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: _busy ? null : _pair,
              icon: const Icon(Icons.link_rounded),
              label: Text(paired ? tr('Pair again') : tr('Pair')),
            ),
            if (paired)
              OutlinedButton.icon(onPressed: _busy ? null : _unpair, icon: const Icon(Icons.link_off_rounded), label: Text(tr('Unpair'))),
            if (paired && !live)
              OutlinedButton.icon(onPressed: _busy ? null : _test, icon: const Icon(Icons.science_outlined), label: Text(tr('Test £1.00 (sandbox)'))),
            TextButton.icon(onPressed: _logs, icon: const Icon(Icons.article_outlined), label: Text(tr('Teya log'))),
            if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
          ]),
        ]),
      ),
    );
  }
}
