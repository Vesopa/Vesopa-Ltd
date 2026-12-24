import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_epos/data/notifications.dart';
import 'package:vesopa_epos/data/till_activity_toasts.dart';

/// The Windows notifications about other tills (data/till_activity_toasts.dart):
/// what is said, what is never said, and how often.
void main() {
  late List<ActivityToast> shown;
  late Set<String> sentHere;

  TillActivityToasts make() => TillActivityToasts(
    ownName: () => 'Bar',
    isOwnId: sentHere.contains,
    show: shown.add,
  );

  setUp(() {
    shown = [];
    sentHere = {};
  });

  test('a sale on another till is "£4.05 in", with how, where and the table', () {
    make().onMessage({
      'type': 'order.created',
      'id': 'a',
      'terminal': '2',
      'total_minor': 405,
      'table_number': 3,
      'methods': ['card'],
    });
    expect(shown.single.kind, NotifyKind.sale);
    expect(shown.single.title, '£4.05 in');
    expect(shown.single.body, 'Card · Till 2 · T3');
    expect(shown.single.silent, isTrue);
  });

  test("never this till's own, by name or by id", () {
    final t = make();
    t.onMessage({'type': 'order.created', 'id': 'a', 'terminal': 'bar', 'total_minor': 100});
    sentHere.add('r1');
    t.onMessage({'type': 'till.refund', 'id': 'r1', 'terminal': 'Other name', 'amount_minor': 500});
    expect(shown, isEmpty);
  });

  test('without the details (no terminal token) it is "New sale", no figure', () {
    make().onMessage({'type': 'order.created', 'id': 'a', 'terminal': '2'});
    expect(shown.single.title, 'New sale');
    expect(shown.single.body, 'Till 2');
  });

  test('a sale whose total is given as nothing is not news', () {
    make().onMessage({'type': 'order.created', 'id': 'a', 'terminal': '2', 'total_minor': 0});
    expect(shown, isEmpty);
  });

  test('a refund without the details still says where', () {
    fakeAsync((clock) {
      final t = make()..onMessage({'type': 'till.refund', 'terminal': 'Lounge'});
      expect(shown.single.title, 'Refund');
      expect(shown.single.body, 'Lounge');
      t.dispose();
    });
  });

  test('sales after the first are added up, one toast a minute', () {
    fakeAsync((clock) {
      final t = make();
      for (var i = 0; i < 4; i++) {
        t.onMessage({'type': 'order.created', 'id': 's$i', 'terminal': '2', 'total_minor': 1000});
      }
      expect(shown, hasLength(1));
      clock.elapse(const Duration(minutes: 1));
      expect(shown, hasLength(2));
      expect(shown.last.title, '3 sales £30.00 in');
      expect(shown.last.body, 'Till 2');
      // Nothing more came in: nothing more is said.
      clock.elapse(const Duration(minutes: 5));
      expect(shown, hasLength(2));
      t.dispose();
    });
  });

  test('a refund on another till is said at once', () {
    fakeAsync((clock) {
      final t = make()..onMessage({'type': 'till.refund', 'id': 'r', 'terminal': 'Lounge', 'amount_minor': 1250});
      expect(shown.single.kind, NotifyKind.refund);
      expect(shown.single.title, 'Refund £12.50');
      expect(shown.single.body, 'Lounge');
      t.dispose();
    });
  });

  test('small voids are grouped per till for ten minutes; a big one is not', () {
    fakeAsync((clock) {
      final t = make();
      for (final p in [40, 60, 80]) {
        t.onMessage({'type': 'till.void', 'id': 'v$p', 'terminal': '3', 'amount_minor': p});
      }
      t.onMessage({'type': 'till.void', 'id': 'big', 'terminal': '3', 'amount_minor': 250, 'reason': 'Dropped'});
      expect(shown.single.title, 'Void £2.50');
      expect(shown.single.body, 'Till 3 · Dropped');
      clock.elapse(const Duration(minutes: 10));
      expect(shown.last.title, '3 voids £1.80');
      expect(shown.last.body, 'Till 3 · small voids');
      t.dispose();
    });
  });

  test('the defaults: orders and refunds on, sales off', () {
    final n = AppNotifications();
    expect(n.allows(NotifyKind.expressOrder), isTrue);
    expect(n.allows(NotifyKind.refund), isTrue);
    expect(n.allows(NotifyKind.sale), isFalse);
    n.windows = const WindowsNotifyPrefs(enabled: false);
    expect(n.allows(NotifyKind.refund), isFalse);
  });
}
