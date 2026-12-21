import 'dart:async';

import 'payment_provider.dart';
import 'teya_provider.dart';
import 'teya_receipt.dart';
import 'teya_sdk.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// Card payments through Teya's own Windows SDK app (teya_sdk.dart), the way
/// Teya require on Windows. With Vesopa's pairing app (2026-12-11) the till
/// shows a pairing code once and the merchant types it on the card machine;
/// after that a payment goes from the till to the SDK app to the card machine.
class TeyaSdkProvider implements TeyaCard {
  TeyaSdkProvider({
    required this.info,
    required this.appVersion,
    this.eposInstanceId,
    this.assignedTerminalId,
    this.terminalName,
    this.onLinked,
    TeyaSdk? sdk,
  }) : _sdk = sdk ?? TeyaSdk.instance;

  /// Told after Teya links this till to a card machine (or reports none), so
  /// the back office shows the same machine.
  final Future<void> Function(Map<String, dynamic>? store, Map<String, dynamic>? terminal)? onLinked;

  final TeyaSdkInfo info;
  final String appVersion;
  final String? eposInstanceId;

  /// The card machine the back office chose for this till, linked in the SDK
  /// before the first payment.
  final String? assignedTerminalId;
  @override
  final String? terminalName;
  final TeyaSdk _sdk;

  @override
  String get brand => tr('Teya');

  @override
  void Function(String url)? onPayLink;

  @override
  String get method => 'card';

  @override
  bool get sandbox => !info.production;

  @override
  String get terminalId =>
      '${_sdk.terminal?['id'] ?? assignedTerminalId ?? ''}';

  @override
  void Function(String? progress, String message)? onProgress;

  @override
  void Function(bool accepted, String message)? onCancelAnswered;

  bool _cancelRequested = false;
  bool _abandoned = false;
  String? _abandonReason;
  String? _running;

  /// How long the till waits before it stops trusting a quiet card machine.
  /// Teya: "a timeout and unblock or retry" when the machine gets nothing
  /// (switched off, flat battery, offline, app closed).
  static Duration notPickedUpNotice = const Duration(seconds: 45);
  static Duration notPickedUpGiveUp = const Duration(seconds: 90);
  static Duration cancelConfirm = const Duration(seconds: 30);
  static Duration stalled = const Duration(minutes: 3);
  Timer? _cancelWatch;

  @override
  void requestCancel() {
    _cancelRequested = true;
    final id = _running;
    if (id == null) return;
    unawaited(() async {
      try {
        final r = await _sdk.call('cancelPayment', {'transactionId': id});
        final result = '${r['result'] ?? ''}';
        if (result == 'CANCELLING_PAYMENT' || result == 'PAYMENT_NOT_YET_CREATED') {
          // The cancel is only a request: if the card machine does not
          // confirm it in time (off, flat, offline), stop waiting and list
          // the payment as not confirmed so nobody is left stuck.
          _cancelWatch?.cancel();
          _cancelWatch = Timer(cancelConfirm, () {
            if (_running == id && !_abandoned) {
              _abandonReason = 'The card machine did not confirm the cancel.';
              _abandoned = true;
            }
          });
        }
        onCancelAnswered?.call(result == 'CANCELLING_PAYMENT', switch (result) {
          'CANCELLING_PAYMENT' => tr('Cancelling on the card machine…'),
          'PAYMENT_NOT_YET_CREATED' => tr('Cancelling before it reaches the card machine…'),
          'PAYMENT_ALREADY_FINISHED' =>
            tr('Too late to cancel: the payment has finished.'),
          'NETWORK_ERROR' =>
            tr('Could not reach Teya to cancel. Check the internet.'),
          _ =>
            tr('The card machine could not cancel now; the payment may still finish.'),
        });
      } catch (e) {
        onCancelAnswered?.call(false, '$e');
      }
    }());
  }

