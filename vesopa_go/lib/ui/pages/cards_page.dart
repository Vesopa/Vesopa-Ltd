/// Every card in one place (owner, 2026-10-30): payment cards and the card
/// machine, staff cards, membership and loyalty cards, and gift cards.
/// A card is read on the one reading page (tapped, shown to the camera or
/// typed) and says whose it is, or what is on it.
library;

import 'package:flutter/material.dart';
import '../../nfc/card_read_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/session.dart';
import '../theme.dart';
import 'card_machine_page.dart';
import 'member_sheet.dart';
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
          onTap: () => MemberSheet.open(context),
        ),
      ]),
      group(tr('Gift cards'), [
        ListTile(
          leading: const Icon(Icons.card_giftcard_rounded),
          title: Text(tr('Check a gift card\'s balance')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => MemberSheet.open(context, gift: true),
        ),
      ]),
    ]);
  }
}
