/// The till's payment page (vesopa_epos lib/ui/payment_page.dart), as the owner
/// asked on 2026-10-28: what is left to pay and what has been taken at the
/// top; Cash and Card as the two big tender keys; Manual card, the other way
/// to take a card and QR Pay (2026-11-02: QR Pay where Split bill was, Split
/// bill first in the grid and the grid filled to eight); the venue's own
/// banknote pictures (tap a note to take it); the other tenders and tools as
/// a grid; and the number pad with Exact and the next note up on the right.
/// A "Check" tab shows the bill as it will print.
///
/// On a phone the same keys stack in one column, the pad last.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../config/constants.dart' show apiBase;
import '../../data/models.dart';
import '../../ui/fit_text.dart';
import '../../ui/tap_to_pay_mark.dart';
import '../../ui/theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// A banknote key from the back office (Settings, Cash denominations).
class CashNote {
  const CashNote({required this.valueMinor, required this.label, this.imageUrl});
  final int valueMinor;
  final String label;
  final String? imageUrl;

  static List<CashNote> listFrom(Object? j) => [
        for (final n in (j is List ? j : const []))
          if (n is Map && (n['value_minor'] as num?) != null)
            CashNote(valueMinor: (n['value_minor'] as num).toInt(), label: '${n['label'] ?? ''}', imageUrl: n['image_url'] as String?),
      ];
}

/// What the board does; the page owns the money (pay_page.dart).
class PayActions {
  const PayActions({
    required this.cash,
    required this.card,
    required this.manualCard,
    required this.split,
    required this.voucher,
    required this.discount,
    required this.customer,
    required this.gratuity,
    required this.printBill,
    this.giftCard,
    this.deposit,
    this.points,
    this.cardLabel = 'Card',
    this.otherCard,
    this.otherCardLabel,
    this.qrPay,
    this.googlePay,
    this.training,
    this.preset,
  });

  /// Vesopa Reader Training: a test payment on the venue's Vesopa Reader. No
  /// money is taken and the bill stays open (spec, phase 6: the last key).
  final void Function(int amountMinor)? training;

  /// The page puts an amount on the pad (the next share of a split, 2026-11-07).
  final ValueNotifier<int>? preset;

  final void Function(int tenderedMinor) cash;
  final void Function(int amountMinor) card;
  final void Function(int amountMinor) manualCard;
  /// Asks how many ways; answers each share, which the pad then holds.
  final Future<int?> Function() split;
  final VoidCallback voucher;
  final VoidCallback discount;
  final VoidCallback customer;
  final VoidCallback gratuity;
  final VoidCallback printBill;
  final VoidCallback? giftCard;
  final VoidCallback? deposit;
  final VoidCallback? points;
  final String cardLabel;

  /// The other way to take a card (the machine, or Tap to Pay), if any.
  final void Function(int amountMinor)? otherCard;
  final String? otherCardLabel;

  /// QR Pay: the customer pays [amountMinor] on their own phone.
  final void Function(int amountMinor)? qrPay;

  /// Google Pay on this device, when the venue and Google both allow it.
  final void Function(int amountMinor)? googlePay;
}

class TillPayBoard extends StatefulWidget {
  const TillPayBoard({
    super.key,
    required this.bill,
    required this.notes,
    required this.actions,
    required this.allowCash,
    this.problem,
    this.tipMinor = 0,
  });

  final Bill bill;
  final List<CashNote> notes;
  final PayActions actions;
  final bool allowCash;
  final String? problem;

  /// A gratuity chosen with the Gratuity key, added to the next card.
  final int tipMinor;

  @override
  State<TillPayBoard> createState() => _TillPayBoardState();
}

class _TillPayBoardState extends State<TillPayBoard> {
  /// What has been typed on the pad, in pence; 0 is nothing (then the keys
  /// take what is left to pay).
  int _entered = 0;

  int get _due => widget.bill.dueMinor;
  int get _amount => _entered > 0 ? _entered : _due;

