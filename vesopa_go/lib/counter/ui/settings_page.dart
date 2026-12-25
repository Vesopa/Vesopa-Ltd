/// Settings: one list of sections, the same on every device. Everything about
/// cards is here too (owner, 2026-12-25: "the Cards page should be inside
/// Settings"), and each section says in the list how it is now.
///
/// To add a row, put it in its section in [_sections]; the layouts below only
/// arrange what is there.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vesopa_go/advisor/advisor_page.dart' show openVesopaAi;
import 'package:vesopa_go/advisor/advisor_widgets.dart' show AiMark;
import 'package:vesopa_go/config/constants.dart' show authIssuer;
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/nfc/card_read_sheet.dart';
import 'package:vesopa_go/nfc/nfc_state.dart';
import 'package:vesopa_go/payments/stripe_tap.dart' show StripeTapToPay;
import 'package:vesopa_go/play/play_home.dart';
import 'package:vesopa_go/reader/vesopa_reader.dart';
import 'package:vesopa_go/remote/remote_page.dart';
import 'package:vesopa_go/ui/accent.dart';
import 'package:vesopa_go/ui/add_printers_tile.dart';
import 'package:vesopa_go/ui/app_version.dart';
import 'package:vesopa_go/ui/appearance.dart';
import 'package:vesopa_go/ui/apple_tap_guide.dart';
import 'package:vesopa_go/ui/device_prefs.dart';
import 'package:vesopa_go/ui/gateway_mark.dart';
import 'package:vesopa_go/ui/go_frame.dart';
import 'package:vesopa_go/ui/pages/connection_page.dart';
import 'package:vesopa_go/ui/pages/features_page.dart';
import 'package:vesopa_go/ui/pages/licences_page.dart';
import 'package:vesopa_go/ui/pages/link_screen_page.dart';
import 'package:vesopa_go/ui/pages/member_sheet.dart';
import 'package:vesopa_go/ui/pages/onboarding.dart' show OnboardingPage, onboardingGateProvider;
import 'package:vesopa_go/ui/pages/play_page.dart';
import 'package:vesopa_go/ui/pages/switch_venue.dart';
import 'package:vesopa_go/ui/sounds.dart';
import 'package:vesopa_go/ui/tap_to_pay_intro.dart';
import 'package:vesopa_go/ui/tap_to_pay_mark.dart';
import 'package:vesopa_go/ui/theme.dart';
import 'package:vesopa_go/ui/tv.dart' show GoDevice;
import 'package:vesopa_go/ui/vesopa_reader_tile.dart';

import '../../display/data/display_hub.dart';
import '../../modes/device_mode.dart';
import '../../payments/go_terminal.dart';
import '../data/lite_state.dart';
import 'dojo_checklist_page.dart';
import 'payment_tabs.dart';
import 'printer_scan.dart';
import 'receipt_print.dart';
import 'sales_page.dart';
import 'stripe_checklist_page.dart';

enum SettingsLayout { onePage, twoSides }

/// How the sections are laid out, until the owner has picked one (2026-12-25):
/// all of them on one page, or a list with the chosen one beside it (on a
/// phone, a list with a page each). To finish: delete the other one's widget
/// ([_OnePage] or [_TwoSides] with [_SectionPage]), then this.
const settingsLayout = SettingsLayout.twoSides;

/// From this width the chosen section is beside the list.
const _twoSidesFrom = 840.0;

/// One section of Settings.
class SettingsSection {
  const SettingsSection(this.id, this.icon, this.title, this.now, this.groups, {this.page});
  final String id;
  final IconData icon;
  final String title;

  /// How it is now, under its name in the list, with a dot when that is good
  /// or bad.
  final ({String text, bool? ok}) now;
  final List<SettingsGroup> groups;

  /// A page that is the whole section, instead of one row that opens it; with
  /// a bar of its own, or without beside the list.
  final Widget Function(bool bar)? page;
}

/// Rows in one card, with a small title over it when the section has several.
class SettingsGroup {
  const SettingsGroup(this.rows, {this.title});
  final List<Widget> rows;
  final String? title;
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.layout = settingsLayout});
  final SettingsLayout layout;

  @override
  Widget build(BuildContext context) => _Now(
        builder: (context, sections) => switch (layout) {
          SettingsLayout.onePage => _OnePage(sections),
          SettingsLayout.twoSides => _TwoSides(sections),
        },
      );
}

/// The sections as they are now, built again whenever something they say
/// changes.
class _Now extends ConsumerStatefulWidget {
  const _Now({required this.builder});
  final Widget Function(BuildContext context, List<SettingsSection> sections) builder;

  @override
  ConsumerState<_Now> createState() => _NowState();
}

class _NowState extends ConsumerState<_Now> {
  String _printer = '';

  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    // NFC may have been switched on in the phone's own settings.
    _life = AppLifecycleListener(onResume: () => ref.invalidate(nfcStateProvider));
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  // As it opens, and on the way back from a page over it.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.of(context)?.isCurrent ?? true) unawaited(_again());
  }

  /// What is kept on the device and tells nobody when it changes, read again.
  Future<void> _again() async {
    final printer = await receiptPrinter();
    if (mounted) setState(() => _printer = printer);
  }

  @override
  Widget build(BuildContext context) => ReaderWatch(
        child: ListenableBuilder(
          listenable: Listenable.merge([VesopaReaders.paired, VesopaReaders.link]),
          builder: (context, _) => StreamBuilder<void>(
            stream: GoDisplayHub.instance.changes,
            builder: (context, _) => Consumer(
              builder: (context, ref, _) => widget.builder(context, _sections(context, ref, printer: _printer, again: _again)),
            ),
          ),
        ),
      );
}

