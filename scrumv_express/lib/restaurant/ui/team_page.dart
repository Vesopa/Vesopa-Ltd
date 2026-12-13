import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/widgets.dart';
import '../data/staff_models.dart';
import '../state/staff_state.dart';
import 'common.dart';

/// Who works here and what each may do in Restaurant mode. Read from their
/// back-office roles: a manager changes a role in the Vesopa back office
/// (Users), where the rest of a person's permissions live, and it takes
/// effect on their next tap here.
class TeamPage extends ConsumerStatefulWidget {
  const TeamPage({super.key});
  @override
  ConsumerState<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends ConsumerState<TeamPage> {
  List<TeamMember>? team;
  Object? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final t = await ref.read(staffApiProvider).team(await staffTokenNow(ref));
      if (mounted) setState(() => (team = t, error = null));
    } catch (e) {
      if (endsSession(e)) return ref.read(staffProvider.notifier).expired();
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = team;
    return Scaffold(
      appBar: AppBar(title: const Text('TEAM AND PERMISSIONS')),
      body: list == null
          ? (error != null ? ErrorPanel(error: error!, onRetry: load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Brand.redWash, borderRadius: BorderRadius.circular(16)),
                  child: const Text(
                    'Take orders: accept, reject, ready, collected, refunds, drivers, menu and prices, sales and settings.\n'
                    'Drive: only the deliveries given to them.\n'
                    'To change what someone may do, change their role in the Vesopa back office (Users). It applies straight away.',
                  ),
                ),
                const SizedBox(height: 12),
                for (final m in list)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: m.manage ? Brand.red : Brand.black,
                        child: Text(m.name.isEmpty ? '?' : m.name[0].toUpperCase(), style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w800)),
                      ),
                      title: Text('${m.name}${m.you ? ' (you)' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(m.role),
                      trailing: Wrap(spacing: 4, children: [
                        if (m.manage) const _Tag('Orders'),
                        if (m.drive) const _Tag('Drives'),
                        if (!m.manage && !m.drive) const _Tag('No access', off: true),
                      ]),
                    ),
                  ),
              ]),
            ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.off = false});
  final String text;
  final bool off;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: off ? Brand.soft : Brand.black, borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: off ? Brand.grey : Brand.white, fontSize: 12, fontWeight: FontWeight.w700)),
      );
}
