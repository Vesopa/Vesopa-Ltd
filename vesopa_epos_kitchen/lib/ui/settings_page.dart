import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import '../l10n/tr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'licence_panel.dart';
import '../data/providers.dart';
import '../data/screen_profile.dart';
import 'branding_page.dart';
import 'quit.dart';
import 'theme.dart';
import 'theme_controller.dart';
import 'hardware_page.dart';

/// What *this* machine is, as against what the venue has set up.
///
/// The split is the point of this screen and is stated on it: which board this
/// panel draws, and whether it makes a noise, are facts about where it is
/// standing. Everything else — which stations a board watches, when a ticket
/// turns amber, how long recall lasts — belongs to the venue and is set in the
/// back office, so that "the grill screen" means one thing in the building
/// rather than one thing per panel.
///
/// It is shown read-only here rather than hidden, because the person standing
/// in front of a board that is behaving oddly needs to be able to see why
/// without ringing anybody.
Future<void> showKitchenSettings(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const Dialog(child: _SettingsSheet()),
);

class _SettingsSheet extends ConsumerWidget {
  const _SettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skin = Kds.of(context);
    final session = ref.watch(kitchenSessionProvider).value;
    final board = ref.watch(ticketBoardProvider);
    if (session == null) return const SizedBox.shrink();

