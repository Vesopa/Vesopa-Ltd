// Vesopa's control of Bangladesh merchants (owner, 2026-12-10): a bill paid
// by QR Pay is Vesopa's to change (no voids, no refunds on the phone), and a
// Bangladesh venue has only the pages it asked Vesopa for (QR starter set).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/sales_page.dart';
import 'package:vesopa_go/data/demo_venue.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';

Map<String, dynamic> _bdConfig({List<String> locked = const ['tables', 'bills', 'customers', 'stock']}) => {
      'region': {
        'country': 'BD',
        'currency': 'BDT',
        'features': {
          'starter': 'qr',
          'locked_go': locked,
          'features': [
            {'key': 'tables', 'label': 'Tables and floor plan', 'status': 'locked'},
            {'key': 'stock', 'label': 'Stock', 'status': 'on'},
          ],
        },
      },
    };

void main() {
  test('the QR starter set comes with the config', () {
    final bd = TapConfig.fromJson(_bdConfig());
    expect(bd.bangladesh, isTrue);
    expect(bd.featureOn('tables'), isFalse);
    expect(bd.featureOn('customers'), isFalse);
    expect(bd.featureOn('ai'), isTrue, reason: 'not in the locked list');
    expect(bd.features.length, 2);
    final uk = TapConfig.fromJson({'region': {'country': 'GB', 'currency': 'GBP'}});
    expect(uk.lockedPages, isNull);
    expect(uk.featureOn('tables'), isTrue, reason: 'a UK venue has every page');
  });

  group('a bill paid by QR', () {
    late ProviderContainer box;
    late TapSession tap;
    TapState s() => box.read(tapProvider);

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      box = ProviderContainer();
      box.read(tapProvider);
      await Future<void>.delayed(Duration.zero);
      tap = box.read(tapProvider.notifier)..startDemo();
      tap.signOn(demoClerks[1]);
    });
    tearDown(() => box.dispose());

    Bill partPaid() {
      final bill = tap.openTable(demoTables.first);
      tap.addLine(bill.id, demoProducts.firstWhere((x) => x.name == 'Cola'));
      tap.addLine(bill.id, demoProducts.firstWhere((x) => x.name == 'Cola'));
      tap.addTender(bill.id, Tender(id: 'qr-1', amountMinor: 100, kind: 'qr', at: DateTime.now(), clerk: 'Alex'));
      return s().bills[bill.id]!;
    }

    test('cannot be voided or cut down at a Bangladesh venue', () {
      tap.state = s().copyWith(config: TapConfig.fromJson(_bdConfig()));
      final bill = partPaid();
      expect(bill.paidOnline, isTrue);
      final line = bill.lines.first;
      tap.changeQuantity(bill.id, line.id, -1);
      tap.voidLine(bill.id, line.id, quantity: 1, reason: 'Wrong', approvedBy: demoClerks[0]);
      expect(s().bills[bill.id]!.lines.fold<int>(0, (n, l) => n + l.quantity), 2, reason: 'only Vesopa can take from it');
    });

    test('is unchanged in the UK', () {
      final bill = partPaid();
      final line = bill.lines.first;
      tap.voidLine(bill.id, line.id, quantity: 1, reason: 'Wrong', approvedBy: demoClerks[0]);
      expect(s().bills[bill.id]!.lines.fold<int>(0, (n, l) => n + l.quantity), 1);
    });
  });

  testWidgets('Refund is off for a QR-paid sale at a Bangladesh venue', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final box = ProviderContainer();
    addTearDown(box.dispose);
    box.read(tapProvider);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final tap = box.read(tapProvider.notifier)..startDemo();
    tap.state = box.read(tapProvider).copyWith(config: TapConfig.fromJson(_bdConfig()));
    const cola = Product(id: 'p', name: 'Cola', priceMinor: 32000, category: 'drinks');
    final journal = box.read(journalProvider.notifier);
    journal.record(Bill(id: 'qr-sale', name: 'Sale', lines: const [BillLine(id: 'l', product: cola)],
        tenders: [Tender(id: 't1', amountMinor: 32000, kind: 'qr', at: DateTime(2026, 12, 10))]), categoryNames: const {});
    journal.record(Bill(id: 'cash-sale', name: 'Sale', lines: const [BillLine(id: 'l', product: cola)],
        tenders: [Tender(id: 't2', amountMinor: 32000, kind: 'cash', at: DateTime(2026, 12, 10))]), categoryNames: const {});
    final sales = box.read(journalProvider).sales;
    String idOf(String kind) => sales.firstWhere((x) => x.payments.first.kind == kind).id;

    await t.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp(home: SaleDetailPage(saleId: idOf('qr')))));
    await t.pump();
    var refund = t.widget<OutlinedButton>(find.byKey(const ValueKey('refund')));
    expect(refund.onPressed, isNull);
    expect(find.textContaining('only Vesopa can refund'), findsOneWidget);

    await t.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp(home: SaleDetailPage(saleId: idOf('cash')))));
    await t.pump();
    refund = t.widget<OutlinedButton>(find.byKey(const ValueKey('refund')));
    expect(refund.onPressed, isNotNull, reason: 'a cash sale is the venue\'s to refund');
  });
}