  void _fromPreset() {
    final v = widget.actions.preset?.value ?? 0;
    if (v > 0 && mounted) setState(() => _entered = v);
  }

  @override
  void initState() {
    super.initState();
    widget.actions.preset?.addListener(_fromPreset);
  }

  @override
  void dispose() {
    widget.actions.preset?.removeListener(_fromPreset);
    super.dispose();
  }

  void _digit(String d) => setState(() {
        if (d == '.') return;
        final next = _entered * 10 + int.parse(d);
        if (next <= 9999999) _entered = next;
      });

  void _clear() => setState(() => _entered = 0);

  /// The smallest note that covers what is left, for the quick key beside Exact.
  int? get _nextNote {
    final values = [for (final n in widget.notes) n.valueMinor]..sort();
    for (final v in values) {
      if (v >= _due) return v;
    }
    return null;
  }

  Future<void> _split() async {
    final share = await widget.actions.split();
    if (share != null && mounted) setState(() => _entered = share);
  }

  void _then(void Function() f) {
    f();
    setState(() => _entered = 0);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final bill = widget.bill;
    final a = widget.actions;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final taken = [for (final x in bill.tenders) '${x.kind == 'cash' ? 'Cash' : 'Card'} ${money(x.amountMinor)}'];

    final amountCard = Container(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 14),
      decoration: BoxDecoration(color: PayPalette.of(context).panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: PayPalette.of(context).panelLine)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(bill.paidMinor > 0 ? tr('LEFT TO PAY') : tr('TO PAY'), style: t.labelSmall?.copyWith(letterSpacing: 0.8, color: PayPalette.of(context).inkMuted)),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(money(_due), style: TextStyle(fontSize: wide ? 64 : 48, fontWeight: FontWeight.w900, color: context.goDark ? Tp.lime : Tp.limeDeep, fontFeatures: Tp.tabular)),
            ),
          ]),
        ),
        Container(width: 1, height: 64, color: PayPalette.of(context).panelLine, margin: const EdgeInsets.symmetric(horizontal: 16)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('TAKEN'), style: t.labelSmall?.copyWith(letterSpacing: 0.8, color: PayPalette.of(context).inkMuted)),
            const SizedBox(height: 4),
            if (taken.isEmpty) Text(tr('Nothing taken yet'), style: t.bodyMedium?.copyWith(color: PayPalette.of(context).inkMuted)) else for (final x in taken) Text(x, style: t.bodyMedium),
            if (widget.tipMinor > 0) Text(tr('Gratuity {0} on the card', [money(widget.tipMinor)]), style: t.bodySmall?.copyWith(color: context.goLimeInk)),
          ]),
        ),
      ]),
    );

    final tenders = Row(children: [
      if (widget.allowCash) ...[
        Expanded(child: _TenderKey(key: const ValueKey('pay-cash'), label: tr('Cash'), colour: PayPalette.of(context).cash, ink: Colors.white, onTap: () => _then(() => a.cash(_amount)))),
        const SizedBox(width: 12),
      ],
      Expanded(child: _TenderKey(key: const ValueKey('pay-card'), label: a.cardLabel, colour: Tp.lime, ink: Tp.onLime,
          // Apple (HIG, review 5.5): the Tap to Pay on iPhone button carries wave.3.right.circle.
          mark: a.cardLabel.startsWith('Tap to Pay') ? TapToPayMark(size: 30, color: Tp.onLime) : null,
          onTap: () => _then(() => a.card(_amount.clamp(1, _due))))),
    ]);

    // A row of its own: Google's name is not to be cut short on a phone.
    final google = a.googlePay == null ? null : _ToolKey(key: const ValueKey('pay-google'), label: tr('Google Pay'), mark: SvgPicture.asset('assets/marks/google_pay_mark.svg', height: 28), onTap: () => _then(() => a.googlePay!(_amount.clamp(1, _due))));
    final training = a.training == null ? null : _ToolKey(key: const ValueKey('pay-training'), label: tr('Vesopa Reader Training'), icon: Icons.nfc_rounded, onTap: () => _then(() => a.training!(_amount.clamp(1, _due))));
    final row2 = Row(children: [
      Expanded(child: _ToolKey(label: tr('Manual card'), icon: Icons.keyboard_alt_rounded, onTap: () => _then(() => a.manualCard(_amount.clamp(1, _due))))),
      const SizedBox(width: 10),
      if (a.otherCard != null) ...[
        Expanded(child: _ToolKey(label: a.otherCardLabel ?? tr('Other card'), icon: a.otherCardLabel == 'Card machine' ? Icons.point_of_sale_rounded : null, mark: a.otherCardLabel == 'Card machine' ? null : const TapToPayMark(size: 22), onTap: () => _then(() => a.otherCard!(_amount.clamp(1, _due))))),
        const SizedBox(width: 10),
      ],
      if (a.qrPay != null)
        Expanded(child: _ToolKey(key: const ValueKey('pay-qr'), label: tr('QR Pay'), icon: Icons.qr_code_2_rounded, onTap: () => _then(() => a.qrPay!(_amount.clamp(1, _due)))))
      else
        Expanded(child: _ToolKey(label: tr('Split bill'), icon: Icons.call_split_rounded, onTap: _split)),
    ]);

    final notes = widget.allowCash && widget.notes.isNotEmpty
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('CASH — TAP A NOTE TO TAKE IT'), style: t.labelMedium?.copyWith(letterSpacing: 1.2, color: PayPalette.of(context).inkMuted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Row(children: [
              for (final n in widget.notes)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: _NoteKey(note: n, onTap: () => _then(() => a.cash(n.valueMinor))),
                  ),
                ),
            ]),
          ])
        : const SizedBox.shrink();

    // Split bill first (it moved from beside Manual card for QR Pay), then
    // the till's order: Gift Card, Voucher, Deposit, Points, then Discount,
    // Customer, Gratuity, Print bill.
    final grid = <(String, VoidCallback)>[
      if (a.qrPay != null) (tr('Split bill'), _split),
      if (a.giftCard != null) (tr('Gift Card'), a.giftCard!),
      (tr('Voucher'), a.voucher),
      if (a.deposit != null) (tr('Deposit'), a.deposit!),
      if (a.points != null) (tr('Points'), a.points!),
      (tr('Discount'), a.discount),
      (tr('Customer'), a.customer),
      (tr('Gratuity'), a.gratuity),
      (tr('Print bill'), a.printBill),
    ];
    final tools = LayoutBuilder(builder: (context, box) {
      // One row on an iPad when they fit, else rows of four (five for nine),
      // three to a row on a phone.
      final cols = wide ? (grid.length <= 5 ? grid.length : (grid.length == 9 ? 5 : 4)) : 3;
      final w = (box.maxWidth - 10 * (cols - 1)) / cols;
      // A short last row fills the width, so the board has no empty slot.
      final left = grid.length % cols;
      final lastRow = left == 0 ? grid.length : grid.length - left;
      final stretched = left == 0 ? w : (box.maxWidth - 10 * (left - 1)) / left;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final (i, (label, onTap)) in grid.indexed)
          SizedBox(width: i >= lastRow ? stretched : w, height: 64, child: _ToolKey(label: label, icon: _toolIcons[label], onTap: onTap)),
      ]);
    });

    final pad = _Pad(
      entered: _entered,
      due: _due,
      nextNote: _nextNote,
      onDigit: _digit,
      onClear: _clear,
      onExact: () => setState(() => _entered = _due),
      onNote: (v) => setState(() => _entered = v),
    );

    final problem = widget.problem == null
        ? const SizedBox.shrink()
        : Padding(padding: const EdgeInsets.only(top: 8), child: Text(widget.problem!, style: t.bodyMedium?.copyWith(color: PayPalette.of(context).dangerInk)));

    if (!wide) {
      return ListView(padding: const EdgeInsets.all(14), children: [
        amountCard,
        problem,
        const SizedBox(height: 12),
        SizedBox(height: 110, child: tenders),
        const SizedBox(height: 10),
        if (google != null) ...[SizedBox(height: 56, child: google), const SizedBox(height: 10)],
        SizedBox(height: 56, child: row2),
        if (training != null) ...[const SizedBox(height: 10), SizedBox(height: 56, child: training)],
        const SizedBox(height: 14),
        notes,
        const SizedBox(height: 14),
        tools,
        const SizedBox(height: 14),
        SizedBox(height: 420, child: pad),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          flex: 2,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            amountCard,
            problem,
            const SizedBox(height: 14),
            Expanded(flex: 5, child: tenders),
            const SizedBox(height: 12),
            if (google != null) ...[SizedBox(height: 60, child: google), const SizedBox(height: 10)],
        SizedBox(height: 60, child: row2),
            if (training != null) ...[const SizedBox(height: 10), SizedBox(height: 60, child: training)],
            const SizedBox(height: 16),
            notes,
            const Spacer(),
            tools,
          ]),
        ),
        const SizedBox(width: 18),
        Expanded(child: pad),
      ]),
    );
  }
}

