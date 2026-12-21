// A Bangladesh venue's QR starter set (owner, 2026-12-10): it starts with
// QR Pay and everything to sell, and asks Vesopa for the rest from here or
// from the back office (Features & payouts). Server: venue_features.js.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/session.dart';
import '../theme.dart';

import 'package:vesopa_go/i18n/i18n.dart';
class FeaturesPage extends ConsumerStatefulWidget {
  const FeaturesPage({super.key});
  @override
  ConsumerState<FeaturesPage> createState() => _FeaturesPageState();
}

class _FeaturesPageState extends ConsumerState<FeaturesPage> {
  List<Map<String, dynamic>>? _features;
  String? _error;
  String? _asking;

  @override
  void initState() {
    super.initState();
    _features = ref.read(tapProvider).config.features;
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(apiProvider).features();
      if (!mounted) return;
      setState(() => _features = [for (final f in (r['features'] as List? ?? const [])) if (f is Map) Map<String, dynamic>.from(f)]);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _request(Map<String, dynamic> f) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Ask for ${f['label']}?'),
        content: TextField(controller: note, decoration: InputDecoration(labelText: tr('Anything Vesopa should know (optional)')), maxLines: 2),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Ask Vesopa')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _asking = '${f['key']}');
    try {
      final r = await ref.read(apiProvider).requestFeature('${f['key']}', note: note.text.trim());
      if (!mounted) return;
      setState(() => _features = [for (final x in (r['features'] as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)]);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Asked. Vesopa will let you know.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _asking = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final list = _features ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('Request more features')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Your venue has QR Pay and everything to sell: products, sales, reports, staff and printers. '
              'Ask Vesopa for anything else.', style: t.bodyMedium),
          const SizedBox(height: 12),
          if (_error != null && list.isEmpty) Text(_error!, style: t.bodySmall?.copyWith(color: Tp.danger)),
          for (final f in list)
            Card(
              child: ListTile(
                key: ValueKey('feature-${f['key']}'),
                title: Text('${f['label']}'),
                subtitle: Text(switch ('${f['status']}') {
                  'on' => 'On',
                  'requested' => 'Asked: waiting for Vesopa',
                  'declined' => 'Declined: you can ask again',
                  _ => '${f['summary'] ?? ''}',
                }),
                trailing: switch ('${f['status']}') {
                  'on' => const Icon(Icons.check_circle_rounded, color: Tp.green),
                  'requested' => const Icon(Icons.schedule_rounded),
                  _ => _asking == '${f['key']}'
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : FilledButton.tonal(onPressed: () => _request(f), child: const Text('Request')),
                },
              ),
            ),
        ]),
      ),
    );
  }
}
