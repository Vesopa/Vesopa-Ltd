import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:vesopa_epos/printing/receipt_builder.dart';

/// The logo on a receipt (Pontardawe RFC, 2026-12-04: a reprinted customer
/// receipt came out as a strip of symbols). Every GS v 0 band must say exactly
/// how many bytes follow it, whatever kind of PNG the venue uploaded.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Uint8List png(img.Image image) => Uint8List.fromList(img.encodePng(image));

  img.Image crest(int w, int h, {int channels = 4}) {
    final i = img.Image(width: w, height: h, numChannels: channels);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final dark = (x - w / 2).abs() < w / 4 && (y - h / 2).abs() < h / 4;
        if (channels == 4) {
          i.setPixelRgba(x, y, dark ? 0 : 255, 0, 0, dark ? 255 : 0);
        } else {
          i.setPixelRgb(x, y, dark ? 0 : 255, dark ? 0 : 255, dark ? 0 : 255);
        }
      }
    }
    return i;
  }

  /// Walks the bands and returns how many rows were sent, failing on any
  /// header whose size does not match what follows.
  int checkBands(List<int> bytes) {
    expect(bytes.take(3), [0x1B, 0x61, 0x01]);
    var i = 3;
    var rows = 0;
    while (i < bytes.length - 3) {
      expect(bytes.sublist(i, i + 4), [0x1D, 0x76, 0x30, 0x00], reason: 'band header at $i');
      final wide = bytes[i + 4] | bytes[i + 5] << 8;
      final high = bytes[i + 6] | bytes[i + 7] << 8;
      expect(high, inInclusiveRange(1, 128));
      i += 8 + wide * high;
      rows += high;
    }
    expect(i, bytes.length - 3, reason: 'data ran past or short of its headers');
    expect(bytes.sublist(bytes.length - 3), [0x1B, 0x61, 0x00]);
    return rows;
  }

  test('a clear-background logo sends exact bands, no ESC *', () async {
    final b = await ReceiptBuilder.create();
    final bytes = b.logoBytes(png(crest(800, 500)));
    expect(checkBands(bytes), 320); // 800x500 shrunk to 512 wide
    expect(_has(bytes, [0x1B, 0x2A]), isFalse);
  });

  test('a palette PNG prints too', () async {
    final b = await ReceiptBuilder.create();
    final pal = img.quantize(crest(300, 300, channels: 3), numberOfColors: 4);
    expect(checkBands(b.logoBytes(png(pal))), 300);
  });

  test('a small logo is not blown up, a 58mm roll gets a narrower one', () async {
    final b58 = await ReceiptBuilder.create(paperWidthMm: 58);
    final bytes = b58.logoBytes(png(crest(1000, 100)));
    expect(bytes[7] | bytes[8] << 8, 45); // 360 dots
    final b = await ReceiptBuilder.create();
    final small = b.logoBytes(png(crest(100, 40)));
    expect(small[7] | small[8] << 8, 13); // 100 dots, rounded up to bytes
  });

  test('transparent is white, dark is printed', () async {
    final b = await ReceiptBuilder.create();
    final bytes = b.logoBytes(png(crest(16, 4)));
    // 16 wide: dots 5..11 dark, on row 2 only.
    final data = bytes.sublist(3 + 8, 3 + 8 + 2 * 4);
    expect(data.sublist(0, 2), [0, 0]); // row 0 all clear
    expect(data.sublist(4, 6), [0x07, 0xF0]); // row 2, dots 5..11
  });

  test('a file that is not a picture prints nothing', () async {
    final b = await ReceiptBuilder.create();
    expect(b.logoBytes(Uint8List.fromList([1, 2, 3, 4])), isEmpty);
  });
}

bool _has(List<int> h, List<int> n) {
  for (var i = 0; i + n.length <= h.length; i++) {
    var ok = true;
    for (var j = 0; j < n.length; j++) {
      if (h[i + j] != n[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}
