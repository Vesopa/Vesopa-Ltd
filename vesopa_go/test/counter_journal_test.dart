import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/data/models.dart';

Bill _paid(String id) => Bill(
      id: id,
      name: 'Sale',
      lines: const [BillLine(id: 'l', product: Product(id: 'p', name: 'Becks', priceMinor: 380, category: 'bottles'))],
      tenders: [Tender(id: 't$id', amountMinor: 380, kind: 'cash', at: DateTime(2026))],
    );

void main() {
  setUp(() => Journal.persist = true);

  test('a sale paid before the stored day is read is kept, numbered after it, and saved', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    first.read(journalProvider.notifier).record(_paid('a'), categoryNames: const {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    first.dispose();

    // The device restarts; the very first thing it does is take a sale.
    final second = ProviderContainer();
    addTearDown(second.dispose);
    second.read(journalProvider.notifier).record(_paid('b'), categoryNames: const {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final j = second.read(journalProvider);
    expect([for (final s in j.sales) s.id], ['b', 'a']);
    expect([for (final s in j.sales) s.number], [2, 1]);

    final third = ProviderContainer();
    addTearDown(third.dispose);
    third.read(journalProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(third.read(journalProvider).sales.length, 2, reason: 'both reached storage');
  });

  test('every venue has its own day, and its own Z numbers', () async {
    SharedPreferences.setMockInitialValues({});
    final box = ProviderContainer();
    addTearDown(box.dispose);
    final j = box.read(journalProvider.notifier);
    List<String> sales() => [for (final s in box.read(journalProvider).sales) s.id];
    await j.toVenue('a@x.test');
    j.record(_paid('a1'), categoryNames: const {});
    j.endOfDay(summary: ZSummary(number: 7, from: DateTime(2026), to: DateTime(2026), sales: 1, netMinor: 380, cashMinor: 380, cardMinor: 0, refundsMinor: 0, by: 'Sam'));
    j.record(_paid('a2'), categoryNames: const {});

    await j.toVenue('b@x.test');
    expect(sales(), isEmpty);
    expect(box.read(journalProvider).nextZ, 1);
    j.record(_paid('b1'), categoryNames: const {});

    await j.toVenue('a@x.test');
    expect(sales(), ['a2']);
    expect(box.read(journalProvider).nextZ, 8);

    // And after a restart.
    final again = ProviderContainer();
    addTearDown(again.dispose);
    again.read(journalProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await again.read(journalProvider.notifier).toVenue('a@x.test');
    expect([for (final s in again.read(journalProvider).sales) s.id], ['a2']);
    await again.read(journalProvider.notifier).toVenue('b@x.test');
    expect([for (final s in again.read(journalProvider).sales) s.id], ['b1']);
  });

  test('the day an older version kept is the venue signed in at the first start', () async {
    SharedPreferences.setMockInitialValues({});
    final old = ProviderContainer();
    old.read(journalProvider.notifier).record(_paid('old'), categoryNames: const {});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    old.dispose();

    final box = ProviderContainer();
    addTearDown(box.dispose);
    final j = box.read(journalProvider.notifier);
    await j.toVenue('a@x.test');
    expect([for (final s in box.read(journalProvider).sales) s.id], ['old']);
    await j.toVenue('b@x.test');
    expect(box.read(journalProvider).sales, isEmpty);
    expect((await SharedPreferences.getInstance()).getString('vesopa_lite_sales'), isNull);
  });
}
