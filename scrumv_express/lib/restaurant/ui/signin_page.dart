import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/widgets.dart';
import '../data/vesopa_sso.dart';
import '../state/staff_state.dart';

/// Restaurant mode's door: the staff member's own Vesopa account.
class StaffSignInPage extends ConsumerStatefulWidget {
  const StaffSignInPage({super.key, required this.onSwitchMode});
  final VoidCallback onSwitchMode;
  @override
  ConsumerState<StaffSignInPage> createState() => _StaffSignInPageState();
}

class _StaffSignInPageState extends ConsumerState<StaffSignInPage> {
  bool busy = false;

  Future<void> run(Future<void> Function() f) async {
    setState(() => busy = true);
    try {
      await f();
    } on SsoFailed catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } catch (e) {
      // Anything else (a plugin, the keychain): said, not swallowed or crashed on.
      if (mounted) showMessage(context, 'Sign-in did not work: $e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(staffProvider).value;
    final choosing = session?.choosingSite ?? false;
    final n = ref.read(staffProvider.notifier);
    return Scaffold(
      backgroundColor: Brand.black,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
              const Icon(Icons.storefront_rounded, size: 56, color: Brand.cream),
              const SizedBox(height: 12),
              Text('Restaurant mode', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Brand.cream, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                choosing ? 'Which venue are you working at?' : 'For Scrum V Café staff and drivers. Sign in with your own Vesopa account.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Brand.latte),
              ),
              const SizedBox(height: 24),
              if (choosing)
                for (final s in session!.sites)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: Brand.cream, side: const BorderSide(color: Brand.latte)),
                      onPressed: busy ? null : () => run(() => n.pickSite(s.id)),
                      child: Text(s.name),
                    ),
                  )
              else
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Brand.cream, foregroundColor: Brand.black),
                  onPressed: busy ? null : () => run(() => n.signIn()),
                  child: busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                      : const Text('Continue with Vesopa'),
                ),
              if (!choosing)
                TextButton(
                  onPressed: busy ? null : () => run(() => n.signIn(selectAccount: true)),
                  child: const Text('Use a different account', style: TextStyle(color: Brand.latte)),
                ),
              const SizedBox(height: 24),
              TextButton.icon(
                onPressed: widget.onSwitchMode,
                icon: const Icon(Icons.swap_horiz_rounded, color: Brand.latte),
                label: const Text('Order food instead', style: TextStyle(color: Brand.latte)),
              ),
              const SizedBox(height: 16),
              const PoweredBy(light: true),
            ]),
          ),
        ),
      ),
    );
  }
}
