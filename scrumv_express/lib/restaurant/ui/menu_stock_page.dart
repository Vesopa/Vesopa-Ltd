import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/staff_models.dart';
import '../state/staff_state.dart';
import 'common.dart';

/// The online menu's sold-out switches, and the back office's stock levels.
class MenuStockPage extends ConsumerStatefulWidget {
  const MenuStockPage({super.key});
  @override
  ConsumerState<MenuStockPage> createState() => _MenuStockPageState();
}

class _MenuStockPageState extends ConsumerState<MenuStockPage> {
  bool stockView = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Menu & stock'),
          actions: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              style: onDarkSegments,
              segments: const [ButtonSegment(value: false, label: Text('Menu')), ButtonSegment(value: true, label: Text('Stock'))],
              selected: {stockView},
              onSelectionChanged: (s) => setState(() => stockView = s.first),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: stockView ? const _Stock() : const _Menu(),
      );
}

class _Menu extends ConsumerStatefulWidget {
  const _Menu();
  @override
  ConsumerState<_Menu> createState() => _MenuState();
}

class _MenuState extends ConsumerState<_Menu> {
  List<StaffMenuSection>? sections;
  Object? error;
  final busy = <int>{};
  String q = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final s = await ref.read(staffApiProvider).menu(await staffTokenNow(ref));
      if (mounted) setState(() { sections = s; error = null; });
    } catch (e) {
      if (endsSession(e)) return ref.read(staffProvider.notifier).expired();
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> toggle(StaffMenuItem item, bool on) async {
    setState(() => busy.add(item.id));
    final ok = await staffDo(context, ref, () => ref.read(staffApiProvider).setAvailable(staffToken(ref), item.id, on),
        done: on ? '${item.name} is back on.' : '${item.name} is sold out.');
    if (!mounted) return;
    setState(() {
      busy.remove(item.id);
      if (ok) {
        sections = [
          for (final s in sections!) StaffMenuSection(s.id, s.name, [for (final i in s.items) i.id == item.id ? i.withAvailable(on) : i]),
        ];
      }
    });
  }

  Future<void> price(StaffMenuItem item) async {
    final typed = await showDialog<String>(
      context: context,
      builder: (_) => TextPromptDialog(
        title: 'Price of ${item.name}',
        action: 'Save price',
        initial: (item.priceMinor / 100).toStringAsFixed(2),
        intro: 'This is the price on the tills too: the app, the QR menu, the kiosk and the tills all charge it.',
        keyboard: const TextInputType.numberWithOptions(decimal: true),
        check: (v) => pence(v) == null ? 'Enter a price like 9.50' : null,
      ),
    );
    if (typed == null || !mounted) return;
    final minor = pence(typed)!;
    if (minor == item.priceMinor) return;
    setState(() => busy.add(item.id));
    final ok = await staffDo(context, ref, () => ref.read(staffApiProvider).setPrice(staffToken(ref), item.id, minor), done: '${item.name} is now ${money(minor)}.');
    if (!mounted) return;
    setState(() {
      busy.remove(item.id);
      if (ok) {
        sections = [
          for (final s in sections!) StaffMenuSection(s.id, s.name, [for (final i in s.items) i.id == item.id ? i.withPrice(minor) : i]),
        ];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = sections;
    if (list == null) return error != null ? ErrorPanel(error: error!, onRetry: load) : const Center(child: CircularProgressIndicator());
    final needle = q.toLowerCase();
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Find a dish'),
            onChanged: (v) => setState(() => q = v),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text('Switch a dish off when it runs out. The app, the QR menu, the kiosk and the tills all stop selling it. Tap a price to change it.', style: TextStyle(fontSize: 12)),
        ),
        for (final s in list)
          if (s.items.any((i) => i.name.toLowerCase().contains(needle))) ...[
            Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w800, color: Brand.crema))),
            for (final i in s.items.where((i) => i.name.toLowerCase().contains(needle)))
              SwitchListTile(
                title: Text(i.name, style: TextStyle(decoration: i.available ? null : TextDecoration.lineThrough)),
                subtitle: Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    onTap: busy.contains(i.id) ? null : () => price(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text.rich(TextSpan(children: [
                        TextSpan(text: '${money(i.priceMinor)}${i.available ? '' : ' · SOLD OUT'}'),
                        const TextSpan(text: '  Change price', style: TextStyle(color: Brand.red, fontWeight: FontWeight.w700)),
                      ])),
                    ),
                  ),
                ),
                value: i.available,
                onChanged: busy.contains(i.id) ? null : (v) => toggle(i, v),
              ),
          ],
      ]),
    );
  }
}

class _Stock extends ConsumerStatefulWidget {
  const _Stock();
  @override
  ConsumerState<_Stock> createState() => _StockState();
}

class _StockState extends ConsumerState<_Stock> {
  List<StockRow>? rows;
  Object? error;
  bool lowOnly = false;
  String q = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final bo = await ref.read(staffProvider.notifier).backOffice();
      final r = await ref.read(staffApiProvider).stock(bo);
      if (mounted) setState(() { rows = r; error = null; });
    } catch (e) {
      if (endsSession(e)) return ref.read(staffProvider.notifier).expired();
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = rows;
    if (list == null) return error != null ? ErrorPanel(error: error!, onRetry: load) : const Center(child: CircularProgressIndicator());
    final needle = q.toLowerCase();
    final shown = list.where((r) => (!lowOnly || r.low || (r.quantity != null && r.quantity! <= 0)) && r.name.toLowerCase().contains(needle)).toList();
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Find a product'),
            onChanged: (v) => setState(() => q = v),
          ),
        ),
        SwitchListTile(title: const Text('Only low or out of stock'), value: lowOnly, onChanged: (v) => setState(() => lowOnly = v)),
        if (shown.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nothing to show.', textAlign: TextAlign.center)),
        for (final r in shown)
          ListTile(
            title: Text(r.name),
            subtitle: Text([r.department, if (r.soldOut) 'SOLD OUT on the menu'].whereType<String>().join(' · ')),
            trailing: Text(
              r.display.isEmpty ? '—' : r.display,
              style: TextStyle(fontWeight: FontWeight.w800, color: r.low || (r.quantity != null && r.quantity! <= 0) ? Brand.danger : null),
            ),
          ),
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Stock counts, deliveries and recipes are managed in the Vesopa back office.', style: TextStyle(fontSize: 12)),
        ),
      ]),
    );
  }
}
