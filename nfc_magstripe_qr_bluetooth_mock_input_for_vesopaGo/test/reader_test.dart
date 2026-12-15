// The sim against Vesopa Go's own code: test/go/ holds copies of Go's
// lib/reader/reader_ble_crypto.dart and reader_lan_crypto.dart, so these
// tests fail if the sim and Go stop agreeing byte for byte.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vesopa_reader_sim/sim/cards.dart';
import 'package:vesopa_reader_sim/sim/lan_server.dart';
import 'package:vesopa_reader_sim/sim/reader.dart';
import 'package:vesopa_reader_sim/sim/reader_crypto.dart';

import 'go/reader_ble_crypto.dart';
import 'go/reader_lan_crypto.dart';

void main() {

  group('Bluetooth set-up encryption', () {
    test('Go seals the pairing, the sim opens it, proves the key and refuses a replay', () async {
      final sim = await BleSession.start();
      final go = await ReaderBleCrypto.start('VR-SIM1A2B', sim.publicKeyB64);
      expect(await sim.hello(go.hello['pk']!), isTrue);
      expect(sim.ready, isTrue);

      final sealed = await go.seal({'op': 'pair', 'token': 't0k', 'lkey': 'k3y', 'proof': go.proof('old-key')});
      final opened = await sim.open('VR-SIM1A2B', sealed['n']!, sealed['c']!);
      expect(opened?['op'], 'pair');
      expect(opened?['lkey'], 'k3y');
      expect(sim.proofOk('old-key', opened?['proof']), isTrue);
      expect(sim.proofOk('another-key', opened?['proof']), isFalse);

      // The same message again: its seq does not go up.
      expect(await sim.open('VR-SIM1A2B', sealed['n']!, sealed['c']!), isNull);
      // Sealed for another reader: refused.
      final other = await go.seal({'op': 'forget'});
      expect(await sim.open('VR-OTHER', other['n']!, other['c']!), isNull);
    });
  });

  group('Wi-Fi encryption', () {
    test('a request Go sealed opens; the answer opens on Go for that request only', () async {
      final go = ReaderLanCrypto('pairing-key', 'VR-SIM1A2B');
      final sim = LanSealer('pairing-key', 'VR-SIM1A2B');
      final req = await go.seal({'op': 'ping'});
      final d = await sim.open(req.envelope['n']!, req.envelope['c']!);
      expect(d?['op'], 'ping');
      expect(LanSealer.fresh(d?['ts']), isTrue);
      final answer = await sim.seal(req.nonce, '{"ok":true}');
      expect(await go.open(answer, req.nonce), {'ok': true});
      final another = await go.seal({'op': 'ping'});
      expect(await go.open(answer, another.nonce), isNull);
      // Seen before: refused.
      expect(await sim.open(req.envelope['n']!, req.envelope['c']!), isNull);
      // Another key: refused.
      final wrong = await ReaderLanCrypto('nope', 'VR-SIM1A2B').seal({'op': 'ping'});
      expect(await sim.open(wrong.envelope['n']!, wrong.envelope['c']!), isNull);
    });

    test('a request ten minutes old is not fresh', () {
      expect(LanSealer.fresh(DateTime.now().subtract(const Duration(minutes: 10)).millisecondsSinceEpoch), isFalse);
      expect(LanSealer.fresh('x'), isFalse);
    });
  });

  group('Cards', () {
    test('a tag-shaped number is its own id; any other gets a steady 7-byte id', () {
      const staff = TestCard(kind: CardKind.staff, number: '99990001');
      expect(staff.uid, '99990001');
      expect(staff.numberPassesServer, isTrue);
      const gift = TestCard(kind: CardKind.gift, number: '987800042');
      expect(gift.numberPassesServer, isFalse);
      expect(gift.uid, matches(RegExp(r'^04[0-9A-F]{12}$')));
      expect(gift.uid, const TestCard(kind: CardKind.gift, number: '987800042').uid);
      expect(gift.uid, isNot(const TestCard(kind: CardKind.gift, number: '987800043').uid));
    });

    test('the default prefixes name the kind', () {
      expect(CardBook.guess('99990001'), CardKind.staff);
      expect(CardBook.guess('99980001'), CardKind.loyalty);
      expect(CardBook.guess('98780001'), CardKind.gift);
      expect(CardBook.guess('12345678'), CardKind.other);
    });
  });

  group('A job from Go on the Wi-Fi, end to end', () {
    late LanServer server;
    final reader = SimReader.instance;

    setUpAll(() async {
      reader
        ..readerId = 'VR-SIM1A2B'
        ..readerName = 'Bar reader'
        ..localKey = 'pairing-key';
      server = LanServer(reader);
      expect(await server.start(), isNull);
    });
    tearDownAll(() => server.stop());

    Future<Map<String, dynamic>?> call(ReaderLanCrypto go, String op, [Map<String, dynamic> f = const {}]) async {
      final s = await go.seal({'op': op, ...f});
      final res = await http.post(Uri.parse('http://127.0.0.1:$localPort/v1/secure'), body: jsonEncode(s.envelope));
      final j = jsonDecode(res.body);
      final opened = await go.open(j, s.nonce);
      return opened == null ? null : {...opened, '_status': res.statusCode};
    }

    test('ping, a read job answered by a pretend tap, and a test payment', () async {
      final ping = jsonDecode((await http.get(Uri.parse('http://127.0.0.1:$localPort/ping'))).body);
      expect(ping['mode'], 'reader');
      expect(ping['secure'], 1);

      final go = ReaderLanCrypto('pairing-key', 'VR-SIM1A2B');
      expect((await call(go, 'ping'))?['keyed'], isTrue);

      final started = await call(go, 'job', {'id': 'job-0001', 'kind': 'read', 'amount_minor': 0, 'currency': 'GBP'});
      expect(started?['_status'], 200);
      expect(started?['state'], 'waiting');
      expect((await call(go, 'job', {'id': 'job-0002', 'kind': 'read', 'amount_minor': 0}))?['_status'], 409);

      expect(reader.present(const TestCard(kind: CardKind.gift, number: '987800042'), ReadVia.tap), isNull);
      final done = await call(go, 'status', {'id': 'job-0001'});
      expect(done?['state'], 'done');
      expect(done?['result']['status'], 'read');
      expect(done?['result']['card']['uid'], '987800042');

      await call(go, 'job', {'id': 'job-0003', 'kind': 'pay', 'amount_minor': 250, 'currency': 'GBP'});
      expect(reader.present(const TestCard(kind: CardKind.gift, number: '1'), ReadVia.tap), contains('payment'));
      expect(reader.payWith(bankCards.first), isNull);
      final paid = await call(go, 'status', {'id': 'job-0003'});
      expect(paid?['result']['status'], 'approved');
      expect(paid?['result']['card'], {'scheme': 'visa', 'last4': '0119', 'expiry': '12/29'});
      expect(jsonEncode(paid), isNot(contains(RegExp(r'\d{12,}'))));

      await call(go, 'job', {'id': 'job-0004', 'kind': 'pay', 'amount_minor': 99});
      expect((await call(go, 'cancel', {'id': 'job-0004'}))?['ok'], isTrue);
      expect((await call(go, 'status', {'id': 'job-0004'}))?['result']['status'], 'cancelled');

      // Another Go device's key: refused before anything is opened.
      final stranger = ReaderLanCrypto('other-key', 'VR-SIM1A2B');
      final s = await stranger.seal({'op': 'ping'});
      final res = await http.post(Uri.parse('http://127.0.0.1:$localPort/v1/secure'), body: jsonEncode(s.envelope));
      expect(res.statusCode, 401);
    });
  });
}
