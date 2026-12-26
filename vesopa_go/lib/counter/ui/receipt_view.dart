/// A sale's receipt drawn on this device, the stand-in for the back office's own
/// PDF (receipt_paper.dart); and emailing it, as that PDF.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/widgets.dart' show Barcode, BarcodeBar;
import 'package:vesopa_go/config/constants.dart' show apiBase;
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart' show TillPermission;
import 'package:vesopa_go/data/session.dart';

import '../data/journal.dart';
import '../data/receipts.dart' show moneyLong, paperNumber, sameDay;
import 'package:vesopa_go/l10n/tr.dart';

String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String ddmmyy(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year % 100}';

String payKind(String kind) => switch (kind) {
      'cash' => tr('Cash'),
      'machine' => tr('Card (card machine)'),
      'giftcard' => tr('Gift card'),
      'deposit' => tr('Deposit'),
      'points' => tr('Points'),
      'voucher' => tr('Voucher'),
      _ => tr('Card'),
    };

/// A payment as the till's receipt names it (receipt_pdf.js, `tenderLabel`).
String tenderName(Paid p) => p.test ? tr('Test card') : p.isCard && !p.isCredit ? tr('Card') : payKind(p.kind);

/// "Thu 10 Dec 2026", as the till's receipt dates a sale.
String receiptDate(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${tr(days[d.weekday - 1])} ${d.day} ${tr(months[d.month - 1])} ${d.year}';
}

/// The table's number from "Table 7", or the place as it was typed.
String tableWords(String place) {
  for (final before in {tr('Table {0}', ['']).trim(), 'Table'}) {
    if (place.length > before.length + 1 && place.toLowerCase().startsWith('${before.toLowerCase()} ')) return place.substring(before.length + 1);
  }
  return place;
}

/// "Muzahid Islam" is "M. Islam" beside a refund, as on the back office's.
String shortName(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  return parts.length < 2 ? (parts.firstOrNull ?? '') : '${parts.first[0].toUpperCase()}. ${parts.last}';
}

/// What is under a line: its choices, then its note. The note is last on this
/// device's own sale and first on one from the back office (receipts.dart).
({List<String> choices, String note}) lineDetail(SoldLine l, {required bool fromServer}) {
  final all = l.detail.isEmpty ? const <String>[] : l.detail.split(' · ');
  if (l.parts <= 0 || all.length < l.parts) return (choices: all, note: '');
  final n = l.parts - 1;
  return fromServer
      ? (choices: all.sublist(all.length - n), note: all.sublist(0, all.length - n).join(' · '))
      : (choices: all.sublist(0, n), note: all.sublist(n).join(' · '));
}

/// The VAT in the prices, by rate, worked out line by line as the till does.
List<({double rate, int net, int vat})> vatByRate(SaleRecord sale) {
  final by = <double, (int, int)>{};
  for (final l in sale.lines) {
    if (l.taxPercent <= 0) continue;
    final net = (l.totalMinor / (1 + l.taxPercent / 100)).round();
    final (n, v) = by[l.taxPercent] ?? (0, 0);
    by[l.taxPercent] = (n + net, v + l.totalMinor - net);
  }
  return [for (final r in by.keys.toList()..sort()) (rate: r, net: by[r]!.$1, vat: by[r]!.$2)];
}

String percentWords(double rate) => rate % 1 == 0 ? rate.toStringAsFixed(0) : '$rate';

/// "*** REFUNDED ***", as the back office boxes it; null when nothing went back.
String? refundMark(SaleRecord s) => s.refundedMinor <= 0 ? null : (s.refundableMinor > 0 ? '*** ${tr('PART REFUNDED')} ***' : '*** ${tr('REFUNDED')} ***');

/// "Refund 14:20", with the day when it was not the sale's own.
String refundWhen(Refund r, SaleRecord s) => tr('Refund {0}', [
      sameDay(r.at, s.at) ? hhmm(r.at) : '${receiptDate(r.at).replaceFirst(RegExp(r' \d{4}$'), '')} ${hhmm(r.at)}',
    ]);

