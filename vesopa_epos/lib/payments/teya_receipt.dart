import 'dart:io';
import 'dart:typed_data';
import 'package:vesopa_epos/l10n/tr.dart';


/// A receipt printed on the Teya card machine's own printer through Teya's
/// SDK app (printCustomTemplate, docs.teya.com/epos-sdk/poslink/windows/print-receipts).
///
/// Branded for the venue first (logo, name, address, VAT and company numbers,
/// its own footer) and then "Powered by Vesopa EPOS", the owner's rule for
/// every receipt (2026-12-11). Teya's own card text is printed verbatim.
///
/// Teya's limits: at most 150 rows and 250 KB in all; an image at most
/// 200 KB, best 384 px wide; text never empty.
class TeyaReceiptVenue {
  const TeyaReceiptVenue({
    required this.name,
    this.addressLines = const [],
    this.phone = '',
    this.vatNumber = '',
    this.companyNumber = '',
    this.footer = '',
    this.logoPath,
  });
  final String name;
  final List<String> addressLines;
  final String phone;
  final String vatNumber;
  final String companyNumber;
  final String footer;

  /// A PNG or JPEG on this till's disk, under 200 KB.
  final String? logoPath;
}

class TeyaReceiptLine {
  const TeyaReceiptLine(this.name, this.quantity, this.totalMinor);
  final String name;
  final num quantity;
  final int totalMinor;
}

/// Card details of a Teya payment this till took, kept until the receipt is
/// printed (the Payments table holds only the reference).
class TeyaReceiptInfo {
  const TeyaReceiptInfo({
    this.cardType,
    this.cardLast4,
    this.authCode,
    this.terminalId,
    this.terminalName,
    this.gatewayPaymentId,
    this.lines = const [],
  });
  final String? cardType;
  final String? cardLast4;
  final String? authCode;
  final String? terminalId;
  final String? terminalName;
  final String? gatewayPaymentId;

  /// Teya's own receipt text (metadata.receiptText), printed verbatim.
  final List<String> lines;

  static final _byRef = <String, TeyaReceiptInfo>{};
  static void remember(String reference, TeyaReceiptInfo info) {
    _byRef[reference] = info;
    if (_byRef.length > 50) _byRef.remove(_byRef.keys.first);
  }

  static TeyaReceiptInfo? of(String? reference) =>
      reference == null ? null : _byRef[reference];
}

/// Teya's receipt text in whatever shape it comes: a string with line breaks,
/// or a list of lines.
List<String> teyaReceiptLines(Object? text) {
  if (text is List) return text.map((e) => '$e').toList();
  if (text is String && text.trim().isNotEmpty) {
    return text.replaceAll('\r\n', '\n').split('\n');
  }
  return const [];
}

const vesopaReceiptBrand = 'Powered by Vesopa EPOS';
const vesopaReceiptCompany = 'Vesopa EPOS Ltd';

String _money(int minor) {
  final neg = minor < 0;
  final v = minor.abs();
  return '${neg ? '-' : ''}£${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
}

// Teya's JSON (docs.teya.com/epos-sdk/poslink/windows/print-receipts): a row
// names its kind in `rowType` (item, items, spacer, divider, table) and an
// element in `elementType` (text, image, qrCode). Table cells are plain Text
// objects with no `elementType`: {"text", "bold", "align"}.

/// A Text object as Teya's table cells take it.
Map<String, dynamic> _plain(String text, {bool bold = false, String align = 'LEFT'}) => {
  'text': text.trim().isEmpty ? '-' : text,
  if (bold) 'bold': true,
  'align': align,
};

/// A text element for an item or items row.
Map<String, dynamic> _text(String text, {bool bold = false, String align = 'LEFT'}) =>
    {'elementType': 'text', ..._plain(text, bold: bold, align: align)};

Map<String, dynamic> _item(Map<String, dynamic> element) => {'rowType': 'item', 'item': element};
Map<String, dynamic> _pair(String left, String right, {bool bold = false}) => {
  'rowType': 'items',
  'items': [_text(left, bold: bold), _text(right, bold: bold, align: 'RIGHT')],
};
const Map<String, dynamic> _divider = {'rowType': 'divider'};
const Map<String, dynamic> _spacer = {'rowType': 'spacer'};

