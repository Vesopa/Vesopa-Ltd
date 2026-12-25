// Vesopa Reader (lib/reader/vesopa_reader.dart): what a test payment shows,
// and a paired reader kept and read back.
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
  test('an identify tap: who it is comes from the server, never the card value', () {
    final r = ReaderResult.fromJson({
      'status': 'read',
      'credential': {'type': 'uid', 'tech': 'ntag215'},
      'outcome': 'ok',
      'holder': {'kind': 'member', 'id': '11111111-2222-3333-4444-555555555555', 'status': 'active'},
    }, via: 'vesopa', jobId: 'j1');
    expect(r.outcome, 'ok');
    expect(r.holderKind, 'member');
    expect(r.holderId, '11111111-2222-3333-4444-555555555555');
    expect(r.tech, 'ntag215');
    expect(r.isPhoneTap, isFalse);
    final phone = ReaderResult.fromJson({'status': 'read', 'credential': {'type': 'phone', 'tech': 'phone'}, 'outcome': 'unknown', 'reason': 'phone'});
    expect(phone.isPhoneTap, isTrue);
    expect(phone.holderId, isNull);
  });

  test('an approved test payment says the card, never more than the last four', () {
    final r = ReaderResult.fromJson({
      'status': 'approved',
      'test': true,
      'card': {'scheme': 'visa', 'last4': '0119', 'expiry': '12/29', 'wallet': true, 'label': 'VISA DEBIT'},
    }, via: 'wifi');
    expect(r.approved, isTrue);
    expect(r.cardText, 'Visa •••• 0119, expires 12/29, on a phone or watch');
    expect(r.via, 'wifi');
  });

  test('a read card or tag comes back by its id', () {
    final r = ReaderResult.fromJson({'status': 'read', 'card': {'scheme': 'tag', 'uid': 'C5D2748E'}});
    expect(r.approved, isFalse);
    expect(r.uid, 'C5D2748E');
  });

  test('a phone held to the reader is marked, its id is not a card number', () {
    final r = ReaderResult.fromJson({'status': 'read', 'card': {'scheme': 'tag', 'uid': '08899963', 'phone': true}});
    expect(r.phone, isTrue);
    expect(ReaderResult.fromJson({'status': 'read', 'card': {'uid': 'C5D2748E'}}).phone, isFalse);
  });

  test('nothing sensible from the reader is an error, not a payment', () {
    expect(ReaderResult.fromJson(null).status, 'error');
    expect(ReaderResult.fromJson({'status': 'declined', 'message': 'The card declined the test'}).approved, isFalse);
  });

  test('a paired reader round-trips, and pairing keys are new each time', () {
    const r = PairedReader(id: 'VR-A1B2C3', name: 'Till 1 reader', key: 'k', host: '192.168.1.40');
    final back = PairedReader.fromJson(r.toJson());
    expect([back.id, back.name, back.key, back.host, back.port], ['VR-A1B2C3', 'Till 1 reader', 'k', '192.168.1.40', 8787]);
    final a = VesopaReaders.newKey(), b = VesopaReaders.newKey();
    expect(a, hasLength(32));
    expect(a, isNot(b));
  });

  // The card sheet loops run() with what is left of its own window, and stops it with `cancel`.
  test('no time left, or already cancelled: run() starts nothing on the reader or the server', () async {
    var calls = 0;
    final api = TapApi(client: MockClient((req) async {
      calls++;
      return http.Response('{}', 500);
    }));
    const r = PairedReader(id: 'VR-A1B2C3', name: 'Bar', key: 'k'); // no address: never on the Wi-Fi

    final spent = await VesopaReaders.run(api, r, kind: 'read', limit: Duration.zero);
    expect(spent.status, 'timeout');
    expect((await VesopaReaders.run(api, r, kind: 'read', limit: const Duration(milliseconds: -5))).status, 'timeout');

    final stop = Completer<void>()..complete();
    final stopped = await VesopaReaders.run(api, r, kind: 'read', cancel: stop.future);
    expect(stopped.status, 'cancelled');
    expect(calls, 0);
  });

  // Owner, 2026-12-25: "while the reader is in read mode and using my iPad, sometimes the cancel button
  // is not working". The one word to a reader busy with a card was lost, and never said again.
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

  test('a reader update: when it can start, and what it says', () {
    expect(ReaderUpdate.fromJson(null), isNull);
    expect(ReaderUpdate.fromJson({'latest': null}), isNull, reason: 'no release on the server');
    final ready = ReaderUpdate.fromJson({'latest': '0.10.1', 'available': true, 'over_wifi': true})!;
    expect(ready.canStart, isTrue);
    expect(ready.text, contains('0.10.1'));
    final cable = ReaderUpdate.fromJson({'latest': '0.10.1', 'available': true, 'over_wifi': false})!;
    expect(cable.canStart, isFalse);
    expect(cable.text, contains('USB'));
    for (final s in ['wanted', 'sent']) {
      expect(ReaderUpdate.fromJson({'latest': '0.10.1', 'available': true, 'over_wifi': true, 'state': s})!.canStart, isFalse);
    }
    expect(ReaderUpdate.fromJson({'latest': '0.10.1', 'available': true, 'over_wifi': true, 'state': 'failed'})!.canStart, isTrue, reason: 'may be tried again');
    expect(ReaderUpdate.fromJson({'latest': '0.10.1', 'state': 'done'})!.text, contains('newest'));
  });
}