/// The venue's receipt design, with the till's defaults (receipt_pdf.js).
class ReceiptDesign {
  ReceiptDesign(TapState s)
      : _b = s.config.branding,
        _name = s.venue?.name ?? '';
  final Map<String, dynamic> _b;
  final String _name;

  String text(String k) => '${_b[k] ?? ''}'.trim();
  bool on(String k, {bool byDefault = true}) => switch (_b[k]) { null => byDefault, final v => v == 1 || v == true || v == '1' };

  String get venue => text('venue_name').isNotEmpty ? text('venue_name') : _name;
  List<String> get address => [
        text('address_line1'),
        text('address_line2'),
        [text('city'), text('postcode')].where((x) => x.isNotEmpty).join(' '),
      ].where((x) => x.isNotEmpty).toList();
  String get thanks => _b.containsKey('footer_message') ? text('footer_message') : tr('Thank you for your custom');
  bool get narrow => '${_b['paper_width_mm']}' == '58';
}

/// The paper itself: white, a little raised, the same whatever is on it.
BoxDecoration get receiptPaperBox => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(6),
      boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 6))],
    );

/// A sale's receipt drawn here, for as long as the back office's own PDF of it
/// cannot be had (ReceiptPaper). It follows that PDF section for section
/// (vesopa_server/src/receipt_pdf.js): the same order, words, sizes and rules,
/// on the same width of roll, so that one takes the other's place quietly.
class ReceiptView extends ConsumerWidget {
  const ReceiptView({super.key, required this.sale, this.maxWidth = 380});
  final SaleRecord sale;
  final double maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(tapProvider);
    final d = ReceiptDesign(s);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        // Paper has one size of letter; a tap makes it larger (ReceiptPaper).
        child: MediaQuery.withNoTextScaling(
          child: LayoutBuilder(builder: (context, box) {
            // The PDF is in points, on a roll 80 mm wide (or 58).
            final roll = (d.narrow ? 58 : 80) * 72 / 25.4;
            return _paper(d, box.maxWidth / roll, test: s.venue?.test ?? false);
          }),
        ),
      ),
    );
  }

  Widget _paper(ReceiptDesign d, double k, {required bool test}) {
    final narrow = d.narrow;
    final base = narrow ? 7.5 : 8.5;
    TextStyle ink(double size, {bool bold = false, Color color = const Color(0xFF000000), bool italic = false}) => TextStyle(
          fontFamily: 'Helvetica',
          fontFamilyFallback: const ['Arial', 'Roboto', 'sans-serif'],
          fontSize: size * k,
          height: 1.156, // Helvetica's own line, as the PDF sets it
          letterSpacing: 0,
          color: color,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
        );
    const grey = Color(0xFF616161);
    const red = Color(0xFFB3261E);
    final small = ink(base - 1, color: grey);
    Widget gap(double points) => SizedBox(height: points * k);
    Widget centre(String text, TextStyle style) => Text(text, textAlign: TextAlign.center, style: style);
    Widget row(String left, String right, {TextStyle? style, double indent = 0}) => Padding(
          padding: EdgeInsets.fromLTRB(indent * k, 0.8 * k, 0, 2 * k),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(left, style: style ?? ink(base))),
            if (right.isNotEmpty) ...[
              SizedBox(width: 6 * k),
              // A long name wraps rather than running off the roll.
              ConstrainedBox(constraints: BoxConstraints(maxWidth: (narrow ? 100 : 145) * k), child: Text(right, textAlign: TextAlign.right, style: style ?? ink(base))),
            ],
          ]),
        );
    Widget under(String text, {double left = 10, TextStyle? style}) =>
        Padding(padding: EdgeInsets.only(left: left * k, bottom: k), child: Text(text, style: style ?? small));
    Widget rule({bool heavy = false}) => Padding(
          padding: EdgeInsets.symmetric(vertical: 4 * k),
          child: heavy
              ? Container(height: 1.1 * k, color: const Color(0xFF000000))
              : CustomPaint(size: Size(double.infinity, 0.5 * k), painter: _Dashes(k)),
        );
    Widget boxed(String text) => Container(
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(vertical: 1.2 * k),
          decoration: BoxDecoration(border: Border.all(width: 0.8 * k)),
          child: centre(text, ink(base, bold: true)),
        );

    final facts = ink(base - 0.5);
    final logo = d.text('logo_url');
    final logoUrl = logo.isEmpty ? null : (logo.startsWith('http') ? logo : '$apiBase${logo.startsWith('/') ? '' : '/'}$logo');
    final vat = d.on('show_vat_breakdown') ? vatByRate(sale) : const <({double rate, int net, int vat})>[];
    final mark = refundMark(sale);
    final number = paperNumber(sale.id);
    final gross = sale.totalMinor + sale.discountMinor - sale.serviceMinor;
    final site = Uri.tryParse(d.text('qr_url'))?.host.replaceFirst(RegExp(r'^www\.'), '') ?? '';

    return Container(
      decoration: receiptPaperBox,
      padding: EdgeInsets.fromLTRB((narrow ? 9.92 : 14.17) * k, (narrow ? 9.92 : 14.17) * k, (narrow ? 9.92 : 14.17) * k, (narrow ? 19.9 : 24.2) * k),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Whose receipt it is.
        if (logoUrl != null && d.on('show_logo'))
          Padding(
            padding: EdgeInsets.only(bottom: 5 * k),
            child: SizedBox(height: (narrow ? 38 : 48) * k, child: CachedNetworkImage(imageUrl: logoUrl, fit: BoxFit.contain, errorWidget: (_, _, _) => const SizedBox.shrink())),
          ),
        centre(d.venue.toUpperCase(), ink(narrow ? 12 : 14, bold: true).copyWith(letterSpacing: 0.7 * k)),
        gap(2),
        for (final a in d.address) ...[gap(1.5), centre(a, small)],
        if (d.text('phone').isNotEmpty) centre(tr('Tel {0}', [d.text('phone')]), small),
        if (d.text('website').isNotEmpty) centre(d.text('website'), small),
        if (d.text('vat_number').isNotEmpty) ...[gap(1), centre(tr('VAT No {0}', [d.text('vat_number')]), small)],
        if (d.text('header_note').isNotEmpty) ...[gap(3), centre(d.text('header_note'), small)],
        if (test) ...[gap(4), boxed(tr('TEST VENUE: NOT A RECEIPT'))],
        if (sale.isTest) ...[gap(4), boxed(tr('TEST PAYMENT: NO MONEY WAS TAKEN'))],
        rule(),
        // When, where and who.
        row(tr('Date'), receiptDate(sale.at), style: facts),
        row(tr('Time'), hhmm(sale.at), style: facts),
        if (sale.place.isNotEmpty) row(tr('Table'), tableWords(sale.place), style: facts),
        if (d.on('show_served_by') && sale.clerk.isNotEmpty) row(tr('Served by'), sale.clerk, style: facts),
        if (sale.customer.isNotEmpty) row(tr('Customer'), sale.customer, style: facts),
        rule(),
        // What was sold.
        for (final l in sale.lines) ..._line(l, k, ink(base + 0.5), ink(base + 0.5, bold: true), ink(base - 1, color: const Color(0xFF555555)), ink(base - 1, italic: true), row, under),
        rule(),
        // What it came to.
        if (sale.discountMinor > 0 || sale.serviceMinor > 0) row(tr('Subtotal'), moneyLong(gross)),
        if (sale.discountMinor > 0) row(tr('Discount'), '-${moneyLong(sale.discountMinor)}'),
        if (sale.serviceMinor > 0) row(tr('Service'), moneyLong(sale.serviceMinor)),
        gap(2),
        Container(
          color: const Color(0xFFEEEEEE),
          padding: EdgeInsets.symmetric(horizontal: 4 * k, vertical: 1.5 * k),
          child: Row(children: [
            Expanded(child: Text(tr('TOTAL'), style: ink(narrow ? 11.5 : 13, bold: true))),
            Text(moneyLong(sale.totalMinor), style: ink(narrow ? 11.5 : 13, bold: true)),
          ]),
        ),
        gap(3),
        for (final p in sale.payments) row(tenderName(p), moneyLong(p.amountMinor)),
        if (sale.tipsMinor > 0) row(tr('Tip'), moneyLong(sale.tipsMinor)),
        if (sale.changeMinor > 0) row(tr('Change'), moneyLong(sale.changeMinor), style: ink(base, bold: true)),
        // What has gone back since.
        if (mark != null) ...[
          gap(3),
          boxed(mark),
          gap(1),
          for (final r in sale.refunds) ...[
            row(refundWhen(r, sale), '-${moneyLong(r.amountMinor)}', style: ink(base, color: red)),
            if ([shortName(r.by), r.reason].where((x) => x.isNotEmpty).join(' · ') case final who when who.isNotEmpty) under(who, left: 8),
          ],
          if (sale.refundedElsewhereMinor > 0) row(tr('Refunded'), '-${moneyLong(sale.refundedElsewhereMinor)}', style: ink(base, color: red)),
        ],
        if (vat.isNotEmpty) ...[
          rule(),
          Text(tr('VAT ANALYSIS'), style: small),
          _vatRow(tr('Rate'), tr('Net'), tr('VAT'), small),
          for (final v in vat) _vatRow('${percentWords(v.rate)}%', moneyLong(v.net), moneyLong(v.vat), small),
        ],
        rule(heavy: true),
        // The foot.
        gap(2),
        if (d.thanks.isNotEmpty) centre(d.thanks, ink(narrow ? 9 : 10, bold: true)),
        if (d.text('footer_note').isNotEmpty) ...[gap(2), centre(d.text('footer_note'), small)],
        if (d.text('social_line').isNotEmpty) ...[gap(2), centre(d.text('social_line'), small)],
        if (d.on('show_barcode') && number.isNotEmpty) ...[
          gap(6),
          Center(child: CustomPaint(size: Size((narrow ? 120 : 160) * k, 30 * k), painter: _Code(Barcode.code128(useCode128A: false, useCode128C: false), number))),
        ],
        if (d.on('show_qr', byDefault: false) && d.text('qr_url').isNotEmpty) ...[
          gap(5),
          Center(child: CustomPaint(size: Size.square(52 * k), painter: _Code(Barcode.qrCode(), d.text('qr_url')))),
          gap(2),
          if (site.isNotEmpty) centre(site, small),
        ],
        gap(4),
        centre(tr('Receipt {0}', [number]), small),
        if (d.text('company_number').isNotEmpty) centre(tr('Co. No {0}', [d.text('company_number')]), small),
        if (d.on('show_powered_by')) ...[gap(4), centre(tr('Powered by VESOPA EPOS'), ink(base - 1.5, color: const Color(0xFF757575)))],
      ]),
    );
  }

  /// An item: how many, its name beside it, its price; then its choices and note.
  Iterable<Widget> _line(SoldLine l, double k, TextStyle plain, TextStyle bold, TextStyle choice, TextStyle note,
      Widget Function(String, String, {TextStyle? style, double indent}) row, Widget Function(String, {double left, TextStyle? style}) under) sync* {
    final (:choices, note: said) = lineDetail(l, fromServer: sale.fromServer);
    yield Padding(
      padding: EdgeInsets.fromLTRB(0, 1.2 * k, 0, 2.4 * k),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ConstrainedBox(constraints: BoxConstraints(minWidth: 12 * k), child: Padding(padding: EdgeInsets.only(right: 5 * k), child: Text('${l.quantity}', style: bold))),
        Expanded(child: Text(l.name, style: plain)),
        SizedBox(width: 6 * k),
        Text(moneyLong(l.totalMinor), style: plain),
      ]),
    );
    if (l.quantity > 1 && l.totalMinor % l.quantity == 0) yield under(tr('@ {0} each', [moneyLong(l.totalMinor ~/ l.quantity)]), left: 12);
    for (final c in choices) {
      yield row('+ $c', '', style: choice, indent: 12);
    }
    if (said.isNotEmpty) yield under('* $said', left: 12, style: note);
  }

  static Widget _vatRow(String rate, String net, String vat, TextStyle style) => Row(children: [
        Expanded(flex: 3, child: Text(rate, style: style)),
        Expanded(flex: 4, child: Text(net, textAlign: TextAlign.right, style: style)),
        Expanded(flex: 4, child: Text(vat, textAlign: TextAlign.right, style: style)),
      ]);
}

