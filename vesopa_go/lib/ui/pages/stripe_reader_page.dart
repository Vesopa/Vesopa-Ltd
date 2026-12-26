/// Stripe card readers, for a venue on Stripe: an iPad has no Tap to Pay
/// (Apple offers it on iPhone only), so it takes cards on one of the venue's
/// Stripe internet readers, as a Dojo venue does on its card machine (owner,
/// 2026-11-07). Which reader this device sends to, adding one by the code its
/// screen shows, and in the sandbox Stripe's simulated reader.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../counter/ui/receipt_view.dart' show askManager;
import '../../data/api.dart';
import '../../data/connection.dart';
import '../../data/session.dart';
import '../../payments/stripe_machines.dart';
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

const _readerKey = 'go_stripe_reader';

/// This device's Stripe reader, or null for the first one online.
Future<String?> deviceStripeReader() async {
  try {
    final v = (await SharedPreferences.getInstance()).getString(_readerKey);
    return v == null || v.isEmpty ? null : v;
  } catch (_) {
    return null;
  }
}

Future<void> setDeviceStripeReader(String? id) async {
  try {
    final p = await SharedPreferences.getInstance();
    id == null ? await p.remove(_readerKey) : await p.setString(_readerKey, id);
  } catch (_) {}
}

class StripeReaderPage extends ConsumerStatefulWidget {
  const StripeReaderPage({super.key});
  @override
  ConsumerState<StripeReaderPage> createState() => _StripeReaderPageState();
}

class _StripeReaderPageState extends ConsumerState<StripeReaderPage> {
  List<Map<String, dynamic>> _readers = const [];
  String _environment = '';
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
    final mine = await deviceStripeReader();
    try {
      final r = await ref.read(apiProvider).stripeReaders();
      if (!mounted) return;
      setState(() {
        _readers = [for (final x in (r['readers'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
        _environment = '${r['environment'] ?? ''}';
        final usable = _readers.where(StripeMachines.serverDriven).toList();
        StripeMachines.usable.value = usable.isNotEmpty;
        _mine = mine != null && usable.any((r) => r['id'] == mine)
            ? mine
            : (usable.isEmpty ? null : '${usable.first['id']}');
        _error = null;
        _busy = false;
      });
    } on TapApiError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  Future<void> _add({required bool simulated}) async {
    if (await askManager(context, ref, why: tr('Add a card machine')) == null || !mounted) return;
    var code = '';
    var label = '';
    if (!simulated) {
      final codeField = TextEditingController();
      final labelField = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Add a Stripe card machine')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('On the card machine: Settings, Generate pairing code. Type the code it shows.')),
            const SizedBox(height: 12),
            TextField(controller: codeField, autofocus: true, decoration: InputDecoration(labelText: tr('Pairing code'))),
            const SizedBox(height: 10),
            TextField(controller: labelField, decoration: InputDecoration(labelText: tr('Name, such as Bar'))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Add'))),
          ],
        ),
      );
      if (ok != true) return;
      code = codeField.text.trim();
      label = labelField.text.trim();
    }
    try {
      final added = await ref.read(apiProvider).stripeAddReader(code: code, label: label, simulated: simulated);
      await setDeviceStripeReader('${added['id']}');
      await _load();
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// A reader's name, changed by a manager: "Bar", "Front door" (2026-11-16).
  Future<void> _rename(Map<String, dynamic> reader) async {
    if (await askManager(context, ref, why: tr('Rename a card machine')) == null || !mounted) return;
    final field = TextEditingController(text: '${reader['label'] ?? ''}');
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Card machine name')),
        content: TextField(
          controller: field,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: tr('Name, such as Bar'), helperText: tr('Every device at the venue shows this name.')),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, field.text.trim()), child: Text(tr('Save'))),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == reader['label'] || !mounted) return;
    try {
      await ref.read(apiProvider).stripeRenameReader('${reader['id']}', name);
      await _load();
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_error != null) _load();
    });
    final t = Theme.of(context).textTheme;
    final sandbox = _environment.isNotEmpty && _environment != 'live';
    final hasSimulated = _readers.any((r) => r['simulated'] == true);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Text(tr('Stripe card machines'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(
          sandbox
              ? tr('Sandbox: test cards only, no real money.')
              : tr('Card payments on this device go to the card machine ticked here.'),
          style: t.bodyMedium?.copyWith(color: context.goMuted),
        ),
        const SizedBox(height: 12),
        if (_busy) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
        if (_error != null)
          Card(
            child: ListTile(
              leading: const Icon(Icons.error_outline_rounded, color: Tp.danger),
              title: Text(_error!),
              subtitle: Text(tr('Pull down to try again.')),
            ),
          ),
        if (_readers.isNotEmpty)
          RadioGroup<String>(
            groupValue: _mine,
            onChanged: (v) async {
              await setDeviceStripeReader(v);
              setState(() => _mine = v);
            },
            child: Column(children: [
              for (final r in _readers)
                Card(
                  child: RadioListTile<String>(
                    key: ValueKey('reader-${r['id']}'),
                    enabled: StripeMachines.serverDriven(r),
                    value: '${r['id']}',
                    secondary: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(
                        r['status'] == 'online' ? Icons.check_circle_rounded : Icons.wifi_off_rounded,
                        color: r['status'] == 'online' ? Tp.green : Tp.amber,
                      ),
                      IconButton(
                        tooltip: tr('Rename'),
                        onPressed: () => _rename(r),
                        icon: const Icon(Icons.edit_rounded),
                      ),
                    ]),
                    title: Text('${r['label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      '${r['simulated'] == true ? tr('Stripe test card machine') : _deviceName('${r['device_type']}')} · '
                      '${r['status'] == 'online' ? tr('Online') : tr('Offline')}'
                      '${StripeMachines.serverDriven(r) ? '' : '\n${tr("Can't take payments sent from Vesopa Go: use a WisePOS E, S700 or S710")}'}',
                    ),
                  ),
                ),
            ]),
          ),
        // The sandbox's own reader: one tap, nothing to buy or pair.
        if (sandbox && !hasSimulated && !_busy)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Try it now with a test card machine'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(tr('Stripe\'s simulated card machine takes a test card by itself, so a whole sale can be tried here with no hardware.')),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const ValueKey('add-test-reader'),
                  onPressed: () => _add(simulated: true),
                  icon: const Icon(Icons.science_rounded),
                  label: Text(tr('Use a test card machine')),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        // A real reader, step by step.
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Connect a Stripe card machine'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final (i, step) in [
                tr('Order a Stripe Reader S700 or WisePOS E (Stripe Dashboard, Terminal, Hardware shop).'),
                tr('Turn it on and join the venue\'s Wi-Fi.'),
                tr('On the card machine: swipe from the left, Settings, Generate pairing code.'),
                tr('Tap Add a card machine below and type the code. Every device at the venue can then use it.'),
              ].indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: 22, child: Text('${i + 1}.', style: const TextStyle(fontWeight: FontWeight.w700))),
                    Expanded(child: Text(step)),
                  ]),
                ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _add(simulated: false),
                icon: const Icon(Icons.add_rounded),
                label: Text(tr('Add a card machine')),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Stripe's device type, as a person would name it.
String _deviceName(String type) => switch (type) {
  'stripe_s700' => tr('Stripe Reader S700'),
  'bbpos_wisepos_e' => tr('BBPOS WisePOS E'),
  'stripe_m2' => tr('Stripe Reader M2'),
  'stripe_s710' => tr('Stripe Reader S710'),
  'mobile_phone_reader' => tr('Tap to Pay on a phone'),
  _ => type,
};
