import 'dart:async';
import 'dart:io';
import 'dart:io' show File, Platform, Process, ProcessStartMode;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart' hide Text;
import 'reports_page.dart' show allTillsReportsKey;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connected_devices_page.dart' show openConnectedDevices;
import '../data/lan/lan_link.dart' show LanNode;
import '../data/lan/lan_service.dart';
import '../config/constants.dart';
import '../data/customer_display_control.dart';
import '../data/fonts.dart';
import '../data/gym.dart';
import '../data/terminal_identity.dart';
import '../data/terminal_number.dart';
import 'terminal_picker.dart';
import '../payments/vesopa_reader_till.dart';
import '../main.dart';
import '../payments/teya_provider.dart';
import '../payments/barclaycard_provider.dart';
import 'widgets/on_screen_keyboard.dart';
import '../payments/teya_sdk.dart';
import '../payments/teya_receipt.dart';
import '../payments/teya_sdk_provider.dart';
import '../payments/connect_pac.dart';
import '../payments/dojo_config.dart';
import '../payments/payment_provider.dart';
import '../printing/printer_transport.dart';
import 'card_diagnostics_page.dart';
import 'cards_page.dart';
import 'gym_page.dart';
import 'hardware_page.dart';
import 'layout.dart';
import 'nav_panel_controller.dart';
import 'customer_display_page.dart';
import 'printers_page.dart';
import 'quit.dart';
import 'theme.dart';
import 'theme_controller.dart';
import 'till_actions.dart';
import 'widgets/pos_message.dart';
import '../data/order_alerts.dart';
import '../data/notifications.dart' show windowsNotifyPrefsProvider;
import 'widgets/pos_text_field.dart';
import '../data/update_prefs.dart';

import 'package:vesopa_epos/i18n/i18n.dart';
/// Terminal settings. Anything that belongs to the venue lives in the back
/// office; what is here is specific to *this* screen — chiefly how it looks in
/// the room it stands in.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeControllerProvider).value ?? ThemeMode.dark;
    final navMode =
        ref.watch(navPanelControllerProvider).value ?? NavPanelMode.auto;
    final office = ref.watch(officeProvider);
    final api = ref.watch(apiBaseProvider);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text(
          'Settings',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 24),

        const _SectionTitle('Updates'),
        // How this till takes a new version (2026-11-07). admin.vesopa.com
        // picks the version, and its Install now, at a time or force always win.
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.system_update_alt),
                title: const Text('Updates'),
                subtitle: const Text('Take new versions when Vesopa offers them', style: TextStyle(fontSize: 12.5)),
                value: ref.watch(updatePrefsProvider).enabled,
                onChanged: (on) => unawaited(ref.read(updatePrefsProvider.notifier).set(enabled: on)),
              ),
              if (ref.watch(updatePrefsProvider).enabled) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.autorenew),
                  title: const Text('Update automatically'),
                  subtitle: const Text('Installs by itself between sales, after a short countdown', style: TextStyle(fontSize: 12.5)),
                  value: ref.watch(updatePrefsProvider).automatic,
                  onChanged: (on) => unawaited(ref.read(updatePrefsProvider.notifier).set(automatic: on)),
                ),
                if (!ref.watch(updatePrefsProvider).automatic)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.help_outline),
                    title: const Text('Ask before updating'),
                    subtitle: const Text('Update now or On next start. Off: it goes in on the next start', style: TextStyle(fontSize: 12.5)),
                    value: ref.watch(updatePrefsProvider).ask,
                    onChanged: (on) => unawaited(ref.read(updatePrefsProvider.notifier).set(ask: on)),
                  ),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.auto_awesome),
                title: const Text("Show what's new after an update"),
                value: ref.watch(updatePrefsProvider).whatsNew,
                onChanged: (on) => unawaited(ref.read(updatePrefsProvider.notifier).set(whatsNew: on)),
              ),
              Text('This till: ${VesopaBrand.appVersion}', style: const TextStyle(fontSize: 12.5)),
            ]),
          ),
        ),
        const SizedBox(height: 24),

        const _SectionTitle('Appearance'),
        // One row of three, icon and name, as the owner drew it (2026-10-30):
        // the choice is plain from the icon, so no line under each.
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode), label: Text('Day')),
                ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode), label: Text('Night')),
                ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto), label: Text('System')),
              ],
              selected: {mode},
              onSelectionChanged: (v) => ref.read(themeControllerProvider.notifier).set(v.first),
            ),
          ),
        ),

        const SizedBox(height: 24),
        const _SectionTitle('Language / Iaith'),
        const Card(
          margin: EdgeInsets.zero,
          child: Padding(padding: EdgeInsets.all(12), child: LanguagePicker()),
        ),

        const SizedBox(height: 28),
        const SizedBox(height: 24),
        const _FontsCard(),

        const _SectionTitle('Side menu'),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SegmentedButton<NavPanelMode>(
                showSelectedIcon: false,
                segments: [
                  for (final option in NavPanelMode.values)
                    ButtonSegment(
                      value: option,
                      tooltip: option.blurb,
                      icon: Icon(switch (option) {
                        NavPanelMode.auto => Icons.auto_awesome_mosaic,
                        NavPanelMode.fixed => Icons.view_sidebar,
                        NavPanelMode.hidden => Icons.menu_open,
                      }),
                      label: Text(option.label),
                    ),
                ],
                selected: {navMode},
                onSelectionChanged: (v) => ref.read(navPanelControllerProvider.notifier).set(v.first),
              ),
              // Said here rather than left as a surprise: "Always show" on a
              // phone still opens from the menu key, because 208px of
              // navigation on a phone leaves no room to take a sale.
              if (context.isPhone && navMode == NavPanelMode.fixed)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text('Too narrow to keep on show here: it opens from the menu key.', style: TextStyle(fontSize: 12.5)),
                ),
            ]),
          ),
        ),

        const SizedBox(height: 28),
        const _SectionTitle('Idle screen'),
        const _IdleImageCard(),

        const SizedBox(height: 28),
        const _SectionTitle('This terminal'),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              _Row(icon: Icons.storefront, label: 'Office', value: office),
              const Divider(height: 1),
              // What this machine calls itself, which matters the moment a
              // venue has two of them: it names the terminal a bill is open
              // on, the one a clerk is signed on to, and the one a shift was
              // clocked in at. Defaults to the computer's own host name,
              // because that is already different on the two machines.
              const _TerminalNameRow(),
              const _TerminalNumberRow(),
              const Divider(height: 1),
              // Names the environment as well as the URL: on a live till this
              // is the fastest way to confirm the sale you just took went to
              // the real server and not a developer's laptop.
              _Row(
                icon: Api.isLive ? Icons.cloud_done : Icons.cloud_outlined,
                label: 'Server (${server.name})',
                value: api,
              ),
              const Divider(height: 1),
              _Row(
                icon: Icons.sync,
                // "Catalogue" named the data; staff asking for this key ask
                // for the thing it does. It pulls products, deals, departments
                // and staff, so the old name was also only a third true.
                label: 'Refresh Data',
                value: 'Products, deals and staff from the back office',
                trailing: TextButton(
                  onPressed: () => TillActions.refreshData(context, ref),
                  child: const Text('Refresh'),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 28),
        // The long explanation behind an info key (the owner, 2026-10-30).
        const _SectionTitle(
          'Orders from tables',
          info: 'How this till is told when somebody orders from the code on '
              'their table. It is set per terminal, not for the venue: a '
              'till facing customers all evening and a till by the pass '
              'want different answers.\n\n'
              'A Windows notification is also shown, so an order reaches '
              'somebody who has this window minimised. It follows the two '
              'settings below — a till set to be told Nothing shows none, '
              'and turning the sound off makes it silent — and New orders '
              'under Windows notifications below. The back office can '
              'switch them off for every terminal at once under Settings.',
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: ref.watch(orderChimeProvider),
                  title: const Text('Make a sound when one arrives'),
                  subtitle: const Text(
                    'The same alert Windows uses for everything else, so its '
                    'volume is already set. Worth leaving on even where nothing '
                    'is shown — somebody in the kitchen can listen for it '
                    'without watching a screen.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  secondary: Icon(
                    ref.watch(orderChimeProvider)
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_off_outlined,
                  ),
                  onChanged: (on) => unawaited(
                    ref.read(orderChimeProvider.notifier).set(on: on),
                  ),
                ),
                if (ref.watch(orderChimeProvider))
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: ref.watch(orderChimeRepeatProvider),
                    title: const Text('Keep sounding until it is accepted'),
                    subtitle: const Text(
                      'Beeps every few seconds while a table order is still '
                      'waiting, so a busy kitchen cannot miss it. Stops the '
                      'moment it is accepted or set aside.',
                      style: TextStyle(fontSize: 12.5),
                    ),
                    secondary: const Icon(Icons.repeat),
                    onChanged: (on) => unawaited(
                      ref.read(orderChimeRepeatProvider.notifier).set(on: on),
                    ),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: ref.watch(orderArrivalPrintProvider),
                  title: const Text('Print a slip when one arrives'),
                  subtitle: const Text(
                    'Prints a short slip on the receipt printer the moment a '
                    'table order comes in, before it is accepted. The kitchen '
                    'ticket still prints on Accept.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  secondary: const Icon(Icons.print_outlined),
                  onChanged: (on) => unawaited(
                    ref.read(orderArrivalPrintProvider.notifier).set(on: on),
                  ),
                ),
                const Divider(height: 24),
                for (final option in OrderAlerts.values)
                  RadioListTile<OrderAlerts>(
                    contentPadding: EdgeInsets.zero,
                    value: option,
                    // ignore: deprecated_member_use
                    groupValue: ref.watch(orderAlertsProvider),
                    // ignore: deprecated_member_use
                    onChanged: (value) => unawaited(
                      ref.read(orderAlertsProvider.notifier).set(value!),
                    ),
                    title: Text(option.label),
                    subtitle: Text(
                      option.blurb,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // Windows toasts (2026-12-11). Only where there is a Windows to show
        // them: on an Android till the switches would do nothing.
        if (Platform.isWindows) ...[
          const SizedBox(height: 28),
          const _SectionTitle(
            'Windows notifications',
            info: 'Notifications from Windows itself, in the corner of the '
                'screen and in the notification centre, so they reach '
                'somebody who has another program in front of the till. '
                'Clicking one brings the till to the front.\n\n'
                'They are never about this till\'s own sales or refunds, only '
                'other tills\'. Sales come at most one a minute, adding up '
                'what came in meanwhile, and small voids are grouped as the '
                'back office groups them.\n\n'
                'Windows\' Do not disturb (Focus) holds them back by itself. '
                'The back office can still switch notifications off for every '
                'terminal at once under Settings.',
          ),
          const _WindowsNotificationsCard(),
        ],

        const SizedBox(height: 28),
        const _SectionTitle('On-screen keyboard'),
        const _KeyboardSizeCard(),

        const SizedBox(height: 28),
        const _SectionTitle('Card payments'),
        const _BarclaycardCard(),
        const _CardProviderTabs(),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.troubleshoot, color: Pos.brandDeep),
            title: const Text('Card diagnostics'),
            subtitle: const Text(
              'Test the connection, list machines, and see exactly what the '
              'card platform returns.',
              style: TextStyle(fontSize: 12.5),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CardDiagnosticsPage(),
              ),
            ),
          ),
        ),

        const SizedBox(height: 28),
        // Deliberately its own section, and deliberately not under "Card
        // payments" above. The two have nothing to do with each other beyond
        // the word: that one is a machine that takes money, this is a piece of
        // plastic that says who somebody is, and filing them together is how a
        // manager ends up in the wrong screen.
        const _SectionTitle('Swipe cards'),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.badge_outlined, color: Pos.brandDeep),
            title: const Text('Staff, loyalty and gift cards'),
            subtitle: const Text(
              'See what the reader is sending, and give somebody a card. The '
              'prefixes themselves are set in the back office.',
              style: TextStyle(fontSize: 12.5),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Swipe cards')),
                  body: const CardsPage(),
                ),
              ),
            ),
          ),
        ),

        // The gym, for a venue that runs one.
        //
        // "Once enabled in the till settings it appears and all the options
        // appear in the till. If disabled nothing of gym options appears in the
        // till." So this whole block is behind one condition and there is no
        // greyed-out version of it: a switch a venue cannot use is a switch
        // they ring up about.
        const _GymSettings(),

        const SizedBox(height: 28),
        const _SectionTitle('Printing'),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.print, color: Pos.brandDeep),
                    SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'Printers belong to this terminal, because they are '
                        'plugged into it. Every document can go to its own '
                        'printer, and a USB printer is driven directly, '
                        'without the Windows spooler.',
                        style: TextStyle(fontSize: 13, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
              // Live summary of what is actually configured, so a missing
              // kitchen printer is visible without opening the page.
              Consumer(
                builder: (context, ref, _) {
                  final settings = ref.watch(printerSettingsProvider).value;
                  final receipt = settings?.receiptPrinter;
                  // Named individually rather than counted: "2 kitchen
                  // printers" does not tell a manager whether the one they
                  // just routed a product to is the one that is missing.
                  final kitchen = [
                    for (final target in PrintTarget.kitchenStations)
                      if (settings?.deviceFor(target) != null) target.label,
                  ];
                  return ListTile(
                    leading: const Icon(Icons.settings_outlined),
                    title: const Text('Set up printers'),
                    subtitle: Text(
                      [
                        receipt == null
                            ? 'No receipt printer'
                            : 'Receipt: ${receipt.name} '
                                  '(${receipt.paperWidthMm}mm, '
                                  '${receipt.isDirect ? 'direct' : 'spooled'})',
                        kitchen.isEmpty
                            ? 'No kitchen printers'
                            : kitchen.join(', '),
                      ].join('  ·  '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          appBar: AppBar(title: const Text('Printers')),
                          body: const PrintersPage(),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 28),
        const _SectionTitle('Customer display'),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.desktop_windows, color: Pos.brandDeep),
                    SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'The second screen, facing the customer: their bill on '
                        "one half and the venue's adverts on the other. It is "
                        'a separate application on this PC, and everything it '
                        'does is set from here.',
                        style: TextStyle(fontSize: 13, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
              // Live, like the printer summary above it: whether a display is
              // actually out there is the one thing worth knowing without
              // opening the page.
              _CustomerDisplaySummary(),
            ],
          ),
        ),

        const SizedBox(height: 28),
        const _SectionTitle('Local network'),
        const Card(margin: EdgeInsets.zero, child: _LocalNetworkCard()),
        if (Platform.isWindows) ...[
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.router_outlined, color: Pos.brandDeep),
              title: const Text('Network and hardware'),
              subtitle: const Text(
                'Wi-Fi hotspot for Go phones and screens, network adapters, file and printer sharing, '
                'Bluetooth, USB devices, and restarts.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Network and hardware')),
                    body: const HardwarePage(),
                  ),
                ),
              ),
            ),
          ),
        ],

        // ---- Closing the till ------------------------------------------
        //
        // The window has no X and no minimise button (see _lockWindowToKiosk
        // in main.dart): a till a customer can minimise from across the
        // counter, or close outright, stops taking money. That leaves this as
        // the only way out, so it has to be here and it has to be findable.
        if (_canQuit) ...[
          const SizedBox(height: 28),
          const _SectionTitle('Close the till'),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.power_settings_new, color: Pos.red),
              title: const Text('Exit application'),
              subtitle: const Text(
                'Shuts the till down completely. Cash up first — any bill left '
                'open stays open and will be waiting when you start again.',
                style: TextStyle(fontSize: 12.5),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _confirmExit(context, ref),
            ),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  /// Only desktop has a window to close. On Android and iOS the OS owns the
  /// app's lifecycle and a self-quit button is both unnecessary and, on iOS,
  /// grounds for rejection.
  bool get _canQuit => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// Ask before quitting.
  ///
  /// This is one tap away from ending service, and the same finger that reaches
  /// for Printing is inches from it — so the confirmation is not ceremony, it
  /// is the thing standing between a mis-tap and a dark till.
  Future<void> _confirmExit(BuildContext context, WidgetRef ref) async {
    final quit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.power_settings_new, size: 30, color: Pos.red),
        title: const Text('Exit Vesopa EPOS?'),
        content: const Text(
          'The till will close and stop taking sales until someone starts it '
          'again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Stay open'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: Pos.red),
            child: const Text('Exit'),
          ),
        ],
      ),
    );

    if (quit != true) return;

    await quitNow(closeFirst: () => ref.read(databaseProvider).close());
  }
}

