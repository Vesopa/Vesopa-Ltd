import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';

import '../data/local/database.dart';
import '../data/modifier_layout.dart';
import '../payments/teya_receipt.dart' show TeyaReceiptInfo, vesopaReceiptBrand;
import '../data/session_repository.dart';
import '../data/cash_tally.dart';
import '../data/receipt_repository.dart';
import 'print_categories.dart';
import 'printer_transport.dart';

// The pound-sign setting lives beside the printer it is a property of, and
// is re-exported here because every caller that needs it also needs
// [escPosCodePages] and [escPosSafe], which are this file's.
export 'printer_transport.dart' show escPosGbp;
import 'package:vesopa_epos/l10n/tr.dart';

String _money(int minor) =>
    NumberFormat.currency(locale: 'en_GB', symbol: '£').format(minor / 100);

final _time = DateFormat('dd/MM/yyyy HH:mm');

/// The code page used for the *upper* half of the character range.
///
/// A thermal printer powers up in its factory code page, which is almost always
/// CP437 — and in CP437 the byte 0xA3 is "ú", not "£". Nothing here used to
/// select a page at all, so the till encoded "£12.00" correctly and the printer
/// then drew it as "ú12.00".
///
/// CP1252 is the fix because it agrees with Latin-1 across the whole 0xA0–0xFF
/// range, and Latin-1 is what [Generator] encodes with. The bytes the till
/// already produced are right; this is what makes the printer read them the
/// same way.
///
/// It is no longer what the pound sign rests on. See [escPosGbp].
const _codePage = 'CP1252';

/// The character handling a venue may choose between, and what each is for.
///
/// [escPosGbp] is the default and the one that always draws a pound. The rest
/// are code pages, which reach the pound through byte 0xA3 and are here for the
/// venue that would rather have a literal "#" than a guaranteed "£" — a menu
/// full of "#1 Burger", say.
///
/// **Every entry must exist in the capability profile.** `ISO_8859-1` used to
/// be on this list and is not in the default profile at all, so choosing it
/// made `getCodePageId` throw and the document did not print — a worse failure
/// than the wrong glyph it was offered to fix. [ReceiptBuilder] now falls back
/// rather than throwing, and this list no longer offers it.
const escPosCodePages = <String, String>{
  escPosGbp: 'Always draws £ — the right answer for every printer',
  'CP1252': 'Windows Latin-1 — pound via the code page, keeps a literal #',
  'CP858': 'CP858 — Latin-1 with the euro sign',
  'CP1250': 'Windows Central European',
};

/// Characters no CP1252 printer can render, mapped to what a receipt should
/// show instead.
///
/// The pound and euro signs are deliberately absent from the *dropping* side of
/// this: "£" is a plain CP1252 byte and must survive untouched, while "€" has
/// no Latin-1 encoding at all and has to be spelled out. Everything else here
/// is typography that reaches the printer from human-entered text — a footer
/// message typed in the back office, a product name pasted from a supplier's
/// spreadsheet, a customer's name.
const _substitutions = {
  '€': 'EUR ',
  '—': '-',
  '–': '-',
  '‑': '-',
  '’': "'",
  '‘': "'",
  '‚': ',',
  '“': '"',
  '”': '"',
  '„': '"',
  '…': '...',
  '•': '*',
  '×': 'x',
  '÷': '/',
  '≥': '>=',
  '≤': '<=',
  '→': '->',
  '™': 'TM',
  // A non-breaking space (U+00A0), flattened to an ordinary one. It survives
  // Latin-1 intact, but it arrives invisibly in text pasted from a spreadsheet
  // or a web page, and some printers draw it as a solid block, not a gap.
  ' ': ' ',
};

/// Makes [text] safe to put on a thermal printer.
///
/// This exists because the failure it prevents is not a cosmetic one. The
/// generator encodes with Latin-1, and Latin-1 *throws* on anything it cannot
/// represent — so a single em dash in a heading did not print a wrong
/// character, it threw `Invalid argument (string): Contains invalid
/// characters.` and no receipt came out at all. The venue's own footer message
/// and any product name from the back office both land here, so this cannot be
/// left to whoever writes the string literals.
///
/// Anything unrecognised outside Latin-1 becomes "?" rather than vanishing:
/// visible evidence of a problem beats a blank where a customer's name should
/// be. Control characters become spaces, because a stray newline or carriage
/// return in a product name silently derails the column layout for the rest of
/// the line.
String escPosSafe(String text, {bool ukAscii = false}) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    // The last-resort path. In the UK international set the printer draws 0x23
    // as "£", so the pound is sent as "#" -- and a real "#" cannot be printed,
    // which is why this is a setting a venue turns on for a printer that needs
    // it and not the way every till prints.
    if (ukAscii) {
      if (ch == '£') {
        out.write('#');
        continue;
      }
      if (ch == '#') {
        out.write('No.');
        continue;
      }
    }
    final swap = _substitutions[ch];
    if (swap != null) {
      out.write(swap);
    } else if (rune == 0x0a) {
      out.write(ch);
    } else if (rune < 0x20 || (rune >= 0x7f && rune <= 0x9f)) {
      out.write(' ');
    } else if (rune <= 0xff) {
      out.write(ch);
    } else {
      out.write('?');
    }
  }
  return out.toString();
}

/// The name a venue sees for a stored character-set setting.
///
/// Falls back to the raw value rather than to "unknown": a printer carrying a
/// setting this build no longer offers is a thing a support call needs to be
/// able to read off a slip.
String escPosCodePageName(String page) =>
    page == escPosGbp ? tr('Always draws £') : page;

/// Renders EPOS documents as ESC/POS byte streams for a thermal printer.
class ReceiptBuilder {
  ReceiptBuilder(
    this._generator, {
    this.columns = 42,
    this.codePage = escPosGbp,
    ResolvedPrint? finish,
  }) : _finishing = finish ?? PrintOptions.standard.resolve() {
    // Recorded on the generator rather than emitted, so that every later
    // `reset()` re-selects it: `reset()` sends ESC @, which drops the printer
    // back to its factory code page, and then re-applies whatever was set here.
    // [_begin] is what actually puts the selection on the wire.
    //
    // A code page is selected on **both** paths. [escPosGbp] is not a code page
    // — it is an international character set, handled in [_begin] — but the
    // upper range still has to be told what it is, or an accented name on a
    // receipt falls back to whatever the printer powered up in. Only the pound
    // is taken out of the code page's hands.
    _selectPage(usesUkAscii ? _codePage : codePage);
  }

  /// Record a code page, falling back rather than throwing.
  ///
  /// `setGlobalCodeTable` resolves the name against the printer profile
  /// immediately, and throws for a name the profile has never heard of — but it
  /// has already stored the name by then, so every later `reset()` throws too
  /// and *nothing prints at all*. That is how offering `ISO_8859-1`, which is
  /// absent from the default profile, turned a cosmetic complaint about the
  /// pound sign into a printer that produced no paper.
  ///
  /// Catching it here and immediately overwriting the stored name with one that
  /// does resolve is what makes a bad setting cost the wrong glyph instead of
  /// the whole document.
  /// Returns the bytes that make the selection, so there is exactly one guarded
  /// way to change the code page and no unguarded one sitting next to it.
  List<int> _selectPage(String page) {
    try {
      return _generator.setGlobalCodeTable(page);
    } catch (_) {
      return _generator.setGlobalCodeTable(_codePage);
    }
  }

  final Generator _generator;

  /// How documents end -- feed, cut, beep -- for the printer this builder is
  /// laying out for. See print_options.dart.
  final ResolvedPrint _finishing;

  /// The end of a document: feed past the blade and cut, as this printer is
  /// set up to. Replaces the library's `cut()`, which always fed five blank
  /// lines and always sent a full cut, whatever the printer had.
  List<int> _finish({bool kitchen = false}) => [
        if (kitchen && _finishing.kitchenBeep) ..._finishing.beep(),
        ..._finishing.finish(),
      ];

  /// Which character table this printer is told to draw in. See
  /// [escPosCodePages].
  final String codePage;

  /// Whether this printer is being driven through the UK international
  /// character set rather than a code page.
  bool get usesUkAscii => codePage == escPosGbp;

  /// Characters per line at Font A on the roll this builder is laying out for.
  final int columns;