    final notifier = ref.read(kitchenSessionProvider.notifier);
    final current = session.screen;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppBar(
            title: Text(tr('This screen')),
            automaticallyImplyLeading: false,
            actions: [
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Flexible(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
              children: [
                // First in Settings, as in Vesopa Go (owner, 2026-12-22).
                _SectionTitle(languageHeading),
                const SizedBox(height: 6),
                const LanguageChoice(),
                const Divider(height: 30),
                _SectionTitle(tr('Which board is this?')),
                Text(
                  tr('Set once, when the screen is put on the wall. It decides which stations’ orders appear here — and nothing else on this panel changes it.'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: skin.inkMuted),
                ),
                const SizedBox(height: 10),

                // The built-in profile has no row in the database, so its
                // negative id stands in for "unset" — which is why the tile
                // reports `null` rather than its own id when chosen.
                RadioGroup<int>(
                  groupValue: current.id,
                  onChanged: (id) =>
                      notifier.chooseScreen(id == null || id < 0 ? null : id),
                  child: Column(
                    children: [
                      for (final profile in session.choices)
                        RadioListTile<int>(
                          value: profile.id,
                          title: Text(tr(profile.name)),
                          subtitle: Text(_describe(profile, session.labelFor)),
                        ),
                    ],
                  ),
                ),

                if (session.screens.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      tr('This venue has not set up any named screens yet. Add them in the back office under Kitchen screens — until then this panel shows every station, which is right for a kitchen with one screen.'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),

                const Divider(height: 30),
                _SectionTitle(tr('Licence')),
                // The same panel as the till, the display and the kiosk, so the
                // wording is identical whichever machine somebody is at.
                LicencePanel(
                  state: ref.watch(kitchenLicenceProvider).value,
                  onRefresh: () => ref.invalidate(kitchenLicenceProvider),
                ),
                const SizedBox(height: 18),
                _SectionTitle(tr('On this machine')),
                SwitchListTile(
                  value: session.sound,
                  onChanged: (on) => notifier.setSound(on),
                  title: Text(tr('Sound a chime for new orders')),
                  subtitle: Text(
                    session.soundOverride == null
                        ? tr('Following the “{0}” setting from the back office.', [tr(current.name)])
                        : tr('Set on this machine, overriding the back office.'),
                  ),
                  contentPadding: EdgeInsets.zero,
                ),
                if (session.soundOverride != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => notifier.setSound(null),
                      child: Text(tr('Follow the back office again')),
                    ),
                  ),

                // Separate from the chime, because they answer different
                // questions. The chime is heard across the room; a toast is
                // for the times the board is not the window on top — somebody
                // doing paperwork, or a second monitor.
                SwitchListTile(
                  value: session.notify,
                  onChanged: (on) {
                    notifier.setNotify(on);
                    ref.read(notificationsProvider).local = ref
                        .read(notificationsProvider)
                        .local
                        .copyWith(enabled: on);
                  },
                  title: Text(tr('Show Windows notifications')),
                  subtitle: Text(
                    tr('A pop-up from Windows when an order arrives, so it is seen even when this board is behind another window. Which kinds are allowed is set in the back office, under Settings — this machine can only turn them off.'),
                  ),
                  contentPadding: EdgeInsets.zero,
                ),

                const SizedBox(height: 14),
                // On this machine and not in the back office, deliberately: two
                // screens in one venue can be in two different rooms, and the
                // one in the dim service corridor wants a different answer from
                // the one over the bright pass.
                Text(
                  tr('Board colours'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                const _ThemeChoice(),
                const SizedBox(height: 4),
                Text(
                  tr('Day is right for a bright kitchen. Night is for a dim pass or a late shift — a wall panel at full white in a dark room is a light fitting. The status colours do not change.'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: skin.inkMuted),
                ),

                const Divider(height: 30),
                _SectionTitle(tr('Set in the back office')),
                Text(
                  tr('These belong to the venue, so every screen agrees. Change them under Kitchen screens.'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: skin.inkMuted),
                ),
                const SizedBox(height: 8),
                _Fact(tr('Stations'), _describe(current, session.labelFor)),
                _Fact(tr('Turns amber after'), _minutes(current.warn)),
                _Fact(tr('Turns red after'), _minutes(current.late)),
                _Fact(
                  tr('Orders stay recallable for'),
                  _minutes(current.recallWindow),
                ),
                _Fact(
                  tr('Columns'),
                  current.columns == 0
                      ? tr('As many as fit')
                      : '${current.columns}',
                ),

                const Divider(height: 30),
                _SectionTitle(tr('Connection')),
                _Fact(
                  tr('Back office'),
                  board.online ? tr('Connected') : tr('Not reachable'),
                ),
                _Fact(
                  tr('Board last updated'),
                  board.lastUpdated == null
                      ? tr('Never')
                      : _ago(DateTime.now().difference(board.lastUpdated!)),
                ),
                if (board.queuedActions > 0)
                  _Fact(
                    tr('Waiting to send'),
                    board.queuedActions == 1
                        ? tr('1 change made while offline')
                        : tr('{0} changes made while offline', [board.queuedActions]),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        ref.read(ticketBoardProvider.notifier).refresh(),
                    icon: const Icon(Icons.refresh),
                    label: Text(tr('Refresh now')),
                  ),
                ),
                const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.router_outlined),
                      title: Text(tr('Network and hardware')),
                      subtitle: Text(
                        tr('This PC\'s network, Wi-Fi hotspot, sharing, Bluetooth, USB devices and restarts.'),
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          appBar: AppBar(title: Text(tr('Network and hardware'))),
                          body: const HardwarePage(),
                        ),
                      )),
                    ),
                // ---- Branding ------------------------------------------
                //
                // Venue-wide, not this machine's — so it sits under its own
                // heading rather than in "On this machine" above, and it costs
                // the kitchen password to change. A panel on a wall in a room
                // full of people should not be able to restyle every screen on
                // the site on a stray tap.
                const Divider(height: 30),
                _SectionTitle(tr('Branding')),
                Text(
                  session.branding.isCustomised
                      ? tr('These screens carry this venue’s own branding.')
                      : tr('These screens carry the standard Vesopa Kitchen branding.'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: skin.inkMuted),
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.palette_outlined),
                  title: Text(tr('Start screen & branding')),
                  subtitle: Text(
                    tr('The name, the colours and the start screen, for every kitchen screen in this venue. Needs the kitchen password.'),
                    style: TextStyle(fontSize: 12.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showKitchenBranding(context),
                ),

                // ---- Closing the app -----------------------------------
                //
                // The window has no X and no minimise button (see
                // _lockWindowToKiosk in main.dart), for a sharper version of
                // the till's reason: a till that gets minimised stops taking
                // money and somebody notices in seconds, while a kitchen screen
                // that gets minimised keeps *looking* like a working computer
                // and the orders behind it are found when a customer asks where
                // their food is. That leaves this as the only way out, so it has
                // to be here and it has to be findable.
                if (_canQuit) ...[
                  const Divider(height: 30),
                  _SectionTitle(tr('Close this screen')),
                  Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: const Icon(
                        Icons.power_settings_new,
                        color: Kds.late,
                      ),
                      title: Text(tr('Exit application')),
                      subtitle: Text(
                        tr('Shuts the kitchen screen down completely. Orders will carry on reaching the other screens and the printers, and will be here when it is started again.'),
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _confirmExit(context),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Only desktop has a window to close. Windows is the only platform this app
  /// ships on today; the check is here so the button does not have to be
  /// remembered if that ever stops being true.
  bool get _canQuit =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// Ask before quitting.
  ///
  /// Not password-gated, unlike signing out, and the difference is worth
  /// stating: quitting is *recoverable by the person standing there* — they
  /// start the app again and the screen comes back signed in, because the
  /// token is on the machine. Signing out is not, because it throws the token
  /// away. So this asks once, plainly, and does not send anybody looking for a
  /// credential in the middle of a service.
  Future<void> _confirmExit(BuildContext context) async {
    final quit = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.power_settings_new, size: 30, color: Kds.late),
        title: Text(tr('Exit Vesopa Kitchen?')),
        content: Text(
          tr('This screen will close and stop showing orders. Nothing is lost — the orders are on the server, and they will be here when somebody starts it again.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Stay open')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(backgroundColor: Kds.late),
            child: Text(tr('Exit')),
          ),
        ],
      ),
    );

    if (quit != true) return;

    await quitNow();
  }

