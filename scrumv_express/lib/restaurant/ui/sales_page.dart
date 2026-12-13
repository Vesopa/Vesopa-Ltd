import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/staff_models.dart';
import '../state/staff_state.dart';
import 'common.dart';

/// Takings from the tills, the same figures as the back office's dashboard.
class SalesPage extends ConsumerStatefulWidget {
  const SalesPage({super.key});
  @override
  ConsumerState<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends ConsumerState<SalesPage> {
  String range = 'today';
  Sales? sales;
  Object? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (error != null) setState(() => error = null);
    try {
      final bo = await ref.read(staffProvider.notifier).backOffice();
      final s = await ref.read(staffApiProvider).sales(bo, range);
      if (mounted) setState(() => sales = s);
    } catch (e) {
      if (endsSession(e)) return ref.read(staffProvider.notifier).expired();
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = sales;
    final big = Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800);
    final title = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800);
    return Scaffold(
      appBar: AppBar(title: const Text('Sales')),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'today', label: Text('Today')),
              ButtonSegment(value: 'yesterday', label: Text('Yesterday')),
              ButtonSegment(value: '7', label: Text('7 days')),
              ButtonSegment(value: '30', label: Text('30 days')),
            ],
            selected: {range},
            onSelectionChanged: (v) {
              setState(() {
                range = v.first;
                sales = null;
              });
              load();
            },
          ),
          const SizedBox(height: 16),
          if (error != null)
            ErrorPanel(error: error!, onRetry: load)
          else if (s == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Takings'),
                  Text(money(s.grossMinor), style: big),
                  Text('${s.count} sales · average ${money(s.averageMinor)}'),
                  if (s.previousGrossMinor > 0 || s.grossMinor > 0) _Trend(now: s.grossMinor, before: s.previousGrossMinor),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            Text('How people paid', style: title),
            if (s.tenders.isEmpty) const Text('No payments yet.'),
            for (final t in s.tenders)
              ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(_tender(t.$1)), subtitle: Text('${t.$2} payments'), trailing: Text(money(t.$3))),
            const SizedBox(height: 12),
            Text('Best sellers', style: title),
            if (s.top.isEmpty) const Text('Nothing sold yet.'),
            for (final p in s.top)
              ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(p.$1), subtitle: Text('${p.$2} sold'), trailing: Text(money(p.$3))),
            const SizedBox(height: 16),
            const Text('Closed till sales only. The full reports are in the Vesopa back office.', style: TextStyle(fontSize: 12)),
          ],
        ]),
      ),
    );
  }
}

String _tender(String m) => switch (m.toLowerCase()) {
      'cash' => 'Cash',
      'card' => 'Card',
      'online' => 'Online',
      _ => m.isEmpty ? 'Other' : m[0].toUpperCase() + m.substring(1),
    };

class _Trend extends StatelessWidget {
  const _Trend({required this.now, required this.before});
  final int now;
  final int before;
  @override
  Widget build(BuildContext context) {
    if (before == 0) return const Text('Nothing in the period before to compare with.');
    final pct = ((now - before) * 100 / before).round();
    final up = pct >= 0;
    return Row(children: [
      Icon(up ? Icons.trending_up_rounded : Icons.trending_down_rounded, color: up ? Brand.success : Brand.danger),
      const SizedBox(width: 4),
      Expanded(child: Text('${up ? '+' : ''}$pct% on the period before (${money(before)})')),
    ]);
  }
}
