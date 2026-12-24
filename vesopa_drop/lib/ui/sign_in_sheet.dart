import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../core/api.dart';
import '../data/account.dart';

/// Sign in with a 6-digit code to your email (owner, 2026-12-24). The same
/// step signs up: proving you can read the inbox is the whole of it. Returns
/// true once signed in.
Future<bool> showSignIn(BuildContext context) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Drop.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => const SignInSheet(),
    ) ??
    false;

class SignInSheet extends ConsumerStatefulWidget {
  const SignInSheet({super.key});

  @override
  ConsumerState<SignInSheet> createState() => _SignInSheetState();
}

class _SignInSheetState extends ConsumerState<SignInSheet> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  CodeSent? _sent;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _emailOk => RegExp(r'^[^@\s]+@[^@\s.]+\.[^@\s]+$').hasMatch(_email.text.trim());

  Future<void> _send() async {
    if (!_emailOk) {
      setState(() => _error = 'Please enter your email address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await ref.read(accountApiProvider).sendCode(_email.text);
      if (!mounted) return;
      setState(() {
        _sent = s;
        _code.clear();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final code = _code.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      setState(() => _error = 'The code is 6 numbers.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).signIn(_sent!.challenge, code);
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final sent = _sent;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 12, 24, 24 + inset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(3)),
              ),
            ),
            const SizedBox(height: 22),
            Semantics(header: true, child: Text(sent == null ? 'Sign in to Vesopa Drop' : 'Check your email', style: Drop.display(26))),
            const SizedBox(height: 8),
            Text(
              sent == null
                  ? 'One account for every restaurant. We email you a 6-digit code, so there is no password to remember.'
                  : 'We sent a 6-digit code to ${sent.masked}. It works for 10 minutes.',
              style: const TextStyle(color: Drop.softer, height: 1.45, fontSize: 15),
            ),
            const SizedBox(height: 22),
            if (sent == null)
              _Input(
                key: const Key('signin-email'),
                controller: _email,
                label: 'Email address',
                keyboard: TextInputType.emailAddress,
                autofill: AutofillHints.email,
                onSubmit: _send,
              )
            else
              _Input(
                key: const Key('signin-code'),
                controller: _code,
                label: '6-digit code',
                keyboard: TextInputType.number,
                autofill: AutofillHints.oneTimeCode,
                big: true,
                maxLength: 6,
                onSubmit: _verify,
                onChanged: (v) {
                  if (v.replaceAll(RegExp(r'\D'), '').length == 6 && !_busy) _verify();
                },
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: Color(0xFFFF8A7A), size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_error!, style: const TextStyle(color: Color(0xFFFFB4A8))),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: FilledButton(
                key: const Key('signin-go'),
                style: FilledButton.styleFrom(
                  backgroundColor: Drop.lime,
                  foregroundColor: Drop.ink,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w800, fontSize: 16),
                ),
                onPressed: _busy ? null : (sent == null ? _send : _verify),
                child: _busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Drop.ink))
                    : Text(sent == null ? 'Email me a code' : 'Sign in'),
              ),
            ),
            if (sent != null) ...[
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _sent = null;
                            _error = null;
                          }),
                    child: const Text('Use another email', style: TextStyle(color: Drop.softer)),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _send,
                    child: const Text(
                      'Send a new code',
                      style: TextStyle(color: Drop.lime, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 14),
              const Text('You can still order as a guest without an account.', style: TextStyle(color: Drop.soft, fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Input extends StatelessWidget {
  const _Input({
    super.key,
    required this.controller,
    required this.label,
    this.keyboard,
    this.autofill,
    this.big = false,
    this.maxLength,
    this.onSubmit,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final TextInputType? keyboard;
  final String? autofill;
  final bool big;
  final int? maxLength;
  final VoidCallback? onSubmit;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: true,
    keyboardType: keyboard,
    autofillHints: autofill == null ? null : [autofill!],
    autocorrect: false,
    enableSuggestions: false,
    maxLength: maxLength,
    textInputAction: TextInputAction.go,
    inputFormatters: big ? [FilteringTextInputFormatter.digitsOnly] : null,
    onSubmitted: (_) => onSubmit?.call(),
    onChanged: onChanged,
    style: big ? Drop.display(30, color: Drop.white).copyWith(letterSpacing: 10) : const TextStyle(fontSize: 17, color: Drop.white),
    textAlign: big ? TextAlign.center : TextAlign.start,
    cursorColor: Drop.lime,
    decoration: InputDecoration(
      labelText: label,
      counterText: '',
      labelStyle: const TextStyle(color: Drop.soft),
      filled: true,
      fillColor: const Color(0xFF202020),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0x22FFFFFF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Drop.lime, width: 2),
      ),
    ),
  );
}
