import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/session.dart';
import '../../ui/tv.dart' show GoDevice;
import '../../payments/payment_service.dart';
import '../../payments/stripe_tap.dart' show noTapInThisBuild;
import '../../ui/theme.dart';
import '../data/lite_state.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Why Tap to Pay cannot be used on this device; null when it can. One answer
/// for the tab and for "Reset Tap to Pay", which used to be offered on devices
/// that can never take it and only ever failed there (2026-12-23).
String? tapToPayWhyNot(TapConfig c, {required bool tablet}) {
  if (GoDevice.isTv) return tr('A TV takes cards on a card machine.');
  if (defaultTargetPlatform == TargetPlatform.iOS && tablet && !c.testVenue) return tr('Apple offers Tap to Pay on iPhone only, not iPad.');
  if (!tapToPayOnThisPlatform) return noTapInThisBuild;
  if (!c.cardMachines.stripe && c.tapProvider != 'stripe') {
    return tr('Vesopa Tap to Pay needs Vesopa Pay set up for the venue (back office, Card Payments).');
  }
  return null;
}

/// How this device takes a card, chosen on the device (owner, 2026-12-20:
/// "a changing option from the devices ... like 3 top tab bar"):
///
///   Tap to Pay | Card Machines | QR Pay
///   and under Card Machines:  Teya | Dojo | Vesopa Reader
///
/// The same on Android, iPhone and iPad. A tab the device or the venue cannot
/// use stays, greyed, and says why, so nothing moves between devices. The
/// card machine is saved in the back office (Devices, Terminals), where it
/// was only chosen before, so both always agree.
class PaymentTabs extends ConsumerStatefulWidget {
  const PaymentTabs({super.key});

  @override
  ConsumerState<PaymentTabs> createState() => _PaymentTabsState();
}

class _PaymentTabsState extends ConsumerState<PaymentTabs> {
  bool _busy = false;
  String? _note;

  static const _machineNames = {'teya': 'Teya', 'dojo': 'Dojo', 'stripe': 'Vesopa Reader'};

  /// The machine this device uses now: its own choice, else the venue's.
  static String machineOf(TapConfig c) {
    final own = c.cardMachines.own;
    if (own.isNotEmpty) return own;
    if (c.tapProvider == 'stripe') return 'stripe';
    if (c.teya.any) return 'teya';
    return 'dojo';
  }

  Future<bool> _saveMachine(String provider) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await ref.read(apiProvider).setCardProvider(provider);
      await ref.read(tapProvider.notifier).refresh();
      return true;
    } on TapApiError catch (e) {
      if (mounted) setState(() => _note = e.message);
      return false;
    } catch (_) {
      if (mounted) setState(() => _note = 'Could not reach the back office. Try again when this device is online.');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final c = s.config;
    final settings = ref.watch(liteSettingsProvider);
    final store = ref.read(liteSettingsProvider.notifier);
    final t = Theme.of(context).textTheme;
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final m = c.cardMachines;
    final via = cardVia(settings, c, tablet: tablet);
    final machine = machineOf(c);
    final stripeHere = m.stripe || c.tapProvider == 'stripe';

    // Why a tab cannot be used here; null when it can.
    final tapWhy = tapToPayWhyNot(c, tablet: tablet);
    final String? qrWhy = c.qrPay.known && !c.qrPay.available
        ? tr('QR Pay needs an online card key: back office, Card Payments, Online checkout.')
        : null;
    String? machineWhy(String p) => switch (p) {
          'teya' when !(m.teya || c.teya.any) => tr('Teya is not set up for this venue.'),
          'dojo' when !m.dojo => tr('Dojo is not set up for this venue.'),
          'stripe' when !stripeHere => tr('Vesopa Pay is not set up for this venue.'),
          _ => null,
        };

    Future<void> pickTab(String v) async {
      if (_busy) return;
      if (v == 'tap' && c.tapProvider != 'stripe') {
        // Vesopa Tap to Pay is Vesopa Pay: the device's provider becomes it.
        if (!await _saveMachine('stripe')) return;
      }
      await store.set(cardVia: v);
      if (mounted) setState(() => _note = null);
    }

    Future<void> pickMachine(String p) async {
      if (_busy) return;
      if (p != machine && !await _saveMachine(p)) return;
      await store.set(cardVia: 'machine');
    }

    final tab = switch (via) { 'tap' => 'tap', 'qr' => 'qr', _ => 'machine' };

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('How this device takes a card'), style: t.titleSmall),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          key: const ValueKey('pay-tabs'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'tap', icon: const Icon(Icons.contactless_rounded), label: Text(tr('Tap to Pay')), enabled: tapWhy == null),
            ButtonSegment(value: 'machine', icon: Icon(Icons.point_of_sale_rounded), label: Text(tr('Card Machines'))),
            ButtonSegment(value: 'qr', icon: const Icon(Icons.qr_code_2_rounded), label: Text(tr('QR Pay')), enabled: qrWhy == null),
          ],
          selected: {tab},
          onSelectionChanged: _busy ? null : (v) => pickTab(v.first),
        ),
        const SizedBox(height: 8),
        if (tab == 'machine') ...[
          SegmentedButton<String>(
            key: const ValueKey('machine-tabs'),
            showSelectedIcon: false,
            segments: [
              for (final p in const ['teya', 'dojo', 'stripe'])
                ButtonSegment(value: p, label: Text(_machineNames[p]!), enabled: machineWhy(p) == null && (m.known || p == machine)),
            ],
            selected: {machine},
            onSelectionChanged: _busy ? null : (v) => pickMachine(v.first),
          ),
          const SizedBox(height: 6),
          Text(
            machine == 'stripe'
                ? tr('Cards go to the Vesopa Reader (Vesopa Pay).')
                : tr('Cards go to the venue\'s {0} card machine.', [_machineNames[machine]]),
            style: t.bodySmall?.copyWith(color: context.goMuted),
          ),
        ] else
          Text(
            tab == 'tap'
                ? tr('Customers tap a card, phone or watch on this device (Vesopa Tap to Pay).')
                : tr('The customer scans the bill\'s QR code and pays on their own phone.'),
            style: t.bodySmall?.copyWith(color: context.goMuted),
          ),
        // Every greyed tab says why, on every device, so the same three tabs
        // are always there (owner: the same settings on Android and iPad).
        for (final w in {if (tapWhy != null) tr('Tap to Pay: {0}', [tapWhy]), if (qrWhy != null) tr('QR Pay: {0}', [qrWhy])})
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(w, style: t.bodySmall?.copyWith(color: context.goMuted)),
          ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (_note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_note!, style: t.bodySmall?.copyWith(color: Tp.danger)),
          ),
        if (settings.cardVia.isNotEmpty || m.own.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('pay-tabs-venue'),
              onPressed: _busy
                  ? null
                  : () async {
                      if (m.own.isNotEmpty && !await _saveMachine('')) return;
                      await store.set(cardVia: '');
                    },
              child: Text(tr('Use the venue\'s choice')),
            ),
          ),
      ]),
    );
  }
}
