// Card terminal mode and scan-and-connect: the parts with no screen.

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/modes/device_mode.dart';
import 'package:vesopa_go/modes/terminal_mode_page.dart';
import 'package:vesopa_go/payments/go_terminal.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/ui/pages/link_screen_page.dart';

void main() {
  group('what the terminal tells the till', () {
    test('paid, declined and cancelled are certain', () {
      expect(terminalVerdict(const PaymentOutcome(PayResult.paid)), (status: 'paid', uncertain: false));
      expect(terminalVerdict(const PaymentOutcome(PayResult.declined)), (status: 'declined', uncertain: false));
      expect(terminalVerdict(const PaymentOutcome(PayResult.cancelled)), (status: 'cancelled', uncertain: false));
    });

    test('a payment nobody can vouch for is failed and uncertain, never paid', () {
      expect(terminalVerdict(const PaymentOutcome(PayResult.uncertain)), (status: 'failed', uncertain: true));
      expect(terminalVerdict(const PaymentOutcome(PayResult.unavailable)), (status: 'failed', uncertain: false));
    });
  });

  group('what the till makes of the answer', () {
    test('paid carries the payment id', () {
      final o = terminalOutcome({'status': 'paid', 'payment_id': 'pi_1'});
      expect(o.paid, isTrue);
      expect(o.paymentId, 'pi_1');
    });

    test('expired means nothing was taken', () {
      final o = terminalOutcome({'status': 'expired'});
      expect(o.result, PayResult.unavailable);
      expect(o.message, contains('Nothing was taken'));
    });

    test('failed and uncertain tells the clerk to check before taking it again', () {
      final o = terminalOutcome({'status': 'failed', 'uncertain': true});
      expect(o.result, PayResult.uncertain);
      expect(o.message, contains('Check it'));
    });

    test('failed with a reason shows the reason, and is not paid', () {
      final o = terminalOutcome({'status': 'failed', 'message': 'NFC is off'});
      expect(o.paid, isFalse);
      expect(o.result, PayResult.unavailable);
      expect(o.message, 'NFC is off');
    });

    test('declined and cancelled', () {
      expect(terminalOutcome({'status': 'declined'}).result, PayResult.declined);
      expect(terminalOutcome({'status': 'cancelled'}).result, PayResult.cancelled);
    });
  });

  group('a payment a till sends', () {
    test('needs an id and an amount', () {
      expect(TerminalAsk.fromJson(null), isNull);
      expect(TerminalAsk.fromJson({'id': 'a', 'amount_minor': 0}), isNull);
      final ask = TerminalAsk.fromJson({'id': 'a', 'amount_minor': 1250, 'from': 'Counter', 'cancel': true, 'status': 'started'})!;
      expect(ask.amountMinor, 1250);
      expect(ask.from, 'Counter');
      expect(ask.cancel, isTrue);
      expect(ask.status, 'started');
    });
  });

  group('a screen\'s code', () {
    test('from the QR link, from the letters, with or without the space', () {
      expect(linkCodeFrom('https://go.vesopa.com/link/?c=ABCD2345'), 'ABCD2345');
      expect(linkCodeFrom('abcd 2345'), 'ABCD2345');
      expect(linkCodeFrom('ABCD-2345'), 'ABCD2345');
    });

    test('anything else is not a code', () {
      expect(linkCodeFrom('ABC'), isNull);
      expect(linkCodeFrom('https://example.com/'), isNull);
    });

    test('is read aloud in two groups', () {
      expect(spokenLinkCode('ABCD2345'), 'ABCD 2345');
    });
  });

  test('Card terminal is a mode a device can be given', () {
    expect(DeviceMode.parse('terminal'), DeviceMode.terminal);
    expect(DeviceMode.parse('epos'), DeviceMode.epos);
    expect(DeviceMode.parse('nonsense'), isNull);
    // Every mode a new screen can be let in as is one the device knows.
    for (final (key, _, _, _) in linkModes) {
      expect(DeviceMode.parse(key), isNotNull, reason: key);
    }
  });

  group('a Windows till pairing with the terminal (2026-12-17)', () {
    test('the code is shown in two groups, with the till\'s name and time left', () {
      final p = TerminalPairing.fromJson({'code': '123456', 'till': 'Till 1', 'expires_in': 170})!;
      expect(p.grouped, '123 456');
      expect(p.till, 'Till 1');
      expect(p.expiresIn, 170);
    });

    test('no pairing, an odd code or an ended one shows nothing', () {
      expect(TerminalPairing.fromJson(null), isNull);
      expect(TerminalPairing.fromJson({'code': 'abc', 'till': 'Till 1', 'expires_in': 100}), isNull);
      expect(TerminalPairing.fromJson({'code': '123456', 'till': 'Till 1', 'expires_in': 0}), isNull);
    });

    test('a till with no name is still named', () {
      expect(TerminalPairing.fromJson({'code': '654321', 'expires_in': 30})!.till, 'the till');
    });
  });

  group('a Go till pairing with a Go terminal by code (2026-12-17)', () {
    test('the server\'s pairing becomes this device\'s card terminal', () {
      final c = pairedChoiceOf({'kind': 'go', 'device_id': 'go-2', 'name': 'Bar iPhone', 'online': true})!;
      expect(c.deviceId, 'go-2');
      expect(c.name, 'Bar iPhone');
      expect(pairedChoiceOf({'kind': 'go', 'device_id': 'go-3'})!.name, 'Vesopa Go');
    });

    test('no pairing, or a hardware reader, is not a Go terminal', () {
      expect(pairedChoiceOf(null), isNull);
      expect(pairedChoiceOf({'kind': 'reader', 'device_id': 'r-1'}), isNull);
      expect(pairedChoiceOf({'kind': 'go', 'device_id': ''}), isNull);
    });

    test('only other Go terminals are offered', () {
      final list = goReadersOf([
        {'kind': 'go', 'device_id': 'go-2', 'name': 'Bar'},
        {'kind': 'reader', 'device_id': 'r-1', 'name': 'Box'},
        {'kind': 'go', 'device_id': 'me', 'name': 'This one'},
        'junk',
      ], 'me');
      expect(list.map((r) => r['device_id']), ['go-2']);
      expect(goReadersOf(null, 'me'), isEmpty);
    });
  });

  group('amounts from tills (2026-12-17)', () {
    test('are taken by Vesopa Tap to Pay only, never the venue\'s card machine', () {
      expect(tillPayments(TapApi()), isA<StripeTapToPay>());
    });

    test('the till is told why Tap to Pay is not ready', () {
      expect(tillRefusal('Tap to Pay is not available on this phone.'), 'Tap to Pay is not available on this phone.');
      expect(tillRefusal('Finish Account checks.'), contains('Vesopa Tap to Pay is not ready'));
    });
  });

  group('the terminal\'s back-office settings (2026-12-15)', () {
    test('integrated by default, and when the answer is missing or odd', () {
      expect(TerminalConfig.fromJson(null).mode, 'integrated');
      expect(TerminalConfig.fromJson({'mode': 'nonsense'}).mode, 'integrated');
      expect(TerminalConfig.fromJson(null).takesTills, isTrue);
      expect(TerminalConfig.fromJson(null).keypad, isFalse);
    });

    test('standalone has the keypad and refuses tills; both does either', () {
      final alone = TerminalConfig.fromJson({'mode': 'standalone', 'tips': true});
      expect(alone.keypad, isTrue);
      expect(alone.takesTills, isFalse);
      expect(alone.tips, isTrue);
      final both = TerminalConfig.fromJson({'mode': 'both'});
      expect(both.keypad, isTrue);
      expect(both.takesTills, isTrue);
    });
  });
}
