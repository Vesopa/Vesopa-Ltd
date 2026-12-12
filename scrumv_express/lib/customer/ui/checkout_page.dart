import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/models.dart';
import '../state/basket.dart';
import '../state/customer_state.dart';
import 'basket_page.dart';
import 'track_page.dart';

/// Who it is for, where it goes, and how it is paid.
class CheckoutPage extends ConsumerStatefulWidget {
  const CheckoutPage({super.key, required this.fulfilment});
  final Fulfilment fulfilment;

  @override
  ConsumerState<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends ConsumerState<CheckoutPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();
  final phone = TextEditingController();
  final line1 = TextEditingController();
  final line2 = TextEditingController();
  final town = TextEditingController();
  final postcode = TextEditingController();
  final instructions = TextEditingController();
  final note = TextEditingController();
  final collectAt = TextEditingController();
  String pay = 'cash';
  bool busy = false;
  bool checking = false;
  PostcodeCheck? checked;
  String? postcodeProblem;
  List<Address> saved = const [];

  bool get delivery => widget.fulfilment == Fulfilment.delivery;

  @override
  void initState() {
    super.initState();
    ContactMemory.read().then((c) {
      if (!mounted) return;
      if (name.text.isEmpty) name.text = c.name;
      if (phone.text.isEmpty) phone.text = c.phone;
    });
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final acct = await ref.read(accountProvider.future);
    if (!acct.signedIn || !delivery) return;
    try {
      final list = await ref.read(customerApiProvider).addresses(acct.token!);
      if (mounted) setState(() => saved = list);
    } catch (_) {
      // Saved addresses are a convenience; typing one still works.
    }
  }

  @override
  void dispose() {
    for (final c in [name, phone, line1, line2, town, postcode, instructions, note, collectAt]) {
      c.dispose();
    }
    super.dispose();
  }

  void useSaved(Address a) {
    setState(() {
      line1.text = a.line1;
      line2.text = a.line2 ?? '';
      town.text = a.town ?? '';
      postcode.text = a.postcode;
      instructions.text = a.instructions ?? '';
      checked = null;
    });
    checkPostcode();
  }

