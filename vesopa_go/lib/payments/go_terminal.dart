/// Sending a card payment to another device: a Vesopa Go card terminal.
///
/// The asking side of lib/modes/terminal_mode_page.dart. A Go till (an iPad on
/// the counter, say) chooses one of the venue's card terminals in Settings;
/// from then on its card payments go to that device instead of its own reader
/// or the venue's card machine.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../ui/theme.dart';
import 'payment_check.dart';
import 'payment_service.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The card terminal this device sends its card payments to, if any.
class GoTerminalChoice {
  const GoTerminalChoice(this.deviceId, this.name);
  final String deviceId;
  final String name;

  static const _idKey = 'go_card_terminal_id';
  static const _nameKey = 'go_card_terminal_name';

  static GoTerminalChoice? _current;

  /// Read at start, so the pay page can decide without waiting.
  static GoTerminalChoice? get current => _current;

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final id = p.getString(_idKey);
      _current = id == null || id.isEmpty ? null : GoTerminalChoice(id, p.getString(_nameKey) ?? 'Card terminal');
    } catch (_) {
      _current = null;
    }
  }

  static Future<void> set(GoTerminalChoice? choice) async {
    _current = choice;
    try {
      final p = await SharedPreferences.getInstance();
      if (choice == null) {
        await p.remove(_idKey);
        await p.remove(_nameKey);
      } else {
        await p.setString(_idKey, choice.deviceId);
        await p.setString(_nameKey, choice.name);
      }
    } catch (_) {}
  }
}

/// The terminal's step names, as this device's own.
PayStep? _stepOf(String? name) {
  for (final s in PayStep.values) {
    if (s.name == name) return s;
  }
  return null;
}

/// What the till is told once the terminal has answered.
PaymentOutcome terminalOutcome(Map<String, dynamic> r) {
  final message = r['message'] as String?;
  final id = r['payment_id'] as String?;
  return switch ('${r['status']}') {
    'paid' => PaymentOutcome(PayResult.paid, paymentId: id),
    'declined' => PaymentOutcome(PayResult.declined, paymentId: id, message: message ?? tr('The card was declined.')),
    'cancelled' => PaymentOutcome(PayResult.cancelled, message: message ?? tr('Cancelled.')),
    'expired' => PaymentOutcome(PayResult.unavailable, message: message ?? tr('The card terminal did not answer. Nothing was taken.')),
    _ => r['uncertain'] == true
        ? PaymentOutcome(PayResult.uncertain, paymentId: id, message: message ?? tr('No answer from the card terminal. Check it before taking the payment again.'))
        : PaymentOutcome(PayResult.unavailable, message: message ?? tr('The card terminal could not take the payment.')),
  };
}

/// Send [amountMinor] to [terminal] and follow it to its verdict.
Future<PaymentOutcome> takeOnGoTerminal(
  TapApi api, {
  required GoTerminalChoice terminal,
  required int amountMinor,
  required String from,
  String? billRef,
  String? clerk,
  void Function(PayStep step)? onStep,
  PayControl? control,
  Duration every = const Duration(seconds: 1),
  Duration quiet = const Duration(seconds: 90),
}) async {
  onStep?.call(PayStep.preparing);
  // Named here, so sent twice it is one payment.
  final ask = control?.askId ?? const Uuid().v4();
  await control?.onRef?.call('$goTerminalPrefix$ask', known: false);
  final String id;
  try {
    final r = await sendUntilAnswered(
        () => api.terminalPay(deviceId: terminal.deviceId, amountMinor: amountMinor, reference: billRef, from: from, clerk: clerk, id: ask));
    id = '${r['id']}';
  } on TapApiError catch (e) {
    // Refused before anything was sent to the terminal: nothing was taken.
    if (!answerLost(e)) return PaymentOutcome(PayResult.unavailable, message: e.message);
    final found = await lookUpPayment(api, '$goTerminalPrefix$ask', known: false);
    return found == null || found.result == PayResult.uncertain ? notKnown('$goTerminalPrefix$ask') : found;
  }
  final asked = '$goTerminalPrefix$id';
  await control?.onRef?.call(asked, known: true);
  onStep?.call(PayStep.onMachine);
  var cancelSent = false;
  final heard = Stopwatch()..start();
  var silent = 0;
  PayStep? last;
  while (true) {
    await Future<void>.delayed(every);
    if (control != null && control.cancelRequested && !cancelSent) {
      cancelSent = true;
      onStep?.call(PayStep.cancelling);
      try {
        await api.terminalCancel(id);
      } on TapApiError {
        cancelSent = false;
      }
    }
    Map<String, dynamic> r;
    try {
      r = await api.terminalRequest(id);
      silent = 0;
      heard.reset();
    } on TapApiError catch (e) {
      if (e.status == 404) {
        return PaymentOutcome(PayResult.uncertain, paymentId: asked, message: tr('The card terminal lost this payment. Check it before taking it again.'));
      }
      // No signal on this device. The terminal may still be taking the card.
      // By the clock too: a network that never answers takes 20 seconds a time,
      // which would keep the clerk on this page for half an hour.
      if (++silent > 90 || heard.elapsed > quiet) {
        return PaymentOutcome(PayResult.uncertain, paymentId: asked, message: tr('No answer from the card terminal. Check it before taking the payment again.'));
      }
      continue;
    }
    final status = '${r['status']}';
    if (status == 'waiting' || status == 'started') {
      final step = _stepOf(r['step'] as String?);
      if (step != null && step != last && !cancelSent) {
        last = step;
        // "Hold the card to this device" is the terminal's own screen; here
        // it is "on the machine".
        onStep?.call(step == PayStep.waitingForCard ? PayStep.onMachine : step);
      }
      continue;
    }
    return terminalOutcome(r);
  }
}

