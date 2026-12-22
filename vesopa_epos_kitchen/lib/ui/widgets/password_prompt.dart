import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kitchen_api.dart';
import '../../data/providers.dart';
import '../../data/vesopa_sso.dart';
import '../theme.dart';
import 'on_screen_keyboard.dart';
import 'package:vesopa_epos_kitchen/l10n/tr.dart';

/// Ask for the password of the login this screen is signed in as.
///
/// Two callers, one question. Signing out asks because the button sits on a
/// header a chef leans against, and the cost of a mis-tap is a board that stops
/// showing orders until somebody who knows the venue's credentials walks in —
/// which, at half past seven on a Saturday, is nobody. Saving branding asks
/// because that is a venue-wide change being made from a shared panel on a
/// wall.
///
/// Returns the password on success, and null if it was cancelled. The password
/// itself comes back rather than a bare `true` because the caller needs it
/// again: the branding write re-checks it server-side in the same request, so
/// there is no window between "verified" and "saved" for a screen to be walked
/// away from.
Future<String?> askForKitchenPassword(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String explanation,
  required String confirmLabel,
  IconData icon = Icons.lock_outline,
  Color? tone,
  bool allowVesopa = false,
}) {
  return showDialog<String>(
    context: context,
    // A wall screen with a modal half-dismissed by a sleeve is worse than one
    // that insists on an answer, and both answers here are one tap away.
    barrierDismissible: false,
    builder: (dialogContext) => _PasswordPrompt(
      title: title,
      explanation: explanation,
      confirmLabel: confirmLabel,
      icon: icon,
      tone: tone,
      allowVesopa: allowVesopa,
    ),
  );
}

class _PasswordPrompt extends ConsumerStatefulWidget {
  const _PasswordPrompt({
    required this.title,
    required this.explanation,
    required this.confirmLabel,
    required this.icon,
    this.tone,
    this.allowVesopa = false,
  });

  final String title;
  final String explanation;
  final String confirmLabel;
  final IconData icon;
  final Color? tone;

  /// Offer "Confirm with Vesopa" as well (2026-10-27): a screen set up with a
  /// Vesopa account has no screen password, so signing it out needs this.
  final bool allowVesopa;

  @override
  ConsumerState<_PasswordPrompt> createState() => _PasswordPromptState();
}

class _PasswordPromptState extends ConsumerState<_PasswordPrompt> {
  final _password = TextEditingController();

  bool _busy = false;
  bool _revealed = false;
  String? _error;

  ({bool enabled, bool only, String issuer, String clientId})? _vesopa;
  bool _waitingForVesopa = false;

  @override
  void initState() {
    super.initState();
    if (widget.allowVesopa) {
      ref.read(kitchenApiProvider).vesopaOption().then((v) {
        if (mounted) setState(() => _vesopa = v);
      });
    }
  }

  Future<void> _confirmWithVesopa() async {
    final v = _vesopa;
    if (v == null || _busy) return;
    setState(() {
      _busy = true;
      _waitingForVesopa = true;
      _error = null;
    });
    try {
      final idToken = await VesopaSso(issuer: v.issuer, clientId: v.clientId).authorize();
      await ref.read(kitchenApiProvider).confirmWithVesopa(idToken);
      if (mounted) Navigator.of(context).pop('vesopa');
    } on KitchenApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
        _waitingForVesopa = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is VesopaSsoFailed ? e.message : tr('Vesopa could not confirm that sign-in.');
        _busy = false;
        _waitingForVesopa = false;
      });
    }
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text.isEmpty || _busy) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final ok = await ref
          .read(kitchenSessionProvider.notifier)
          .verifyPassword(_password.text);

      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(_password.text);
        return;
      }
      setState(() {
        _error = tr('That is not the password for this screen.');
        _busy = false;
      });
      _password.clear();
    } on KitchenApiError catch (e) {
      // Told apart on purpose. "Wrong password" sends somebody looking for a
      // credential; "cannot reach the back office" sends them to look at the
      // network, and the check has established nothing about the password.
      if (!mounted) return;
      setState(() {
        _error = e.signedOut
            ? tr('This screen needs to be signed in again — ask the office.')
            : tr('The back office cannot be reached, so the password could not be checked. Try again in a moment.');
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = tr('The password could not be checked right now.');
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final skin = Kds.of(context);
    final tone = widget.tone ?? Kds.selected;

    return AlertDialog(
      icon: Icon(widget.icon, size: 30, color: tone),
      title: Text(widget.title),
      // Scrollable, because the keyboard is tall and this dialog has to survive
      // a 1024x768 panel — the smallest thing a venue has ever hung one of
      // these on.
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.explanation,
                style: TextStyle(color: skin.inkMuted, height: 1.35),
              ),
              const SizedBox(height: 16),
              if (_vesopa != null) ...[
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.verified_user_outlined),
                  label: Text(_waitingForVesopa
                      ? tr('Sign in on the Vesopa page in the browser…')
                      : tr('Confirm with Vesopa')),
                  onPressed: _busy ? null : _confirmWithVesopa,
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _password,
                obscureText: !_revealed,
                // Deliberately NOT autofocused.
                //
                // On the panel this app runs on, focusing a field raises the
                // system keyboard over half a 1024x768 screen the moment the
                // dialog opens — before anybody has decided they want to type.
                // The on-screen keyboard below writes straight into the
                // controller, so nothing here needs focus to be usable; focus
                // follows a tap, and only a tap.
                enabled: !_busy,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: tr('Kitchen password'),
                  errorText: _error,
                  // Two or three people share this login and it is typed one
                  // character at a time on glass. Being able to see it is the
                  // difference between a second attempt and giving up.
                  suffixIcon: IconButton(
                    icon: Icon(
                      _revealed ? Icons.visibility_off : Icons.visibility,
                    ),
                    tooltip: _revealed ? tr('Hide') : tr('Show'),
                    onPressed: () => setState(() => _revealed = !_revealed),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OnScreenKeyboard(
                controller: _password,
                onSubmit: _busy ? null : _submit,
                submitLabel: widget.confirmLabel,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          style: FilledButton.styleFrom(backgroundColor: tone),
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
