import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/counter/ui/split_sheet.dart';
import 'package:vesopa_go/data/demo_venue.dart';
import 'package:vesopa_go/data/models.dart';

/// Go's split screen (2026-11-07): every way of splitting adds up to what the
/// bill still owes, to the penny.
Bill _bill({int paid = 0, int ofFirst = 0}) => Bill(id: 'b', name: 'Table 1', covers: 3, tenders: [
      if (paid > 0) Tender(id: 'x', amountMinor: paid, kind: 'card', at: DateTime(2026, 12, 26), clerk: 'Sam'),
    ], lines: [
      BillLine(id: 'l1', product: demoProducts[0], quantity: 2, paidQuantity: ofFirst), // 2 x 5.50
      BillLine(id: 'l2', product: demoProducts[7]), // 15.95
      BillLine(id: 'l3', product: demoProducts[5]), // 4.80
    ]);

int _sum(List<int> v) => v.fold(0, (a, b) => a + b);

void main() {
  test('by item: each share its items, the pool a share of its own', () {
    final b = _bill();
    final plan = GoSplitPlan()..shares.add(GoShare(items: {'l1': 1}));
    final amounts = plan.amounts(b);
    expect(amounts.first, 550);
    expect(amounts.length, 2, reason: 'what is still in the pool');
    expect(_sum(amounts), b.dueMinor);
  });

  test('by item, everything on shares: the last share takes what is owed', () {
    final b = _bill();
    final plan = GoSplitPlan()
      ..shares.add(GoShare(items: {'l1': 2}))
      ..shares.add(GoShare(items: {'l2': 1, 'l3': 1}));
    final amounts = plan.amounts(b);
    expect(amounts, [1100, 2075]);
    expect(_sum(amounts), b.dueMinor);
    expect(plan.itemsOf(1), {'l2': 1, 'l3': 1});
  });

  test('equally and by amount add up to the bill', () {
    final b = _bill();
    final eq = GoSplitPlan(method: GoSplitMethod.equally, ways: 3);
    expect(_sum(eq.amounts(b)), b.dueMinor);
    final amt = GoSplitPlan(method: GoSplitMethod.amount)..shares.add(GoShare(name: 'Carys', amountMinor: 1000));
    expect(amt.amounts(b), [1000, b.dueMinor - 1000]);
    expect(amt.labelOf(0), 'Carys');
    expect(amt.itemsOf(0), isEmpty);
  });

  test('once a share is paid, the others still owe what they did', () {
    final whole = _bill().dueMinor;

    final eq = GoSplitPlan(method: GoSplitMethod.equally, ways: 5)..paid.add(0);
    expect(eq.amounts(_bill(paid: whole ~/ 5)), [0, for (var i = 0; i < 4; i++) whole ~/ 5]);

    final amt = GoSplitPlan(method: GoSplitMethod.amount)
      ..shares.add(GoShare(amountMinor: 1000))
      ..paid.add(0);
    expect(amt.amounts(_bill(paid: 1000)), [0, whole - 1000]);

    // Its items are paid on the bill, and are not asked for again.
    final items = GoSplitPlan()
      ..shares.add(GoShare(items: {'l1': 1}))
      ..shares.add(GoShare(items: {'l3': 1}))
      ..paid.add(0);
    final bill = _bill(paid: 550, ofFirst: 1);
    expect(items.amounts(bill), [0, 480, whole - 550 - 480], reason: 'the second of the two is in the pool');
    items.shares[1].items.addAll({'l1': 1, 'l2': 1});
    expect(items.amounts(bill), [0, whole - 550]);
  });
}
