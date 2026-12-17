import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_loyalty/data/brand.dart';
import 'package:vesopa_loyalty/data/session.dart';
import 'package:vesopa_loyalty/data/signin.dart';
import 'package:vesopa_loyalty/platform/firebase_phone.dart';
import 'package:vesopa_loyalty/ui/sign_in.dart';

/// Members typed the code that arrived and got "could not be checked just now
/// (pn)" with "Send a new code in 35s" greyed out (2026-12-17). These hold the
/// fix: a short reason for every failure, a proof kept per check so a spent
/// code never fails, and a new code offered at once.

const _channel = MethodChannel('vesopa_loyalty/phone');

/// What the native half is told, and how it answers.
final _calls = <MethodCall>[];
Object? Function(MethodCall call)? _answer;

void _mockNative(Object? Function(MethodCall call) answer) {
  _calls.clear();
  _answer = answer;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
    _calls.add(call);
    final a = _answer!(call);
    if (a is PlatformException) throw a;
    return a;
  });
}

/// Android telling Dart it proved the number from the text by itself.
Future<void> _nativeProved(Map<String, Object?> args) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('proved', args)),
    (_) {},
  );
}

Brand _brand() => Brand(
  slug: 'pontardawe-rfc',
  name: 'Pontardawe RFC',
  venue: 'Pontardawe RFC',
  welcome: 'Members Discount',
  primary: const Color(0xFF8F0000),
  accent: const Color(0xFFC41414),
  background: const Color(0xFF8F0000),
  text: Colors.white,
  signIn: const SignInConfig(offered: {'code_email', 'code_sms'}, firebasePhone: true),
);

class _Wait extends ConsumerWidget {
  const _Wait();

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(brandProvider).hasValue ? const SignInPage() : const SizedBox();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The sign-in page with a code texted to 07700 900123 and on screen.
Future<void> _codeOnScreen(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [brandProvider.overrideWith((ref) async => _brand())],
      child: const MaterialApp(home: _Wait()),
    ),
  );
  await _settle(tester);
  await tester.tap(find.widgetWithText(TextButton, 'Text me a code'));
  await _settle(tester);
  await tester.enterText(find.byType(TextField).first, '07700 900123');
  await tester.tap(find.widgetWithText(FilledButton, 'Text me a code'));
  await _settle(tester);
  expect(find.text('We sent a code to +447700900123.'), findsOneWidget);
}

/// The FilledButton that leads, by its words.
Finder _leading(String label) => find.widgetWithText(FilledButton, label);