/// The Customer display row, with a live word on whether one is running.
///
/// Its own widget because it polls: a manager who has just plugged the second
/// screen in and started the display should see this row change under them
/// without leaving Settings and coming back.
/// The gym section, or nothing at all.
///
/// Every field here is set in the back office, for the venue, and shown here
/// read-only. That is the same rule the swipe-card prefixes follow and it is
/// the right one for the same reason: a gym card is programmed once and carried
/// around in members' wallets, so two tills that disagreed about the debounce
/// or the grace period would be two doors that behave differently depending on
/// which one somebody happened to walk up to.
///
/// What it is *for*, then, is answering the question a manager standing at the
/// till actually has: "is this till set up for the gym, and what will it do?"
/// A screen that could not answer that would leave them guessing at whether a
/// setting had failed to arrive or simply does not work.
class _GymSettings extends ConsumerWidget {
  const _GymSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The revision, not the repository: the repository is one long-lived object
    // that mutates in place, so watching it would never rebuild this and a
    // manager switching the gym on would find Settings unchanged.
    ref.watch(gymSettingsRevisionProvider);
    final gym = ref.read(gymRepositoryProvider);
    final settings = gym.settings;

    if (!settings.enabled) return const SizedBox.shrink();

    final prefix = settings.gymPrefix;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 28),
        const _SectionTitle('Gym'),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.fitness_center,
                  color: Pos.brandDeep,
                ),
                title: const Text('The gym board'),
                subtitle: const Text(
                  'Who is in the gym now, and who has been and gone today.',
                  style: TextStyle(fontSize: 12.5),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Gym')),
                      body: const GymPage(),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.badge_outlined, color: Pos.graphite),
                title: Text(
                  prefix.isEmpty
                      ? 'No gym card prefix is set'
                      : 'Gym cards start $prefix',
                ),
                subtitle: Text(
                  prefix.isEmpty
                      ? 'Until one is set in the back office, no card opens the '
                            'door — an empty prefix matches nothing.'
                      : 'A card starting $prefix signs a member in at the door, '
                            'and the same card signs them out.',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.rule, color: Pos.graphite),
                title: const Text('What this door does'),
                subtitle: Text(
                  _rules(settings),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
              const Divider(height: 1),
              _QueuedSwipes(gym: gym),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'All of this is set in the back office under Gym, for the whole '
            'venue. Two tills that disagreed about the door would be two doors '
            'that behave differently depending on which one somebody walks up '
            'to.',
            style: TextStyle(fontSize: 12, color: Pos.graphite),
          ),
        ),
      ],
    );
  }

  static String _rules(GymSettings s) => [
    'A second swipe within ${s.debounceSeconds}s is ignored as a double read.',
    'Anyone still in after ${s.autoCloseHours} hours is signed out '
        'automatically.',
    if (s.graceDays > 0)
      'A membership keeps working for ${s.graceDays} days after it expires.',
    s.refuseExpired
        ? 'An expired card is refused.'
        : 'An expired card still lets them in, and the visit is flagged.',
    if (s.expirySlip) 'An expired card prints a slip on the receipt printer.',
    'The greeting clears itself after ${s.greetingSeconds}s — nothing waits '
        'for a tap.',
  ].join('\n');
}

/// Swipes this till has not managed to send yet.
///
/// Shown because it is the one gym number that is about *this terminal* rather
/// than about the venue, and because it is the difference between "the door is
/// broken" and "the door is working and the broadband is not". A member of
/// staff who can see that eleven swipes are waiting knows the visits are not
/// lost, which is the only question worth asking at that moment.
class _QueuedSwipes extends StatefulWidget {
  const _QueuedSwipes({required this.gym});

  final GymRepository gym;

  @override
  State<_QueuedSwipes> createState() => _QueuedSwipesState();
}

class _QueuedSwipesState extends State<_QueuedSwipes> {
  int? _pending;

  @override
  void initState() {
    super.initState();
    unawaited(_count());
  }

  Future<void> _count() async {
    final n = await widget.gym.pending();
    if (mounted) setState(() => _pending = n);
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    final waiting = (pending ?? 0) > 0;

    return ListTile(
      leading: Icon(
        waiting ? Icons.cloud_off : Icons.cloud_done_outlined,
        color: waiting ? Pos.amber : Pos.green,
      ),
      title: Text(
        pending == null
            ? 'Checking for swipes waiting to be sent…'
            : waiting
            ? '$pending swipe${pending == 1 ? '' : 's'} waiting to be sent'
            : 'Every swipe has reached the back office',
      ),
      subtitle: Text(
        waiting
            ? 'The door is working. These will go across on their own when the '
                  'connection returns, with the times they actually happened.'
            : 'Nothing is queued on this terminal.',
        style: const TextStyle(fontSize: 12.5),
      ),
      trailing: IconButton(
        onPressed: _count,
        icon: const Icon(Icons.refresh),
        tooltip: tr('Check again'),
      ),
    );
  }
}

class _CustomerDisplaySummary extends StatefulWidget {
  @override
  State<_CustomerDisplaySummary> createState() =>
      _CustomerDisplaySummaryState();
}

class _CustomerDisplaySummaryState extends State<_CustomerDisplaySummary> {
  DisplayStatus? _status;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _poll = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_refresh()),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final status = await readDisplayStatus();
    if (mounted) setState(() => _status = status);
  }

  @override
  Widget build(BuildContext context) {
    final live = _status?.isLive ?? false;
    return ListTile(
      leading: Icon(
        live ? Icons.check_circle : Icons.circle_outlined,
        color: live ? Pos.brandDeep : Pos.graphite,
      ),
      title: const Text('Set up the customer display'),
      subtitle: Text(
        live
            ? 'Connected  ·  ${_status!.fullScreen ? 'full screen' : 'in a window'}'
                  '  ·  ${_status!.screens.length} screen'
                  '${_status!.screens.length == 1 ? '' : 's'} attached'
            : 'Not running. Settings made here are waiting for it when it '
                  'starts.',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Customer display')),
            body: const CustomerDisplayPage(),
          ),
        ),
      ),
    );
  }
}

/// Card payment configuration. Shows whether cards are set up on this terminal
/// and lets the operator enter or change the credentials on the device.
/// The venue's local link, as this till sees it (2026-10-27): which till is
/// the main one, whether this one is linked, what it can reach, and -- when
/// Windows is keeping the others out -- the button that lets them in.
class _LocalNetworkCard extends StatefulWidget {
  const _LocalNetworkCard();

  @override
  State<_LocalNetworkCard> createState() => _LocalNetworkCardState();
}

class _LocalNetworkCardState extends State<_LocalNetworkCard> {
  StreamSubscription<void>? _changes;
  Timer? _tick;
  bool _busy = false;
  bool _allTills = false;

  Future<void> _setAllTills(bool on) async {
    setState(() => _allTills = on);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(allTillsReportsKey, on);
  }

