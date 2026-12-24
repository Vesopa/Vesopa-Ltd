/// "Find by name": whose card it is when there is no card to read. Answers
/// with the number their card carries, which is then looked up like any card,
/// so there is one way to a member and one check on a membership that ended.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../clerk_chip.dart' show initialsOf;
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

Future<String?> findByName(BuildContext context) =>
    Navigator.of(context).push<String>(MaterialPageRoute<String>(fullscreenDialog: true, builder: (_) => const CardNamesPage()));

/// What `/loyalty/card` finds this customer by: the card's own number, else
/// the customer's id, which the server takes as well (a member who joined in
/// the app may have no card).
@visibleForTesting
String cardCodeOf(Map<String, dynamic> c) {
  for (final v in [c['card_number'], c['id'], c['member_number']]) {
    final s = '${v ?? ''}'.trim();
    if (s.isNotEmpty) return s;
  }
  return '';
}

class CardNamesPage extends ConsumerStatefulWidget {
  const CardNamesPage({super.key});
  @override
  ConsumerState<CardNamesPage> createState() => _CardNamesPageState();
}

class _CardNamesPageState extends ConsumerState<CardNamesPage> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _found = const [];
  bool _busy = false;
  bool _asked = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final q = _q.text.trim();
    if (q.isEmpty) {
      setState(() {
        _found = const [];
        _asked = false;
        _error = null;
      });
      return;
    }
    if (ref.read(tapProvider).demo) {
      setState(() {
        _asked = true;
        _found = const [{'id': 'demo-1', 'name': 'Rhys Morgan', 'phone': '07700 900123', 'card_number': 'VK1001', 'member_number': 'VK1001'}];
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final rows = await ref.read(apiProvider).customers(q);
      // A slower answer to fewer letters is not what is in the box now.
      if (!mounted || q != _q.text.trim()) return;
      setState(() {
        _asked = true;
        _found = [for (final r in rows) if (r is Map) Map<String, dynamic>.from(r)];
      });
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Find by name')), titleSpacing: 0, leading: IconButton(tooltip: tr('Back'), icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context))),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
              TextField(
                key: const ValueKey('name-box'),
                controller: _q,
                autofocus: true,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                onChanged: _changed,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(labelText: tr('Name, phone, email or card'), prefixIcon: const Icon(Icons.search_rounded)),
              ),
              SizedBox(height: 14, child: _busy ? const Align(child: LinearProgressIndicator(minHeight: 2)) : null),
              if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: t.bodyLarge?.copyWith(color: Tp.danger))),
              if (_error == null && !_busy && _asked && _found.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(tr('Nobody matches'), style: t.bodyLarge?.copyWith(color: context.goMuted))),
              for (final c in _found)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      minTileHeight: 64,
                      leading: CircleAvatar(backgroundColor: Tp.lime.withValues(alpha: 0.35), foregroundColor: context.goLimeInk, child: Text(initialsOf('${c['name'] ?? ''}'), textScaler: TextScaler.noScaling, style: const TextStyle(fontWeight: FontWeight.w700))),
                      title: Text('${c['name'] ?? ''}'),
                      subtitle: Text([
                        for (final v in [c['member_number'], c['phone'] ?? c['email']]) if ('${v ?? ''}'.trim().isNotEmpty) '$v',
                      ].join(' · ')),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.pop(context, cardCodeOf(c)),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
