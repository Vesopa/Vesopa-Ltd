/// Printing a receipt: to this device's receipt printer on the network
/// (ESC/POS over raw TCP, port 9100, as the till's network printers), or by
/// AirPrint / Android printing when none is set or it cannot be reached and the
/// venue allows it (back office, Vesopa Go options > Printing).
///
/// By AirPrint or Android printing a sale's receipt is the back office's own PDF
/// (receipt_paper.dart), the same paper the Windows till gives; when it cannot
/// be had, and on a network printer, it is the same receipt as text, laid out
/// for 42 columns (80 mm paper) in that PDF's order and words.
library;

import 'dart:convert';
import 'dart:io' show Socket;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart' show TapApi, TapApiError;
import 'package:vesopa_go/data/models.dart' show Bill, money;
import 'package:vesopa_go/data/session.dart';

import '../data/day_report.dart';
import '../data/journal.dart';
import '../data/receipts.dart' show fetchReceipt, moneyLong, paperNumber;
import 'receipt_paper.dart' show PdfPictures, pdfPageSize, pdfPicturesProvider;
import 'receipt_view.dart';
import 'package:vesopa_go/l10n/tr.dart';

const _receiptPrinterKey = 'go_receipt_printer';
const _cols = 42;

/// This device's receipt printer, `host` or `host:port`; empty for none.
Future<String> receiptPrinter() async {
  try {
    return (await SharedPreferences.getInstance()).getString(_receiptPrinterKey) ?? '';
  } catch (_) {
    return '';
  }
}

Future<void> setReceiptPrinter(String v) async {
  try {
    await (await SharedPreferences.getInstance()).setString(_receiptPrinterKey, v.trim());
  } catch (_) {}
}

/// One printed line: centred, or a left and right pair, optionally bold.
@immutable
class PrintLine {
  const PrintLine(this.left, [this.right = '', this.centre = false, this.bold = false]) : qr = null;

  /// A QR code of [data], centred (a bill's "Scan to pay", QR Pay).
  const PrintLine.qr(String data)
      : qr = data,
        left = '',
        right = '',
        centre = true,
        bold = false;

  final String left;
  final String right;
  final bool centre;
  final bool bold;
  final String? qr;

  String text([int cols = _cols]) {
    if (centre) {
      final pad = ((cols - left.length) / 2).floor().clamp(0, cols);
      return '${' ' * pad}$left';
    }
    if (right.isEmpty) return left;
    final room = cols - right.length - 1;
    final l = left.length > room ? left.substring(0, room) : left;
    return '$l${' ' * (cols - l.length - right.length)}$right';
  }
}

const _rule = PrintLine('------------------------------------------');

/// A rate, its net and its VAT, in three columns.
String _threeWide(String a, String b, String c) => '${a.padRight(10)}${b.padLeft(16)}${c.padLeft(16)}';

