/// A Vesopa Loyalty member on the bill: tap their card on the Vesopa Reader,
/// scan the code their app shows, or type the number on their card. Their
/// standing discount applies at once and the sale earns them points, by the
/// till's own rules.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../reader/vesopa_reader.dart';
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

class MemberSheet extends ConsumerStatefulWidget {
  const MemberSheet({super.key, required this.billId});
  final String billId;
  @override
  ConsumerState<MemberSheet> createState() => _MemberSheetState();
}

class _MemberSheetState extends ConsumerState<MemberSheet> {
  final _number = TextEditingController();
  bool _scan = false;
  bool _busy = false;
  String? _error;
  Member? _found;

  // Vesopa Reader (owner, 2026-12-08: "Vesopa Reader modes"): a tap names the member when the
  // card is linked; an unlinked card can be linked to the member found next.
  bool _tapping = false;
  String? _tapPrompt;
  String? _unlinkedJob;
  Completer<void>? _tapCancel;

  Future<void> _tapCard() async {
    final reader = VesopaReaders.current;
    if (reader == null || _tapping) return;
    final cancel = Completer<void>();
    setState(() {
      _tapping = true;
      _tapPrompt = 'Tap the member card on the reader';
      _error = null;
      _unlinkedJob = null;
      _tapCancel = cancel;
    });
    final res = await VesopaReaders.identify(ref.read(apiProvider), reader, purpose: 'member', prompt: tr('Tap member card'),
        cancel: cancel.future, onPrompt: (p, _) { if (mounted) setState(() => _tapPrompt = p); });
    if (!mounted) return;
    setState(() {
      _tapping = false;
      _tapCancel = null;
    });
    if (res.status != 'read') {
      if (res.status != 'cancelled') setState(() => _error = res.message ?? 'No card was read.');
      return;
    }
    if (res.isPhoneTap) {
      setState(() => _error = 'That was a phone: its ID changes on every tap. Scan the member QR in their app instead.');
    } else if (res.outcome == 'ok' && res.holderKind == 'member' && res.holderId != null) {
      await _look(res.holderId!);
    } else if (res.outcome == 'refused') {
      setState(() => _error = 'This card is ${res.reason ?? 'blocked'}. Find the member by number or QR.');
    } else {
      setState(() {
        _unlinkedJob = res.jobId;
        _error = 'This card is not linked to a member yet. Find them below, then link it.';
      });
    }
  }

