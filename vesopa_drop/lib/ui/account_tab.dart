import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/theme.dart';
import '../core/api.dart';
import '../data/account.dart';
import '../data/orders.dart';
import 'parts.dart';
import 'sign_in_sheet.dart';

/// Account: sign in once for every restaurant, your details, saved addresses,
/// sign out and delete (the App Store requires deleting in the app).
class AccountTab extends ConsumerWidget {
  const AccountTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    return SafeArea(
      bottom: false,
      child: session.when(
        loading: () => const Center(child: CircularProgressIndicator(color: Drop.lime)),
        error: (e, _) => _SignedOut(error: '$e'),
        data: (s) => s.signedIn ? _SignedIn(session: s) : const _SignedOut(),
      ),
    );
  }
}

class _SignedOut extends StatelessWidget {
  const _SignedOut({this.error});

  final String? error;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 120),
    children: [
      Semantics(header: true, child: Text('Account', style: Drop.display(30))),
      const SizedBox(height: 18),
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF1E2410), Drop.card]),
          border: Border.all(color: const Color(0x33A5C715)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Image.asset('assets/brand/scooter.png', height: 74, excludeFromSemantics: true),
            const SizedBox(height: 14),
            Text('One account.\nEvery restaurant.', style: Drop.display(26, height: 1.1)),
            const SizedBox(height: 14),
            for (final (icon, text) in const [
              (Icons.bolt_rounded, 'Faster checkout with your details filled in'),
              (Icons.home_outlined, 'Saved addresses for delivery'),
              (Icons.receipt_long_outlined, 'Your orders from any phone, in one place'),
              (Icons.lock_outline_rounded, 'No password: we email you a code'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Icon(icon, color: Drop.lime, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(text, style: const TextStyle(color: Drop.softer)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: FilledButton(
                key: const Key('account-signin'),
                style: FilledButton.styleFrom(
                  backgroundColor: Drop.lime,
                  foregroundColor: Drop.ink,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w800, fontSize: 16),
                ),
                onPressed: () => showSignIn(context),
                child: const Text('Sign in or create an account'),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      const Text(
        'Ordering as a guest still works. Signing in is optional.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Drop.soft, fontSize: 13),
      ),
      if (error != null) ...[const SizedBox(height: 10), Text(error!, style: const TextStyle(color: Color(0xFFFFB4A8)))],
      const SizedBox(height: 6),
      const Center(child: PrivacyLink()),
    ],
  );
}

/// The Vesopa Drop privacy policy, account deletion and support page.
const privacyUrl = 'https://vesopasoftware.com/apps/vesopa-drop';

class PrivacyLink extends StatelessWidget {
  const PrivacyLink({super.key});

  @override
  Widget build(BuildContext context) => TextButton(
    key: const Key('privacy-link'),
    onPressed: () => launchUrl(Uri.parse(privacyUrl), mode: LaunchMode.inAppBrowserView),
    child: const Text(
      'Privacy and support',
      style: TextStyle(color: Drop.soft, fontSize: 13, decoration: TextDecoration.underline),
    ),
  );
}

class _SignedIn extends ConsumerWidget {
  const _SignedIn({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = session.account!;
    final addresses = ref.watch(savedAddressesProvider);
    final name = a.name ?? '';
    return RefreshIndicator(
      color: Drop.lime,
      onRefresh: () async {
        ref.invalidate(savedAddressesProvider);
        ref.invalidate(accountOrdersProvider);
        await ref.read(savedAddressesProvider.future).catchError((_) => const <SavedAddress>[]);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 120),
        children: [
          Semantics(header: true, child: Text('Account', style: Drop.display(30))),
          const SizedBox(height: 18),
          Row(
            children: [
              Container(
                width: 58,
                height: 58,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: Drop.lime, shape: BoxShape.circle),
                child: Text((name.isNotEmpty ? name : a.email).characters.first.toUpperCase(), style: Drop.display(24, color: Drop.ink)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name.isNotEmpty ? name : 'Welcome', style: Drop.display(20)),
                    const SizedBox(height: 2),
                    Text(
                      a.email,
                      style: const TextStyle(color: Drop.soft),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          _Group(
            title: 'Your details',
            children: [
              _Row(
                icon: Icons.person_outline_rounded,
                title: name.isNotEmpty ? name : 'Add your name',
                subtitle: a.phone ?? 'Add a phone number for the restaurant',
                onTap: () => _editDetails(context, ref, a),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _Group(
            title: 'Saved addresses',
            children: [
              ...addresses.when(
                loading: () => [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: LinearProgressIndicator(color: Drop.lime),
                  ),
                ],
                error: (e, _) => [_Row(icon: Icons.wifi_off_rounded, title: 'Could not load your addresses', subtitle: '$e')],
                data: (list) => [
                  for (final s in list)
                    _Row(
                      icon: Icons.place_outlined,
                      title: s.label ?? s.address.line1,
                      subtitle: s.oneLine,
                      trailing: IconButton(
                        tooltip: 'Delete address',
                        icon: const Icon(Icons.delete_outline_rounded, color: Drop.soft),
                        onPressed: () => _deleteAddress(context, ref, s),
                      ),
                    ),
                ],
              ),
              _Row(
                key: const Key('add-address'),
                icon: Icons.add_rounded,
                title: 'Add an address',
                accent: true,
                onTap: () => _addAddress(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _Group(
            title: 'Signing in',
            children: [
              _Row(
                key: const Key('signout'),
                icon: Icons.logout_rounded,
                title: 'Sign out',
                subtitle: 'On this phone',
                onTap: () async {
                  await ref.read(sessionProvider.notifier).signOut();
                  if (context.mounted) toast(context, 'Signed out');
                },
              ),
              _Row(
                icon: Icons.phonelink_erase_rounded,
                title: 'Sign out everywhere',
                subtitle: 'On every phone signed in to this account',
                onTap: () => _run(context, () => ref.read(sessionProvider.notifier).signOutEverywhere(), 'Signed out everywhere'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _Group(
            title: 'Privacy',
            children: [
              _Row(
                key: const Key('delete-account'),
                icon: Icons.delete_forever_outlined,
                title: 'Delete my account',
                subtitle: 'Removes your account and saved addresses',
                danger: true,
                onTap: () => _delete(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Center(child: PrivacyLink()),
        ],
      ),
    );
  }

  Future<void> _run(BuildContext context, Future<void> Function() job, String done) async {
    try {
      await job();
      if (context.mounted) toast(context, done);
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  Future<void> _editDetails(BuildContext context, WidgetRef ref, DropAccount a) async {
    final name = TextEditingController(text: a.name ?? '');
    final phone = TextEditingController(text: a.phone ?? '');
    final ok = await _form(context, 'Your details', [
      _field(name, 'Name', key: const Key('acc-name'), caps: TextCapitalization.words, autofill: AutofillHints.name),
      _field(phone, 'Phone number', key: const Key('acc-phone'), keyboard: TextInputType.phone, autofill: AutofillHints.telephoneNumber),
    ]);
    if (ok != true || !context.mounted) return;
    await _run(context, () => ref.read(sessionProvider.notifier).save(name: name.text.trim(), phone: phone.text.trim()), 'Saved');
  }

  Future<void> _addAddress(BuildContext context, WidgetRef ref) async {
    final label = TextEditingController();
    final line1 = TextEditingController();
    final line2 = TextEditingController();
    final town = TextEditingController();
    final postcode = TextEditingController();
    final instructions = TextEditingController();
    final ok = await _form(context, 'Add an address', [
      _field(label, 'Name it (optional), e.g. Home', caps: TextCapitalization.words),
      _field(
        line1,
        'House number and street',
        key: const Key('addr-line1'),
        caps: TextCapitalization.words,
        autofill: AutofillHints.streetAddressLine1,
      ),
      _field(line2, 'Flat, building (optional)', caps: TextCapitalization.words),
      _field(town, 'Town (optional)', caps: TextCapitalization.words, autofill: AutofillHints.addressCity),
      _field(
        postcode,
        'Postcode',
        key: const Key('addr-postcode'),
        caps: TextCapitalization.characters,
        autofill: AutofillHints.postalCode,
      ),
      _field(instructions, 'Instructions for the driver (optional)', caps: TextCapitalization.sentences),
    ]);
    if (ok != true || !context.mounted) return;
    final s = ref.read(sessionProvider).value;
    if (s == null || !s.signedIn) return;
    String? opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    await _run(context, () async {
      await ref
          .read(accountApiProvider)
          .addAddress(
            s.token!,
            Address(
              line1: line1.text.trim(),
              line2: opt(line2),
              town: opt(town),
              postcode: postcode.text.trim(),
              instructions: opt(instructions),
            ),
            label: opt(label),
          );
      ref.invalidate(savedAddressesProvider);
    }, 'Address saved');
  }

  Future<void> _deleteAddress(BuildContext context, WidgetRef ref, SavedAddress a) async {
    final s = ref.read(sessionProvider).value;
    if (s == null || !s.signedIn) return;
    await _run(context, () async {
      await ref.read(accountApiProvider).deleteAddress(s.token!, a.id);
      ref.invalidate(savedAddressesProvider);
    }, 'Address deleted');
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: Drop.card,
        title: const Text('Delete your account?'),
        content: const Text(
          'Your account, saved addresses and order list are removed for good. '
          'The restaurants keep their own records of orders you placed, as the law requires.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep it', style: TextStyle(color: Drop.softer)),
          ),
          TextButton(
            key: const Key('confirm-delete'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Color(0xFFFF8A7A), fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    HapticFeedback.heavyImpact();
    await _run(context, () => ref.read(sessionProvider.notifier).deleteAccount(), 'Your account has been deleted');
  }

  Future<bool?> _form(BuildContext context, String title, List<Widget> fields) => showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Drop.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (c) => Padding(
      padding: EdgeInsets.fromLTRB(24, 20, 24, 24 + MediaQuery.viewInsetsOf(c).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text(title, style: Drop.display(24))),
            const SizedBox(height: 16),
            for (final f in fields) Padding(padding: const EdgeInsets.only(bottom: 12), child: f),
            const SizedBox(height: 6),
            SizedBox(
              height: 54,
              child: FilledButton(
                key: const Key('form-save'),
                style: FilledButton.styleFrom(
                  backgroundColor: Drop.lime,
                  foregroundColor: Drop.ink,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w800, fontSize: 16),
                ),
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Save'),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _field(
    TextEditingController c,
    String label, {
    Key? key,
    TextInputType? keyboard,
    TextCapitalization caps = TextCapitalization.none,
    String? autofill,
  }) => TextField(
    key: key,
    controller: c,
    keyboardType: keyboard,
    textCapitalization: caps,
    autofillHints: autofill == null ? null : [autofill],
    style: const TextStyle(color: Drop.white, fontSize: 16),
    cursorColor: Drop.lime,
    decoration: InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: Drop.soft),
      filled: true,
      fillColor: const Color(0xFF202020),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0x22FFFFFF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Drop.lime, width: 2),
      ),
    ),
  );
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Semantics(
          header: true,
          child: Text(
            title.toUpperCase(),
            style: const TextStyle(color: Drop.soft, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w700),
          ),
        ),
      ),
      Container(
        decoration: BoxDecoration(
          color: Drop.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Drop.line),
        ),
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) const Divider(height: 1, indent: 56, color: Drop.line), children[i]],
          ],
        ),
      ),
    ],
  );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.accent = false,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool accent;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? const Color(0xFFFF8A7A) : (accent ? Drop.lime : Drop.white);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(icon, color: danger ? color : (accent ? Drop.lime : Drop.softer), size: 22),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: const TextStyle(color: Drop.soft, fontSize: 13)),
                    ],
                  ],
                ),
              ),
              ?trailing,
              if (trailing == null && onTap != null) const Icon(Icons.chevron_right_rounded, color: Drop.soft),
            ],
          ),
        ),
      ),
    );
  }
}