  @override
  void initState() {
    super.initState();
    unawaited(SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _allTills = p.getBool(allTillsReportsKey) ?? false);
    }));
    _changes = LanService.instance.changes.listen((_) {
      if (mounted) setState(() {});
    });
    _tick = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _changes?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  /// Addresses to try directly, for a network where devices do not find each
  /// other. Here as well as the back office, because this is the machine in
  /// front of somebody when the internet is down.
  Future<void> _editHosts() async {
    final lan = LanService.instance;
    final field = TextEditingController(text: lan.manualHosts.join(', '));
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Addresses to try'),
        content: SizedBox(
          width: 420,
          child: PosTextField(
            controller: field,
            decoration: InputDecoration(
              labelText: tr('Other tills'),
              hintText: '192.168.1.190, 192.168.1.247',
              helperText: tr('Only if devices do not find each other by themselves.'),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('Save')),
        ],
      ),
    );
    if (saved == null) return;
    await lan.setManualHosts(saved.split(RegExp(r'[\s,]+')));
    if (mounted) setState(() {});
  }

  Future<void> _allow() async {
    setState(() => _busy = true);
    final ok = await LanService.instance.allowThroughFirewall();
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      PosMessenger.success(context, 'The other tills and screens can reach this till now.');
    } else {
      PosMessenger.error(context, 'Windows did not allow it. Someone with the administrator login needs to say Yes.');
    }
  }

  /// Master, slave or automatic, chosen here on the till (2026-11-15).
  Future<void> _setMode(String mode) async {
    final lan = LanService.instance;
    if (mode == lan.mode) return;
    final otherMasters = [
      for (final p in lan.otherTills)
        if (p.mode == 'master') p.name,
    ];
    if (mode == 'master' && otherMasters.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.star_rounded, color: Pos.amber, size: 32),
          title: const Text('Two masters?'),
          content: Text(
            '${otherMasters.join(' and ')} is already set as master. A venue needs one. '
            'If both stay as master, the one running longest leads and the other follows.\n\n'
            'Set the other till to Slave afterwards.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Make this the master')),
          ],
        ),
      );
      if (go != true) return;
    }
    setState(() => _busy = true);
    await lan.setMode(mode);
    if (!mounted) return;
    setState(() => _busy = false);
    PosMessenger.success(
      context,
      switch (mode) {
        'master' => 'This till is the master. The others follow it within a few seconds.',
        'slave' => 'This till is a slave. It follows the master, and stands in if the master is off.',
        'independent' => 'This till now works on its own: its tables are not shared and it shows only its own.',
        _ => 'Automatic: the till running longest leads.',
      },
    );
  }

  /// Every device on the link tried at once, with the answer in plain words.
  Future<void> _test() async {
    setState(() => _testing = true);
    Map<String, Object?>? result;
    String? problem;
    try {
      result = await LanService.instance.fullCheck();
    } catch (e) {
      problem = '$e';
    }
    if (!mounted) return;
    setState(() => _testing = false);
    final devices = [for (final d in (result?['devices'] as List? ?? const [])) (d as Map).cast<String, Object?>()];
    final internet = result?['internet_ms'] as int?;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          problem == null ? Icons.network_check : Icons.error_outline,
          color: problem == null ? Pos.brandDeep : Pos.red,
          size: 32,
        ),
        title: const Text('Link test'),
        content: SizedBox(
          width: 460,
          child: problem != null
              ? Text(problem)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _TestRow(
                      icon: Icons.cloud_outlined,
                      name: 'Internet (back office)',
                      ok: internet != null,
                      detail: internet == null ? 'Not reachable. The tills carry on over the local link.' : 'Answered in $internet ms',
                    ),
                    if (devices.isEmpty)
                      const _TestRow(
                        icon: Icons.devices_other,
                        name: 'Other devices',
                        ok: false,
                        detail: 'None found. Check they are switched on, updated and on the same network.',
                      ),
                    for (final d in devices)
                      _TestRow(
                        icon: Icons.point_of_sale,
                        name: '${d['name']}',
                        ok: (d['link'] as Map?)?['ok'] == true,
                        detail: _linkWords(d),
                      ),
                  ],
                ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
      ),
    );
  }

  bool _testing = false;

  /// "Answered in 1.2 ms, 420 Mb/s", or why not.
  static String _linkWords(Map<String, Object?> d) {
    final link = (d['link'] as Map?) ?? const {};
    if (link['ok'] != true) return 'No answer: ${link['error'] ?? 'not reachable'}';
    final ms = (link['avg_ms'] as num?)?.toDouble();
    final speed = ((d['speed'] as Map?)?['down_mbps'] as num?)?.toDouble();
    return 'Answered in ${ms == null ? '?' : ms.toStringAsFixed(ms < 10 ? 1 : 0)} ms'
        '${speed == null ? '' : ' · ${speed.toStringAsFixed(0)} Mb/s'}'
        '${(link['lost'] as num? ?? 0) > 0 ? ' · ${link['lost']} lost' : ''}';
  }

  static const _roleIcon = {
    'till': Icons.point_of_sale,
    'kitchen': Icons.soup_kitchen_outlined,
    'display': Icons.tv_outlined,
    'go': Icons.smartphone,
  };
  static const _roleName = {'till': 'Till', 'kitchen': 'Kitchen screen', 'display': 'Customer display', 'go': 'Vesopa Go'};

  @override
  Widget build(BuildContext context) {
    final lan = LanService.instance;
    final node = lan.node;
    if (lan.independent) {
      // No link to show: the choice itself, so it can be changed back.
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.link_off_rounded, color: Pos.graphite),
              title: Text('This till works on its own', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                'Independent: nothing is shared with the other tills. Its tables stay here and the others\' are '
                'not shown. Sales still go to the back office.',
              ),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'master', icon: Icon(Icons.star_rounded), label: Text('Master')),
                ButtonSegment(value: 'slave', icon: Icon(Icons.link_rounded), label: Text('Slave')),
                ButtonSegment(value: 'auto', icon: Icon(Icons.auto_mode_rounded), label: Text('Auto')),
                ButtonSegment(value: 'independent', icon: Icon(Icons.link_off_rounded), label: Text('Independent')),
              ],
              selected: const {'independent'},
              onSelectionChanged: _busy ? null : (v) => _setMode(v.first),
            ),
          ],
        ),
      );
    }
    if (node == null) {
      return const ListTile(
        leading: Icon(Icons.lan_outlined, color: Pos.graphite),
        title: Text('Local network'),
        subtitle: Text('Starts once this till is signed in to the venue.'),
      );
    }
    final hub = node.hubId == null
        ? null
        : node.hubId == node.identity.id
            ? 'This till'
            : node.peers[node.hubId]?.name ?? node.hubId;
    final others = node.peers.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    final theme = Theme.of(context);
    final good = node.linked;
    final (headline, detail) = node.isHub
        ? (
            'This till is leading',
            '${node.clientCount} device${node.clientCount == 1 ? '' : 's'} connected to it'
                '${lan.mode == 'slave' ? '. Standing in: no master can be heard.' : ''}',
          )
        : node.linked
            ? ('Linked to $hub', 'Tables, kitchen tickets and the menu move over the venue\'s own network.')
            : hub == null
                ? (
                    'Looking for the other tills',
                    others.isEmpty ? 'Nothing heard yet on this network.' : 'Heard ${others.length}; agreeing which till leads.',
                  )
                : ('Connecting to $hub', 'Found it; joining now.');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Where the link stands, at a glance.
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: (good ? Pos.brand : Pos.amber).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  node.isHub ? Icons.hub : (good ? Icons.lan : Icons.wifi_find_outlined),
                  color: good ? Pos.brandDeep : Pos.amber,
                  size: 30,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(headline, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(detail, style: TextStyle(fontSize: 13, color: theme.hintColor)),
                    ],
                  ),
                ),
                _Badge(
                  label: switch (lan.mode) {
                    'master' => 'MASTER',
                    'slave' => 'SLAVE',
                    'independent' => 'INDEPENDENT',
                    _ => 'AUTO',
                  },
                  color: switch (lan.mode) { 'master' => Pos.amber, 'slave' => Pos.blue, _ => Pos.graphite },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text('This till is', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'master', icon: Icon(Icons.star_rounded), label: Text('Master')),
              ButtonSegment(value: 'slave', icon: Icon(Icons.link_rounded), label: Text('Slave')),
              ButtonSegment(value: 'auto', icon: Icon(Icons.auto_mode_rounded), label: Text('Auto')),
              // Owner, 2026-11-25: for venues that share nothing between tills.
              ButtonSegment(value: 'independent', icon: Icon(Icons.link_off_rounded), label: Text('Independent')),
            ],
            selected: {lan.mode},
            onSelectionChanged: _busy ? null : (v) => _setMode(v.first),
          ),
          const SizedBox(height: 8),
          Text(
            switch (lan.mode) {
              'master' =>
                'Leads the venue: holds the tables, the menu and the balances for the others, and takes the lead back '
                    'whenever it is switched on. Choose one master per venue.',
              'slave' =>
                'Follows the master. If the master is switched off, this till stands in within a few seconds '
                    'and hands the lead back when the master returns.',
              'independent' =>
                'Works on its own: no master or slave, and nothing shared with the other tills. Its tables stay on '
                    'this till and the others\' are not shown here. Sales still go to the back office, and kitchen '
                    'screens still get orders through the internet.',
              _ => 'The till that has been running longest leads, unless the back office has pinned one.',
            },
            style: TextStyle(fontSize: 13, color: theme.hintColor),
          ),
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.summarize_outlined),
            title: const Text('X and Z reports count all tills'),
            subtitle: Text(
              _allTills
                  ? 'End of Day also offers All tills: one X or Z for every linked till.'
                  : 'Each till has its own X and Z. Turn on to add one report for every linked till.',
            ),
            value: _allTills,
            onChanged: _setAllTills,
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Expanded(child: Text('On this network', style: TextStyle(fontWeight: FontWeight.w700))),
              OutlinedButton.icon(
                onPressed: _testing ? null : _test,
                icon: _testing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.network_check, size: 18),
                label: Text(_testing ? 'Testing…' : 'Test the link'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _DeviceRow(
            icon: Icons.point_of_sale,
            name: '${node.identity.name} (this till)',
            detail: 'Till',
            badges: [
              if (node.isHub) const _Badge(label: 'LEADING', color: Pos.brandDeep),
              if (lan.mode != 'auto') _Badge(label: lan.mode == 'master' ? 'MASTER' : 'SLAVE', color: lan.mode == 'master' ? Pos.amber : Pos.blue),
            ],
          ),
          if (others.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'No other device heard yet. If there should be, check they are on the same network and updated.',
                style: TextStyle(fontSize: 13, color: theme.hintColor),
              ),
            )
          else
            for (final p in others)
              _DeviceRow(
                icon: _roleIcon[p.role] ?? Icons.devices_other,
                name: p.name,
                detail: '${_roleName[p.role] ?? p.role} · ${p.address.address}',
                badges: [
                  if (p.claimsHub) const _Badge(label: 'LEADING', color: Pos.brandDeep),
                  if (p.role == 'till' && p.mode != 'auto')
                    _Badge(label: p.mode == 'master' ? 'MASTER' : 'SLAVE', color: p.mode == 'master' ? Pos.amber : Pos.blue),
                ],
              ),
          const SizedBox(height: 6),
          const Divider(height: 1),
          const SizedBox(height: 12),
          // Vesopa support's page: hidden behind a long press, and the day's code.
          GestureDetector(
            onLongPress: () => openConnectedDevices(context),
            child: Row(
              children: [
                const Icon(Icons.settings_ethernet, color: Pos.graphite, size: 20),
                const SizedBox(width: 10),
                const Expanded(child: Text('Network setup', style: TextStyle(fontWeight: FontWeight.w700))),
                OutlinedButton.icon(
                  onPressed: _editHosts,
                  icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
                  label: const Text('Addresses'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          FutureBuilder<List<String>>(
            future: LanNode.localAddresses(),
            builder: (context, ips) => Text(
              'This till: ${(ips.data ?? const <String>[]).join(', ')}'
              '${lan.networkProfile == null ? '' : ' (${lan.networkProfile} network)'}\n'
              'Ports: TCP ${LanNode.defaultLinkPort} and UDP ${LanNode.defaultDiscoveryPort}. '
              'Nothing to open on the router on one network; never forward them to the internet. '
              "Reserve this till's address in the router, and turn off Wi-Fi client isolation.\n"
              'In a power cut the router needs a UPS too. Sales, tables and balances catch up '
              'with the cloud by themselves when the internet is back.'
              '${lan.manualHosts.isEmpty ? '' : '\nAlso trying: ${lan.manualHosts.join(', ')}'}',
              style: TextStyle(fontSize: 12.5, color: theme.hintColor, height: 1.35),
            ),
          ),
          if (Platform.isWindows && lan.firewallOpen == false)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.shield_outlined, color: Pos.red),
              title: const Text('Windows may be keeping the other devices out'),
              subtitle: Text(
                'Allow the local link through the firewall. Windows asks for the administrator login once.'
                '${lan.networkProfile == null ? '' : ' Network: ${lan.networkProfile}.'}',
              ),
              trailing: FilledButton(
                onPressed: _busy ? null : _allow,
                child: Text(_busy ? 'Asking…' : 'Allow'),
              ),
            ),
        ],
      ),
    );
  }
}

/// A small coloured word: MASTER, SLAVE, LEADING.
class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            // Darker on a light page, so amber and blue stay readable.
            color: Theme.of(context).brightness == Brightness.dark ? color : Color.lerp(color, Colors.black, 0.42),
          ),
        ),
      );
}

/// One device on the venue's network.
class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.icon, required this.name, required this.detail, this.badges = const []});

  final IconData icon;
  final String name;
  final String detail;
  final List<Widget> badges;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: Pos.brand.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 20, color: Pos.brandDeep),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                  Text(detail, style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor)),
                ],
              ),
            ),
            ...badges,
          ],
        ),
      );
}

/// One line of the link test.
class _TestRow extends StatelessWidget {
  const _TestRow({required this.icon, required this.name, required this.ok, required this.detail});

