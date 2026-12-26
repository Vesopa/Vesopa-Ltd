/// Home for a venue with no products yet (owner, 2026-12-12: a Bangladesh
/// venue registered through Go, such as Jony Rony Store, that takes QR Pay
/// and Quick sale only, opened on a blank screen).
///
/// What it shows instead, top to bottom:
///
///   * today's takings and how many payments, in the venue's currency (taka
///     in Bangladesh), every device of the venue (`/api/tap/today`), or this
///     device's own day when the back office cannot be reached;
///   * the two things such a venue does: Quick sale (type an amount, take it)
///     and Show pay QR (type an amount, the customer scans and pays), the
///     existing Quick sale and QR Pay screens;
///   * the last five payments;
///   * a small "Add products" card, to the back office's Products page.
///
/// Rounded cards with a hairline and a soft shadow, rising in turn when the
/// page opens and giving a little under the finger; readable in Day and Night.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/constants.dart';
import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../ui/pages/give_back_sheet.dart' show paymentsSettled;
import '../../ui/theme.dart';
import '../data/journal.dart';
import '../data/lite_state.dart' show currentSaleProvider;
import 'pay_page.dart';
import 'quick_sale_page.dart';
import 'sale_panel.dart';
import 'receipt_view.dart' show hhmm;
import 'reports_page.dart' show RollingText;
import 'package:vesopa_go/l10n/tr.dart';

/// One payment on the Home's list.
@immutable
class HomePayment {
  const HomePayment({required this.method, required this.amountMinor, this.at, this.clerk});
  final String method;
  final int amountMinor;
  final DateTime? at;
  final String? clerk;
}

/// The day's takings for the Home.
@immutable
class HomeTakings {
  const HomeTakings({required this.totalMinor, required this.count, this.recent, this.fromVenue = false});
  final int totalMinor;

  /// Payments taken today (a split bill paid twice is two).
  final int count;

  /// The newest payments first, at most five; null when the source did not
  /// say (an older back office), and the device's own are shown instead.
  final List<HomePayment>? recent;

  /// Every device of the venue (the back office), not this device alone.
  final bool fromVenue;
}

int _int(Object? v) => v is num ? v.toInt() : (num.tryParse('${v ?? ''}') ?? 0).toInt();

/// From `/api/tap/today` (server tap.js): the venue's takings, its payments
/// counted by method, and `recent`, the last five.
HomeTakings takingsFromToday(Map<String, dynamic> j) {
  final payments = j['payments'] is List ? j['payments'] as List : const [];
  final recent = j['recent'];
  return HomeTakings(
    totalMinor: _int(j['net_minor']),
    count: payments.fold<int>(0, (n, p) => n + (p is Map ? _int(p['count']) : 0)),
    fromVenue: true,
    recent: recent is List
        ? [
            for (final r in recent.take(5))
              if (r is Map)
                HomePayment(
                  method: '${r['method'] ?? ''}',
                  amountMinor: _int(r['amount_minor']),
                  at: DateTime.tryParse('${r['at'] ?? ''}')?.toLocal(),
                  clerk: (r['clerk'] as String?)?.trim().isEmpty ?? true ? null : r['clerk'] as String,
                ),
          ]
        : null,
  );
}

/// This device's own day (the journal), for when the back office cannot be
/// reached: today's sales only, newest first.
HomeTakings takingsFromJournal(List<SaleRecord> sales, DateTime now) {
  final today = [
    for (final s in sales)
      if (s.at.year == now.year && s.at.month == now.month && s.at.day == now.day) s,
  ]..sort((a, b) => b.at.compareTo(a.at));
  final payments = [
    for (final s in today)
      for (final p in s.payments.where((p) => !p.test)) HomePayment(method: p.kind, amountMinor: p.amountMinor, at: s.at, clerk: s.clerk.isEmpty ? null : s.clerk),
  ];
  return HomeTakings(
    totalMinor: today.fold<int>(0, (n, s) => n + s.takenMinor),
    count: payments.length,
    recent: payments.take(5).toList(),
  );
}

/// A payment method in words: QR Pay, Cash, Card.
String paymentLabel(String method) => switch (method.toLowerCase()) {
      'qr' || 'online' || 'qr_pay' => tr('QR Pay'),
      'cash' => tr('Cash'),
      'card' || 'tap' || 'machine' || 'dojo' || 'teya' || 'stripe' => tr('Card'),
      '' => tr('Payment'),
      final m => '${m[0].toUpperCase()}${m.substring(1).replaceAll('_', ' ')}',
    };

