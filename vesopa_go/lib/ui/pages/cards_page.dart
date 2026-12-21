/// Every card in one place (owner, 2026-10-30): payment cards and the card
/// machine, staff cards, membership and loyalty cards, and gift cards.
/// A card can be tapped on the device (NFC) or its number typed.
library;

import 'package:flutter/material.dart';
import '../../nfc/card_read_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../theme.dart';
import 'card_machine_page.dart';
import 'more.dart';
import '../gateway_mark.dart';
import 'stripe_reader_page.dart';
import 'vesopa_reader_page.dart';
import 'package:vesopa_go/l10n/tr.dart';

class CardsPage extends ConsumerWidget {
  const CardsPage({super.key});

  void _open(BuildContext context, String title, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: page),
      ));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    Widget group(String title, List<Widget> rows) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Text(title.toUpperCase(), style: t.labelSmall?.copyWith(letterSpacing: 0.6, color: context.goMuted)),
            ),
            Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: rows)),
          ]),
        );
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      // Bangladesh: customers pay by QR through BosheBoshe; no machine or reader.
      if (ref.watch(tapProvider.select((s) => s.config.bangladesh)))
        group(tr('Payments'), [
          ListTile(
            leading: Icon(Icons.qr_code_2_rounded),
            title: Text(tr('QR Pay with BosheBoshe')),
            subtitle: Text(tr('Customers scan the bill\'s QR and pay with bKash, Nagad, Rocket or a card. Take it from Pay on any bill.')),
          ),
        ])
      else
      group(tr('Payment cards'), [
        // Dojo's and Teya's machines, or a Stripe venue's readers.
        if (ref.watch(cardGatewayProvider) == CardGateway.stripe)
          ListTile(
            leading: const Icon(Icons.point_of_sale_rounded),
            title: Text(tr('Card reader')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open(context, tr('Card reader'), const StripeReaderPage()),
          )
        else
          ListTile(
            leading: const Icon(Icons.point_of_sale_rounded),
            title: Text(tr('Card machine')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open(context, tr('Card machine'), const CardMachinePage()),
          ),
        // An ESP32 + PN532 reader set up over Bluetooth, used over Wi-Fi (test payments).
        ListTile(
          leading: const Icon(Icons.contactless_rounded),
          title: Text(tr('Vesopa Reader Connect')),
          subtitle: Text(tr('Add a Vesopa Reader and take test payments')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VesopaReaderPage())),
        ),
        ListTile(
          leading: const Icon(Icons.credit_card_rounded),
          title: Text(tr('Card payments and refunds')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _open(context, tr('Card payments'), const MorePage(section: MoreSection.cards)),
        ),
      ]),
      group(tr('Staff cards'), [
        ListTile(
          leading: const Icon(Icons.badge_rounded),
          title: Text(tr('Read a staff card')),
          // Not the payment symbol: this reads a staff card, not a payment (HIG).
          trailing: const Icon(Icons.nfc_rounded),
          onTap: () async {
            final id = await readCard(context, title: tr('Read a staff card'), camera: false);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(id == null ? tr('No card read') : tr('Card {0}: put this under the person\'s Staff card in the back office.', [id])),
            ));
          },
        ),
      ]),
      group(tr('Membership and loyalty cards'), [
        ListTile(
          leading: const Icon(Icons.card_membership_rounded),
          title: Text(tr('Check a member\'s card')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _lookup(context, ref, member: true),
        ),
      ]),
      group(tr('Gift cards'), [
        ListTile(
          leading: const Icon(Icons.card_giftcard_rounded),
          title: Text(tr('Check a gift card\'s balance')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _lookup(context, ref, member: false),
        ),
      ]),
    ]);
  }

  /// A card's number, tapped (NFC) or typed, then what it holds.
  Future<void> _lookup(BuildContext context, WidgetRef ref, {required bool member}) async {
    final ctl = TextEditingController();
    final number = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(member ? tr('Member\'s card') : tr('Gift card')),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(
            labelText: tr('Card number'),
            suffixIcon: IconButton(
              tooltip: tr('Tap the card'),
              icon: const Icon(Icons.contactless_rounded),
              onPressed: () async {
                final id = await readCard(c, title: tr('Tap or scan the card'));
                if (id != null) ctl.text = id;
              },
            ),
          ),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(tr('Look up'))),
        ],
      ),
    );
    if (number == null || number.isEmpty || !context.mounted) return;
    String title;
    String body;
    try {
      if (member) {
        final m = await ref.read(apiProvider).member(number);
        title = m.name;
        final pts = m.pointsBalance % 1 == 0 ? m.pointsBalance.toInt().toString() : m.pointsBalance.toStringAsFixed(2);
        body = '${m.number.isEmpty ? '' : 'Member ${m.number}\n'}$pts points, worth ${money(m.balanceWorthMinor)}';
      } else {
        final g = await ref.read(apiProvider).giftCard(number);
        num n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
        title = tr('Gift card {0}', [g['code'] ?? number]);
        body = '${money(n(g['available_minor'] ?? g['balance_minor']).toInt())} on the card'
            '${g['expired'] == true ? '\nExpired' : ''}';
      }
    } on TapApiError catch (e) {
      title = tr('Not found');
      body = e.message;
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(title: Text(title), content: Text(body), actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Done')))]),
    );
  }
}
