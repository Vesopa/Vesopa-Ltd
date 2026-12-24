/// More: this phone, Tap to Pay, staff cards, signing out.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../nfc/card_read_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'link_screen_page.dart';

import '../../advisor/advisor_page.dart' show VesopaAiTile;
import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../reader/staff_tap.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/constants.dart' show authIssuer;
import '../../payments/payment_service.dart' show tapToPayOnThisPlatform;
import '../apple_tap_guide.dart';
import '../../payments/stripe_tap.dart' show StripeTapToPay;
import '../add_printers_tile.dart';
import '../tap_to_pay_mark.dart';
import '../theme.dart';
import '../../data/recent_venues.dart';
import '../go_frame.dart' show VenueMark;
import 'connection_page.dart';
import 'play_page.dart';
import '../gateway_mark.dart';
import '../app_version.dart';
import 'onboarding.dart';
import 'features_page.dart';
import '../../remote/remote_page.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// What More shows: everything (the phone's More tab), or on a tablet only the
/// card part (Cards › Card payments and refunds); the rest is under Settings.
enum MoreSection { all, cards }

class MorePage extends ConsumerStatefulWidget {
  const MorePage({this.section = MoreSection.all, super.key});
  final MoreSection section;
  @override
  ConsumerState<MorePage> createState() => _MorePageState();
}

class _MorePageState extends ConsumerState<MorePage> {
  String? _tapStatus;

  @override
  void initState() {
    super.initState();
    ref.read(paymentsProvider).whyUnavailable().then((why) {
      if (mounted) setState(() => _tapStatus = why ?? 'Ready: cards, Apple Pay and Google Pay');
    });
  }