/// The receipt as lines: the back office's PDF, section for section
/// (vesopa_server/src/receipt_pdf.js), as text. [reprint] marks a second copy,
/// as the till marks its own.
List<PrintLine> receiptLines(SaleRecord sale, TapState s, {bool reprint = false}) {
  final d = ReceiptDesign(s);
  // A receipt printer has no times sign.
  String plain(String v) => v.replaceAll('×', 'x');
  final mark = refundMark(sale);
  final vat = d.on('show_vat_breakdown') ? vatByRate(sale) : const <({double rate, int net, int vat})>[];
  return [
    PrintLine(d.venue.toUpperCase(), '', true, true),
    for (final a in d.address) PrintLine(a, '', true),
    if (d.text('phone').isNotEmpty) PrintLine(tr('Tel {0}', [d.text('phone')]), '', true),
    if (d.text('website').isNotEmpty) PrintLine(d.text('website'), '', true),
    if (d.text('vat_number').isNotEmpty) PrintLine(tr('VAT No {0}', [d.text('vat_number')]), '', true),
    if (d.text('header_note').isNotEmpty) PrintLine(d.text('header_note'), '', true),
    if (s.venue?.test ?? false) PrintLine(tr('TEST VENUE: NOT A RECEIPT'), '', true, true),
    if (sale.isTest) PrintLine(tr('TEST PAYMENT: NO MONEY WAS TAKEN'), '', true, true),
    if (reprint) PrintLine('*** ${tr('REPRINT')} ***', '', true, true),
    _rule,
    PrintLine(tr('Date'), receiptDate(sale.at)),
    PrintLine(tr('Time'), hhmm(sale.at)),
    if (sale.place.isNotEmpty) PrintLine(tr('Table'), tableWords(sale.place)),
    if (d.on('show_served_by') && sale.clerk.isNotEmpty) PrintLine(tr('Served by'), sale.clerk),
    if (sale.customer.isNotEmpty) PrintLine(tr('Customer'), sale.customer),
    _rule,
    for (final l in sale.lines) ...[
      PrintLine('${l.quantity} ${plain(l.name)}', moneyLong(l.totalMinor)),
      if (l.quantity > 1 && l.totalMinor % l.quantity == 0) PrintLine('   ${tr('@ {0} each', [moneyLong(l.totalMinor ~/ l.quantity)])}'),
      for (final c in lineDetail(l, fromServer: sale.fromServer).choices) PrintLine('   + ${plain(c)}'),
      if (lineDetail(l, fromServer: sale.fromServer).note case final note when note.isNotEmpty) PrintLine('   * ${plain(note)}'),
    ],
    _rule,
    if (sale.discountMinor > 0 || sale.serviceMinor > 0) PrintLine(tr('Subtotal'), moneyLong(sale.totalMinor + sale.discountMinor - sale.serviceMinor)),
    if (sale.discountMinor > 0) PrintLine(tr('Discount'), '-${moneyLong(sale.discountMinor)}'),
    if (sale.serviceMinor > 0) PrintLine(tr('Service'), moneyLong(sale.serviceMinor)),
    PrintLine(tr('TOTAL'), moneyLong(sale.totalMinor), false, true),
    for (final p in sale.payments) PrintLine(tenderName(p), moneyLong(p.amountMinor)),
    if (sale.tipsMinor > 0) PrintLine(tr('Tip'), moneyLong(sale.tipsMinor)),
    if (sale.changeMinor > 0) PrintLine(tr('Change'), moneyLong(sale.changeMinor), false, true),
    // What has gone back since, as the PDF says it.
    if (mark != null) ...[
      PrintLine(mark, '', true, true),
      for (final r in sale.refunds) ...[
        PrintLine(refundWhen(r, sale), '-${moneyLong(r.amountMinor)}'),
        if ([shortName(r.by), plain(r.reason)].where((x) => x.isNotEmpty).join(', ') case final who when who.isNotEmpty) PrintLine('   $who'),
      ],
      if (sale.refundedElsewhereMinor > 0) PrintLine(tr('Refunded'), '-${moneyLong(sale.refundedElsewhereMinor)}'),
    ],
    if (vat.isNotEmpty) ...[
      _rule,
      PrintLine(tr('VAT ANALYSIS')),
      PrintLine(_threeWide(tr('Rate'), tr('Net'), tr('VAT'))),
      for (final v in vat) PrintLine(_threeWide('${percentWords(v.rate)}%', moneyLong(v.net), moneyLong(v.vat))),
    ],
    _rule,
    if (d.thanks.isNotEmpty) PrintLine(d.thanks, '', true, true),
    if (d.text('footer_note').isNotEmpty) PrintLine(d.text('footer_note'), '', true),
    if (d.text('social_line').isNotEmpty) PrintLine(d.text('social_line'), '', true),
    PrintLine(tr('Receipt {0}', [paperNumber(sale.id)]), '', true),
    if (d.text('company_number').isNotEmpty) PrintLine(tr('Co. No {0}', [d.text('company_number')]), '', true),
    if (d.on('show_powered_by')) PrintLine(tr('Powered by VESOPA EPOS'), '', true),
  ];
}

