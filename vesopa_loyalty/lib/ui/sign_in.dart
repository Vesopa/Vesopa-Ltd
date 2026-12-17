import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/session.dart';
import '../data/signin.dart';
import '../data/venue_style.dart';
import '../platform/native_auth.dart';
import '../platform/passkey.dart';
import '../platform/vesopa_sso.dart';
import 'widgets.dart';
import 'phone_field.dart';
import '../platform/firebase_phone.dart';

/// Signing in, whichever ways the venue offers.
///
/// ONE WAY LEADS AND THE REST ARE UNDERNEATH. The venue picks which leads; the
/// others are always reachable from a row of plain links. A member who has
/// forgotten they set a password must never be stuck on a password box, and a
/// venue that switched to passwords must not strand the members who have none.
///
/// THE APP NEVER DECIDES WHAT IS ALLOWED. It draws what the server said the
/// venue offers, minus anything this device cannot do, and the server checks
/// again on every route. This page is a convenience, not a gate.
class SignInPage extends ConsumerStatefulWidget {
  const SignInPage({super.key});

  @override
  ConsumerState<SignInPage> createState() => _SignInPageState();
}

/// Where in a method's own little flow we are.
enum _Stage { start, code, name }

class _SignInPageState extends ConsumerState<SignInPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _name = TextEditingController();

  /// The mobile number's country (UK by default) and, on the phone apps, the
  /// Firebase check the code is typed against (lib/platform/firebase_phone.dart).
  Country _country = countries.first;
  String? _verification;
  /// When the last text was asked for: a new one is offered a minute later,
  /// or at once when the Firebase check failed ([_phoneFailure]).
  DateTime? _textSentAt;
  /// The number the last code went to: "Send a new code" texts it again.
  String? _sentTo;
  /// Why the last Firebase check of the code on screen failed.
  PhoneCheckError? _phoneFailure;

  /// Which way in is on screen. Set from the venue's policy on first build.
  String? _method;
  var _stage = _Stage.start;
  var _busy = false;
  var _showPassword = false;
  String? _error;
  String? _note;

  StreamSubscription<PhoneProof>? _proved;

  @override
  void initState() {
    super.initState();
    // Coming back from Continue with Vesopa: the code is in the address.
    WidgetsBinding.instance.addPostFrameCallback((_) => _finishVesopa());
    if (firebasePhoneOnDevice) {
      // Android read the text itself: in at once, nothing to type.
      _proved = firebasePhoneProofs.listen(_onProof);
      // Back from reading the text in Messages to a page built afresh: the
      // code that was sent is still the one to type.
      final pending = pendingPhoneCheck;
      if (pending != null && DateTime.now().difference(pending.sentAt) < const Duration(minutes: 10)) {
        _method = 'code_sms';
        _stage = _Stage.code;
        _verification = pending.verification;
        _sentTo = pending.phone;
        _textSentAt = pending.sentAt;
        _note = 'We sent a code to ${pending.phone}.';
      }
    }
  }

  /// Android proved the number from the text by itself (PhoneBridge.kt).
  void _onProof(PhoneProof proof) {
    if (!mounted || _verification == null || _stage != _Stage.code) return;
    if (proof.verification != null && proof.verification != _verification) return;
    final code = proof.code;
    if (code != null && RegExp(r'^\d{6}$').hasMatch(code)) _code.text = code;
    // A Sign in already on its way gets this same proof (firebasePhoneConfirm
    // keeps it), so it cannot fail on the code Android just spent.
    if (_busy) return;
    _run(() => _signInProved(proof.token));
  }

  @override
  void dispose() {
    _proved?.cancel();
    for (final c in [_email, _password, _phone, _code, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  SignInConfig get _config => ref.read(brandProvider).requireValue.signIn;

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } on PasskeyCancelled {
      // Somebody changed their mind. Not an error, and nothing to say.
    } on NativeAuthError catch (e) {
      setState(() => _error = e.message);
    } on PhoneCheckError catch (e) {
      setState(() {
        _error = e.message;
        if (_stage != _Stage.code) return;
        // A new code is offered at once, never after a countdown, and leads
        // whenever it is what helps (firebase_phone.dart wantsNewCode).
        _phoneFailure = e;
        if (!e.wrongCode) _code.clear();
        if (e.useAnotherWay) {
          // No new code will work: back to where the other ways are drawn.
          _stage = _Stage.start;
          _verification = null;
          pendingPhoneCheck = null;
        }
      });
    } on ApiError catch (e) {
      if (e.needsName) {
        setState(() {
          _stage = _Stage.name;
          _note = 'Welcome! You are new here, so tell us your name to join.';
        });
      } else {
        setState(() => _error = e.message);
      }
    } catch (_) {
      setState(() => _error = 'That did not work. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _choose(String method) => setState(() {
    _method = method;
    _stage = _Stage.start;
    _error = null;
    _note = null;
    _code.clear();
    _password.clear();
    _verification = null;
    _phoneFailure = null;
    pendingPhoneCheck = null;
  });

  bool _emailLooksRight(String v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v);

  // ---- The five ways in ------------------------------------------------------

  Future<void> _sendEmailCode() => _run(() async {
    final email = _email.text.trim();
    if (!_emailLooksRight(email)) throw ApiError('Please enter your email address.');
    await ref.read(apiProvider).requestCode(email);
    setState(() {
      _stage = _Stage.code;
      _note = 'We have emailed a six-digit code to $email.';
    });
  });

  Future<void> _verifyEmailCode() => _run(() async {
    final code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) throw ApiError('Enter the six-digit code from the email.');
    final name = _stage == _Stage.name ? _name.text.trim() : null;
    if (_stage == _Stage.name && (name == null || name.isEmpty)) throw ApiError('Please tell us your name.');
    final token = await ref.read(apiProvider).verify(
      email: _email.text.trim(),
      code: code,
      name: name,
      platform: ref.read(configProvider).platform,
    );
    await ref.read(sessionProvider.notifier).signedIn(token);
  });

  Future<void> _signInWithPassword() => _run(() async {
    final email = _email.text.trim();
    if (!_emailLooksRight(email)) throw ApiError('Please enter your email address.');
    if (_password.text.isEmpty) throw ApiError('Please enter your password.');
    final token = await ref.read(apiProvider).signInWithPassword(
      email: email,
      password: _password.text,
      platform: ref.read(configProvider).platform,
    );
    await ref.read(sessionProvider.notifier).signedIn(token);
  });

  Future<void> _sendTextCode() => _run(() async {
    final phone = toInternational(_country, _phone.text);
    if (phone == null) throw ApiError('Please enter your mobile number.');
    await _textCode(phone);
  });

  /// A new code to the same number. Offered at once when a check failed.
  Future<void> _sendNewCode() => _run(() async {
    final phone = _sentTo ?? toInternational(_country, _phone.text);
    if (phone == null) {
      _choose('code_sms');
      return;
    }
    _code.clear();
    await _textCode(phone, again: true);
  });

  Future<void> _textCode(String phone, {bool again = false}) async {
    // The phone apps prove the number with Firebase, any country; a browser,
    // Windows, or a build without Firebase gets the code the server texts.
    final brand = ref.read(brandProvider).requireValue;
    if (firebasePhoneOnDevice && brand.signIn.firebasePhone) {
      try {
        final check = await firebasePhoneStart(phone);
        if (check.token != null) return await _signInProved(check.token!);
        final verification = check.verification!;
        final now = DateTime.now();
        pendingPhoneCheck = (phone: phone, verification: verification, sentAt: now);
        setState(() {
          _verification = verification;
          _sentTo = phone;
          _phoneFailure = null;
          _error = null;
          _textSentAt = now;
          _stage = _Stage.code;
          _note = again ? 'New code sent to $phone.' : 'We sent a code to $phone.';
        });
        return;
      } on FirebasePhoneUnavailable {
        // Fall through to the server's text.
      }
    }
    _verification = null;
    await ref.read(apiProvider).requestSmsCode(phone);
    setState(() {
      _sentTo = phone;
      _phoneFailure = null;
      _textSentAt = DateTime.now();
      _stage = _Stage.code;
      // Deliberately not "we texted you": the server only texts a number it
      // already holds for a member, and saying it did would tell a stranger
      // whether a number is on the venue's books.
      _note = 'If that number is on your membership, a code is on its way.';
    });
  }

  Future<void> _signInProved(String idToken) async {
    final String token;
    try {
      token = await ref.read(apiProvider).signInWithProvedPhone(
        idToken: idToken,
        platform: ref.read(configProvider).platform,
      );
    } on ApiError catch (e) {
      // The number is proved but on no membership here: the other ways in,
      // which the server's message points to, are drawn on the first step.
      if (e.status == 404 && mounted) {
        setState(() {
          _stage = _Stage.start;
          _verification = null;
          _phoneFailure = null;
        });
        pendingPhoneCheck = null;
      }
      rethrow;
    }
    pendingPhoneCheck = null;
    await ref.read(sessionProvider.notifier).signedIn(token);
  }

  Future<void> _verifyTextCode() => _run(() async {
    final verification = _verification;
    if (verification != null) {
      return _signInProved(await firebasePhoneConfirm(verification, _code.text.trim()));
    }
    final token = await ref.read(apiProvider).signInWithSms(
      phone: toInternational(_country, _phone.text) ?? _phone.text.trim(),
      code: _code.text.trim(),
      platform: ref.read(configProvider).platform,
    );
    await ref.read(sessionProvider.notifier).signedIn(token);
  });

  Future<void> _signInWithPasskey() => _run(() async {
    final api = ref.read(apiProvider);
    final email = _email.text.trim();
    final options = await api.passkeyOptions(email: _emailLooksRight(email) ? email : null);
    final result = await passkeyGet(options);
    final token = await api.signInWithPasskey(
      challenge: result.challenge,
      credential: result.credential,
      platform: ref.read(configProvider).platform,
    );
    await ref.read(sessionProvider.notifier).signedIn(token);
  });

  /*
   * APPLE, GOOGLE AND PASSKEYS IN A VENUE'S OWN APP: THE DEVICE'S OWN SHEETS,
   * INTO THE MEMBER'S VESOPA ACCOUNT. The sheet's answer goes to
   * auth.vesopa.com (/oauth/native), which signs in to the same Vesopa account
   * Continue with Vesopa would, and the venue gets it exactly as it does from
   * Vesopa's page. No web page opens, not even for two-step sign-in: its code
   * is asked here (_askSecondFactor).
   */

  /// Sign in with Apple: Apple's own sheet.
  Future<void> _signInWithApple() => _run(() async {
    final answer = await NativeAuth.apple();
    if (answer == null) return;
    await _nativeVesopa({'provider': 'apple', 'id_token': answer.token, 'name': ?answer.name}, idp: 'apple');
  });

  /// Google's own sign-in sheet, as Google's SDK shows it.
  Future<void> _signInWithGoogle() => _run(() async {
    final idToken = await NativeAuth.googleIdToken();
    if (idToken == null) return;
    await _nativeVesopa({'provider': 'google', 'id_token': idToken}, idp: 'google');
  });

  /// The device's own passkey prompt, for the member's Vesopa passkey. One
  /// made for this venue's own sign-in (an older one, on loyalty.vesopa.com)
  /// is tried when there is no Vesopa one on the device.
  Future<void> _signInWithVesopaPasskey() => _run(() async {
    final api = ref.read(apiProvider);
    Future<void> venuePasskey() async {
      final venue = await passkeyGet(await api.passkeyOptions());
      final token = await api.signInWithPasskey(
        challenge: venue.challenge,
        credential: venue.credential,
        platform: ref.read(configProvider).platform,
      );
      await ref.read(sessionProvider.notifier).signedIn(token);
    }

    // A passkey added on this device from Account > Signing in is the venue's
    // own: ask for that one first (lib/platform/passkey.dart says why).
    // The club's own passkey (pontardawerfc.com, shared with its members'
    // website) first; Vesopa's when there is none on the device.
    const clubPasskeys = String.fromEnvironment('VENUE_PASSKEY_API') != '';
    if (_config.usable.contains('passkey') && (clubPasskeys || await venuePasskeyHere())) {
      try {
        return await venuePasskey();
      } on NativeAuthError catch (e) {
        if (e.code != 'none') rethrow;
      }
    }
    final options = await vesopaPasskeyOptions();
    final PasskeyResult result;
    try {
      result = await NativeAuth.passkeyGet(options);
    } on NativeAuthError catch (e) {
      if (e.code == 'none' && _config.usable.contains('passkey')) return venuePasskey();
      rethrow;
    }
    await _nativeVesopa(
      {'provider': 'passkey', 'credential': result.credential, 'challenge': result.challenge},
      idp: 'passkey',
    );
  });

  Future<void> _nativeVesopa(Map<String, Object?> proof, {required String idp}) async {
    final answer = await nativeVesopaSignIn(proof, consent: _askConsent, secondFactor: _askSecondFactor);
    if (answer != null) await _completeVesopa(answer);
  }

  /// Two-step sign-in, in the app: the code from the authenticator app, a
  /// texted code, or a recovery code. Null when they gave up.
  Future<({String method, String code})?> _askSecondFactor({
    required List<String> methods,
    required String phoneHint,
    required Future<bool> Function() sendText,
    String? error,
  }) async {
    if (!mounted || methods.isEmpty) return null;
    var method = methods.first;
    var sent = false;
    var problem = error;
    final code = TextEditingController();
    String label(String m) => switch (m) {
      'totp' => 'Use my authenticator app',
      'sms' => 'Text me a code${phoneHint.isEmpty ? '' : ' ($phoneHint)'}',
      _ => 'Use a recovery code',
    };
    try {
      return await showAdaptiveDialog<({String method, String code})>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialog) {
            final prompt = switch (method) {
              'totp' => 'Enter the six-digit code from your authenticator app.',
              'sms' => sent
                  ? 'Enter the code we texted to $phoneHint.'
                  : 'We will text a code to the number on your Vesopa account.',
              _ => 'Enter one of your Vesopa recovery codes.',
            };
            final needsSend = method == 'sms' && !sent;
            return AlertDialog.adaptive(
              title: const Text('Two-step sign-in'),
              content: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(prompt),
                    if (!needsSend) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: code,
                        autofocus: true,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        keyboardType: method == 'recovery' ? TextInputType.text : TextInputType.number,
                        textCapitalization: TextCapitalization.characters,
                        decoration: InputDecoration(
                          hintText: method == 'recovery' ? 'Recovery code' : '123456',
                          errorText: problem,
                          errorMaxLines: 3,
                        ),
                      ),
                    ] else if (problem != null) ...[
                      const SizedBox(height: 8),
                      Text(problem!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ],
                    for (final other in methods.where((m) => m != method))
                      TextButton(
                        onPressed: () => setDialog(() {
                          method = other;
                          problem = null;
                          code.clear();
                        }),
                        child: Text(label(other)),
                      ),
                  ],
                ),
              ),
              actions: [
                DialogAction(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                DialogAction(
                  primary: true,
                  onPressed: needsSend
                      ? () async {
                          final ok = await sendText();
                          setDialog(() {
                            sent = ok;
                            problem = ok ? null : 'We could not send that text. Try another way.';
                          });
                        }
                      : () {
                          final typed = code.text.trim();
                          if (typed.isEmpty) return setDialog(() => problem = 'Please enter the code.');
                          Navigator.pop(context, (method: method, code: typed));
                        },
                  child: Text(needsSend ? 'Send code' : 'Continue'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      code.dispose();
    }
  }

  /// The first time only: what the venue's app will see of the Vesopa account,
  /// asked here rather than on a web page.
  Future<bool> _askConsent(String app, List<({String title, String description})> scopes) async {
    if (!mounted) return false;
    final venue = ref.read(brandProvider).value?.name ?? app;
    final allowed = await showAdaptiveDialog<bool>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: Text('Use your Vesopa account with $venue?'),
        content: Text([
          '$venue will see:',
          for (final s in scopes) if (s.title.isNotEmpty) '• ${s.title}',
          '',
          'You can stop this at any time in your Vesopa account.',
        ].join('\n')),
        actions: [
          DialogAction(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          DialogAction(primary: true, onPressed: () => Navigator.pop(context, true), child: const Text('Allow')),
        ],
      ),
    );
    return allowed ?? false;
  }

  /// [idp] goes straight to one way in at Vesopa (Apple, Google, the phone,
  /// a passkey) instead of Vesopa's own page of choices.
  Future<void> _startVesopa([String? idp]) => _run(() async {
    final brand = ref.read(brandProvider).requireValue;
    final answer = await startVesopaSignIn(
      slug: ref.read(configProvider).slug,
      venue: brand.name,
      idp: idp,
    );
    // Null on the web: the page has left for auth.vesopa.com and the answer
    // arrives in the address when it comes back.
    if (answer != null) await _completeVesopa(answer);
  });

  /// Back from Vesopa with a code in the address. Runs once, on first build.
  Future<void> _finishVesopa() async {
    final pending = takeVesopaAnswer();
    if (pending == null) return;
    await _run(() => _completeVesopa(pending));
  }

  Future<void> _completeVesopa(VesopaAnswer answer) async {
    if (answer.error != null) {
      setState(() {
        // A venue's own app stays where it was: its Vesopa buttons are native.
        if (!NativeAuth.enabled) _method = 'vesopa';
        _error = answer.error;
      });
      return;
    }
    if (answer.isEmpty) return;
    final token = await ref.read(apiProvider).signInWithVesopa(
      code: answer.code,
      verifier: answer.code == null ? null : answer.verifier,
      redirectUri: answer.code == null ? null : answer.redirectUri,
      idToken: answer.idToken,
      platform: ref.read(configProvider).platform,
    );
    await ref.read(sessionProvider.notifier).signedIn(token);
  }
  // ---- What the primary button does right now --------------------------------

  /// What a full code in the box does: always signs in, whatever leads.
  VoidCallback get _codeSignIn => (_method ?? _config.leads) == 'code_sms' ? _verifyTextCode : _verifyEmailCode;

  ({String label, VoidCallback action})? get _primary {
    final method = _method ?? _config.leads;
    if (_stage == _Stage.name) return (label: 'Join', action: _verifyEmailCode);
    if (_stage == _Stage.code) {
      if (method != 'code_sms') return (label: 'Sign in', action: _verifyEmailCode);
      // The code is spent, ran out or the check broke: a new one leads.
      if (_phoneFailure?.wantsNewCode ?? false) return (label: 'Send a new code', action: _sendNewCode);
      return (label: 'Sign in', action: _verifyTextCode);
    }
    return switch (method) {
      'password' => (label: 'Sign in', action: _signInWithPassword),
      'code_sms' => (label: 'Text me a code', action: _sendTextCode),
      'passkey' => (label: 'Use a passkey', action: _signInWithPasskey),
      'vesopa' => (label: 'Continue with Vesopa', action: _startVesopa),
      _ => (label: 'Email me a code', action: _sendEmailCode),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!VenueStyle.enabled) return _page(context);
    // A venue app signs in on its club colour, moving, whatever the device's
    // mode: white words and a white button on the club's red, as the crest
    // and the splash before it.
    final brand = ref.watch(brandProvider).requireValue;
    // Every colour on it chosen to read on that red (VenueStyle.onClub).
    return Theme(
      data: VenueStyle.onClub(VenueStyle.forBrightness(brand, Brightness.dark).theme()),
      child: ClubGradient(child: Builder(builder: _page)),
    );
  }

  Widget _page(BuildContext context) {
    final brand = ref.watch(brandProvider).requireValue;
    final theme = Theme.of(context);
    final config = brand.signIn;
    final method = _method ?? config.leads;
    final primary = _primary!;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              // A little wider than before: the password row and the "or" list
              // want the room, and on a laptop a 420px column looked like a
              // phone screenshot dropped into the middle of a page.
              constraints: const BoxConstraints(maxWidth: 460),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Entrance(rise: 26, child: VenueLogo(brand: brand, size: 96)),
                    const SizedBox(height: 20),
                    Entrance(
                      delay: const Duration(milliseconds: 90),
                      child: Text(
                        brand.name,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Entrance(
                      delay: const Duration(milliseconds: 170),
                      child: Text(brand.welcome, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                    ),
                    const SizedBox(height: 28),
                    if (_note != null) ...[
                      Text(_note!, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
                      const SizedBox(height: 14),
                    ],
                    ..._fields(method, theme),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      _Problem(_error!),
                    ],
                    const SizedBox(height: 18),
                    FilledButton(
                      // Pressed, it stays the club's white with the spinner in
                      // it, rather than fading to a disabled grey.
                      onPressed: _busy ? () {} : primary.action,
                      child: _busy ? const ButtonSpinner() : Text(primary.label),
                    ),
                    if (_stage != _Stage.start)
                      TextButton(
                        onPressed: _busy ? null : () => _choose(method),
                        child: const Text('Start again'),
                      ),
                    ..._otherWays(config, method, theme),
                    GetTheApp(brand: brand),
                    const SizedBox(height: 24),
                    const PoweredBy(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The boxes this way in needs, at this point in it.
  List<Widget> _fields(String method, ThemeData theme) {
    if (_stage == _Stage.code || _stage == _Stage.name) {
      return [
        if (_stage == _Stage.code)
          TextField(
            controller: _code,
            enabled: !_busy,
            autofocus: true,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            style: theme.textTheme.titleLarge?.copyWith(letterSpacing: 8),
            textAlign: TextAlign.center,
            decoration: const InputDecoration(labelText: 'Six-digit code'),
            // The code the keyboard offers from the text or email goes in
            // with one tap and signs in by itself: no second tap on Sign in.
            onChanged: (v) {
              if (v.length == 6 && !_busy) _codeSignIn();
            },
            onSubmitted: (_) => _busy ? null : _codeSignIn(),
          ),
        // A new text to the same number, a minute after the last (the
        // server holds the same rule, so tapping early can never spam it),
        // or at once when the check failed. When a new code is what helps
        // it is the main button instead (_primary), so not here twice.
        if (_stage == _Stage.code && method == 'code_sms' && _textSentAt != null && !(_phoneFailure?.wantsNewCode ?? false))
          StreamBuilder<int>(
            stream: Stream<int>.periodic(const Duration(seconds: 1), (i) => i),
            builder: (context, _) {
              final now = _phoneFailure != null;
              final left = now ? 0 : 60 - DateTime.now().difference(_textSentAt!).inSeconds;
              return Align(
                child: TextButton.icon(
                  onPressed: left > 0 || _busy ? null : _sendNewCode,
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  label: Text(left > 0 ? 'New code in ${left}s' : 'Send a new code', maxLines: 1, softWrap: false),
                ),
              );
            },
          ),
        if (_stage == _Stage.name) ...[
          TextField(
            controller: _code,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            style: theme.textTheme.titleLarge?.copyWith(letterSpacing: 8),
            textAlign: TextAlign.center,
            decoration: const InputDecoration(labelText: 'Six-digit code'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            enabled: !_busy,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.name],
            decoration: const InputDecoration(labelText: 'Your name'),
            onSubmitted: (_) => _primary!.action(),
          ),
        ],
      ];
    }

    if (method == 'code_sms') {
      return [
        PhoneField(
          controller: _phone,
          country: _country,
          enabled: !_busy,
          onCountry: (c) => setState(() => _country = c),
        ),
      ];
    }

    if (method == 'vesopa') {
      return [
        Text(
          'Sign in with the Vesopa account this venue gave you.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ];
    }

    return [
      TextField(
        controller: _email,
        enabled: !_busy,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        textInputAction: method == 'password' ? TextInputAction.next : TextInputAction.go,
        decoration: InputDecoration(
          labelText: 'Email address',
          // With a passkey the address is a hint, not a requirement: a
          // discoverable passkey signs somebody in without one.
          helperText: method == 'passkey' ? 'Optional — your device may already know you.' : null,
        ),
        onSubmitted: (_) => method == 'password' ? null : _primary!.action(),
      ),
      if (method == 'password') ...[
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          enabled: !_busy,
          obscureText: !_showPassword,
          autofillHints: const [AutofillHints.password],
          decoration: InputDecoration(
            labelText: 'Password',
            suffixIcon: IconButton(
              onPressed: () => setState(() => _showPassword = !_showPassword),
              icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
              tooltip: _showPassword ? 'Hide password' : 'Show password',
            ),
          ),
          onSubmitted: (_) => _primary!.action(),
        ),
      ],
    ];
  }

  /*
   * THE OTHER WAYS IN, AND THE DIFFERENCE THAT MATTERS.
   *
   * Some ways in need something typed first -- an address, a number, a
   * password -- so tapping them can only change the form. Others need
   * nothing at all: Continue with Vesopa hands over to a browser, a passkey
   * asks the device. Those two must SIGN SOMEBODY IN on one tap.
   *
   * Drawing them all as identical text links made that difference invisible:
   * tapping "Continue with Vesopa" swapped the form and appeared to do
   * nothing, and it took a second tap on a button that had just moved to get
   * anywhere. Nobody taps twice; they conclude it is broken.
   *
   * So the no-typing ones are proper buttons with their own mark, and only
   * the ones that need a form are links.
   */
  List<Widget> _otherWays(SignInConfig config, String method, ThemeData theme) {
    if (_stage != _Stage.start) return const [];
    final others = config.usable.where((m) => m != method).toList()
      ..sort((a, b) => config.alternatives.indexOf(a).compareTo(config.alternatives.indexOf(b)));
    if (others.isEmpty) return const [];

    const oneTap = {'vesopa', 'passkey'};
    final links = others.where((m) => !oneTap.contains(m)).toList();

    // Through Vesopa come Apple, Google, the phone and a passkey, each a
    // button of its own that goes straight there: members know those marks,
    // and nobody looks for them behind "Continue with Vesopa". So there is no
    // separate Vesopa button: these ARE Continue with Vesopa (owner,
    // 2026-10-10).
    final viaVesopa = config.usable.contains('vesopa');
    final apple = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS;
    final buttons = <_Way>[
      if (viaVesopa && apple) const _Way.apple(),
      // In a venue's own app every way in is the device's own sheet (owner,
      // 2026-10-12: no web sign-in in the apps). Google only where the build
      // has its client, and Apple only on Apple devices, where it is native.
      if (viaVesopa && (!NativeAuth.enabled || NativeAuth.google)) const _Way.google(),
      if (viaVesopa && !apple && !NativeAuth.enabled) const _Way.apple(),
      // In a venue's own app on an iPhone or iPad the passkey is the device's
      // own, and nothing here opens a web page (NativeAuth).
      if (viaVesopa && NativeAuth.enabled)
        const _Way.passkey('passkey')
      else if (others.contains('passkey'))
        const _Way.passkey(null)
      else if (viaVesopa)
        const _Way.passkey('passkey'),
      if (viaVesopa && !config.usable.contains('code_sms') && !NativeAuth.enabled) const _Way.phone(),
    ];
    if (buttons.isEmpty && links.isEmpty) return const [];

    return [
      const SizedBox(height: 14),
      Row(
        children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text('or', style: theme.textTheme.bodySmall),
          ),
          const Expanded(child: Divider()),
        ],
      ),
      const SizedBox(height: 10),
      for (final (i, way) in buttons.indexed) ...[
        Entrance(
          delay: Duration(milliseconds: 60 * i),
          child: _ProviderButton(
            way: way,
            busy: _busy,
            onPressed: () => switch (way) {
              _Way(method: 'passkey', idp: null) => _signInWithPasskey(),
              _Way(idp: 'passkey') when NativeAuth.enabled => _signInWithVesopaPasskey(),
              _Way(idp: 'apple') when NativeAuth.appleSheet => _signInWithApple(),
              _Way(idp: 'google') when NativeAuth.google => _signInWithGoogle(),
              _ => _startVesopa(way.idp),
            },
          ),
        ),
        const SizedBox(height: 8),
      ],
      if (links.isNotEmpty)
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (final m in links)
              TextButton(
                onPressed: _busy ? null : () => _choose(m),
                child: Text(signInLabel(m)),
              ),
          ],
        ),
    ];
  }
}

/// What went wrong, short, with a mark so it reads at a glance.
class _Problem extends StatelessWidget {
  const _Problem(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(Icons.error_outline_rounded, size: 20, color: color),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            message,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// A way in that needs nothing typed.
class _Way {
  const _Way.apple() : method = 'vesopa', idp = 'apple', label = 'Continue with Apple';
  const _Way.google() : method = 'vesopa', idp = 'google', label = 'Continue with Google';
  const _Way.phone() : method = 'vesopa', idp = 'phone', label = 'Continue with your phone';
  const _Way.passkey(this.idp) : method = 'passkey', label = 'Use a passkey';

  final String method;

  /// Where Vesopa sends the member at once; null for its own page of choices
  /// (or, for a passkey, the device's own passkey prompt).
  final String? idp;
  final String label;
}

/// A way in that needs nothing typed: its own mark, and it goes on one tap.
/// Apple's is black (white in the dark) as Apple asks; the rest sit on the
/// page's own surface.
class _ProviderButton extends StatelessWidget {
  const _ProviderButton({required this.way, required this.busy, required this.onPressed});

  final _Way way;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final isApple = way.idp == 'apple';
    final fg = isApple ? (dark ? Colors.black : Colors.white) : theme.colorScheme.onSurface;
    final Widget mark = switch (way.idp) {
      'apple' => Icon(Icons.apple, size: 24, color: fg),
      'google' => const _GoogleMark(),
      'phone' => Icon(Icons.phone_iphone_rounded, size: 22, color: fg),
      'passkey' => Icon(Icons.fingerprint, size: 24, color: fg),
      _ when way.method == 'passkey' => Icon(Icons.fingerprint, size: 24, color: fg),
      _ => ClipRRect(
        // The mark is a hard-cornered square; rounded, it sits in the button
        // rather than looking stuck onto it.
        borderRadius: BorderRadius.circular(5),
        child: Image.asset(
          'assets/vesopa-mark.png',
          width: 22,
          height: 22,
          // A provider button with a hole where its logo should be is worse
          // than one with none, so a missing asset simply leaves the words.
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    };
    return SizedBox(
      height: 52,
      child: OutlinedButton(
        onPressed: busy ? null : onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: isApple ? (dark ? Colors.white : Colors.black) : theme.colorScheme.surface.withValues(alpha: 0.6),
          foregroundColor: fg,
          side: isApple ? BorderSide.none : BorderSide(color: theme.colorScheme.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(width: 24, child: Center(child: mark)),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                way.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Google's "G", drawn: four arcs in Google's colours.
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) => const SizedBox(width: 20, height: 20, child: CustomPaint(painter: _GooglePainter()));
}

class _GooglePainter extends CustomPainter {
  const _GooglePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.2;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    Paint p(int c) => Paint()
      ..color = Color(c)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    const deg = 3.14159265 / 180;
    canvas.drawArc(rect, -40 * deg, -100 * deg, false, p(0xFFEA4335)); // red, top
    canvas.drawArc(rect, -140 * deg, -90 * deg, false, p(0xFFFBBC05)); // yellow, left
    canvas.drawArc(rect, -230 * deg, -95 * deg, false, p(0xFF34A853)); // green, bottom
    canvas.drawArc(rect, -325 * deg, -35 * deg, false, p(0xFF4285F4)); // blue, right
    final y = size.height / 2;
    canvas.drawLine(Offset(size.width / 2, y), Offset(size.width - stroke / 2, y), p(0xFF4285F4)..strokeCap = StrokeCap.butt);
  }

  @override
  bool shouldRepaint(_GooglePainter old) => false;
}