IconData _paymentIcon(String method) => switch (paymentLabel(method)) {
      'QR Pay' => Icons.qr_code_2_rounded,
      'Cash' => Icons.payments_rounded,
      'Card' => Icons.credit_card_rounded,
      _ => Icons.receipt_rounded,
    };

/// Whether this venue can show a pay QR: every Bangladesh venue (QR Pay with
/// BosheBoshe is how it is paid), else wherever QR Pay is switched on.
bool canShowPayQr(TapConfig c) => c.bangladesh || c.qrPay.available;

class NoMenuHome extends ConsumerStatefulWidget {
  const NoMenuHome({super.key});

  @override
  ConsumerState<NoMenuHome> createState() => _NoMenuHomeState();
}

class _NoMenuHomeState extends ConsumerState<NoMenuHome> with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
  Timer? _timer;
  HomeTakings? _venue;
  DateTime? _at;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) _enter.value = 1;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _enter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (ref.read(tapProvider).demo) return;
    try {
      final r = await ref.read(apiProvider).today();
      if (!mounted) return;
      setState(() {
        _venue = takingsFromToday(r);
        _at = DateTime.now();
      });
    } on TapApiError {
      // Offline: this device's own day stands in.
    }
  }

  Widget _rise(int i, Widget child) {
    final a = CurvedAnimation(
      parent: _enter,
      curve: Interval((0.1 * i).clamp(0, 0.6), (0.1 * i + 0.5).clamp(0, 1), curve: const Cubic(0.2, 0, 0, 1)),
    );
    return FadeTransition(
      opacity: a,
      child: SlideTransition(position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(a), child: child),
    );
  }

  void _quickSale() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (c) => Scaffold(
          appBar: AppBar(title: Text(tr('Quick sale'))),
          body: QuickSalePage(onAdded: () => Navigator.of(c).pop()),
        ),
      ));

  void _payQr() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(tr('Show pay QR'))),
          body: const QuickSalePage(qr: true),
        ),
      ));

  /// The sale "Add to sale" built up: seen, edited and paid from here (owner,
  /// 2026-12-12: "after add to sale ... how do I do the edit?"). The same
  /// panel as the Sell screen's: swipe a line to remove it, - and + for the
  /// quantity, long-press to pick lines, a discount, then Pay.
  void _viewSale() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (c) => SizedBox(
          height: MediaQuery.of(c).size.height * 0.75,
          child: SalePanel(
            inSheet: true,
            onPay: () {
              Navigator.pop(c);
              _paySale();
            },
          ),
        ),
      );

  Future<void> _paySale() async {
    final id = ref.read(currentSaleProvider);
    if (id == null || !await paymentsSettled(context, ref, id) || !mounted) return;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PayPage(billId: id)));
  }

  Future<void> _addProducts() async {
    final ok = await launchUrl(Uri.parse('$apiBase/products'), mode: LaunchMode.externalApplication).catchError((Object _) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Open the Vesopa back office on a computer: Products, then Add product.'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    // A payment just taken on this device: ask the back office again now.
    ref.listen(tapProvider.select((s) => s.lastClosed), (_, closed) {
      if (closed != null) _load();
    });
    final journal = ref.watch(journalProvider.select((j) => j.sales));
    final own = takingsFromJournal(journal, DateTime.now());
    final venue = _venue;
    final shown = venue ?? own;
    final recent = venue?.recent ?? own.recent ?? const [];
    final qr = canShowPayQr(s.config);
    final saleId = ref.watch(currentSaleProvider);
    final sale = saleId == null ? null : s.bills[saleId];
    final open = sale != null && sale.lines.isNotEmpty;
    return LayoutBuilder(builder: (context, box) {
      final pad = box.maxWidth >= 600 ? 24.0 : 16.0;
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            key: const ValueKey('no-menu-home'),
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              _rise(0, _TakingsCard(takings: shown, at: venue == null ? null : _at, qr: qr)),
              const SizedBox(height: 14),
              if (open) ...[
                _CurrentSaleCard(
                  key: const ValueKey('home-current-sale'),
                  items: sale.lines.fold<num>(0, (n, l) => n + l.quantity),
                  total: money(sale.totalMinor),
                  onView: _viewSale,
                  onPay: _paySale,
                ),
                const SizedBox(height: 14),
              ],
              _rise(1, Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: _ActionTile(
                    key: const ValueKey('home-quick-sale'),
                    icon: Icons.dialpad_rounded,
                    title: tr('Quick sale'),
                    caption: tr('Type an amount and take it'),
                    filled: true,
                    onTap: _quickSale,
                  ),
                ),
                if (qr) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _ActionTile(
                      key: const ValueKey('home-pay-qr'),
                      icon: Icons.qr_code_2_rounded,
                      title: tr('Show pay QR'),
                      caption: tr('The customer scans and pays'),
                      onTap: _payQr,
                    ),
                  ),
                ],
              ])),
              const SizedBox(height: 22),
              _rise(2, _RecentCard(recent: recent)),
              const SizedBox(height: 14),
              _rise(3, _AddProductsCard(onTap: _addProducts)),
            ],
          ),
        ),
      );
    });
  }
}