  /// Deleting the person's Vesopa account: what it means, then Vesopa Auth's
  /// deletion page, where they sign in and confirm.
  Future<void> _deleteAccount(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Delete your Vesopa account?')),
        content: Text(tr('Your Vesopa account is the one you sign in with on every Vesopa app. Deleting it removes your sign-in and your personal details. A venue\'s sales records are kept for as long as the law requires. You confirm it on Vesopa\'s account page, which opens next.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Continue'))),
        ],
      ),
    );
    if (ok != true) return;
    final opened = await launchUrl(Uri.parse('$authIssuer/delete-account'), mode: LaunchMode.externalApplication)
        .catchError((_) => false);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('Open auth.vesopa.com/delete-account in a browser to delete your Vesopa account.')),
      ));
    }
  }

  /// A refund, all or part, back to the card: a manager's PIN, always.
  Future<void> _refund(RecentPayment r) async {
    final amount = TextEditingController(text: ((r.totalMinor - r.refundedMinor) / 100).toStringAsFixed(2));
    final pin = TextEditingController();
    final reason = TextEditingController(text: tr('Refund'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Refund {0}', [r.billName])),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Amount (£)'))),
          const SizedBox(height: 10),
          TextField(controller: reason, decoration: InputDecoration(labelText: tr('Reason'))),
          const SizedBox(height: 10),
          TextField(
            controller: pin,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: tr('Manager\'s PIN'),
              helperText: canTapStaff(ref) ? tr('Or leave it empty and tap a manager card on the reader') : null,
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Refund to card'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(tapProvider.notifier);
    final self = (ref.read(tapProvider).clerk?.can(TillPermission.refund) ?? false) && pin.text.trim().isEmpty;
    // No PIN, no refund key of their own, and a Vesopa Reader here: "Manager approval: tap card".
    final byCard = !self && pin.text.trim().isEmpty && canTapStaff(ref);
    final detail = tr('Refund £{0} on {1}', [amount.text.trim(), r.billName]);
    final manager = self
        ? ref.read(tapProvider).clerk
        : byCard
            ? await approveByTap(context, ref, TillPermission.refund, detail: detail)
            : notifier.managerByPin(pin.text.trim(), TillPermission.refund);
    if (!mounted) return;
    if (manager != null && !self && !byCard) logPinApproval(ref, TillPermission.refund, manager, detail: detail);
    if (byCard && manager == null) return;
    if (manager == null) {
      messenger.showSnackBar(SnackBar(content: Text(tr('That is not a manager\'s PIN. Nothing was refunded.'))));
      return;
    }
    final minor = ((double.tryParse(amount.text.trim()) ?? 0) * 100).round();
    if (ref.read(tapProvider).demo) {
      notifier.refunded(r.paymentId, r.refundedMinor + minor);
      messenger.showSnackBar(SnackBar(content: Text(tr('Demo: refunded {0}', [money(minor)]))));
      return;
    }
    try {
      final res = await ref.read(apiProvider).refund(r.paymentId, amountMinor: minor, approvedBy: manager.name, reason: reason.text.trim());
      notifier.refunded(r.paymentId, (res['refunded_minor'] as num?)?.toInt() ?? r.refundedMinor + minor);
      messenger.showSnackBar(SnackBar(content: Text(tr('Refunded {0} to the card', [money(minor)]))));
    } on TapApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _readCard() async {
    final id = await readCard(context, title: tr('Read a staff card'), camera: false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(id == null ? tr('No card read') : tr('Card {0}: put this under the person\'s Staff card in the back office.', [id])),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final t = Theme.of(context).textTheme;
    if (widget.section == MoreSection.cards) {
      // Cards › Card payments and refunds: Tap to Pay and this device's card
      // payments only (owner, 2026-12-19: settings belong under Settings).
      return ListView(padding: const EdgeInsets.all(16), children: [
        if (!s.config.bdQrOnly) _TapToPayCard(status: _tapStatus),
        if (s.recent.isEmpty)
          Card(child: ListTile(leading: Icon(Icons.credit_card_off_rounded), title: Text(tr('No card payments on this device yet')))),
        for (final r in s.recent)
          Card(
            child: ListTile(
              title: Text('${r.billName} · ${money(r.totalMinor)}'),
              subtitle: Text('${TimeOfDay.fromDateTime(r.at).format(context)} · ${r.clerk}'
                  '${r.refundedMinor > 0 ? ' · refunded ${money(r.refundedMinor)}' : ''}'),
              trailing: r.refundedMinor >= r.totalMinor ? Text(tr('Refunded')) : const Icon(Icons.undo_rounded),
              onTap: r.refundedMinor >= r.totalMinor ? null : () => _refund(r),
            ),
          ),
      ]);
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        child: ListTile(
          // The venue's own logo (the club crest at Pontardawe RFC), Go's mark
          // when it has none.
          leading: const SizedBox(width: 48, height: 48, child: Center(child: VenueMark(height: 44, maxWidth: 48))),
          title: Text(s.venue?.name ?? ''),
          subtitle: Text(s.demo
              ? tr('Demo: nothing is real')
              : s.venue?.mode == VenueMode.standalone
                  ? tr('Vesopa Go on its own')
                  : tr('With Vesopa EPOS')),
        ),
      ),
      // A venue that signed up in Go or on go.vesopa.com: its identity,
      // business, bank and licence checks (onboarding.dart).
      if (!s.demo && (s.venue?.mode == VenueMode.standalone || (ref.watch(onboardingGateProvider).value?['signed_up'] == true)))
        Builder(builder: (context) {
          // Steps left for later stay in sight (owner, 2026-11-18: "keep the
          // state where it's not verified"): card payments stay limited.
          final pending = ((ref.watch(onboardingGateProvider).value?['pending'] as List?) ?? const []).length;
          return Card(
          color: pending > 0 ? Tp.amber.withValues(alpha: 0.12) : null,
          child: ListTile(
            leading: Icon(pending > 0 ? Icons.schedule_rounded : Icons.verified_user_rounded, color: pending > 0 ? Tp.amber : null),
            title: Text(tr('Account checks')),
            subtitle: Text(pending > 0
                ? s.config.bangladesh
                    ? tr('{0} step{1} still to come. QR payments are practice until Vesopa approves the venue.', [pending, pending == 1 ? '' : 's'])
                    : tr('{0} check{1} left for later. Card payments stay limited until they are done.', [pending, pending == 1 ? '' : 's'])
                : s.config.bangladesh
                    ? tr('Your identity, business and payout account, approved by Vesopa')
                    : tr('Your identity, business, bank and licence, for live card payments')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const OnboardingPage())),
          ),
        );
        }),
      const SizedBox(height: 12),
      // A Bangladesh venue's QR starter set: ask Vesopa for the rest (2026-12-10).
      if (s.config.bangladesh && s.config.features.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Card(
            child: ListTile(
              key: const ValueKey('request-features'),
              leading: const Icon(Icons.add_circle_outline_rounded),
              title: Text(tr('Request more features')),
              subtitle: Text(tr('Tables, kitchen screens, customers and loyalty, stock and more')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const FeaturesPage())),
            ),
          ),
        ),
      // Vesopa AI (2026-11-16): managers only, first thing on More.
      if (s.config.featureOn('ai')) const VesopaAiTile(),
      if (!s.config.bdQrOnly) _TapToPayCard(status: _tapStatus),
      if (!ref.watch(tapProvider.select((s) => s.demo))) const AddPrintersTile(),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: const Icon(Icons.badge_rounded),
          title: Text(tr('Read a staff card')),
          subtitle: Text(tr('Find a card or fob\'s id to give someone in the back office')),
          onTap: _readCard,
        ),
      ),
      if (!s.demo && s.venue?.mode == VenueMode.connected) ...[
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.qr_code_scanner_rounded),
            title: Text(tr('Connect a screen or TV')),
            subtitle: Text(tr('Scan the code a new screen shows to add it to this venue')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => connectScreen(context, ref),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.settings_remote_rounded),
            title: Text(tr('Control a screen or TV')),
            subtitle: Text(tr('Use this device as the remote for a kitchen TV or customer display')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScreensRemotePage())),
          ),
        ),
      ],
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: const Icon(Icons.sync_rounded),
          title: Text(tr('Refresh staff and menu')),
          subtitle: Text([
            s.online ? 'Up to date with the back office' : 'Offline: showing the last copy',
            if (s.pendingSync > 0) '${s.pendingSync} waiting to send',
          ].join(' · ')),
          onTap: () => ref.read(tapProvider.notifier).refresh(),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: const Icon(Icons.queue_music_rounded),
          title: Text(tr('Vesopa Play (Music)')),
          subtitle: Text(tr('Spotify and Apple Music: choose the music and the speaker')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlayPage())),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: const Icon(Icons.router_rounded),
          title: Text(tr('Network and hardware')),
          subtitle: Text(tr('Wi-Fi, the back office, the venue network, the card reader and printer')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConnectionPage())),
        ),
      ),
      if (s.recent.isNotEmpty) ...[
        const SizedBox(height: 20),
        Text(tr('Card payments on this phone'), style: t.titleMedium),
        const SizedBox(height: 8),
        for (final r in s.recent)
          Card(
            child: ListTile(
              title: Text('${r.billName} · ${money(r.totalMinor)}'),
              subtitle: Text('${TimeOfDay.fromDateTime(r.at).format(context)} · ${r.clerk}'
                  '${r.refundedMinor > 0 ? ' · refunded ${money(r.refundedMinor)}' : ''}'),
              trailing: r.refundedMinor >= r.totalMinor ? Text(tr('Refunded')) : const Icon(Icons.undo_rounded),
              onTap: r.refundedMinor >= r.totalMinor ? null : () => _refund(r),
            ),
          ),
      ],
      const SizedBox(height: 24),
      OutlinedButton.icon(
        onPressed: () => ref.read(tapProvider.notifier).lock(),
        icon: const Icon(Icons.lock_rounded),
        label: Text(tr('Sign off')),
      ),
      const SizedBox(height: 10),
      if (!s.demo)
        OutlinedButton.icon(
          onPressed: () async {
            if (s.pendingSync > 0) {
              // Never switch away from sales the back office has not had yet.
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(tr('{0} sales are still waiting to send. Switch once they have (Refresh staff and menu).', [s.pendingSync])),
              ));
              return;
            }
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(tr('Switch venue or account?')),
                content: Text('This phone signs out of ${s.venue?.name ?? 'this venue'} and gives its till licence back. '
                    'Then choose the Vesopa account and venue to sign in to.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                  FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Switch'))),
                ],
              ),
            );
            if (ok != true) return;
            RecentVenues.switchOnOpen = true;
            await ref.read(tapProvider.notifier).forgetPhone();
          },
          icon: const Icon(Icons.switch_account_rounded),
          label: Text(tr('Switch venue or account')),
        ),
      const SizedBox(height: 10),
      TextButton(
        onPressed: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(tr('Sign this phone out of the venue?')),
              content: Text(tr('It stops being one of the venue\'s tills. A manager signs it in again with Vesopa.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Sign out'))),
              ],
            ),
          );
          if (ok == true) await ref.read(tapProvider.notifier).forgetPhone();
        },
        child: Text(tr('Sign this phone out of {0}', [s.venue?.name ?? 'the venue']), style: t.bodyMedium?.copyWith(color: Tp.danger)),
      ),
      // Both stores ask that an account made in the app can be deleted from it
      // (App Review 5.1.1(v); Google Play's account deletion policy). Vesopa
      // Auth's own page does it, after the person signs in there.
      if (!s.demo)
        TextButton(
          onPressed: () => _deleteAccount(context),
          child: Text(tr('Delete my Vesopa account'), style: t.bodyMedium?.copyWith(color: Tp.danger)),
        ),
      const AppVersionLine(),
    ]);
  }
}