  Future<void> checkPostcode() async {
    final pc = postcode.text.trim();
    if (pc.isEmpty) return;
    setState(() {
      checking = true;
      postcodeProblem = null;
    });
    try {
      final r = await ref.read(customerApiProvider).checkPostcode(pc);
      if (!mounted) return;
      setState(() {
        checked = r;
        postcode.text = r.postcode;
        postcodeProblem = r.within ? null : 'Sorry, ${r.postcode} is ${r.miles} miles away, outside our delivery area.';
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => postcodeProblem = e.message);
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> place() async {
    if (!(form.currentState?.validate() ?? false)) return;
    if (delivery && (checked == null || !checked!.within)) {
      await checkPostcode();
      if (checked == null || !checked!.within) return;
    }
    final lines = ref.read(basketProvider);
    if (lines.isEmpty) return;
    setState(() => busy = true);
    try {
      final acct = await ref.read(accountProvider.future);
      final api = ref.read(customerApiProvider);
      final body = lines.map((l) => l.toJson()).toList();
      final PlacedOrder placed;
      if (delivery) {
        placed = await api.placeDelivery(
          name: name.text.trim(),
          phone: phone.text.trim(),
          address: Address(
            line1: line1.text.trim(),
            line2: line2.text.trim().isEmpty ? null : line2.text.trim(),
            town: town.text.trim().isEmpty ? null : town.text.trim(),
            postcode: postcode.text.trim(),
            instructions: instructions.text.trim().isEmpty ? null : instructions.text.trim(),
          ),
          pay: pay,
          lines: body,
          note: note.text.trim(),
          token: acct.token,
        );
      } else {
        placed = await api.placeCollection(
          name: name.text.trim(),
          phone: phone.text.trim(),
          lines: body,
          collectAt: collectAt.text.trim(),
          note: note.text.trim(),
          token: acct.token,
        );
      }
      await ContactMemory.write(name.text.trim(), phone.text.trim());
      await ContactMemory.rememberOrder(placed.publicId);
      ref.read(basketProvider.notifier).clear();
      if (placed.payUrl != null) {
        await launchUrl(ref.read(configProvider).absolute(placed.payUrl!), mode: LaunchMode.inAppBrowserView);
      }
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => TrackPage(publicId: placed.publicId)),
        (route) => route.isFirst,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 409 && e.body['closed'] != true) {
        // The menu changed under the basket (a dish sold out, a price moved).
        ref.invalidate(menuProvider);
      }
      showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String? required(String? v, String what) => (v ?? '').trim().isEmpty ? 'Please enter $what.' : null;

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(deliveryInfoProvider).value;
    final subtotal = ref.watch(basketTotalProvider);
    final fee = delivery && info != null ? info.feeFor(subtotal) : 0;
    final payCard = delivery && info != null && info.payCard;
    final payCash = delivery && info != null && info.payCash;
    if (delivery && !payCash && payCard) pay = 'card';
    if (delivery && !payCard && payCash) pay = 'cash';

    return Scaffold(
      appBar: AppBar(title: Text(delivery ? 'Delivery details' : 'Collection details')),
      body: Form(
        key: form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Your details', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          TextFormField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.name],
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Name', counterText: ''),
            validator: (v) => required(v, 'your name'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: phone,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            maxLength: 40,
            decoration: InputDecoration(labelText: 'Phone', helperText: delivery ? 'So the driver can call you' : 'In case the café needs to call you', counterText: ''),
            validator: (v) => (v ?? '').replaceAll(RegExp(r'[^0-9]'), '').length < 7 ? 'Please enter a phone number we can call.' : null,
          ),
          if (delivery) ...[
            const SizedBox(height: 20),
            Text('Delivery address', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            if (saved.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final a in saved) ActionChip(avatar: const Icon(Icons.home_outlined, size: 18), label: Text(a.label ?? a.line1), onPressed: () => useSaved(a)),
              ]),
            ],
            const SizedBox(height: 8),
            TextFormField(
              controller: postcode,
              textCapitalization: TextCapitalization.characters,
              autofillHints: const [AutofillHints.postalCode],
              decoration: InputDecoration(
                labelText: 'Postcode',
                errorText: postcodeProblem,
                helperText: checked != null && checked!.within ? 'We deliver to ${checked!.postcode} (${checked!.miles} miles).' : null,
                suffixIcon: checking
                    ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                    : IconButton(tooltip: 'Check postcode', icon: const Icon(Icons.check_circle_outline_rounded), onPressed: checkPostcode),
              ),
              onChanged: (_) => setState(() => checked = null),
              onFieldSubmitted: (_) => checkPostcode(),
              validator: (v) => required(v, 'your postcode'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: line1,
              autofillHints: const [AutofillHints.streetAddressLine1],
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'House number and street', counterText: ''),
              validator: (v) => required(v, 'the house number and street'),
            ),
            const SizedBox(height: 12),
            TextFormField(controller: line2, maxLength: 120, decoration: const InputDecoration(labelText: 'Flat, building (optional)', counterText: '')),
            const SizedBox(height: 12),
            TextFormField(controller: town, maxLength: 80, autofillHints: const [AutofillHints.addressCity], decoration: const InputDecoration(labelText: 'Town (optional)', counterText: '')),
            const SizedBox(height: 12),
            TextFormField(controller: instructions, maxLength: 300, decoration: const InputDecoration(labelText: 'Instructions for the driver (optional)', hintText: 'e.g. side door, ring the bell')),
            const SizedBox(height: 12),
            Text('Payment', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            RadioGroup<String>(
              groupValue: pay,
              onChanged: (v) => setState(() => pay = v ?? pay),
              child: Column(children: [
                if (payCard)
                  const RadioListTile<String>(value: 'card', title: Text('Pay now by card'), subtitle: Text('Card, Apple Pay or Google Pay on a secure payment page')),
                if (payCash)
                  RadioListTile<String>(value: 'cash', title: const Text('Cash on delivery'), subtitle: Text('Have ${money(subtotal + fee)} ready for the driver')),
              ]),
            ),
          ] else ...[
            const SizedBox(height: 12),
            TextFormField(controller: collectAt, maxLength: 40, decoration: const InputDecoration(labelText: 'When will you collect? (optional)', hintText: 'e.g. 12:30, or as soon as possible')),
            const Text('Pay at the counter when you collect.', style: TextStyle(color: Colors.black54)),
          ],
          const SizedBox(height: 12),
          TextFormField(controller: note, maxLength: 300, decoration: const InputDecoration(labelText: 'Note for the café (optional)')),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Brand.cream, borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              Row(children: [const Expanded(child: Text('Food')), Text(money(subtotal))]),
              if (delivery) Row(children: [const Expanded(child: Text('Delivery')), Text(fee == 0 ? 'Free' : money(fee))]),
              const SizedBox(height: 4),
              Row(children: [
                const Expanded(child: Text('Total', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
                Text(money(subtotal + fee), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              ]),
            ]),
          ),
          const SizedBox(height: 8),
          const Text('Your name, phone and address go only to the café, to make and deliver this order.', style: TextStyle(color: Colors.black54, fontSize: 13)),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: BusyButton(
            busy: busy,
            onPressed: place,
            icon: delivery && pay == 'card' ? Icons.lock_rounded : null,
            label: delivery
                ? (pay == 'card' ? 'Pay ${money(subtotal + fee)} and order' : 'Place order · ${money(subtotal + fee)}')
                : 'Place order for collection',
          ),
        ),
      ),
    );
  }
}
