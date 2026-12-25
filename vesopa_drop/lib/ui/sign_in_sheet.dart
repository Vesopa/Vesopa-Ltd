import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../core/api.dart';
import '../data/account.dart';
import 'adaptive.dart';

/// Sign in with a 6-digit code to your email (owner, 2026-12-24). The same
/// step signs up: proving you can read the inbox is the whole of it. Returns
/// true once signed in.
Future<bool> showSignIn(BuildContext context) async => await showFormSheet<bool>(context, (_) => const SignInSheet()) ?? false;

/// A short form over the page: a sheet from the bottom in a phone-sized window,
/// a centred card in a wide one. It is the same route and the same widgets
/// either way, so what is typed stays when the window is resized around it.
Future<T?> showFormSheet<T>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  // The card below paints itself; the sheet around it is the whole window when wide.
  backgroundColor: Colors.transparent,
  elevation: 0,
  constraints: const BoxConstraints(),
  builder: (c) => _FormCard(child: Builder(builder: builder)),
);

class _FormCard extends StatelessWidget {
  const _FormCard({required this.child});

  final Widget child;

  /// Room for a long email address, without lines too long to read.
  static const _width = 480.0;

  @override
  Widget build(BuildContext context) {
    final wide = Fit.of(context).wide;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Stack(
      children: [
        // Wide: the space around the card closes it, as the space above the sheet does.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: () => Navigator.of(context).maybePop(),
          ),
        ),
        Padding(
          padding: wide ? EdgeInsets.fromLTRB(16, 16, 16, 16 + keyboard) : EdgeInsets.zero,
          child: Align(
            alignment: wide ? Alignment.center : Alignment.bottomCenter,
            heightFactor: wide ? null : 1,
            child: SizedBox(
              width: wide ? _width : double.infinity,
              child: Material(
                color: Drop.card,
                clipBehavior: Clip.antiAlias,
                shape: wide
                    ? const RoundedRectangleBorder(
                        borderRadius: BorderRadius.all(Radius.circular(28)),
                        side: BorderSide(color: Drop.line),
                      )
                    : const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
                child: Stack(
                  children: [
                    Padding(
                      padding: wide ? const EdgeInsets.all(8) : EdgeInsets.only(bottom: keyboard),
                      child: child,
                    ),
                    // No sheet to swipe down here, so the card has its own way out.
                    if (wide)
                      Positioned(
                        top: 12,
                        right: 12,
                        child: IconButton(
                          key: const Key('form-close'),
                          tooltip: 'Close',
                          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                          icon: const Icon(Icons.close_rounded, color: Drop.softer),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The heading of such a form; it keeps clear of the card's close button.
class FormTitle extends StatelessWidget {
  const FormTitle(this.text, {super.key, this.size = 24});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(right: Fit.of(context).wide ? 36 : 0),
    child: Semantics(header: true, child: Text(text, style: Drop.display(size))),
  );
}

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
    final navigator = Navigator.of(context);
    final sheet = ModalRoute.of(context);
    try {
      await ref.read(sessionProvider.notifier).signIn(_sent!.challenge, code);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      // An order can have opened over this meanwhile, from a tapped
      // notification: it stays, and only this goes.
      if (sheet == null || sheet.isCurrent) {
        navigator.pop(true);
      } else {
        navigator.removeRoute(sheet, true);
      }
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sent = _sent;
    final wide = Fit.of(context).wide;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, wide ? 20 : 12, 24, 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The handle is for swiping a sheet down; the centred card has none.
            Visibility(
              visible: !wide,
              child: Center(
                child: Container(
                  width: 40,
                  height: 5,
                  decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(3)),
                ),
              ),
            ),
            SizedBox(height: wide ? 0 : 22),
            FormTitle(sent == null ? 'Sign in to Vesopa Drop' : 'Check your email', size: 26),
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
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: double.infinity, minHeight: 54),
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