/// The Go card terminal the server has this device paired with (the Vesopa
/// Reader pairing, src/till_reader.js `paired`), or null.
GoTerminalChoice? pairedChoiceOf(Object? paired) {
  if (paired is! Map || paired['kind'] != 'go') return null;
  final id = '${paired['device_id'] ?? ''}';
  if (id.isEmpty) return null;
  final name = '${paired['name'] ?? ''}'.trim();
  return GoTerminalChoice(id, name.isEmpty ? 'Vesopa Go' : name);
}

/// The Go card terminals in a Vesopa Reader answer, this device left out
/// (hardware readers are the Windows till's).
List<Map<String, dynamic>> goReadersOf(Object? readers, String self) => [
      for (final r in readers is List ? readers : const [])
        if (r is Map && r['kind'] == 'go' && '${r['device_id'] ?? ''}'.isNotEmpty && r['device_id'] != self)
          Map<String, dynamic>.from(r),
    ];

/// Settings: which card terminal this device sends its card payments to.
///
/// Where the server allows the Vesopa Reader pairing (2026-12-17, The Vesopa
/// Kitchen first) the other Go is paired by the code it shows, as a Windows
/// till pairs it; elsewhere it is picked from the list, as before.
class GoTerminalPickPage extends ConsumerStatefulWidget {
  const GoTerminalPickPage({super.key});

  @override
  ConsumerState<GoTerminalPickPage> createState() => _GoTerminalPickPageState();
}