  final IconData icon;
  final String name;
  final bool ok;
  final String detail;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(icon, color: Pos.graphite),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(detail, style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor)),
                ],
              ),
            ),
            Icon(ok ? Icons.check_circle : Icons.cancel, color: ok ? Pos.green : Pos.red),
          ],
        ),
      );
}

/// How big the till's on-screen keyboard is (also A- / A+ on the keyboard).
class _KeyboardSizeCard extends StatelessWidget {
  const _KeyboardSizeCard();

  @override
  Widget build(BuildContext context) {
    KeyboardSize.load();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: ValueListenableBuilder<double>(
          valueListenable: KeyboardSize.scale,
          builder: (context, scale, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Keyboard size', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 4),
              const Text(
                'For notes, messages, names and reasons typed on the till. Also A− / A+ on the keyboard itself.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              SegmentedButton<double>(
                segments: [
                  for (final (label, value) in KeyboardSize.sizes)
                    ButtonSegment(value: value, label: Text(label)),
                ],
                selected: {KeyboardSize.nearest},
                showSelectedIcon: false,
                onSelectionChanged: (v) => KeyboardSize.set(v.first),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barclaycard on this till (2026-10-21): no card machine; the customer pays
/// on their phone from a QR code. Switched per venue in the back office.
class _BarclaycardCard extends ConsumerWidget {
  const _BarclaycardCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(barclaycardConfigProvider).value;
    if (config == null || !config.enabled) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: const Color(0xFF00AEEF), borderRadius: BorderRadius.circular(10)),
            child: const Text('B', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
          ),
          title: const Text('Barclaycard', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text(
            "Cards are taken on the customer's phone: Card shows a QR code, the customer pays by card, "
            'Apple Pay or Google Pay, and the sale closes by itself. Switched in the back office, Card Payments.',
            style: TextStyle(fontSize: 12.5),
          ),
          trailing: Chip(
            label: Text(config.sandbox ? 'Sandbox' : 'Live'),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ),
    );
  }
}

/// Teya on this till (2026-10-19): which Teya card machine it sends payments
/// to. Shown only when the back office has switched the venue's tills to
/// Teya; the venue's default machine is used until one is chosen.
class _TeyaCard extends ConsumerWidget {
  const _TeyaCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(teyaConfigProvider).value;
    if (config == null || (!config.enabled && !config.venueTeya)) return const SizedBox.shrink();
    // What the back office has for this till: the same setting both screens
    // show and change.
    final assigned = config.assignedTerminalId ?? '';
    final ids = {for (final t in config.terminals) t.id};
    final value = ids.contains(assigned) ? assigned : '';
    final def = config.terminals.where((t) => t.id == config.defaultTerminalId).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: const LinearGradient(colors: [Color(0xFF6D5EFC), Color(0xFF22C3A6)]),
                    ),
                    child: const Text('T', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Teya card machine', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        Text(
                          config.useSdk && config.sdk!.pairing
                              ? 'This till pairs with its own Teya card machine using a code. '
                                  'The back office (Card Payments, Teya) shows the same machine.'
                              : 'This venue takes cards with Teya${config.storeName == null ? '' : ' (${config.storeName})'}. '
                                  'Set in the back office, Card Payments.',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: config.sandbox ? const Color(0x1F2E9E5B) : const Color(0x24F77F00),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(config.sandbox ? 'Sandbox' : 'Live',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: config.sandbox ? Pos.green : const Color(0xFFA35200))),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!config.enabled)
                const Text(
                  'This till takes cards with Dojo. Choose the Teya tab above to switch it to Teya; '
                  'it then pairs with its own Teya card machine.',
                  style: TextStyle(fontSize: 13),
                )
              else if (config.useSdk && config.sdk!.pairing)
                const _TeyaPairingPanel()
              else if (config.useSdk)
                const _TeyaSdkPanel()
              else if (config.terminalsError != null && config.terminals.isEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.point_of_sale, color: Pos.brandDeep),
                  title: Text(config.machineName ?? (config.machineId.isEmpty ? 'No card machine chosen' : config.machineId)),
                  subtitle: Text(config.terminalsError!, style: const TextStyle(color: Pos.red, fontSize: 12.5)),
                )
              else
                DropdownButtonFormField<String>(
                  key: ValueKey('teya-machine-$value'),
                  initialValue: value,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: tr('This till\'s card machine'),
                    helperText: tr('The same setting as the back office, Card Payments, Teya: change it in either place.'),
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(def.isEmpty ? 'Venue default (none set)' : 'Venue default: ${def.first.label}'),
                    ),
                    for (final t in config.terminals)
                      DropdownMenuItem(value: t.id, child: Text(t.serial.isEmpty ? t.label : '${t.label} · ${t.serial}')),
                  ],
                  onChanged: (v) async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      await ref.read(teyaTerminalProvider.notifier).choose(v ?? '');
                      messenger.showSnackBar(
                        const SnackBar(content: Text('Saved for this till, and in the back office')),
                      );
                    } catch (e) {
                      messenger.showSnackBar(SnackBar(content: Text('$e')));
                      ref.invalidate(teyaConfigProvider);
                    }
                  },
                ),
              if (config.enabled && !(config.useSdk && config.sdk!.pairing)) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => ref.read(teyaConfigProvider.notifier).refresh(),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Refresh machines'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Card payments on this till: Dojo | Teya tabs (2026-12-11). The tab with
/// the tick is the provider this till uses; choosing the other saves it in the
/// back office (Devices, Terminals), the same setting both screens show.
/// A venue without Teya switched on sees Dojo only, as before.
class _CardProviderTabs extends ConsumerStatefulWidget {
  const _CardProviderTabs();

  @override
  ConsumerState<_CardProviderTabs> createState() => _CardProviderTabsState();
}

class _CardProviderTabsState extends ConsumerState<_CardProviderTabs> {
  String? _view;
  bool _saving = false;

  static String _label(String provider) => switch (provider) {
        'teya' => 'Teya',
        'vesopa' => 'Vesopa Reader',
        _ => 'Dojo',
      };

  Future<void> _use(String provider) async {
    final name = _label(provider);
    if (provider == 'vesopa' && ref.read(vesopaReaderProvider).value?.paired == null) {
      PosMessenger.error(context, 'Pair a Vesopa Go or a Vesopa Reader below first.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Take cards with $name on this till?'),
        content: Text(switch (provider) {
          'teya' => 'Card payments on this till go to its Teya card machine. The back office shows the change too. '
              'The till pairs with the card machine once, with a code.',
          'vesopa' => 'Card payments on this till go to its paired Vesopa Reader. The back office shows the change too.',
          _ => 'Card payments on this till go to Dojo again. The back office shows the change too.',
        }),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('Use $name')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await setTillCardProvider(ref.read, provider);
      await ref.read(vesopaReaderProvider.notifier).refresh();
      if (mounted) PosMessenger.success(context, 'This till takes cards with $name now.');
    } catch (e) {
      if (mounted) PosMessenger.error(context, '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final teya = ref.watch(teyaConfigProvider).value;
    final vesopa = ref.watch(vesopaReaderProvider).value;
    final teyaTab = teya != null && (teya.venueTeya || teya.enabled);
    // Vesopa Reader (2026-12-17): only where the server switched it on (The
    // Vesopa Kitchen for now). Everywhere else this is the same as before.
    final vesopaTab = vesopa?.allowed == true;
    if (!teyaTab && !vesopaTab) return const _DojoOnly();
    final active = vesopa?.active == true ? 'vesopa' : (teya?.enabled == true ? 'teya' : 'dojo');
    var view = _view ?? active;
    if (view == 'teya' && !teyaTab) view = active;
    Widget seg(String v, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          if (active == v) const Icon(Icons.check_circle, size: 16, color: Pos.green),
          if (active == v) const SizedBox(width: 6),
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 'dojo', label: seg('dojo', 'Dojo')),
                  if (teyaTab) ButtonSegment(value: 'teya', label: seg('teya', 'Teya')),
                  if (vesopaTab) ButtonSegment(value: 'vesopa', label: seg('vesopa', 'Vesopa Reader')),
                ],
                selected: {view},
                onSelectionChanged: (v) => setState(() => _view = v.first),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (view != active && (view != 'vesopa' || vesopa?.paired != null))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.swap_horiz, color: Pos.brandDeep),
                title: Text('This till uses ${_label(active)} now'),
                subtitle: const Text('Saved in the back office too.', style: TextStyle(fontSize: 12.5)),
                trailing: FilledButton(
                  onPressed: _saving ? null : () => _use(view),
                  child: Text(_saving ? 'Saving…' : 'Use ${_label(view)}'),
                ),
              ),
            ),
          ),
        if (view == 'vesopa')
          const _VesopaReaderPanel()
        else if (view == 'teya')
          const _TeyaCard()
        else
          _DojoCard(),
      ],
    );
  }
}

/// Vesopa Reader on this till (2026-12-17): pair a Vesopa Go (Tap to Pay, by
/// the code on its screen) or the Vesopa Reader hardware (test payments, by a
/// tap on it). Logic: payments/vesopa_reader_till.dart.
class _VesopaReaderPanel extends ConsumerStatefulWidget {
  const _VesopaReaderPanel();

  @override
  ConsumerState<_VesopaReaderPanel> createState() => _VesopaReaderPanelState();
}

class _VesopaReaderPanelState extends ConsumerState<_VesopaReaderPanel> {
  Timer? _again;
  String? _busy;