// ---- What is in Settings ----------------------------------------------------------

/// A row that opens something, and says how that is now.
Widget _row(Widget leading, String title, {String? now, bool? ok, VoidCallback? onTap, Widget? trailing}) => ListTile(
      leading: leading,
      title: Text(title),
      subtitle: now == null ? null : StateLine(now, ok: ok),
      trailing: trailing ?? (onTap == null ? null : const Icon(Icons.chevron_right_rounded)),
      onTap: onTap,
    );

Future<void> _open(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

List<SettingsSection> _sections(BuildContext context, WidgetRef ref, {required String printer, required Future<void> Function() again}) {
  final s = ref.watch(tapProvider);
  final config = s.config;
  final settings = ref.watch(liteSettingsProvider);
  final manager = s.clerk?.can(TillPermission.isManager) ?? false;
  final connected = s.venue?.mode == VenueMode.connected && !s.demo;
  final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
  final iOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  // Cards.
  final gateway = ref.watch(cardGatewayProvider);
  final stripe = gateway == CardGateway.stripe;
  final stripeStatus = ref.watch(stripeStatusProvider);
  final via = cardVia(settings, config, tablet: tablet);
  final reader = VesopaReaders.current;
  final link = VesopaReaders.link.value;
  final tapHere = stripe && tapToPayHere(context) && tapToPayWhyNot(config, tablet: tablet) == null;
  final nfc = ref.watch(nfcStateProvider).value?.problem;

  // Screens. A Bangladesh venue has none until it has asked for them.
  final screens = !s.demo && (config.featureOn('kitchen') || config.featureOn('display'));
  final displays = GoDisplayHub.instance.paired;
  final displaysOn = displays.where((d) => d.online).length;
  final play = ref.watch(playHomeProvider);
  final spotify = play.has('spotify', 'connected'), apple = play.has('apple', 'connected');

  final mode = ref.watch(deviceModeProvider);
  final signup = s.demo ? null : ref.watch(onboardingGateProvider).value;
  final checksLeft = (signup?['pending'] as List? ?? const []).length;

  return [
    // First, on every device (owner, 2026-12-21: "where is the language switch
    // each device?"). Iaith is the Welsh word, for whoever cannot read the
    // English one.
    SettingsSection('language', Icons.language_rounded, '${tr('Language')} · Iaith', (
      text: Lang.mine == null ? tr('The venue\'s: {0}', [languageNames[Lang.current.value]]) : languageNames[Lang.mine]!,
      ok: null,
    ), [
      SettingsGroup([_Languages(changed: again)]),
    ]),

    SettingsSection('screens', Icons.tv_rounded, tr('Screens, TVs and music'), (
      text: displays.isNotEmpty
          ? tr('{0} of {1} displays on', [displaysOn, displays.length])
          : spotify
              ? tr('Spotify connected')
              : apple
                  ? tr('Apple Music connected')
                  : screens
                      ? tr('Kitchen TVs, customer displays, Vesopa Play')
                      : tr('Vesopa Play'),
      ok: displays.isNotEmpty ? displaysOn == displays.length : (spotify || apple ? true : null),
    ), [
      SettingsGroup([
        if (screens) ...[
          _row(const Icon(Icons.settings_remote_rounded), tr('Control a screen or TV'),
              now: tr('This device as the remote for a kitchen TV or customer display'), onTap: () => _open(context, const ScreensRemotePage())),
          _row(const Icon(Icons.qr_code_scanner_rounded), tr('Connect a screen or TV'),
              now: tr('Scan the code a new screen shows'), onTap: () => connectScreen(context, ref)),
        ],
        _row(const Icon(Icons.queue_music_rounded), tr('Vesopa Play (Music)'),
            now: spotify
                ? tr('Spotify connected')
                : apple
                    ? tr('Apple Music connected')
                    : tr('Spotify and Apple Music: the music and the speaker'),
            ok: spotify || apple ? true : null,
            onTap: () => _open(context, const PlayPage())),
      ]),
      // Following this device: a Go device or a Windows display shows a code;
      // connect it here (display/data/display_hub.dart).
      if (connected && screens) SettingsGroup(title: tr('Customer displays'), _displayRows(context, again)),
    ]),

    SettingsSection('cards', Icons.credit_card_rounded, tr('Cards and payments'), (
      text: reader != null
          ? link.ready
              ? tr('Vesopa Reader connected')
              : link.ok == null
                  ? tr('Checking…')
                  : tr('Vesopa Reader not connected')
          : config.bangladesh
              ? tr('QR Pay with BosheBoshe')
              : switch (via) {
                  'tap' => tr('Tap to Pay on this device'),
                  'qr' => tr('QR Pay'),
                  _ => gateway == null ? tr('Card machine') : cardMachineTitle(gateway),
                },
      ok: reader == null ? null : link.ok,
    ), [
      if (config.bangladesh)
        SettingsGroup([
          _row(const Icon(Icons.qr_code_2_rounded), tr('QR Pay with BosheBoshe'),
              now: config.qrPay.environment == 'live'
                  ? tr('Live: customers scan the bill\'s QR and pay with bKash, Nagad, Rocket or a card')
                  : tr('Practice until Vesopa approves the venue: nothing is charged')),
        ])
      else
        SettingsGroup(title: tr('Taking cards'), [
          if (gateway != null)
            _row(const Icon(Icons.account_balance_rounded), tr('Card payments go through'),
                now: switch (gateway) {
                  CardGateway.stripe when stripeStatus.isLoading => tr('Checking…'),
                  CardGateway.stripe => switch (stripeStatus.value) {
                      null => tr('Could not be checked just now'),
                      final on => '${on.live ? tr('Live') : tr('Test mode')} · ${on.ready ? tr('Account ready to take cards') : tr('Account not ready to take cards')}',
                    },
                  CardGateway.teya => config.teya.environment == 'live' ? tr('Live') : tr('Test mode'),
                  CardGateway.dojo => config.environment == 'live' ? tr('Live') : tr('Test mode'),
                },
                trailing: const GatewayBadge(label: '')),
          // Tap to Pay | Card Machines | QR Pay, and Teya | Dojo | Vesopa Reader
          // under Card Machines: chosen on the device (owner, 2026-12-20).
          PaymentTabs(key: ValueKey('tabs-${GoTerminalChoice.current?.deviceId}')),
          // The venue's reader, or this device's machine: which, and is it ready.
          if (gateway != null && (stripe || via == 'machine')) _MachineRow(gateway, key: ValueKey('machine-$gateway')),
          if (connected)
            _row(const Icon(Icons.send_to_mobile_rounded), tr('Send card payments to another device'),
                now: GoTerminalChoice.current == null
                    ? tr('Another device running Vesopa Go as a Card terminal takes the tap.')
                    : tr('Card payments go to {0}.', [GoTerminalChoice.current!.name]),
                ok: GoTerminalChoice.current == null ? null : true,
                onTap: () => _open(context, const GoTerminalPickPage())),
          // The small one (ESP32 + PN532): cards and tags, and test payments.
          if (!s.demo) const VesopaReaderTile(),
          // Where a refund is recorded: Receipts, with its Card filter.
          _row(const Icon(Icons.receipt_long_rounded), tr('Card payments and refunds'),
              now: tr('Today\'s card payments, and money back to a card'),
              // It has its own heading.
              onTap: () => _open(context, Scaffold(appBar: AppBar(), body: const SalesPage()))),
          // Tap to Pay needs NFC: when it is off or missing, say so and why.
          if (via == 'tap' && nfc != null && !(stripe && stripeStatus.value?.live != true))
            ListTile(
              leading: const Icon(Icons.warning_amber_rounded, color: Tp.amber),
              title: Text(tr('Tap to Pay is unavailable')),
              subtitle: Text(nfc),
              trailing: TextButton(
                onPressed: () => iOS ? DevicePrefs.openSystemSettings('app') : DevicePrefs.openNfcSettings(),
                child: Text(iOS ? tr('Settings') : tr('NFC settings')),
              ),
            ),
          if (tapHere && iOS)
            _row(const TapToPayMark(size: 24), tr('Set up Tap to Pay on this iPhone'),
                now: tr('Apple\'s terms, accepted once by the venue\'s account holder'), onTap: () => showTapToPayIntro(context, setUp: true)),
          if (stripe && tapToPayHere(context) && iOS)
            _row(const Icon(Icons.help_outline_rounded), tr('How to use Tap to Pay on iPhone'),
                now: tr('Apple\'s own introduction'), onTap: () => showAppleTapGuide(context)),
          // Owner, 2026-12-17: start Tap to Pay again from nothing when it is stuck.
          // Never on an iPad, which has none (2026-12-24), and only where it can
          // work: elsewhere the tab above says why not.
          if (tapHere)
            _row(const Icon(Icons.restart_alt_rounded), tr('Reset Tap to Pay'),
                now: tr('Sets Vesopa Tap to Pay up again on this device, if it keeps failing'), onTap: () => _resetTapToPay(context, ref)),
        ]),
      // Every clerk's, whatever their keys: whose card is it, what is on it.
      SettingsGroup(title: tr('Check a card'), [
        if (config.featureOn('customers'))
          _row(const Icon(Icons.card_membership_rounded), tr('Check a member\'s card'),
              now: tr('Whose it is, their level and points'), onTap: () => MemberSheet.open(context)),
        if (config.featureOn('gift_cards'))
          _row(const Icon(Icons.card_giftcard_rounded), tr('Check a gift card\'s balance'),
              now: tr('What is left on it'), onTap: () => MemberSheet.open(context, gift: true)),
        _row(const Icon(Icons.badge_rounded), tr('Read a staff card'),
            now: GoDevice.hasNfc || reader != null ? tr('Its number, for the back office') : tr('Needs a phone that takes taps, or a Vesopa Reader'),
            onTap: () => _readStaffCard(context)),
      ]),
    ]),

    // NOTIFICATIONS GO HERE, id 'notifications' (lib/ui/notification_settings.dart):
    // SettingsSection('notifications', Icons.notifications_rounded, tr('Notifications'), (text: notificationSummary(ref), ok: null), const [
    //   SettingsGroup([NotificationRows()]),
    // ]),

    SettingsSection('printing', Icons.print_rounded, tr('Printing'), (text: printer.isEmpty ? tr('No receipt printer') : printer, ok: null), [
      SettingsGroup([
        _ReceiptPrinterTile(printer, changed: again),
        // It draws a card of its own: not inside this one.
        if (!s.demo)
          Theme(
            data: Theme.of(context).copyWith(cardTheme: const CardThemeData(color: Colors.transparent, elevation: 0, margin: EdgeInsets.zero, shape: RoundedRectangleBorder())),
            child: const AddPrintersTile(),
          ),
      ]),
    ]),

    SettingsSection('network', Icons.router_rounded, tr('Network and hardware'), (
      text: s.online ? (s.pendingSync == 0 ? tr('Online') : tr('{0} waiting to send', [s.pendingSync])) : tr('Offline'),
      ok: s.online && s.pendingSync == 0,
    ), [
      SettingsGroup([
        _row(const Icon(Icons.router_rounded), tr('Network and hardware'),
            now: tr('Wi-Fi, the back office, the venue network, the card reader and printer'), onTap: () => _open(context, const ConnectionPage())),
      ]),
    ], page: (bar) => ConnectionPage(bar: bar)),

    SettingsSection('selling', Icons.point_of_sale_rounded, tr('Selling'), (text: tr('Allergen alerts, sounds'), ok: null), [
      SettingsGroup([
        SwitchListTile(
          title: Text(tr('Allergen alerts')),
          value: settings.allergenAlerts,
          onChanged: (v) => ref.read(liteSettingsProvider.notifier).set(allergenAlerts: v),
        ),
        _Switch(tr('Sounds'), read: () => !GoSounds.muted, write: (v) async {
          await GoSounds.setMuted(!v);
          if (v) unawaited(GoSounds.play(config.go, GoSound.approved));
        }),
      ]),
    ]),

    SettingsSection('look', Icons.palette_rounded, tr('Look'), (
      text: [
        switch (ref.watch(appearanceProvider)) { ThemeMode.light => tr('Day'), ThemeMode.dark => tr('Night'), ThemeMode.system => tr('System') },
        ref.watch(accentProvider).name,
      ].join(' · '),
      ok: null,
    ), [
      const SettingsGroup([_DayOrNight(), _AccentPicker(), _MarkRadiusTile()]),
      // The idle screen on this device: the venue's picture filling it or
      // shown whole, and what goes over it.
      SettingsGroup(title: tr('Idle screen'), [
        const _IdlePicture(),
        _Switch(tr('Logo, name and clock'), read: () => DevicePrefs.idleTop, write: (v) => DevicePrefs.setIdle(top: v)),
        _Switch(tr('The venue\'s message'), now: tr('Back office, Till settings, Idle screen'), read: () => DevicePrefs.idleMessage, write: (v) => DevicePrefs.setIdle(message: v)),
        _Switch(tr('Darken the picture'), now: tr('So the words read on any picture'), read: () => DevicePrefs.idleShade, write: (v) => DevicePrefs.setIdle(shade: v)),
      ]),
    ]),

    SettingsSection('device', tablet ? Icons.tablet_rounded : Icons.smartphone_rounded, tr('This device'), (
      text: tr('Runs as {0}', [mode.mode?.label ?? DeviceMode.epos.label]),
      ok: null,
    ), [
      SettingsGroup([
        // EPOS, Kitchen or Customer display (owner, 2026-11-03): the back
        // office's choice, else the device's, changed here by a manager.
        if (connected)
          _row(Icon(mode.mode?.icon ?? Icons.point_of_sale_rounded), tr('Runs as {0}', [mode.mode?.label ?? DeviceMode.epos.label]),
              now: mode.fixed
                  ? tr('Set in the back office (Devices)')
                  : manager
                      ? ref.watch(lockedModesProvider).containsAll({DeviceMode.kitchen, DeviceMode.display})
                          ? tr('Use this device as a card terminal instead. Kitchen and customer display need a till plan.')
                          : tr('Use this device as Vesopa Kitchen or a customer display instead')
                      : tr('A manager can change this'),
              trailing: Icon(mode.fixed ? Icons.lock_rounded : Icons.chevron_right_rounded),
              onTap: mode.fixed || !manager
                  ? null
                  : () {
                      // The chooser is the first page: nothing of Settings over it.
                      Navigator.of(context).popUntil((r) => r.isFirst);
                      ref.read(deviceModeProvider.notifier).forget();
                    }),
        _Switch(tr('Keep the screen on'), read: () => DevicePrefs.keepAwake, write: (v) => DevicePrefs.set(awake: v)),
        _Switch(tr('Full screen'), read: () => DevicePrefs.fullScreen, write: (v) => DevicePrefs.set(full: v)),
        const _Background(),
      ]),
    ]),

    SettingsSection('venue', Icons.storefront_rounded, tr('Your venue'), (
      text: checksLeft > 0 ? tr('{0} account check{1} left', [checksLeft, checksLeft == 1 ? '' : 's']) : s.venue?.name ?? '',
      ok: checksLeft > 0 ? false : null,
    ), [
      SettingsGroup([
        // The venue's own logo (the club crest at Pontardawe RFC), Go's mark
        // when it has none.
        ListTile(
          leading: const SizedBox(width: 48, height: 48, child: Center(child: VenueMark(height: 44, maxWidth: 48))),
          title: Text(s.venue?.name ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(s.demo
              ? tr('Demo: nothing is real')
              : (s.venue?.test ?? false)
                  ? tr('For training. Nothing done there is real.')
                  : tr('Signed in on this device')),
        ),
        // A venue that signed up in Go or on go.vesopa.com: its identity,
        // business, bank and licence checks (onboarding.dart). Steps left for
        // later stay in sight (owner, 2026-11-18: "keep the state where it's
        // not verified").
        if (!s.demo && (s.venue?.mode == VenueMode.standalone || signup?['signed_up'] == true))
          _row(Icon(checksLeft > 0 ? Icons.schedule_rounded : Icons.verified_user_rounded, color: checksLeft > 0 ? Tp.amber : null), tr('Account checks'),
              now: checksLeft > 0
                  ? config.bangladesh
                      ? tr('{0} step{1} still to come. QR payments are practice until Vesopa approves the venue.', [checksLeft, checksLeft == 1 ? '' : 's'])
                      : tr('{0} check{1} left for later. Card payments stay limited until they are done.', [checksLeft, checksLeft == 1 ? '' : 's'])
                  : config.bangladesh
                      ? tr('Your identity, business and payout account, approved by Vesopa')
                      : tr('Your identity, business, bank and licence, for live card payments'),
              ok: checksLeft > 0 ? false : null,
              onTap: () => _open(context, const OnboardingPage())),
        // Managers only (2026-11-16).
        if (!s.demo && manager && config.featureOn('ai'))
          _row(const AiMark(size: 28), tr('Vesopa AI'),
              now: tr('Your business, explained: today\'s briefing, and answers about sales, stock, profit and the team'), onTap: () => openVesopaAi(context, ref)),
        // A Bangladesh venue's QR starter set: ask Vesopa for the rest (2026-12-10).
        if (config.bangladesh && config.features.isNotEmpty)
          _row(const Icon(Icons.add_circle_outline_rounded), tr('Request more features'),
              now: tr('Tables, kitchen screens, customers and loyalty, stock and more'), onTap: () => _open(context, const FeaturesPage())),
        _Refresh(demo: s.demo),
        if (!s.demo)
          _row(const Icon(Icons.swap_horiz_rounded), tr('Switch venue'),
              now: tr('Another venue on this Vesopa account, or a test venue for training. Needs a manager\'s PIN'), onTap: () => openSwitchVenue(context, ref)),
      ]),
    ]),

    SettingsSection('about', Icons.info_outline_rounded, tr('About'), (text: tr('Version and licences'), ok: null), [
      SettingsGroup([
        _row(const Icon(Icons.gavel_rounded), tr('Licences'),
            now: tr('Open-source licences, this device\'s Vesopa licence, payment certifications, terms and privacy'), onTap: () => _open(context, const LicencesPage())),
        // The payment companies' own cases, run from this device (owner,
        // 2026-11-03 and 2026-11-07): a manager's, not the staff's.
        if (manager && (gateway == CardGateway.dojo || (stripe && stripeStatus.value?.live == false)))
          _row(const Icon(Icons.fact_check_rounded), tr('Tests for the payment companies'),
              now: stripe
                  ? tr('Approved, declined, no funds, expired, cancelled: run each on the test reader')
                  : tr('Every accreditation case: run it here and share the report'),
              onTap: () => _open(context, stripe ? const StripeChecklistPage() : const DojoChecklistPage())),
      ]),
    ]),

    SettingsSection('leaving', Icons.logout_rounded, tr('Leaving'), (text: s.demo ? tr('Leave the demo') : tr('Sign this device out, or delete your account'), ok: null), [
      SettingsGroup([
        _row(const Icon(Icons.logout_rounded, color: Tp.danger), s.demo ? tr('Leave the demo') : tr('Forget this device'), onTap: () => _forget(context, ref)),
        // Both stores ask that an account made in the app can be deleted from
        // it (App Review 5.1.1(v); Google Play's account deletion policy).
        if (!s.demo)
          _row(const Icon(Icons.person_remove_rounded, color: Tp.danger), tr('Delete my Vesopa account'),
              now: tr('You sign in and confirm it on Vesopa\'s account page'), onTap: () => _deleteAccount(context)),
      ]),
    ]),
  ];
}

List<Widget> _displayRows(BuildContext context, Future<void> Function() again) {
  final hub = GoDisplayHub.instance;
  return [
    if (hub.paired.isNotEmpty)
      SwitchListTile(
        secondary: const Icon(Icons.lock_rounded),
        title: Text(tr('Lock customer touch')),
        subtitle: Text(tr('Customers cannot touch the display.')),
        value: hub.touchLocked,
        onChanged: (v) {
          hub.setTouchLocked(v);
          again();
        },
      ),
    for (final d in hub.paired)
      _row(Icon(Icons.connected_tv_rounded, color: d.online ? context.goLimeInk : null), d.name,
          now: d.online ? tr('Showing this device\'s sales') : tr('Connected, switched off just now'),
          ok: d.online,
          trailing: TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text(tr('Disconnect {0}?', [d.name])),
                  content: Text(tr('It stops showing this device\'s sales. A TV leaves the venue and shows its QR code again, ready to be connected.')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Disconnect'))),
                  ],
                ),
              );
              if (ok == true) hub.unpair(d.device);
            },
            child: Text(tr('Disconnect')),
          )),
    for (final r in hub.requests)
      _row(const Icon(Icons.add_to_queue_rounded), tr('{0} · code {1}', [r.name, r.code]),
          now: tr('Waiting to be connected. Check the code matches the display.'),
          trailing: FilledButton(onPressed: () => hub.accept(r.device), child: Text(tr('Connect')))),
    if (hub.paired.isEmpty && hub.requests.isEmpty)
      _row(const Icon(Icons.connected_tv_rounded), tr('No customer display yet'),
          now: hub.connected
              ? tr('Open Vesopa Go on another device as a Customer display (or the Windows display app). Its code appears here.')
              : tr('Reaching the back office…')),
  ];
}

