// A bill part paid on another till is finished there: what was paid does not
// come across, so taken over here it was charged in full again (2026-12-25).
// Refused wherever it is taken over from, the Tables page included.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';

Map<String, dynamic> _row(String id, List<Map<String, Object?>> payments) => {
      'id': id,
      'terminal': 'Main till',
      'table_number': null,
      'payload': {
        'name': id,
        'lines': [
          {'id': '$id-1', 'plu_id': 1, 'name': 'Carling', 'quantity': 2, 'unit_price_minor': 500},
        ],
        'payments': payments,
      },
    };

class _Api extends TapApi {
  List<Map<String, dynamic>> bills = [];
  final claimed = <String>[];

  @override
  Future<Map<String, dynamic>> openBills({int since = 0}) async => {'rev': since + 1, 'bills': bills, 'removed': const <dynamic>[]};
  @override
  Future<Map<String, dynamic>> claimBill(String id, String terminal) async {
    claimed.add(id);
    return const {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('part paid: refused, and why; not paid, or paid back: taken over', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final api = _Api()
      ..bills = [
        _row('paid', [{'id': 'p', 'method': 'cash', 'amount_minor': 400}]),
        _row('fresh', const []),
      ];
    final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(box.dispose);
    final session = box.read(tapProvider.notifier);
    session.debugLoad(const {'staff': [], 'products': [], 'config': {}},
        venue: const Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected), clerk: const Clerk(id: 1, name: 'Sam', pin: '1234'));
    await session.pullBills();

    expect(await session.claim('paid'), isFalse);
    expect(box.read(tapProvider).message, 'Part of this bill is paid on Main till. Take the rest there.');
    expect(box.read(tapProvider).bills['paid']!.heldBy, 'Main till');
    expect(await session.claim('fresh'), isTrue);
    expect(api.claimed, ['fresh']);

    // The till took its payment off again.
    api.bills = [_row('paid', const [])];
    await session.pullBills();
    expect(await session.claim('paid'), isTrue);
  });
}