class _TenderKey extends StatelessWidget {
  const _TenderKey({super.key, required this.label, required this.colour, required this.ink, required this.onTap, this.mark});
  final String label;
  final Widget? mark;
  final Color colour;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: colour,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('TENDER'), style: TextStyle(fontSize: 12, letterSpacing: 1.6, color: ink.withValues(alpha: 0.7), fontWeight: FontWeight.w600)),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    if (mark != null) ...[mark!, const SizedBox(width: 10)],
                    Flexible(child: FitText(label, maxLines: 1, style: TextStyle(fontSize: 40, height: 1.1, fontWeight: FontWeight.w900, color: ink))),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      );
}

/// Every key on the board carries an icon, as QR Pay does (owner, 2026-11-02).
const _toolIcons = <String, IconData>{
  'Split bill': Icons.call_split_rounded,
  'Gift Card': Icons.card_giftcard_rounded,
  'Voucher': Icons.confirmation_number_rounded,
  'Deposit': Icons.savings_rounded,
  'Points': Icons.stars_rounded,
  'Discount': Icons.percent_rounded,
  'Customer': Icons.person_search_rounded,
  'Gratuity': Icons.volunteer_activism_rounded,
  'Print bill': Icons.print_rounded,
};

class _ToolKey extends StatelessWidget {
  const _ToolKey({super.key, required this.label, required this.onTap, this.icon, this.mark});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  /// A drawn mark in place of [icon] (Tap to Pay's, Apple's symbol).
  final Widget? mark;

