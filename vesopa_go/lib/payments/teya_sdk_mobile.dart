/// Teya card machines through Teya's official SDK on the phone or tablet
/// itself (owner, 2026-12-17: "add Teya to the Android and iOS till").
///
/// The certified Windows till uses Teya's Windows SDK with a pairing code;
/// this is the same on Android (android/.../TeyaBridge.kt) and iOS
/// (ios/Runner/TeyaBridge.swift): Vesopa's pairing app credentials come from
/// the back office (/api/till/teya/config `sdk`), setup shows a code, the
/// merchant types it on the card machine, and from then on this device sends
/// its card payments straight to that machine through Teya.
///
/// Teya certifies each platform on its own. Until Android and iOS are
/// certified the server only offers this (`sdk.mobile`) in Teya's sandbox,
/// and live at The Vesopa Kitchen (vesopa_server src/teya.js
/// mobileSdkAllowed). Everywhere else Go keeps the back office's machine
/// (teya_machine.dart).
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'payment_check.dart' show teyaSdkPrefix;
import 'payment_service.dart';
import 'teya_machine.dart' show teyaRefPrefix;
import 'package:vesopa_go/l10n/tr.dart';

/// Vesopa's Teya app credentials for this venue, as the back office sends them.
@immutable
class TeyaSdkConfig {
  const TeyaSdkConfig({
    required this.mode,
    required this.clientId,
    required this.clientSecret,
    required this.production,
    required this.mobile,
  });

  /// 'pairing' (a code typed on the machine) or 'login' (Teya sign-in).
  final String mode;
  final String clientId;
  final String clientSecret;
  final bool production;

  /// Whether this venue may use Teya's SDK on a phone or tablet yet.
  final bool mobile;

  static TeyaSdkConfig? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['client_id'] ?? ''}';
    final secret = '${j['client_secret'] ?? ''}';
    if (id.isEmpty || secret.isEmpty) return null;
    return TeyaSdkConfig(
      mode: '${j['mode'] ?? ''}',
      clientId: id,
      clientSecret: secret,
      production: j['production'] == true,
      mobile: j['mobile'] == true,
    );
  }

  /// Pairing only: the flow the Windows till was certified with.
  bool get usable => mode == 'pairing' && mobile;
}

/// The store and card machine this device is paired with.
@immutable
class TeyaPairing {
  const TeyaPairing({this.storeId, this.storeName, this.terminalId, this.terminalName, this.serialNumber});

  final String? storeId;
  final String? storeName;
  final String? terminalId;
  final String? terminalName;
  final String? serialNumber;

  bool get paired => terminalId != null && terminalId!.isNotEmpty;

  static TeyaPairing? fromJson(Object? j) {
    if (j is! Map) return null;
    final store = j['store'] is Map ? j['store'] as Map : const {};
    final term = j['terminal'] is Map ? j['terminal'] as Map : const {};
    return TeyaPairing(
      storeId: store['id'] as String?,
      storeName: store['name'] as String?,
      terminalId: term['id'] as String?,
      terminalName: term['name'] as String?,
      serialNumber: term['serialNumber'] as String?,
    );
  }

  /// For the back office (PUT /api/till/teya/sdk-link).
  Map<String, Object?> toServer() => {
        'store': {'id': storeId, 'name': storeName},
        'terminal': {'id': terminalId, 'name': terminalName, 'serialNumber': serialNumber},
      };
}

/// What setup said.
@immutable
class TeyaPairResult {
  const TeyaPairResult({required this.ok, this.pairing, this.reason, this.message});
  final bool ok;
  final TeyaPairing? pairing;

  /// Teya's reason on failure: ServerCommunicationError or UserCanceled.
  final String? reason;
  final String? message;
}

/// What a final Teya payment state means for the bill. Teya's states:
/// Successful, Canceled, ProcessingFailed (declined or the card could not be
/// read) and CommunicationFailed, which nobody can vouch for: "not
/// confirmed", never declined (as on the certified Windows till).
PaymentOutcome teyaMobileOutcome(Map<dynamic, dynamic> s) {
  final gw = '${s['gatewayPaymentId'] ?? ''}';
  final ref = gw.isEmpty ? null : '$teyaRefPrefix$gw';
  final reason = '${s['reason'] ?? ''}';
  switch ('${s['state'] ?? ''}') {
    case 'Successful':
      return PaymentOutcome(PayResult.paid, paymentId: ref ?? '$teyaRefPrefix${s['transactionId'] ?? ''}');
    case 'Canceled':
      return PaymentOutcome(PayResult.cancelled,
          paymentId: ref, message: reason == 'CanceledByUser' ? tr('Cancelled on the card machine.') : tr('Cancelled.'));
    case 'ProcessingFailed':
      return PaymentOutcome(PayResult.declined, paymentId: ref, message: teyaReasonWords(reason));
    case 'CommunicationFailed':
      return PaymentOutcome(PayResult.uncertain,
          paymentId: ref,
          message: tr('Teya lost touch with the card machine. Look at its screen before taking the payment again: it may have gone through.'));
    default:
      return PaymentOutcome(PayResult.uncertain, paymentId: ref, message: tr('No answer from Teya. Check the card machine.'));
  }
}