// ---- What the rows do -------------------------------------------------------------

Future<void> _resetTapToPay(BuildContext context, WidgetRef ref) async {
  // On an iPhone with its introduction, Apple's own screens and a timer.
  if (defaultTargetPlatform == TargetPlatform.iOS) return showTapToPayIntro(context, reset: true);
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(content: Text(tr('Resetting Tap to Pay…'))));
  final why = await StripeTapToPay(ref.read(apiProvider)).reset();
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(why ?? tr('Tap to Pay is set up again and ready.'))));
}

/// A staff card's number, for the back office: it stays until it has been
/// copied or written down.
Future<void> _readStaffCard(BuildContext context) async {
  final id = await readCard(context, title: tr('Read a staff card'), camera: false);
  if (!context.mounted) return;
  if (id == null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('No card read'))));
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.badge_rounded),
      title: Text(tr('Staff card')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        SelectableText(id, textAlign: TextAlign.center, style: Theme.of(c).textTheme.titleLarge?.copyWith(fontFeatures: Tp.tabular)),
        const SizedBox(height: 12),
        Text(tr('Put this number under the person\'s Staff card in the back office.'), textAlign: TextAlign.center),
      ]),
      actions: [
        TextButton.icon(
          onPressed: () => Clipboard.setData(ClipboardData(text: id)),
          icon: const Icon(Icons.copy_rounded),
          label: Text(tr('Copy')),
        ),
        FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Done'))),
      ],
    ),
  );
}