/// A rounded surface with a hairline and a soft shadow, the Home's card.
BoxDecoration _cardDecoration(BuildContext context, {Gradient? gradient, Color? colour, double radius = 22}) => BoxDecoration(
      color: gradient == null ? (colour ?? context.goCard) : null,
      gradient: gradient,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: context.goLine.withValues(alpha: context.goDark ? 1 : 0.8)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: context.goDark ? 0.35 : 0.06),
          blurRadius: 20,
          spreadRadius: -4,
          offset: const Offset(0, 8),
        ),
      ],
    );

class _TakingsCard extends StatelessWidget {
  const _TakingsCard({required this.takings, this.at, this.qr = true});
  final HomeTakings takings;
  final DateTime? at;
  final bool qr;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final lime = Tp.lime;
    return Container(
      key: const ValueKey('home-takings'),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: _cardDecoration(
        context,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(lime.withValues(alpha: context.goDark ? 0.16 : 0.14), context.goCard),
            context.goCard,
          ],
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(tr('Today'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const Spacer(),
          if (at != null) ...[
            Container(width: 8, height: 8, decoration: const BoxDecoration(color: Tp.green, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(tr('Live · {0}', [hhmm(at!)]), style: t.bodySmall?.copyWith(color: context.goMuted)),
          ] else
            Text(takings.fromVenue ? '' : tr('This device'), style: t.bodySmall?.copyWith(color: context.goMuted)),
        ]),
        const SizedBox(height: 10),
        Text(tr('Takings'), style: t.bodySmall?.copyWith(color: context.goMuted, letterSpacing: 0.3)),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: RollingText(
            money(takings.totalMinor),
            style: t.displaySmall?.copyWith(fontWeight: FontWeight.w900, fontFeatures: Tp.tabular, letterSpacing: -0.5),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _Pill(
            key: const ValueKey('home-payment-count'),
            icon: Icons.receipt_long_rounded,
            text: tr('{0} payment{1}', [takings.count, takings.count == 1 ? '' : 's']),
          ),
          _Pill(icon: Icons.bolt_rounded, text: qr ? tr('QR Pay and Quick sale') : tr('Quick sale')),
        ]),
      ]),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: context.goDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: context.goLine),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: context.goLimeInk),
          const SizedBox(width: 6),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: context.goText)),
          ),
        ]),
      );
}

/// A big action: pressed, it gives a little and its shadow tightens.
class _ActionTile extends StatefulWidget {
  const _ActionTile({super.key, required this.icon, required this.title, required this.caption, required this.onTap, this.filled = false});
  final IconData icon;
  final String title;
  final String caption;
  final VoidCallback onTap;
  final bool filled;

  @override
  State<_ActionTile> createState() => _ActionTileState();
}