  /// The profile is loaded once and reused.
  ///
  /// [paperWidthMm] must match the roll actually loaded in the printer this
  /// document is going to. It drives the column arithmetic, so an 80mm layout
  /// sent to a 58mm roll does not wrap — it prints off the edge of the paper,
  /// taking the right-hand price column with it.
  static Future<ReceiptBuilder> create({
    int paperWidthMm = 80,
    String codePage = escPosGbp,
    PrintOptions options = PrintOptions.standard,
  }) async {
    final profile = await CapabilityProfile.load();
    // 80mm rolls print 42 characters a line (2026-10-20). Some 80mm printers
    // fit 48, but many have wide margins and fit 42 (Pontardawe RFC's Z report
    // wrapped "Meirion D / avies" and printed "Transactions0"), and a line laid
    // out for 48 breaks on those. 42 fits every 80mm printer.
    final (paper, columns) = switch (paperWidthMm) {
      58 => (PaperSize.mm58, 32),
      _ => (PaperSize.mm72, 42),
    };
    return ReceiptBuilder(
      Generator(paper, profile),
      columns: columns,
      codePage: codePage,
      finish: options.resolve(),
    );
  }

  /// Build for a printer, taking its roll width and its code page from it.
  static Future<ReceiptBuilder> forPrinter(PrinterConfig printer) =>
      create(
        paperWidthMm: printer.paperWidthMm,
        codePage: printer.codePage,
        options: printer.options,
      );

  /// Opens a document: clears whatever the last job left behind and selects the
  /// code page. Every builder below starts with this.
  /// Start a document.
  ///
  /// `reset()` sends ESC @, which drops the printer back to its factory state,
  /// and then re-applies the code page recorded above. On the last-resort path
  /// there is no code page to re-apply and this sends `ESC R 3` instead --
  /// selecting the UK international character set, in which the byte 0x23 draws
  /// as "£". Sent per document rather than once at startup for exactly the
  /// reason the code page is: ESC @ forgets it.
  List<int> _begin() {
    final bytes = _generator.reset();
    if (usesUkAscii) bytes.addAll(const [0x1B, 0x52, 3]);
    return bytes;
  }

  /// Text, with anything the printer cannot render dealt with first.
  List<int> _text(String text, {PosStyles styles = const PosStyles()}) =>
      _generator.text(_safe(text), styles: styles);

  /// [escPosSafe], told which path this printer is on.
  String _safe(String text) => escPosSafe(text, ukAscii: usesUkAscii);

  /// A column, sanitised the same way. Named exactly like [PosColumn] so the
  /// two are not confusable at a call site.
  PosColumn _col({
    String text = '',
    int width = 2,
    PosStyles styles = const PosStyles(),
  }) => PosColumn(text: _safe(text), width: width, styles: styles);

