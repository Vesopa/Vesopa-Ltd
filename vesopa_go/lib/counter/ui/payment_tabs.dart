import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/connection.dart';
import '../../data/models.dart' show VenueMode;
import '../../data/session.dart';
import '../../payments/go_terminal.dart';
import '../../payments/payment_service.dart';
import '../../payments/stripe_machines.dart';
import '../../payments/stripe_tap.dart' show StripeTapToPay, noTapHere, readerFor, unsupportedPhone;
import '../../payments/teya_machine.dart' show deviceTeyaMachine;
import '../../payments/teya_sdk_mobile.dart' show TeyaMobileSdk;
import '../../reader/vesopa_reader.dart' show VesopaReaders;
import '../../ui/pages/card_machine_page.dart' show deviceMachine;
import '../../ui/pages/stripe_reader_page.dart' show deviceStripeReader;
import '../../ui/tap_to_pay_intro.dart' show showTapToPayIntro;
import '../../ui/tap_to_pay_mark.dart';
import '../../ui/theme.dart';
import '../../ui/tv.dart' show GoDevice;
import '../data/lite_state.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Why Tap to Pay cannot be used on this device; null when it can. One answer
/// for the tab, the pay page's keys and "Reset Tap to Pay", which used to be
/// offered on devices that can never take it and only ever failed there
/// (2026-12-23). An iPad is told it is an iPad first, at a test venue too
/// (2026-12-25: it blamed Apple's approval, which will never help an iPad).
/// [tablet] is no longer asked: the device says itself what it is.
String? tapToPayWhyNot(TapConfig c, {bool? tablet}) {
  if (GoDevice.isTv) return tr('A TV takes cards on a card machine.');
  final never = noTapHere;
  if (never != null) return never;
  if (!tapToPayOnThisPlatform) return unsupportedPhone;
  if (!c.cardMachines.stripe && c.tapProvider != 'stripe') {
    return tr('{0} needs Vesopa Pay set up for the venue (back office, Card Payments).', [tapName(vesopa: true)]);
  }
  return null;
}

/// Whether Tap to Pay takes a card here now: this device, this copy of Go, and
/// cards on it are Vesopa Pay's (a device set to Dojo or Teya chooses it in
/// Settings first). Every page that asks for money asks here. The demo has no
/// venue to ask.
bool canTapHere(TapState s) =>
    tapToPayOnThisPlatform && !GoDevice.isTv && !s.config.bdQrOnly && (s.demo || (s.config.tapProvider == 'stripe' && tapToPayWhyNot(s.config) == null));

/// How this device takes a card, chosen on the device (owner, 2026-12-20:
/// "a changing option from the devices ... like 3 top tab bar"):
///
///   Tap to Pay | Card Machines | QR Pay
///   and under Card Machines:  Teya | Dojo | Vesopa Pay (it was "Vesopa Reader",
///   the small reader's name; the owner, 2026-12-25)
///
/// The same on Android, iPhone and iPad. A tab the device or the venue cannot
/// use stays, greyed, and says why, so nothing moves between devices. The
/// card machine is saved in the back office (Devices, Terminals), where it
/// was only chosen before, so both always agree. Under the tabs: the machine
/// the cards really go to, by name, or that there is none (2026-12-25: it said
/// "Cards go to the Vesopa Reader", which never takes a real card).
class PaymentTabs extends ConsumerStatefulWidget {
  const PaymentTabs({super.key});

  @override
  ConsumerState<PaymentTabs> createState() => _PaymentTabsState();
}

class _PaymentTabsState extends ConsumerState<PaymentTabs> {
  bool _busy = false;
  String? _note;

  /// Whether this page is on top: coming back to it asks again.
  bool _here = false;

  /// The machine this device's cards go to: whether there is one (null: not
  /// known, or the back office could not be asked), its name, and what to do
  /// when there is none.
  bool? _there;
  String _name = '';
  String? _whyNone;
  bool _asked = false;

  /// Tap to Pay is set up on this iPhone; null where that is not a question.
  bool? _setUp;

