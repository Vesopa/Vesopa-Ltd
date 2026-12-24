import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/mode.dart';
import '../../app/theme.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/staff_models.dart';
import '../state/staff_state.dart';
import 'common.dart';
import 'team_page.dart';

/// Opening, delivery area, fees and ways to pay. Each change is saved on its
/// own, so a manager flicking delivery off at a busy moment does it in one tap.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  DeliverySettings? s;
  Object? error;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final v = await ref.read(staffApiProvider).settings(await staffTokenNow(ref));
      if (mounted) setState(() { s = v; error = null; });
    } catch (e) {
      if (endsSession(e)) return ref.read(staffProvider.notifier).expired();
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> save(Map<String, Object?> changes, [String done = 'Saved.']) async {
    setState(() => saving = true);
    DeliverySettings? next;
    await staffDo(context, ref, () async {
      next = await ref.read(staffApiProvider).saveSettings(staffToken(ref), changes);
    }, done: done);
    if (!mounted) return;
    setState(() {
      saving = false;
      if (next != null) s = next;
    });
  }

  Future<void> editText({
    required String title,
    required String initial,
    String? help,
    TextInputType keyboard = TextInputType.text,
    required Object? Function(String) parse,
    required String key,
  }) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => TextPromptDialog(
        title: title,
        initial: initial,
        help: help,
        keyboard: keyboard,
        capitalise: TextCapitalization.characters,
        action: 'Save',
        check: (t) {
          final v = parse(t);
          return v is _Bad ? v.why : null;
        },
      ),
    );
    if (text != null) await save({key: parse(text)});
  }

  Future<void> pickFee() async {
    final picked = await showModalBottomSheet<FeeProduct>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _ProductPicker(),
    );
    if (picked != null) await save({'fee_plu': picked.plu}, 'Delivery fee is now ${picked.name} (${money(picked.priceMinor)}).');
  }

  @override
  Widget build(BuildContext context) {
    final v = s;
    final me = ref.watch(staffProvider).value?.me;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        // Always here, even while the settings are loading or failed to.
        actions: [TextButton(onPressed: () => ref.read(modeProvider.notifier).choose(AppMode.customer), child: const Text('Order food'))],
        bottom: saving ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator()) : null,
      ),
      body: v == null
          ? (error != null ? ErrorPanel(error: error!, onRetry: load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(children: [
                if (!v.published)
                  const _Warn('The online menu is not published, so nobody can order. Publish it in the back office (Dine-in).'),
                if (v.deliveryOpen && v.feeProduct == null)
                  const _Warn('Choose the delivery fee product below, or deliveries cannot be taken.'),
                if (!v.located) const _Warn("Add the venue's postcode below so deliveries can be measured from it."),
                const _Head('Open now'),
                SwitchListTile(
                  title: const Text('Online ordering'),
                  subtitle: const Text('Off stops all app and QR orders, whatever the hours say.'),
                  value: v.orderingOpen,
                  onChanged: saving ? null : (x) => save({'ordering_open': x}),
                ),
                SwitchListTile(title: const Text('Collection'), value: v.collectionOpen, onChanged: saving ? null : (x) => save({'collection_open': x})),
                SwitchListTile(
                  title: const Text('Delivery'),
                  subtitle: const Text("Runs in the online ordering hours set in the back office."),
                  value: v.deliveryOpen,
                  onChanged: saving ? null : (x) => save({'delivery_open': x}),
                ),
                const _Head('Delivery area and charges'),
                ListTile(
                  title: const Text('Venue postcode'),
                  subtitle: Text(v.postcode ?? 'Not set'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => editText(
                    title: 'Venue postcode',
                    initial: v.postcode ?? '',
                    help: 'Deliveries are measured from here, as the crow flies.',
                    key: 'postcode',
                    parse: (t) => t.trim().length < 5 ? const _Bad('Please enter the full postcode.') : t.trim(),
                  ),
                ),
                ListTile(
                  title: const Text('Deliver up to'),
                  subtitle: Text('${v.radiusMiles} miles'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => editText(
                    title: 'Deliver up to (miles)',
                    initial: '${v.radiusMiles}',
                    keyboard: const TextInputType.numberWithOptions(decimal: true),
                    key: 'radius_miles',
                    parse: (t) {
                      final m = double.tryParse(t.trim());
                      return m == null || m < 0.5 || m > 30 ? const _Bad('Between 0.5 and 30 miles.') : m;
                    },
                  ),
                ),
                ListTile(
                  title: const Text('Delivery fee'),
                  subtitle: Text(v.feeProduct == null ? 'Not chosen' : '${money(v.feeProduct!.priceMinor)} (${v.feeProduct!.name}, PLU ${v.feeProduct!.plu})'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: pickFee,
                ),
                ListTile(
                  title: const Text('Free delivery over'),
                  subtitle: Text(v.freeOverMinor == null ? 'Never free' : money(v.freeOverMinor!)),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => editText(
                    title: 'Free delivery over (£)',
                    initial: v.freeOverMinor == null ? '' : (v.freeOverMinor! / 100).toStringAsFixed(2),
                    help: 'Leave blank to always charge.',
                    keyboard: const TextInputType.numberWithOptions(decimal: true),
                    key: 'free_over_minor',
                    parse: (t) => t.trim().isEmpty ? null : (pence(t) ?? const _Bad('An amount like 25 or 25.00.')),
                  ),
                ),
                ListTile(
                  title: const Text('Minimum order for delivery'),
                  subtitle: Text(money(v.minOrderMinor)),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => editText(
                    title: 'Minimum order (£)',
                    initial: (v.minOrderMinor / 100).toStringAsFixed(2),
                    keyboard: const TextInputType.numberWithOptions(decimal: true),
                    key: 'min_order_minor',
                    parse: (t) => pence(t.trim().isEmpty ? '0' : t) ?? const _Bad('An amount like 10 or 10.00.'),
                  ),
                ),
                ListTile(
                  title: const Text('Delivery time we promise'),
                  subtitle: Text('About ${v.minutes} minutes'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => editText(
                    title: 'Delivery time (minutes)',
                    initial: '${v.minutes}',
                    keyboard: TextInputType.number,
                    key: 'minutes',
                    parse: (t) {
                      final m = int.tryParse(t.trim());
                      return m == null || m < 10 || m > 240 ? const _Bad('Between 10 and 240 minutes.') : m;
                    },
                  ),
                ),
                const _Head('Ways to pay for delivery'),
                SwitchListTile(
                  title: const Text('Card online'),
                  subtitle: Text(v.cardReady ? "Through the venue's card provider." : 'No online card provider is set up yet (Dojo or Teya, in the back office).'),
                  value: v.payCard,
                  onChanged: saving ? null : (x) => save({'pay_card': x}),
                ),
                SwitchListTile(
                  title: const Text('Cash on delivery'),
                  value: v.payCash,
                  onChanged: saving ? null : (x) => save({'pay_cash': x}),
                ),
                const _Head('You'),
                ListTile(
                  leading: const Icon(Icons.person_outline_rounded),
                  title: Text(me?.name ?? ''),
                  subtitle: Text('${me?.email ?? ''}\n${v.venueName}'),
                  isThreeLine: true,
                ),
                ListTile(
                  leading: const Icon(Icons.groups_rounded),
                  title: const Text('Team and permissions'),
                  subtitle: const Text('Who can take orders and who can drive'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TeamPage())),
                ),
                ListTile(
                  leading: const Icon(Icons.swap_horiz_rounded),
                  title: const Text('Switch to ordering food'),
                  onTap: () => ref.read(modeProvider.notifier).choose(AppMode.customer),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: OutlinedButton(onPressed: () => ref.read(staffProvider.notifier).signOut(), child: const Text('Sign out')),
                ),
                const Padding(padding: EdgeInsets.only(bottom: 24), child: PoweredBy()),
              ]),
            ),
    );
  }
}

class _Bad {
  const _Bad(this.why);
  final String why;
}

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.8, fontSize: 12, color: Brand.crema)),
      );
}