Future<void> _forget(BuildContext context, WidgetRef ref) async {
  final s = ref.read(tapProvider);
  final session = ref.read(tapProvider.notifier);
  final ok = s.demo ||
      await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(tr('Forget this device?')),
              content: Text(s.pendingSync > 0
                  ? tr('{0} sales have not reached the back office yet. They will be lost.', [s.pendingSync])
                  : tr('It will need signing in again to take sales.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Forget it'))),
              ],
            ),
          ) ==
          true;
  if (!ok) return;
  // A phone has this section on a page of its own: not left over the welcome.
  if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  await session.forgetPhone();
}

/// Deleting the person's Vesopa account: what it means, then Vesopa Auth's
/// deletion page, where they sign in and confirm.
Future<void> _deleteAccount(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('Delete your Vesopa account?')),
      content: Text(tr('Your Vesopa account is the one you sign in with on every Vesopa app. Deleting it removes your sign-in and your personal details. A venue\'s sales records are kept for as long as the law requires. You confirm it on Vesopa\'s account page, which opens next.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Continue'))),
      ],
    ),
  );
  if (ok != true) return;
  final opened = await launchUrl(Uri.parse('$authIssuer/delete-account'), mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('Open auth.vesopa.com/delete-account in a browser to delete your Vesopa account.')),
    ));
  }
}