  @override
  Widget build(BuildContext context) => Material(
        color: PayPalette.of(context).keyFill,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: PayPalette.of(context).keyLine)),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (mark != null) ...[mark!, const SizedBox(width: 8)] else if (icon != null) ...[Icon(icon, size: 22), const SizedBox(width: 8)],
                  Flexible(child: FitText(label, maxLines: 1, minSize: 10, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, height: 1.1, fontWeight: FontWeight.w600))),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _NoteKey extends StatelessWidget {
  const _NoteKey({required this.note, required this.onTap});
  final CashNote note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final url = note.imageUrl;
    final full = url == null || url.isEmpty ? null : (url.startsWith('http') ? url : '$apiBase${url.startsWith('/') ? '' : '/'}$url');
    return AspectRatio(
      aspectRatio: 1.9,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('cash-${note.valueMinor}'),
          onTap: onTap,
          child: full == null
              ? Center(child: Text(note.label, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Tp.ink)))
              : CachedNetworkImage(
                  imageUrl: full,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => Center(child: Text(note.label, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Tp.ink))),
                ),
        ),
      ),
    );
  }
}

/// The till's number pad: the typed amount, Exact and the next note up, the
/// digits, and CL.
class _Pad extends StatelessWidget {
  const _Pad({
    required this.entered,
    required this.due,
    required this.nextNote,
    required this.onDigit,
    required this.onClear,
    required this.onExact,
    required this.onNote,
  });