/// Whether the "Send a new code" link can be tapped now.
bool _newCodeLinkEnabled(WidgetTester tester) {
  final button = find.ancestor(of: find.text('Send a new code'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
  return tester.widget<ButtonStyleButton>(button.first).onPressed != null;
}

void main() {
  setUp(firebasePhoneForget);

  group('reason codes', () {
    test('each reason has a short message and the right next step', () {
      PhoneCheckError of(String code) => PhoneCheckError.from(PlatformException(code: code));

      final wrong = of('wrong_code');
      expect(wrong.message, 'Wrong code. Check it and try again.');
      expect(wrong.wrongCode, isTrue);
      expect(wrong.wantsNewCode, isFalse);

      for (final code in ['expired', 'failed', 'network', 'too_many', 'cancelled']) {
        expect(of(code).wantsNewCode, isTrue, reason: code);
        expect(of(code).useAnotherWay, isFalse, reason: code);
      }
      expect(of('expired').message, 'That code has expired. Send a new one.');
      expect(of('network').message, 'No connection. Check your signal.');
      expect(of('too_many').message, 'Too many tries. Wait a few minutes.');

      final blocked = of('not_allowed');
      expect(blocked.useAnotherWay, isTrue);
      expect(blocked.wantsNewCode, isFalse);
      expect(blocked.message, contains('another way'));

      expect(of('bad_number').message, 'Check the country and the number.');
      expect(of('bad_number').wantsNewCode, isFalse);
    });

    test('an unknown code is "failed", and no class name or number is ever shown', () {
      final e = PhoneCheckError.from(PlatformException(code: 'pn', message: 'That number could not be checked just now (pn).'));
      expect(e.reason, PhoneReason.failed);
      expect(e.message, 'That code did not work. Send a new one.');
      expect(e.message, isNot(contains('(')));
      final sending = PhoneCheckError.from(PlatformException(code: 'weird'), sending: true);
      expect(sending.message, 'We could not send a code. Try again.');
    });

    test('messages are short enough to sit on the page without breaking up', () {
      for (final r in ['wrong_code', 'expired', 'too_many', 'network', 'bad_number', 'not_allowed', 'cancelled', 'failed']) {
        final m = phoneReasonMessage(r);
        expect(m.length, lessThanOrEqualTo(64), reason: r);
        // No long run of letters that would have to break mid-word.
        expect(m.split(' ').every((w) => w.length <= 12), isTrue, reason: r);
      }
    });
  });

  group('a spent code never fails', () {
    test('a native failure becomes its reason', () async {
      _mockNative((call) => PlatformException(code: 'expired', message: 'x'));
      await expectLater(
        firebasePhoneConfirm('v1', '123456'),
        throwsA(isA<PhoneCheckError>().having((e) => e.reason, 'reason', 'expired')),
      );
    });

    test('a second confirm of the same check answers the same proof', () async {
      _mockNative((call) => call.method == 'confirm' ? 'token-1' : null);
      expect(await firebasePhoneConfirm('v1', '123456'), 'token-1');
      // The server call failed, say, and the member taps Sign in again: the
      // code is spent at Firebase, so it must not be tried again.
      _mockNative((call) => PlatformException(code: 'expired'));
      expect(await firebasePhoneConfirm('v1', '123456'), 'token-1');
      expect(_calls, isEmpty);
    });

    test('a proof Android made from the text answers the typed code', () async {
      _mockNative((call) => PlatformException(code: 'expired'));
      firebasePhoneProofs; // listening, as the sign-in page is
      await _nativeProved({'token': 'auto-1', 'verification': 'v2', 'code': '654321'});
      expect(await firebasePhoneConfirm('v2', '654321'), 'auto-1');
      expect(_calls, isEmpty);
    });

    test('a proof for another check is not used', () async {
      _mockNative((call) => PlatformException(code: 'wrong_code'));
      firebasePhoneProofs;
      await _nativeProved({'token': 'auto-2', 'verification': 'other', 'code': '111111'});
      await expectLater(firebasePhoneConfirm('v3', '111111'), throwsA(isA<PhoneCheckError>()));
    });
  });

  group('the sign-in page', () {
    testWidgets('a failed code offers a new code at once, to the same number', (tester) async {
      _mockNative((call) => switch (call.method) {
        'start' => {'verification': 'v-first'},
        _ => PlatformException(code: 'expired'),
      });
      await _codeOnScreen(tester);
      // The countdown is running: no new code yet.
      expect(find.textContaining('New code in'), findsOneWidget);

      // The code goes in (as the keyboard offers it) and signs in by itself.
      await tester.enterText(find.byType(TextField).first, '123456');
      await _settle(tester);

      expect(find.text('That code has expired. Send a new one.'), findsOneWidget);
      // At once, as the main button: no countdown to wait out.
      expect(_leading('Send a new code'), findsOneWidget);
      expect(find.textContaining('New code in'), findsNothing);
      expect(tester.widget<FilledButton>(_leading('Send a new code')).onPressed, isNotNull);

      _mockNative((call) => switch (call.method) {
        'start' => {'verification': 'v-second'},
        _ => 'token',
      });
      await tester.tap(_leading('Send a new code'));
      await _settle(tester);
      expect(_calls.single.method, 'start');
      expect((_calls.single.arguments as Map)['phone'], '+447700900123');
      expect(find.text('New code sent to +447700900123.'), findsOneWidget);
      expect(_leading('Sign in'), findsOneWidget);
    });

    testWidgets('a wrong code keeps what was typed, and a new code is a tap away', (tester) async {
      _mockNative((call) => switch (call.method) {
        'start' => {'verification': 'v-wrong'},
        _ => PlatformException(code: 'wrong_code'),
      });
      await _codeOnScreen(tester);
      await tester.enterText(find.byType(TextField).first, '999999');
      await _settle(tester);

      expect(find.text('Wrong code. Check it and try again.'), findsOneWidget);
      expect(_leading('Sign in'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '999999');
      expect(_newCodeLinkEnabled(tester), isTrue);
    });

    testWidgets('when texts cannot work, the other ways in are shown', (tester) async {
      _mockNative((call) => switch (call.method) {
        'start' => {'verification': 'v-blocked'},
        _ => PlatformException(code: 'not_allowed'),
      });
      await _codeOnScreen(tester);
      await tester.enterText(find.byType(TextField).first, '123456');
      await _settle(tester);

      expect(find.textContaining('another way'), findsOneWidget);
      expect(find.widgetWithText(TextButton, signInLabel('code_email')), findsOneWidget);
    });

    testWidgets('a code that was sent survives the page being built again', (tester) async {
      _mockNative((call) => switch (call.method) {
        'start' => {'verification': 'v-kept'},
        _ => 'token',
      });
      await _codeOnScreen(tester);
      expect(pendingPhoneCheck?.verification, 'v-kept');

      // The member went to Messages and the page was built afresh.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [brandProvider.overrideWith((ref) async => _brand())],
          child: const MaterialApp(home: _Wait()),
        ),
      );
      await _settle(tester);
      expect(find.text('We sent a code to +447700900123.'), findsOneWidget);
      expect(find.text('Six-digit code'), findsOneWidget);
    });
  });
}