// ---- The rows that keep something of their own ------------------------------------

/// English or Cymraeg on this device; Venue follows the back office (owner,
/// 2026-12-20). The languages' own names are never translated.
class _Languages extends StatelessWidget {
  const _Languages({required this.changed});
  final Future<void> Function() changed;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: '', label: Text(tr('Venue'))),
            for (final e in languageNames.entries) ButtonSegment(value: e.key, label: Text(e.value)),
          ],
          selected: {Lang.mine ?? ''},
          onSelectionChanged: (v) async {
            await Lang.setMine(v.first.isEmpty ? null : v.first);
            await changed();
          },
        ),
      );
}

/// A switch for something the device keeps itself.
class _Switch extends StatefulWidget {
  const _Switch(this.title, {this.now, required this.read, required this.write});
  final String title;
  final String? now;
  final bool Function() read;
  final Future<void> Function(bool on) write;

  @override
  State<_Switch> createState() => _SwitchState();
}

class _SwitchState extends State<_Switch> {
  @override
  Widget build(BuildContext context) => SwitchListTile(
        title: Text(widget.title),
        subtitle: widget.now == null ? null : Text(widget.now!),
        value: widget.read(),
        onChanged: (v) async {
          await widget.write(v);
          if (mounted) setState(() {});
        },
      );
}

