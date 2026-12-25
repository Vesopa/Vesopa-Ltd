import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mek_stripe_terminal/mek_stripe_terminal.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/config/constants.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/payments/payment_service.dart';
import 'package:vesopa_go/payments/stripe_machines.dart';
import 'package:vesopa_go/payments/stripe_tap.dart';
import 'package:vesopa_go/ui/tv.dart';

/// The server answers, and then something nobody expected goes wrong.
class _Odd extends TapApi {
  @override
  Future<Map<String, dynamic>> stripeConfig() async => throw StateError('odd');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('only the server saying succeeded is a sale', () {
    expect(stripeResult('succeeded'), PayResult.paid);
    expect(stripeResult('canceled'), PayResult.cancelled);
    expect(stripeResult('requires_payment_method'), PayResult.declined);
    expect(stripeResult('processing'), PayResult.uncertain);
    expect(stripeResult(null), PayResult.uncertain);
  });

  test('a decline and a cancel are told apart', () {
    TerminalException failure(TerminalExceptionCode code) =>
        TerminalException(code: code, message: 'x', stackTrace: null, paymentIntent: null, apiError: null);
    expect(stripeFailure(failure(TerminalExceptionCode.declinedByReader)).result, PayResult.declined);
    expect(stripeFailure(failure(TerminalExceptionCode.declinedByStripeApi)).result, PayResult.declined);
    expect(stripeFailure(failure(TerminalExceptionCode.canceled)).result, PayResult.cancelled);
  });

  test('anything else stays uncertain: the card may have been charged', () {
    final e = TerminalException(
      code: TerminalExceptionCode.unknown,
      message: 'lost',
      stackTrace: null,
      paymentIntent: null,
      apiError: null,
    );
    final out = stripeFailure(e, paymentId: 'pi_1');
    expect(out.result, PayResult.uncertain);
    expect(out.paymentId, 'pi_1');
  });

  // 2026-11-09, the Kitchen's Android phone: an iPhone's Apple Pay timed out,
  // then broke off, and Go only showed Stripe's own sentence.
  test('a wallet not read in time, or moved away, says what to do', () {
    TerminalException e(TerminalExceptionCode code, [String m = '']) =>
        TerminalException(code: code, message: m, stackTrace: null, paymentIntent: null, apiError: null);
    final late = tapProblemWords(e(TerminalExceptionCode.cardReadTimedOut, 'Collection timed out.'));
    expect(late, contains('No card or phone was read in time'));
    expect(late, contains('double-click the side button'));
    expect(late, contains('Nothing was taken'));
    final moved = tapProblemWords(e(
      TerminalExceptionCode.unexpectedSdkError,
      "Collection failed java.lang.IllegalStateException: App Error: SERVER_ERROR 'Transaction failed with unexpected reader failure.'",
    ));
    expect(moved, contains('moved away before it was read'));
    expect(tapProblemWords(e(TerminalExceptionCode.tapToPayPinUnavailable)), contains('PIN'));
    expect(tapProblemWords(e(TerminalExceptionCode.nfcDisabled)), contains('NFC is off'));
    expect(tapProblemWords(e(TerminalExceptionCode.unknown, '')), contains('Nothing was taken'));
  });