  @override
  void stopWaiting() {
    _cancelRequested = true;
    _abandoned = true;
    final id = _running;
    if (id != null)
      unawaited(
        _sdk
            .call('unsubscribeAll', {'transactionId': id})
            .catchError((_) => <String, dynamic>{}),
      );
  }

  /// Start Teya and make sure the till is signed in and linked to a machine.
  /// Shows Teya's sign-in screens when it is not.
  Future<void> ready({void Function(String)? onStatus}) async {
    await _sdk.start(
      info,
      version: appVersion,
      eposInstanceId: eposInstanceId,
      onStatus: onStatus,
    );
    if (_sdk.terminal == null) {
      onStatus?.call(info.pairing
          ? tr('Pairing code on the Teya window. On the card machine: Menu, POS integrations, turn on Integrated mode, Enter pairing code.')
          : tr('Sign in to Teya on the window that opens…'));
      final r = await _sdk.setup();
      switch (r['response']) {
        case 'SUCCESS':
          if (onLinked != null) {
            try {
              await onLinked!(_sdk.store, _sdk.terminal);
            } catch (_) {}
          }
          break;
        case 'CANCELED':
          throw TeyaSdkException(info.pairing
              ? tr('Pairing was cancelled. Card payments need this till paired with a Teya card machine once.')
              : tr('Teya sign-in was cancelled. Card payments need it once on this till.'));
        default:
          throw TeyaSdkException(
            tr('Teya could not set up this till ({0}).', [r['debugErrorMessage'] ?? r['response'] ?? 'no answer']),
          );
      }
    }
    // Pairing links exactly one machine; the back office's choice applies to
    // the older sign-in route only.
    final want = info.pairing ? '' : (assignedTerminalId ?? '');
    if (want.isNotEmpty && '${_sdk.terminal?['id'] ?? ''}' != want) {
      final r = await _sdk.call('linkTerminal', {'terminalId': want});
      if (r['terminal'] is Map<String, dynamic>) {
        _sdk.terminal = r['terminal'] as Map<String, dynamic>;
      } else {
        throw TeyaSdkException(
          'The card machine chosen in the back office is not in this till\'s Teya store '
          '(${r['failureReason'] ?? 'unknown'}). Check Card Payments, Teya.',
        );
      }
    }
  }

