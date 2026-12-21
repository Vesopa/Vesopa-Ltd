/// "Tap loyalty card to earn points", for 30 seconds after a sale paid with
/// no member on it (Vesopa Reader loyalty, owner 2026-12-08). The reader
/// says what was tapped; the server says whose it is; the points are the
/// member's own scheme's for what was spent, once per sale.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/session.dart';
import 'vesopa_reader.dart';

import 'package:vesopa_go/i18n/i18n.dart';
class TapToEarn extends ConsumerStatefulWidget {
  const TapToEarn({super.key, required this.orderId, required this.spendMinor});
  final String orderId;
  final int spendMinor;

  @override
  ConsumerState<TapToEarn> createState() => _TapToEarnState();
}

class _TapToEarnState extends ConsumerState<TapToEarn> {
  static const _window = Duration(seconds: 30);
  final _cancel = Completer<void>();
  String _text = 'Tap a loyalty card to earn points';
  bool _done = false;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    final reader = VesopaReaders.current;
    final s = ref.read(tapProvider);
    // Not when there is no reader, in the demo, or when a member was on the bill (they earned already).
    final closed = s.lastClosed;
    if (reader == null || s.demo || widget.spendMinor <= 0 || (closed != null && closed.id == widget.orderId && closed.member != null)) {
      _gone = true;
      return;
    }
    Future<void>.delayed(_window, () { if (!_cancel.isCompleted) _cancel.complete(); });
    unawaited(_run(reader));
  }

  Future<void> _run(PairedReader reader) async {
    final api = ref.read(apiProvider);
    final res = await VesopaReaders.identify(api, reader, purpose: 'loyalty', prompt: 'Tap loyalty card to earn', cancel: _cancel.future);
    if (!mounted) return;
    if (res.status != 'read') {
      setState(() => _gone = true);
      return;
    }
    if (res.isPhoneTap) return _say('That was a phone. Scan the member QR in their app to earn.');
    if (res.outcome == 'refused') return _say('This card is ${res.reason ?? 'blocked'}.');
    if (res.outcome != 'ok' || res.holderKind != 'member' || res.holderId == null) return _say('This card is not linked to a member yet.');
    try {
      final m = await api.member(res.holderId!);
      final points = m.pointsFor(widget.spendMinor);
      if (points <= 0) return _say('${m.name}: this sale earns no points.');
      final balance = await api.earnPoints(m.id, points: points, spendMinor: widget.spendMinor, orderId: widget.orderId);
      _say('${m.name} earned $points points · ${balance.toStringAsFixed(balance % 1 == 0 ? 0 : 2)} now');
    } on TapApiError catch (e) {
      _say(e.status == 409 ? 'Points for this sale were already given.' : e.message);
    }
  }

  void _say(String text) {
    if (!mounted) return;
    setState(() {
      _text = text;
      _done = true;
    });
  }

  @override
  void dispose() {
    if (!_cancel.isCompleted) _cancel.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    return Card(
      child: ListTile(
        leading: Icon(_done ? Icons.stars_rounded : Icons.nfc_rounded, size: 32),
        title: Text(_text),
        subtitle: _done ? null : const Text('On the Vesopa Reader, for 30 seconds'),
      ),
    );
  }
}
