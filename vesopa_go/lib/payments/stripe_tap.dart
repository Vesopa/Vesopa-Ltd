/// Tap to Pay through Stripe Terminal, for a venue the back office has put on
/// Stripe (Card Payments, Who takes the cards). Every other venue is on Dojo.
///
/// Stripe's SDK provisions any app holding Apple's entitlement, and its test
/// mode has a simulated reader, so the whole flow runs here with no card and no
/// real money while the venue's account is a sandbox one. The server creates
/// each payment on the venue's own account (src/stripe.js): no key on the phone.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform, ValueNotifier, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:mek_stripe_terminal/mek_stripe_terminal.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config/constants.dart' show goAppVersion, iosTapToPayGranted;
import '../data/api.dart';
import 'payment_check.dart';
import 'payment_service.dart';
import 'stripe_machines.dart';
import '../ui/pages/stripe_reader_page.dart' show deviceStripeReader;
import '../ui/tv.dart' show GoDevice;
import 'package:vesopa_go/l10n/tr.dart';

/// The verdict the server gives on a Stripe payment.
PayResult stripeResult(String? status) => switch (status) {
  'succeeded' => PayResult.paid,
  'canceled' => PayResult.cancelled,
  'requires_payment_method' => PayResult.declined,
  _ => PayResult.uncertain,
};

/// The plugin's iPhone errors, as the errors they are (2026-12-23).
///
/// mek_stripe_terminal 5.7.3 names its iOS errors "mek_stripe_terminal" twice
/// over (ExceptionMappings.swift puts the name in front of itself), and its own
/// Dart side only knows the name once. So on an iPhone every Stripe error came
/// through as a raw PlatformException: the clerk read "PlatformException(
/// mek_stripe_terminalmek_stripe_terminal, null, [TerminalExceptionCodeApi…",
/// and nothing that acts on Stripe's codes ([tapProblemWords], the retry, a
/// decline told from a fault) ever ran. Anything else is handed back as it is.
Object stripeError(Object e) {
  if (e is! PlatformException || !e.code.startsWith('mek_stripe_terminal')) return e;
  final d = e.details;
  if (d is! List || d.length < 2 || d.first is! TerminalExceptionCode) return e;
  return TerminalException(
    code: d.first as TerminalExceptionCode,
    message: d[1] as String? ?? '',
    stackTrace: d.length > 2 ? d[2] as String? : null,
    paymentIntent: d.length > 3 && d[3] is PaymentIntent ? d[3] as PaymentIntent : null,
    apiError: d.length > 4 ? d[4] : null,
  );
}

/// [call] on Stripe's SDK, with its errors read by [stripeError].
Future<T> _sdk<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on PlatformException catch (e, st) {
    Error.throwWithStackTrace(stripeError(e), st);
  }
}

/// Stripe's detail behind an SDK error, for the server's log: its API error
/// and the first lines of its native stack (where an "Unexpected failure"
/// says what really went wrong). Never card data: the SDK puts none there.
String tapErrorDetail(TerminalException e) {
  final parts = <String>[
    if (e.apiError != null) 'api: ${e.apiError}',
    if ((e.stackTrace ?? '').trim().isNotEmpty) 'stack: ${e.stackTrace!.trim().split('\n').take(8).join(' | ')}',
  ];
  final s = parts.join(' ; ');
  return s.length > 880 ? s.substring(0, 880) : s;
}

/// What an SDK error means for the sale.
PaymentOutcome stripeFailure(TerminalException e, {String? paymentId, bool beforePayment = false}) {
  final declined =
      e.code == TerminalExceptionCode.declinedByStripeApi || e.code == TerminalExceptionCode.declinedByReader;
  if (declined) {
    return PaymentOutcome(PayResult.declined, paymentId: paymentId, message: tr('The card was declined.'));
  }
  if (e.code == TerminalExceptionCode.canceled) {
    return PaymentOutcome(PayResult.cancelled, paymentId: paymentId);
  }
  // Tap to Pay never got as far as a payment on Stripe (2026-12-17: 5BD3's
  // "Unexpected failure" at connect): no card was read, nothing was taken, and
  // a till must not be told "it may have gone through".
  if (beforePayment) return PaymentOutcome(PayResult.unavailable, message: tapProblemWords(e));
  // Anything else may or may not have reached the card, so it is never "failed".
  return PaymentOutcome(PayResult.uncertain, paymentId: paymentId, message: tapProblemWords(e));
}