  @override
  Future<PaymentResult> take(
    int amountMinor, {
    String? orderId,
    bool manual = false,
    int cashbackMinor = 0,
  }) async {
    _cancelRequested = false;
    _abandoned = false;
    _abandonReason = null;
    _cancelWatch?.cancel();
    onProgress?.call(null, tr('Starting Teya…'));
    try {
      await ready(onStatus: (s) => onProgress?.call(null, s));
    } catch (e) {
      return PaymentResult(
        approved: false,
        amountMinor: amountMinor,
        message: '$e',
        outcome: CardOutcome.failed,
        acquirerStatus: 'NOT_SENT',
      );
    }
    if (_cancelRequested) {
      return PaymentResult(
        approved: false,
        amountMinor: amountMinor,
        message: tr('Cancelled before it reached the card machine.'),
        outcome: CardOutcome.cancelled,
      );
    }
    final tx =
        'vesopa-${orderId ?? 'sale'}-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
            .replaceAll(RegExp(r'[^A-Za-z0-9_.:-]'), '');
    _running = tx;
    final done = Completer<Map<String, dynamic>>();
    var reached = false;
    var lastSeen = DateTime.now();
    void seen(Map<String, dynamic> s) {
      final type = '${s['type'] ?? ''}';
      if (!type.endsWith('->onPaymentStateChanged') ||
          '${s['transactionId']}' != tx)
        return;
      lastSeen = DateTime.now();
      final progress = (s['inProgressState'] ?? s['state']) as String?;
      if (s['inProgressState'] != null || s['state'] == 'IN_PROGRESS') reached = true;
      onProgress?.call(progress, _message(s));
      if (s['isFinal'] == true && !done.isCompleted) done.complete(s);
    }

    // Teya's test "card machine does not receive the request": if the machine
    // has not picked it up after a while, say so; staff can cancel.
    final quiet = Timer(notPickedUpNotice, () {
      if (!reached && !done.isCompleted) {
        onProgress?.call(
          'PENDING',
          tr('The card machine has not picked up the payment. Check it is on, online and in Integrated mode (Menu, POS integrations), or cancel.'),
        );
      }
    });
    // Still nothing: cancel it so it cannot reach the machine later, and
    // unblock the till (the cancel watch above ends the wait if even the
    // cancel gets no answer).
    final giveUp = Timer(notPickedUpGiveUp, () {
      if (!reached && !done.isCompleted && !_cancelRequested) {
        onProgress?.call(
          'PENDING',
          tr('The card machine never picked up the payment. Cancelling it…'),
        );
        requestCancel();
      }
    });

    final sub = _sdk.notifications.listen(seen);
    try {
      unawaited(
        _sdk
            .call('makePaymentAndSubscribe', {
              'transactionId': tx,
              'amount': amountMinor,
              'tip': 0,
              'currency': 'GBP',
              // The till's own payment screen shows the progress.
              'useTeyaDefaultUi': false,
            }, const Duration(minutes: 10))
            .then(seen)
            .catchError((Object e) {
              if (!done.isCompleted) done.completeError(e);
            }),
      );
      // Stop waiting finishes the wait as "not confirmed".
      final abandon = Completer<Map<String, dynamic>>();
      final poll = Timer.periodic(const Duration(milliseconds: 500), (t) {
        if (_abandoned && !abandon.isCompleted)
          abandon.complete(const {'abandoned': true});
        // Picked up, then silent for minutes (flat battery, app killed,
        // network gone): ask Teya where it got to instead of hanging.
        if (reached &&
            !abandon.isCompleted &&
            DateTime.now().difference(lastSeen) > stalled)
          abandon.complete(const {'stalled': true});
      });
      final Map<String, dynamic> last;
      try {
        last = await Future.any([
          done.future,
          abandon.future,
        ]).timeout(const Duration(minutes: 10));
      } finally {
        poll.cancel();
      }
      if (last['stalled'] == true) {
        final again = await _recover(tx, const Duration(seconds: 30));
        if (again != null) return _result(again, amountMinor, tx);
        return _uncertain(amountMinor, tx, tr('The card machine stopped answering.'));
      }
      if (last['abandoned'] == true) {
        // One quick look: the cancel may have landed just now.
        final again = _abandonReason == null ? null : await _recover(tx, const Duration(seconds: 15));
        if (again != null) return _result(again, amountMinor, tx);
        return _uncertain(
          amountMinor,
          tx,
          _abandonReason ?? tr('Stopped waiting for the card machine.'),
        );
      }
      if (last['state'] == 'COMMUNICATION_FAILED' &&
          last['reason'] != 'COMMUNICATION_FAILED_AUTH_REQUIRED') {
        final again = await _recover(tx);
        if (again != null) return _result(again, amountMinor, tx);
      }
      return _result(last, amountMinor, tx);
    } on TimeoutException {
      final again = await _recover(tx);
      if (again != null) return _result(again, amountMinor, tx);
      return _uncertain(amountMinor, tx, tr('No answer from the card machine.'));
    } catch (e) {
      // Teya's app stopped or the line dropped: ask it where the payment got
      // to before calling it unknown.
      final again = await _recover(tx);
      if (again != null) return _result(again, amountMinor, tx);
      return _uncertain(amountMinor, tx, '$e');
    } finally {
      quiet.cancel();
      giveUp.cancel();
      _cancelWatch?.cancel();
      await sub.cancel();
      _running = null;
    }
  }

  /// Ask Teya's app for a payment's final state again (subscribeToPayment),
  /// restarting the app if it stopped. Null when it cannot say.
  /// A payment left "not confirmed": ask Teya now. Null when it cannot say.
  Future<PaymentResult?> check(String tx, int amountMinor) async {
    final r = await _recover(tx, const Duration(seconds: 30));
    return r == null ? null : _result(r, amountMinor, tx);
  }

