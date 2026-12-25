// Vesopa Reader over the Wi-Fi, against a real server on this computer. On its
// own: a widget test in the same file answers every HTTP call with a 400.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/reader/reader_lan_crypto.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';

void main() {
  test('Cancel on the Wi-Fi: answered at once, and said again until the reader has heard', () async {
    const id = 'VR-A1B2C3';
    final key = SecretKey(ReaderLanCrypto.deriveKey('k'));
    final gcm = DartAesGcm(secretKeyLength: 32);
    var cancels = 0;
    var answers = 0;
    final reader = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => reader.close(force: true));
    reader.listen((req) async {
      final envelope = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
      final sealed = base64.decode(envelope['c'] as String);
      final box = SecretBox(sealed.sublist(0, sealed.length - 16), nonce: base64.decode(envelope['n'] as String), mac: Mac(sealed.sublist(sealed.length - 16)));
      final asked = jsonDecode(utf8.decode(await gcm.decrypt(box, secretKey: key, aad: utf8.encode('vesopa-req:$id')))) as Map;
      if (asked['op'] == 'cancel' && ++cancels == 1) {
        req.response.statusCode = 500; // busy: this one is lost
        await req.response.close();
        return;
      }
      final nonce = List<int>.generate(12, (i) => i == 0 ? ++answers : i);
      final body = asked['op'] == 'cancel' ? {'ok': true} : {'id': asked['id'], 'state': 'waiting', 'prompt': 'Tap a card'};
      final out = await gcm.encrypt(utf8.encode(jsonEncode(body)), secretKey: key, nonce: nonce, aad: utf8.encode('vesopa-res:$id:${envelope['n']}'));
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'n': base64.encode(nonce), 'c': base64.encode([...out.cipherText, ...out.mac.bytes])}));
      await req.response.close();
    });

    final api = TapApi(client: MockClient((req) async => http.Response('{}', 500)));
    final r = PairedReader(id: id, name: 'Bar', key: 'k', host: '127.0.0.1', port: reader.port);
    final stop = Completer<void>();
    final prompts = <String>[];
    final run = VesopaReaders.run(api, r, kind: 'read', cancel: stop.future, onPrompt: (p, via) => prompts.add('$p $via'));
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(prompts, contains('Tap a card wifi'));
    prompts.clear();
    final pressed = Stopwatch()..start();
    stop.complete();
    expect((await run).status, 'cancelled');
    expect(pressed.elapsedMilliseconds, lessThan(350), reason: 'the clerk does not wait for the reader');
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(cancels, 2, reason: 'lost once, then heard, and not said again after that');
    expect(prompts, isEmpty, reason: '"Cancelling" is not overwritten by "Tap a card"');
  });
}
