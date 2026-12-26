/// What the card readers say of themselves, for Settings and Network and
/// hardware: this device's Vesopa Reader, live, and the reader or card machine
/// its card payments go to.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/session.dart';
import '../payments/stripe_machines.dart';
import '../payments/teya_machine.dart' show deviceTeyaMachine;
import '../reader/vesopa_reader.dart';
import 'gateway_mark.dart';
import 'pages/card_machine_page.dart';
import 'pages/stripe_reader_page.dart';
import 'pages/vesopa_reader_page.dart';
import 'theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// How something is now, with a green or an amber dot before it. No dot while
/// [ok] is not known, or when there is nothing good or bad to say.
class StateLine extends StatelessWidget {
  const StateLine(this.text, {super.key, this.ok, this.style});
  final String text;
  final bool? ok;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          if (ok != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                width: 9,
                height: 9,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(color: ok! ? Tp.green : Tp.amber, shape: BoxShape.circle),
              ),
            ),
          TextSpan(text: text),
        ]),
        style: style,
      );
}

/// Keeps the paired Vesopa Reader's state fresh while [child] is the page on
/// show: as it opens, when the app comes back, and [every] so often.
class ReaderWatch extends ConsumerStatefulWidget {
  const ReaderWatch({super.key, this.every = const Duration(seconds: 30), required this.child});
  final Duration every;
  final Widget child;

  @override
  ConsumerState<ReaderWatch> createState() => _ReaderWatchState();
}

class _ReaderWatchState extends ConsumerState<ReaderWatch> {
  Timer? _timer;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _check);
    _timer = Timer.periodic(widget.every, (_) => _check());
    unawaited(_check(opening: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.dispose();
    super.dispose();
  }

  Future<void> _check({bool opening = false}) async {
    // Not under another page, nor with the app away.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == AppLifecycleState.hidden || life == AppLifecycleState.paused) return;
    if (!opening && ModalRoute.of(context)?.isCurrent == false) return;
    if (ref.read(tapProvider).demo) return;
    await VesopaReaders.restore();
    // Nothing is looked for on the Wi-Fi until there is a reader to find: an
    // iPhone asks about the local network the first time.
    if (!mounted || VesopaReaders.current == null) return;
    unawaited(VesopaReaders.load());
    await VesopaReaders.check(ref.read(apiProvider));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The Vesopa Reader's row: which one, and whether it works now. It says what
/// the reader's own page says, inside a [ReaderWatch].
class VesopaReaderTile extends StatelessWidget {
  const VesopaReaderTile({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([VesopaReaders.paired, VesopaReaders.link]),
        builder: (context, _) {
          final r = VesopaReaders.current;
          final link = VesopaReaders.link.value;
          return ListTile(
            leading: const Icon(Icons.contactless_rounded),
            title: Text(r == null ? tr('Add a Vesopa Reader') : tr('Vesopa Reader')),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              StateLine(link.text, ok: link.ok),
              if (r != null) Text([r.name, r.id, tr('test payments only')].join(' · ')),
            ]),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VesopaReaderPage())),
          );
        },
      );
}

/// What the reader or card machine for [gateway] is called.
String cardMachineTitle(CardGateway gateway) => switch (gateway) {
      CardGateway.stripe => tr('Card machine'),
      CardGateway.teya => tr('Teya card machine'),
      CardGateway.dojo => tr('Dojo card machine'),
    };

/// Its page: which one this device uses, adding one, pairing one.
Widget cardMachinePage(CardGateway gateway) => Scaffold(
      appBar: AppBar(title: Text(cardMachineTitle(gateway))),
      body: switch (gateway) {
        CardGateway.stripe => const StripeReaderPage(),
        CardGateway.teya => const TeyaMachinesPage(),
        CardGateway.dojo => const CardMachinePage(),
      },
    );

/// The reader or card machine this device's card payments go to now, by name,
/// and whether it is ready; null when only the machine itself could say.
Future<({String text, bool? ok})> cardMachineNow(WidgetRef ref, CardGateway gateway) async {
  final api = ref.read(apiProvider);
  final session = ref.read(tapProvider.notifier);
  final teya = ref.read(tapProvider).config.teya;
  List<Map<String, dynamic>> rows(Object? list) => [for (final x in (list as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)];
  try {
    switch (gateway) {
      case CardGateway.stripe:
        final chosen = await deviceStripeReader();
        final readers = rows((await api.stripeReaders())['readers']).where(StripeMachines.serverDriven);
        // As a payment picks it (stripe_tap.dart).
        final r = readers.where((r) => r['id'] == chosen).firstOrNull ??
            readers.where((r) => r['status'] == 'online').firstOrNull ??
            readers.firstOrNull;
        if (r == null) return (text: tr('None yet. Tap to add one'), ok: false);
        final on = r['status'] == 'online';
        return (text: '${r['label'] ?? r['id']} · ${on ? tr('Online') : tr('Offline')}', ok: on);
      case CardGateway.teya when teya.mobileSdk:
        final p = await session.teyaStart();
        if (p == null || !p.paired) return (text: tr('Not paired yet. Tap to pair'), ok: false);
        return (text: tr('Paired with {0}', [p.terminalName ?? p.terminalId]), ok: true);
      case CardGateway.teya:
        final id = await deviceTeyaMachine() ?? teya.machineId;
        if (id == null) return (text: tr('None chosen. Tap to choose one'), ok: false);
        final name = '${teya.terminals.where((m) => m['id'] == id).firstOrNull?['name'] ?? ''}';
        return (text: name.isEmpty ? id : name, ok: null);
      case CardGateway.dojo:
        final own = await deviceMachine();
        final list = await api.terminals();
        final id = own ?? list['default_terminal_id'];
        if (id == null) return (text: tr('None chosen. Tap to choose one'), ok: false);
        final m = rows(list['terminals']).where((m) => m['id'] == id).firstOrNull;
        // Dojo lists the machines that are free: one that is not there is off, or busy.
        if (m == null) return (text: list['error'] == null ? tr('Not ready. Is it switched on?') : tr('Could not be checked just now'), ok: false);
        return (text: '${tr('Machine {0}', [m['tid'] ?? id])} · ${tr('${m['status'] ?? 'Unknown'}')}', ok: m['status'] == 'Available');
    }
  } catch (_) {
    return (text: tr('Could not be checked just now'), ok: false);
  }
}