/// The reader or card machine this device sends to: which one, and whether it
/// is ready. Asked as Settings opens, and on the way back from its page.
class _MachineRow extends ConsumerStatefulWidget {
  const _MachineRow(this.gateway, {super.key});
  final CardGateway gateway;

  @override
  ConsumerState<_MachineRow> createState() => _MachineRowState();
}

class _MachineRowState extends ConsumerState<_MachineRow> {
  ({String text, bool? ok})? _now;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  Future<void> _ask() async {
    final now = await cardMachineNow(ref, widget.gateway);
    if (mounted) setState(() => _now = now);
  }

  @override
  Widget build(BuildContext context) => _row(const Icon(Icons.point_of_sale_rounded), cardMachineTitle(widget.gateway),
      now: _now?.text ?? tr('Checking…'), ok: _now?.ok, onTap: () => _open(context, cardMachinePage(widget.gateway)).then((_) => _ask()));
}

class _ReceiptPrinterTile extends StatelessWidget {
  const _ReceiptPrinterTile(this.target, {required this.changed});
  final String target;
  final Future<void> Function() changed;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(Icons.print_rounded),
        title: Text(tr('Receipt printer')),
        subtitle: Text(target.isEmpty ? tr('None: AirPrint or Android printing, if the venue allows it') : tr('Network printer at {0}', [target])),
        // Find it on the Wi-Fi, as the till's printers page does.
        trailing: kIsWeb
            ? null
            : OutlinedButton.icon(
                onPressed: () async {
                  final ip = await pickPrinter(context);
                  if (ip == null) return;
                  await setReceiptPrinter(ip);
                  await changed();
                },
                icon: const Icon(Icons.wifi_find_rounded),
                label: Text(tr('Scan')),
              ),
        onTap: () async {
          final ctl = TextEditingController(text: target);
          final v = await showDialog<String>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(tr('Receipt printer')),
              content: TextField(
                controller: ctl,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: tr('IP address'), hintText: tr('192.168.1.50 or 192.168.1.50:9100'), helperText: tr('Empty for none')),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
                FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(tr('Save'))),
              ],
            ),
          );
          if (v == null) return;
          await setReceiptPrinter(v);
          await changed();
        },
      );
}