/// Teya's failure reasons, as a clerk reads them.
String teyaReasonWords(String reason) => switch (reason) {
      'ProcessingFailedDeclinedOnline' || 'ProcessingFailedDeclinedOffline' => tr('Declined by the card issuer.'),
      'ProcessingFailedTimeout' || 'ProcessingFailedCommTimeout' => tr('The card machine timed out. Try again.'),
      'ProcessingFailedConnectionError' => tr('The card machine could not reach the bank. Try again.'),
      'ProcessingFailedCardProcessingError' => tr('The card could not be read. Try again.'),
      'TerminalUnreachable' => tr('The card machine is off or offline. Check it and try again.'),
      'TransactionAlreadyInProgress' => tr('The card machine is busy with another payment.'),
      'UnsupportedCurrency' => tr('The card machine does not take this currency.'),
      'Expired' || 'NotificationExpired' => tr('The card machine did not pick the payment up. Try again.'),
      _ => tr('The card machine could not take it.'),
    };

/// Where a Teya payment in progress has got to, as Go's card screen shows it.
PayStep teyaMobileStep(Map<dynamic, dynamic> s) => switch ('${s['inProgress'] ?? ''}') {
      'PinEntry' => PayStep.pin,
      'Cancelling' => PayStep.cancelling,
      _ => '${s['state']}' == 'Cancelling' ? PayStep.cancelling : PayStep.onMachine,
    };

/// The native bridges, one for Android and iOS.
class TeyaMobileSdk {
  TeyaMobileSdk._();
  static final instance = TeyaMobileSdk._();

  static const _calls = MethodChannel('com.vesopa.go/teya');
  static const _events = EventChannel('com.vesopa.go/teya/events');

  /// Whether this device can run Teya's SDK at all: a phone or tablet
  /// running Android or iOS (not the web showroom, not Windows).
  static bool get platformOk => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// For the back office's record of the pairing.
  static String get platformName => kIsWeb ? 'web' : (Platform.isIOS ? 'iOS' : tr('Android'));

  Stream<Map<dynamic, dynamic>>? _states;
  Stream<Map<dynamic, dynamic>> get states =>
      _states ??= _events.receiveBroadcastStream().where((e) => e is Map).cast<Map<dynamic, dynamic>>();

  String? _started;

  /// Start Teya with the venue's credentials; answers the current pairing.
  Future<TeyaPairing?> start(TeyaSdkConfig c, {required String instanceId}) async {
    final r = await _calls.invokeMethod<Object?>('init', {
      'clientId': c.clientId,
      'clientSecret': c.clientSecret,
      'production': c.production,
      'eposInstanceId': instanceId,
    });
    _started = '${c.clientId}|${c.production}';
    return TeyaPairing.fromJson(r);
  }

  bool get started => _started != null;

  Future<TeyaPairing?> pairing() async => TeyaPairing.fromJson(await _calls.invokeMethod<Object?>('link'));

  /// Teya's own pairing screen: a code for the merchant to type on the machine.
  Future<TeyaPairResult> pair() async {
    final r = await _calls.invokeMethod<Object?>('setup');
    final m = r is Map ? r : const {};
    return TeyaPairResult(
      ok: m['ok'] == true,
      pairing: TeyaPairing.fromJson(m['link']),
      reason: m['reason'] as String?,
      message: m['message'] as String?,
    );
  }

  Future<void> unpair() => _calls.invokeMethod<Object?>('unpair');

  Future<String> logs() async => '${await _calls.invokeMethod<Object?>('logs') ?? ''}';

  Future<Map<dynamic, dynamic>> _call(String method, Map<String, Object?> args) async {
    final r = await _calls.invokeMethod<Object?>(method, args);
    return r is Map ? r : const {};
  }

  /// Refund a Teya payment on its card (Teya's refundPayment). [paymentId] is
  /// the gateway payment id (the bill's reference after `teya:`).
  /// Not [sure]: it may have gone back all the same.
  Future<({bool ok, bool sure, String? refundId, String message})> refund(String paymentId, int amountMinor, {String currency = 'GBP'}) async {
    final r = await _call('refund', {'paymentId': paymentId, 'amount': amountMinor, 'currency': currency});
    final result = '${r['result'] ?? ''}';
    return (
      ok: result == 'Success',
      sure: const {'Success', 'InvalidAmountOrPaymentId', 'AmountExceedsAllowed', 'Declined', 'Cancelled'}.contains(result),
      refundId: r['refundId'] as String?,
      message: switch (result) {
        'Success' => tr('Refunded to the card.'),
        'InvalidAmountOrPaymentId' => tr('Teya does not know that payment or amount.'),
        'AmountExceedsAllowed' => tr('That is more than is left to refund on this payment.'),
        'Declined' => tr('Teya declined the refund.'),
        'NetworkError' => tr('Could not reach Teya. Check the connection and try again.'),
        'Cancelled' => tr('The refund was cancelled.'),
        _ => '${r['message'] ?? 'Teya could not refund it.'}',
      },
    );
  }

