/// Tap to Pay on iPhone, introduced (Apple's App Requirements and Review
/// guide v1.8, 2026-11-04):
///
///   3.1 / 3.2 / 6.2  a full-screen introduction, seen by every eligible user
///                    at least once, in Apple's approved words
///   3.4 / 3.5        a clear action to set it up (Apple's own terms screen)
///   3.8 / 3.8.1      only a manager accepts the terms; anyone else is told
///                    to ask one
///   3.9.1            a progress screen while the iPhone is being configured
///   4.2              Apple's merchant education straight after the terms
///                    (apple_tap_guide.dart)
///   3.9              then an invitation to try it
///   5.12             notifications asked for here, well before checkout
///
/// No pictures of iPhones or Tap to Pay are drawn (Apple's marketing rules):
/// the words, and the wave.3.right.circle symbol Apple asks for.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../counter/ui/receipt_view.dart' show askManager;
import '../data/session.dart';
import '../data/till_permissions.dart';
import '../payments/stripe_tap.dart';
import 'apple_tap_guide.dart';
import 'tap_to_pay_mark.dart';
import 'theme.dart';
import 'tv.dart' show GoDevice;
import 'package:vesopa_go/l10n/tr.dart';

/// Apple's approved copy (Tap to Pay on iPhone Marketing Guide).
const ttpHeadline = 'Tap to Pay on iPhone';
const ttpBody = 'Accept physical debit and credit cards as well as Apple Pay and other digital wallets. Right on your iPhone.';
const ttpLegal = 'Some contactless cards may not be accepted. Transaction limits may apply. '
    'The Contactless Symbol is a trademark owned by and used with permission of EMVCo, LLC.';

/// Shows the introduction once on this iPhone for this venue, and once more
/// to the first manager when somebody else saw it first: only they can set it
/// up. Asked at every opening whether this iPhone can do it at all, so one
/// that cannot is never offered it ([tapSupported]).
Future<void> maybeShowTapToPayIntro(BuildContext context, WidgetRef ref) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
  if (GoDevice.isIpad) return; // iPhone only
  final pay = ref.read(paymentsProvider);
  if (pay is! StripeTapToPay) return;
  if (await pay.whyUnavailable(manager: true) != null || !context.mounted) return;
  final s = ref.read(tapProvider);
  final manager = s.clerk?.can(TillPermission.isManager) ?? false;
  final office = s.venue?.office ?? '';
  final key = manager ? 'go_ttp_intro_$office' : 'go_ttp_intro_staff_$office';
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool('go_ttp_intro_$office') == true || prefs.getBool(key) == true || !context.mounted) return;
  await prefs.setBool(key, true);
  if (!context.mounted) return;
  await showTapToPayIntro(context);
}

/// The introduction, full screen; also opened from Settings.
///
/// [reset]: Tap to Pay is started again from nothing instead, after the same
/// introduction and Apple's own screens (owner, 2026-12-24: "why before resetting
/// the tap to pay option Apple screens are not shown").
Future<void> showTapToPayIntro(BuildContext context, {bool setUp = false, bool reset = false}) => Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => TapToPayIntroPage(setUp: setUp, reset: reset),
    ));

enum _Stage { intro, preparing, ready, problem }

class TapToPayIntroPage extends ConsumerStatefulWidget {
  const TapToPayIntroPage({super.key, this.setUp = false, this.reset = false});
  final bool reset;

  /// Straight into set-up (Settings' button), skipping the introduction.
  final bool setUp;
  @override
  ConsumerState<TapToPayIntroPage> createState() => _TapToPayIntroPageState();
}

class _TapToPayIntroPageState extends ConsumerState<TapToPayIntroPage> {
  _Stage _stage = _Stage.intro;
  String? _problem;

  /// Set up on this iPhone already: then it is ready for everyone (null: not
  /// read yet).
  bool? _setUpHere;

  /// A manager's PIN was typed on this page.
  bool _allowed = false;

  bool _taught = false; // Apple's own screens have been shown