/// A Tap to Pay problem that is not the bank's answer, in words the clerk can
/// act on (2026-11-09: an iPhone's Apple Pay on the Kitchen's Android phone
/// timed out, then broke off, and Go only said Stripe's own sentence).
String tapProblemWords(TerminalException e) {
  // An iPhone reads a card at its top edge, an Android phone on its back.
  final hold = defaultTargetPlatform == TargetPlatform.iOS
      ? tr('Hold the card, phone or watch at the top of this iPhone and keep it still until the tick.')
      : tr('Hold the card, phone or watch flat on the back of this device, near the top, and keep it still until the tick.');
  final wallet = tr('On an iPhone or Apple Watch, double-click the side button and look at it (or enter the passcode) first.');
  return switch (e.code) {
    TerminalExceptionCode.cardReadTimedOut => tr('No card or phone was read in time. Nothing was taken. {0} {1}', [hold, wallet]),
    TerminalExceptionCode.cardRemoved ||
    TerminalExceptionCode.cardInsertNotRead ||
    TerminalExceptionCode.cardSwipeNotRead ||
    TerminalExceptionCode.unexpectedReaderError ||
    TerminalExceptionCode.missingEmvData => tr('The card or phone moved away before it was read. Nothing was taken. Try again. {0}', [hold]),
    TerminalExceptionCode.unexpectedSdkError when e.message.contains('reader failure') =>
      tr('The card or phone moved away before it was read. Nothing was taken. Try again. {0} {1}', [hold, wallet]),
    TerminalExceptionCode.tapToPayPinUnavailable =>
      tr('This card needs its PIN and this phone cannot take PINs. Nothing was taken. Use the card machine, or pay with a phone or watch wallet.'),
    TerminalExceptionCode.nfcDisabled => tr('NFC is off on this phone. Turn on NFC in Settings, then try again. Nothing was taken.'),
    TerminalExceptionCode.commandNotAllowedDuringCall => tr('Tap to Pay cannot run during a phone call. End the call and try again. Nothing was taken.'),
    TerminalExceptionCode.notConnectedToInternet ||
    TerminalExceptionCode.internetConnectTimeOut ||
    TerminalExceptionCode.requestTimedOut ||
    TerminalExceptionCode.stripeApiConnectionError ||
    TerminalExceptionCode.internalNetworkError =>
      tr('This phone lost its connection to Vesopa Tap to Pay. Check Wi-Fi or mobile data and check the payment before taking it again.'),
    TerminalExceptionCode.stripeApiError || TerminalExceptionCode.stripeApiResponseDecodingError =>
      tr('Vesopa Tap to Pay had a problem with this payment ({0}). Check the payment before taking it again.', [e.message]),
    TerminalExceptionCode.connectionTokenProviderError || TerminalExceptionCode.sessionExpired =>
      tr('Vesopa Tap to Pay needs to sign in again. Nothing was taken. Try again in a moment.'),
    TerminalExceptionCode.notConnectedToReader || TerminalExceptionCode.readerBusy =>
      tr('Tap to Pay was not ready on this phone. Nothing was taken. Try again.'),
    TerminalExceptionCode.tapToPayUnsupportedDevice ||
    TerminalExceptionCode.tapToPayUnsupportedOperatingSystemVersion =>
      unsupportedPhone,
    TerminalExceptionCode.tapToPayDeviceTampered ||
    TerminalExceptionCode.tapToPayInsecureEnvironment ||
    TerminalExceptionCode.tapToPayDebugNotSupported =>
      tr('Tap to Pay will not run on this phone while developer options, screen sharing or a rooted system are on. Turn them off, or use the card machine.'),
    TerminalExceptionCode.tapToPayReaderTOSAcceptanceCanceled ||
    TerminalExceptionCode.tapToPayReaderTOSNotYetAccepted ||
    TerminalExceptionCode.tapToPayReaderTOSAcceptanceFailed ||
    TerminalExceptionCode.tapToPayReaderTOSAcceptanceRequiresiCloudSignIn =>
      tr('Apple\'s terms for Tap to Pay on iPhone have to be accepted on this iPhone first (signed in to iCloud). A manager does it in Settings, Set up Tap to Pay on iPhone.'),
    TerminalExceptionCode.tapToPayReaderMerchantBlocked ||
    TerminalExceptionCode.tapToPayReaderInvalidMerchant ||
    TerminalExceptionCode.tapToPayReaderAccountDeactivated ||
    TerminalExceptionCode.tapToPayReaderDeviceBanned ||
    TerminalExceptionCode.featureNotEnabledOnAccount =>
      tr('The venue\'s account cannot take Vesopa Tap to Pay on this device right now. Use the card machine and contact Vesopa.'),
    // iOS itself refused (2026-12-23): a build Apple has not allowed to take
    // Tap to Pay, or, rarely, an allowed one until it is opened afresh.
    TerminalExceptionCode.commandNotAllowed => tapInThisBuild
        ? tr('This iPhone did not let Vesopa Go start Tap to Pay. Nothing was taken. Close Vesopa Go completely, open it again and try once more. Until then use the card machine or QR Pay.')
        : noTapInThisBuild,
    TerminalExceptionCode.readerNotAccessibleInBackground =>
      tr('Tap to Pay stopped because Vesopa Go was not on the screen. Nothing was taken. Keep Vesopa Go open and try again.'),
    TerminalExceptionCode.locationServicesDisabled =>
      tr('Tap to Pay needs Location. Switch on Location Services in Settings, allow it for Vesopa Go, then try again. Nothing was taken.'),
    TerminalExceptionCode.tapToPayReaderFailedToPrepare =>
      tr('Tap to Pay could not get this phone ready. Nothing was taken. Check the internet connection and try again in a minute.'),
    TerminalExceptionCode.passcodeNotEnabled => tr('Tap to Pay needs a screen lock (passcode) on this phone. Set one in Settings, then try again.'),
    TerminalExceptionCode.invalidAmount => tr('Card payments must be at least £0.30. Nothing was taken.'),
    _ => tr('{0} Nothing was taken. Try again, or pay another way.', [e.message.trim().isEmpty ? tr('Tap to Pay stopped.') : e.message.trim()]),
  };
}