  final int entered;
  final int due;
  final int? nextNote;
  final ValueChanged<String> onDigit;
  final VoidCallback onClear;
  final VoidCallback onExact;
  final ValueChanged<int> onNote;

  @override
  Widget build(BuildContext context) {
    Widget key(String label, {VoidCallback? onTap, Color? colour, Color? ink}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Material(
              color: colour ?? PayPalette.of(context).keyFill,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap ?? () => onDigit(label),
                child: Center(child: Text(label, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: ink))),
              ),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        height: 84,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        alignment: Alignment.centerRight,
        decoration: BoxDecoration(color: PayPalette.of(context).panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: PayPalette.of(context).panelLine)),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(money(entered > 0 ? entered : due),
              style: TextStyle(fontSize: 48, fontWeight: FontWeight.w900, fontFeatures: Tp.tabular, color: entered > 0 ? context.goText : context.goMuted)),
        ),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 56,
        child: Row(children: [
          key(tr('Exact'), onTap: onExact, colour: PayPalette.of(context).accentFill, ink: context.goLimeInk),
          if (nextNote != null) key(money(nextNote!), onTap: () => onNote(nextNote!), colour: PayPalette.of(context).accentFill, ink: context.goLimeInk),
        ]),
      ),
      const SizedBox(height: 6),
      for (final row in const [
        ['7', '8', '9'],
        ['4', '5', '6'],
        ['1', '2', '3'],
      ])
        Expanded(child: Row(children: [for (final d in row) key(d)])),
      Expanded(
        child: Row(children: [
          key('00', onTap: () {
            onDigit('0');
            onDigit('0');
          }),
          key('0'),
          key(tr('CL'), onTap: onClear, colour: PayPalette.of(context).dangerFill, ink: PayPalette.of(context).dangerInk),
        ]),
      ),
    ]);
  }
}

/// The till's payment board colours (vesopa_epos PayPalette), Night and Day,
/// so paying looks the same on the counter and on Go.
class PayPalette {
  const PayPalette({
    required this.canvas,
    required this.panel,
    required this.panelLine,
    required this.keyFill,
    required this.keyLine,
    required this.ink,
    required this.inkMuted,
    required this.accentFill,
    required this.cash,
    required this.dangerFill,
    required this.dangerInk,
  });

  final Color canvas, panel, panelLine, keyFill, keyLine, ink, inkMuted, accentFill, cash, dangerFill, dangerInk;

  static const dark = PayPalette(
    canvas: Color(0xFF000000),
    panel: Color(0xFF0E1113),
    panelLine: Color(0x14FFFFFF),
    keyFill: Color(0xFF14181B),
    keyLine: Color(0x1AFFFFFF),
    ink: Color(0xFFFFFFFF),
    inkMuted: Color(0x73FFFFFF),
    accentFill: Color(0x1AA5C715),
    cash: Color(0xFF00373A),
    dangerFill: Color(0xFF2A1213),
    dangerInk: Color(0xFFFF8B84),
  );

  static const light = PayPalette(
    canvas: Color(0xFFEDEEE8),
    panel: Color(0xFFFFFFFF),
    panelLine: Color(0xFFD8D9D3),
    keyFill: Color(0xFFFFFFFF),
    keyLine: Color(0xFFCFD1C8),
    ink: Color(0xFF10130A),
    inkMuted: Color(0xFF6B6B6A),
    accentFill: Color(0x2EA5C715),
    cash: Color(0xFF00373A),
    dangerFill: Color(0xFFFBE3DF),
    dangerInk: Color(0xFF9C2417),
  );

  static PayPalette of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? dark : light;
}