/// The dashed hairline between sections.
class _Dashes extends CustomPainter {
  const _Dashes(this.k);
  final double k;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = const Color(0xFF8A8A8A)
      ..strokeWidth = 0.5 * k;
    for (var x = 0.0; x < size.width; x += 3.6 * k) {
      canvas.drawLine(Offset(x, size.height / 2), Offset((x + 2 * k).clamp(0, size.width), size.height / 2), pen);
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.k != k;
}

/// The receipt's number as a barcode, or the venue's address as a QR code.
class _Code extends CustomPainter {
  const _Code(this.kind, this.data);
  final Barcode kind;
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..color = const Color(0xFF000000);
    try {
      for (final e in kind.make(data, width: size.width, height: size.height)) {
        if (e is BarcodeBar && e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), pen);
      }
    } catch (_) {
      // An address too long for a code is left off, as on the PDF.
    }
  }

  @override
  bool shouldRepaint(_Code old) => old.data != data;
}

/// Ask for an address and email the receipt. The sale reaches the back
/// office through the outbox, so a moment's wait first.
Future<void> emailReceipt(BuildContext context, WidgetRef ref, String saleId) async {
  final email = await showDialog<String>(
    context: context,
    builder: (c) {
      final ctl = TextEditingController();
      return AlertDialog(
        title: Text(tr('Email the receipt')),
        content: TextField(
          controller: ctl,
          keyboardType: TextInputType.emailAddress,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Email address')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(tr('Send'))),
        ],
      );
    },
  );
  if (email == null || !email.contains('@') || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (ref.read(tapProvider).demo) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Demo: the receipt would go to {0}', [email]))));
    return;
  }
  try {
    await Future<void>.delayed(const Duration(seconds: 2));
    await ref.read(apiProvider).emailReceipt(saleId, email);
    messenger.showSnackBar(SnackBar(content: Text(tr('Receipt sent to {0}', [email]))));
  } on TapApiError catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// May the signed-on clerk do [permission]? If they hold the key, yes, with
/// their name; if not, the till's rule: a manager approves with their PIN.
/// Returns who allowed it, or null. [say] gets the words for a PIN that may
/// not, where a bar at the foot of the page would be out of sight.
Future<String?> askManager(BuildContext context, WidgetRef ref, {required String why, TillPermission permission = TillPermission.isManager, void Function(String words)? say}) async {
  final s = ref.read(tapProvider);
  if (s.clerk != null && s.clerk!.can(permission)) return s.clerk!.name;
  final pin = await showDialog<String>(
    context: context,
    builder: (c) {
      final ctl = TextEditingController();
      return AlertDialog(
        title: Text(why),
        content: TextField(
          controller: ctl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 8,
          decoration: InputDecoration(labelText: tr('A manager\'s PIN'), counterText: ''),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(tr('OK'))),
        ],
      );
    },
  );
  if (pin == null) return null;
  final manager = ref.read(tapProvider.notifier).managerByPin(pin, permission);
  if (manager == null && context.mounted) {
    final words = tr('That PIN cannot {0}', [permission.verb]);
    say != null ? say(words) : ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }
  return manager?.name;
}