class _GoTerminalPickPageState extends ConsumerState<GoTerminalPickPage> {
  List<Map<String, dynamic>> _found = const [];
  String? _error;
  bool _busy = true;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _again = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_load(quiet: true)));
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  /// Null until asked; then whether this venue pairs by code (till_reader.js).
  bool? _pairs;

  /// The paired terminal as the server has it, and whether it is awake.
  bool _pairedOnline = false;
  bool _pairing = false;

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _busy = true);
    final api = ref.read(apiProvider);
    final self = ref.read(tapProvider.notifier).deviceId;
    try {
      // The Vesopa Reader pairing, where the server allows it. A server
      // without it (or a refusal) keeps the list as it was.
      Map<String, dynamic>? reader;
      if (_pairs != false) {
        try {
          final r = await api.tillReader(self);
          reader = r['allowed'] == true ? r : null;
        } on TapApiError catch (e) {
          if (e.status == 0) rethrow;
          reader = null;
        }
      }
      if (reader != null) {
        final paired = pairedChoiceOf(reader['paired']);
        final mine = GoTerminalChoice.current;
        // The server's pairing wins: made here, on the back office, or ended there.
        if (paired != null && (paired.deviceId != mine?.deviceId || paired.name != mine?.name)) {
          await GoTerminalChoice.set(paired);
        }
        if (!mounted) return;
        setState(() {
          _pairs = true;
          _found = goReadersOf(reader!['readers'], self);
          _pairedOnline = reader['paired'] is Map && (reader['paired'] as Map)['online'] == true;
          _error = null;
        });
        return;
      }
      final r = await api.terminalsAwake(self);
      if (!mounted) return;
      setState(() {
        _pairs = false;
        _found = [for (final t in r['terminals'] as List? ?? const []) Map<String, dynamic>.from(t as Map)];
        _error = null;
      });
    } on TapApiError catch (e) {
      if (mounted && !quiet) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Ask [f] to show a code, then take the code typed here.
  Future<void> _pair(Map<String, dynamic> f) async {
    if (_pairing) return;
    final api = ref.read(apiProvider);
    final session = ref.read(tapProvider.notifier);
    final device = '${f['device_id']}';
    final name = '${f['name'] ?? 'Vesopa Go'}';
    setState(() => _pairing = true);
    try {
      await api.tillReaderPair(tillId: session.deviceId, tillName: session.terminalLabel, deviceId: device);
    } on TapApiError catch (e) {
      if (mounted) {
        setState(() => _pairing = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _pairing = false);
    final paired = await showDialog<GoTerminalChoice>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _PairCodeDialog(
        name: name,
        confirm: (code) async {
          try {
            final r = await api.tillReaderConfirm(tillId: session.deviceId, tillName: session.terminalLabel, deviceId: device, code: code);
            return (choice: pairedChoiceOf(r['paired']) ?? GoTerminalChoice(device, name), error: null, ended: false);
          } on TapApiError catch (e) {
            return (choice: null, error: e.message, ended: e.status == 410);
          }
        },
      ),
    );
    if (paired == null || !mounted) return;
    await _choose(paired);
    unawaited(_load(quiet: true));
  }

  Future<void> _unpair() async {
    try {
      await ref.read(apiProvider).tillReaderUnpair(ref.read(tapProvider.notifier).deviceId);
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    await _choose(null);
    unawaited(_load(quiet: true));
  }

  Future<void> _choose(GoTerminalChoice? choice) async {
    await GoTerminalChoice.set(choice);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(choice == null ? tr('Card payments are taken on this device again.') : tr('Card payments now go to {0}.', [choice.name])),
    ));
  }

  /// Pairing by code: this device as the till, another Go as its Vesopa Reader.
  Widget _pairingBody(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final mine = GoTerminalChoice.current;
    final others = [for (final f in _found) if (f['device_id'] != mine?.deviceId) f];
    return Scaffold(
      appBar: AppBar(title: Text(tr('Card terminal'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(
            tr('Pair this device with another Vesopa Go in Card terminal mode, with NFC. Card payments then go there and the customer taps on it; the sale stays here.'),
            style: t.bodyLarge?.copyWith(color: context.goMuted, height: 1.4),
          ),
          const SizedBox(height: 16),
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger))),
          if (mine != null)
            Card(
              key: const ValueKey('go-terminal-paired'),
              child: ListTile(
                leading: Icon(Icons.contactless_rounded, color: _pairedOnline ? Tp.green : Tp.amber),
                title: Text(mine.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(_pairedOnline ? tr('Paired · card payments go here') : tr('Paired · asleep or switched off just now')),
                trailing: TextButton(onPressed: _unpair, child: Text(tr('Unpair'))),
              ),
            ),
          if (others.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(mine == null ? tr('Card terminals awake') : tr('Pair another instead'), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
          ],
          for (final f in others)
            Card(
              child: ListTile(
                leading: Icon(Icons.contactless_rounded, color: f['ready'] == false ? Tp.amber : Tp.green),
                title: Text('${f['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(f['ready'] == false
                    ? '${f['why'] ?? 'Cannot take cards yet'}'
                    : (f['busy'] == true ? tr('Taking a payment') : tr('Ready'))),
                trailing: FilledButton.tonal(
                  onPressed: _pairing ? null : () => _pair(f),
                  child: Text(tr('Pair')),
                ),
              ),
            ),
          if (others.isEmpty && mine == null && !_busy)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(children: [
                Icon(Icons.contactless_outlined, size: 56, color: context.goMuted),
                const SizedBox(height: 12),
                Text(tr('No card terminal is awake'), style: t.titleMedium),
                const SizedBox(height: 6),
                Text(
                  tr('On the other device open Vesopa Go, then Settings, and switch it to Card terminal. It appears here within a few seconds. Tap Pair, then type the code it shows.'),
                  textAlign: TextAlign.center,
                  style: t.bodyMedium?.copyWith(color: context.goMuted),
                ),
              ]),
            ),
          if (_busy || _pairing) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_pairs == true) return _pairingBody(context);
    final t = Theme.of(context).textTheme;
    final mine = GoTerminalChoice.current;
    final listed = _found.any((f) => f['device_id'] == mine?.deviceId);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Card terminal'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(
            tr('Send this device\'s card payments to another device running Vesopa Go as a Card terminal. The customer taps there; the sale stays here.'),
            style: t.bodyLarge?.copyWith(color: context.goMuted, height: 1.4),
          ),
          const SizedBox(height: 16),
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger))),
          if (mine != null && !listed)
            Card(
              child: ListTile(
                leading: const Icon(Icons.contactless_rounded, color: Tp.amber),
                title: Text(mine.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(tr('In use here · asleep or switched off just now')),
                trailing: TextButton(onPressed: () => _choose(null), child: Text(tr('Stop using'))),
              ),
            ),
          for (final f in _found)
            Card(
              child: ListTile(
                leading: Icon(Icons.contactless_rounded, color: f['ready'] == false ? Tp.amber : Tp.green),
                title: Text('${f['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(f['ready'] == false
                    ? '${f['why'] ?? 'Cannot take cards yet'}'
                    : (f['busy'] == true ? tr('Taking a payment') : tr('Ready'))),
                trailing: f['device_id'] == mine?.deviceId
                    ? TextButton(onPressed: () => _choose(null), child: Text(tr('Stop using')))
                    : FilledButton.tonal(
                        onPressed: () => _choose(GoTerminalChoice('${f['device_id']}', '${f['name']}')),
                        child: Text(tr('Use here')),
                      ),
              ),
            ),
          if (_found.isEmpty && !_busy)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(children: [
                Icon(Icons.contactless_outlined, size: 56, color: context.goMuted),
                const SizedBox(height: 12),
                Text(tr('No card terminal is awake'), style: t.titleMedium),
                const SizedBox(height: 6),
                Text(
                  tr('On the other device open Vesopa Go, then Settings, and switch it to Card terminal. It appears here within a few seconds.'),
                  textAlign: TextAlign.center,
                  style: t.bodyMedium?.copyWith(color: context.goMuted),
                ),
              ]),
            ),
          if (_busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        ]),
      ),
    );
  }
}

