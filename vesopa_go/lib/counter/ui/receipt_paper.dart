/// A sale's receipt as the Windows till and the back office have it: the back
/// office's own PDF (vesopa_server/src/receipt_pdf.js), turned into a picture
/// and shown on white paper (owner, 2026-12-25: the receipt is to be the same
/// everywhere). Every place Go shows a receipt shows this.
///
/// While it is fetched, and wherever it cannot be had (the demo, no
/// connection, a sale that has not been sent yet), ReceiptView's own drawing of
/// it stands in, laid out the same way.
library;

import 'dart:async';
import 'dart:convert' show latin1;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/connection.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/journal.dart';
import '../data/receipts.dart';
import 'receipt_bits.dart';
import 'receipt_view.dart';

/// Turning a PDF's page into a picture, by the device's own PDF reader.
class PdfPictures {
  const PdfPictures();
  static Future<bool>? _can;

  /// Whether this device can. A widget test, and a platform without the
  /// plugin, cannot: that is an answer, never an error.
  Future<bool> can() => _can ??= () async {
        try {
          return (await Printing.info()).canRaster;
        } catch (_) {
          return false;
        }
      }();

  /// The first page at [dpi]; null when it could not be read. The plugin says
  /// nothing at all when it fails to start, so it is not waited for for ever.
  Future<PdfRaster?> page(Uint8List pdf, double dpi) async {
    try {
      return await Printing.raster(pdf, pages: const [0], dpi: dpi).first.timeout(const Duration(seconds: 6));
    } catch (_) {
      return null;
    }
  }
}

final pdfPicturesProvider = Provider<PdfPictures>((_) => const PdfPictures());

/// The size of a PDF's first page, in points; an 80 mm roll when it does not say.
Size pdfPageSize(Uint8List pdf) {
  final box = RegExp(r'/MediaBox\s*\[\s*([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)').firstMatch(latin1.decode(pdf, allowInvalid: true));
  double at(int i) => double.tryParse(box?.group(i) ?? '') ?? 0;
  final (w, h) = (at(3) - at(1), at(4) - at(2));
  return w > 0 && h > 0 ? Size(w, h) : const Size(80 * 72 / 25.4, 600);
}

/// A paper's picture, let go of when nobody holds it any more: the cache, or a
/// screen showing it. A picture is megabytes of the graphics card's memory,
/// which Dart does not count, so waiting for its own tidying up would let a
/// long look through the list run an iPad out.
class PaperPicture {
  PaperPicture(this.image);
  final ui.Image image;
  int _held = 0;
  bool _gone = false;
  bool get gone => _gone;

  void hold() => _held++;
  void letGo() {
    if (--_held > 0 || _gone) return;
    _gone = true;
    image.dispose();
  }
}

/// The receipts already fetched, so going down the list and back is instant.
/// The PDFs are small and many are kept; the pictures of them are not.
class _Kept {
  // In the order they were last wanted (a map keeps its order).
  final pdfs = <String, Uint8List>{};
  final pictures = <String, PaperPicture>{};

  static const _mostPdfs = 80;
  static const _mostPdfBytes = 16 << 20;
  static const _mostBytes = 64 << 20;

  static int _bytes(PaperPicture p) => p.image.width * p.image.height * 4;

  Uint8List? pdf(String key) {
    final had = pdfs.remove(key);
    return had == null ? null : pdfs[key] = had; // to the end: used last
  }

  void keepPdf(String key, Uint8List pdf) {
    pdfs.remove(key);
    pdfs[key] = pdf;
    var sum = pdfs.values.fold(0, (n, p) => n + p.length);
    while (pdfs.length > _mostPdfs || (sum > _mostPdfBytes && pdfs.length > 1)) {
      sum -= pdfs.remove(pdfs.keys.first)!.length;
    }
  }

  PaperPicture? picture(String key) {
    final had = pictures.remove(key);
    return had == null ? null : pictures[key] = had;
  }

  void keepPicture(String key, PaperPicture picture) {
    picture.hold();
    pictures.remove(key)?.letGo();
    pictures[key] = picture;
    var sum = pictures.values.fold(0, (n, p) => n + _bytes(p));
    while (sum > _mostBytes && pictures.length > 1) {
      final oldest = pictures.remove(pictures.keys.first)!;
      sum -= _bytes(oldest);
      oldest.letGo(); // one on the screen is held there too
    }
  }

  void clear() {
    pdfs.clear();
    for (final p in pictures.values) {
      p.letGo();
    }
    pictures.clear();
  }
}