/// The rows for one receipt. [lines] empty prints a short card-only receipt
/// (a test, or a refund). [heading] is e.g. "CUSTOMER RECEIPT" or "REFUND".
List<Map<String, dynamic>> teyaReceiptRows({
  required TeyaReceiptVenue venue,
  required String heading,
  required DateTime at,
  List<TeyaReceiptLine> lines = const [],
  int? subtotalMinor,
  int? vatMinor,
  required int totalMinor,
  int tipMinor = 0,
  TeyaReceiptInfo? card,
  String? reference,
  String? outcome,
  String? clerk,
  String? tillName,
}) {
  final rows = <Map<String, dynamic>>[];
  if (venue.logoPath != null) {
    rows.add(_item({'elementType': 'image', 'imageFullPath': venue.logoPath, 'align': 'CENTER'}));
  }
  rows.add(_item(_text(venue.name, bold: true, align: 'CENTER')));
  for (final a in venue.addressLines) {
    if (a.trim().isNotEmpty) rows.add(_item(_text(a, align: 'CENTER')));
  }
  if (venue.phone.trim().isNotEmpty) rows.add(_item(_text(tr('Tel {0}', [venue.phone]), align: 'CENTER')));
  if (venue.vatNumber.trim().isNotEmpty) rows.add(_item(_text(tr('VAT No. {0}', [venue.vatNumber]), align: 'CENTER')));
  if (venue.companyNumber.trim().isNotEmpty) {
    rows.add(_item(_text(tr('Company No. {0}', [venue.companyNumber]), align: 'CENTER')));
  }
  rows.add(_spacer);
  rows.add(_item(_text(heading, bold: true, align: 'CENTER')));
  final d = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  rows.add(_item(_text(
    '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}'
    '${tillName == null || tillName.isEmpty ? '' : ' · $tillName'}',
    align: 'CENTER',
  )));
  if (clerk != null && clerk.isNotEmpty) rows.add(_item(_text(tr('Served by {0}', [clerk]), align: 'CENTER')));
  rows.add(_divider);

  if (lines.isNotEmpty) {
    // Room for the card part and the footer below: Teya prints 150 rows at most.
    final shown = lines.length > 90 ? lines.sublist(0, 90) : lines;
    rows.add({
      'rowType': 'table',
      'headerCells': [
        {'element': _plain(tr('Item'), bold: true), 'weight': 6.0},
        {'element': _plain(tr('Qty'), bold: true, align: 'RIGHT'), 'weight': 1.0},
        {'element': _plain(tr('Total'), bold: true, align: 'RIGHT'), 'weight': 2.0},
      ],
      'rows': [
        for (final l in shown)
          {
            'cells': [
              _plain(l.name),
              _plain(l.quantity == l.quantity.roundToDouble() ? '${l.quantity.round()}' : '${l.quantity}', align: 'RIGHT'),
              _plain(_money(l.totalMinor), align: 'RIGHT'),
            ],
          },
      ],
    });
    if (shown.length < lines.length) {
      rows.add(_item(_text(tr('+ {0} more items', [lines.length - shown.length]))));
    }
    rows.add(_divider);
    if (subtotalMinor != null) rows.add(_pair('Subtotal', _money(subtotalMinor)));
    if (vatMinor != null) rows.add(_pair('VAT', _money(vatMinor)));
  }
  if (tipMinor > 0) {
    rows.add(_pair('Amount', _money(totalMinor - tipMinor)));
    rows.add(_pair('Tip', _money(tipMinor)));
  }
  rows.add(_pair('TOTAL', _money(totalMinor), bold: true));
  rows.add(_divider);

  rows.add(_item(_text(tr('Card payment · Teya'), bold: true)));
  if (card != null) {
    final brand = (card.cardType ?? '').toUpperCase();
    if (brand.isNotEmpty || (card.cardLast4 ?? '').isNotEmpty) {
      rows.add(_pair(brand.isEmpty ? 'Card' : brand, '**** ${card.cardLast4 ?? ''}'.trim()));
    }
    if ((card.authCode ?? '').isNotEmpty) rows.add(_pair('Auth code', card.authCode!));
    if ((card.terminalName ?? '').isNotEmpty) rows.add(_pair('Card machine', card.terminalName!));
  }
  if (reference != null && reference.isNotEmpty) rows.add(_pair('Ref', reference));
  if (outcome != null && outcome.isNotEmpty) rows.add(_item(_text(outcome, bold: true, align: 'CENTER')));
  final teyaText = card?.lines ?? const <String>[];
  if (teyaText.isNotEmpty) {
    rows.add(_spacer);
    // Teya's own card wording, as it gave it.
    for (final t in teyaText.take(30)) {
      if (t.trim().isNotEmpty) rows.add(_item(_text(t)));
    }
  }
  rows.add(_divider);
  if (venue.footer.trim().isNotEmpty) rows.add(_item(_text(venue.footer, align: 'CENTER')));
  rows.add(_item(_text(tr('Thank you'), bold: true, align: 'CENTER')));
  rows.add(_spacer);
  rows.add(_item(_text(vesopaReceiptBrand, align: 'CENTER')));
  rows.add(_item(_text(tr('{0} · vesopaepos.com', [vesopaReceiptCompany]), align: 'CENTER')));
  return rows.length > 150 ? rows.sublist(0, 150) : rows;
}

/// Put the venue's logo where Teya's app can read it: a file under 200 KB.
/// Null when there is no logo or it is too big (the receipt prints without).
Future<String?> teyaLogoFile(Uint8List? bytes) async {
  if (bytes == null || bytes.isEmpty || bytes.length > 200 * 1024) return null;
  final isPng = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
  final isJpg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
  if (!isPng && !isJpg) return null;
  final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}vesopa_teya_logo.${isPng ? 'png' : 'jpg'}');
  await f.writeAsBytes(bytes, flush: true);
  return f.path;
}