  // The clerk on an iPhone was told to hold the card on its back.
  test('where to hold the card is said for the phone it is', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final late = TerminalException(code: TerminalExceptionCode.cardReadTimedOut, message: '', stackTrace: null, paymentIntent: null, apiError: null);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(tapProblemWords(late), contains('at the top of this iPhone'));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(tapProblemWords(late), contains('on the back of this device'));
  });

  // 2026-12-17: 5BD3's "Unexpected failure" at connect, before any payment.
  group('a failure before any payment on Stripe', () {
    TerminalException err(TerminalExceptionCode code, {String? stack, Object? api}) =>
        TerminalException(code: code, message: 'Unexpected failure', stackTrace: stack, paymentIntent: null, apiError: api);

    test('is not "may have gone through": nothing was taken', () {
      final o = stripeFailure(err(TerminalExceptionCode.unexpectedSdkError), beforePayment: true);
      expect(o.result, PayResult.unavailable);
      expect(o.message, contains('Nothing was taken'));
    });

    test('after a payment exists it stays uncertain', () {
      final o = stripeFailure(err(TerminalExceptionCode.unexpectedSdkError), paymentId: 'pi_1');
      expect(o.result, PayResult.uncertain);
    });

    test('a decline is still a decline', () {
      expect(stripeFailure(err(TerminalExceptionCode.declinedByStripeApi), beforePayment: true).result, PayResult.declined);
    });

    test('the log carries Stripe\'s detail, cut short', () {
      final d = tapErrorDetail(err(TerminalExceptionCode.unexpectedSdkError,
          stack: List.generate(20, (i) => 'at com.stripe.Line$i').join('\n'), api: 'no_location'));
      expect(d, contains('api: no_location'));
      expect(d, contains('Line0'));
      expect(d, isNot(contains('Line9')));
      expect(tapErrorDetail(err(TerminalExceptionCode.unexpectedSdkError)), isEmpty);
    });
  });

  // 2026-12-23: what iPhones really sent, from the live log. The plugin writes
  // its name twice on iOS, so its own Dart side let the error through raw.
  group('an iPhone\'s Stripe errors', () {
    setUp(() => debugTapGranted = false);
    tearDown(() {
      debugTapGranted = null;
      debugDefaultTargetPlatformOverride = null;
    });
    PlatformException ios(TerminalExceptionCode code, String message) => PlatformException(
        code: 'mek_stripe_terminalmek_stripe_terminal', details: <Object?>[code, message, null, null, null]);

    test('are read as Stripe\'s errors, not shown raw', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final e = stripeError(ios(TerminalExceptionCode.commandNotAllowed,
          'Operation not permitted. Verify the app has the necessary entitlements and that the application bundle is valid.'));
      expect(e, isA<TerminalException>());
      final words = tapProblemWords(e as TerminalException);
      expect(words, noTapInThisBuild);
      for (final raw in ['PlatformException', 'mek_stripe', 'entitlements', 'bundle']) {
        expect(words, isNot(contains(raw)));
      }
    });

    test('a decline on an iPhone is a decline', () {
      final e = stripeError(ios(TerminalExceptionCode.declinedByStripeApi, 'Declined')) as TerminalException;
      expect(stripeFailure(e, paymentId: 'pi_1').result, PayResult.declined);
    });

    test('Android\'s, and anything that is not Stripe\'s, are left alone', () {
      final other = PlatformException(code: 'ERROR_ALREADY_REQUESTING_PERMISSIONS');
      expect(stripeError(other), same(other));
      final odd = PlatformException(code: 'mek_stripe_terminal.unsupported', message: 'x');
      expect(stripeError(odd), same(odd));
      final state = StateError('x');
      expect(stripeError(state), same(state));
    });

    test('the background, location and set-up faults say what to do', () {
      String w(TerminalExceptionCode c) => tapProblemWords(stripeError(ios(c, 'raw words')) as TerminalException);
      expect(w(TerminalExceptionCode.readerNotAccessibleInBackground), contains('Keep Vesopa Go open'));
      expect(w(TerminalExceptionCode.locationServicesDisabled), contains('Location Services'));
      expect(w(TerminalExceptionCode.tapToPayReaderFailedToPrepare), contains('try again in a minute'));
    });
  });

  test('a build Apple has not allowed never asks iOS, and says so', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GoDevice.debugIpad = false;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      GoDevice.debugIpad = null;
    });
    // No --dart-define=IOS_TAP_TO_PAY here, as in a TestFlight build today. A
    // call to Stripe's plugin or the server would throw in a test.
    final pay = StripeTapToPay(TapApi());
    for (final why in [await pay.whyUnavailable(), await pay.prepare(), await pay.reset()]) {
      expect(why, noTapInThisBuild);
    }
    expect(unsupportedPhone, contains('iPhone XS'));
    debugDefaultTargetPlatformOverride = null;
  });

  // 2026-12-25: an iPad was told it waits for Apple's approval, which will
  // never bring Tap to Pay to it.
  test('an iPad is told it is an iPad, whatever Apple has allowed', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GoDevice.debugIpad = true;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      GoDevice.debugIpad = null;
      debugTapGranted = null;
    });
    final pay = StripeTapToPay(TapApi());
    for (final granted in [false, true]) {
      debugTapGranted = granted;
      expect(tapToPayOnThisPlatform, isFalse);
      expect(await pay.whyUnavailable(manager: true), noTapOnIpad);
      expect(await pay.prepare(manager: true), noTapOnIpad);
      expect(tapName(), 'Tap to Pay');
      expect(tapCopyNote, isNull);
      expect(otherWaysToPay(), 'Use QR Pay or cash.');
    }
    debugDefaultTargetPlatformOverride = null;
  });

  // Apple 3.8: any clerk who opened Go first was shown Apple's terms.
  test('an iPhone nobody has set up is only set up by a manager', () async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GoDevice.debugIpad = false;
    debugTapGranted = true;
    StripeMachines.environment = 'live';
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      GoDevice.debugIpad = null;
      debugTapGranted = null;
      StripeMachines.environment = null;
    });
    final pay = StripeTapToPay(TapApi()..office = 'kitchen@venue.test');
    expect(await pay.isSetUp(), isFalse);
    // Neither the server nor Stripe is asked: a call to them would not say this.
    expect(await pay.prepare(), tapNeedsManager);
    expect(await pay.reset(), tapNeedsManager);
    // Set up here once: from then on it readies itself for everyone.
    SharedPreferences.setMockInitialValues({'go_ttp_ready_kitchen@venue.test': true});
    expect(await pay.isSetUp(), isTrue);
    expect(await (StripeTapToPay(TapApi()..office = 'other@venue.test')).isSetUp(), isFalse, reason: 'the terms are the venue\'s');
    debugDefaultTargetPlatformOverride = null;
  });

  test('Tap to Pay is called what Apple asks on an iPhone, and the copy says which it is', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GoDevice.debugIpad = false;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      GoDevice.debugIpad = null;
      debugTapGranted = null;
      tapSupported.value = null;
    });
    debugTapGranted = true;
    expect(tapName(vesopa: true), 'Tap to Pay on iPhone');
    expect(tapCopyNote, 'This copy has Tap to Pay on iPhone');
    expect(otherWaysToPay(), 'Use Tap to Pay on iPhone, QR Pay or cash.');
    tapSupported.value = false; // an iPhone too old for it
    expect(tapToPayOnThisPlatform, isFalse);
    expect(otherWaysToPay(), 'Use QR Pay or cash.');
    debugTapGranted = false;
    expect(tapCopyNote, 'This copy does not have Tap to Pay on iPhone yet');
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(tapName(vesopa: true), 'Vesopa Tap to Pay');
    expect(tapCopyNote, isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  test('a payment goes to the reader chosen here, else one that is on, else the first', () {
    final all = [
      {'id': 'm2', 'device_type': 'stripe_m2', 'status': 'online'},
      {'id': 'a', 'device_type': 'stripe_s700', 'status': 'offline'},
      {'id': 'b', 'device_type': 'bbpos_wisepos_e', 'status': 'online'},
    ];
    expect(readerFor(all, 'a')?['id'], 'a');
    expect(readerFor(all, null)?['id'], 'b');
    expect(readerFor(all.take(2), null)?['id'], 'a');
    expect(readerFor(all.take(1), 'm2'), isNull, reason: 'Go cannot send a payment to an M2');
  });

  test('one set-up at a time: whoever asks meanwhile gets the same one', () async {
    Future<void>? held;
    var runs = 0;
    var gate = Completer<void>();
    Future<void> ask() => shareRun(() => held, (f) => held = f, () {
          runs++;
          return gate.future;
        });
    final a = ask(), b = ask();
    expect(identical(a, b), isTrue);
    expect(runs, 1);
    gate.complete();
    await Future.wait([a, b]);
    expect(held, isNull, reason: 'done, so the next one starts afresh');
    // A failed one reaches everyone and does not block the next.
    gate = Completer<void>();
    final c = ask(), d = ask();
    gate.completeError(StateError('no'));
    await expectLater(c, throwsStateError);
    await expectLater(d, throwsStateError);
    expect(held, isNull);
    expect(runs, 2);
  });

  // The back office and the logs go by this number: 1.3.11 and 1.3.12 went out
  // calling themselves 1.3.10.
  test('goAppVersion is the version being built', () {
    final v = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
    expect(goAppVersion, v);
  });

  test('an Android with no NFC has no Tap to Pay, but the sandbox\'s pretend reader works on it', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    GoDevice.debugHardware(nfc: false);
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      GoDevice.debugHardware();
      StripeMachines.environment = null;
    });
    expect(tapToPayOnThisPlatform, isFalse);
    expect(unsupportedPhone, contains('NFC'));
    expect(otherWaysToPay(qr: false), contains('Settings, Cards and payments, Send card payments to another device'));
    expect(otherWaysToPay(qr: false, send: false), 'Take cash.');
    StripeMachines.environment = 'sandbox';
    expect(tapToPayOnThisPlatform, isTrue);
  });

  test('an error nobody expected is an answer, not a key that does nothing', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(await StripeTapToPay(_Odd()).whyUnavailable(), contains('could not start'));
    debugDefaultTargetPlatformOverride = null;
  });
}