/// A venue's own, dropped when the venue changes.
final _keptProvider = Provider<_Kept>((ref) {
  ref.watch(tapProvider.select((s) => s.venue?.office));
  final kept = _Kept();
  ref.onDispose(kept.clear);
  return kept;
});

/// A refund given a moment ago that the back office has not got: its paper
/// would say that nothing had gone back.
class RefundNotThere implements Exception {
  const RefundNotThere();
}

/// Which paper: the sale, what has gone back on it (a refund is on the paper,
/// so it makes a new one), and the pixels to a point of this screen.
typedef PaperOf = ({String id, int refundedMinor, double dpr});

/// The paper's picture. Null when there is none to be had here (the demo, a
/// platform that cannot read a PDF); a [TapApiError] when the back office has
/// none yet (404) or there is no connection, [RefundNotThere] when it has the
/// sale and not yet its refund.
final receiptPaperProvider = FutureProvider.autoDispose.family<PaperPicture?, PaperOf>((ref, of) {
  final (demo, office) = ref.watch(tapProvider.select((s) => (s.demo, s.venue?.office)));
  if (demo || office == null) return null;
  final kept = ref.watch(_keptProvider);
  final sale = '${of.id} ${of.refundedMinor}';
  // Held for as long as this answer stands.
  var over = false;
  PaperPicture? held;
  ref.onDispose(() {
    over = true;
    held?.letGo();
  });
  final had = kept.picture('$sale ${of.dpr}');
  if (had != null) return held = had..hold();
  final pictures = ref.watch(pdfPicturesProvider);
  final api = ref.watch(apiProvider);
  // Said now: nothing may be asked of `ref` once this has waited.
  final theirs = of.refundedMinor > 0 && !kept.pdfs.containsKey(sale) ? ref.watch(serverReceiptProvider(of.id).future) : null;
  return () async {
    if (!await pictures.can()) return null;
    var pdf = kept.pdf(sale);
    if (pdf == null) {
      if (theirs != null) {
        final there = await theirs;
        if (there == null) throw const TapApiError(404, 'The sale is not in the back office yet.');
        if (there.refundedMinor < of.refundedMinor) throw const RefundNotThere();
      }
      if (over) return null;
      pdf = await api.receiptPdf(of.id);
      kept.keepPdf(sale, pdf);
    }
    // Passed by on the way down the list: no picture of one nobody is looking at.
    if (over) return null;
    final size = pdfPageSize(pdf);
    // Sharper than the screen, so it can be made larger; a very long receipt
    // is held to what a screen can draw in one piece.
    final wide = (380 * of.dpr * 1.5).clamp(760.0, 1400.0);
    final scale = [wide / size.width, 8000 / size.height].reduce((a, b) => a < b ? a : b);
    final image = await (await pictures.page(pdf, scale * 72))?.toImage();
    if (image == null) return null;
    final picture = PaperPicture(image)..hold();
    if (over) {
      picture.letGo();
      return null;
    }
    kept.keepPicture('$sale ${of.dpr}', picture);
    return held = picture;
  }();
}, retry: (_, _) => null);

/// [sale]'s receipt, as printed.
class ReceiptPaper extends ConsumerStatefulWidget {
  const ReceiptPaper({super.key, required this.sale, this.maxWidth = 380, this.opens = true});
  final SaleRecord sale;
  final double maxWidth;

  /// Whether a press opens it on a page of its own, to look at closely.
  final bool opens;

  @override
  ConsumerState<ReceiptPaper> createState() => _ReceiptPaperState();
}

class _ReceiptPaperState extends ConsumerState<ReceiptPaper> {
  /// A sale made here is asked for once more by itself, a moment later; and
  /// again whenever the outbox has sent something, which may have been it.
  bool _askedAgain = false;
  Timer? _soon;

  /// The picture on the screen, held for as long as it is there.
  PaperPicture? _on;

  void _show(PaperPicture? picture) {
    if (identical(picture, _on)) return;
    picture?.hold();
    _on?.letGo();
    _on = picture;
  }

  @override
  void didUpdateWidget(ReceiptPaper old) {
    super.didUpdateWidget(old);
    if (old.sale.id != widget.sale.id || old.sale.refundedMinor != widget.sale.refundedMinor) {
      _soon?.cancel();
      _askedAgain = false;
    }
  }

  @override
  void dispose() {
    _soon?.cancel();
    _on?.letGo();
    super.dispose();
  }

  PaperOf get _of => (id: widget.sale.id, refundedMinor: widget.sale.refundedMinor, dpr: MediaQuery.devicePixelRatioOf(context));