class _Warn extends StatelessWidget {
  const _Warn(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Brand.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          const Icon(Icons.warning_amber_rounded, color: Brand.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]),
      );
}

class _ProductPicker extends ConsumerStatefulWidget {
  const _ProductPicker();
  @override
  ConsumerState<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends ConsumerState<_ProductPicker> {
  List<FeeProduct> found = const [];
  Object? error;
  Timer? debounce;

  @override
  void initState() {
    super.initState();
    search('delivery');
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  Future<void> search(String q) async {
    try {
      final r = await ref.read(staffApiProvider).products(staffToken(ref), q);
      if (mounted) setState(() { found = r; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.7,
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('The delivery fee is a product from your catalogue, so it goes through the tills and the takings like anything else. Its price is the fee.'),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search products (e.g. delivery)'),
                onChanged: (v) {
                  debounce?.cancel();
                  debounce = Timer(const Duration(milliseconds: 350), () => search(v));
                },
              ),
            ),
            if (error != null) Text(messageOf(error!), style: const TextStyle(color: Brand.danger)),
            Expanded(
              child: found.isEmpty
                  ? const Center(child: Text('No products found. Add a "Delivery" product in the back office first.', textAlign: TextAlign.center))
                  : ListView(children: [
                      for (final p in found)
                        ListTile(title: Text(p.name), subtitle: Text('PLU ${p.plu}'), trailing: Text(money(p.priceMinor)), onTap: () => Navigator.pop(context, p)),
                    ]),
            ),
          ]),
        ),
      );
}
