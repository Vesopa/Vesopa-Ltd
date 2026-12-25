// Vesopa Reader (lib/reader/vesopa_reader.dart): what a test payment shows,
// and a paired reader kept and read back.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';
import 'package:vesopa_go/ui/tv.dart' show GoDevice;

import 'reader_lan_crypto_test.dart' show FakeReader;

class _Office extends TapApi {
  _Office(this.ours);
  List<Map<String, dynamic>> ours;
  int asked = 0;

  @override
  Future<List<Map<String, dynamic>>> readers() async {
    asked++;
    return ours;
  }
}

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

  group('how the reader is', () {
    const id = 'VR-A1B2C3';
    const mine = PairedReader(id: id, name: 'Bar', key: 'pair-key-1', host: '192.168.1.40');
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      VesopaReaders.debugReset();
    });

    /// The reader on the Wi-Fi at [host], paired with [key].
    http.Client reader({String key = 'pair-key-1', String host = '192.168.1.40'}) => MockClient((req) async {
          if (req.url.host != host) throw http.ClientException('no route');
          if (req.method == 'GET') return http.Response(jsonEncode({'secure': 1, 'fw': '0.7.2', 'pn532': false}), 200);
          final env = Map<String, String>.from(jsonDecode(req.body) as Map);
          final its = FakeReader(key, id);
          if (await its.openRequest(env) == null) return http.Response('{"error":"not yours"}', 401);
          return http.Response(jsonEncode(await its.answer(env['n']!, {'keyed': true})), 200);
        });

    Future<ReaderLink> check(_Office office, http.Client wifi) async {
      await http.runWithClient(() => VesopaReaders.check(office), () => wifi);
      return VesopaReaders.link.value;
    }

    http.Client nothing() => MockClient((_) async => throw http.ClientException('no route'));

    test('none paired: nothing is asked', () async {
      final office = _Office(const []);
      expect((await check(office, nothing())).reach, ReaderReach.none);
      expect(office.asked, 0);
    });

    test('on this Wi-Fi, through Vesopa, paired to another device, or not there', () async {
      await VesopaReaders.save(mine);
      expect(VesopaReaders.link.value.reach, ReaderReach.checking);
      final on = [{'reader_id': id, 'name': 'Bar', 'online': true, 'fw': '0.7.1'}];

      final wifi = await check(_Office(on), reader());
      expect((wifi.reach, wifi.ok, wifi.fw, wifi.nfcBoard), (ReaderReach.wifi, true, '0.7.2', false));
      final vesopa = await check(_Office(on), nothing());
      expect((vesopa.reach, vesopa.ok, vesopa.fw, vesopa.nfcBoard), (ReaderReach.vesopa, true, '0.7.1', true));
      final other = await check(_Office(const []), reader(key: 'another-key'));
      expect((other.reach, other.ok), (ReaderReach.otherDevice, false));
      final gone = await check(_Office(const []), nothing());
      expect((gone.reach, gone.ok), (ReaderReach.offline, false));

      await VesopaReaders.forget(id);
      expect(VesopaReaders.link.value.reach, ReaderReach.none);
    });

    test('renamed in the back office, or moved on the Wi-Fi: this device follows', () async {
      await VesopaReaders.save(mine);
      await check(_Office([{'reader_id': id, 'name': 'Terrace', 'online': true, 'local': {'ip': '192.168.1.77', 'port': 8787}}]), nothing());
      expect((VesopaReaders.current!.name, VesopaReaders.current!.host, VesopaReaders.current!.key), ('Terrace', '192.168.1.77', 'pair-key-1'));
      // And it is kept, for the next time Go opens.
      VesopaReaders.debugReset();
      await VesopaReaders.restore();
      expect(VesopaReaders.current!.name, 'Terrace');
    });

    test('an iPad keeps its reader an iPad\'s, whatever an older Vesopa server calls it', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      GoDevice.debugIpad = true;
      addTearDown(() {
        GoDevice.debugIpad = null;
        debugDefaultTargetPlatformOverride = null;
      });
      await VesopaReaders.save(const PairedReader(id: id, name: 'iPad (Vesopa Go) 0B63 reader', key: 'pair-key-1'));
      await check(_Office([{'reader_id': id, 'name': 'iPhone (Vesopa Go) 0B63 reader', 'online': true}]), nothing());
      expect(VesopaReaders.current!.name, 'iPad (Vesopa Go) 0B63 reader');
    });

    test('two pages asking at once ask it once', () async {
      await VesopaReaders.save(mine);
      final office = _Office(const []);
      await http.runWithClient(() => Future.wait([VesopaReaders.check(office), VesopaReaders.check(office)]), nothing);
      expect(office.asked, 1);
    });

    test('read as Go opens without looking on the Wi-Fi; the look comes with load, once', () async {
      final looked = <String>[];
      const channel = MethodChannel('com.vesopa.go/nsd');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        looked.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await VesopaReaders.save(mine);
      VesopaReaders.debugReset();
      await VesopaReaders.restore();
      expect(VesopaReaders.current?.id, id);
      expect(looked, isEmpty);
      await VesopaReaders.load();
      await VesopaReaders.load();
      await pumpEventQueue();
      expect(looked, ['discover']);
    });
  });
}
