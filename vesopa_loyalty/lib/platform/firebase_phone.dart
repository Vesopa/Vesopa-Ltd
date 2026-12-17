/// Mobile numbers proved by Firebase Authentication (2026-10-13).
///
/// Firebase texts the code, to any country, and answers an ID token that the
/// server checks (vesopa_server/src/firebase_phone.js). The native halves are
/// android/.../PhoneBridge.kt and ios/Runner/PhoneBridge.swift. A browser and
/// Windows keep the texted code the server sends itself.
///
/// WHY A FAILED CHECK CARRIES A REASON (2026-12-17). Members typed the code
/// that had arrived and got "could not be checked just now (pn)": Android had
/// read the text itself and spent the code proving the number, then the typed
/// code was tried again on a spent session. The native halves now answer a
/// short reason ([PhoneReason]) instead of a class name, this file keeps every
/// proof it is given so a second try with the same check never fails, and the
/// sign-in page offers a new code at once whenever one would help.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/api.dart';

const _channel = MethodChannel('vesopa_loyalty/phone');

/// The reasons the native halves give, as PlatformException codes.
abstract final class PhoneReason {
  /// The typed code is not the one texted. Try again, or ask for a new one.
  static const wrongCode = 'wrong_code';

  /// The check is spent or timed out: only a new code helps.
  static const expired = 'expired';

  /// Firebase is holding this phone or number back for a while.
  static const tooMany = 'too_many';

  /// No connection.
  static const network = 'network';

  /// Not a mobile number Firebase can text.
  static const badNumber = 'bad_number';

  /// This app is not allowed to text codes (Play Integrity, APNs, the
  /// Firebase project's settings). Retrying cannot fix it: another way in can.
  static const notAllowed = 'not_allowed';

  /// The member closed Firebase's check page.
  static const cancelled = 'cancelled';

  /// Anything else.
  static const failed = 'failed';
}

/// What to tell the member for [reason]. [sending]: the failure came while
/// asking for the text, before any code was sent.
String phoneReasonMessage(String reason, {bool sending = false}) => switch (reason) {
  PhoneReason.wrongCode => 'Wrong code. Check it and try again.',
  PhoneReason.expired => 'That code has expired. Send a new one.',
  PhoneReason.tooMany => 'Too many tries. Wait a few minutes.',
  PhoneReason.network => 'No connection. Check your signal.',
  PhoneReason.badNumber => 'Check the country and the number.',
  PhoneReason.notAllowed => 'Text codes are not working just now. Sign in another way below.',
  PhoneReason.cancelled => 'The check was stopped. Try again.',
  _ => sending ? 'We could not send a code. Try again.' : 'That code did not work. Send a new one.',
};

/// A Firebase check that failed, with why. An [ApiError], so every page that
/// already shows ApiError messages shows these too.
class PhoneCheckError extends ApiError {
  PhoneCheckError(this.reason, {bool sending = false})
    : super(phoneReasonMessage(reason, sending: sending));

  /// Builds one from the native half's answer.
  factory PhoneCheckError.from(PlatformException e, {bool sending = false}) {
    const known = {
      PhoneReason.wrongCode,
      PhoneReason.expired,
      PhoneReason.tooMany,
      PhoneReason.network,
      PhoneReason.badNumber,
      PhoneReason.notAllowed,
      PhoneReason.cancelled,
    };
    return PhoneCheckError(known.contains(e.code) ? e.code : PhoneReason.failed, sending: sending);
  }

  final String reason;

  /// Keep what they typed and let them try again.
  bool get wrongCode => reason == PhoneReason.wrongCode;

  /// No retry or new code fixes it: point to the other ways in.
  bool get useAnotherWay => reason == PhoneReason.notAllowed;

  /// A new code is the next step, so it leads (the code is spent, ran out,
  /// or the check broke). A wrong code keeps "Sign in" leading.
  bool get wantsNewCode => !wrongCode && !useAnotherWay && reason != PhoneReason.badNumber;
}

/// A number Firebase proved: its ID token, for the check [verification] when
/// the native half said which, and the [code] Android read from the text.
@immutable
class PhoneProof {
  const PhoneProof({required this.token, this.verification, this.code});
  final String token;
  final String? verification;
  final String? code;
}

final _proofs = StreamController<PhoneProof>.broadcast();
var _listening = false;

/// Every proof given for a check, by verification id: a second try with the
/// same check (a double tap, a failed server call, Android having proved it
/// first) answers the proof again instead of spending a spent code.
final _kept = <String, ({String token, DateTime at})>{};

/// Firebase ID tokens last an hour; well inside that.
const _keepFor = Duration(minutes: 50);