  @override
  void initState() {
    super.initState();
    // Readers come and go: the list follows them while this is open.
    _again = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_busy == null) unawaited(ref.read(vesopaReaderProvider.notifier).refresh());
    });
    unawaited(ref.read(vesopaReaderProvider.notifier).refresh());
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _pair(VesopaReaderInfo r) async {
    final notifier = ref.read(vesopaReaderProvider.notifier);
    setState(() => _busy = r.deviceId);
    try {
      await notifier.startPairing(r);
      if (!mounted) return;
      final paired = r.isGo ? await _askCode(r) : await _waitForTap(r);
      if (paired == true && mounted) {
        PosMessenger.success(context, '${r.name} is this till\'s card reader now.');
      }
    } catch (e) {
      if (mounted) PosMessenger.error(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// The 6-digit code from the Vesopa Go screen.
  Future<bool?> _askCode(VesopaReaderInfo r) {
    final notifier = ref.read(vesopaReaderProvider.notifier);
    final code = TextEditingController();
    String? error;
    var sending = false;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          Future<void> send() async {
            set(() {
              sending = true;
              error = null;
            });
            try {
              await notifier.confirmCode(r, code.text.trim());
              if (c.mounted) Navigator.pop(c, true);
            } on VesopaReaderException catch (e) {
              set(() {
                sending = false;
                error = e.message;
              });
              if (e.status == 410 && c.mounted) Navigator.pop(c, false);
            }
          }

          return AlertDialog(
            title: Text('Pair ${r.name}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r.name} shows a 6-digit code now. Type it here.'),
                const SizedBox(height: 12),
                TextField(
                  controller: code,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  style: const TextStyle(fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                  decoration: InputDecoration(counterText: '', errorText: error, hintText: '000000'),
                  onSubmitted: (_) => sending ? null : send(),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: sending ? null : () => Navigator.pop(c, false), child: const Text('Cancel')),
              FilledButton(onPressed: sending ? null : send, child: Text(sending ? 'Pairing…' : 'Pair')),
            ],
          );
        },
      ),
    );
  }

  /// The hardware: wait for any card tapped on it (30 seconds).
  Future<bool?> _waitForTap(VesopaReaderInfo r) {
    final notifier = ref.read(vesopaReaderProvider.notifier);
    var stopped = false;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) {
        Future<void> poll() async {
          while (!stopped && c.mounted) {
            await Future<void>.delayed(const Duration(seconds: 1));
            if (stopped || !c.mounted) return;
            try {
              final s = await notifier.tapStatus(r);
              if (s.state == 'paired') {
                if (c.mounted) Navigator.pop(c, true);
                return;
              }
              if (s.state == 'expired') {
                if (c.mounted) Navigator.pop(c, false);
                if (mounted) PosMessenger.error(context, s.message ?? 'No card was tapped in time. Try again.');
                return;
              }
            } catch (_) {
              // A blip: ask again next second.
            }
          }
        }

        unawaited(poll());
        return AlertDialog(
          title: Text('Pair ${r.name}'),
          content: Row(
            children: [
              const Icon(Icons.contactless_rounded, size: 40, color: Pos.brandDeep),
              const SizedBox(width: 14),
              Expanded(child: Text('Tap any card on ${r.name} within 30 seconds. Nothing is charged.')),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                stopped = true;
                Navigator.pop(c, false);
              },
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _unpair(VesopaReaderInfo r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Unpair ${r.name}?'),
        content: const Text('Card payments on this till go back to the venue\'s card provider.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Unpair')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = r.deviceId);
    try {
      await ref.read(vesopaReaderProvider.notifier).unpair();
    } catch (e) {
      if (mounted) PosMessenger.error(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = ref.watch(vesopaReaderProvider).value ?? const VesopaReaderState();
    final paired = s.paired;
    final others = s.readers.where((r) => !(paired != null && r.kind == paired.kind && r.deviceId == paired.deviceId)).toList();
    Widget icon(VesopaReaderInfo r, Color color) => Icon(r.isGo ? Icons.smartphone_rounded : Icons.contactless_rounded, color: color);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ListTile(
              title: Text('Vesopa Reader', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                'Pair a Vesopa Go phone or tablet (the customer taps it, Tap to Pay) or a Vesopa Reader '
                'box (test payments only, no money is taken). The Card button then sends the amount to it.',
                style: TextStyle(fontSize: 12.5),
              ),
            ),
            if (s.offline)
              const ListTile(
                dense: true,
                leading: Icon(Icons.cloud_off_rounded),
                title: Text('The Vesopa server cannot be reached just now.'),
              ),
            if (paired != null)
              ListTile(
                leading: icon(paired, paired.online ? Pos.green : Pos.amber),
                title: Text(paired.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  '${paired.kindLabel}\n${paired.online ? 'Paired with this till · ready' : 'Paired with this till · not reachable now'}'
                  '${s.active ? '' : '\nThis till uses another card provider now: choose Use Vesopa Reader above.'}',
                  style: TextStyle(color: theme.hintColor, fontSize: 12.5),
                ),
                isThreeLine: true,
                trailing: TextButton(
                  onPressed: _busy != null ? null : () => _unpair(paired),
                  child: const Text('Unpair'),
                ),
              ),
            if (others.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                child: Text(paired == null ? 'Readers switched on now' : 'Other readers', style: theme.textTheme.labelLarge),
              ),
            for (final r in others)
              ListTile(
                dense: true,
                leading: icon(r, r.ready ? Pos.green : Pos.amber),
                title: Text(r.name),
                subtitle: Text(
                  '${r.kindLabel} · ${!r.ready ? (r.why ?? 'cannot take cards yet') : (r.busy ? 'taking a payment' : 'ready')}',
                  style: TextStyle(color: theme.hintColor),
                ),
                trailing: FilledButton.tonal(
                  onPressed: _busy != null || !r.ready ? null : () => _pair(r),
                  child: Text(_busy == r.deviceId ? 'Pairing…' : 'Pair'),
                ),
              ),
            if (others.isEmpty && paired == null && !s.offline)
              const ListTile(
                dense: true,
                leading: Icon(Icons.search_rounded),
                title: Text('No reader switched on'),
                subtitle: Text(
                  'Open Vesopa Go in Card terminal mode on the phone or tablet, or plug in the Vesopa Reader box. '
                  'It shows here within a few seconds.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DojoOnly extends StatelessWidget {
  const _DojoOnly();
  @override
  Widget build(BuildContext context) => _DojoCard();
}

/// Teya pairing on this till (2026-12-11): Teya's SDK app shows a code and the
/// merchant types it on the card machine. One card machine per till.
class _TeyaPairingPanel extends ConsumerStatefulWidget {
  const _TeyaPairingPanel();

  @override
  ConsumerState<_TeyaPairingPanel> createState() => _TeyaPairingPanelState();
}

class _TeyaPairingPanelState extends ConsumerState<_TeyaPairingPanel> {
  String? _busy;
  String? _note;
  bool _bad = false;
  StreamSubscription<String>? _status;

  @override
  void initState() {
    super.initState();
    _status = TeyaSdk.instance.statusChanges.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _status?.cancel();
    super.dispose();
  }

  TeyaSdkProvider? get _provider {
    final p = ref.read(teyaProvider);
    return p is TeyaSdkProvider ? p : null;
  }

  Future<void> _run(String label, Future<String> Function() job) async {
    setState(() {
      _busy = label;
      _note = null;
    });
    try {
      final done = await job();
      if (mounted) setState(() { _note = done; _bad = false; });
    } catch (e) {
      if (mounted) setState(() { _note = '$e'; _bad = true; });
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<String> _pair({bool again = false}) async {
    final p = _provider;
    if (p == null) throw 'Teya is not switched on for this till.';
    if (again) {
      await TeyaSdk.instance.start(p.info, version: VesopaBrand.appVersion, eposInstanceId: p.eposInstanceId,
          onStatus: (s) { if (mounted) setState(() => _busy = s); });
      await TeyaSdk.instance.clearDeviceLink();
      await reportTeyaLink(ref.read, state: 'unpaired').catchError((Object _) {});
    }
    await p.ready(onStatus: (s) { if (mounted) setState(() => _busy = s); });
    final t = TeyaSdk.instance.terminal;
    return 'Paired with ${t?['name'] ?? 'the card machine'}${(t?['serialNumber'] ?? '') == '' ? '' : ' (${t?['serialNumber']})'}. Ready for card payments.';
  }

  Future<TeyaReceiptVenue> _venue() async {
    final b = ref.read(brandingProvider);
    return TeyaReceiptVenue(
      name: b.venueName.isNotEmpty ? b.venueName : ref.read(sessionProvider).venueName,
      addressLines: [b.addressLine1, b.addressLine2, [b.city, b.postcode].where((x) => x.trim().isNotEmpty).join(' ')],
      phone: b.phone,
      vatNumber: b.vatNumber,
      companyNumber: b.companyNumber,
      footer: b.footerMessage,
      logoPath: b.showLogo ? await teyaLogoFile(b.logoBytes) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(teyaConfigProvider).value;
    final sdk = TeyaSdk.instance;
    final live = sdk.terminal;
    final saved = config?.sdkLink;
    final paired = live != null || (saved?.paired ?? false);
    final machine = live != null
        ? '${live['name'] ?? live['id']}${(live['serialNumber'] ?? '') == '' ? '' : ' · ${live['serialNumber']}'}'
        : '${saved?.terminalName ?? saved?.terminalId ?? ''}${(saved?.serialNumber ?? '').isEmpty ? '' : ' · ${saved!.serialNumber}'}';
    final store = '${sdk.store?['name'] ?? saved?.storeName ?? ''}';
    final sandbox = config?.sandbox ?? true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(paired ? Icons.check_circle : Icons.link_off, color: paired ? Pos.green : Pos.brandDeep),
          title: Text(paired ? 'Paired: $machine' : 'Not paired with a card machine yet'),
          subtitle: Text(
            [
              if (store.isNotEmpty) 'Store $store',
              'Teya app ${sdk.appVersion ?? config?.sdk?.version ?? ''} · ${sdk.status}',
            ].join(' · '),
            style: const TextStyle(fontSize: 12.5),
          ),
        ),
        if (!paired)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              '1. Press Pair card machine. Teya\'s window shows a pairing code.\n'
              '2. On the Teya card machine: Menu → POS integrations → turn on Integrated mode → Enter pairing code.\n'
              '3. Type the code. The card machine says "Successfully authorised" and this till is paired.',
              style: TextStyle(fontSize: 13, height: 1.45),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy != null ? null : () => _run('Starting Teya…', () => _pair()),
              icon: Icon(paired ? Icons.wifi_tethering : Icons.qr_code_2, size: 18),
              label: Text(paired ? 'Check connection' : 'Pair card machine'),
            ),
            if (paired)
              OutlinedButton.icon(
                onPressed: _busy != null
                    ? null
                    : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: const Text('Pair again?'),
                            content: const Text('This till forgets its card machine and shows a new pairing code. '
                                'Card payments wait until the code is entered on a card machine.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Pair again')),
                            ],
                          ),
                        );
                        if (ok == true) await _run('Forgetting the card machine…', () => _pair(again: true));
                      },
                icon: const Icon(Icons.sync_alt, size: 18),
                label: const Text('Pair again'),
              ),
            if (paired && sandbox)
              OutlinedButton.icon(
                onPressed: _busy != null
                    ? null
                    : () => _run('Test payment of £0.01 on the card machine…', () async {
                          final p = _provider;
                          if (p == null) throw 'Teya is not switched on for this till.';
                          p.onProgress = (_, m) { if (mounted) setState(() => _busy = m); };
                          final r = await p.take(1, orderId: 'test');
                          if (!r.approved) throw r.message ?? 'Not approved.';
                          return 'Test payment approved. Ref ${r.reference}';
                        }),
                icon: const Icon(Icons.credit_score, size: 18),
                label: const Text('Test £0.01'),
              ),
            if (paired)
              OutlinedButton.icon(
                onPressed: _busy != null
                    ? null
                    : () => _run('Printing a test receipt on the card machine…', () async {
                          final rows = teyaReceiptRows(
                            venue: await _venue(),
                            heading: 'TEST RECEIPT',
                            at: DateTime.now(),
                            totalMinor: 0,
                            tillName: ref.read(terminalNameProvider),
                            outcome: 'No payment was taken',
                          );
                          final r = await sdk.printCustomTemplate(rows);
                          if (r['status'] != 'PRINTED') {
                            throw 'The card machine did not print (${r['printFailure'] ?? ''} ${r['errorMessage'] ?? ''}).';
                          }
                          return 'Printed on the card machine.';
                        }),
                icon: const Icon(Icons.receipt_long, size: 18),
                label: const Text('Test receipt'),
              ),
            TextButton.icon(
              onPressed: _busy != null || !sdk.running
                  ? null
                  : () => _run('Collecting Teya logs…', () async {
                        final r = await sdk.call('zipLogs');
                        final path = '${r['zipPath'] ?? ''}';
                        if (path.isEmpty) throw 'Teya did not make a log file.';
                        await Process.start('explorer.exe', ['/select,', path], mode: ProcessStartMode.detached);
                        return 'Teya logs saved: $path';
                      }),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('Teya logs'),
            ),
          ],
        ),
        if (_busy != null) ...[
          const SizedBox(height: 10),
          Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Expanded(child: Text(_busy!, style: const TextStyle(fontSize: 12.5))),
          ]),
        ],
        if (_note != null) ...[
          const SizedBox(height: 8),
          Text(_note!, style: TextStyle(fontSize: 12.5, color: _bad ? Pos.red : Pos.green)),
        ],
      ],
    );
  }
}

/// Teya's SDK app on a Windows till: sign in, change machine, sign out, logs.
class _TeyaSdkPanel extends ConsumerStatefulWidget {
  const _TeyaSdkPanel();

  @override
  ConsumerState<_TeyaSdkPanel> createState() => _TeyaSdkPanelState();
}

class _TeyaSdkPanelState extends ConsumerState<_TeyaSdkPanel> {
  String? _busy;
  String? _note;
  bool _bad = false;