  static const _machineNames = {'teya': 'Teya', 'dojo': 'Dojo', 'stripe': 'Vesopa Pay'};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final here = ModalRoute.isCurrentOf(context) ?? true;
    if (here && !_here) unawaited(_look());
    _here = here;
  }

  Future<void> _look() async {
    final s = ref.read(tapProvider);
    if (s.demo) return;
    await Future.wait([_findMachine(s), _askTap()]);
  }

  /// The card machine, by the name it has where it was chosen.
  Future<void> _findMachine(TapState s) async {
    final of = machineOf(s.config);
    final api = ref.read(apiProvider);
    var name = '';
    bool? there;
    String? none;
    try {
      if (of == 'stripe') {
        await VesopaReaders.load();
        final r = await api.stripeReaders();
        final reader = readerFor(
            [for (final x in (r['readers'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)], await deviceStripeReader());
        StripeMachines.environment = r['environment'] as String? ?? StripeMachines.environment;
        StripeMachines.usable.value = reader != null;
        there = reader != null;
        name = '${reader?['label'] ?? ''}';
      } else if (of == 'teya') {
        none = await ref.read(paymentsProvider).whyUnavailable();
        there = none == null;
        final teya = s.config.teya;
        if (there && teya.mobileSdk) {
          name = (await TeyaMobileSdk.instance.pairing())?.terminalName ?? '';
        } else if (there) {
          final id = await deviceTeyaMachine() ?? teya.machineId;
          name = '${teya.terminals.where((m) => m['id'] == id).firstOrNull?['name'] ?? ''}';
        }
      } else {
        final r = await api.terminals();
        final id = await deviceMachine() ?? r['default_terminal_id'];
        there = id != null ? true : (r['error'] == null ? false : null);
        if (there == false) none = tr('No Dojo card machine is chosen yet. Choose one in Settings, Dojo card machine.');
        final mine = [for (final x in (r['terminals'] as List? ?? const [])) x as Map].where((m) => m['id'] == id).firstOrNull;
        if (mine?['tid'] != null) name = tr('Machine {0}', [mine!['tid']]);
      }
    } catch (_) {
      // Offline, or no answer: said as it is, below.
    }
    if (!mounted || machineOf(ref.read(tapProvider).config) != of) return;
    setState(() {
      _there = there;
      _name = name;
      _whyNone = none;
      _asked = true;
    });
  }

  /// An iPhone: whether it can take Tap to Pay (kept in [tapSupported]), and
  /// whether it has been set up here.
  Future<void> _askTap() async {
    if (defaultTargetPlatform != TargetPlatform.iOS || noTapHere != null) return;
    final pay = ref.read(paymentsProvider);
    if (pay is! StripeTapToPay) return;
    try {
      await pay.whyUnavailable(manager: true);
    } catch (_) {}
    final done = await pay.isSetUp();
    if (mounted) setState(() => _setUp = done);
  }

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
      if (mounted) {
        setState(() {
          _there = null;
          _name = '';
          _asked = false;
        });
        unawaited(_look());
      }
      return true;
    } on TapApiError catch (e) {
      if (mounted) setState(() => _note = e.message);
      return false;
    } catch (_) {
      if (mounted) setState(() => _note = tr('Could not reach the back office. Try again when this device is online.'));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Card payments are taken here again, not on the other device. The back
  /// office is told as well where the two were paired by a code.
  Future<void> _stopTerminal() async {
    if (GoTerminalChoice.current == null) return;
    final device = ref.read(tapProvider.notifier).deviceId;
    unawaited(ref.read(apiProvider).tillReaderUnpair(device).then((_) {}, onError: (Object _) {}));
    await GoTerminalChoice.set(null);
    // Nothing changed in it, but everything that says where cards go reads it.
    await ref.read(liteSettingsProvider.notifier).set();
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () => unawaited(_look()));
    final s = ref.watch(tapProvider);
    final c = s.config;
    final settings = ref.watch(liteSettingsProvider);
    final store = ref.read(liteSettingsProvider.notifier);
    final t = Theme.of(context).textTheme;
    final m = c.cardMachines;
    final via = cardVia(settings, c, tablet: GoDevice.isIpad);
    final machine = machineOf(c);
    final stripeHere = m.stripe || c.tapProvider == 'stripe';

    // Why a tab cannot be used here; null when it can.
    final tapWhy = tapToPayWhyNot(c);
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
      if (v == 'tap') {
        // On this device, so no longer on another one.
        await _stopTerminal();
        // Vesopa Tap to Pay is Vesopa Pay: the device's provider becomes it.
        if (c.tapProvider != 'stripe' && !await _saveMachine('stripe')) return;
      }
      await store.set(cardVia: v);
      if (mounted) setState(() => _note = null);
    }

    Future<void> pickMachine(String p) async {
      if (_busy) return;
      await _stopTerminal();
      if (p != machine && !await _saveMachine(p)) return;
      await store.set(cardVia: 'machine');
    }

    final tab = switch (via) { 'tap' => 'tap', 'qr' => 'qr', _ => 'machine' };
    // Large letters: the tabs under each other, or the words break in two and
    // the round ends cut them off.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final direction = large ? Axis.vertical : Axis.horizontal;
    final shape = large ? SegmentedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))) : null;
    final terminal = GoTerminalChoice.current;
    final canSend = s.venue?.mode == VenueMode.connected && !s.demo;

    // Where the cards really go, and whether that is a warning.
    (String, bool) machineLine() {
      if (s.demo) return (tr('The demo takes no real cards.'), false);
      if (terminal != null) return (tr('Card payments go to {0}.', [terminal.name]), false);
      final unset = machineWhy(machine);
      if (unset != null) return (unset, true);
      if (machine != 'stripe') {
        if (_there == false) return (_whyNone ?? '', true);
        return _name.isEmpty
            ? (tr('Cards go to the venue\'s {0} card machine.', [_machineNames[machine]]), false)
            : (tr('Cards go to {0}, the venue\'s {1} card machine.', [_name, _machineNames[machine]]), false);
      }
      if (_there == true) {
        return _name.isEmpty
            ? (tr('Cards go to the venue\'s Vesopa Pay card machine.'), false)
            : (tr('Cards go to {0}, the venue\'s Vesopa Pay card machine.', [_name]), false);
      }
      if (_there == null) {
        return (_asked ? tr('Could not check which card machine this device uses. Try again when it is online.') : tr('Checking the card machine…'), false);
      }
      final small = VesopaReaders.current != null;
      if (small && StripeMachines.environment == 'sandbox') return (tr('Test payments go to the Vesopa Reader. No real money is taken.'), false);
      // The Card key then does what pay_page.dart makes of it.
      final then = tapWhy == null
          ? tr('The Card key on this device opens {0}.', [tapName()])
          : c.qrPay.available
              ? tr('The Card key on this device opens QR Pay.')
              : tr('This device cannot take a card yet.');
      return (
        '${small ? tr('The Vesopa Reader takes test payments only, never a real card.') : tr('No card machine is set up for this venue.')} $then',
        true,
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('How this device takes a card'), style: t.titleSmall),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, box) {
          // No icons on a phone: beside them "Machines" broke in two.
          Widget? icon(Widget i) => box.maxWidth < 440 ? null : i;
          return SegmentedButton<String>(
            key: const ValueKey('pay-tabs'),
            showSelectedIcon: false,
            direction: direction,
            style: shape,
            segments: [
              ButtonSegment(value: 'tap', icon: icon(const Icon(Icons.contactless_rounded)), label: Text(tapName(), textAlign: TextAlign.center), enabled: tapWhy == null),
              ButtonSegment(value: 'machine', icon: icon(const Icon(Icons.point_of_sale_rounded)), label: Text(tr('Card Machines'), textAlign: TextAlign.center)),
              ButtonSegment(value: 'qr', icon: icon(const Icon(Icons.qr_code_2_rounded)), label: Text(tr('QR Pay'), textAlign: TextAlign.center), enabled: qrWhy == null),
            ],
            selected: {tab},
            onSelectionChanged: _busy ? null : (v) => pickTab(v.first),
          );
        }),
        const SizedBox(height: 8),
        if (tab == 'machine') ...[
          SegmentedButton<String>(
            key: const ValueKey('machine-tabs'),
            showSelectedIcon: false,
            direction: direction,
            style: shape,
            segments: [
              for (final p in const ['teya', 'dojo', 'stripe'])
                ButtonSegment(value: p, label: Text(_machineNames[p]!), enabled: machineWhy(p) == null && (m.known || p == machine)),
            ],
            // None of them while another device takes the cards.
            emptySelectionAllowed: terminal != null,
            selected: {if (terminal == null) machine},
            onSelectionChanged: _busy ? null : (v) => pickMachine(v.first),
          ),
          const SizedBox(height: 6),
          if (machineLine() case (final text, final warn))
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (warn) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.warning_amber_rounded, size: 18, color: Tp.amber)),
              Expanded(child: Text(text, key: const ValueKey('pay-tabs-machine'), style: t.bodySmall?.copyWith(color: warn ? null : context.goMuted))),
              if (terminal != null)
                TextButton(key: const ValueKey('pay-tabs-stop'), onPressed: _busy ? null : _stopTerminal, child: Text(tr('Stop'))),
            ]),
          // No reader and no Tap to Pay here: the two ways that do work.
          if (terminal == null && machine == 'stripe' && _there == false && tapWhy != null)
            Wrap(spacing: 8, children: [
              if (c.qrPay.available)
                TextButton.icon(
                  key: const ValueKey('pay-tabs-qr'),
                  onPressed: _busy ? null : () => pickTab('qr'),
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: Text(tr('Use QR Pay')),
                ),
              if (canSend)
                TextButton.icon(
                  key: const ValueKey('pay-tabs-phone'),
                  onPressed: _busy ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const GoTerminalPickPage())),
                  icon: const Icon(Icons.contactless_rounded),
                  label: Text(tr('Use another phone')),
                ),
            ]),
        ] else
          Text(
            tab == 'qr'
                ? tr('The customer scans the bill\'s QR code and pays on their own phone.')
                : switch (_setUp) {
                    true => tr('Ready. Customers tap at the top of this iPhone.'),
                    false => tr('Not set up on this iPhone yet. A manager accepts Apple\'s terms once, then everyone can take payments on it.'),
                    null => tr('Customers tap a card, phone or watch on this device ({0}).', [tapName(vesopa: true)]),
                  },
            style: t.bodySmall?.copyWith(color: context.goMuted),
          ),
        if (tab == 'tap' && _setUp == false)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton.icon(
              key: const ValueKey('pay-tabs-setup'),
              onPressed: () => showTapToPayIntro(context, setUp: true),
              icon: const TapToPayMark(size: 20),
              label: Text(tr('Set up Tap to Pay on iPhone')),
            ),
          ),
        // Every greyed tab says why, on every device, so the same three tabs
        // are always there (owner: the same settings on Android and iPad).
        for (final w in {?tapWhy, ?qrWhy})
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