/// ESC/POS bytes: code page 437, where the pound sign is 0x9C, as the till's
/// printers are sent; bold by ESC E; a feed and a cut at the end.
Uint8List escPos(List<PrintLine> lines) {
  final out = BytesBuilder();
  out.add([0x1B, 0x40, 0x1B, 0x74, 0x00]); // initialise, code page 437
  for (final l in lines) {
    final qr = l.qr;
    if (qr != null) {
      // GS ( k: model 2, module size 6, error level M, store, print; centred.
      final data = utf8.encode(qr);
      final n = data.length + 3;
      out.add([0x1B, 0x61, 0x01]);
      out.add([0x1D, 0x28, 0x6B, 0x04, 0x00, 0x31, 0x41, 0x32, 0x00]);
      out.add([0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x43, 0x06]);
      out.add([0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x45, 0x31]);
      out.add([0x1D, 0x28, 0x6B, n & 0xFF, n >> 8, 0x31, 0x50, 0x30, ...data]);
      out.add([0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x51, 0x30]);
      out.add([0x0A, 0x1B, 0x61, 0x00]);
      continue;
    }
    if (l.bold) out.add([0x1B, 0x45, 0x01]);
    for (final c in l.text().runes) {
      out.addByte(c == 0xA3 ? 0x9C : (c < 0x80 ? c : 0x3F));
    }
    out.addByte(0x0A);
    if (l.bold) out.add([0x1B, 0x45, 0x00]);
  }
  out.add([0x1B, 0x64, 0x04, 0x1D, 0x56, 0x42, 0x00]); // feed four lines, cut
  return out.toBytes();
}

Future<void> _network(String target, List<PrintLine> lines) async {
  final parts = target.split(':');
  final port = parts.length > 1 ? int.tryParse(parts[1]) ?? 9100 : 9100;
  final socket = await Socket.connect(parts.first, port, timeout: const Duration(seconds: 4));
  try {
    socket.add(escPos(lines));
    await socket.flush();
  } finally {
    await socket.close();
  }
}

Future<void> _system(List<PrintLine> lines, String name, {OfficePaper? office}) async =>
    Printing.layoutPdf(name: name, onLayout: (format) async => office == null ? receiptPdf(lines, format) : office.on(format));

/// The back office's PDF of a receipt, ready to print. Its picture is made
/// before the print dialogue opens: on an iPad that dialogue holds everything
/// else up while it waits for its pages.
class OfficePaper {
  const OfficePaper(this.pdf, this.size, this.picture);
  final Uint8List pdf;
  final Size size;
  final PdfRaster picture;

  /// On a roll of its own width, the PDF as it came. On another roll, as wide
  /// as that is; on ordinary paper (A4, Letter), at its own size at the top of
  /// the page, running on to more pages when it is long.
  Future<Uint8List> on(PdfPageFormat format) async {
    if (format.width <= 90 * PdfPageFormat.mm && (format.width - size.width).abs() < 3 * PdfPageFormat.mm) return pdf;
    final doc = pw.Document(title: tr('Receipt'));
    if (format.width <= 90 * PdfPageFormat.mm) {
      final width = format.width;
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(width, width * size.height / size.width),
        build: (_) => pw.Image(pw.RawImage(bytes: picture.pixels, width: picture.width, height: picture.height), fit: pw.BoxFit.fill, width: width),
      ));
      return doc.save();
    }
    const margin = 12 * PdfPageFormat.mm;
    final width = size.width;
    final point = picture.width / width; // pixels to a point
    doc.addPage(pw.MultiPage(
      pageFormat: format.copyWith(marginTop: margin, marginBottom: margin, marginLeft: margin, marginRight: margin),
      build: (_) => [
        for (final (from, to) in strips(picture, (36 * point).round()))
          pw.Center(
            child: pw.Image(
              pw.RawImage(bytes: picture.pixels.sublist(from * picture.width * 4, to * picture.width * 4), width: picture.width, height: to - from),
              fit: pw.BoxFit.fill,
              width: width,
              height: (to - from) / point,
            ),
          ),
      ],
    ));
    return doc.save();
  }

  /// The picture's rows in pieces about [tall] high, cut between the lines of
  /// writing, so that a page never ends half way down one.
  static List<(int, int)> strips(PdfRaster p, int tall) {
    bool blank(int y) {
      final row = Uint8List.sublistView(p.pixels, y * p.width * 4, (y + 1) * p.width * 4);
      for (var i = 0; i < row.length; i += 4) {
        if (row[i + 3] > 8 && row[i] < 245) return false;
      }
      return true;
    }

    final out = <(int, int)>[];
    var from = 0;
    while (from < p.height) {
      var to = from + tall;
      if (to >= p.height) {
        to = p.height;
      } else {
        for (var y = to; y > from + tall ~/ 3; y--) {
          if (blank(y)) {
            to = y;
            break;
          }
        }
      }
      out.add((from, to));
      from = to;
    }
    return out;
  }
}