  Future<void> _linkTapped(Member m) async {
    final reader = VesopaReaders.current;
    final job = _unlinkedJob;
    if (reader == null || job == null) return;
    final api = ref.read(apiProvider);
    try {
      await api.linkReaderCard(reader.id, job, holderId: m.id);
    } on TapApiError catch (e) {
      if (e.status != 409 || !mounted) {
        if (mounted) setState(() => _error = e.message);
        return;
      }
      final move = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Move this card?')),
          content: Text(tr('This card belongs to someone else. Move it to {0}?', [m.name])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('No'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Move it here'))),
          ],
        ),
      );
      if (move != true) return;
      try {
        await api.linkReaderCard(reader.id, job, holderId: m.id, move: true);
      } on TapApiError catch (e2) {
        if (mounted) setState(() => _error = e2.message);
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _unlinkedJob = null;
      _error = null;
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Card linked to {0}', [m.name]))));
  }

  @override
  void dispose() {
    if (_tapCancel != null && !_tapCancel!.isCompleted) _tapCancel!.complete();
    super.dispose();
  }

  Future<void> _look(String number) async {
    final n = number.trim();
    if (n.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _scan = false;
    });
    try {
      final m = ref.read(tapProvider).demo
          ? Member(id: 'demo-9', name: 'Jo Member', number: n, pointsBalance: 120, discountType: 'percent', discountValue: 10, earns: true, pointsPerPound: 1)
          : await ref.read(apiProvider).member(n);
      HapticFeedback.mediumImpact();
      setState(() => _found = m);
    } on TapApiError catch (e) {
      setState(() => _error = e.status == 404 ? 'No member holds that card.' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final m = _found;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('Member'), style: t.titleLarge),
          const SizedBox(height: 12),
          if (m != null) ...[
            Card(
              child: ListTile(
                leading: Icon(Icons.card_membership_rounded, color: context.goLimeInk, size: 32),
                title: Text(m.name, style: t.titleMedium),
                subtitle: Text([
                  if (m.number.isNotEmpty) m.number,
                  '${m.pointsBalance.toStringAsFixed(m.pointsBalance % 1 == 0 ? 0 : 2)} points',
                  if (m.discountType == 'percent') '${m.discountValue}% off',
                  if (m.discountType == 'amount') '${money(m.discountValue)} off',
                ].join(' · ')),
              ),
            ),
            if (_unlinkedJob != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: () => _linkTapped(m), icon: const Icon(Icons.nfc_rounded), label: Text(tr('Link the tapped card to {0}', [m.name]))),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                ref.read(tapProvider.notifier).setMember(widget.billId, m);
                Navigator.pop(context, true);
              },
              child: Text(tr('Put on the bill')),
            ),
          ] else if (_scan)
            ClipRRect(
              borderRadius: BorderRadius.circular(Tp.radius),
              child: SizedBox(
                height: 280,
                child: MobileScanner(
                  onDetect: (capture) {
                    final raw = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
                    if (raw != null) _look(raw);
                  },
                ),
              ),
            )
          else if (_tapping) ...[
            const SizedBox(height: 8),
            const Center(child: Icon(Icons.nfc_rounded, size: 56)),
            const SizedBox(height: 8),
            Text(_tapPrompt ?? tr('Tap the member card on the reader'), textAlign: TextAlign.center, style: t.titleMedium),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: () { final c = _tapCancel; if (c != null && !c.isCompleted) c.complete(); }, child: Text(tr('Cancel'))),
          ] else ...[
            if (VesopaReaders.current != null && !ref.read(tapProvider).demo) ...[
              FilledButton.tonalIcon(onPressed: _tapCard, icon: const Icon(Icons.nfc_rounded), label: Text(tr('Tap member card'))),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _number,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('Card or member number')),
              onSubmitted: _look,
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: () => setState(() => _scan = true), icon: const Icon(Icons.qr_code_scanner_rounded), label: Text(tr('Scan their app')))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(onPressed: _busy ? null : () => _look(_number.text), child: Text(_busy ? tr('Looking…') : tr('Find')))),
            ]),
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger))),
        ]),
      ),
    );
  }
}

/// A voucher code, checked by the back office against this bill.
Future<void> askVoucher(BuildContext context, WidgetRef ref, Bill bill) async {
  final ctl = TextEditingController();
  final code = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('Voucher')),
      content: TextField(controller: ctl, textCapitalization: TextCapitalization.characters, autofocus: true, decoration: InputDecoration(labelText: tr('Voucher code'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim().toUpperCase()), child: Text(tr('Check'))),
      ],
    ),
  );
  if (code == null || code.isEmpty || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (ref.read(tapProvider).demo) {
    ref.read(tapProvider.notifier).setVoucher(bill.id, code, 500);
    messenger.showSnackBar(SnackBar(content: Text(tr('Demo voucher: £5.00 off'))));
    return;
  }
  try {
    final r = await ref.read(apiProvider).checkVoucher(code, bill.subtotalMinor);
    if (r['valid'] != true) {
      final why = (r['reasons'] as List? ?? const []).join(', ');
      messenger.showSnackBar(SnackBar(content: Text(why.isEmpty ? tr('That voucher cannot be used.') : why)));
      return;
    }
    final off = (r['discount_minor'] as num?)?.toInt() ?? 0;
    ref.read(tapProvider.notifier).setVoucher(bill.id, code, off);
    messenger.showSnackBar(SnackBar(content: Text(tr('{0} off with {1}', [money(off), code]))));
  } on TapApiError catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}