  /// A transaction id Teya has not seen: short, unique, readable in Teya's portal.
  static String newTransactionId(String? billRef) {
    final r = Random.secure();
    final tail = List.generate(6, (_) => r.nextInt(36).toRadixString(36)).join();
    final bill = (billRef ?? 'go').replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final id = 'vgo-${bill.length > 12 ? bill.substring(0, 12) : bill}-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}$tail';
    return id;
  }

  /// What became of a payment this device sent as [id] (payment_check.dart):
  /// uncertain while it goes on, null when Teya does not say.
  Future<PaymentOutcome?> whatBecameOf(String id) async {
    final s = await _call('resubscribe', {'transactionId': id});
    if (s['state'] == null) return null;
    return s['final'] == true ? teyaMobileOutcome(s) : const PaymentOutcome(PayResult.uncertain);
  }

  /// Take [amountMinor] (tip included, as the Windows till sends it) on the
  /// paired machine and follow it to Teya's verdict.
  Future<PaymentOutcome> take({
    required int amountMinor,
    String? billRef,
    String currency = 'GBP',
    void Function(PayStep step)? onStep,
    PayControl? control,
    Duration limit = const Duration(minutes: 6),
  }) async {
    onStep?.call(PayStep.preparing);
    final id = newTransactionId(billRef);
    final done = Completer<Map<dynamic, dynamic>>();
    final sub = states.where((s) => s['transactionId'] == id).listen((s) {
      if (s['final'] == true) {
        if (!done.isCompleted) done.complete(s);
      } else {
        onStep?.call(teyaMobileStep(s));
      }
    });
    Timer? watch;
    await control?.onRef?.call('$teyaSdkPrefix$id', known: true);
    try {
      final first = await _call('pay', {'transactionId': id, 'amount': amountMinor, 'tip': 0, 'currency': currency});
      if (first['final'] == true && !done.isCompleted) done.complete(first);
      onStep?.call(PayStep.onMachine);
      var cancelSent = false;
      watch = Timer.periodic(const Duration(milliseconds: 300), (_) async {
        if (control == null || !control.cancelRequested || cancelSent || done.isCompleted) return;
        cancelSent = true;
        onStep?.call(PayStep.cancelling);
        try {
          final c = await _call('cancel', {'transactionId': id});
          // Teya stops it only before the card is read; the state that
          // follows is the verdict either way.
          if (c['result'] != 'CancellingPayment') control.onCancelRefused?.call();
        } catch (_) {
          control.onCancelRefused?.call();
        }
      });
      final last = await done.future.timeout(limit, onTimeout: () async {
        // Teya went quiet: ask once more where this payment is.
        try {
          final again = await _call('resubscribe', {'transactionId': id});
          if (again['final'] == true) return again;
        } catch (_) {}
        return {'transactionId': id, 'state': 'CommunicationFailed'};
      });
      onStep?.call(PayStep.done);
      return teyaMobileOutcome(last);
    } on PlatformException catch (e) {
      // Refused before it reached the machine: nothing was taken.
      return PaymentOutcome(PayResult.unavailable, message: e.message ?? tr('Teya could not start the payment.'));
    } finally {
      watch?.cancel();
      await sub.cancel();
    }
  }
}

/// A Teya venue's card payments through Teya's SDK on this device.
class TeyaMobilePayments implements PaymentService {
  TeyaMobilePayments(this.config, {required this.instanceId, this.currency = 'GBP'});

  final TeyaSdkConfig config;
  final String instanceId;
  final String currency;

  Future<TeyaPairing?> _ready() async => TeyaMobileSdk.instance.start(config, instanceId: instanceId);

  @override
  Future<String?> whyUnavailable() async {
    try {
      final p = await _ready();
      if (p == null || !p.paired) {
        return tr('This device is not paired with a Teya card machine yet. Go to Settings, Teya card machine, and tap Pair.');
      }
      return null;
    } on PlatformException catch (e) {
      return e.message ?? tr('Teya could not start on this device.');
    }
  }

  @override
  Future<PaymentOutcome> take({
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'machine',
    void Function(PayStep step)? onStep,
    PayControl? control,
  }) async {
    final why = await whyUnavailable();
    if (why != null) return PaymentOutcome(PayResult.unavailable, message: why);
    return TeyaMobileSdk.instance.take(
      amountMinor: amountMinor + tipMinor,
      billRef: billRef,
      currency: currency,
      onStep: onStep,
      control: control,
    );
  }
}