  /// The venue's name, sized to the roll.
  ///
  /// Double width is the look a receipt wants, but it halves how much fits on a
  /// line — 24 characters on an 80mm roll — and a name longer than that wraps
  /// into a block of oversized text several lines deep at the top of the
  /// receipt. Past that length the name drops to single width, which still
  /// reads as a heading and still fits.
  List<int> _shopName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return const [];
    final wide = _safe(trimmed).length <= _wideColumns;
    return _text(
      trimmed,
      styles: PosStyles(
        align: PosAlign.center,
        height: wide ? PosTextSize.size2 : PosTextSize.size1,
        width: wide ? PosTextSize.size2 : PosTextSize.size1,
        bold: true,
      ),
    );
  }

  /// The venue's logo as one-bit raster lines (GS v 0), centred.
  ///
  /// Not the package's `image()` (ESC * column format): for some PNGs -- a
  /// palette image, or one with a clear background -- it sent a byte count in
  /// the header that did not match the data after it, and the printer printed
  /// the rest of the picture as letters. Pontardawe RFC's reprinted customer
  /// receipt came out as a long strip of symbols (2026-12-04, Meirion). Here
  /// every size is worked out from the bytes actually sent, transparency is
  /// white, and the picture goes in bands of at most 128 rows so no printer's
  /// buffer is asked to hold it whole. A logo that cannot be read prints
  /// nothing rather than stopping the receipt.
  @visibleForTesting
  List<int> logoBytes(Uint8List logo) {
    img.Image? decoded;
    try {
      decoded = img.decodeImage(logo);
    } catch (_) {
      return const [];
    }
    if (decoded == null || decoded.width == 0 || decoded.height == 0) {
      return const [];
    }
    final rgba = decoded.convert(format: img.Format.uint8, numChannels: 4);
    final dots = columns <= 32 ? 360 : 512;
    final width = rgba.width < dots ? rgba.width : dots;
    final scaled = rgba.width == width
        ? rgba
        : img.copyResize(rgba, width: width, interpolation: img.Interpolation.average);
    final bytesWide = (width + 7) ~/ 8;
    final out = <int>[0x1B, 0x61, 0x01]; // centre
    const band = 128;
    for (var top = 0; top < scaled.height; top += band) {
      final rows = (scaled.height - top) < band ? scaled.height - top : band;
      out.addAll([0x1D, 0x76, 0x30, 0x00, bytesWide & 0xFF, bytesWide >> 8, rows & 0xFF, rows >> 8]);
      for (var y = top; y < top + rows; y++) {
        final row = Uint8List(bytesWide);
        for (var x = 0; x < width; x++) {
          final p = scaled.getPixel(x, y);
          final a = p.a / 255;
          final light = (p.r * 0.3 + p.g * 0.59 + p.b * 0.11) * a + 255 * (1 - a);
          if (light < 128) row[x >> 3] |= 0x80 >> (x & 7);
        }
        out.addAll(row);
      }
    }
    out.addAll(const [0x1B, 0x61, 0x00]); // back to the left
    return out;
  }

  /// Characters that fit on one double-width line.
  int get _wideColumns => columns ~/ 2;

  /// The line a practice sale (training mode) prints top and bottom.

  /// The customer's own receipt online (2026-12-10): a QR and one line under
  /// it. Nothing when the till has no link yet, and nothing on a printer that
  /// cannot draw a QR: the slip prints as before.
  List<int> _receiptQr(String? url) {
    if (url == null || url.isEmpty) return const [];
    final bytes = <int>[];
    try {
      bytes.addAll(_generator.feed(1));
      bytes.addAll(_generator.qrcode(url, size: QRSize.size5, align: PosAlign.center));
      bytes.addAll(_text(tr('Scan for your receipt'), styles: const PosStyles(align: PosAlign.center, bold: true)));
    } catch (_) {
      return const [];
    }
    return bytes;
  }

  List<int> _trainingLine() => _text(
        trainingReceiptLine,
        styles: const PosStyles(align: PosAlign.center, bold: true),
      );

  /// The customer's receipt.
  /// A short slip for the moment a table QR order arrives, before anybody has
  /// accepted it (2026-10-22, Meirion). Printed on the receipt/kitchen printer
  /// so a venue that cannot hear the chime still sees the order on paper by
  /// the pass. It is a heads-up, not the kitchen ticket: the kitchen ticket is
  /// still printed on Accept.
  List<int> dineInArrival({
    required String where,
    required List<({int qty, String name})> items,
    required int totalMinor,
    String? shopName,
    String? note,
    String? customer,
    String? collection,
    DateTime? at,
  }) {
    String money(int m) => '£${(m / 100).toStringAsFixed(2)}';
    String two(int n) => n.toString().padLeft(2, '0');
    final t = at ?? DateTime.now();
    final bytes = _begin();
    if (shopName != null && shopName.trim().isNotEmpty) {
      bytes.addAll(_shopName(shopName));
    }
    bytes.addAll(_text(tr('** NEW TABLE ORDER **'),
        styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(_text(where,
        styles: const PosStyles(
            align: PosAlign.center,
            bold: true,
            height: PosTextSize.size2,
            width: PosTextSize.size2)));
    if (collection != null && collection.trim().isNotEmpty) {
      bytes.addAll(_text(tr('Collection {0}', [collection]),
          styles: const PosStyles(align: PosAlign.center)));
    }
    bytes.addAll(_text('${two(t.hour)}:${two(t.minute)}',
        styles: const PosStyles(align: PosAlign.center)));
    if (customer != null && customer.trim().isNotEmpty) {
      bytes.addAll(_text(customer,
          styles: const PosStyles(align: PosAlign.center)));
    }
    bytes.addAll(_text('--------------------------------'));
    for (final item in items) {
      bytes.addAll(_text('${item.qty} x ${item.name}',
          styles: const PosStyles(bold: true)));
    }
    bytes.addAll(_text('--------------------------------'));
    bytes.addAll(_text(tr('TOTAL  {0}', [money(totalMinor)]),
        styles: const PosStyles(align: PosAlign.right, bold: true)));
    if (note != null && note.trim().isNotEmpty) {
      bytes.addAll(_text(tr('Note: {0}', [note.trim()])));
    }
    bytes.addAll(_text(tr('Accept it on the till to send to the kitchen.'),
        styles: const PosStyles(align: PosAlign.center)));
    bytes.addAll(_finish(kitchen: true));
    return bytes;
  }

  List<int> receipt({
    required Order order,
    required List<OrderLine> lines,
    required List<Payment> payments,
    String? shopName,
    String? footer,
    Uint8List? logo,
    String? heading,
    List<GiftCardBalance> giftCards = const [],
    String? tableName,
    String? receiptUrl,
  }) {
    final bytes = _begin();

    if (logo != null) bytes.addAll(logoBytes(logo));

    if (shopName != null) {
      bytes.addAll(_shopName(shopName));
    }

    // Which copy this is, when it is not the customer's. A merchant copy that
    // looks identical to the customer's can be handed over by mistake, and a
    // stack of them on the desk is indistinguishable from receipts that were
    // never given out.
    if (heading != null && heading.isNotEmpty) {
      bytes.addAll(
        _text(
          heading,
          styles: const PosStyles(align: PosAlign.center, bold: true),
        ),
      );
    }

    // A practice sale. Said at the top, and again at the bottom (below), so a
    // torn-off half still says it.
    if (order.training) bytes.addAll(_trainingLine());

    bytes.addAll(_hr());
    bytes.addAll(
      _text(
        _time.format(order.createdAt),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    if (order.tableNumber != null) {
      bytes.addAll(
        _text(
          // "Bar 1" in a venue with rooms (data/table_names.dart).
          tableName ?? tr('Table {0}', [order.tableNumber]),
          styles: const PosStyles(align: PosAlign.center),
        ),
      );
    }
    bytes.addAll(_hr());

    // Modifiers print under the item they were chosen for. See nestModifiers.
    for (final entry in nestModifiers(lines)) {
      final line = entry.line;
      final lineTotal = (line.unitPriceMinor * line.quantity).round();
      // A modifier that costs nothing prints as a bare instruction rather than
      // as "£0.00", which reads on a bill like something went wrong. One that
      // costs money prints its price like any other line, because that is what
      // the customer is being charged for.
      final indent = entry.isModifier ? '  + ' : '';
      final qty = entry.isModifier && line.quantity == 1
          ? ''
          : '${line.quantity.toStringAsFixed(0)}x ';
      bytes.addAll(
        _rowText([
          _col(
            text: '$indent$qty${line.name}',
            width: 8,
          ),
          _col(
            text: entry.isModifier && lineTotal == 0 ? '' : _money(lineTotal),
            width: 4,
            styles: const PosStyles(align: PosAlign.right),
          ),
        ]),
      );
      // Notes belong to the item they were taken against, printed directly
      // under it. The thermal receipt was dropping them entirely — the PDF
      // receipt has always shown them, so the same sale printed two ways said
      // two different things.
      if (line.notes != null && line.notes!.isNotEmpty) {
        bytes.addAll(_text('   * ${line.notes}'));
      }
    }

    bytes.addAll(_hr());
    bytes.addAll(_row(tr('Subtotal'), _money(order.subtotalMinor)));
    if (order.discountMinor > 0) {
      bytes.addAll(_row(tr('Discount'), '-${_money(order.discountMinor)}'));
    }
    bytes.addAll(_row(tr('VAT'), _money(order.taxMinor)));
    bytes.addAll(
      _rowText([
        _col(
          text: tr('TOTAL'),
          width: 6,
          styles: const PosStyles(bold: true, height: PosTextSize.size2),
        ),
        _col(
          text: _money(order.totalMinor),
          width: 6,
          styles: const PosStyles(
            align: PosAlign.right,
            bold: true,
            height: PosTextSize.size2,
          ),
        ),
      ]),
    );

    bytes.addAll(_hr());
    for (final p in payments) {
      bytes.addAll(_row(p.method.toUpperCase(), _money(p.amountMinor)));
      // The notes actually handed over, when they were counted in on the cash
      // keys — so the customer can check the receipt against their wallet.
      final tally = CashTally.decode(p.cashBreakdown);
      if (tally.isNotEmpty) {
        bytes.addAll(_text('   ${tally.describe()}'));
      }
      bytes.addAll(_teyaCardLines(p.reference));
    }

    // Change is only meaningful for cash, and only when they overpaid.
    final paid = payments.fold<int>(0, (s, p) => s + p.amountMinor);
    final change = paid - order.totalMinor;
    if (change > 0) {
      bytes.addAll(_row(tr('CHANGE'), _money(change)));
    }

    // Gift cards topped up or spent on this bill, and what each holds now
    // (Pontardawe RFC, 2026-11-25: "When we top up or redeem a gift card can
    // we have an automatic receipt please").
    if (giftCards.isNotEmpty) {
      bytes.addAll(_hr());
      for (final g in giftCards) {
        bytes.addAll(_text(tr('GIFT CARD {0}', [GiftCardBalance.masked(g.code)]), styles: const PosStyles(bold: true)));
        if (g.loadedMinor > 0) bytes.addAll(_row(tr('  Topped up'), _money(g.loadedMinor)));
        if (g.spentMinor > 0) bytes.addAll(_row(tr('  Spent'), _money(g.spentMinor)));
        if (g.balanceMinor != null) bytes.addAll(_row(tr('  Balance now'), _money(g.balanceMinor!)));
      }
    }

    if (footer != null) {
      bytes.addAll(_generator.feed(1));
      bytes.addAll(
        _text(footer, styles: const PosStyles(align: PosAlign.center)),
      );
    }

    if (!order.training) bytes.addAll(_receiptQr(receiptUrl));

    if (order.training) bytes.addAll(_trainingLine());

    // Teya card receipts carry Vesopa's name (the owner, 2026-12-11).
    if (payments.any((p) => (p.reference ?? '').startsWith(_teyaRef))) {
      bytes.addAll(_text(vesopaReceiptBrand, styles: const PosStyles(align: PosAlign.center)));
    }

    bytes.addAll(_finish());
    return bytes;
  }

  /// Teya references start like this (payments/teya_provider.dart).
  static const _teyaRef = 'teya:';

  /// A Teya card payment's details under its line: card, auth code, Teya's
  /// reference and Teya's own receipt wording, printed as Teya gave it.
  List<int> _teyaCardLines(String? reference) {
    if (reference == null || !reference.startsWith(_teyaRef)) return const [];
    final out = <int>[];
    final info = TeyaReceiptInfo.of(reference);
    out.addAll(_text(tr('   Card payment with Teya')));
    if (info != null) {
      final brand = (info.cardType ?? '').toUpperCase();
      if ((info.cardLast4 ?? '').isNotEmpty) {
        out.addAll(_text('   ${brand.isEmpty ? 'Card' : brand} **** ${info.cardLast4}'));
      }
      if ((info.authCode ?? '').isNotEmpty) out.addAll(_text(tr('   Auth code {0}', [info.authCode])));
    }
    out.addAll(_text(tr('   Ref {0}', [reference.substring(_teyaRef.length)])));
    if (info != null && info.lines.isNotEmpty) {
      out.addAll(_hr());
      for (final l in info.lines.take(40)) {
        out.addAll(_text(l));
      }
    }
    return out;
  }

  /// The same receipt, built from a settled receipt read back from the server.
  ///
  /// A second entry point rather than a conversion, because the two sources
  /// genuinely differ: a live order is drift rows on this terminal, a settled
  /// one is JSON from the back office and carries things the local row does not
  /// — the voucher, the service charge, the loyalty points, the clerk. Printing
  /// a reprint through the live path would silently drop all of them, and the
  /// customer would get a different receipt from the one they were given.
  List<int> receiptFromDetail(
    ReceiptDetail detail, {
    String? shopName,
    String? footer,
    Uint8List? logo,
    String? heading,
    String? receiptUrl,
  }) {
    final bytes = _begin();
    final summary = detail.summary;

    if (logo != null) bytes.addAll(logoBytes(logo));

    if (shopName != null && shopName.isNotEmpty) {
      bytes.addAll(_shopName(shopName));
    }

    if (heading != null && heading.isNotEmpty) {
      bytes.addAll(
        _text(
          heading,
          styles: const PosStyles(align: PosAlign.center, bold: true),
        ),
      );
    }

    if (summary.training) bytes.addAll(_trainingLine());

    bytes.addAll(_hr());
    bytes.addAll(
      _text(
        _time.format(summary.closedAt),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    if (summary.tableNumber != null) {
      bytes.addAll(
        _text(
          'Table ${summary.tableNumber}'
          '${summary.covers != null ? '  ·  ${summary.covers} covers' : ''}',
          styles: const PosStyles(align: PosAlign.center),
        ),
      );
    }
    if (summary.clerkName?.isNotEmpty ?? false) {
      bytes.addAll(
        _text(
          tr('Served by {0}', [summary.clerkName]),
          styles: const PosStyles(align: PosAlign.center),
        ),
      );
    }
    bytes.addAll(_hr());

    for (final line in detail.lines) {
      bytes.addAll(
        _rowText([
          _col(
            text: '${line.quantity.toStringAsFixed(0)}x ${line.name}',
            width: 8,
          ),
          _col(
            text: _money(line.lineTotalMinor),
            width: 4,
            styles: const PosStyles(align: PosAlign.right),
          ),
        ]),
      );
      if (line.note?.isNotEmpty ?? false) {
        bytes.addAll(_text('   * ${line.note}'));
      }
    }

    bytes.addAll(_hr());
    bytes.addAll(_row(tr('Subtotal'), _money(summary.grossMinor)));
    if (summary.discountMinor > 0) {
      bytes.addAll(_row(tr('Discount'), '-${_money(summary.discountMinor)}'));
    }
    if (summary.voucherMinor > 0) {
      bytes.addAll(
        _row(
          summary.voucherCode?.isNotEmpty ?? false
              ? tr('Voucher {0}', [summary.voucherCode])
              : tr('Voucher'),
          '-${_money(summary.voucherMinor)}',
        ),
      );
    }
    if (summary.serviceMinor > 0) {
      bytes.addAll(_row(tr('Service'), _money(summary.serviceMinor)));
    }
    bytes.addAll(_row(tr('VAT'), _money(summary.taxMinor)));
    bytes.addAll(
      _rowText([
        _col(
          text: tr('TOTAL'),
          width: 6,
          styles: const PosStyles(bold: true, height: PosTextSize.size2),
        ),
        _col(
          text: _money(summary.totalMinor),
          width: 6,
          styles: const PosStyles(
            align: PosAlign.right,
            bold: true,
            height: PosTextSize.size2,
          ),
        ),
      ]),
    );

    bytes.addAll(_hr());
    for (final tender in detail.tenders) {
      bytes.addAll(
        _row(tender.method.toUpperCase(), _money(tender.amountMinor)),
      );
      final tally = CashTally.decode(tender.cashBreakdown);
      if (tally.isNotEmpty) {
        bytes.addAll(_text('   ${tally.describe()}'));
      }
    }

    final paid = detail.tenders.fold<int>(0, (s, t) => s + t.amountMinor);
    final change = paid - summary.totalMinor;
    if (change > 0) {
      bytes.addAll(_row(tr('CHANGE'), _money(change)));
    }

    // Loyalty, when there is any. A member who cannot see their balance on the
    // receipt has to ask for it, which is the counter's time.
    if (summary.pointsEarned > 0 ||
        summary.pointsRedeemed > 0 ||
        summary.pointsBalance != null) {
      bytes.addAll(_hr());
      if (summary.customerName?.isNotEmpty ?? false) {
        bytes.addAll(_text(summary.customerName!));
      }
      if (summary.pointsEarned > 0) {
        bytes.addAll(_row(tr('Points earned'), '${summary.pointsEarned}'));
      }
      if (summary.pointsRedeemed > 0) {
        bytes.addAll(_row(tr('Points spent'), '${summary.pointsRedeemed}'));
      }
      if (summary.pointsBalance != null) {
        bytes.addAll(_row(tr('Points balance'), '${summary.pointsBalance}'));
      }
    }

    if (footer != null && footer.isNotEmpty) {
      bytes.addAll(_generator.feed(1));
      bytes.addAll(
        _text(footer, styles: const PosStyles(align: PosAlign.center)),
      );
    }

    if (!summary.training) bytes.addAll(_receiptQr(receiptUrl));

    if (summary.training) bytes.addAll(_trainingLine());

    bytes.addAll(_finish());
    return bytes;
  }

  /// A kitchen ticket. Deliberately plain and large: it is read across a
  /// counter, at speed, and never shows prices — the kitchen does not need
  /// them and they only add noise.
  /// [categoryOf] says which printing category a PLU belongs to, so the ticket
  /// prints in courses rather than in the order the customer said them —
  /// `--- BREAKFAST ---` and then the breakfasts. Null for every product, which
  /// is what a venue that has set no categories up passes, gives exactly the
  /// ticket that printed before categories existed. See
  /// `printing/print_categories.dart`.
  List<int> kitchenTicket({
    required Order order,
    required List<OrderLine> lines,
    required String station,
    String? headline,
    String? staffName,
    String? roomName,
    PrintCategory? Function(int pluId)? categoryOf,
  }) {
    final bytes = _begin();

    bytes.addAll(
      _text(
        station.toUpperCase(),
        styles: const PosStyles(
          align: PosAlign.center,
          height: PosTextSize.size2,
          width: PosTextSize.size2,
          bold: true,
        ),
      ),
    );

    // Why this ticket exists — a sale that has been paid for, or a table that
    // has just been saved. The kitchen works these two differently, and a
    // ticket that does not say which is a ticket somebody has to come and ask
    // about.
    if (headline != null && headline.isNotEmpty) {
      bytes.addAll(
        _text(
          headline.toUpperCase(),
          styles: const PosStyles(align: PosAlign.center, bold: true),
        ),
      );
    }

    if (order.tableNumber != null) {
      bytes.addAll(
        _text(
          tr('TABLE {0}', [order.tableNumber]),
          styles: const PosStyles(
            align: PosAlign.center,
            height: PosTextSize.size2,
            bold: true,
          ),
        ),
      );
    }

    // Which room that table is in.
    //
    // "Table 4" is not an address in a venue with a Main Floor and a Terrace —
    // both have a table 4, and the cost of the ambiguity is a chef handing a
    // plate to a runner who walks it to the wrong one. Printed under the number
    // rather than beside it, so the number keeps the whole width and stays the
    // thing read first from a metre away.
    //
    // Single height, not double: it qualifies the table, and a room name set as
    // loud as the table number competes with it.
    if (roomName != null && roomName.trim().isNotEmpty) {
      bytes.addAll(
        _text(
          roomName.trim().toUpperCase(),
          styles: const PosStyles(align: PosAlign.center, bold: true),
        ),
      );
    }

    bytes.addAll(
      _text(
        _time.format(DateTime.now()),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    bytes.addAll(_hr());

    // Grouped into the venue's own courses, which is the whole of the printer
    // categories feature. `groupForKitchen` already nests the modifiers, so
    // this loop reads one group at a time rather than the flat list.
    for (final group in groupForKitchen(lines, categoryOf ?? (_) => null)) {
      if (group.heading != null) {
        bytes.addAll(
          _text(
            kitchenHeading(group.heading!),
            styles: const PosStyles(align: PosAlign.center, bold: true),
          ),
        );
      }

      for (final entry in group.lines) {
        final line = entry.line;
        if (entry.isModifier) {
          // Under the dish, indented, and at normal height. Double-height for
          // "Rare" beside a double-height "Steak" is two things competing to be
          // read first on a ticket somebody is glancing at over a pass.
          bytes.addAll(
            _text('   > ${line.name}', styles: const PosStyles(bold: true)),
          );
        } else {
          bytes.addAll(
            _text(
              '${line.quantity.toStringAsFixed(0)}x  ${line.name}',
              styles: const PosStyles(
                height: PosTextSize.size2,
                bold: true,
              ),
            ),
          );
        }
        if (line.notes != null && line.notes!.isNotEmpty) {
          bytes.addAll(_text('   * ${line.notes}'));
        }
      }
    }

    if (order.notes != null && order.notes!.isNotEmpty) {
      bytes.addAll(_hr());
      bytes.addAll(_text(tr('NOTE: {0}', [order.notes])));
    }

    // Who rang it, so the kitchen has somebody to ask about a query rather
    // than having to work out which till the ticket came off.
    if (staffName != null && staffName.isNotEmpty) {
      bytes.addAll(_hr());
      bytes.addAll(_text(staffName));
    }

    bytes.addAll(_finish(kitchen: true));
    return bytes;
  }

  /// X or Z report.
  List<int> tillReport(TillReport report, {String? shopName}) {
    final bytes = _begin();
    final title = report.isZ ? tr('Z REPORT') : tr('X REPORT');

    if (shopName != null) {
      bytes.addAll(
        _text(
          shopName,
          styles: const PosStyles(align: PosAlign.center, bold: true),
        ),
      );
    }
    bytes.addAll(
      _text(
        report.isZ && report.zNumber != null ? '$title #${report.zNumber}' : title,
        styles: const PosStyles(
          align: PosAlign.center,
          height: PosTextSize.size2,
          width: PosTextSize.size2,
          bold: true,
        ),
      ),
    );

    // A count beside every amount, and a section per kind of thing — the shape
    // every Z report in the trade uses, because it is read by a manager
    // checking one figure against another rather than start to finish.
    //
    // `[n]` before the money is that trade convention: "Drink [55] 204.40".
    String tally(ReportTally t) =>
        '[${t.count}] ${_money(t.amountMinor)}';

    void section(String title) {
      bytes.addAll(_hr());
      bytes.addAll(_text(title, styles: const PosStyles(bold: true)));
    }

    void totalRow(ReportTally t) {
      bytes.addAll(
        _rowText([
          _col(text: tr('TOTAL'), width: 7, styles: const PosStyles(bold: true)),
          _col(
            text: tally(t),
            width: 5,
            styles: const PosStyles(align: PosAlign.right, bold: true),
          ),
        ]),
      );
    }

    bytes.addAll(_hr());
    if (report.terminalName != null && report.terminalName!.isNotEmpty) {
      bytes.addAll(_row(tr('Terminal'), report.terminalName!));
    }
    if (report.staffName != null && report.staffName!.isNotEmpty) {
      bytes.addAll(_row(tr('Employee'), report.staffName!));
    }
    bytes.addAll(_row(tr('Transactions'), '${report.orderCount}'));
    bytes.addAll(_row(tr('Covers'), '${report.covers}'));
    bytes.addAll(_row(tr('Average spend'), _money(report.averageSpendMinor)));
    if (report.covers > 0) {
      bytes.addAll(_row(tr('Average cover'), _money(report.averageCoverMinor)));
    }

    // The window this report covers, stated as two timestamps rather than as a
    // date. A manager checking it against the back office has to be able to
    // type the same period in, and "24/08/2026" is not a period.
    section(tr('PERIOD'));
    bytes.addAll(_row(tr('From'), _time.format(report.openedAt)));
    bytes.addAll(_row(tr('To'), _time.format(report.closedAt ?? DateTime.now())));

    section(tr('DEPARTMENT SALES'));
    for (final entry in report.byDepartment.entries) {
      bytes.addAll(_row(entry.key, tally(entry.value)));
    }
    totalRow(totalOf(report.byDepartment.values));

    section(tr('PAYMENT METHODS'));
    for (final entry in report.byMethod.entries) {
      bytes.addAll(_row(entry.key.toUpperCase(), tally(entry.value)));
    }
    totalRow(totalOf(report.byMethod.values));

    section(tr('DISCOUNTS'));
    totalRow(report.discounts);

    section(tr('REFUNDS'));
    totalRow(report.refunds);

    // Paid outs are the other way money leaves the drawer without a sale, and
    // they are the line a manager cashing up needs before the cash total adds
    // up. Printed only when there were some: most days there are none.
    if (report.expenses.count > 0) {
      section(tr('PAID OUT'));
      totalRow(report.expenses);
    }
    if (report.wastage.count > 0) {
      section(tr('WASTAGE'));
      bytes.addAll(_row(tr('Entries'), '[${report.wastage.count}]'));
      bytes.addAll(_text(tr('Costed on the back office Wastage Report')));
    }

    // The two lines a manager is actually looking for. Together, and with their
    // counts, because that is what makes them worth printing: a no-sale count
    // that has climbed is a question whatever the money says.
    section(tr('VOIDS & NO SALES'));
    bytes.addAll(_row(tr('Voids'), tally(report.voids)));
    bytes.addAll(_row(tr('No sales'), '[${report.noSales.count}]'));
    totalRow(report.voids);

    if (report.gratuityMinor > 0) {
      section(tr('GRATUITY'));
      bytes.addAll(_row(tr('Tips taken on card'), _money(report.gratuityMinor)));
      bytes.addAll(
        _text(
          tr('Not takings — owed to staff'),
          styles: const PosStyles(fontType: PosFontType.fontB),
        ),
      );
    }

    // Takings that were never cash, so nobody counts them as missing from the
    // drawer (2026-10-26).
    if (report.otherPayments.isNotEmpty) {
      section(tr('NOT IN THE DRAWER'));
      bytes.addAll(_row(tr('Card'), _money(report.cardMinor)));
      for (final e in report.otherPayments.entries) {
        bytes.addAll(_row('${_tenderName(e.key)} [${e.value.count}]', _money(e.value.amountMinor)));
      }
    }

    section(tr('VAT'));
    bytes.addAll(_row(tr('VAT in takings'), _money(report.taxMinor)));

    // What should be in the drawer, so the manager can count against it. The
    // reference report this was matched against has no such line; counting the
    // drawer against a figure the till worked out is the entire reason a Z is
    // taken at a counter, so it stays.
    section(tr('CASH DRAWER'));
    // Every movement of the drawer's day, so CASH EXPECTED is a sum anybody
    // can follow down the paper (2026-10-26).
    bytes.addAll(_row(tr('Float'), _money(report.openingFloatMinor)));
    bytes.addAll(_row(tr('+ Cash sales'), _money(report.cashSalesMinor)));
    // Paid in, paid out and cashback print every time, at 0.00 too, so the
    // sum down the paper is the same shape every day (Pontardawe, 2026-11-12).
    bytes.addAll(_row(tr('+ Paid in [{0}]', [report.paidIn.count]), _money(report.paidIn.amountMinor)));
    bytes.addAll(_row(tr('- Paid out [{0}]', [report.expenses.count]), _money(report.expenses.amountMinor)));
    if (report.cashRefundsMinor > 0) {
      bytes.addAll(_row(tr('- Cash refunds'), _money(report.cashRefundsMinor)));
    }
    bytes.addAll(_row(tr('- Cashback given'), _money(report.cashbackMinor)));
    bytes.addAll(
      _rowText([
        _col(
          text: tr('CASH EXPECTED'),
          width: 7,
          styles: const PosStyles(bold: true),
        ),
        _col(
          text: _money(report.expectedCashMinor),
          width: 5,
          styles: const PosStyles(align: PosAlign.right, bold: true),
        ),
      ]),
    );

    // What was actually counted, and by how much it missed.
    //
    // Only when somebody was asked. Null is "not counted", which is a different
    // fact from "counted, and the drawer was empty" — a Z printing
    // "SHORT £240.00" because the venue has the declaration switched off would
    // be worse than one that says nothing.
    //
    // The word first, then the money, because it is read across a counter at
    // the end of a long night: UP and SHORT are the two things anybody is
    // looking for, and a signed figure makes them work it out.
    final counted = report.declaredCashMinor;
    final difference = report.cashDifferenceMinor;
    if (counted != null && difference != null) {
      bytes.addAll(_row(tr('Counted'), _money(counted)));
      bytes.addAll(
        _rowText([
          _col(
            text: difference == 0
                ? tr('BALANCED')
                : difference > 0
                    ? tr('OVER')
                    : tr('SHORT'),
            width: 7,
            styles: const PosStyles(bold: true),
          ),
          _col(
            text: _money(difference.abs()),
            width: 5,
            styles: const PosStyles(align: PosAlign.right, bold: true),
          ),
        ]),
      );
    }

    if (report.isZ) {
      bytes.addAll(_generator.feed(1));
      bytes.addAll(
        _text(
          tr('*** ALL TOTALS HAVE BEEN RESET ***'),
          styles: const PosStyles(align: PosAlign.center, bold: true),
        ),
      );
    }

    bytes.addAll(_finish());
    return bytes;
  }

  /// The slip that goes with a card that has just been issued.
  ///
  /// WHY THIS IS WORTH PRINTING
  ///
  /// Issuing a card and *making* one are two different jobs done by two
  /// different people, usually not at the same moment. The till allocates the
  /// number and attaches it to a member; the plastic is encoded on whatever
  /// writer the venue already owns, at the back, later. This is what travels
  /// between the two — and it carries the track exactly as it must be encoded,
  /// sentinels and all, because reading a number down a phone or off a screen
  /// is where the digit gets dropped.
  ///
  /// The number is printed twice on purpose: once large enough to read across a
  /// counter, and once as a barcode. A venue that has a scanner can then attach
  /// the same number to a wallet pass or check a card against the slip without
  /// typing anything.
  List<int> cardSlip({
    required String kindLabel,
    required String cardNumber,
    required String track,
    String? holder,
    String? shopName,
    String? issuedBy,
    DateTime? at,
  }) {
    final bytes = _begin();

    if (shopName != null && shopName.trim().isNotEmpty) {
      bytes.addAll(_shopName(shopName));
    }
    bytes.addAll(
      _text(
        tr('{0} CARD', [kindLabel]),
        styles: const PosStyles(align: PosAlign.center, bold: true),
      ),
    );
    bytes.addAll(_hr());

    if (holder != null && holder.trim().isNotEmpty) {
      bytes.addAll(
        _text(
          holder.trim(),
          styles: const PosStyles(align: PosAlign.center, bold: true),
        ),
      );
      bytes.addAll(_generator.feed(1));
    }

    // Big enough to read at arm's length, because this is the figure somebody
    // types into an encoder.
    bytes.addAll(
      _text(
        cardNumber,
        styles: const PosStyles(
          align: PosAlign.center,
          height: PosTextSize.size2,
          width: PosTextSize.size2,
          bold: true,
        ),
      ),
    );
    bytes.addAll(_generator.feed(1));

    bytes.addAll(
      _text(
        tr('ENCODE ON TRACK 2 AS'),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    bytes.addAll(
      _text(track, styles: const PosStyles(align: PosAlign.center, bold: true)),
    );
    bytes.addAll(
      _text(
        tr('including the ; and ?'),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );

    // The same number a scanner can read, so it can be checked or attached to a
    // wallet pass without anybody typing it. Bare — no sentinels — because those
    // belong to the stripe reader and a barcode carrying them would not match.
    bytes.addAll(_generator.feed(1));
    try {
      bytes.addAll(
        _generator.barcode(Barcode.code128(cardNumber.split(''))),
      );
    } catch (_) {
      // A profile or a printer that will not take this symbology. The number is
      // already on the slip twice in human-readable form, so a missing barcode
      // costs a convenience and not the job.
    }

    bytes.addAll(_hr());
    if (issuedBy != null && issuedBy.trim().isNotEmpty) {
      bytes.addAll(_row(tr('Issued by'), issuedBy.trim()));
    }
    bytes.addAll(_row(tr('Issued'), _time.format(at ?? DateTime.now())));

    bytes.addAll(_finish());
    return bytes;
  }

  /// A refund receipt (2026-12-14): Teya's certification asks for a receipt
  /// printed from the till after a refund, saying whether it went through.
  /// The venue's name, REFUND, the items given back, the amount, how it went
  /// back (for a card: the provider's refund reference), the outcome, why,
  /// who and when.
  List<int> refundSlip({
    String? shopName,
    required List<({String name, num quantity, int? minor})> lines,
    required int totalMinor,
    required String method,
    required String outcome,
    String? reference,
    String? receiptRef,
    String? reason,
    String? staff,
    String? tillName,
    DateTime? at,
  }) {
    final bytes = _begin();
    if (shopName != null && shopName.trim().isNotEmpty) {
      bytes.addAll(_shopName(shopName));
    }
    bytes.addAll(_text(tr('REFUND'), styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(_hr());
    for (final l in lines) {
      final q = l.quantity == l.quantity.roundToDouble() ? '${l.quantity.round()}' : '${l.quantity}';
      bytes.addAll(_row('$q ${l.name}', l.minor == null ? '' : _money(l.minor!)));
    }
    bytes.addAll(_hr());
    bytes.addAll(_text(tr('REFUNDED  {0}', [_money(totalMinor)]),
        styles: const PosStyles(align: PosAlign.right, bold: true)));
    bytes.addAll(_row(tr('Back to'), method));
    if (reference != null && reference.trim().isNotEmpty) {
      bytes.addAll(_text(tr('Refund ref {0}', [reference])));
    }
    bytes.addAll(_generator.feed(1));
    bytes.addAll(_text(outcome, styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(_hr());
    if (receiptRef != null && receiptRef.trim().isNotEmpty) bytes.addAll(_text(tr('For receipt {0}', [receiptRef])));
    if (reason != null && reason.trim().isNotEmpty) bytes.addAll(_row(tr('Reason'), reason.trim()));
    if (staff != null && staff.trim().isNotEmpty) bytes.addAll(_row(tr('By'), staff.trim()));
    if (tillName != null && tillName.trim().isNotEmpty) bytes.addAll(_row(tr('Till'), tillName.trim()));
    bytes.addAll(_row(tr('When'), _time.format(at ?? DateTime.now())));
    bytes.addAll(_finish());
    return bytes;
  }

  /// A staff drink slip (2026-10-30, data/staff_drinks.dart): bought for a
  /// member of staff, kept by them, and scanned or typed at the till when they
  /// have the drink. The drink and the code are the biggest things on it, and
  /// the code is printed as a barcode too.
  List<int> staffDrinkSlip({
    required String productName,
    required String code,
    required String printedCode,
    String? shopName,
    String? soldBy,
    String? terminal,
    int? number,
    int? of,
    DateTime? at,
  }) {
    final bytes = _begin();
    if (shopName != null && shopName.trim().isNotEmpty) {
      bytes.addAll(_shopName(shopName));
    }
    bytes.addAll(_text(tr('STAFF DRINK'), styles: const PosStyles(align: PosAlign.center, bold: true)));
    if (number != null && of != null && of > 1) {
      bytes.addAll(_text(tr('{0} of {1}', [number, of]), styles: const PosStyles(align: PosAlign.center)));
    }
    bytes.addAll(_hr());
    bytes.addAll(_text(
      productName,
      styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2, width: PosTextSize.size2),
    ));
    bytes.addAll(_generator.feed(1));
    try {
      // {B picks Code 128 set B, which Epson-style printers need before the data.
      bytes.addAll(_generator.barcode(Barcode.code128('{B$code'.split(''))));
    } catch (_) {
      // A printer that will not take the barcode: the code is printed below
      // and can be typed in.
    }
    bytes.addAll(_text(
      printedCode,
      styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2, width: PosTextSize.size2),
    ));
    bytes.addAll(_generator.feed(1));
    // A QR code too (2026-11-07): most bar scanners read one more readily than
    // a barcode, and a phone camera reads it as well.
    try {
      bytes.addAll(_generator.qrcode(code, size: QRSize.size6, align: PosAlign.center));
      bytes.addAll(_generator.feed(1));
    } catch (_) {
      // A printer without QR: the barcode and the printed code remain.
    }
    bytes.addAll(_text(tr('Scan or type this code at the'), styles: const PosStyles(align: PosAlign.center)));
    bytes.addAll(_text(tr('till to have your drink.'), styles: const PosStyles(align: PosAlign.center)));
    bytes.addAll(_text(tr('It can be used once.'), styles: const PosStyles(align: PosAlign.center, bold: true)));
    bytes.addAll(_hr());
    if (soldBy != null && soldBy.trim().isNotEmpty) bytes.addAll(_row(tr('Sold by'), soldBy.trim()));
    if (terminal != null && terminal.trim().isNotEmpty) bytes.addAll(_row(tr('Till'), terminal.trim()));
    bytes.addAll(_row(tr('Bought'), _time.format(at ?? DateTime.now())));
    bytes.addAll(_finish());
    return bytes;
  }

  /// The slip that prints when an expired gym card is swiped.
  ///
  /// "If the gym membership card has expired, can we get an automated slip
  /// printed to say who has expired and when."
  ///
  /// WHY A PIECE OF PAPER AND NOT A MESSAGE ON A SCREEN
  ///
  /// Because nobody is looking at the screen. The gym till is unmanned: the
  /// member sees the greeting, and then it clears itself, and there is no
  /// member of staff standing there to have seen anything at all. A slip is the
  /// one thing that is still there an hour later when somebody walks past the
  /// printer -- and it is what gets picked up, put on a desk, and acted on.
  ///
  /// So it is written for the member of staff who finds it rather than for the
  /// member who has already walked in: the name is the largest thing on it, the
  /// date it expired is next, and how long ago that was is spelled out in days
  /// so nobody has to do the arithmetic against the date at the top.
  List<int> gymExpirySlip({
    required String memberName,
    String? memberNumber,
    String? cardNumber,
    String? expiredOn,
    int? daysAgo,
    bool refused = false,
    String? shopName,
    DateTime? at,
  }) {
    final bytes = _begin();

    if (shopName != null && shopName.trim().isNotEmpty) {
      bytes.addAll(_shopName(shopName));
    }
    bytes.addAll(
      _text(
        tr('GYM MEMBERSHIP EXPIRED'),
        styles: const PosStyles(align: PosAlign.center, bold: true),
      ),
    );
    bytes.addAll(_hr());

    // The name, at arm's length. This slip is found on a printer rather than
    // handed to anybody, so the first question it has to answer from across a
    // room is who.
    bytes.addAll(
      _text(
        memberName.trim().isEmpty ? tr('Unknown member') : memberName.trim(),
        styles: const PosStyles(
          align: PosAlign.center,
          height: PosTextSize.size2,
          width: PosTextSize.size2,
          bold: true,
        ),
      ),
    );
    if (memberNumber != null && memberNumber.trim().isNotEmpty) {
      bytes.addAll(
        _text(
          tr('Member {0}', [memberNumber]),
          styles: const PosStyles(align: PosAlign.center),
        ),
      );
    }
    bytes.addAll(_generator.feed(1));

    if (expiredOn != null && expiredOn.trim().isNotEmpty) {
      bytes.addAll(_row(tr('Expired on'), expiredOn.trim()));
    }
    if (daysAgo != null && daysAgo > 0) {
      bytes.addAll(_row(tr('That was'), '$daysAgo day${daysAgo == 1 ? '' : 's'} ago'));
    }
    if (cardNumber != null && cardNumber.trim().isNotEmpty) {
      bytes.addAll(_row(tr('Card'), cardNumber.trim()));
    }
    bytes.addAll(_row(tr('Swiped at'), _time.format(at ?? DateTime.now())));

    bytes.addAll(_hr());
    // What actually happened, said plainly. A slip that did not distinguish
    // "they are inside" from "they were turned away" would leave whoever picks
    // it up unable to tell whether anything needs doing right now.
    bytes.addAll(
      _text(
        refused
            ? tr('THE CARD WAS REFUSED. The member was not signed in.')
            : tr('The member was signed in. The visit is recorded and flagged.'),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    bytes.addAll(_generator.feed(1));
    bytes.addAll(
      _text(
        tr('Renew the membership in the back office, or at a manned till.'),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );

    bytes.addAll(_finish());
    return bytes;
  }

  /// A stock sheet: a count sheet to fill in by hand, or a stock document
  /// the till has just completed (2026-09-27). Laid out by shelf -- the same
  /// department and sub-department headings the count is taken under -- with
  /// the product on the left and its figure (or a blank to write on) right.
  List<int> stockSheet({
    required String title,
    String? subtitle,
    required List<({String heading, List<({String label, String value})> rows})> sections,
    List<String> footer = const [],
    String? shopName,
    DateTime? at,
  }) {
    final bytes = _begin();
    if (shopName != null && shopName.trim().isNotEmpty) {
      bytes.addAll(_shopName(shopName));
    }
    bytes.addAll(_text(title.toUpperCase(), styles: const PosStyles(align: PosAlign.center, bold: true)));
    if (subtitle != null && subtitle.trim().isNotEmpty) {
      bytes.addAll(_text(subtitle.trim(), styles: const PosStyles(align: PosAlign.center)));
    }
    bytes.addAll(_text(_time.format(at ?? DateTime.now()), styles: const PosStyles(align: PosAlign.center)));
    for (final section in sections) {
      bytes.addAll(_hr());
      bytes.addAll(_text(section.heading, styles: const PosStyles(bold: true)));
      for (final r in section.rows) {
        bytes.addAll(_row(r.label, r.value));
      }
    }
    bytes.addAll(_hr());
    for (final line in footer) {
      bytes.addAll(_text(line));
    }
    bytes.addAll(_finish());
    return bytes;
  }

  /// Opens the cash drawer (the "No Sale" key). The drawer is a solenoid wired
  /// into a printer's RJ11 socket, so this is a printer command with nothing to
  /// print.
  List<int> openDrawer() => _generator.drawer(
        pin: _finishing.openDrawerPin == 1 ? PosDrawer.pin5 : PosDrawer.pin2,
      );

  /// A slip proving a printer is set up and reachable.
  ///
  /// Prints how it is connected and how wide its roll is, because those are the
  /// two things that are wrong when a printer works but its output does not:
  /// paper coming out of the machine nobody expected, or an 80mm layout with
  /// the price column off the edge of a 58mm roll. The ruler line makes the
  /// second visible at a glance — if it wraps, the width is wrong.
  List<int> testSlip(PrinterConfig printer) {
    final bytes = _begin();

    bytes.addAll(
      _text(
        tr('TEST PRINT'),
        styles: const PosStyles(
          align: PosAlign.center,
          height: PosTextSize.size2,
          width: PosTextSize.size2,
          bold: true,
        ),
      ),
    );
    bytes.addAll(_hr());
    bytes.addAll(_row(tr('Printer'), printer.name));
    bytes.addAll(_row(tr('Connection'), printer.kind.label));
    bytes.addAll(_row(tr('Reached at'), printer.connectionSummary));
    bytes.addAll(
      _row(tr('Spooler'), printer.isDirect ? 'Bypassed' : 'Windows queue'),
    );
    bytes.addAll(_row(tr('Roll'), printer.paperWidthMm == 72 ? '80mm, $columns per line' : '${printer.paperWidthMm}mm'));
    bytes.addAll(_row(tr('Printed'), _time.format(DateTime.now())));
    bytes.addAll(_hr());

    // The pound sign, checked on paper rather than on screen. It depends on the
    // printer being on the right character set, which is a property of the
    // printer and not of the till — so it is only ever really answered by
    // printing one.
    bytes.addAll(_row(tr('Character set'), escPosCodePageName(codePage)));
    bytes.addAll(_row(tr('Currency'), _money(123456)));
    bytes.addAll(
      _text(
        tr('The amount above must show a £ sign.'),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    bytes.addAll(_poundSampler());

    bytes.addAll(_hr());
    bytes.addAll(
      _text(
        tr('The line below should fit on one line.'),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    // Exactly one full line for this roll: if it wraps, the printer is loaded
    // with narrower paper than it has been set up for.
    bytes.addAll(_text(('1234567890' * 5).substring(0, columns)));

    // How this printer finishes a document, and the line that proves the
    // whole slip arrived. A printer that drops data loses the END of a job
    // first -- the Z report that was only its heading -- so a slip that shows
    // this line and was cut has been sent in full.
    bytes.addAll(_hr());
    bytes.addAll(_row(tr('Print mode'), printer.options.custom ? 'Custom' : 'Standard'));
    bytes.addAll(_row(tr('Cut'), _finishing.cut.label));
    bytes.addAll(_row(tr('Feed before cut'), '${_finishing.feedLines} lines'));
    bytes.addAll(_row(tr('Sending'), _finishing.gentle ? 'Gently' : 'Normal'));
    bytes.addAll(_hr());
    bytes.addAll(
      _text(
        tr('*** END OF TEST ***'),
        styles: const PosStyles(align: PosAlign.center, bold: true),
      ),
    );
    bytes.addAll(
      _text(
        _finishing.cut == CutStyle.none
            ? tr('You can read this line: the whole slip arrived.')
            : tr('You can read this line and the paper cut: all is well.'),
        styles: const PosStyles(align: PosAlign.center),
      ),
    );
    bytes.addAll(_finish());
    return bytes;
  }

  /// Every setting on offer, each drawing its own pound, on one slip.
  ///
  /// The old slip printed a pound in the setting already chosen and said "if
  /// this is wrong, change the setting and print another one" — which is a loop
  /// a venue runs four times, over the phone, mid-service. This prints all of
  /// them at once, labelled, so the answer is read off the paper in one press:
  /// whichever line shows a £ names the setting to pick.
  ///
  /// Each line switches the printer, draws the sample and switches it back, so
  /// the sampler cannot leave the printer somewhere the rest of the slip did
  /// not ask for.
  List<int> _poundSampler() {
    final bytes = <int>[];

    bytes.addAll(_hr());
    bytes.addAll(
      _text(
        tr('If it does not, find the £ below and set Character set to that line\'s name.'),
        styles: const PosStyles(
          align: PosAlign.center,
          fontType: PosFontType.fontB,
        ),
      ),
    );

    for (final page in escPosCodePages.keys) {
      // Left column is the setting's name as it appears in the till's own
      // dropdown, so there is nothing to translate between paper and screen.
      final label = page == escPosGbp ? tr('Always draws £') : page;

      if (page == escPosGbp) {
        // ESC R 3 — the UK international set, in which 0x23 is a pound.
        bytes.addAll(const [0x1B, 0x52, 3]);
        bytes.addAll(_rowText([
          PosColumn(text: label, width: 7),
          PosColumn(
            text: '#12.34',
            width: 5,
            styles: const PosStyles(align: PosAlign.right),
          ),
        ]));
        // ESC R 0 — back to the USA set, so a "#" printed later is a "#".
        bytes.addAll(const [0x1B, 0x52, 0]);
        continue;
      }

      // A code page that the profile cannot resolve must not take the slip
      // down with it — that failure is the one this whole sampler is for.
      try {
        bytes.addAll(_generator.setGlobalCodeTable(page));
      } catch (_) {
        continue;
      }
      bytes.addAll(_rowText([
        PosColumn(text: label, width: 7),
        PosColumn(
          text: '£12.34',
          width: 5,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]));
    }

    // Whatever the loop last selected, put the printer back where this
    // builder's own documents expect it.
    bytes.addAll(_selectPage(usesUkAscii ? _codePage : codePage));
    if (usesUkAscii) bytes.addAll(const [0x1B, 0x52, 3]);

    return bytes;
  }

  /// A dividing line exactly as wide as the roll prints.
  List<int> _hr() => _generator.text('-' * columns);

  /// Columns as plain text, padded to the roll's characters a line.
  ///
  /// The library's row() places each column at an absolute dot position worked
  /// out for the nominal paper width. On a printer with wider margins than that
  /// a right-hand value lands past the edge: it wraps to the next line or is
  /// printed straight after the label (Pontardawe RFC's Z report, 2026-10-20).
  /// Plain text cannot overflow: each column gets its share of [columns]
  /// characters (out of 12, like PosColumn), longer text word-wraps inside its
  /// own column, and the lines are put side by side.
  List<int> _rowText(List<PosColumn> cols) {
    final big = cols.any((c) => c.styles.width == PosTextSize.size2);
    final total = big ? columns ~/ 2 : columns;
    final shares = <int>[];
    var used = 0;
    for (var i = 0; i < cols.length; i++) {
      final w = i == cols.length - 1 ? total - used : (total * cols[i].width / 12).floor();
      shares.add(w < 1 ? 1 : w);
      used += shares.last;
    }
    // A space between columns, taken from the left one.
    final wrapped = <List<String>>[];
    for (var i = 0; i < cols.length; i++) {
      final room = i < cols.length - 1 ? (shares[i] - 1).clamp(1, 999) : shares[i];
      wrapped.add(_wrap(cols[i].text, room));
    }
    final height = wrapped.fold<int>(1, (m, l) => l.length > m ? l.length : m);
    final bold = cols.any((c) => c.styles.bold);
    final out = <int>[];
    for (final text in _lines(cols, shares, wrapped, height)) {
      out.addAll(_generator.text(
        text,
        styles: PosStyles(
          bold: bold,
          width: big ? PosTextSize.size2 : PosTextSize.size1,
          height: big ? PosTextSize.size2 : PosTextSize.size1,
        ),
      ));
    }
    return out;
  }

  /// The label/value rows as the text lines they print, for tests.
  @visibleForTesting
  List<String> debugRowLines(List<List<String>> pairs) => [
        for (final p in pairs)
          ..._layout([
            _col(text: p[0], width: 7),
            _col(text: p[1], width: 5, styles: const PosStyles(align: PosAlign.right)),
          ]),
      ];

  List<String> _layout(List<PosColumn> cols) {
    final big = cols.any((c) => c.styles.width == PosTextSize.size2);
    final total = big ? columns ~/ 2 : columns;
    final shares = <int>[];
    var used = 0;
    for (var i = 0; i < cols.length; i++) {
      final w = i == cols.length - 1 ? total - used : (total * cols[i].width / 12).floor();
      shares.add(w < 1 ? 1 : w);
      used += shares.last;
    }
    final wrapped = <List<String>>[];
    for (var i = 0; i < cols.length; i++) {
      final room = i < cols.length - 1 ? (shares[i] - 1).clamp(1, 999) : shares[i];
      wrapped.add(_wrap(cols[i].text, room));
    }
    final height = wrapped.fold<int>(1, (m, l) => l.length > m ? l.length : m);
    return _lines(cols, shares, wrapped, height).toList();
  }

  Iterable<String> _lines(List<PosColumn> cols, List<int> shares, List<List<String>> wrapped, int height) sync* {
    for (var line = 0; line < height; line++) {
      final b = StringBuffer();
      for (var i = 0; i < cols.length; i++) {
        final text = line < wrapped[i].length ? wrapped[i][line] : '';
        final width = shares[i];
        final room = i < cols.length - 1 ? width - 1 : width;
        final cell = switch (cols[i].styles.align) {
          PosAlign.right => text.padLeft(room),
          PosAlign.center => text.padLeft(room - ((room - text.length) ~/ 2)).padRight(room),
          _ => text.padRight(room),
        };
        b.write(cell);
        if (i < cols.length - 1) b.write(' ');
      }
      yield b.toString().trimRight();
    }
  }

  /// Word-wrap [text] into lines of at most [width] characters.
  static List<String> _wrap(String text, int width) {
    final t = text.trim();
    if (t.length <= width) return [t];
    final lines = <String>[];
    var current = '';
    for (final word in t.split(RegExp(r'\s+'))) {
      var w = word;
      while (w.length > width) {
        if (current.isNotEmpty) {
          lines.add(current);
          current = '';
        }
        lines.add(w.substring(0, width));
        w = w.substring(width);
      }
      if (current.isEmpty) {
        current = w;
      } else if (current.length + 1 + w.length <= width) {
        current = '$current $w';
      } else {
        lines.add(current);
        current = w;
      }
    }
    if (current.isNotEmpty) lines.add(current);
    return lines;
  }

  List<int> _row(String label, String value) => _rowText([
        _col(text: label, width: 7),
        _col(
          text: value,
          width: 5,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);
}

/// A payment method as a person reads it on the Z.
String _tenderName(String method) => switch (method) {
      'giftcard' => tr('Gift cards'),
      'points' => tr('Loyalty points'),
      'voucher' => tr('Vouchers'),
      'deposit' => tr('Deposits'),
      'account' => tr('On account'),
      _ => method.isEmpty ? tr('Other') : '${method[0].toUpperCase()}${method.substring(1)}',
    };

/// A gift card a bill topped up or spent, for the receipt.
class GiftCardBalance {
  const GiftCardBalance({
    required this.code,
    this.loadedMinor = 0,
    this.spentMinor = 0,
    this.balanceMinor,
  });

  final String code;
  final int loadedMinor;
  final int spentMinor;

  /// What the card holds after this bill; null when it could not be read.
  final int? balanceMinor;

  /// The card's number as a receipt shows it: the last four only, so a
  /// receipt left on a table cannot be used to spend the card.
  static String masked(String code) {
    final c = code.trim();
    return c.length <= 4 ? c : '****${c.substring(c.length - 4)}';
  }
}