typedef _PairAnswer = ({GoTerminalChoice? choice, String? error, bool ended});

/// The code the other Go shows, typed here. Pops with the paired terminal.
class _PairCodeDialog extends StatefulWidget {
  const _PairCodeDialog({required this.name, required this.confirm});
  final String name;
  final Future<_PairAnswer> Function(String code) confirm;

  @override
  State<_PairCodeDialog> createState() => _PairCodeDialogState();
}

class _PairCodeDialogState extends State<_PairCodeDialog> {
  final _code = TextEditingController();
  String? _error;
  bool _ended = false;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final code = _code.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6 || _busy) {
      setState(() => _error = 'Type the six digits shown on ${widget.name}.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final a = await widget.confirm(code);
    if (!mounted) return;
    if (a.choice != null) {
      Navigator.of(context).pop(a.choice);
      return;
    }
    setState(() {
      _busy = false;
      _error = a.error;
      _ended = a.ended;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Pair with {0}', [widget.name])),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('{0} now shows a six-digit code. Type it here.', [widget.name])),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('go-terminal-code'),
          controller: _code,
          autofocus: true,
          enabled: !_ended && !_busy,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 8),
          decoration: const InputDecoration(hintText: '000000', counterText: ''),
          onSubmitted: (_) => _send(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: const TextStyle(color: Tp.danger)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: Text(_ended ? tr('Close') : tr('Cancel'))),
        if (!_ended) FilledButton(onPressed: _busy ? null : _send, child: Text(tr('Pair'))),
      ],
    );
  }
}