  Future<void> _run(String label, Future<String> Function() job) async {
    setState(() {
      _busy = label;
      _note = null;
    });
    try {
      final done = await job();
      if (mounted) setState(() { _note = done; _bad = false; });
    } catch (e) {
      if (mounted) setState(() { _note = '$e'; _bad = true; });
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  TeyaSdkProvider? get _provider {
    final p = ref.read(teyaProvider);
    return p is TeyaSdkProvider ? p : null;
  }

  @override
  Widget build(BuildContext context) {
    final sdk = TeyaSdk.instance;
    final store = sdk.store;
    final terminal = sdk.terminal;
    final linked = terminal != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(linked ? Icons.check_circle : Icons.info_outline, color: linked ? Pos.green : Pos.brandDeep, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                linked
                    ? 'Signed in to Teya: ${store?['name'] ?? 'store'}, card machine ${terminal['name'] ?? terminal['id']}'
                        '${(terminal['serialNumber'] ?? '') == '' ? '' : ' (${terminal['serialNumber']})'}'
                    : 'Teya signs in on this till the first time a card is taken, or now with Set up Teya. '
                        'Teya\'s own window opens for the sign-in, the store and the card machine.',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy != null
                  ? null
                  : () => _run('Setting up Teya…', () async {
                        final p = _provider;
                        if (p == null) throw 'Teya is not switched on for this venue.';
                        await p.ready(onStatus: (s) { if (mounted) setState(() => _busy = s); });
                        return 'Teya is ready on this till.';
                      }),
              icon: const Icon(Icons.login, size: 18),
              label: Text(linked ? 'Check Teya' : 'Set up Teya'),
            ),
            OutlinedButton.icon(
              onPressed: _busy != null || !sdk.running
                  ? null
                  : () => _run('Choose the card machine in Teya\'s window…', () async {
                        final r = await sdk.call('linkTerminal', {'terminalId': null}, const Duration(minutes: 10));
                        if (r['terminal'] is Map<String, dynamic>) {
                          sdk.terminal = r['terminal'] as Map<String, dynamic>;
                          return 'Card machine changed.';
                        }
                        throw 'Card machine not changed (${r['failureReason'] ?? 'cancelled'}).';
                      }),
              icon: const Icon(Icons.point_of_sale, size: 18),
              label: const Text('Change card machine'),
            ),
            OutlinedButton.icon(
              onPressed: _busy != null || !sdk.running
                  ? null
                  : () => _run('Signing out of Teya…', () async {
                        await sdk.call('clearUserAuth');
                        sdk.terminal = null;
                        sdk.store = null;
                        return 'Signed out of Teya on this till. The next card payment asks to sign in again.';
                      }),
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('Sign out of Teya'),
            ),
            TextButton.icon(
              onPressed: _busy != null || !sdk.running
                  ? null
                  : () => _run('Collecting Teya logs…', () async {
                        final r = await sdk.call('zipLogs');
                        final path = '${r['zipPath'] ?? ''}';
                        if (path.isEmpty) throw 'Teya did not make a log file.';
                        await Process.start('explorer.exe', ['/select,', path], mode: ProcessStartMode.detached);
                        return 'Teya logs saved: $path';
                      }),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('Teya logs'),
            ),
          ],
        ),
        if (_busy != null) ...[
          const SizedBox(height: 10),
          Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Expanded(child: Text(_busy!, style: const TextStyle(fontSize: 12.5))),
          ]),
        ],
        if (_note != null) ...[
          const SizedBox(height: 8),
          Text(_note!, style: TextStyle(fontSize: 12.5, color: _bad ? Pos.red : Pos.green)),
        ],
      ],
    );
  }
}

class _DojoCard extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(dojoConfigProvider).value ?? const DojoConfig();
    final configured = config.configured;

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            leading: Icon(
              configured ? Icons.credit_card : Icons.credit_card_off,
              color: configured ? Pos.green : Theme.of(context).hintColor,
            ),
            title: Text(
              configured
                  ? '${config.platform.label} card payments on'
                  : 'Card not set up',
            ),
            subtitle: Text(
              configured
                  ? '${config.sandbox ? 'Sandbox' : 'Live'} · '
                        '${Uri.tryParse(config.normalisedBaseUrl)?.host ?? config.baseUrl}\n'
                        'Key ${_masked(config.apiKey)}'
                        '${config.platform == CardPlatform.dojo ? ' · Software house ${config.effectiveSoftwareHouseId}' : ''}'
                        '${config.fromOffice ? ' · from the back office' : ''}\n'
                        '${_howCardsAreTaken(config)}'
                  : 'Enter your card API URL and key to take card payments on '
                        'this till.',
              style: const TextStyle(fontSize: 12.5),
            ),
            isThreeLine: configured,
            trailing: TextButton(
              onPressed: () => _edit(context, ref, config),
              child: Text(configured ? 'Edit' : 'Set up'),
            ),
          ),
        ],
      ),
    );
  }

  /// Spell out how this terminal will actually present a card, because it
  /// differs by acquirer, by platform and by what has been filled in — and a
  /// clerk who does not know which route is live cannot tell a
  /// misconfiguration from a decline.
  static String _howCardsAreTaken(DojoConfig config) {
    final hasTerminal = config.terminalId.trim().isNotEmpty;
    final wallet = config.walletEnabled ? ' Google Pay is on.' : '';

    if (config.platform == CardPlatform.connect) {
      // Connect runs everything on the PDQ, so a missing TID is fatal to both
      // buttons rather than a fallback to something else.
      return hasTerminal
          ? 'Card and manual card both run on PDQ ${config.terminalId} — '
                'manual opens its keypad.'
          : 'No PDQ set. Connect takes every card on the machine, so nothing '
                'can be charged until one is chosen.';
    }

    final hasPartnerIds =
        config.effectiveSoftwareHouseId.isNotEmpty &&
        config.effectiveResellerId.isNotEmpty;

    if (hasTerminal && hasPartnerIds) {
      return 'Card: pay at counter on machine ${config.terminalId}. '
          '${_keyedRoute()}$wallet';
    }
    if (hasTerminal) {
      // The ids are not optional: Dojo refuses the terminal call without both,
      // so say so here rather than letting it fail at the moment of payment.
      return 'Card machine set, but the software-house / reseller ids are '
          'incomplete — every card will be keyed instead.';
    }
    return 'No card machine, so Card falls back to keyed entry. '
        '${_keyedRoute()}$wallet';
  }

  static String _keyedRoute() => Platform.isAndroid
      ? 'Manual card: card entry on this device (Dojo drop-in).'
      : 'Manual card: Dojo checkout inside the till.';

  /// Never show the full key back — enough to recognise it, no more.
  static String _masked(String key) {
    final k = key.trim();
    if (k.length <= 6) return '••••';
    return '${k.substring(0, 4)}…${k.substring(k.length - 2)}';
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    DojoConfig current,
  ) async {
    final saved = await showDialog<DojoConfig>(
      context: context,
      builder: (_) => _DojoEditor(current: current),
    );
    if (saved == null) return;
    await ref.read(dojoConfigProvider.notifier).save(saved);
    if (context.mounted) {
      PosMessenger.success(
        context,
        saved.configured
            ? 'Card payments configured.'
            : 'Card payments turned off.',
      );
    }
  }
}

class _DojoEditor extends StatefulWidget {
  const _DojoEditor({required this.current});

  final DojoConfig current;

  @override
  State<_DojoEditor> createState() => _DojoEditorState();
}

/// One card machine as the picker shows it, whichever acquirer it came from.
typedef _Reader = ({String id, String label, String status});

class _DojoEditorState extends State<_DojoEditor> {
  late final _url = TextEditingController(text: widget.current.baseUrl);
  late final _key = TextEditingController(text: widget.current.apiKey);
  late final _terminal = TextEditingController(text: widget.current.terminalId);
  late final _softwareHouse = TextEditingController(
    text: widget.current.softwareHouseId,
  );
  late final _reseller = TextEditingController(text: widget.current.resellerId);
  late final _walletName = TextEditingController(
    text: widget.current.walletMerchantName,
  );
  late final _walletMerchant = TextEditingController(
    text: widget.current.walletMerchantId,
  );
  late final _walletGateway = TextEditingController(
    text: widget.current.walletGatewayMerchantId,
  );
  late bool _sandbox = widget.current.sandbox;

  /// How long a payment's result stays on the till: 5, 10 or 15 seconds.
  late int _resultSeconds = widget.current.resultSeconds;

  /// Save is a test first (Dojo accreditation, "Incorrect authorization
  /// credentials"): the key and the card machine are checked against Dojo, and
  /// nothing is saved until both answer.
  bool _checking = false;
  String? _checkMessage;
  bool _checkOk = false;

  /// Which acquirer this till talks to — an explicit choice, not guessed from
  /// the URL. Switching it swaps in that platform's preset URL and key and
  /// relabels the partner-id fields, which mean different things to each.
  late CardPlatform _platform = widget.current.platform;

  /// Readers found on the account, so the clerk picks one instead of copying an
  /// opaque id out of a portal.
  List<_Reader>? _terminals;
  bool _loadingTerminals = false;
  String? _terminalError;

  bool get _isConnect => _platform == CardPlatform.connect;

