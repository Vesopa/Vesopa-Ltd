// Google Cast (owner, 2026-12-20): a TV from its Bonjour record, and the
// Cast v2 CastMessage that opens Vesopa's receiver, encoded and read back.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/play/cast.dart';

void main() {
  test('a TV from Bonjour: its own name, IPv4 first, its Cast id', () {
    final tv = VesopaCast.tvFrom('Google-TV-abc', {'fn': 'Bar TV', 'md': 'Chromecast with Google TV', 'id': 'abc123'}, ['fe80::1', '192.168.1.40'], 8009)!;
    expect(tv.name, 'Bar TV');
    expect(tv.host, '192.168.1.40');
    expect(tv.id, 'abc123');
    expect(tv.model, 'Chromecast with Google TV');
    expect(VesopaCast.tvFrom('x', const {}, const [], 8009), isNull);
    expect(VesopaCast.tvFrom('Lounge', const {}, ['10.0.0.9'], 8009)!.name, 'Lounge');
  });

  test('which TVs may have a Play Store', () {
    CastTv tv(String? model) => CastTv(id: 'x', name: 'x', host: 'h', port: 1, model: model);
    for (final m in ['Google TV Streamer', 'Chromecast', 'Chromecast HD', 'BRAVIA 4K VH2', null]) {
      expect(tv(m).takesApps, isTrue, reason: '$m');
    }
    for (final m in ['Google Nest Hub', 'Google Nest Hub Max', 'Google Home Hub', 'Nest Hub', 'Chromecast Ultra']) {
      expect(tv(m).takesApps, isFalse, reason: m);
    }
    expect(const CastTv(id: 'x', name: 'x', host: 'h', port: 1, video: false).takesApps, isFalse, reason: 'a speaker');
  });

  test('CastMessage: encoded as Cast v2 protobuf and read back', () {
    const f = CastFrame(source: 'sender-vesopa', destination: 'receiver-0', namespace: 'urn:x-cast:com.google.cast.receiver', payload: '{"type":"LAUNCH","appId":"A4D52737","requestId":1}');
    final bytes = f.encode();
    // protocol_version 0 first (field 1, varint), then source_id (field 2, length-delimited).
    expect(bytes.sublist(0, 3), [0x08, 0x00, 0x12]);
    final back = CastFrame.decode(bytes)!;
    expect(back.source, f.source);
    expect(back.destination, f.destination);
    expect(back.namespace, f.namespace);
    expect(back.json!['appId'], 'A4D52737');
    // A message the TV sends with a binary payload field (7) is still read.
    final withBinary = Uint8List.fromList([...bytes, 0x3A, 0x02, 0x01, 0x02]);
    expect(CastFrame.decode(withBinary)!.namespace, f.namespace);
    expect(CastFrame.decode(Uint8List.fromList([0x12, 0x40, 0x41])), isNull, reason: 'cut short');
  });
}