/// Tap to Pay on iPhone in Settings, as Apple's guidelines ask: set it up
/// (Apple's terms, accepted by the venue's account holder) before the first
/// customer, see whether it is ready, and Apple's own guide to taking a
/// payment, always here. The guide opens by itself after the first set-up.
class _TapToPayCard extends ConsumerStatefulWidget {
  const _TapToPayCard({this.status});
  final String? status;

  @override
  ConsumerState<_TapToPayCard> createState() => _TapToPayCardState();
}

class _TapToPayCardState extends ConsumerState<_TapToPayCard> {
  bool? _linked;
  bool _busy = false;
  String? _note;

  bool get _iPhone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    if (!tapToPayOnThisPlatform) return const SizedBox.shrink();
    if (!_iPhone || tablet) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.contactless_rounded, color: context.goLimeInk),
          title: Text(tr('Vesopa Tap to Pay')),
          subtitle: Text(_iPhone
              ? tr('Tap to Pay on iPhone works on iPhone only, not iPad. Use the card machine or QR Pay here.')
              : (widget.status ?? tr('Checking…'))),
          trailing: const GatewayBadge(label: ''),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            TapToPayMark(size: 30, color: context.goLimeInk),
            const SizedBox(width: 14),
            Expanded(child: Text(tr('Tap to Pay on iPhone'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 8),
          GatewayBadge(label: tr('Card payments by')),
          const SizedBox(height: 8),
          Text(
            _linked == true
                ? tr('Set up. Customers tap a contactless card, iPhone, Android phone or watch on the top of this iPhone.')
                : _linked == false
                    ? tr('Not set up yet. The venue\'s account holder accepts Apple\'s terms once, then any iPhone at the venue can take payments.')
                    : (widget.status ?? tr('Checking…')),
            style: t.bodyMedium,
          ),
          if (_note != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_note!, style: t.bodySmall?.copyWith(color: context.goMuted))),
          // Stripe (2026-11-08): Apple's terms and this iPhone's set-up done here,
          // by a manager, before the first sale rather than in front of a customer.
          if (ref.watch(paymentsProvider) case final StripeTapToPay stripe when _iPhone) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('ttp-stripe-setup'),
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() {
                        _busy = true;
                        _note = 'Getting Tap to Pay ready on this iPhone. The first time, Apple asks to accept its terms; it can take a minute or two.';
                      });
                      final why = await stripe.prepare();
                      if (!mounted) return;
                      // Apple's own screens, straight after its terms.
                      if (why == null) await showAppleTapGuide(this.context);
                      if (!mounted) return;
                      setState(() {
                        _busy = false;
                        _note = why ?? 'Ready. Take a payment: the customer taps on the top of this iPhone.';
                      });
                    },
              icon: const TapToPayMark(size: 20),
              label: Text(tr('Set up Tap to Pay on this iPhone')),
            ),
          ],
          TextButton.icon(
            key: const ValueKey('ttp-how'),
            onPressed: () => showAppleTapGuide(context),
            icon: const Icon(Icons.help_outline_rounded, size: 20),
            label: Text(tr('How to use Tap to Pay on iPhone')),
          ),
        ]),
      ),
    );
  }
}