class _ActionTileState extends State<_ActionTile> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final filled = widget.filled;
    final ink = filled ? Tp.onLime : context.goText;
    final sub = filled ? Tp.onLime.withValues(alpha: 0.72) : context.goMuted;
    final deco = filled
        ? BoxDecoration(
            color: Tp.lime,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(color: Tp.lime.withValues(alpha: _down ? 0.22 : 0.32), blurRadius: _down ? 10 : 22, spreadRadius: -6, offset: Offset(0, _down ? 3 : 10)),
            ],
          )
        : _cardDecoration(context);
    return Semantics(
      button: true,
      label: '${widget.title}. ${widget.caption}',
      excludeSemantics: true,
      child: AnimatedScale(
        scale: _down ? 0.96 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 140,
          decoration: deco,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              splashColor: (filled ? Tp.onLime : Tp.lime).withValues(alpha: 0.12),
              onHighlightChanged: (v) => setState(() => _down = v),
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onTap();
              },
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: filled ? Tp.onLime.withValues(alpha: 0.12) : Tp.lime.withValues(alpha: context.goDark ? 0.16 : 0.18),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(widget.icon, color: filled ? Tp.onLime : context.goLimeInk, size: 26),
                  ),
                  const Spacer(),
                  Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ink)),
                  const SizedBox(height: 2),
                  Text(widget.caption, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, height: 1.25, color: sub)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({required this.recent});
  final List<HomePayment> recent;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
        child: Text(tr('LAST PAYMENTS'), style: t.labelSmall?.copyWith(letterSpacing: 0.8, color: context.goMuted, fontWeight: FontWeight.w700)),
      ),
      Container(
        key: const ValueKey('home-recent'),
        decoration: _cardDecoration(context, radius: 18),
        clipBehavior: Clip.antiAlias,
        child: recent.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
                child: Row(children: [
                  Icon(Icons.hourglass_empty_rounded, color: context.goMuted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(tr('No payments yet today. Take one with Quick sale or your pay QR.'),
                        style: t.bodyMedium?.copyWith(color: context.goMuted)),
                  ),
                ]),
              )
            : Column(children: [
                for (final (i, p) in recent.indexed) ...[
                  if (i > 0) Divider(height: 1, indent: 64, color: context.goLine),
                  _PaymentRow(payment: p),
                ],
              ]),
      ),
    ]);
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.payment});
  final HomePayment payment;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final label = paymentLabel(payment.method);
    final when = payment.at == null ? '' : hhmm(payment.at!);
    final detail = [when, ?payment.clerk].where((x) => x.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: context.goRaised, borderRadius: BorderRadius.circular(11)),
          child: Icon(_paymentIcon(payment.method), size: 20, color: context.goLimeInk),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (detail.isNotEmpty) Text(detail, style: t.bodySmall?.copyWith(color: context.goMuted)),
          ]),
        ),
        Text(money(payment.amountMinor), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: Tp.tabular)),
      ]),
    );
  }
}

class _AddProductsCard extends StatefulWidget {
  const _AddProductsCard({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_AddProductsCard> createState() => _AddProductsCardState();
}

class _AddProductsCardState extends State<_AddProductsCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return AnimatedScale(
      scale: _down ? 0.98 : 1,
      duration: const Duration(milliseconds: 120),
      child: Container(
        key: const ValueKey('home-add-products'),
        decoration: _cardDecoration(context, radius: 18),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onHighlightChanged: (v) => setState(() => _down = v),
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Row(children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: context.goLimeInk.withValues(alpha: 0.6), width: 1.2),
                  ),
                  child: Icon(Icons.add_rounded, color: context.goLimeInk),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('Add products'), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    Text(tr('Buttons to sell from, set up in the back office'), style: t.bodySmall?.copyWith(color: context.goMuted)),
                  ]),
                ),
                Icon(Icons.open_in_new_rounded, size: 18, color: context.goMuted),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sale being built with "Add to sale": its total, View & edit, Charge.
class _CurrentSaleCard extends StatelessWidget {
  const _CurrentSaleCard({super.key, required this.items, required this.total, required this.onView, required this.onPay});

  final num items;
  final String total;
  final VoidCallback onView;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final n = items == items.roundToDouble() ? items.round().toString() : items.toString();
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: _cardDecoration(context),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.receipt_long_rounded, color: context.goLimeInk, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(tr('Current sale'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
          Text('$n ${n == '1' ? 'item' : 'items'}', style: t.bodySmall),
        ]),
        const SizedBox(height: 6),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(total, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w900))),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('home-sale-edit'),
              onPressed: onView,
              icon: const Icon(Icons.edit_rounded, size: 18),
              label: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('View & edit'), maxLines: 1)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              key: const ValueKey('home-sale-pay'),
              onPressed: onPay,
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Charge {0}', [total]), maxLines: 1)),
            ),
          ),
        ]),
      ]),
    );
  }
}