void _keep(String verification, String token) {
  final now = DateTime.now();
  _kept.removeWhere((_, v) => now.difference(v.at) > _keepFor);
  _kept[verification] = (token: token, at: now);
}

/// The proof already given for [verification], if it is still fresh.
String? firebasePhoneKept(String verification) {
  final kept = _kept[verification];
  if (kept == null) return null;
  if (DateTime.now().difference(kept.at) > _keepFor) {
    _kept.remove(verification);
    return null;
  }
  return kept.token;
}

/// Forgets every kept proof and pending check (tests).
@visibleForTesting
void firebasePhoneForget() {
  _kept.clear();
  pendingPhoneCheck = null;
}

void _listen() {
  if (_listening || !firebasePhoneOnDevice) return;
  _listening = true;
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'proved') return;
    final args = call.arguments as Map?;
    final token = args?['token'] as String?;
    if (token == null || token.isEmpty) return;
    final verification = args?['verification'] as String?;
    if (verification != null && verification.isNotEmpty) _keep(verification, token);
    _proofs.add(PhoneProof(token: token, verification: verification, code: args?['code'] as String?));
  });
}

/// Proofs that come by themselves after the code was sent: Android reads the
/// text and proves the number without the member typing anything.
Stream<PhoneProof> get firebasePhoneProofs {
  _listen();
  return _proofs.stream;
}

/// The same proofs, just their ID tokens (Account > phone uses these).
Stream<String> get firebasePhoneProved => firebasePhoneProofs.map((p) => p.token);

/// Whether this device proves a number with Firebase: the phone apps.
///
/// The owner chose Firebase for every phone (2026-10-25: the Postcoder account
/// had no credit). Android checks the app with Play Integrity and reads the
/// text by itself; the iPhone checks it with a silent push, which needs the
/// APNs key in the Firebase project, and otherwise with a short check page.
bool get firebasePhoneOnDevice =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

/// What starting a check gave: a [verification] to type the code against, or
/// a [token] when the phone proved the number by itself (Android can).
class PhoneCheck {
  const PhoneCheck({this.verification, this.token});
  final String? verification;
  final String? token;
}

/// The sign-in check a code was last sent for, kept outside the page (the
/// sign-in page sets and clears it): when the member leaves for the Messages
/// app and the page is built again, the code they bring back still has its
/// check, and "Send a new code" still has its number.
({String phone, String verification, DateTime sentAt})? pendingPhoneCheck;

/// Thrown when this build cannot prove numbers with Firebase, so the caller
/// falls back to the texted code.
class FirebasePhoneUnavailable implements Exception {}

/// Where Firebase's check page opens when the silent push cannot prove the
/// app: the venue's own address (member.pontardawerfc.com, which passes
/// /__/auth/ through to Firebase: vesopa_server loyalty_host.js), never
/// vesopa.firebaseapp.com (owner, 2026-10-25). Empty: Firebase's own.
const _authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');

/// Text a code to [e164] (+447700900123). Asking again for the same number
/// is a resend (the native half keeps Firebase's resend token per number).
Future<PhoneCheck> firebasePhoneStart(String e164) async {
  _listen();
  final Map<String, dynamic>? answer;
  try {
    answer = await _channel.invokeMapMethod<String, dynamic>('start', {'phone': e164, 'authDomain': _authDomain});
  } on MissingPluginException {
    throw FirebasePhoneUnavailable();
  } on PlatformException catch (e) {
    if (e.code == 'unavailable') throw FirebasePhoneUnavailable();
    throw PhoneCheckError.from(e, sending: true);
  }
  final check = PhoneCheck(
    verification: answer?['verification'] as String?,
    token: answer?['token'] as String?,
  );
  final verification = check.verification;
  if (check.token == null && (verification == null || verification.isEmpty)) {
    throw PhoneCheckError(PhoneReason.failed, sending: true);
  }
  return check;
}

/// The ID token for the code the member typed. A check that was already
/// proved (by Android reading the text, or by an earlier try) answers that
/// proof again rather than failing on a spent code.
Future<String> firebasePhoneConfirm(String verification, String code) async {
  final kept = firebasePhoneKept(verification);
  if (kept != null) return kept;
  if (!RegExp(r'^\d{6}$').hasMatch(code)) throw PhoneCheckError(PhoneReason.wrongCode);
  final String? token;
  try {
    token = await _channel.invokeMethod<String>('confirm', {'verification': verification, 'code': code});
  } on PlatformException catch (e) {
    // Android may have proved it while this try was on its way.
    final proved = firebasePhoneKept(verification);
    if (proved != null) return proved;
    throw PhoneCheckError.from(e);
  }
  if (token == null || token.isEmpty) throw PhoneCheckError(PhoneReason.failed);
  _keep(verification, token);
  return token;
}
