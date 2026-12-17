import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/models.dart';
import '../state/customer_state.dart';
import 'track_page.dart';

/// Signing in, past orders, saved addresses, and deleting the account.
class AccountPage extends ConsumerWidget {
  const AccountPage({super.key, this.onSwitchMode});

  /// Restaurant mode, for the café's team.
  final VoidCallback? onSwitchMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final acct = ref.watch(accountProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('YOUR ACCOUNT'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) => v == 'privacy' ? launchUrl(privacyPolicy, mode: LaunchMode.inAppBrowserView) : onSwitchMode?.call(),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'privacy', child: Text('Privacy policy')),
              if (onSwitchMode != null) const PopupMenuItem(value: 'staff', child: Text('Café team sign-in')),
            ],
          ),
        ],
      ),
      body: acct.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorPanel(error: e),
        data: (a) => a.signedIn ? _SignedIn(state: a) : const _SignIn(),
      ),
    );
  }
}

class _SignIn extends ConsumerStatefulWidget {
  const _SignIn();
  @override
  ConsumerState<_SignIn> createState() => _SignInState();
}

class _SignInState extends ConsumerState<_SignIn> {
  final form = GlobalKey<FormState>();
  final email = TextEditingController();
  final password = TextEditingController();
  final name = TextEditingController();
  bool creating = false;
  bool busy = false;
  bool show = false;
  List<String> recent = const [];

  @override
  void initState() {
    super.initState();
    ContactMemory.recentOrders().then((r) {
      if (mounted) setState(() => recent = r);
    });
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> go() async {
    if (!(form.currentState?.validate() ?? false)) return;
    setState(() => busy = true);
    try {
      final n = ref.read(accountProvider.notifier);
      if (creating) {
        await n.register(email: email.text, password: password.text, name: name.text.trim().isEmpty ? null : name.text.trim());
      } else {
        await n.signIn(email.text, password.text);
      }
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Form(
    key: form,
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(creating ? 'Create an account' : 'Sign in', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('An account keeps your orders and addresses. You can always order without one.'),
        const SizedBox(height: 16),
        if (creating) ...[
          TextFormField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Name (optional)'),
          ),
          const SizedBox(height: 12),
        ],
        TextFormField(
          controller: email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(labelText: 'Email'),
          validator: (v) => RegExp(r'^[^@\s]+@[^@\s.]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'Please enter your email address.',
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: password,
          obscureText: !show,
          autofillHints: [creating ? AutofillHints.newPassword : AutofillHints.password],
          decoration: InputDecoration(
            labelText: 'Password',
            helperText: creating ? 'At least 8 characters' : null,
            suffixIcon: IconButton(
              tooltip: show ? 'Hide password' : 'Show password',
              icon: Icon(show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
              onPressed: () => setState(() => show = !show),
            ),
          ),
          validator: (v) => (v ?? '').length < 8 ? 'Use at least 8 characters.' : null,
        ),
        const SizedBox(height: 16),
        BusyButton(busy: busy, onPressed: go, label: creating ? 'Create account' : 'Sign in'),
        TextButton(onPressed: () => setState(() => creating = !creating), child: Text(creating ? 'I already have an account' : 'Create an account')),
        if (recent.isNotEmpty) ...[
          const Divider(height: 32),
          Text('Orders on this phone', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          for (final id in recent.take(5))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.receipt_long_rounded),
              title: Text('Order ${id.substring(0, id.length < 6 ? id.length : 6).toUpperCase()}…'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrackPage(publicId: id))),
            ),
        ],
      ],
    ),
  );
}

class _SignedIn extends ConsumerStatefulWidget {
  const _SignedIn({required this.state});
  final AccountState state;
  @override
  ConsumerState<_SignedIn> createState() => _SignedInState();
}

class _SignedInState extends ConsumerState<_SignedIn> {
  late Future<(List<PastOrder>, List<Address>)> data = load();

  Future<(List<PastOrder>, List<Address>)> load() async {
    final api = ref.read(customerApiProvider);
    final token = widget.state.token!;
    try {
      return (await api.orders(token), await api.addresses(token));
    } on ApiException catch (e) {
      if (e.unauthorised) await ref.read(accountProvider.notifier).signOut();
      rethrow;
    }
  }

  void reload() => setState(() => data = load());

