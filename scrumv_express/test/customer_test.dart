import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrumv_express/customer/data/models.dart';
import 'package:scrumv_express/customer/state/basket.dart';

MenuItem dish(int id, int price, {bool available = true}) =>
    MenuItem(id: id, name: 'Dish $id', priceMinor: price, available: available, outOfStock: false);

void main() {
  group('basket', () {
    test('the same dish the same way is one line', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final b = c.read(basketProvider.notifier);
      const cheese = AddOnOption(plu: 7, name: 'Cheese', priceMinor: 100);
      b.add(BasketLine(item: dish(1, 500), qty: 1, addOns: const [cheese]));
      b.add(BasketLine(item: dish(1, 500), qty: 2, addOns: const [cheese]));
      b.add(BasketLine(item: dish(1, 500), qty: 1, note: 'no onion'));
      expect(c.read(basketProvider).length, 2);
      expect(c.read(basketProvider).first.qty, 3);
      expect(c.read(basketTotalProvider), 3 * 600 + 500);
      expect(c.read(basketCountProvider), 4);
    });

    test('quantity zero removes the line; the cap holds', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final b = c.read(basketProvider.notifier);
      b.add(BasketLine(item: dish(1, 500), qty: 1));
      b.setQty(0, 500);
      expect(c.read(basketProvider).single.qty, BasketNotifier.maxQty);
      b.setQty(0, 0);
      expect(c.read(basketProvider), isEmpty);
    });

    test('dishes sold out since are dropped and named', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final b = c.read(basketProvider.notifier);
      b.add(BasketLine(item: dish(1, 500), qty: 1));
      b.add(BasketLine(item: dish(2, 300), qty: 1));
      final menu = Menu(
        venue: Venue.fromJson(const {}),
        sections: [MenuSection(id: 1, name: 'S', items: [dish(1, 550), dish(2, 300, available: false)])],
      );
      expect(b.reconcile(menu), ['Dish 2']);
      expect(c.read(basketProvider).single.item.priceMinor, 550);
    });

    test('the order line is the shape the server prices', () {
      const l = BasketLine(
        item: MenuItem(id: 4, name: 'x', priceMinor: 1, available: true, outOfStock: false),
        qty: 2,
        addOns: [AddOnOption(plu: 9, name: 'y', priceMinor: 0)],
        note: 'hot',
      );
      expect(l.toJson(), {'item_id': 4, 'qty': 2, 'note': 'hot', 'add_ons': [9]});
    });

    test('add-on rules', () {
      final g = AddOnGroup.fromJson(const {
        'name': 'Sauce', 'min_select': 1, 'max_select': 2,
        'options': [{'plu_id': 1, 'name': 'A', 'price_minor': 0}, {'plu_id': 2, 'name': 'B', 'price_minor': 0}, {'plu_id': 3, 'name': 'C', 'price_minor': 0}],
      });
      expect(addOnProblem([g], {}), 'Choose sauce.');
      expect(addOnProblem([g], {1}), isNull);
      expect(addOnProblem([g], {1, 2, 3}), contains('up to 2'));
    });
  });

  group('delivery', () {
    final info = DeliveryInfo.fromJson(const {
      'available': true, 'radius_miles': 3.1, 'fee_minor': 250, 'free_over_minor': 2500,
      'min_order_minor': 1000, 'minutes': 40, 'pay': {'card': true, 'cash': false},
    });
    test('free over the threshold', () {
      expect(info.feeFor(2499), 250);
      expect(info.feeFor(2500), 0);
      expect(info.payCard, isTrue);
      expect(info.payCash, isFalse);
    });

    test('a tracker is finished only when nothing more will happen', () {
      TrackedOrder t(String status, [String? state]) => TrackedOrder.fromJson({
            'public_id': 'p', 'number': 1, 'status': status, 'total_minor': 100, 'lines': const [],
            if (state != null) 'delivery': {'state': state, 'fee_minor': 0, 'cash_due_minor': 0},
          });
      expect(t('served').finished, isTrue);
      expect(t('served', 'out').finished, isFalse, reason: 'the till served it but the driver is still out');
      expect(t('served', 'delivered').finished, isTrue);
      expect(t('accepted', 'assigned').finished, isFalse);
      expect(t('rejected', 'waiting').finished, isTrue);
    });
  });
}