/// The back office's paper for [sale], or null when it cannot be had soon
/// enough to print: somebody is waiting for it, so seven seconds in all. One
/// just sold may still be on its way there: a second try.
Future<OfficePaper?> officePaper(TapApi api, PdfPictures pictures, SaleRecord sale, {required bool reprint}) =>
    _officePaper(api, pictures, sale, reprint: reprint).timeout(const Duration(seconds: 7), onTimeout: () => null);

Future<OfficePaper?> _officePaper(TapApi api, PdfPictures pictures, SaleRecord sale, {required bool reprint}) async {
  if (!await pictures.can()) return null;
  final fresh = !sale.fromServer && DateTime.now().difference(sale.at).inMinutes.abs() < 2;
  for (var go = 0; go < (fresh ? 2 : 1); go++) {
    if (go > 0) await Future<void>.delayed(const Duration(milliseconds: 1500));
    try {
      // Without the refund on it, the paper would say nothing had gone back.
      if (sale.refundedMinor > 0) {
        final theirs = await fetchReceipt(api, sale.id);
        if ((theirs?.refundedMinor ?? 0) < sale.refundedMinor) continue;
      }
      final pdf = await api.receiptPdf(sale.id, reprint: reprint);
      final picture = await pictures.page(pdf, 250);
      return picture == null ? null : OfficePaper(pdf, pdfPageSize(pdf), picture);
    } on TapApiError catch (e) {
      if (e.status != 404) return null;
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// The receipt as a PDF for the system's printing (AirPrint, Android): on a
/// receipt roll, the roll's width and as long as it needs; on ordinary paper
/// (A4, Letter), the receipt at a readable size in a column at the top of
/// the page, never shrunk to a strip.
Future<Uint8List> receiptPdf(List<PrintLine> lines, PdfPageFormat format) async {
  final doc = pw.Document(title: tr('Receipt'));
  final font = pw.Font.courier();
  final bold = pw.Font.courierBold();
  final roll = format.width <= 90 * PdfPageFormat.mm;
  final width = roll ? format.width : 90 * PdfPageFormat.mm;
  // 42 characters to a line, as the till's printers: sized to fill the width.
  final size = ((width - 8 * PdfPageFormat.mm) / (42 * 0.6)).clamp(6.0, 10.0);
  pw.Widget line(PrintLine l) => l.qr != null
      ? pw.Center(child: pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 6), child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: l.qr!, width: 34 * PdfPageFormat.mm, height: 34 * PdfPageFormat.mm)))
      : pw.Text(l.text(), style: pw.TextStyle(font: l.bold ? bold : font, fontSize: size));
  pw.Widget body() => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        for (final l in lines) line(l),
      ]);
  if (roll) {
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(format.width, double.infinity, marginAll: 4 * PdfPageFormat.mm),
      build: (_) => body(),
    ));
  } else {
    // Line by line, so a long X or Z report runs on to a second page.
    const margin = 15 * PdfPageFormat.mm;
    final inset = ((format.width - margin * 2 - width) / 2).clamp(0.0, double.infinity);
    doc.addPage(pw.MultiPage(
      pageFormat: format.copyWith(marginTop: margin, marginBottom: margin, marginLeft: margin, marginRight: margin),
      build: (_) => [
        for (final l in lines)
          pw.Padding(
            padding: pw.EdgeInsets.only(left: inset),
            child: line(l),
          ),
      ],
    ));
  }
  return doc.save();
}

