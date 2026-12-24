import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/money.dart';
import '../../core/widgets.dart';
import '../data/more_api.dart';
import '../state/basket.dart';
import '../state/customer_state.dart';
import '../state/extras.dart';
import 'basket_page.dart';
import 'parts.dart';
import 'track_page.dart';

/// Ordering together (owner, 2026-12-13: "Shared basket by link"). The host
/// starts a group and shares its code; friends join with it and add their
/// own food from their own phones; the host checks out once and the kitchen
/// gets one order, each line marked with whose it is.
class GroupPage extends ConsumerStatefulWidget {
  const GroupPage({super.key, this.every = const Duration(seconds: 6)});
  final Duration every;

  @override
  ConsumerState<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends ConsumerState<GroupPage> {
  Timer? timer;

  @override
  void initState() {
    super.initState();
    _tick();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    timer?.cancel();
    if (ref.read(groupProvider) != null) await ref.read(groupProvider.notifier).refresh();
    if (mounted) timer = Timer(widget.every, _tick);
  }

  @override
  Widget build(BuildContext context) {
    final g = ref.watch(groupProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('ORDER TOGETHER')),
      body: g == null ? const _StartOrJoin() : _Group(state: g),
    );
  }
}

class _StartOrJoin extends ConsumerStatefulWidget {
  const _StartOrJoin();
  @override
  ConsumerState<_StartOrJoin> createState() => _StartOrJoinState();
}

class _StartOrJoinState extends ConsumerState<_StartOrJoin> {
  final name = TextEditingController();
  final code = TextEditingController();
  bool busy = false;
  String? problem;

  @override
  void initState() {
    super.initState();
    ContactMemory.read().then((c) {
      if (mounted && name.text.isEmpty) name.text = c.name.split(' ').first;
    });
  }

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> go({required bool start}) async {
    final n = name.text.trim();
    if (n.isEmpty) return setState(() => problem = 'Please enter your first name, so everyone knows whose food is whose.');
    if (!start && code.text.trim().length != 6) return setState(() => problem = 'The code has 6 letters and numbers.');
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      final g = ref.read(groupProvider.notifier);
      start ? await g.start(n) : await g.join(code.text, n);
      HapticFeedback.mediumImpact();
    } on ApiException catch (e) {
      if (mounted) setState(() => problem = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(color: Brand.red, borderRadius: BorderRadius.circular(24)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.groups_rounded, color: Brand.white, size: 44),
            const SizedBox(height: 10),
            Text('ONE BASKET FOR THE WHOLE TABLE', style: displayStyle(24, color: Brand.white)),
            const SizedBox(height: 10),
            for (final s in const [
              'Start a group and share the code.',
              'Everyone adds their own food on their own phone.',
              'You check out once: one order to the kitchen, each dish marked with a name.',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 3),
                      child: Icon(Icons.check_circle_rounded, size: 18, color: Brand.white),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(s, style: const TextStyle(color: Brand.white, height: 1.35)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 22),
      TextField(
        controller: name,
        textCapitalization: TextCapitalization.words,
        maxLength: 40,
        decoration: const InputDecoration(labelText: 'Your first name', counterText: '', prefixIcon: Icon(Icons.person_outline_rounded)),
      ),
      const SizedBox(height: 14),
      BusyButton(label: 'Start a group', icon: Icons.add_rounded, busy: busy, onPressed: () => go(start: true)),
      const SizedBox(height: 26),
      Row(
        children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text('OR JOIN ONE', style: displayStyle(15, color: Brand.grey)),
          ),
          const Expanded(child: Divider()),
        ],
      ),
      const SizedBox(height: 18),
      TextField(
        controller: code,
        textCapitalization: TextCapitalization.characters,
        maxLength: 6,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]'))],
        style: displayStyle(24, spacing: 6),
        decoration: const InputDecoration(labelText: 'Group code', counterText: '', prefixIcon: Icon(Icons.vpn_key_outlined)),
      ),
      const SizedBox(height: 14),
      OutlinedButton.icon(onPressed: busy ? null : () => go(start: false), icon: const Icon(Icons.login_rounded), label: const Text('Join the group')),
      if (problem != null)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            problem!,
            style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w700),
          ),
        ),
    ],
  );
}

class _Group extends ConsumerWidget {
  const _Group({required this.state});
  final GroupState state;

