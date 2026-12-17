// Teya's own SDK on Vesopa Go (2026-12-17): the parts with no device.

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/teya_machine.dart';
import 'package:vesopa_go/payments/teya_sdk_mobile.dart';
import 'package:vesopa_go/ui/pages/licences_page.dart';

void main() {
  group('Teya\'s verdicts, as the certified Windows till reads them', () {
    test('Successful is paid, known by its gateway payment id', () {
      final o = teyaMobileOutcome({'state': 'Successful', 'gatewayPaymentId': 'gw-1', 'transactionId': 't'});
      expect(o.result, PayResult.paid);
      expect(o.paymentId, 'teya:gw-1');
    });

    test('Canceled is cancelled; on the machine it says so', () {
      final o = teyaMobileOutcome({'state': 'Canceled', 'reason': 'CanceledByUser'});
      expect(o.result, PayResult.cancelled);
      expect(o.message, contains('card machine'));
    });

    test('ProcessingFailed is declined with the reason in words', () {
      final o = teyaMobileOutcome({'state': 'ProcessingFailed', 'reason': 'ProcessingFailedDeclinedOnline'});
      expect(o.result, PayResult.declined);
      expect(o.message, 'Declined by the card issuer.');
      expect(teyaReasonWords('TerminalUnreachable'), contains('off or offline'));
    });

    test('CommunicationFailed is not confirmed, never declined', () {
      final o = teyaMobileOutcome({'state': 'CommunicationFailed', 'gatewayPaymentId': 'gw-2'});
      expect(o.result, PayResult.uncertain);
      expect(o.paymentId, 'teya:gw-2');
    });

    test('steps: PIN and cancelling, otherwise on the machine', () {
      expect(teyaMobileStep({'state': 'InProgress', 'inProgress': 'PinEntry'}), PayStep.pin);
      expect(teyaMobileStep({'state': 'Cancelling'}), PayStep.cancelling);
      expect(teyaMobileStep({'state': 'InProgress', 'inProgress': 'WaitingForCardEntry'}), PayStep.onMachine);
    });
  });

  group('when Go may use Teya\'s SDK', () {
    test('pairing credentials the server allows on phones', () {
      final c = TeyaSdkConfig.fromJson({'mode': 'pairing', 'client_id': 'a', 'client_secret': 'b', 'production': false, 'mobile': true});
      expect(c!.usable, isTrue);
      expect(c.production, isFalse);
    });

    test('not when the server has not cleared phones (live, uncertified)', () {
      final c = TeyaSdkConfig.fromJson({'mode': 'pairing', 'client_id': 'a', 'client_secret': 'b', 'production': true});
      expect(c!.usable, isFalse);
    });

    test('not with sign-in credentials, nor without credentials', () {
      expect(TeyaSdkConfig.fromJson({'mode': 'login', 'client_id': 'a', 'client_secret': 'b', 'mobile': true})!.usable, isFalse);
      expect(TeyaSdkConfig.fromJson({'mode': 'pairing', 'mobile': true}), isNull);
      expect(TeyaSdkConfig.fromJson(null), isNull);
    });

    test('the settings carry the SDK block and this device\'s seat id', () {
      final s = TeyaSettings.fromJson({
        'enabled': false,
        'environment': 'sandbox',
        'device_id': 'seat-device-1',
        'sdk': {'mode': 'pairing', 'client_id': 'a', 'client_secret': 'b', 'mobile': true},
        'sdk_link': {'state': 'paired', 'terminal_name': 'Bar'},
      });
      expect(s.sdk!.usable, isTrue);
      expect(s.deviceId, 'seat-device-1');
      expect(s.sdkLink!['terminal_name'], 'Bar');
      // A test machine is not Android or iOS: the back office's route stays.
      expect(s.mobileSdk, TeyaMobileSdk.platformOk);
    });

    test('a pairing reads the store and machine Teya linked', () {
      final p = TeyaPairing.fromJson({
        'store': {'id': 's1', 'name': 'Kitchen'},
        'terminal': {'id': 't1', 'name': 'Bar machine', 'serialNumber': 'SN9'},
      })!;
      expect(p.paired, isTrue);
      expect(p.toServer()['terminal'], {'id': 't1', 'name': 'Bar machine', 'serialNumber': 'SN9'});
      expect(TeyaPairing.fromJson({'store': {'id': 's1'}})!.paired, isFalse);
    });

    test('transaction ids are new each time and short enough for Teya', () {
      final a = TeyaMobileSdk.newTransactionId('bill-123456789012345');
      final b = TeyaMobileSdk.newTransactionId('bill-123456789012345');
      expect(a, isNot(b));
      expect(a.length, lessThanOrEqualTo(40));
      expect(a, startsWith('vgo-bill12345678'));
    });
  });

  group('Licences', () {
    test('Teya: Windows certified with dates, phones in certification', () {
      expect(teyaCertifications.first.status, 'Certified 16 Dec 2026');
      expect(teyaCertifications.first.detail, contains('16 Dec 2027'));
      expect(teyaCertifications.last.status, 'In certification');
    });

    test('every link is https, and the payment SDKs are listed', () {
      expect(legalLinks.every((l) => l.$2.startsWith('https://')), isTrue);
      expect(nativeSdks.map((s) => s.maker), containsAll(['Teya', 'Stripe']));
    });
  });
}