  Future<void> addAddress() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AddressForm(token: widget.state.token!),
    );
    if (added == true) reload();
  }

  Future<void> deleteAddress(Address a) async {
    try {
      await ref.read(customerApiProvider).deleteAddress(widget.state.token!, a.id!);
      reload();
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    }
  }

  Future<void> deleteAccount() async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const TextPromptDialog(
        title: 'Delete your account?',
        intro: 'Your login and saved addresses are deleted for good. The café keeps its record of orders already placed, without your account.',
        hint: 'Your password',
        obscure: true,
        capitalise: TextCapitalization.none,
        action: 'Delete account',
        cancel: 'Keep my account',
        danger: true,
      ),
    );
    if (password == null) return;
    try {
      await ref.read(accountProvider.notifier).deleteAccount(password);
      if (mounted) showMessage(context, 'Your account has been deleted.');
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(List<PastOrder>, List<Address>)>(
    future: data,
    builder: (context, snap) {
      if (snap.hasError) return ErrorPanel(error: snap.error!, onRetry: reload);
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final (orders, addresses) = snap.data!;
      final title = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800);
      return RefreshIndicator(
        onRefresh: () async => reload(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(widget.state.account?.email ?? 'Signed in', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: Text('Saved addresses', style: title)),
                TextButton.icon(onPressed: addresses.length >= 10 ? null : addAddress, icon: const Icon(Icons.add_rounded), label: const Text('Add')),
              ],
            ),
            if (addresses.isEmpty) const Text('None yet.'),
            for (final a in addresses)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.home_outlined),
                title: Text(a.label ?? a.line1),
                subtitle: Text(a.oneLine),
                trailing: IconButton(tooltip: 'Delete address', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => deleteAddress(a)),
              ),
            const SizedBox(height: 16),
            Text('Your orders', style: title),
            if (orders.isEmpty) const Text('No orders yet.'),
            for (final o in orders)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.receipt_long_rounded),
                title: Text('Order ${o.number} · ${money(o.totalMinor)}'),
                subtitle: Text('${o.label} · ${_statusWord(o.status)}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrackPage(publicId: o.publicId))),
              ),
            const Divider(height: 32),
            OutlinedButton(onPressed: () => ref.read(accountProvider.notifier).signOut(), child: const Text('Sign out')),
            const SizedBox(height: 8),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Brand.danger),
              onPressed: deleteAccount,
              child: const Text('Delete my account'),
            ),
          ],
        ),
      );
    },
  );
}

/// The café's privacy policy, which the store listings link to as well.
final privacyPolicy = Uri.parse('https://scrumvcafe.site/privacy');

String _statusWord(String s) => switch (s) {
  'awaiting_payment' => 'waiting for payment',
  'placed' => 'sent',
  'accepted' => 'accepted',
  'ready' => 'ready',
  'served' => 'done',
  'rejected' => 'not taken',
  'cancelled' => 'cancelled',
  _ => s,
};

class _AddressForm extends ConsumerStatefulWidget {
  const _AddressForm({required this.token});
  final String token;
  @override
  ConsumerState<_AddressForm> createState() => _AddressFormState();
}

class _AddressFormState extends ConsumerState<_AddressForm> {
  final form = GlobalKey<FormState>();
  final label = TextEditingController();
  final line1 = TextEditingController();
  final line2 = TextEditingController();
  final town = TextEditingController();
  final postcode = TextEditingController();
  final instructions = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    for (final c in [label, line1, line2, town, postcode, instructions]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (!(form.currentState?.validate() ?? false)) return;
    setState(() => busy = true);
    String? opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    try {
      await ref
          .read(customerApiProvider)
          .addAddress(
            widget.token,
            Address(
              label: opt(label),
              line1: line1.text.trim(),
              line2: opt(line2),
              town: opt(town),
              postcode: postcode.text.trim(),
              instructions: opt(instructions),
            ),
          );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
    child: Form(
      key: form,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          Text('Add an address', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          TextFormField(
            controller: label,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Name it (optional)', hintText: 'Home, Work', counterText: ''),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: line1,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'House number and street', counterText: ''),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Please enter the house number and street.' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: line2,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Flat, building (optional)', counterText: ''),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: town,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Town (optional)', counterText: ''),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: postcode,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Postcode'),
            validator: (v) => (v ?? '').trim().length < 5 ? 'Please enter the postcode.' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: instructions,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Instructions for the driver (optional)'),
          ),
          const SizedBox(height: 12),
          BusyButton(busy: busy, onPressed: save, label: 'Save address'),
        ],
      ),
    ),
  );
}