  /// How long set-up has run: Stripe provisions a new iPhone (pending,
  /// provisioning, operational) before Apple's terms can appear, a minute or
  /// two the first time, like a card being added to Wallet (2026-11-04).
  final Stopwatch _clock = Stopwatch();
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  bool get _manager => _allowed || (ref.read(tapProvider).clerk?.can(TillPermission.isManager) ?? false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  /// Vesopa Tap to Pay, also where the venue's own cards go to Dojo or Teya and
  /// this iPhone is a Card terminal for its tills.
  StripeTapToPay get _pay => switch (ref.read(paymentsProvider)) {
        final StripeTapToPay p => p,
        _ => StripeTapToPay(ref.read(apiProvider)),
      };

  Future<void> _look() async {
    final done = await _pay.isSetUp();
    if (!mounted) return;
    setState(() => _setUpHere = done);
    if (widget.setUp && (done || _manager)) await _setUp();
  }

  /// Somebody else is signed on: a manager can set it up here with their PIN.
  Future<void> _askManager() async {
    if (await askManager(context, ref, why: tr('Set up Tap to Pay on iPhone')) == null || !mounted) return;
    setState(() => _allowed = true);
    await _setUp();
  }

  Future<void> _setUp() async {
    final pay = _pay;
    if (widget.reset && !_taught) {
      await showAppleTapGuide(context);
      if (!mounted) return;
      _taught = true;
    }
    setState(() => _stage = _Stage.preparing);
    _clock
      ..reset()
      ..start();
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    final why = widget.reset ? await pay.reset(manager: _manager) : await pay.prepare(manager: _manager);
    _tick?.cancel();
    _clock.stop();
    if (!mounted) return;
    if (why != null) {
      setState(() {
        _stage = _Stage.problem;
        _problem = why;
      });
      return;
    }
    if (!_taught) {
      _taught = true;
      await showAppleTapGuide(context);
    }
    final p = await SharedPreferences.getInstance();
    await p.setBool('go_ttp_guide_seen', true);
    if (mounted) setState(() => _stage = _Stage.ready);
  }


  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final ink = context.goLimeInk;
    Widget body;
    List<Widget> buttons;
    switch (_stage) {
      case _Stage.preparing:
        // Apple 3.9.1: the user sees that Tap to Pay is not ready yet, and how
        // far it has got once the reader reports it.
        body = Column(mainAxisSize: MainAxisSize.min, children: [
          ValueListenableBuilder<double?>(
            valueListenable: StripeTapToPay.setUpProgress,
            builder: (context, done, _) => done == null
                ? const SizedBox(width: 56, height: 56, child: CircularProgressIndicator(strokeWidth: 5))
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('${(done * 100).round()}%', key: const ValueKey('ttp-progress'),
                        style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
                    const SizedBox(height: 12),
                    ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: done, minHeight: 10)),
                  ]),
          ),
          const SizedBox(height: 24),
          Text(tr('Getting Tap to Pay on iPhone ready'), textAlign: TextAlign.center, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Text(_elapsed(_clock.elapsed), key: const ValueKey('ttp-timer'),
              style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
          const SizedBox(height: 10),
          Text(
              _clock.elapsed.inSeconds < 150
                  ? tr('Vesopa is setting up Tap to Pay on this iPhone, usually a minute or two the first time. Apple\'s Tap to Pay terms appear when it is done: accept them. Keep Vesopa Go open.')
                  : tr('Still setting up. This can take a few minutes on a new iPhone; keep Vesopa Go open.'),
              textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: context.goMuted)),
        ]);
        buttons = const [];
      case _Stage.ready:
        // Apple 3.9: invite them to try it.
        body = Column(mainAxisSize: MainAxisSize.min, children: [
          TapToPayMark(size: 72, color: ink),
          const SizedBox(height: 24),
          Text(tr('Tap to Pay on iPhone is ready'), textAlign: TextAlign.center, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Text(tr('Try it now: ring up an item, choose Tap to Pay on iPhone at checkout and ask the customer to hold their card or device near the top of this iPhone.'),
              textAlign: TextAlign.center, style: t.bodyLarge),
        ]);
        buttons = [
          FilledButton(key: const ValueKey('ttp-try'), onPressed: () => Navigator.pop(context), child: Text(tr('Try it now'))),
        ];
      case _Stage.problem:
        body = Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.info_outline_rounded, size: 56, color: context.goMuted),
          const SizedBox(height: 18),
          Text(tr('Tap to Pay on iPhone isn\'t ready yet'), textAlign: TextAlign.center, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(_problem ?? '', textAlign: TextAlign.center, style: t.bodyMedium),
        ]);
        buttons = [
          FilledButton(onPressed: _setUp, child: Text(tr('Try again'))),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Not now'))),
        ];
      case _Stage.intro:
        final notAdmin = _setUpHere == false && !_manager;
        body = Column(mainAxisSize: MainAxisSize.min, children: [
          TapToPayMark(size: 72, color: ink),
          const SizedBox(height: 24),
          Text(ttpHeadline, textAlign: TextAlign.center, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          Text(ttpBody, textAlign: TextAlign.center, style: t.titleMedium),
          if (notAdmin) ...[
            const SizedBox(height: 16),
            Text(tapNeedsManager, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: context.goMuted)),
          ],
        ]);
        buttons = [
          if (!notAdmin)
            FilledButton.icon(
              key: const ValueKey('ttp-setup'),
              // Never waits on the "already accepted?" check (2026-11-04: it
              // could hang, which left this button grey): set-up asks
              // again itself and shows Apple's terms when they are needed.
              onPressed: _setUp,
              icon: const TapToPayMark(size: 20),
              label: Text(tr('Set up Tap to Pay on iPhone')),
            )
          else
            FilledButton.icon(
              key: const ValueKey('ttp-manager'),
              onPressed: _askManager,
              icon: const Icon(Icons.key_rounded),
              label: Text(tr('Manager PIN')),
            ),
          TextButton(key: const ValueKey('ttp-later'), onPressed: () => Navigator.pop(context), child: Text(tr('Not now'))),
        ];
    }
    // At the foot of the page; with large letters it goes up and down with the
    // rest, or it leaves the words above no room.
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final legal = [
      if (_stage == _Stage.intro) ...[
        const SizedBox(height: 14),
        Text(ttpLegal, textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: context.goMuted)),
      ],
    ];
    return Scaffold(
      backgroundColor: context.goDeep,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 12, 28, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: Center(child: SingleChildScrollView(child: Column(children: [body, if (large) ...legal])))),
            for (final b in buttons) Padding(padding: const EdgeInsets.only(top: 10), child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: b)),
            if (!large) ...legal,
          ]),
        ),
      ),
    );
  }
}

String _elapsed(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
