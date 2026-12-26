// What waits to be sent belongs to the venue it was made at (2026-12-25): a
// phone signed out with sales waiting and signed in somewhere else used to file
// them under the new venue.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/outbox.dart';

const _a = 'arms@venue.test', _b = 'inn@venue.test';

/// Notes who each thing was sent as; [down] is no connection, [refuse] a status.
class _Api extends TapApi {
  _Api() {
    signIn(_a);
  }
  bool down = false;
  int? refuse;
  final sent = <String>[];

  void signIn(String? venue) {
    office = venue;
    token = venue == null ? null : 'token of $venue';
  }

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) async {
    final as = office;
    await Future<void>.delayed(Duration.zero);
    if (down) throw const TapApiError(0, 'no connection');
    if (refuse != null) throw TapApiError(refuse!, 'no');
    sent.add('${body['id']} as $as');
    return const {};
  }
}

/// A phone whose store will not open.
class _Broken extends InMemorySharedPreferencesStore {
  _Broken() : super.empty();
  @override
  Future<Map<String, Object>> getAll() async => throw Exception('the store will not open');
  @override
  Future<Map<String, Object>> getAllWithParameters(Object? parameters) async => throw Exception('the store will not open');
}

void main() {
  late _Api api;
  late Outbox box;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _Api();
    box = Outbox(api);
  });

  test('a sale made at one venue is never sent as another\'s, and goes when the device is back', () async {
    api.down = true;
    await box.add('/till/orders', {'id': 'sale-a', 'email': _a});
    expect(await box.pending(), 1);

    api
      ..down = false
      ..signIn(_b);
    await box.flush();
    expect(api.sent, isEmpty);
    expect(await box.pending(), 0, reason: 'nothing of this venue\'s waits');
    await box.add('/till/orders', {'id': 'sale-b', 'email': _b});
    expect(api.sent, ['sale-b as $_b']);

    // After a restart as well, and once only.
    api.signIn(_a);
    box = Outbox(api);
    expect(await box.pending(), 1);
    await box.flush();
    await box.flush();
    expect(api.sent, ['sale-b as $_b', 'sale-a as $_a']);
    expect(await box.pending(), 0);
  });

  test('signed out, nothing is sent', () async {
    api.down = true;
    await box.add('/till/orders', {'id': 'sale-a', 'email': _a});
    api
      ..down = false
      ..signIn(null);
    await box.flush();
    expect(api.sent, isEmpty);
    api.signIn(_a);
    await box.flush();
    expect(api.sent, ['sale-a as $_a']);
  });

  test('signed in elsewhere while things are being sent: the rest wait', () async {
    api.down = true;
    await box.add('/till/orders', {'id': '1', 'email': _a});
    await box.add('/till/orders', {'id': '2', 'email': _a});
    api.down = false;
    final going = box.flush();
    while (api.sent.isEmpty) {
      await Future<void>.delayed(Duration.zero);
      if (api.sent.isEmpty) api.signIn(_b);
    }
    await going;
    expect(api.sent, ['1 as $_a']);
    api.signIn(_a);
    await box.flush();
    expect(api.sent.last, '2 as $_a');
  });

  test('queued by an older version: by the venue it names, else the one signed in at the first start', () async {
    final at = DateTime.now().toIso8601String();
    SharedPreferences.setMockInitialValues({
      'vesopa_go_outbox': jsonEncode([
        {'path': '/till/orders', 'body': {'id': 'old-sale', 'email': _a}, 'at': at},
        {'path': '/till/voids', 'body': {'id': 'old-void', 'office': _a}, 'at': at},
        {'path': '/till/other', 'body': {'id': 'old-other'}, 'at': at},
      ]),
    });
    api.signIn(_b);
    await box.adopt(_b);
    await box.flush();
    expect(api.sent, ['old-other as $_b']);
    api.signIn(_a);
    await box.adopt(_a);
    await box.flush();
    expect(api.sent.skip(1), ['old-sale as $_a', 'old-void as $_a']);
  });

  test('a sign-in the back office no longer takes keeps the sale', () async {
    api.refuse = 401;
    await box.add('/till/orders', {'id': 'sale-a', 'email': _a});
    expect(await box.pending(), 1);
    api.refuse = null;
    await box.flush();
    expect(api.sent, ['sale-a as $_a']);
  });

  test('a sale, its points and its voucher queued in one go are all kept', () async {
    api.down = true;
    await Future.wait([
      box.add('/till/orders', {'id': 'sale'}),
      box.add('/api/loyalty/points', {'id': 'points'}),
      box.add('/api/vouchers/redeem', {'id': 'voucher'}),
    ]);
    expect(await box.pending(), 3);
    api.down = false;
    await box.flush();
    expect(api.sent, hasLength(3));
  });

  test('a store that will not open: the sale is still sent, and waits as long as Go runs', () async {
    SharedPreferencesStorePlatform.instance = _Broken();
    api.down = true;
    await box.add('/till/orders', {'id': 's1', 'email': _a});
    expect(await box.pending(), 1);
    api.down = false;
    await box.flush();
    expect(api.sent, ['s1 as $_a']);
    expect(await box.pending(), 0);
  });
}