  Future<Map<String, dynamic>?> _recover(String tx, [Duration wait = const Duration(minutes: 3)]) async {
    try {
      onProgress?.call(null, tr('Checking with Teya where the payment got to…'));
      await _sdk.start(info, version: appVersion, eposInstanceId: eposInstanceId);
      try {
        await _sdk.call('unsubscribeAll', {'transactionId': tx});
      } catch (_) {}
      final done = Completer<Map<String, dynamic>>();
      final sub = _sdk.notifications.listen((s) {
        if ('${s['transactionId']}' == tx && s['isFinal'] == true && !done.isCompleted) done.complete(s);
      });
      try {
        unawaited(_sdk
            .call('subscribeToPayment', {'transactionId': tx, 'useTeyaDefaultUi': false}, wait)
            .then((r) {
          if (r['isFinal'] == true && !done.isCompleted) done.complete(r);
        }).catchError((Object e) {
          if (!done.isCompleted) done.completeError(e);
        }));
        final r = await done.future.timeout(wait);
        return r['state'] == 'COMMUNICATION_FAILED' ? null : r;
      } finally {
        await sub.cancel();
        try {
          await _sdk.call('unsubscribeAll', {'transactionId': tx});
        } catch (_) {}
      }
    } catch (_) {
      return null;
    }
  }

  PaymentResult _uncertain(
    int amountMinor,
    String tx,
    String why,
  ) => PaymentResult(
    approved: false,
    amountMinor: amountMinor,
    reference: '$teyaRefPrefix$tx',
    sessionId: tx,
    message:
        tr('{0} Check the card machine\'s screen before trying again: the payment may still have gone through.', [why]),
    uncertainty: PaymentUncertainty.checkTerminal,
    outcome: CardOutcome.unknown,
  );

  static String _message(Map<String, dynamic> s) {
    final state = '${s['state'] ?? ''}';
    final reason = '${s['reason'] ?? ''}';
    if (state == 'SUCCESSFUL') return tr('Approved');
    if (state == 'CANCELLING') return tr('Cancelling…');
    if (state == 'CANCELED') {
      return reason == 'CANCELED_BY_EPOS'
          ? tr('Cancelled from the till.')
          : reason == 'EXPIRED'
          ? tr('The payment expired. No money was taken.')
          : tr('Cancelled on the card machine.');
    }
    if (state == 'PROCESSING_FAILED') {
      return switch (reason) {
        'PROCESSING_FAILED_DECLINED_ONLINE' ||
        'PROCESSING_FAILED_DECLINED_OFFLINE' => tr('Card declined.'),
        'PROCESSING_FAILED_TIMEOUT' =>
          tr('The card machine timed out. No money was taken.'),
        _ =>
          tr('Payment failed ({0}). No money was taken.', [reason.toLowerCase().replaceAll('_', ' ')]),
      };
    }
    if (state == 'COMMUNICATION_FAILED') {
      return reason == 'COMMUNICATION_FAILED_AUTH_REQUIRED'
          ? tr('Teya needs you to sign in again on this till (Settings, Teya).')
          : tr('Lost contact with the card machine.');
    }
    return switch ('${s['inProgressState'] ?? ''}') {
      'SENT_TO_PAYMENT_APP' || 'RECEIVED' => tr('Sent to the card machine…'),
      'WAITING_FOR_CARD_ENTRY' => tr('Present card'),
      'INSERT_CARD' => tr('Insert card'),
      'CARD_PRESENTED' => tr('Card read…'),
      'PIN_ENTRY' => tr('Enter PIN'),
      'TIP_SELECTION' => tr('Customer is choosing a tip'),
      'DCC_SELECTION' => tr('Customer is choosing a currency'),
      'APP_SELECTION' => tr('Customer is choosing a card account'),
      'REMOVE_CARD' => tr('Remove card'),
      _ => tr('Waiting for the card machine…'),
    };
  }

