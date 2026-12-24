import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/more_api.dart';
import '../state/extras.dart';
import 'parts.dart';

/// Rewards: the club's own loyalty card (owner, 2026-12-13: "Use the club's
/// loyalty"). Points are earned and spent at the till, where the card's QR
/// is scanned; the app shows the card, the points and what they are worth.
class RewardsPage extends ConsumerWidget {
  const RewardsPage({super.key});

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete your rewards membership?'),
        content: const Text(
          'Your membership, points and history will be deleted. We will email you to confirm, '
          'and you can change your mind until it is done.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref.read(loyaltyProvider.notifier).deleteMembership();
      if (context.mounted) showMessage(context, 'Request sent. Check your email to confirm.');
    } catch (e) {
      if (context.mounted) showMessage(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loyalty = ref.watch(loyaltyProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('REWARDS'),
        actions: [
          if (loyalty.value?.signedIn ?? false)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) => v == 'delete' ? _delete(context, ref) : ref.read(loyaltyProvider.notifier).signOut(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'out', child: Text('Sign out of rewards')),
                PopupMenuItem(value: 'delete', child: Text('Delete my rewards membership')),
              ],
            ),
        ],
      ),
      body: loyalty.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(loyaltyProvider)),
        data: (s) => s.card == null
            ? const _SignIn()
            : RefreshIndicator(
                color: Brand.red,
                onRefresh: () => ref.read(loyaltyProvider.notifier).refresh(),
                child: _Card(card: s.card!, history: s.history),
              ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.card, required this.history});
  final LoyaltyCard card;
  final List<LoyaltyTxn> history;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
    children: [
      Entrance(
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Brand.red, Brand.redDeep]),
            borderRadius: BorderRadius.circular(26),
            boxShadow: [BoxShadow(color: Brand.red.withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 12))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Scrum V',
                          style: const TextStyle(fontFamily: Brand.script, color: Brand.white, fontSize: 30),
                        ),
                        Text((card.scheme ?? 'Club member').toUpperCase(), style: displayStyle(15, color: Brand.white, spacing: 2)),
                      ],
                    ),
                  ),
                  const Icon(Icons.sports_rugby_rounded, color: Brand.white, size: 40),
                ],
              ),
              const SizedBox(height: 18),
              Semantics(
                label: '${card.points} points, worth ${money(card.pointsValueMinor)}',
                child: ExcludeSemantics(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      TweenAnimationBuilder<int>(
                        tween: IntTween(begin: 0, end: card.points),
                        duration: const Duration(milliseconds: 900),
                        builder: (_, v, _) => Text('$v', style: displayStyle(54, color: Brand.white)),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text('POINTS', style: displayStyle(18, color: Brand.white)),
                      ),
                    ],
                  ),
                ),
              ),
              Text(
                'Worth ${money(card.pointsValueMinor)} at the till',
                style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (card.tier != null) Badge2(card.tier!, light: true, icon: Icons.workspace_premium_rounded),
                  Badge2('${card.visits} visits', light: true),
                  if (card.memberExpired) const Badge2('Membership expired', dark: true),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: Brand.white, borderRadius: BorderRadius.circular(Brand.radius), boxShadow: Brand.shadow),
        child: Column(
          children: [
            Text('SHOW THIS AT THE TILL', style: displayStyle(18)),
            const SizedBox(height: 4),
            const Text('Staff scan it to add points or take money off.', style: TextStyle(color: Brand.grey)),
            const SizedBox(height: 14),
            Semantics(
              label: 'Your card QR code${card.cardNumber != null ? ', card ${card.cardNumber}' : ''}',
              child: QrImageView(
                data: card.qr,
                size: 220,
                backgroundColor: Brand.white,
                eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Brand.black),
                dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Brand.black),
              ),
            ),
            if (card.cardNumber != null) ...[const SizedBox(height: 8), SelectableText(card.cardNumber!, style: displayStyle(20, spacing: 3))],
            if (card.schemeSummary != null) ...[
              const SizedBox(height: 10),
              Text(
                card.schemeSummary!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Brand.grey),
              ),
            ],
          ],
        ),
      ),
      const SectionHeading('Points history'),
      if (history.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text('Nothing yet. Points are added at the till when your card is scanned.', style: TextStyle(color: Brand.grey)),
        )
      else
        for (final t in history)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Brand.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Brand.line),
            ),
            child: Row(
              children: [
                Icon(t.points >= 0 ? Icons.add_circle_rounded : Icons.remove_circle_rounded, color: t.points >= 0 ? Brand.red : Brand.black),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.note ?? (t.points >= 0 ? 'Points earned' : 'Points spent'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (t.at != null) Text(_date(t.at!), style: const TextStyle(color: Brand.grey, fontSize: 12.5)),
                    ],
                  ),
                ),
                Text('${t.points >= 0 ? '+' : ''}${t.points}', style: displayStyle(18, color: t.points >= 0 ? Brand.red : Brand.black)),
              ],
            ),
          ),
    ],
  );

  static String _date(DateTime d) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final l = d.toLocal();
    return '${l.day} ${m[l.month - 1]} ${l.year}';
  }
}