class _DayOrNight extends ConsumerWidget {
  const _DayOrNight();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: const EdgeInsets.all(12),
        child: SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: ThemeMode.light, icon: const Icon(Icons.light_mode_rounded), label: Text(tr('Day'))),
            ButtonSegment(value: ThemeMode.dark, icon: const Icon(Icons.dark_mode_rounded), label: Text(tr('Night'))),
            ButtonSegment(value: ThemeMode.system, icon: const Icon(Icons.brightness_auto_rounded), label: Text(tr('System'))),
          ],
          selected: {ref.watch(appearanceProvider)},
          onSelectionChanged: (v) => ref.read(appearanceProvider.notifier).set(v.first),
        ),
      );
}

/// The accent this device wears: a row of swatches under Day and Night. The
/// key to press next (Send, Pay, Tap) takes the chosen colour; table states
/// keep theirs.
class _AccentPicker extends ConsumerWidget {
  const _AccentPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(accentProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      // Centred, title and swatches alike, each row of colours in the middle
      // of the page at any width (owner, 2026-11-26: "colors in the settings
      // are not center").
      child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Text(tr('Colour'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(current.name, textAlign: TextAlign.center, style: TextStyle(color: context.goMuted)),
        const SizedBox(height: 10),
        const SizedBox(width: double.infinity, child: AccentSwatches(alignment: WrapAlignment.center)),
      ]),
    );
  }
}

/// The corner radius of the venue's logo beside its name on the idle and PIN
/// screens, 4 to 9 points (owner, 2026-12-12). A venue setting (back office,
/// Vesopa Go options > Look), so every device follows it; a manager changes
/// it here too. Others see it, with who can change it.
class _MarkRadiusTile extends ConsumerStatefulWidget {
  const _MarkRadiusTile();

  @override
  ConsumerState<_MarkRadiusTile> createState() => _MarkRadiusTileState();
}

class _MarkRadiusTileState extends ConsumerState<_MarkRadiusTile> {
  /// While dragging and saving, else the venue's.
  double? _value;
  bool _saving = false;

  Future<void> _save(double v) async {
    final s = ref.read(tapProvider);
    final clerk = s.clerk;
    if (clerk == null) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(apiProvider).setMarkRadius(v, clerkId: clerk.id, pin: clerk.pin);
      await ref.read(tapProvider.notifier).refresh();
      messenger.showSnackBar(SnackBar(content: Text(tr('Logo corners: {0} px on every device of the venue.', [v.round()]))));
    } on TapApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _value = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final venue = s.config.go.markRadius;
    final v = _value ?? venue;
    final manager = !s.demo && (s.clerk?.can(TillPermission.isManager) ?? false);
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(children: [
        SizedBox(width: 48, height: 48, child: Center(child: VenueMark(key: const ValueKey('radius-preview'), height: 44, maxWidth: 48, radius: v))),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Logo corners · {0} px', [v.round()]), style: t.titleSmall),
            Text(manager ? tr('On the idle and PIN screens, every device of the venue') : tr('A manager can change this'),
                style: t.bodySmall?.copyWith(color: context.goMuted)),
            Slider(
              key: const ValueKey('mark-radius'),
              value: v,
              min: 4,
              max: 9,
              divisions: 5,
              label: tr('{0} px', [v.round()]),
              onChanged: manager && !_saving ? (x) => setState(() => _value = x) : null,
              onChangeEnd: manager && !_saving ? (x) => x == venue ? setState(() => _value = null) : _save(x) : null,
            ),
          ]),
        ),
      ]),
    );
  }
}

class _IdlePicture extends StatefulWidget {
  const _IdlePicture();

  @override
  State<_IdlePicture> createState() => _IdlePictureState();
}

class _IdlePictureState extends State<_IdlePicture> {
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: true, icon: const Icon(Icons.fullscreen_rounded), label: Text(tr('Fill the screen'))),
            ButtonSegment(value: false, icon: const Icon(Icons.fit_screen_rounded), label: Text(tr('Whole picture'))),
          ],
          selected: {DevicePrefs.idleFill},
          onSelectionChanged: (v) => DevicePrefs.setIdle(fill: v.first).then((_) {
            if (mounted) setState(() {});
          }),
        ),
      );
}

/// Both platforms (owner, 2026-12-20): Android's battery saving, or Background
/// App Refresh on iPhone and iPad (in Go's own Settings page).
class _Background extends StatefulWidget {
  const _Background();

  @override
  State<_Background> createState() => _BackgroundState();
}

class _BackgroundState extends State<_Background> {
  bool? _unrestricted;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _check);
    unawaited(_check());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final on = await DevicePrefs.batteryUnrestricted();
    if (mounted) setState(() => _unrestricted = on);
  }

  @override
  Widget build(BuildContext context) => defaultTargetPlatform == TargetPlatform.android
      ? _row(const Icon(Icons.battery_saver_rounded), tr('Battery saving'),
          now: _unrestricted == true ? tr('Off for Vesopa Go') : tr('On: Android may stop Vesopa Go in the background'),
          ok: _unrestricted,
          onTap: DevicePrefs.openBatterySettings)
      : _row(const Icon(Icons.autorenew_rounded), tr('Keep working in the background'),
          now: tr('Keep Background App Refresh on for Vesopa Go, so orders and music keep up when it is not on screen'), onTap: () => DevicePrefs.openSystemSettings('app'));
}

/// The menu and staff from the back office now, and whether they came.
class _Refresh extends ConsumerStatefulWidget {
  const _Refresh({required this.demo});
  final bool demo;