/// An X or Z report as the till prints it: the takings, payments, staff and
/// categories, for the receipt printer.
List<PrintLine> reportLines(DayReport r, TapState s, {required String title, DateTime? since, String? by}) {
  const rule = PrintLine('------------------------------------------');
  final now = DateTime.now();
  return [
    PrintLine(s.venue?.name ?? '', '', true, true),
    PrintLine(title, '', true, true),
    rule,
    if (since != null) PrintLine(tr('From'), '${ddmmyy(since)} ${hhmm(since)}'),
    PrintLine('To', '${ddmmyy(now)} ${hhmm(now)}'),
    PrintLine(tr('Device'), s.venue == null ? tr('Vesopa Go') : tr('Vesopa Go')),
    if (by != null) PrintLine('By', by),
    rule,
    PrintLine(tr('Sales'), '${r.sales}'),
    PrintLine(tr('Gross'), money(r.grossMinor)),
    PrintLine(tr('Discounts'), '-${money(r.discountMinor)}'),
    PrintLine('NET', money(r.netMinor), false, true),
    PrintLine(tr('Average'), money(r.averageMinor)),
    rule,
    PrintLine(tr('Cash'), money(r.cashMinor)),
    PrintLine(tr('Card'), money(r.cardMinor)),
    for (final e in r.creditMinor.entries) PrintLine(payKind(e.key), money(e.value)),
    if (r.tipsMinor > 0) PrintLine(tr('Tips'), money(r.tipsMinor)),
    if (r.refundsMinor > 0) PrintLine(tr('Refunds ({0})', [r.refundCount]), '-${money(r.refundsMinor)}'),
    if (r.testMinor > 0) PrintLine(tr('Test payments (not counted)'), money(r.testMinor)),
    PrintLine(tr('Cash in the drawer'), money(r.cashInDrawerMinor), false, true),
    rule,
    const PrintLine('STAFF', '', false, true),
    for (final c in r.byClerk) PrintLine('${c.label} (${c.count})', money(c.minor)),
    rule,
    const PrintLine('CATEGORIES', '', false, true),
    for (final c in r.byCategory) PrintLine('${c.label} (${c.count})', money(c.minor)),
    rule,
  ];
}

Future<void> printReport(BuildContext context, WidgetRef ref, DayReport r, {required String title, DateTime? since, String? by}) =>
    _print(context, ref, reportLines(r, ref.read(tapProvider), title: title, since: since, by: by), title);

/// Prints [sale]'s receipt, saying how it went. [reprint] for a copy of one
/// already given (Print again), which is marked as one; a receipt with a refund
/// on it always is.
Future<void> printReceipt(BuildContext context, WidgetRef ref, SaleRecord sale, {bool reprint = false}) {
  final s = ref.read(tapProvider);
  final again = reprint || sale.refundedMinor > 0;
  final (api, pictures) = (ref.read(apiProvider), ref.read(pdfPicturesProvider));
  return _print(
    context,
    ref,
    receiptLines(sale, s, reprint: again),
    tr('Receipt {0}', [sale.label]),
    office: s.demo || s.venue == null ? null : () => officePaper(api, pictures, sale, reprint: again),
  );
}

/// A slip for a refund given with no receipt: the customer's proof of it.
Future<void> printRefund(BuildContext context, WidgetRef ref, Refund r, {required bool machine}) {
  const rule = PrintLine('------------------------------------------');
  return _print(
    context,
    ref,
    [
      PrintLine(ref.read(tapProvider).venue?.name ?? '', '', true, true),
      PrintLine(tr('Refund'), '', true, true),
      rule,
      PrintLine('${ddmmyy(r.at)} ${hhmm(r.at)}', r.by),
      PrintLine(r.reason.replaceAll('×', 'x')),
      PrintLine(machine ? tr('On the card machine') : tr('Cash'), '-${money(r.amountMinor)}', false, true),
      rule,
    ],
    tr('Refund'),
  );
}

/// The bill before it is paid, as the till's Print bill key prints it: the
/// lines, the subtotal, deals and discounts, service and the total.
List<PrintLine> billLines(Bill bill, TapState s) {
  const rule = PrintLine('------------------------------------------');
  final now = DateTime.now();
  return [
    PrintLine(s.venue?.name ?? '', '', true, true),
    const PrintLine('BILL', '', true, true),
    PrintLine(bill.name, '', true),
    PrintLine('${ddmmyy(now)} ${hhmm(now)}', bill.clerk),
    rule,
    for (final l in bill.lines) ...[
      PrintLine('${l.quantity} x ${l.product.name}', money(l.totalMinor)),
      for (final c in l.choices) PrintLine('    ${c.name}'),
    ],
    rule,
    PrintLine(tr('Subtotal'), money(bill.subtotalMinor)),
    for (final d in bill.dealsApplied.deals) PrintLine(d.name, '-${money(d.savingMinor)}'),
    if (bill.discountMinor - bill.dealMinor > 0) PrintLine(tr('Discount'), '-${money(bill.discountMinor - bill.dealMinor)}'),
    if (bill.serviceMinor > 0) PrintLine(tr('Service'), money(bill.serviceMinor)),
    if (bill.paidMinor > 0) PrintLine(tr('Paid'), '-${money(bill.paidMinor)}'),
    PrintLine('TOTAL', money(bill.dueMinor), false, true),
    rule,
    PrintLine(tr('This is not a receipt'), '', true),
  ];
}