/// Sign in with a code emailed to you (the club's loyalty sign-in).
class _SignIn extends ConsumerStatefulWidget {
  const _SignIn();
  @override
  ConsumerState<_SignIn> createState() => _SignInState();
}

class _SignInState extends ConsumerState<_SignIn> {
  final email = TextEditingController();
  final code = TextEditingController();
  final name = TextEditingController();
  bool sent = false;
  bool needsName = false;
  bool busy = false;
  String? problem;

  @override
  void dispose() {
    email.dispose();
    code.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> send() async {
    final e = email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) return setState(() => problem = 'Please enter your email address.');
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await ref.read(loyaltyProvider.notifier).sendCode(e);
      if (mounted) setState(() => sent = true);
    } on ApiException catch (x) {
      if (mounted) setState(() => problem = x.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> verify() async {
    if (!RegExp(r'^\d{6}$').hasMatch(code.text.trim())) return setState(() => problem = 'Enter the six-digit code from the email.');
    if (needsName && name.text.trim().isEmpty) return setState(() => problem = 'Please enter your name.');
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      final ok = await ref.read(loyaltyProvider.notifier).verify(email.text, code.text, name: needsName ? name.text.trim() : null);
      if (!ok && mounted) setState(() => needsName = true);
      if (ok) HapticFeedback.mediumImpact();
    } on ApiException catch (x) {
      if (mounted) setState(() => problem = x.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 120),
    children: [
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(color: Brand.black, borderRadius: BorderRadius.circular(24)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: const BoxDecoration(color: Brand.red, shape: BoxShape.circle),
              child: const Icon(Icons.loyalty_rounded, color: Brand.white, size: 32),
            ),
            const SizedBox(height: 14),
            Text('CLUB REWARDS', style: displayStyle(28, color: Brand.white)),
            const SizedBox(height: 8),
            const Text(
              'The club\'s loyalty card, in the app. Collect points when your card is scanned at the till, and see what they are worth.',
              style: TextStyle(color: Brand.white, height: 1.4),
            ),
            const SizedBox(height: 8),
            Text('For the club\'s members. We email you a code: no password.', style: TextStyle(color: Brand.white.withValues(alpha: 0.75), fontSize: 13)),
          ],
        ),
      ),
      const SizedBox(height: 22),
      TextField(
        controller: email,
        enabled: !sent,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline_rounded)),
      ),
      if (sent) ...[
        const SizedBox(height: 12),
        Text('If ${email.text.trim()} is a member, a code is on its way. Check your inbox.', style: const TextStyle(color: Brand.grey)),
        const SizedBox(height: 12),
        TextField(
          controller: code,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: displayStyle(26, spacing: 8),
          decoration: const InputDecoration(labelText: 'Six-digit code', counterText: '', prefixIcon: Icon(Icons.pin_outlined)),
        ),
        if (needsName) ...[
          const SizedBox(height: 12),
          TextField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Your name', helperText: 'New to the scheme: your name for the card'),
          ),
        ],
      ],
      if (problem != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            problem!,
            style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w700),
          ),
        ),
      const SizedBox(height: 18),
      BusyButton(
        busy: busy,
        label: sent ? 'Open my card' : 'Email me a code',
        icon: sent ? Icons.credit_card_rounded : Icons.send_rounded,
        onPressed: sent ? verify : send,
      ),
      if (sent)
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() {
                  sent = false;
                  needsName = false;
                  code.clear();
                }),
          child: const Text('Use a different email'),
        ),
    ],
  );
}