  Future<void> share(BuildContext context, String code) async {
    final text = 'Join my Scrum V Café & Bistro group order: open the Scrum V Express app, tap Order together, and enter the code $code';
    await Clipboard.setData(ClipboardData(text: text));
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: 'Scrum V group order'));
    } catch (_) {
      if (context.mounted) showMessage(context, 'Copied. Paste it to your friends.');
    }
  }

  Future<void> run(BuildContext context, Future<void> Function() f) async {
    try {
      await f();
    } on ApiException catch (e) {
      if (context.mounted) showMessage(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = state.view;
    final g = ref.read(groupProvider.notifier);
    if (v == null) return const Center(child: CircularProgressIndicator());
    if (v.ordered) {
      return EmptyState(
        icon: Icons.celebration_rounded,
        title: 'Order placed',
        text: v.youHost ? 'The kitchen has your group\'s order.' : 'The host has placed the group\'s order. Follow it here.',
        action: v.orderPublicId == null ? null : 'Follow the order',
        onAction: () async {
          final id = v.orderPublicId!;
          await g.forget();
          ref.read(basketProvider.notifier).clear();
          if (context.mounted) Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => TrackPage(publicId: id)));
        },
      );
    }
    final basket = ref.watch(basketCountProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: Brand.black, borderRadius: BorderRadius.circular(24)),
          child: Column(
            children: [
              Text('GROUP CODE', style: displayStyle(14, color: Brand.white.withValues(alpha: 0.7), spacing: 2)),
              const SizedBox(height: 6),
              SelectableText(v.code, style: displayStyle(44, color: Brand.white, spacing: 10)),
              const SizedBox(height: 4),
              Text(
                v.open ? 'Friends join with this code in Order together.' : (v.message ?? ''),
                textAlign: TextAlign.center,
                style: TextStyle(color: Brand.white.withValues(alpha: 0.8)),
              ),
              const SizedBox(height: 14),
              if (v.open)
                FilledButton.icon(onPressed: () => share(context, v.code), icon: const Icon(Icons.ios_share_rounded), label: const Text('Share the code')),
            ],
          ),
        ),
        if (state.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              state.error!,
              style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w700),
            ),
          ),
        const SizedBox(height: 8),
        SectionHeading('Who\'s in (${v.members.length})', subtitle: '${v.count} items · ${money(v.totalMinor)} so far'),
        for (final m in v.members) _MemberCard(member: m),
        const SizedBox(height: 8),
        if (v.open)
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).popUntil((r) => r.isFirst);
              ref.read(customerTabProvider.notifier).go(1);
            },
            icon: const Icon(Icons.restaurant_menu_rounded),
            label: Text(basket == 0 ? 'Add my food from the menu' : 'Add more from the menu'),
          ),
        const SizedBox(height: 12),
        if (v.youHost) ...[
          if (v.open)
            OutlinedButton.icon(
              onPressed: () => run(context, () => g.act('lock')),
              icon: const Icon(Icons.lock_outline_rounded),
              label: const Text('Stop changes'),
            )
          else
            OutlinedButton.icon(
              onPressed: () => run(context, () => g.act('unlock')),
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Let people change again'),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: v.count == 0 ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BasketPage(group: true))),
            icon: const Icon(Icons.shopping_bag_rounded),
            label: Text('Check out for everyone · ${money(v.totalMinor)}'),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Cancel the group?'),
                  content: const Text('Nothing has been ordered. Everyone\'s food in the group is dropped.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancel the group')),
                  ],
                ),
              );
              if (ok == true && context.mounted) await run(context, () => g.act('close'));
            },
            child: const Text('Cancel the group'),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Brand.redWash, borderRadius: BorderRadius.circular(16)),
            child: const Row(
              children: [
                Icon(Icons.info_outline_rounded, color: Brand.red),
                SizedBox(width: 10),
                Expanded(child: Text('Your basket is your part of the group. The person who started it checks out for everyone.')),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => run(context, () async {
              await g.leave();
              ref.read(basketProvider.notifier).clear();
            }),
            child: const Text('Leave the group'),
          ),
        ],
      ],
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.member});
  final GroupMember member;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Brand.white,
      borderRadius: BorderRadius.circular(Brand.radius),
      border: Border.all(color: member.you ? Brand.red : Brand.line, width: member.you ? 2 : 1),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: member.host ? Brand.red : Brand.black,
              child: Text(
                member.name.isEmpty ? '?' : member.name[0].toUpperCase(),
                style: const TextStyle(color: Brand.white, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text('${member.name}${member.you ? ' (you)' : ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            if (member.host) const Badge2('Host'),
            const SizedBox(width: 8),
            Text(money(member.subtotalMinor), style: displayStyle(17)),
          ],
        ),
        if (member.lines.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8, left: 46),
            child: Text('Nothing yet', style: TextStyle(color: Brand.grey)),
          )
        else
          for (final l in member.lines)
            Padding(
              padding: EdgeInsets.only(top: 6, left: l.isModifier ? 62 : 46),
              child: Text(l.isModifier ? '+ ${l.name}' : '${l.qty} × ${l.name}', style: TextStyle(color: l.isModifier ? Brand.grey : Brand.black)),
            ),
        if (member.problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 46),
            child: Text(member.problem!, style: const TextStyle(color: Brand.danger)),
          ),
      ],
    ),
  );
}