  @override
  ConsumerState<_Refresh> createState() => _RefreshState();
}

class _RefreshState extends ConsumerState<_Refresh> {
  bool _busy = false;

  Future<void> _go() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    await ref.read(tapProvider.notifier).refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    final s = ref.read(tapProvider);
    messenger.showSnackBar(SnackBar(
      content: Text(!s.online ? tr('No connection. This is the last copy.') : s.message ?? tr('The menu and staff are up to date')),
    ));
  }

  @override
  Widget build(BuildContext context) => _row(const Icon(Icons.sync_rounded), tr('Refresh the menu and staff'),
      trailing: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
      onTap: widget.demo || _busy ? null : _go);
}

// ---- The layouts ------------------------------------------------------------------

/// The cards of one section, each group under its title. [first] names the
/// first group when it has no title of its own.
List<Widget> _cards(BuildContext context, SettingsSection section, {String? first}) => [
      for (final (i, g) in section.groups.indexed) ...[
        if (g.title ?? (i == 0 ? first : null) case final title?)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: context.goMuted))),
          ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (n, row) in g.rows.indexed) ...[if (n > 0) const Divider(height: 1), row],
          ]),
        ),
        const SizedBox(height: 18),
      ],
    ];

/// This device's name and the version, under everything.
class _Foot extends ConsumerWidget {
  const _Foot();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(ref.read(tapProvider.notifier).terminalName, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        const AppVersionLine(),
      ]);
}

/// A page of cards, no wider than reads well, clear of the notch and the home
/// bar. It is where it was left when somebody comes back to it.
class _Scroll extends StatelessWidget {
  const _Scroll(this.id, this.children);
  final String id;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final side = box.maxWidth > 792 ? (box.maxWidth - 760) / 2 : 16.0;
        return ListView(
          key: PageStorageKey('settings-$id'),
          padding: EdgeInsets.fromLTRB(side, 12, side, 24 + MediaQuery.paddingOf(context).bottom),
          children: children,
        );
      });
}

/// Every section on one page, one under the other.
class _OnePage extends StatelessWidget {
  const _OnePage(this.sections);
  final List<SettingsSection> sections;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        bottom: false,
        child: _Scroll('all', [
          for (final s in sections) ...[
            // The section's own title over its first card, not that card's.
            ..._cards(context, SettingsSection(s.id, s.icon, s.title, s.now, [
              for (final (i, g) in s.groups.indexed) i == 0 ? SettingsGroup(g.rows, title: s.title) : g,
            ])),
          ],
          const _Foot(),
        ]),
      );
}

/// The list of sections, with the chosen one beside it on a wide screen and on
/// a page of its own on a phone.
class _TwoSides extends StatefulWidget {
  const _TwoSides(this.sections);
  final List<SettingsSection> sections;

  @override
  State<_TwoSides> createState() => _TwoSidesState();
}

class _TwoSidesState extends State<_TwoSides> {
  String? _chosen;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= _twoSidesFrom;
          final chosen = widget.sections.where((s) => s.id == _chosen).firstOrNull ?? widget.sections.first;
          final list = ListView(
            key: const PageStorageKey('settings-list'),
            padding: EdgeInsets.fromLTRB(12, 8, 12, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              for (final s in widget.sections)
                _SectionKey(
                  s,
                  chosen: wide && s.id == chosen.id,
                  arrow: !wide,
                  onTap: () {
                    setState(() => _chosen = s.id);
                    if (!wide) unawaited(_open(context, s.page?.call(true) ?? _SectionPage(s.id)));
                  },
                ),
              const SizedBox(height: 16),
              const _Foot(),
            ],
          );
          if (!wide) return list;
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(width: 320, child: FocusTraversalGroup(child: list)),
            VerticalDivider(width: 1, thickness: 1, color: context.goLine),
            Expanded(
              child: FocusTraversalGroup(
                child: KeyedSubtree(
                  key: ValueKey('section-${chosen.id}'),
                  child: chosen.page?.call(false) ?? _Scroll(chosen.id, _cards(context, chosen, first: chosen.title)),
                ),
              ),
            ),
          ]);
        }),
      );
}

/// A section in the list: its icon, its name and how it is now.
class _SectionKey extends StatelessWidget {
  const _SectionKey(this.section, {required this.chosen, required this.arrow, required this.onTap});
  final SettingsSection section;
  final bool chosen;
  final bool arrow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: ListTile(
          key: ValueKey('settings-${section.id}'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          horizontalTitleGap: 14,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          selected: chosen,
          selectedTileColor: Tp.lime.withValues(alpha: 0.2),
          selectedColor: context.goText,
          leading: Icon(section.icon, color: chosen ? context.goLimeInk : null),
          title: Text(section.title, style: TextStyle(fontWeight: chosen ? FontWeight.w700 : FontWeight.w500)),
          subtitle: StateLine(section.now.text, ok: section.now.ok, style: TextStyle(color: context.goMuted)),
          trailing: arrow ? const Icon(Icons.chevron_right_rounded) : null,
          onTap: onTap,
        ),
      );
}

/// One section on a page of its own, on a phone.
class _SectionPage extends StatelessWidget {
  const _SectionPage(this.id);
  final String id;

  @override
  Widget build(BuildContext context) => _Now(builder: (context, sections) {
        final section = sections.where((s) => s.id == id).firstOrNull;
        return Scaffold(
          appBar: AppBar(title: Text(section?.title ?? '')),
          body: section == null ? null : SafeArea(top: false, bottom: false, child: _Scroll(id, _cards(context, section))),
        );
      });
}