/// Why Tap to Pay is not offered in this build on an iPhone: Apple allows it
/// app by app, and has not allowed this build (TestFlight's and the App
/// Store's until Apple grants it; the test build for registered iPhones has it).
String get noTapInThisBuild =>
    tr('Tap to Pay on iPhone is waiting for Apple\'s approval, so it is not in this copy of Vesopa Go yet. There is nothing to change on this iPhone. Use the card machine or QR Pay.');

/// Why an iPad never takes Tap to Pay, whatever Apple approves.
String get noTapOnIpad =>
    tr('Tap to Pay on iPhone needs an iPhone XS or later. An iPad cannot take it. Use the card machine or QR Pay on this iPad.');

/// Why Tap to Pay cannot work here before Stripe is even asked: an iPad, or a
/// copy of Go without Apple's permission. Null when it may.
String? get noTapHere => GoDevice.isIpad
    ? noTapOnIpad
    : tapInThisBuild
        ? null
        : noTapInThisBuild;

/// A device that can never take Tap to Pay, said for what it is.
String get unsupportedPhone => defaultTargetPlatform == TargetPlatform.iOS
    ? tr('Tap to Pay on iPhone needs an iPhone XS or later, with iOS up to date and a passcode set. Use the card machine or QR Pay.')
    : tr('This device cannot take Tap to Pay (it needs NFC and an up-to-date system). Use the card machine or QR Pay.');

/// Apple 3.8 and 3.8.1: only a manager sets Tap to Pay up, because that is
/// when Apple's terms are accepted for the venue. Said to anyone else on an
/// iPhone nobody has set up yet.
String get tapNeedsManager =>
    tr('Tap to Pay on iPhone isn\'t set up on this iPhone yet. Ask a manager to set it up in Settings, or to sign on and take this payment.');

/// The venue's reader that takes a payment sent from this device: the one
/// [chosen] here, else one that is on, else the first. Null when it has none
/// a server can drive (stripe_machines.dart).
Map<String, dynamic>? readerFor(Iterable<Map<String, dynamic>> all, String? chosen) {
  final readers = all.where(StripeMachines.serverDriven);
  return readers.where((r) => r['id'] == chosen).firstOrNull ??
      readers.where((r) => r['status'] == 'online').firstOrNull ??
      readers.firstOrNull;
}

class StripeTapToPay implements PaymentService {
  StripeTapToPay(this.api);

  final TapApi api;

  /// The reader delegate only passes on how far set-up has got: Apple's sheet
  /// and the SDK's own Android screen tell the customer what to do.
  static final _delegate = _Delegate();

  Future<void> _init() async {
    if (Terminal.isInitialized) return;
    await _sdk(() => Terminal.init(fetchToken: () async => (await api.stripeConnectionToken())['secret'] as String));
  }