  /// Whether the URL in the box belongs to the chosen platform. A Dojo platform
  /// with a Connect host (or the reverse) will fail every call, so the dialog
  /// warns rather than letting it be saved silently.
  bool get _urlMismatch =>
      _url.text.trim().isNotEmpty &&
      CardPlatform.forUrl(_url.text) != _platform;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _terminal.dispose();
    _softwareHouse.dispose();
    _reseller.dispose();
    _walletName.dispose();
    _walletMerchant.dispose();
    _walletGateway.dispose();
    super.dispose();
  }

  DojoConfig get _asConfig => DojoConfig(
    baseUrl: _url.text.trim(),
    apiKey: _key.text.trim(),
    platform: _platform,
    terminalId: _terminal.text.trim(),
    softwareHouseId: _isConnect
        ? _softwareHouse.text.trim()
        : DojoConfig.lockedSoftwareHouseId,
    resellerId: _reseller.text.trim(),
    sandbox: _sandbox,
    walletMerchantName: _walletName.text.trim(),
    walletMerchantId: _walletMerchant.text.trim(),
    walletGatewayMerchantId: _walletGateway.text.trim(),
    resultSeconds: _resultSeconds,
  );

  /// Check, then save. Dojo only: Connect has its own pairing flow.
  Future<void> _save() async {
    final config = _asConfig;
    if (_isConnect || !config.configured) {
      Navigator.pop(context, config);
      return;
    }
    setState(() {
      _checking = true;
      _checkMessage = null;
    });
    final check = await DojoProvider(
      baseUrl: config.normalisedBaseUrl,
      apiKey: config.apiKey,
      softwareHouseId: config.effectiveSoftwareHouseId,
      resellerId: config.effectiveResellerId,
      terminalId: config.terminalId.trim(),
    ).verifySettings();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _checkOk = check.ok;
      _checkMessage = check.message;
      if (check.terminals.isNotEmpty) {
        _terminals = [
          for (final t in check.terminals)
            (id: t.id, label: t.label, status: t.status),
        ];
      }
    });
    if (!check.ok) return;
    // Stored as the id, whichever the clerk typed (the id or the number
    // printed on the machine).
    final saved = check.terminal == null
        ? config
        : config.copyWith(terminalId: check.terminal!.id);
    Navigator.pop(context, saved);
  }

  /// Load the shipped preset for the chosen platform in an environment. URL and
  /// key move together: a live key against a sandbox host (or the reverse)
  /// authenticates against nothing, and half-switching is the easiest mistake
  /// to make here.
  void _usePreset({required bool sandbox}) =>
      _loadPreset(platform: _platform, sandbox: sandbox);

  /// Switch the acquirer. The URL and key are replaced with that platform's
  /// preset so the two never disagree, and the reader is cleared because a Dojo
  /// terminal id is meaningless to Connect and vice versa.
  void _usePlatform(CardPlatform platform) =>
      _loadPreset(platform: platform, sandbox: _sandbox);

  void _loadPreset({required CardPlatform platform, required bool sandbox}) {
    final preset = widget.current.withPreset(
      platform: platform,
      sandbox: sandbox,
    );
    setState(() {
      _platform = platform;
      _sandbox = sandbox;
      _url.text = preset.baseUrl;
      _key.text = preset.apiKey;
      _terminal.clear();
      _terminals = null;
      _terminalError = null;
    });
  }

  Future<void> _findTerminals() async {
    setState(() {
      _loadingTerminals = true;
      _terminalError = null;
    });
    try {
      final config = _asConfig;
      final found = _isConnect
          ? (await ConnectPacProvider(
                  baseUrl: config.normalisedBaseUrl,
                  apiKey: config.apiKey,
                  softwareHouseId: config.softwareHouseId,
                  installerId: config.resellerId,
                ).listTerminals())
                // Connect identifies a machine by the number printed on it, so
                // there is nothing opaque to hide behind a label.
                .map((t) => (id: t.tid, label: t.tid, status: t.status))
                .toList()
          : (await DojoProvider(
                  baseUrl: config.normalisedBaseUrl,
                  apiKey: config.apiKey,
                  softwareHouseId: config.effectiveSoftwareHouseId,
                  resellerId: config.effectiveResellerId,
                ).listTerminals(status: null))
                .map((t) => (id: t.id, label: t.label, status: t.status))
                .toList();
      if (mounted) setState(() => _terminals = found);
    } catch (e) {
      if (mounted) setState(() => _terminalError = '$e');
    } finally {
      if (mounted) setState(() => _loadingTerminals = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final connect = _isConnect;

    return AlertDialog(
      title: const Text('Card payments'),
      // Scrollable so the on-screen keyboard cannot overflow the fields on a
      // phone.
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose the card platform first, then the environment. Each '
                'loads its own URL and key, which you can still edit — a key '
                'only works against the host it was issued for.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),

              // The platform is the primary choice: Dojo and Paymentsense
              // Connect are two different APIs, and picking one loads its URL and
              // key rather than the operator guessing the host.
              Text(
                'Card platform',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: hint,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<CardPlatform>(
                segments: const [
                  ButtonSegment(
                    value: CardPlatform.dojo,
                    icon: Icon(Icons.bolt, size: 17),
                    label: Text('Dojo'),
                  ),
                  ButtonSegment(
                    value: CardPlatform.connect,
                    icon: Icon(Icons.point_of_sale, size: 17),
                    label: Text('Paymentsense'),
                  ),
                ],
                selected: {_platform},
                onSelectionChanged: (s) => _usePlatform(s.first),
              ),
              const SizedBox(height: 6),
              Text(
                connect
                    ? 'Paymentsense Connect: each card runs on the PDQ, over the '
                          'live WebSocket (REST if it will not open).'
                    : 'Dojo: payment intents over the REST API. No card machine '
                          'WebSocket — Dojo has only the one API surface.',
                style: TextStyle(fontSize: 12, color: hint),
              ),
              const SizedBox(height: 14),

              // One tap for each shipped environment, because switching by hand
              // means pasting two values correctly under time pressure.
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.science_outlined, size: 17),
                    label: Text('Sandbox'),
                  ),
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.verified_outlined, size: 17),
                    label: Text('Live'),
                  ),
                ],
                selected: {_sandbox},
                onSelectionChanged: (s) => _usePreset(sandbox: s.first),
              ),
              const SizedBox(height: 6),
              Text(
                _sandbox
                    ? (connect
                          // Connect has no sandbox host — the merchant account
                          // is live only — so be honest rather than implying a
                          // safe test mode that does not exist here.
                          ? 'Paymentsense Connect has no sandbox account. Test '
                                'on Dojo, or enter a Connect test host and key '
                                'by hand if you have one.'
                          : 'Test money only. Nothing is charged.')
                    : 'Live. Cards taken here are charged for real.',
                style: TextStyle(
                  fontSize: 12,
                  color: _sandbox && !connect ? hint : Pos.red,
                  fontWeight: _sandbox && !connect
                      ? FontWeight.normal
                      : FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),

              // The URL comes before the key deliberately: it is what the key
              // is scoped to, and reading them in the other order invites
              // pasting a live key against a sandbox host.
              TextField(
                controller: _url,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: tr('${_platform.label} API URL'),
                  hintText: connect
                      ? 'https://<account>.connect.paymentsense.cloud'
                      : 'https://api.dojo.tech',
                  helperText: _urlMismatch
                      ? 'This looks like a '
                            '${CardPlatform.forUrl(_url.text).label} host, but '
                            '${_platform.label} is selected.'
                      : 'Host for the ${_platform.label} account',
                  helperStyle: _urlMismatch
                      ? const TextStyle(color: Pos.red)
                      : null,
                  helperMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {
                  // A different host means different machines, and may not match
                  // the chosen platform any more.
                  _terminals = null;
                  _terminalError = null;
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _key,
                decoration: InputDecoration(
                  labelText: tr('API key'),
                  hintText: connect
                      ? '00000000-0000-0000-0000-000000000000'
                      : 'sk_sandbox_…',
                  border: const OutlineInputBorder(),
                ),
              ),

              const Divider(height: 30),
              Text(
                connect
                    ? 'Connect takes every card on the PDQ — a presented card '
                          'normally, a keyed one with the machine\'s keypad. '
                          'Both ids are issued by Paymentsense.'
                    : 'Card machine (pay at counter). With a machine selected '
                          'the Card key is taken on it; Manual card is always '
                          'keyed. Both partner ids are required — the machine '
                          'list is refused if either is missing.',
                style: TextStyle(fontSize: 12, color: hint),
              ),
              const SizedBox(height: 12),
              // On Dojo the software house id is Vesopa's own and is sent on
              // every call. Dojo's accreditation requires it to be fixed, so it
              // is shown but cannot be edited. Connect issues its own.
              if (connect)
                TextField(
                  controller: _softwareHouse,
                  decoration: InputDecoration(
                    labelText: tr('Software-house id'),
                    border: OutlineInputBorder(),
                  ),
                )
              else
                InputDecorator(
                  decoration: InputDecoration(
                    labelText: tr('Software house id'),
                    helperText: tr('Set by Vesopa for Dojo. Sent on every payment, '
                        'and cannot be changed on the till.'),
                    helperMaxLines: 2,
                    border: OutlineInputBorder(),
                    suffixIcon: Icon(Icons.lock_outline, size: 18),
                  ),
                  child: const Text(DojoConfig.lockedSoftwareHouseId),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _reseller,
                decoration: InputDecoration(
                  // The same value, under the name each acquirer prints on it.
                  labelText: connect ? 'Installer id' : 'Reseller id',
                  helperText: connect
                      ? null
                      : 'Optional. Left blank, the software house id is sent '
                            'in its place.',
                  helperMaxLines: 2,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _terminal,
                decoration: InputDecoration(
                  labelText: connect
                      ? 'Card machine TID'
                      : 'Card machine (blank = none)',
                  border: const OutlineInputBorder(),
                  helperText: _terminal.text.isEmpty
                      ? (connect
                            ? 'Required: Connect has no other way to take a card.'
                            : 'No machine: every card is keyed instead.')
                      : null,
                  suffixIcon: _terminal.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: tr('Use no card machine'),
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(_terminal.clear),
                        ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _loadingTerminals ? null : _findTerminals,
                    icon: _loadingTerminals
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search, size: 18),
                    label: const Text('Find card machines'),
                  ),
                ],
              ),
              if (_terminalError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _terminalError!,
                    style: const TextStyle(fontSize: 12, color: Pos.red),
                  ),
                ),
              if (_terminals != null) ...[
                const SizedBox(height: 8),
                if (_terminals!.isEmpty)
                  Text(
                    'No card machines online on this account. A PDQ has to be '
                    'powered up and paired before it appears here.',
                    style: TextStyle(fontSize: 12, color: hint),
                  )
                else
                  // Tap to select — the id goes in the field, so what is saved
                  // is still just the id.
                  for (final t in _terminals!)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(
                        _terminal.text.trim() == t.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: _terminal.text.trim() == t.id ? Pos.brand : hint,
                      ),
                      onTap: () => setState(() => _terminal.text = t.id),
                      title: Text(t.label),
                      subtitle: Text(
                        '${t.status} · ${t.id}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
              ],

              const Divider(height: 30),
              Text(
                'How long the payment result stays on screen',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: hint,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<int>(
                segments: [
                  for (final n in DojoConfig.resultSecondsChoices)
                    ButtonSegment(
                      value: n,
                      icon: const Icon(Icons.timer_outlined, size: 17),
                      label: Text('$n seconds'),
                    ),
                ],
                selected: {_resultSeconds},
                onSelectionChanged: (v) =>
                    setState(() => _resultSeconds = v.first),
              ),
              const SizedBox(height: 6),
              Text(
                'Approved, declined, cancelled or busy: the result stays up '
                'this long, and the clerk can close it sooner. A payment the '
                'machine did not confirm waits until someone checks it.',
                style: TextStyle(fontSize: 12, color: hint),
              ),

              // ---- Google Pay -------------------------------------------
              // Shown on Android in both environments, so the details stay put
              // when the till is switched between sandbox and live rather than
              // appearing to have been lost.
              if (Platform.isAndroid) ...[
                const Divider(height: 30),
                Text(
                  connect
                      // Worth saying plainly: on a Connect account a phone is
                      // just a contactless card at the PDQ, so the wallet needs
                      // no set-up — but the fields stay visible and saved for
                      // whichever environment does use the drop-in.
                      ? 'Google Pay. A Connect card machine accepts a phone as '
                            'an ordinary contactless tap, so nothing here is '
                            'required for it. These details are kept for the '
                            'in-app card screen, which is what renders a Google '
                            'Pay button.'
                      : 'Google Pay. Shown in the card-entry screen once these '
                            'are filled in, and hidden while they are blank. '
                            'The merchant id comes from the Google Pay & Wallet '
                            'Console; the gateway id is how Dojo knows this '
                            'venue.',
                  style: TextStyle(fontSize: 12, color: hint),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _walletName,
                  decoration: InputDecoration(
                    labelText: tr('Merchant name (shown to the customer)'),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _walletMerchant,
                  decoration: InputDecoration(
                    labelText: tr('Google Pay merchant id'),
                    helperText: tr('Only required once live'),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _walletGateway,
                  decoration: InputDecoration(
                    labelText: tr('Dojo gateway merchant id'),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Text(
                  !_asConfig.walletEnabled
                      ? 'Google Pay is off until the merchant name and gateway '
                            'id are both set.'
                      : connect
                      ? 'Saved. On this card machine a phone is taken as a '
                            'contactless card either way.'
                      : _sandbox
                      ? 'Google Pay will appear, in Google\'s TEST environment '
                            '— no real card is charged.'
                      : 'Google Pay will appear and charge live cards.',
                  style: TextStyle(
                    fontSize: 12,
                    color: _asConfig.walletEnabled ? Pos.green : hint,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_checkMessage != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(
                  _checkOk ? Icons.check_circle : Icons.warning_amber_rounded,
                  color: _checkOk ? Pos.green : Pos.red,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _checkMessage!,
                    style: TextStyle(
                      color: _checkOk ? Pos.green : Pos.red,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        TextButton(
          onPressed: _checking ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _checking ? null : _save,
          icon: _checking
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.verified_user_outlined, size: 18),
          label: Text(_checking ? 'Checking with Dojo…' : 'Check and save'),
        ),
      ],
    );
  }
}

/// The idle-screen background for *this* terminal.
///
/// A per-terminal override of what the back office set, because it is a
/// per-terminal decision: a venue with a screen in the window and one behind the
/// bar may well not want the same picture on both.
///
/// The path is stored, not a copy of the file. If the operator later replaces the
/// image at that path the till follows, which is what someone swapping a seasonal
/// picture actually wants — and it means the till is not quietly accumulating
/// duplicates of every background ever chosen.
class _IdleImageCard extends ConsumerWidget {
  const _IdleImageCard();

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    // Named the same way the back office names its uploads, so a manager who has
    // seen one recognises the other.
    const images = XTypeGroup(
      label: 'Images',
      extensions: <String>['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
    );

    try {
      final file = await openFile(acceptedTypeGroups: const [images]);
      if (file == null) return;
      await ref.read(idleImageOverrideProvider.notifier).set(file.path);
      if (context.mounted) {
        PosMessenger.success(context, 'This terminal will use that picture.');
      }
    } catch (e) {
      // A file dialog that cannot open is not worth crashing a till over.
      if (context.mounted) {
        PosMessenger.error(context, 'Could not open the file browser.\n\n$e');
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final override = ref.watch(idleImageOverrideProvider).value;
    final settings = ref.watch(tillSettingsProvider);
    final hasOverride = override != null && override.isNotEmpty;
    final missing = hasOverride && !File(override).existsSync();

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const Icon(Icons.image_outlined, color: Pos.brandDeep),
            title: Text(
              hasOverride ? 'Chosen on this terminal' : 'From the back office',
            ),
            subtitle: Text(
              switch ((hasOverride, missing, settings.idleImageUrl)) {
                // Chosen here, but the file has since moved. Said plainly: the
                // till is showing the back office's picture, not this one.
                (true, true, _) =>
                  'That file is no longer there, so the back office picture is '
                      'being shown instead.\n$override',
                // Non-null whenever hasOverride is true — that is what it tests.
                (true, false, _) => 'Chosen on this terminal.',
                (false, _, _?) => 'Set for the whole venue in the back office.',
                (false, _, null) =>
                  'No picture set, so the till shows the built-in Vesopa screen.',
              },
              style: const TextStyle(fontSize: 12.5),
            ),
            isThreeLine: hasOverride && missing,
          ),
          // The picture itself, not its path (the owner, 2026-10-30).
          if ((hasOverride && !missing) || settings.idleImageUrl != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: hasOverride && !missing
                      ? Image.file(File(override), fit: BoxFit.cover)
                      : Image.network(
                          _absolute(ref.read(apiBaseProvider), settings.idleImageUrl!),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const ColoredBox(
                            color: Color(0x14000000),
                            child: Center(child: Icon(Icons.broken_image_outlined)),
                          ),
                        ),
                ),
              ),
            ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => _choose(context, ref),
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: Text(
                    hasOverride ? 'Choose another picture' : 'Choose a picture',
                  ),
                ),
                if (hasOverride)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await ref
                          .read(idleImageOverrideProvider.notifier)
                          .set(null);
                      if (context.mounted) {
                        PosMessenger.info(
                          context,
                          'Back to the back office picture.',
                        );
                      }
                    },
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Use the venue picture'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A picture's address as the back office sends it, made whole.
String _absolute(String base, String url) => url.startsWith('http') ? url : '$base${url.startsWith('/') ? '' : '/'}$url';

/// The lettering this venue's tills wear, changed from the counter.
///
/// Venue-wide, not per terminal, and that is worth being clear about because
/// every other card on this page under "This terminal" is not. It is on this
/// page anyway for a reason that only makes sense standing at a counter: the
/// question a font has to answer is "can a clerk read that across a bar at
/// half past ten", and that question cannot be answered from an office. A
/// manager who has to walk to a desk, change it, and walk back to look will
/// pick a font once and never revisit it.
///
/// So the picker writes straight through to the back office on a terminal
/// token, and every till in the venue is told. See `PUT /api/till/font`.
class _FontsCard extends ConsumerStatefulWidget {
  const _FontsCard();

  @override
  ConsumerState<_FontsCard> createState() => _FontsCardState();
}

class _FontsCardState extends ConsumerState<_FontsCard> {
  bool _busy = false;

  /// Send a font file from this terminal's disk to the back office.
  ///
  /// Uploaded rather than installed locally, and that is the whole design: a
  /// font installed on one till is a venue lettered two ways. It goes to the
  /// office, the office tells every terminal, and each one downloads it — so
  /// the till it was uploaded from gets it back the same way the others do,
  /// through the ordinary path, rather than through a special case that only
  /// this terminal exercises.
  Future<void> _upload() async {
    const fonts = XTypeGroup(
      label: 'Fonts',
      extensions: <String>['ttf', 'otf'],
    );

    final XFile? file;
    try {
      file = await openFile(acceptedTypeGroups: const [fonts]);
    } catch (e) {
      if (mounted) {
        PosMessenger.error(context, 'Could not open the file browser.\n\n$e');
      }
      return;
    }
    if (file == null || !mounted) return;

    final token = ref.read(sessionProvider).terminalToken;
    if (token == null) {
      PosMessenger.error(
        context,
        'This terminal is not commissioned, so it cannot add a font.',
      );
      return;
    }

    final asked = await _askAboutFile(file.name);
    if (asked == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref
          .read(fontsRepositoryProvider)
          .upload(
            terminalToken: token,
            file: File(file.path),
            family: asked.family,
            weight: asked.weight,
          );
      // Not a local refresh: the office pushes to every till including this
      // one, and letting that arrive the ordinary way is what proves it works.
      ref.invalidate(fontsProvider);
      if (mounted) {
        PosMessenger.success(
          context,
          '${asked.family} is now available on every till in this venue.',
        );
      }
    } catch (e) {
      if (mounted) {
        // The server's own words. It is the only thing that can say "a .woff2
        // works in a browser but not on a till".
        PosMessenger.error(context, '$e'.replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// What to call it, and which weight this file is.
  ///
  /// Asked rather than guessed. A foundry ships `BrandSans-Bd_v2_FINAL.ttf`,
  /// and deciding that "Bd" means bold is the kind of cleverness that letters
  /// half a venue's screen in the wrong weight. The filename seeds the box; the
  /// person confirms it.
  Future<({String family, int weight})?> _askAboutFile(String fileName) {
    final stem = fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
    final name = TextEditingController(
      text: stem
          .replaceAll(RegExp(r'[-_]+'), ' ')
          .replaceAll(
            RegExp(
              r'\b(regular|bold|black|light|medium|italic|final|v\d+)\b',
              caseSensitive: false,
            ),
            '',
          )
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim(),
    );
    var weight = RegExp(
      r'bold|black|heavy|semibold',
      caseSensitive: false,
    ).hasMatch(stem)
        ? 700
        : 400;

    return showDialog<({String family, int weight})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Add a font'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: tr('What to call it'),
                  helperText: tr('How it will read in the back office'),
                ),
              ),
              const SizedBox(height: 16),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 400, label: Text('Regular')),
                  ButtonSegment(value: 700, label: Text('Bold')),
                ],
                selected: {weight},
                onSelectionChanged: (s) => setLocal(() => weight = s.first),
              ),
              const SizedBox(height: 12),
              Text(
                'Upload the regular and the bold separately, under the same '
                'name — the till uses both.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).hintColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Uploading a font is you saying this venue holds a licence to '
                'install it on its tills.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).hintColor,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final family = name.text.trim();
                if (family.isEmpty) return;
                Navigator.pop(context, (family: family, weight: weight));
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _choose(String? slug) async {
    final token = ref.read(sessionProvider).terminalToken;
    if (token == null) {
      PosMessenger.error(
        context,
        'This terminal is not commissioned, so it cannot change the font.',
      );
      return;
    }

    setState(() => _busy = true);
    try {
      await ref
          .read(fontsRepositoryProvider)
          .setVenueFont(terminalToken: token, slug: slug);
      ref.invalidate(tillSettingsRefreshProvider);
      if (mounted) PosMessenger.success(context, 'Every till will use it.');
    } catch (e) {
      if (mounted) {
        PosMessenger.error(
          context,
          'That font could not be set. The till is still lettered as it was.'
          '\n\n${'$e'.replaceFirst('Exception: ', '')}',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(fontsProvider);
    final chosen = ref.watch(tillSettingsProvider).fontFamily;

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          switch (library) {
            AsyncData(value: final fonts) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.text_fields,
                    color: Pos.brandDeep,
                  ),
                  title: const Text('Lettering'),
                  subtitle: Text(
                    switch (chosen) {
                      null => 'Every till in this venue is lettered in the '
                          'app’s own typeface.',
                      final slug when fonts.familyFor(slug) == null =>
                        // Chosen, but not usable here. Said plainly rather than
                        // shown as "none": a manager looking at a till that is
                        // not wearing the font they picked needs to know it is
                        // this terminal and not their choice.
                        'This venue is set to '
                            '“${fonts.bySlug(slug)?.family ?? slug}”, '
                            'which this terminal has not downloaded yet. It '
                            'will appear once the till can reach the office.',
                      final slug =>
                        'Every till in this venue is lettered in '
                            '“${fonts.bySlug(slug)?.family ?? slug}”.',
                    },
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  isThreeLine: chosen != null,
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: DropdownButtonFormField<String>(
                    initialValue: fonts.bySlug(chosen) == null ? '' : chosen,
                    decoration: InputDecoration(
                      labelText: tr('Font'),
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('The app’s own lettering'),
                      ),
                      for (final font in fonts.fonts)
                        DropdownMenuItem(
                          value: font.slug,
                          child: Text(
                            font.family,
                            // In its own face where the till has it, and
                            // plainly where it does not — which is most of
                            // them, because a till downloads the fonts it is
                            // using and not the eighteen it is offered.
                            //
                            // Choosing is the preview: the choice reaches the
                            // office, comes back as a push, and the till
                            // re-letters itself a second later in the real
                            // thing. Which is a better answer than a dropdown
                            // anyway — a font is chosen by whether a clerk can
                            // read a key across a bar, not by whether the name
                            // looks nice in a list.
                            style: TextStyle(
                              fontFamily: fonts.familyFor(font.slug),
                              fontSize: 16,
                            ),
                          ),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) =>
                              _choose(value == null || value.isEmpty ? null : value),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    'Pick one and the till letters itself in it a moment later, '
                    'once it has fetched the font. Every other till in the '
                    'venue follows.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).hintColor,
                    ),
                  ),
                ),
              ],
            ),
            AsyncError() => const ListTile(
              leading: Icon(Icons.text_fields, color: Pos.brandDeep),
              title: Text('Lettering'),
              subtitle: Text(
                'The font list could not be read. The till letters everything '
                'in its own typeface until it can.',
                style: TextStyle(fontSize: 12.5),
              ),
              isThreeLine: true,
            ),
            _ => const ListTile(
              leading: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              title: Text('Lettering'),
              subtitle: Text('Reading the font list…'),
            ),
          },
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _upload,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Add a font from this terminal'),
                ),
                OutlinedButton.icon(
                  // The manual way out of the one failure this feature has:
                  // the till was offline when the venue picked a font, so the
                  // file never arrived. Nothing is broken and nothing says so —
                  // the keys are simply lettered plainly — so there has to be
                  // something to press.
                  onPressed: _busy
                      ? null
                      : () {
                          ref.invalidate(fontsProvider);
                          PosMessenger.info(
                            context,
                            'Fetching anything this terminal is missing…',
                          );
                        },
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Check for fonts'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Which of the venue's terminals this is: what the X and Z are headed with.
class _TerminalNumberRow extends ConsumerWidget {
  const _TerminalNumberRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final number = ref.watch(terminalNumberProvider).value;
    return _Row(
      icon: Icons.tag,
      label: 'Terminal number',
      value: number == null ? 'Not chosen yet' : ref.watch(terminalTitleProvider),
      trailing: TextButton(
        onPressed: () => showTerminalPicker(context, ref),
        child: Text(number == null ? 'Choose' : 'Change'),
      ),
    );
  }
}

/// The terminal's own name, shown and edited.
class _TerminalNameRow extends ConsumerWidget {
  const _TerminalNameRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(terminalNameProvider);
    return _Row(
      icon: Icons.point_of_sale,
      label: 'This till is called',
      value: name,
      trailing: TextButton(
        onPressed: () => _rename(context, ref, name),
        child: const Text('Rename'),
      ),
    );
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final controller = TextEditingController(text: current);
    final typed = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('What is this till called?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Staff see this name when a bill is open on another terminal, '
              'and a manager sees it against the shifts clocked in here. '
              '"Bar", "Door", "Kitchen pass".',
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: 40,
              decoration: InputDecoration(labelText: tr('Name')),
              onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (typed == null) return;
    // One name, one till: a table is held by name, so two tills with the same
    // name would each take the other's tables for its own.
    final wanted = typed.trim().toLowerCase();
    final taken = wanted.isNotEmpty &&
        LanService.instance.otherTills.any((p) => p.name.trim().toLowerCase() == wanted);
    if (taken) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Another till here is already called "${typed.trim()}". Choose a different name.')),
      );
      return;
    }
    await ref.read(terminalIdentityProvider.notifier).set(typed);
  }
}

/// This till's Windows notification switches: all of them, then each kind.
/// Stored on this machine (data/notifications.dart, WindowsNotifyPrefs).
class _WindowsNotificationsCard extends ConsumerWidget {
  const _WindowsNotificationsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(windowsNotifyPrefsProvider);
    final store = ref.read(windowsNotifyPrefsProvider.notifier);
    const small = TextStyle(fontSize: 12.5);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(prefs.enabled
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_off_outlined),
              title: const Text('Windows notifications'),
              subtitle: const Text('Shown by Windows, even with the till behind another window', style: small),
              value: prefs.enabled,
              onChanged: (on) => unawaited(store.set(enabled: on)),
            ),
            if (prefs.enabled) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.room_service_outlined),
                title: const Text('New orders'),
                subtitle: const Text('From a table\'s QR code, Vesopa Go or a kiosk', style: small),
                value: prefs.orders,
                onChanged: (on) => unawaited(store.set(orders: on)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.undo),
                title: const Text('Refunds and voids'),
                subtitle: const Text('Money out, rung on another till', style: small),
                value: prefs.refunds,
                onChanged: (on) => unawaited(store.set(refunds: on)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.payments_outlined),
                title: const Text('Sales'),
                subtitle: const Text('Money in on another till, "£4.05 in". At most one a minute, silent', style: small),
                value: prefs.sales,
                onChanged: (on) => unawaited(store.set(sales: on)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.info});
  final String text;

  /// The longer explanation, behind an info key rather than on the page.
  final String? info;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: info == null ? 10 : 2),
    child: Row(children: [
      Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
          color: Theme.of(context).hintColor,
        ),
      ),
      if (info != null)
        IconButton(
          tooltip: tr('About $text'),
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          icon: Icon(Icons.info_outline, color: Theme.of(context).hintColor),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(text),
              content: Text(info!),
              actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
            ),
          ),
        ),
    ]),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.value,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: Pos.brandDeep),
      title: Text(label),
      subtitle: Text(value, style: const TextStyle(fontSize: 12.5)),
      trailing: trailing,
    );
  }
}

/// The Local network panel on its own, for its layout test.
@visibleForTesting
Widget localNetworkCardForTest() => const _LocalNetworkCard();
