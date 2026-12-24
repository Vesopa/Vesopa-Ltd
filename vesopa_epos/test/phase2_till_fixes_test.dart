/// Till fixes from the bug hunt of 2026-12-10 (plan phase 2), the parts that
/// are not the Pay screen or the shared bills:
///
///   * a second partial refund uses what is left on a gift card or a card
///     payment, and the cash is what actually went back (id 39);
///   * a timed-out points or gift card spend is not done again on the main
///     till's ledger (id 41);
///   * kitchen tickets are kept on 5xx and timeouts, and a flush never
///     overwrites a ticket queued while it ran (ids 20, 21);
///   * the terminal token goes with kitchen tickets and the sales outbox
///     (plan item 7).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_epos/data/commerce.dart';
import 'package:vesopa_epos/data/kitchen_screens.dart';
import 'package:vesopa_epos/data/local/database.dart';
import 'package:vesopa_epos/data/order_repository.dart';
import 'package:vesopa_epos/data/receipt_repository.dart';
import 'package:vesopa_epos/data/sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a second partial refund (id 39)', () {
    ReceiptDetail receipt({
      required List<ReceiptTender> tenders,
      Map<String, int> cardRefunded = const {},
      int giftRefunded = 0,
    }) =>
        ReceiptDetail(
          summary: ReceiptSummary.fromJson({
            'id': '11111111-1111-4111-8111-111111111111',
            'total_minor': 2000,
            'closed_at': '2026-12-10T12:00:00Z',
          }),
          lines: const [],
          tenders: tenders,
          cardRefundedMinor: cardRefunded,
          giftCardRefundedMinor: giftRefunded,
        );

    test('asks the gift card only for what has not gone back on it', () {
      final first = receipt(tenders: const [
        ReceiptTender(method: 'giftcard', amountMinor: 1000),
        ReceiptTender(method: 'cash', amountMinor: 1000),
      ]);
      expect(first.giftCardLeftMinor, 1000);
      final second = receipt(
        tenders: first.tenders,
        giftRefunded: 1000,
      );
      expect(second.giftCardLeftMinor, 0);
      // £10 back: nothing left on the card, so all of it from the drawer.
      expect(second.refundCashMinor(refundMinor: 1000), 1000);
    });

    test('takes only what is left on a Dojo payment, and the rest is cash', () {
      const dojo = ReceiptTender(method: 'card', amountMinor: 1000, reference: 'pi_1');
      final d = receipt(
        tenders: const [dojo, ReceiptTender(method: 'cash', amountMinor: 1000)],
        cardRefunded: const {'pi_1': 1000},
      );
      expect(d.cardLeftMinor(dojo), 0);
      // The second £10: the card share is nothing, so £10 cash went out --
      // it used to be recorded as £0.00.
      expect(d.refundCashMinor(refundMinor: 1000, cardMinor: 0), 1000);
      // Never more cash than was paid in cash.
      expect(d.refundCashMinor(refundMinor: 1500), 1000);
    });

    test('a server too old to say what went back on gift cards reads 0', () {
      final d = receipt(tenders: const [ReceiptTender(method: 'giftcard', amountMinor: 700)]);
      expect(d.giftCardRefundedMinor, 0);
      expect(d.giftCardLeftMinor, 700);
    });

    test('a gift card with nothing left to give back is not an error', () async {
      final repo = CommerceRepository(
        apiBase: 'https://example.test',
        office: 'venue@example.com',
        client: MockClient((_) async =>
            http.Response(jsonEncode({'error': 'No gift card paid for that sale'}), 409)),
      );
      final back = await repo.reverseGiftCards(orderId: 'sale-1', amountMinor: 1000);
      expect(back.reversedMinor, 0);
    });
  });

  group('the offline ledger after a failed spend (id 41)', () {
    test('a timeout of a spend is not done again on the main till', () {
      final timeout = TimeoutException('slow');
      expect(CommerceRepository.offlineFallbackAllowed(timeout, idempotent: false), isFalse);
      expect(CommerceRepository.offlineFallbackAllowed(
          const SocketException('Connection reset by peer'), idempotent: false), isFalse);
      expect(CommerceRepository.offlineFallbackAllowed(
          http.ClientException('Connection closed before full header was received'), idempotent: false), isFalse);
    });

    test('a connection that never opened still falls back', () {
      expect(CommerceRepository.offlineFallbackAllowed(
          const SocketException('Failed host lookup: backoffice.example'), idempotent: false), isTrue);
      expect(CommerceRepository.offlineFallbackAllowed(
          const SocketException('Connection refused'), idempotent: false), isTrue);
      expect(CommerceRepository.offlineFallbackAllowed(
          http.ClientException('Failed host lookup: x'), idempotent: false), isTrue);
    });

    test('reads, and writes the server knows again, fall back on any network failure', () {
      expect(CommerceRepository.offlineFallbackAllowed(TimeoutException('slow')), isTrue);
      expect(CommerceRepository.offlineFallbackAllowed(const FormatException('bad')), isFalse);
    });
  });

  group('kitchen tickets (ids 20, 21)', () {
    KitchenTicket ticket(String id) => KitchenTicket(
          id: id,
          office: 'venue@example.com',
          orderId: 'order-$id',
          kind: 'fire',
          placedAt: DateTime.now(),
          lines: const [
            KitchenTicketLine(id: 'l1', quantity: 1, name: 'Burger', stations: {'kp1'}),
          ],
        );

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      KitchenScreenSender.resetForTest();
    });

    test('statuses: 5xx, 408 and 429 are tried again; other 4xx are final', () {
      expect(kitchenPostFor(201), KitchenPost.delivered);
      expect(kitchenPostFor(200), KitchenPost.delivered);
      expect(kitchenPostFor(502), KitchenPost.retry);
      expect(kitchenPostFor(503), KitchenPost.retry);
      expect(kitchenPostFor(500), KitchenPost.retry);
      expect(kitchenPostFor(408), KitchenPost.retry);
      expect(kitchenPostFor(429), KitchenPost.retry);
      expect(kitchenPostFor(400), KitchenPost.rejected);
      expect(kitchenPostFor(403), KitchenPost.rejected);
    });

    test('a ticket refused with 502 while the server restarts is kept', () async {
      final sender = KitchenScreenSender(
        apiBase: 'https://example.test',
        office: 'venue@example.com',
        client: MockClient((_) async => http.Response('Bad Gateway', 502)),
      );
      final result = await sender.send(ticket('t1'));
      expect(result.queued, isTrue);
      expect(await sender.pending(), 1);
    });

    test('a ticket queued while a flush is posting is not overwritten', () async {
      final gate = Completer<void>();
      var calls = 0;
      final sender = KitchenScreenSender(
        apiBase: 'https://example.test',
        office: 'venue@example.com',
        terminalToken: 'tok',
        client: MockClient((req) async {
          calls++;
          final id = (jsonDecode(req.body) as Map)['id'];
          if (id == 't1') {
            await gate.future; // the flush is mid-post
            return http.Response('{}', 201);
          }
          return http.Response('down', 503); // t2 fails and is queued
        }),
      );
      // t1 waiting in the queue from earlier.
      final queuedEarlier = KitchenScreenSender(
        apiBase: 'https://example.test',
        office: 'venue@example.com',
        client: MockClient((_) async => http.Response('down', 503)),
      );
      await queuedEarlier.send(ticket('t1'));
      KitchenScreenSender.resetForTest();

      final flushing = sender.flush();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Fired while the flush waits on t1.
      final second = await sender.send(ticket('t2'));
      expect(second.queued, isTrue);
      gate.complete();
      await flushing;

      final prefs = await SharedPreferences.getInstance();
      final left = (jsonDecode(prefs.getString('vesopa_kitchen_queue')!) as List)
          .map((e) => (e as Map)['id'])
          .toList();
      expect(left, ['t2'], reason: 't1 delivered and taken out; t2 kept');
      expect(calls, greaterThanOrEqualTo(2));
    });

    test('a ticket carries the terminal token', () async {
      String? auth;
      final sender = KitchenScreenSender(
        apiBase: 'https://example.test',
        office: 'venue@example.com',
        terminalToken: 'tok-123',
        client: MockClient((req) async {
          auth = req.headers['Authorization'];
          return http.Response('{}', 201);
        }),
      );
      await sender.send(ticket('t3'));
      expect(auth, 'Bearer tok-123');
    });
  });

  group('the sales outbox (plan item 7)', () {
    late AppDatabase db;
    late List<Map<String, String>> seen;
    late List<int> answers;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      seen = [];
      answers = [];
    });

    tearDown(() => db.close());

    // The outbox posts with package:http's top-level functions, so the test
    // hands it a client through runWithClient.
    Future<void> drain({String? token}) async {
      final repo = OrderRepository(db);
      final id = await repo.openOrder();
      await repo.addQuickSale(id, amountMinor: 500, note: 'x');
      await repo.settle(id, 'cash', 500);
      final s = SyncService(
        db,
        apiBase: 'https://example.test',
        wsUrl: 'ws://127.0.0.1:1',
        office: 'venue@example.com',
      )..terminalToken = () => token;
      await http.runWithClient(
        s.flush,
        () => MockClient((req) async {
          seen.add(req.headers);
          return http.Response('{}', answers.isEmpty ? 201 : answers.removeAt(0));
        }),
      );
    }

    test('sends the terminal token with each queued sale', () async {
      await drain(token: 'tok-9');
      expect(seen.single['Authorization'], 'Bearer tok-9');
      expect(await db.select(db.outboxEntries).get(), isEmpty);
    });

    test('and none when the till has none, as before', () async {
      await drain(token: null);
      expect(seen.single['Authorization'], isNull);
    });

    test('a token the server will not take does not hold the sale back', () async {
      answers = [401];
      await drain(token: 'stale');
      expect(seen, hasLength(2));
      expect(seen.last['Authorization'], isNull);
      expect(await db.select(db.outboxEntries).get(), isEmpty);
    });

    test('but a venue that requires the token keeps the sale queued', () async {
      answers = [401];
      final repo = OrderRepository(db);
      final id = await repo.openOrder();
      await repo.addQuickSale(id, amountMinor: 500, note: 'x');
      await repo.settle(id, 'cash', 500);
      final s = SyncService(
        db,
        apiBase: 'https://example.test',
        wsUrl: 'ws://127.0.0.1:1',
        office: 'venue@example.com',
      )..terminalToken = () => 'tok';
      await http.runWithClient(
        s.flush,
        () => MockClient((req) async {
          seen.add(req.headers);
          return http.Response(jsonEncode({'needs_terminal_token': true}), 401);
        }),
      );
      expect(seen, hasLength(1));
      expect(await db.select(db.outboxEntries).get(), hasLength(1));
    });
  });
}