  void _ask() {
    if (!mounted) return;
    if (widget.sale.refundedMinor > 0) ref.invalidate(serverReceiptProvider(widget.sale.id));
    ref.invalidate(receiptPaperProvider(_of));
  }

  void _askIfMissing() {
    if (mounted && ref.read(receiptPaperProvider(_of)).hasError) _ask();
  }

  /// Whether what is missing is on its way from this device.
  bool get _onItsWay => !widget.sale.fromServer || widget.sale.refundedMinor > 0;

  @override
  Widget build(BuildContext context) {
    whenBack(ref, _askIfMissing);
    final sale = widget.sale;
    final paper = ref.watch(receiptPaperProvider(_of));
    // The outbox has sent something: it may have been this.
    ref.listen(tapProvider.select((s) => s.pendingSync), (was, now) {
      if (_onItsWay && (was ?? 0) > now) _askIfMissing();
    });
    ref.listen(receiptPaperProvider(_of), (_, now) {
      final last = sale.refunds.fold(sale.at, (a, r) => r.at.isAfter(a) ? r.at : a);
      final fresh = _onItsWay && DateTime.now().difference(last).inMinutes.abs() < 2;
      if (now.hasError && !now.isLoading && fresh && !_askedAgain) {
        _askedAgain = true;
        _soon?.cancel();
        _soon = Timer(const Duration(seconds: 4), _askIfMissing);
      }
    });

    final had = paper.value;
    _show(had == null || had.gone ? null : had);
    final image = _on?.image;
    final sheet = AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      layoutBuilder: (current, before) => Stack(alignment: Alignment.topCenter, children: [...before, ?current]),
      child: image == null
          ? ReceiptView(key: const ValueKey('receipt-drawn'), sale: sale, maxWidth: widget.maxWidth)
          : Center(
              key: const ValueKey('receipt-pdf'),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: widget.maxWidth),
                child: Semantics(
                  image: true,
                  label: tr('Receipt {0}', [paperNumber(sale.id)]),
                  child: Container(
                    decoration: receiptPaperBox,
                    clipBehavior: Clip.antiAlias,
                    child: AspectRatio(
                      aspectRatio: image.width / image.height,
                      child: RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ),
                  ),
                ),
              ),
            ),
    );
    final words = paper.hasError && !paper.isLoading ? _why(paper.error!) : null;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.opens)
        Tooltip(
          message: tr('Make it larger'),
          child: GestureDetector(key: const ValueKey('receipt-larger'), onTap: () => openReceiptPaper(context, sale), child: sheet),
        )
      else
        sheet,
      if (words != null) ...[
        const SizedBox(height: 14),
        Text(words, textAlign: TextAlign.center, style: receiptLetters(context).bodyMedium?.copyWith(color: context.goMuted)),
        Center(
          child: TextButton(
            key: const ValueKey('receipt-paper-again'),
            style: TextButton.styleFrom(foregroundColor: context.goLimeInk, minimumSize: const Size(48, 48)),
            onPressed: _ask,
            child: Text(tr('Try again')),
          ),
        ),
      ],
    ]);
  }

  /// Why the drawing here is standing in, when there is something to say.
  String? _why(Object error) {
    if (error is RefundNotThere) return tr('The full receipt shows when the refund reaches the back office.');
    final status = error is TapApiError ? error.status : 0;
    if (status == 0) return tr('The full receipt shows when there is a connection.');
    // The back office has the sale but no paper for it: an older one, without
    // this route. Asking again would change nothing.
    if (widget.sale.fromServer || ref.watch(serverReceiptProvider(widget.sale.id)).value != null) return null;
    return tr('The full receipt shows when this sale reaches the back office.');
  }
}

/// The paper on a page of its own: pinch to look closer.
void openReceiptPaper(BuildContext context, SaleRecord sale) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text(tr('Receipt {0}', [sale.label]), style: receiptHeading(context))),
        body: LayoutBuilder(
          builder: (context, box) => ColoredBox(
            color: context.goDark ? context.goDeep : context.goRaised,
            child: InteractiveViewer(
              constrained: false,
              minScale: 1,
              maxScale: 5,
              child: ConstrainedBox(
                constraints: BoxConstraints.tightFor(width: box.maxWidth).copyWith(minHeight: box.maxHeight),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                    child: Align(alignment: Alignment.topCenter, heightFactor: 1, child: ReceiptPaper(sale: sale, maxWidth: 560, opens: false)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