  /// Whether Tap to Pay has been set up on this iPhone for this venue. Stripe
  /// cannot be asked whether Apple's terms were accepted, so what is remembered
  /// is that this iPhone once got ready here. There are no terms on Android, nor
  /// with the sandbox's simulated reader.
  Future<bool> isSetUp() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS || StripeMachines.environment == 'sandbox') return true;
    try {
      return (await SharedPreferences.getInstance()).getBool(_readyKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  String get _readyKey => 'go_ttp_ready_${api.office ?? ''}';

  Future<void> _noteSetUp() async {
    if (_connectedFor?.startsWith('live') != true || await isSetUp()) return;
    try {
      await (await SharedPreferences.getInstance()).setBool(_readyKey, true);
    } catch (_) {}
  }

  /// [manager]: whoever asks may accept Apple's terms, so an iPhone nobody has
  /// set up yet is not a reason.
  @override
  Future<String?> whyUnavailable({bool manager = false}) async {
    final never = noTapHere;
    if (never != null) return never;
    try {
      final config = await api.stripeConfig();
      if (config['enabled'] != true || config['ready'] != true) {
        return tr('This venue\'s Vesopa Tap to Pay account is not ready to take cards yet. Finish Account checks in Settings.');
      }
      await _init();
      final simulated = config['environment'] != 'live';
      StripeMachines.environment = simulated ? 'sandbox' : 'live';
      final ok = await _sdk(() => Terminal.instance.supportsReadersOfType(
            deviceType: DeviceType.tapToPay,
            discoveryConfiguration: TapToPayDiscoveryConfiguration(isSimulated: simulated),
          ));
      tapSupported.value = ok;
      if (!ok) return unsupportedPhone;
      return manager || await isSetUp() ? null : tapNeedsManager;
    } on TapApiError catch (e) {
      return e.message;
    } on TerminalException catch (e) {
      return tapProblemWords(e);
    } catch (e) {
      // Any other error is an answer too: thrown on, the key did nothing.
      return tr('Tap to Pay could not start: {0}', [e]);
    }
  }

  /// The environment and location the connected reader was set up for: a
  /// venue moved from the sandbox to live (2026-11-08) must not keep the old one.
  static String? _connectedFor;

  /// A payment still with the SDK from a try that ended badly: called off
  /// before the next one starts, or the next one waits behind it for ever.
  static CancelableFuture<PaymentIntent>? _inFlight;

  /// Where the reader delegate reports Apple's first-time set-up (terms, then
  /// getting this iPhone ready), so the screen says so instead of sitting still.
  static void Function(PayStep step)? _onSetup;

  /// How far this iPhone's set-up has got, from 0 to 1, as the reader itself
  /// reports it (Apple 3.9.1: a progress screen driven by it). Null while
  /// nothing is reported.
  static final setUpProgress = ValueNotifier<double?>(null);

  /// What happened, for the server's log: every step of a Tap to Pay try, so a
  /// payment that goes wrong on a phone can be followed afterwards. Never card data.
  void _log(String step, {String? id, String? code, String? message, TerminalException? error}) {
    unawaited(() async {
      final device = await _device();
      await api.reportTap({
        'provider': 'stripe',
        'step': step,
        'payment': ?id,
        'code': ?code,
        'message': ?message,
        // 2026-12-17: Stripe's own detail behind an "Unexpected failure", and
        // what the phone is, so the log names the cause.
        if (error != null) 'detail': tapErrorDetail(error),
        ...device,
      });
    }());
  }

  static Map<String, Object?>? _deviceCache;

  /// The phone, for the log: model, Android version and its security patch,
  /// and whether developer options are on (Stripe refuses Tap to Pay then); on
  /// an iPhone its model, iOS and whether this build may take Tap to Pay. And
  /// Go's version on both (2026-12-23: a refusal could not be told from its build).
  static Future<Map<String, Object?>> _device() async {
    if (_deviceCache != null) return _deviceCache!;
    try {
      final i = await const MethodChannel('com.vesopa.go/device').invokeMapMethod<String, Object?>('deviceInfo') ?? const {};
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      _deviceCache = {
        'platform': ios ? 'ios' : 'android',
        'app': goAppVersion,
        if (ios) 'allowed': iosTapToPayGranted,
        'model': i['model'],
        'sdk': i['sdk'],
        'nfc': i['nfc'],
        'android': i['release'],
        'patch': i['securityPatch'],
        'devOptions': i['developerOptions'],
      };
    } catch (_) {
      _deviceCache = const {'app': goAppVersion};
    }
    return _deviceCache!;
  }

  /// Ready Tap to Pay before a sale (Apple's guide: prepare early). The first
  /// time on an iPhone this shows Apple's terms, so then it only starts for a
  /// [manager]: Go readies itself at every opening, for whoever is signed on.
  Future<String?> prepare({void Function(PayStep step)? onStep, bool manager = false}) async {
    // Never where it cannot work: iOS refuses a build Apple has not allowed,
    // every time, and Go asked again at each opening (2026-12-23).
    final never = noTapHere;
    if (never != null) return never;
    if (!manager && !await isSetUp()) return tapNeedsManager;
    _onSetup = onStep;
    try {
      await _connect();
      return null;
    } on TerminalException catch (e) {
      _log('prepare', code: e.code.name, message: e.message, error: e);
      return tapProblemWords(e);
    } on TapApiError catch (e) {
      return e.message;
    } on TimeoutException {
      return tr('Tap to Pay did not get ready in time. Try again.');
    } catch (e) {
      _log('prepare', code: 'exception', message: '$e');
      return tr('Tap to Pay could not start: {0}', [e]);
    } finally {
      _onSetup = null;
    }
  }

  /// Start Tap to Pay again from nothing (owner, 2026-12-17: "if Tap to Pay
  /// needs re-initialisation then give a way in Vesopa Go"): let go of the
  /// reader and Stripe's cached sign-in, then set it up afresh. Null when it is
  /// ready again, else what went wrong, in words.
  Future<String?> reset({void Function(PayStep step)? onStep, bool manager = false}) async {
    final never = noTapHere;
    if (never != null) return never;
    if (!manager && !await isSetUp()) return tapNeedsManager;
    _log('reset');
    await _forget();
    // A set-up still running is the stuck one: the next starts afresh.
    _connecting = null;
    return prepare(onStep: onStep, manager: manager);
  }

  static Future<void> _forget() async {
    final old = _inFlight;
    _inFlight = null;
    if (old != null) {
      try {
        await old.cancel().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    _connectedFor = null;
    if (!Terminal.isInitialized) return;
    try {
      if (await Terminal.instance.getConnectedReader() != null) {
        await Terminal.instance.disconnectReader().timeout(const Duration(seconds: 10));
      }
    } catch (_) {}
    try {
      await Terminal.instance.clearCachedCredentials();
    } catch (_) {}
  }

  /// The set-up now running, shared by everyone who asks meanwhile.
  static Future<void>? _connecting;

  /// One set-up at a time (2026-12-23). Go readies Tap to Pay as it opens; the
  /// location question then puts Go in the background and back, which asked for
  /// a second set-up while the first still waited for the answer, and both
  /// failed ("A request for permissions is already running").
  Future<void> _connect() => shareRun(() => _connecting, (f) => _connecting = f, _connectNow);

  /// [_connectOnce], and once more after a reset when Stripe's SDK fails in a
  /// way a fresh start can cure (its "Unexpected failure", a stale sign-in).
  Future<void> _connectNow() async {
    try {
      await _connectOnce();
    } on TerminalException catch (e) {
      const curable = {
        TerminalExceptionCode.unexpectedSdkError,
        TerminalExceptionCode.connectionTokenProviderError,
        TerminalExceptionCode.sessionExpired,
        TerminalExceptionCode.notConnectedToReader,
      };
      if (!curable.contains(e.code)) rethrow;
      _log('connect-retry', code: e.code.name, message: e.message, error: e);
      await _forget();
      await _connectOnce();
    } finally {
      setUpProgress.value = null;
    }
    await _noteSetUp();
  }

  Future<void> _connectOnce() => _sdk(_connectSteps);

  Future<void> _connectSteps() async {
    await _init();
    final terminal = Terminal.instance;
    final config = await api.stripeConfig();
    final locationId = config['location'] as String?;
    if (locationId == null) throw TapApiError(0, tr('Vesopa Tap to Pay is not set up for this venue yet.'));
    final live = config['environment'] == 'live';
    final want = '${live ? 'live' : 'sandbox'}|$locationId';
    final connected = await terminal.getConnectedReader();
    if (connected != null) {
      // Connected already, by an earlier try that ran past its time limit: keep it.
      if (_connectedFor == null || _connectedFor == want) {
        _connectedFor = want;
        return;
      }
      await terminal.disconnectReader().catchError((Object _) {});
      try {
        await terminal.clearCachedCredentials();
      } catch (_) {}
    } else if (_connectedFor != null && _connectedFor != want) {
      try {
        await terminal.clearCachedCredentials();
      } catch (_) {}
    }

    // Stripe will not start a reader on a phone that has refused location.
    if (!await _locationAllowed()) {
      throw TapApiError(0, tr('Tap to Pay needs the location permission. Allow it in Settings.'));
    }

    _log('connect');
    final readers = await terminal
        .discoverReaders(TapToPayDiscoveryConfiguration(isSimulated: !live))
        .firstWhere((list) => list.isNotEmpty)
        .timeout(const Duration(seconds: 30));
    _onSetup?.call(PayStep.activating);
    // The first time, Apple asks the manager to accept its terms and then gets
    // this iPhone ready, which can take a minute or two.
    await terminal
        .connectReader(
          readers.first,
          configuration: TapToPayConnectionConfiguration(locationId: locationId, readerDelegate: _delegate),
        )
        .timeout(const Duration(seconds: 180));
    _connectedFor = want;
    _log('connected');
  }

  /// Location, asked for once. Another part of Go may be asking at the same
  /// moment (the Vesopa Reader's Bluetooth): wait for that answer, not fail.
  static Future<bool> _locationAllowed() async {
    const where = Permission.locationWhenInUse;
    if (await where.isGranted) return true;
    for (var tries = 0; ; tries++) {
      try {
        return (await where.request()).isGranted;
      } on PlatformException {
        if (tries >= 30) rethrow;
        await Future<void>.delayed(const Duration(seconds: 1));
        if (await where.isGranted) return true;
      }
    }
  }

  @override
  Future<PaymentOutcome> take({
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'tap',
    void Function(PayStep step)? onStep,
    PayControl? control,
    // The Stripe checklist: which test card the sandbox's reader is handed,
    // 'none' for nothing (the clerk cancels). Real sales leave it null.
    String? testCard,
  }) async {
    if (via == 'machine') {
      return _onReader(amountMinor + tipMinor, billRef: billRef, onStep: onStep, control: control, testCard: testCard);
    }
    String? id;
    Timer? watch;
    final stop = Completer<void>();
    bool cancelled() => control?.cancelRequested ?? false;
    try {
      // Cancel works from the first moment: a watch notices the clerk's Cancel.
      watch = Timer.periodic(const Duration(milliseconds: 250), (t) {
        if (cancelled() && !stop.isCompleted) {
          t.cancel();
          stop.complete();
        }
      });
      Future<T> orStop<T>(Future<T> f) => Future.any([f, stop.future.then<T>((_) => throw const _Stopped())]);

      // The last try's payment, if the SDK still holds it.
      final old = _inFlight;
      _inFlight = null;
      if (old != null) {
        try {
          await old.cancel().timeout(const Duration(seconds: 3));
        } catch (_) {}
      }

      onStep?.call(PayStep.preparing);
      _onSetup = onStep;
      await orStop(_connect());
      _onSetup = null;
      // A new attempt every time: a second try on the same bill is a new
      // payment, never the first one handed back by Stripe.
      final attempt = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
      final created = await orStop(api.stripePayment(amountMinor + tipMinor, reference: billRef, attempt: attempt));
      id = '${created['id']}';
      await control?.onRef?.call(id, known: true);
      _log('created', id: id);
      final intent = await orStop(
        _sdk(() => Terminal.instance.retrievePaymentIntent('${created['client_secret']}').timeout(const Duration(seconds: 20))),
      );
      return await _collect(id, intent, stop, onStep);
    } on _Stopped {
      _log('cancelled', id: id);
      return id == null ? const PaymentOutcome(PayResult.cancelled) : await _callOff(id);
    } on TerminalException catch (e) {
      _log('sdk-error', id: id, code: e.code.name, message: e.message, error: e);
      if (id != null) return await _settle(id, sdk: e, cancelledByClerk: cancelled());
      return stripeFailure(e, beforePayment: true);
    } on TimeoutException {
      _log('timeout', id: id);
      if (id != null) return await _callOff(id, message: tr('Tap to Pay did not answer. Nothing was taken. Try again.'));
      return PaymentOutcome(PayResult.unavailable, message: tr('Tap to Pay did not start. Try again.'));
    } on TapApiError catch (e) {
      _log('api-error', id: id, message: e.message);
      return PaymentOutcome(
        id == null ? PayResult.unavailable : PayResult.uncertain,
        paymentId: id,
        message: e.message,
      );
    } catch (e) {
      // Anything else (2026-11-08: an error type nobody expected left the screen
      // waiting for ever): the payment is called off and the screen moves on.
      _log('exception', id: id, message: '$e');
      if (id != null) return await _callOff(id, message: tr('Tap to Pay stopped. Nothing was taken. Try again.'));
      return PaymentOutcome(PayResult.unavailable, message: tr('Tap to Pay could not start. Try again. ({0})', [e]));
    } finally {
      _onSetup = null;
      watch?.cancel();
    }
  }

  /// Collect the card, with the verdict from whichever answers first:
  ///   * the SDK (Apple's sheet: paid, declined, the customer cancelled);
  ///   * Stripe's own record of the payment, read every 2 seconds, so a
  ///     decline or an approval shows even when the SDK never reports it;
  ///   * the clerk's Cancel;
  ///   * Apple's sheet closing (the SDK back to ready) with no answer;
  ///   * two minutes with nothing at all.
  Future<PaymentOutcome> _collect(
    String id,
    PaymentIntent intent,
    Completer<void> stop,
    void Function(PayStep)? onStep,
  ) async {
    onStep?.call(PayStep.waitingForCard);
    final done = Completer<PaymentOutcome>();
    void finish(Future<PaymentOutcome> Function() verdict) {
      if (done.isCompleted) return;
      // Claimed at once so nothing else finishes it meanwhile.
      final c = Completer<PaymentOutcome>();
      done.complete(c.future);
      verdict().then(
        c.complete,
        onError: (Object e) => c.complete(PaymentOutcome(PayResult.uncertain, paymentId: id, message: '$e')),
      );
    }

    final collecting = Terminal.instance.processPaymentIntent(intent, skipTipping: true);
    _inFlight = collecting;
    var sdkDone = false;
    collecting.then(
      (_) {
        sdkDone = true;
        _log('sdk-done', id: id);
        finish(() => _settle(id));
      },
      onError: (Object raw) {
        sdkDone = true;
        final e = stripeError(raw);
        if (e is TerminalException) {
          _log('sdk-error', id: id, code: e.code.name, message: e.message);
          finish(() => _settle(id, sdk: e, cancelledByClerk: stop.isCompleted));
        } else {
          _log('sdk-exception', id: id, message: '$e');
          finish(() => _settle(id, cancelledByClerk: stop.isCompleted));
        }
      },
    );

    // The clerk's Cancel: the SDK is asked to stop, and given 3 seconds to say
    // how it ended before the payment is called off on Stripe.
    unawaited(
      stop.future.then((_) async {
        try {
          await collecting.cancel().timeout(const Duration(seconds: 3));
        } catch (_) {}
        await Future<void>.delayed(const Duration(seconds: 3));
        finish(() => _callOff(id));
      }),
    );

    // Stripe's record. A bank decline that asks for the PIN is not the end:
    // Apple's sheet asks the customer for it and the SDK tries again.
    var declineSeenAt = 0;
    final poll = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (done.isCompleted) return;
      try {
        final s = await api.stripePaymentState(id);
        final status = '${s['status']}';
        final error = s['error'] is Map ? Map<String, dynamic>.from(s['error'] as Map) : null;
        if (status == 'succeeded') return finish(() async => PaymentOutcome(PayResult.paid, paymentId: id));
        if (status == 'processing') onStep?.call(PayStep.confirming);
        if (error != null && status == 'requires_payment_method') {
          if (_pinCodes.contains(error['decline_code']) || _pinCodes.contains(error['code'])) {
            onStep?.call(PayStep.pin);
            return;
          }
          // The SDK normally reports a decline itself; if it has not in 6
          // seconds, Stripe's record decides.
          declineSeenAt = declineSeenAt == 0 ? DateTime.now().millisecondsSinceEpoch : declineSeenAt;
          if (!sdkDone && DateTime.now().millisecondsSinceEpoch - declineSeenAt > 6000) {
            _log('declined-by-record', id: id, code: '${error['decline_code'] ?? error['code']}');
            unawaited(collecting.cancel().catchError((Object _) {}));
            finish(() async => PaymentOutcome(PayResult.declined, paymentId: id, message: declineWords(error)));
          }
        }
      } catch (_) {}
    });

    // Apple's sheet gone (tapped outside it, or closed) with no answer: the SDK
    // is back to ready. After a short grace, Stripe's record decides.
    StreamSubscription<PaymentStatus>? sheet;
    var sawInput = false;
    sheet = Terminal.instance.onPaymentStatusChange.listen((st) {
      if (st == PaymentStatus.waitingForInput || st == PaymentStatus.processing) sawInput = true;
      if (st == PaymentStatus.ready && sawInput && !done.isCompleted) {
        Future<void>.delayed(const Duration(seconds: 4), () {
          if (done.isCompleted || sdkDone) return;
          _log('sheet-closed', id: id);
          unawaited(collecting.cancel().catchError((Object _) {}));
          finish(
            () => _settle(id, message: tr('Tap to Pay was closed before a card was read. Nothing was taken. Try again.')),
          );
        });
      }
    });

    // Nothing at all for two minutes (Apple's sheet gives up after one).
    final limit = Timer(const Duration(seconds: 120), () {
      _log('limit', id: id);
      unawaited(collecting.cancel().catchError((Object _) {}));
      finish(() => _settle(id, message: tr('Tap to Pay did not answer. Nothing was taken. Try again.')));
    });

    try {
      return await done.future;
    } finally {
      poll.cancel();
      limit.cancel();
      await sheet.cancel();
      if (identical(_inFlight, collecting) && sdkDone) _inFlight = null;
    }
  }

  static const _pinCodes = {'online_or_offline_pin_required', 'offline_pin_required', 'online_pin_required'};

  /// How it ended, by Stripe's record: paid stays paid; a decline says why;
  /// anything still open is called off so it can never be taken later.
  Future<PaymentOutcome> _settle(
    String id, {
    TerminalException? sdk,
    bool cancelledByClerk = false,
    String? message,
  }) async {
    Map<String, dynamic>? s;
    try {
      s = await api.stripePaymentState(id);
    } catch (_) {}
    final status = s == null ? null : '${s['status']}';
    if (status == 'succeeded') return PaymentOutcome(PayResult.paid, paymentId: id);
    if (status == 'processing' || status == 'requires_capture') {
      return PaymentOutcome(
        PayResult.uncertain,
        paymentId: id,
        message: tr('The bank is still deciding. Check the payment before taking it again.'),
      );
    }
    final error = s != null && s['error'] is Map ? Map<String, dynamic>.from(s['error'] as Map) : null;
    if (!cancelledByClerk && error != null && !_pinCodes.contains(error['decline_code'])) {
      unawaited(api.stripeCancel(id).catchError((Object _) => <String, dynamic>{}));
      return PaymentOutcome(PayResult.declined, paymentId: id, message: declineWords(error));
    }
    if (!cancelledByClerk && sdk != null) {
      final f = stripeFailure(sdk, paymentId: id);
      if (f.result == PayResult.declined) {
        unawaited(api.stripeCancel(id).catchError((Object _) => <String, dynamic>{}));
        return PaymentOutcome(PayResult.declined, paymentId: id, message: declineWords({'message': sdk.message}));
      }
    }
    return _callOff(
      id,
      message:
          message ??
          (sdk != null && !cancelledByClerk && sdk.code != TerminalExceptionCode.canceled
              ? tapProblemWords(sdk)
              : null),
    );
  }

  /// Call the payment off on Stripe; if it had already gone through, it is paid.
  Future<PaymentOutcome> _callOff(String id, {String? message}) async {
    try {
      final r = await api.stripeCancel(id);
      if (r['status'] == 'canceled') return PaymentOutcome(PayResult.cancelled, paymentId: id, message: message);
    } catch (_) {}
    try {
      final s = await api.stripePaymentState(id);
      final result = stripeResult(s['status'] as String?);
      // [message] says nothing was taken, which nobody knows while it is uncertain.
      return PaymentOutcome(result, paymentId: id, message: result == PayResult.uncertain ? null : message);
    } catch (e) {
      return PaymentOutcome(
        PayResult.uncertain,
        paymentId: id,
        message: tr('Could not reach Vesopa Tap to Pay to check this payment. Check it before taking it again.'),
      );
    }
  }
}

/// A bank's decline in words for the clerk and the customer, with what to do.
String declineWords(Map<String, dynamic> error) {
  // Stripe's own fraud check (Radar) stopped it before the bank saw it: the
  // same card tried again straight away is stopped again (2026-11-09, a
  // Bangladeshi debit card at the Kitchen after its bank's first refusal).
  if (error['blocked'] == true) {
    return tr('Vesopa Tap to Pay stopped this card as too risky after the earlier tries, before the bank saw it. No money was taken. Do not try this card again now: ask for another card, or pay another way.');
  }
  final code = '${error['decline_code'] ?? error['code'] ?? ''}';
  final country = '${error['card_country'] ?? ''}'.toUpperCase();
  final abroad = country.isNotEmpty && country != 'GB';
  final said = switch (code) {
    'insufficient_funds' => tr('Not enough money on this card.'),
    'expired_card' => tr('This card has expired.'),
    'incorrect_pin' || 'invalid_pin' => tr('The PIN was wrong.'),
    'pin_try_exceeded' => tr('Too many wrong PINs on this card.'),
    'lost_card' || 'stolen_card' || 'pickup_card' || 'restricted_card' => tr('The bank will not allow this card.'),
    'transaction_not_allowed' || 'card_not_supported' => tr('This card does not support this kind of payment.'),
    'do_not_honor' || 'generic_decline' => tr('The bank declined the card.'),
    'card_velocity_exceeded' || 'withdrawal_count_limit_exceeded' => tr('The card has reached its limit.'),
    'fraudulent' || 'merchant_blacklist' => tr('The bank declined the card.'),
    _ =>
      (error['message'] as String?)?.trim().isNotEmpty == true ? '${error['message']}' : tr('The bank declined the card.'),
  };
  final foreign = abroad && const {'transaction_not_allowed', 'card_not_supported', 'do_not_honor', 'generic_decline', 'card_declined', 'restricted_card'}.contains(code)
      ? tr(' This card is from abroad ({0}): its bank may need to allow payments in the UK or contactless payments.', [country])
      : '';
  final later = error['advice'] == 'try_again_later' && !abroad ? tr(' The bank says try again later.') : '';
  return tr('{0}{1}{2} No money was taken. Ask for another card, or pay another way.', [said, foreign, later]);
}

/// The run [get] already holds, or a new one from [start], kept by [put] until
/// it ends: whoever asks while it runs gets the same one, and its answer.
@visibleForTesting
Future<void> shareRun(Future<void>? Function() get, void Function(Future<void>?) put, Future<void> Function() start) {
  final running = get();
  if (running != null) return running;
  late final Future<void> mine;
  mine = start().whenComplete(() {
    if (identical(get(), mine)) put(null);
  });
  put(mine);
  return mine;
}

class _Stopped implements Exception {
  const _Stopped();
}

/// The venue's Stripe card reader, driven from the server (an iPad: Apple has
/// no Tap to Pay there). The same card-machine screen as a Dojo machine.
extension on StripeTapToPay {
  Future<PaymentOutcome> _onReader(
    int totalMinor, {
    String? billRef,
    void Function(PayStep step)? onStep,
    PayControl? control,
    String? testCard,
  }) async {
    onStep?.call(PayStep.preparing);
    final Map<String, dynamic> listed;
    try {
      listed = await api.stripeReaders();
    } on TapApiError catch (e) {
      return PaymentOutcome(PayResult.unavailable, message: e.message);
    }
    final all = [for (final r in (listed['readers'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
    // Only a reader Stripe lets a server drive (stripe_machines.dart).
    final reader = readerFor(all, await deviceStripeReader());
    StripeMachines.usable.value = reader != null;
    StripeMachines.environment = listed['environment'] as String? ?? StripeMachines.environment;
    if (reader == null && all.isNotEmpty) {
      return PaymentOutcome(
        PayResult.unavailable,
        message: '${tr('This venue\'s card machine can\'t take a payment sent from Vesopa Go (only a WisePOS E, S700 or S710 can).')} ${otherWaysToPay()}',
      );
    }
    if (reader == null) {
      return PaymentOutcome(
        PayResult.unavailable,
        message: tr('This venue has no Vesopa card machine yet. Add one in Settings, Card machine.'),
      );
    }
    final readerId = '${reader['id']}';
    final ask = control?.askId ?? const Uuid().v4();
    await control?.onRef?.call('$stripeAskPrefix$ask', known: false);
    var id = '';
    try {
      id = '${(await api.stripeReaderPayment(readerId, totalMinor, reference: billRef, id: ask))['id']}';
    } on TapApiError catch (e) {
      if (!answerLost(e)) return PaymentOutcome(PayResult.unavailable, message: e.message);
      final there = await findSent(e, () async => id = '${(await api.stripeAsked(ask))['id'] ?? ''}');
      if (there == false) return PaymentOutcome(PayResult.unavailable, message: e.message);
      if (id.isEmpty) return notKnown('$stripeAskPrefix$ask');
    }
    await control?.onRef?.call('$id@$readerId', known: true);
    onStep?.call(PayStep.onMachine);
    // The sandbox's simulated reader has no customer: hand it Stripe's test card.
    if (reader['simulated'] == true && testCard != 'none') {
      unawaited(
        Future<void>.delayed(
          const Duration(seconds: 2),
          () => api
              .stripeReaderPresent(readerId, card: testCard ?? 'approved')
              .catchError((Object _) => <String, dynamic>{}),
        ),
      );
    }
    return followMachine(
      id: id,
      poll: () => api.stripeReaderPaymentState(id, readerId),
      cancel: () => api.stripeReaderCancel(id, readerId),
      answer: (_) async {},
      onStep: onStep,
      control: control,
    );
  }
}

class _Delegate extends TapToPayReaderDelegate {
  @override
  void onStartInstallingUpdate(ReaderSoftwareUpdate update, Cancellable cancelUpdate) =>
      StripeTapToPay._onSetup?.call(PayStep.activating);

  @override
  void onReportReaderSoftwareUpdateProgress(double progress) => StripeTapToPay.setUpProgress.value = progress.clamp(0, 1).toDouble();

  @override
  void onFinishInstallingUpdate(ReaderSoftwareUpdate? update, TerminalException? exception) {}

  @override
  void onRequestReaderDisplayMessage(ReaderDisplayMessage message) {}

  @override
  void onRequestReaderInput(List<ReaderInputOption> options) {}
}