  PaymentResult _result(Map<String, dynamic> s, int amountMinor, String tx) {
    final state = '${s['state'] ?? ''}';
    final reason = '${s['reason'] ?? ''}';
    final meta = s['metadata'] is Map ? s['metadata'] as Map : const {};
    final card = meta['card'] is Map ? meta['card'] as Map : const {};
    final gw = '${s['gatewayPaymentId'] ?? ''}';
    if (state == 'COMMUNICATION_FAILED') {
      // Contact was lost; the money may have moved.
      return _uncertain(amountMinor, tx, _message(s));
    }
    final outcome = switch (state) {
      'SUCCESSFUL' => CardOutcome.approved,
      'CANCELED' => CardOutcome.cancelled,
      _ =>
        reason.contains('DECLINED') ? CardOutcome.declined : CardOutcome.failed,
    };
    final reference = '$teyaRefPrefix${gw.isNotEmpty ? gw : tx}';
    final lines = teyaReceiptLines(meta['receiptText']);
    final tip = (s['tip'] as num?)?.toInt() ?? 0;
    if (state == 'SUCCESSFUL') {
      TeyaReceiptInfo.remember(reference, TeyaReceiptInfo(
        cardType: card['brand'] as String?,
        cardLast4: card['last4'] as String?,
        authCode: meta['authorisationCode'] as String?,
        terminalId: '${_sdk.terminal?['id'] ?? ''}',
        terminalName: '${_sdk.terminal?['name'] ?? terminalName ?? ''}',
        gatewayPaymentId: gw.isEmpty ? null : gw,
        lines: lines,
      ));
    }
    return PaymentResult(
      approved: state == 'SUCCESSFUL',
      // Teya's amount includes the tip; the till keeps the sale and the tip apart.
      amountMinor: amountMinor,
      receiptLines: lines,
      reference: reference,
      sessionId: tx,
      message: _message(s),
      outcome: outcome,
      acquirerStatus: reason.isEmpty || reason == 'null'
          ? state
          : '$state $reason',
      gratuityMinor: tip,
      authCode: meta['authorisationCode'] as String?,
      cardLast4: card['last4'] as String?,
      cardType: card['brand'] as String?,
    );
  }

  @override
  Future<({bool ok, String message, String? refundId})> refund(
    String reference,
    int amountMinor,
  ) async {
    final gw = reference.startsWith(teyaRefPrefix)
        ? reference.substring(teyaRefPrefix.length)
        : reference;
    if (!gw.startsWith('tr_')) {
      return (
        ok: false,
        message:
            tr('This payment has no Teya payment id, so it cannot be refunded to the card from here.'),
        refundId: null,
      );
    }
    try {
      await ready();
      final r = await _sdk.call('refundPayment', {
        'gatewayPaymentId': gw,
        'amount': amountMinor,
        'currency': 'GBP',
      }, const Duration(minutes: 2));
      final result = '${r['result'] ?? ''}';
      return (
        ok: result == 'SUCCESS',
        message: switch (result) {
          'SUCCESS' => tr('Refunded to the card.'),
          'AMOUNT_EXCEEDS_ALLOWED' =>
            tr('That is more than is left to refund on this payment.'),
          'INVALID_AMOUNT_OR_PAYMENT_ID' =>
            tr('Teya does not recognise this payment or amount.'),
          'DECLINED' => tr('Teya declined the refund.'),
          'NETWORK_ERROR' =>
            tr('Could not reach Teya. Check the internet and try again.'),
          'CANCELLED' => tr('The refund was cancelled.'),
          _ =>
            tr('The refund failed{0}.', [r['debugErrorMessage'] == null ? '' : ' (${r['debugErrorMessage']})']),
        },
        refundId: r['gatewayRefundId'] as String?,
      );
    } catch (e) {
      return (ok: false, message: '$e', refundId: null);
    }
  }
}