  static String _describe(
    ScreenProfile profile,
    String Function(String) labelFor,
  ) => profile.stations.isEmpty
      ? tr('Every station')
      : profile.stations.map(labelFor).join(', ');

  static String _minutes(Duration d) {
    if (d.inMinutes < 60) return tr('{0} minutes', [d.inMinutes]);
    if (d.inMinutes == 60) return tr('an hour');
    if (d.inMinutes % 60 == 0) return tr('{0} hours', [d.inHours]);
    return '${d.inHours}h ${d.inMinutes.remainder(60)}m';
  }

  static String _ago(Duration d) {
    if (d.inSeconds < 10) return tr('just now');
    if (d.inSeconds < 60) return tr('{0} seconds ago', [d.inSeconds]);
    if (d.inMinutes < 60) return tr('{0} minutes ago', [d.inMinutes]);
    return tr('{0} hours ago', [d.inHours]);
  }
}

/// Day, Night, or whatever the panel itself is set to.
class _ThemeChoice extends ConsumerWidget {
  const _ThemeChoice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(kdsThemeProvider).value ?? ThemeMode.light;
    return SegmentedButton<ThemeMode>(
      segments: [
        ButtonSegment(
          value: ThemeMode.light,
          icon: Icon(Icons.light_mode),
          label: Text(tr('Day')),
        ),
        ButtonSegment(
          value: ThemeMode.dark,
          icon: Icon(Icons.dark_mode),
          label: Text(tr('Night')),
        ),
        ButtonSegment(
          value: ThemeMode.system,
          icon: Icon(Icons.brightness_auto),
          label: Text(tr('Auto')),
        ),
      ],
      selected: {mode},
      showSelectedIcon: false,
      onSelectionChanged: (chosen) =>
          ref.read(kdsThemeProvider.notifier).set(chosen.first),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final skin = Kds.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 220,
            child: Text(label, style: TextStyle(color: skin.inkMuted)),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