/// One share of a split bill: its own items (or its part of the bill), its
/// total, and a QR code to pay just that share when QR Pay is on (2026-11-07).
/// The code's id starts `bill-`, so a QR payment comes back to this bill as
/// any QR bill payment does (session.dart _qrBillPaid).
Future<void> printShareBill(
  BuildContext context,
  WidgetRef ref,
  Bill bill, {
  required String title,
  required List<(String, int)> rows,
  required int amountMinor,
  required String shareKey,
}) async {
  final s = ref.read(tapProvider);
  const rule = PrintLine('------------------------------------------');
  final now = DateTime.now();
  final lines = <PrintLine>[
    PrintLine(s.venue?.name ?? '', '', true, true),
    const PrintLine('BILL', '', true, true),
    PrintLine('${bill.name} · $title', '', true),
    PrintLine('${ddmmyy(now)} ${hhmm(now)}', bill.clerk),
    rule,
    for (final (name, minor) in rows) PrintLine(name, minor == 0 ? '' : money(minor)),
    rule,
    PrintLine(tr('TO PAY'), money(amountMinor), false, true),
    rule,
  ];
  if (s.config.qrPay.available && amountMinor >= 30) {
    try {
      final safe = bill.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
      final p = await ref.read(apiProvider).qrCreate(
            id: 'bill-$safe-$shareKey-$amountMinor',
            amountMinor: amountMinor,
            billRef: bill.id,
            billName: '${bill.name} · $title',
            customerName: bill.member?.name,
            bill: bill,
          );
      final url = p['url'] as String?;
      if (url != null) {
        lines.addAll([
          PrintLine(tr('SCAN TO PAY THIS SHARE'), '', true, true),
          PrintLine.qr(url),
          PrintLine(tr('Card, Apple Pay or Google Pay'), '', true),
        ]);
      }
    } catch (_) {}
  }
  lines.add(const PrintLine('This is not a receipt', '', true));
  if (!context.mounted) return;
  await _print(context, ref, lines, 'Bill ${bill.name} $title');
}

/// The bill, with a "Scan to pay" QR Pay code for what is left when the venue
/// prints one (back office, QR Pay). No code when it cannot be made: the bill
/// still prints.
Future<void> printBill(BuildContext context, WidgetRef ref, Bill bill) async {
  final s = ref.read(tapProvider);
  final lines = billLines(bill, s);
  if (s.config.qrPay.available && s.config.qrPay.onBill && bill.dueMinor >= 30) {
    try {
      final p = await ref.read(apiProvider).qrCreate(
            id: 'bill-${bill.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '')}-${bill.dueMinor}',
            amountMinor: bill.dueMinor,
            billRef: bill.id,
            billName: bill.name,
            customerName: bill.member?.name,
            bill: bill,
          );
      final url = p['url'] as String?;
      if (url != null) {
        lines.addAll([
          const PrintLine(''),
          PrintLine(tr('SCAN TO PAY'), '', true, true),
          PrintLine.qr(url),
          PrintLine(tr('Card, Apple Pay or Google Pay'), '', true),
        ]);
      }
    } catch (_) {}
  }
  if (!context.mounted) return;
  await _print(context, ref, lines, 'Bill ${bill.name}');
}

Future<void> _print(BuildContext context, WidgetRef ref, List<PrintLine> lines, String name, {Future<OfficePaper?> Function()? office}) async {
  final s = ref.read(tapProvider);
  final messenger = ScaffoldMessenger.of(context);
  final target = kIsWeb ? '' : await receiptPrinter();
  if (target.isNotEmpty) {
    try {
      await _network(target, lines);
      messenger.showSnackBar(SnackBar(content: Text(tr('{0} printed', [name]))));
      return;
    } catch (_) {
      if (!s.config.go.printAirprintFallback) {
        messenger.showSnackBar(SnackBar(content: Text(tr('The receipt printer at {0} did not answer.', [target]))));
        return;
      }
    }
  }
  if (!s.config.go.printAirprintFallback && target.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(tr('No receipt printer is set on this device (Settings).'))));
    return;
  }
  try {
    await _system(lines, name, office: await office?.call());
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Could not print: {0}', [e]))));
  }
}

/// The receipt text as it prints, for a test or a share.
String receiptText(SaleRecord sale, TapState s) => const LineSplitter().convert(receiptLines(sale, s).map((l) => l.text()).join('\n')).join('\n');
