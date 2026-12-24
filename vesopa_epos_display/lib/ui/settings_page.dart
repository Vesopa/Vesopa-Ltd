/// Setting the screen up.
///
/// Reached from a deliberately faint cog in the corner of the display. This is
/// the only screen in the application anybody types into, and it is used once,
/// on the day the display is mounted — so it says what each setting does rather
/// than assuming somebody will find out.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import '../l10n/tr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/vesopa_setup.dart';
import 'licence_panel.dart';
import '../data/adverts.dart';
import '../data/control.dart';
import '../data/pairing.dart';
import '../data/screens.dart';
import '../data/settings.dart';
import 'big_screen_settings.dart';
import 'settings_controls.dart';
import 'quit.dart';
import 'theme.dart';
import 'hardware_page.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _name = TextEditingController();
  final _thanks = TextEditingController();
  int _idle = 45;
  int _thanksFor = 20;
  int _dwell = 12;
  bool _prices = true;
  bool _notifications = false;
  bool _loaded = false;

  /// The advert folder as a value rather than as typed text: it is chosen from
  /// a picker now, so there is nothing to edit and nothing to mistype.
  String _advertFolder = '';
  String _saleAdvertFolder = '';
  bool _saleSameFolder = true;
  bool _fillPictures = true;
  bool _fillVideos = true;
  int _volume = 0;
  int _statusHide = 10;

  String _screenKey = '';
  bool _fullScreen = true;

  /// The monitors attached, re-read whenever this page is opened. A screen
  /// plugged in after the display was set up should appear without restarting
  /// anything — on install day the cable goes in while the software is running
  /// at least as often as before.
  List<Screen> _screens = const [];
  bool _screensRead = false;

  @override
  void initState() {
    super.initState();
    unawaited(_readScreens());
  }

  /// Whether the till is setting this screen up.
  ///
  /// When it is, the sections below are hidden rather than shown disabled. A
  /// greyed-out slider still invites somebody to try to move it; a sentence
  /// saying where the setting actually lives does not.
  ///
  /// Read from the pairing, because that is now the only way this screen knows
  /// where the till writes.
  bool get _tillOwnsSettings => isControlledByTill(
    ref.read(pairingProvider).value?.basketPath ?? '',
  );

  Future<void> _readScreens() async {
    final screens = await listScreens();
    if (!mounted) return;
    setState(() {
      _screens = screens;
      _screensRead = true;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _thanks.dispose();
    super.dispose();
  }

  void _fill(DisplaySettings settings) {
    if (_loaded) return;
    _loaded = true;
    _advertFolder = settings.advertFolder;
    _saleAdvertFolder = settings.saleAdvertFolder;
    _saleSameFolder = settings.saleAdvertsSameFolder;
    _fillPictures = settings.fillScreen;
    _fillVideos = settings.fillScreenVideo;
    _volume = settings.advertVolume;
    _statusHide = settings.statusHideSeconds;
    unawaited(
      ref.read(pairingProvider.notifier).name().then((name) {
        if (mounted && _name.text.isEmpty) _name.text = name;
      }),
    );
    _thanks.text = settings.thankYou;
    _idle = settings.idleSeconds;
    _thanksFor = settings.thankYouSeconds;
    _dwell = settings.dwellSeconds;
    _prices = settings.showPrices;
    _notifications = settings.notifications;
    _screenKey = settings.screenKey;
    _fullScreen = settings.fullScreen;
  }

  /// Move the window as soon as the choice is made, rather than on Save.
  ///
  /// This is the only setting on this page whose effect cannot be described in
  /// a sentence — "Screen 2" means nothing until the manager sees the window
  /// land on the monitor facing the customer. Applying it immediately turns the
  /// list into the identify button it would otherwise need.
  Future<void> _applyScreen() async {
    await placeWindow(screenKey: _screenKey, fullScreen: _fullScreen);
  }

  /// Disconnect, behind a confirmation.
  ///
  /// One tap from a working screen to a blank one is too short a drop, and this
  /// button sits on the page a manager opens to change the advert folder. The
  /// dialog also says how to undo it, because the way back is on the *other*
  /// machine and is not obvious from here.
  Future<void> _confirmDisconnect() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Disconnect from the till?')),
        content: Text(
          tr('This screen will stop showing bills and go back to asking to be connected. To put it back, press Connect on the till.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Keep it connected')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Disconnect')),
          ),
        ],
      ),
    );
    if (yes ?? false) await ref.read(pairingProvider.notifier).forget();
  }

  Future<void> _save() async {
    await ref.read(pairingProvider.notifier).rename(_name.text);
    final current = ref.read(displaySettingsProvider).value ?? const DisplaySettings();
    await ref.read(displaySettingsProvider.notifier).save(
      current.copyWith(
        advertFolder: _advertFolder.trim(),
        saleAdvertFolder: _saleAdvertFolder.trim(),
        saleAdvertsSameFolder: _saleSameFolder,
        fillScreen: _fillPictures,
        fillScreenVideo: _fillVideos,
        advertVolume: _volume,
        statusHideSeconds: _statusHide,
        idleSeconds: _idle,
        thankYouSeconds: _thanksFor,
        dwellSeconds: _dwell,
        showPrices: _prices,
        notifications: _notifications,
        screenKey: _screenKey,
        fullScreen: _fullScreen,
        thankYou: _thanks.text.trim().isEmpty ? 'Thank you' : _thanks.text.trim(),
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  /// Which till this screen is connected to, and whether it is talking.
  ///
  /// No path is offered as something to change, because there is no longer
  /// anything a person could usefully put in its place — see
  /// `data/pairing.dart`. The path is still *shown*, because a support call
  /// goes faster when the person on the phone can read out what the screen
  /// thinks it is following.
  String _pairingState(PairingState pairing) {
    switch (pairing.stage) {
      case PairingStage.unavailable:
        return 'This screen cannot reach the folder it shares with the till, '
            'so it cannot be connected on this machine.';

      case PairingStage.tillMissing:
        return tr('Vesopa EPOS is not installed on this PC.\n\nThis screen shows the bill from a till running on the same computer. Install Vesopa EPOS here and start it, and this screen will find it.');

      case PairingStage.tillIdle:
        return tr('Vesopa EPOS is installed on this PC and is not running.\n\nStart it, and this screen will offer a code to connect the two.');

      case PairingStage.tillSignedOut:
        return tr('{0} is running, but nobody is signed in.\n\nA customer display belongs to a venue, so the till has to be signed in before it can connect one.', [pairing.till?.terminalName ?? 'The till']);

      case PairingStage.waiting:
        return tr('Not connected to a till.\n\nOn Vesopa EPOS, open Settings and choose Customer display. This screen is waiting there under code {0} — check the code matches and press Connect.\n\nThe till has to be signed in before it can connect anything.', [pairing.identity.code]);

      case PairingStage.paired:
        // Connected means connected, and that is the whole of what this says.
        //
        // It used to print the basket file's path and how long ago the till
        // had written it. Neither was something anybody could act on. The path
        // is the till's business and this screen no longer works it out for
        // itself; and "last written 34 minutes ago" reads as a fault when it is
        // an ordinary quiet afternoon — the till writes the basket only when
        // the bill changes, so a counter between customers writes nothing.
        //
        // Whether the till is *there* is a different question with a different
        // answer: the presence file, rewritten every few seconds, which is what
        // this reports instead.
        final connected = tr('Connected to {0}{1}.', [pairing.pairing!.terminalName, pairing.pairing!.venueName.isEmpty ? '' : ' at '
                '${pairing.pairing!.venueName}']);

        return (pairing.till?.isRunning ?? false)
            ? tr('{0}\n\nThe till is running.', [connected])
            : tr('{0}\n\nThe till is not running at the moment. This screen stays connected and picks the bill up again as soon as it starts.', [connected]);
    }
  }

  /// How many adverts the chosen folder actually has.
  String _advertState() {
    final path = _advertFolder.trim();
    if (path.isEmpty) {
      return tr('No folder chosen, so the screen will show the Vesopa card instead of adverts.');
    }
    final folder = Directory(path);
    if (!folder.existsSync()) return tr('That folder does not exist.');
    final found = advertsIn(folder);
    if (found.isEmpty) {
      return tr('That folder has no pictures or clips in it. PNG, JPG, GIF, WEBP, MP4 and MOV are played; anything else is ignored.');
    }
    final videos = found.where((a) => a.kind == AdvertKind.video).length;
    return tr('{0} advert{1} found{2}. They play in file-name order, so name them 01, 02, 03 to set the order.', [found.length, found.length == 1 ? '' : 's', videos > 0 ? ', $videos of them video' : '']);
  }

  /// The same count, for the folder that plays beside a bill.
  String _saleAdvertState() {
    final path = _saleAdvertFolder.trim();
    if (path.isEmpty) {
      return tr('No folder chosen, so the adverts above play beside the bill too.');
    }
    final found = advertsIn(Directory(path));
    if (found.isEmpty) {
      return tr('Nothing here this screen can draw yet.');
    }
    final videos = found.where((a) => a.kind == AdvertKind.video).length;
    return tr('{0} advert{1} found{2}.', [found.length, found.length == 1 ? '' : 's', videos == 0 ? '' : ', $videos of them video']);
  }


  /// Ask before quitting.
  ///
  /// The window has no close button, so this is the only way to stop the
  /// application — which also means a mis-tap here is the difference between a
  /// customer display and a black screen nobody notices until somebody
  /// complains. The till asks the same question in the same place.
  Future<void> _confirmExit() async {
    final quit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(
          Icons.power_settings_new,
          size: 30,
          color: Color(0xFFE0575B),
        ),
        title: Text(tr('Exit Vesopa Customer Display?')),
        content: Text(
          tr('The customer will see whatever is behind this window until it is started again. The till is not affected.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Keep it running')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFE0575B),
            ),
            child: Text(tr('Exit')),
          ),
        ],
      ),
    );

    if (quit != true) return;

    await quitNow();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(displaySettingsProvider).value;
    final pairing = ref.watch(pairingProvider).value;
    if (settings == null || pairing == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    _fill(settings);

    return Scaffold(
      // Pinned, never scrolled. Somebody who has just set the advert folder at
      // the bottom of a long page should not have to flick all the way back up
      // to leave — and on a display there is no keyboard to press Escape on and
      // often no title bar to close from, so this bar is the only way out.
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 12,
        title: Row(
          children: [
            // Worded, not just an arrow. A bare chevron on a screen mounted on
            // a bracket is a 24-pixel target that half the people who need it
            // do not recognise as a way back.
            TextButton.icon(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back, size: 20),
              label: Text(tr('Back')),
              style: TextButton.styleFrom(foregroundColor: Brand.ink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(tr('Customer display settings'), maxLines: 1),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: FilledButton(
              // The theme's tall padding cut the word in half in this bar.
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                minimumSize: const Size(0, 40),
              ),
              onPressed: _save,
              child: Text(tr('Save')),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              // First in Settings, as in Vesopa Go (owner, 2026-12-22), and
              // here even when the till owns the other settings.
              _Section(
                title: languageHeading,
                icon: Icons.translate,
                child: const LanguageChoice(),
              ),
              // What this venue pays for, which machine holds the key and when
              // it runs out. The same panel as the till, the kitchen screen and
              // the kiosk, so the wording is identical whichever one somebody
              // is standing at when they telephone.
              _Section(
                title: tr('Licence'),
                icon: Icons.verified_outlined,
                blurb: tr('What this venue is entitled to, read from Vesopa.'),
                child: LicencePanel(
                  state: ref.watch(displayLicenceProvider).value,
                  onRefresh: () => ref.invalidate(displayLicenceProvider),
                ),
              ),
              _Section(
                title: tr('The till'),
                  icon: Icons.point_of_sale,
                blurb:
                    tr('This screen is connected to a till by pairing the two applications, not by pointing at a folder. Whoever is at the till presses Connect once, and the till tells this screen where to look — including after it is upgraded or reinstalled.'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Note(_pairingState(pairing)),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _name,
                      decoration: InputDecoration(
                        labelText: tr('What this screen is called'),
                        helperText:
                            tr('How it appears on the till and in the back office. Worth setting where a venue has two.'),
                      ),
                      onSubmitted: (value) => unawaited(
                        ref.read(pairingProvider.notifier).rename(value),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (pairing.stage == PairingStage.paired)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          icon: const Icon(Icons.link_off, size: 18),
                          label: Text(tr('Disconnect from this till')),
                          onPressed: _confirmDisconnect,
                        ),
                      ),
                  ],
                ),
              ),

              if (_tillOwnsSettings)
                _Section(
                  title: tr('Set up on the till'),
                  icon: Icons.settings_remote,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Note(
                        tr('This screen is being set up from Vesopa EPOS. Open Settings there and choose Customer display: the monitor, full screen, the adverts, the idle time and what the customer reads are all on that page, and changes appear here within a couple of seconds.'),
                      ),
                      SizedBox(height: 10),
                      _Note(
                        tr('They are not repeated here on purpose. Two places to change one setting is one place too many.'),
                      ),
                    ],
                  ),
                ),

              // A TV across a pub (2026-10-17): size, touch and tiles.
              _Section(
                title: tr('Big screen'),
                icon: Icons.tv,
                blurb:
                    tr('For a display on a TV. Choose the TV size so the bill reads from across the room, turn touch off if nobody can reach it, and add tiles if you like.'),
                child: BigScreenSettings(tillToo: _tillOwnsSettings),
              ),

              if (!_tillOwnsSettings)
                _Section(
                  title: tr('Which screen'),
                  icon: Icons.desktop_windows,
                blurb:
                    tr('The till and this display are two windows on one PC. This is the monitor the customer can see — choosing it moves the window there now, so you can check you have the right one before you save.'),
                child: _ScreenChooser(
                  screens: _screens,
                  read: _screensRead,
                  chosen: _screenKey,
                  fullScreen: _fullScreen,
                  onChosen: (key) {
                    setState(() => _screenKey = key);
                    unawaited(_applyScreen());
                  },
                  onFullScreen: (on) {
                    setState(() => _fullScreen = on);
                    unawaited(_applyScreen());
                  },
                ),
              ),

              if (!_tillOwnsSettings)
                _Section(
                  title: tr('Adverts'),
                  icon: Icons.slideshow,
                  blurb:
                      tr('A folder on this machine. Drop pictures or clips into it and they appear here — nothing needs restarting.'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FolderField(
                        label: tr('Advert folder'),
                        path: _advertFolder,
                        note: _advertState(),
                        onPicked: (path) =>
                            setState(() => _advertFolder = path),
                        onCleared: () => setState(() => _advertFolder = ''),
                      ),
                      const SizedBox(height: 20),
                      FitChoice(
                        label: tr('Pictures'),
                        fill: _fillPictures,
                        onChanged: (v) => setState(() => _fillPictures = v),
                      ),
                      const SizedBox(height: 10),
                      FitChoice(
                        label: tr('Clips'),
                        fill: _fillVideos,
                        onChanged: (v) => setState(() => _fillVideos = v),
                      ),
                      const SizedBox(height: 8),
                      _Note(
                        tr('Fill uses the whole screen and crops whatever will not fit, which is what a customer display usually wants. Fit shows the whole picture with bars around it, for artwork with words near the edge.'),
                      ),
                      const SizedBox(height: 18),
                      VolumeControl(
                        volume: _volume,
                        onChanged: (v) => setState(() => _volume = v),
                      ),
                      const SizedBox(height: 18),
                      _Slider(
                        label: tr('Each picture stays up for'),
                        value: _dwell.toDouble(),
                        min: 3,
                        max: 60,
                        suffix: '$_dwell seconds',
                        onChanged: (v) => setState(() => _dwell = v.round()),
                      ),
                      _Note(
                        tr('A clip always plays to its end, whatever this says.'),
                      ),
                    ],
                  ),
                ),

              // The second folder, and the switch that reveals it.
              //
              // A venue whose idle screen is selling the room — the Sunday
              // roast, the function suite — may want something quieter beside
              // a bill somebody is reading their prices off. Off by default,
              // because one folder is the ordinary answer and a second one
              // offered to everybody is a setting most venues would have to
              // think about and then decline.
              if (!_tillOwnsSettings)
                _Section(
                  title: tr('While a bill is on screen'),
                  icon: Icons.vertical_split,
                  blurb:
                      tr('With a sale up, the adverts share the screen with the bill. They can be the same ones, or a set of their own.'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr('Use the same adverts')),
                        subtitle: Text(
                          _saleSameFolder
                              ? tr('One folder, playing whether or not there is a sale on screen.')
                              : tr('A separate folder plays beside a bill.'),
                        ),
                        value: _saleSameFolder,
                        onChanged: (v) => setState(() => _saleSameFolder = v),
                      ),
                      if (!_saleSameFolder) ...[
                        const SizedBox(height: 14),
                        FolderField(
                          label: tr('Folder to play beside a bill'),
                          path: _saleAdvertFolder,
                          note: _saleAdvertState(),
                          onPicked: (path) =>
                              setState(() => _saleAdvertFolder = path),
                          onCleared: () =>
                              setState(() => _saleAdvertFolder = ''),
                        ),
                      ],
                    ],
                  ),
                ),

              // The panel that a tap brings up, and how long it lingers.
              _Section(
                title: tr('The status panel'),
                icon: Icons.touch_app,
                blurb:
                    tr('There is nothing over the adverts until somebody taps the screen. A tap brings up what this screen is connected to, and the way into these settings.'),
                child: HideAfterChoice(
                  seconds: _statusHide,
                  onChanged: (v) => setState(() => _statusHide = v),
                ),
              ),

              if (!_tillOwnsSettings)
                _Section(
                  title: tr('When the till goes quiet'),
                  icon: Icons.hourglass_bottom,
                blurb:
                    tr('With a bill on screen and nothing rung up for this long, the adverts take the whole screen. The bill comes straight back the moment anything is added to it.'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Slider(
                      label: tr('Go full screen after'),
                      value: _idle.toDouble(),
                      min: 0,
                      max: 300,
                      suffix: _idle == 0
                          ? 'never — keep the bill up'
                          : tr('{0} seconds', [_idle]),
                      onChanged: (v) => setState(() => _idle = v.round()),
                    ),
                    _Note(
                      tr('A till with nothing rung up on it always shows adverts full screen, whatever this is set to.'),
                    ),
                  ],
                ),
              ),

              if (!_tillOwnsSettings)
                _Section(
                  title: tr('What the customer reads'),
                  icon: Icons.receipt_long,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('Show a price against each line')),
                      subtitle: Text(
                        tr('The total is always shown. Turn this off where prices are agreed at the counter.'),
                      ),
                      value: _prices,
                      onChanged: (v) => setState(() => _prices = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        tr('Windows notification if the till goes quiet'),
                      ),
                      subtitle: Text(
                        tr('Off by default, because a pop-up over a customer’s bill is aimed at nobody. Worth turning on where this screen is in a back office or a corridor and somebody would want to know the till has stopped sending. The back office has to allow it too, under Settings.'),
                      ),
                      value: _notifications,
                      onChanged: (v) => setState(() => _notifications = v),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _thanks,
                      decoration: InputDecoration(
                        labelText: tr('Message after a sale is paid for'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Its own number rather than the idle one above, and the
                    // blurb says why: a bill nobody is adding to is a live
                    // conversation, a paid one is somebody checking their
                    // change and walking away.
                    _Slider(
                      label: tr('Keep the finished sale up for'),
                      value: _thanksFor.toDouble(),
                      min: 0,
                      max: 120,
                      suffix: _thanksFor == 0
                          ? 'until the next sale'
                          : tr('{0} seconds', [_thanksFor]),
                      onChanged: (v) => setState(() => _thanksFor = v.round()),
                    ),
                    _Note(
                      tr('Ringing anything up before then shows the new sale straight away.'),
                    ),
                  ],
                ),
              ),

              // The way out, and on a screen with no title bar it is the
              // only one. The till puts its exit in the same place and asks
              // the same question first, for the same reason: this is one tap
              // from a dark screen facing the public.
              _Section(
                title: tr('Close the display'),
                blurb:
                    tr('This window has no title bar and no close button, so this is the way out. The till carries on selling either way — the only thing that stops is the picture facing the customer.'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                    ),                    if (_fullScreen)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.fullscreen_exit,
                          color: Brand.inkSoft,
                        ),
                        title: Text(tr('Leave full screen')),
                        subtitle: Text(
                          tr('Puts the window back with its bar, without changing the setting. Escape does the same thing from the display itself.'),
                          style: TextStyle(fontSize: 12.5),
                        ),
                        onTap: () =>
                            unawaited(leaveFullScreen()),
                      ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.power_settings_new,
                        color: Color(0xFFE0575B),
                      ),
                      title: Text(tr('Exit Vesopa Customer Display')),
                      subtitle: Text(
                        tr('Shuts this screen down completely. Nothing is lost — it picks the till back up when it is started again.'),
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _confirmExit,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }
}

/// The list of monitors, and what full screen does to the chosen one.
///
/// A list of radio buttons rather than a dropdown. There are two of these in
/// almost every venue and never more than a handful, and a list shows both at
/// once with their sizes beside them — which is how somebody tells a 1920x1080
/// counter screen from the 1280x1024 one on the wall without unplugging either.
class _ScreenChooser extends StatelessWidget {
  const _ScreenChooser({
    required this.screens,
    required this.read,
    required this.chosen,
    required this.fullScreen,
    required this.onChosen,
    required this.onFullScreen,
  });

  final List<Screen> screens;

  /// Whether the enquiry has come back. Distinguishes "still looking" from
  /// "looked, and there is nothing", which are the same empty list.
  final bool read;

  final String chosen;
  final bool fullScreen;
  final ValueChanged<String> onChosen;
  final ValueChanged<bool> onFullScreen;

  @override
  Widget build(BuildContext context) {
    if (!read) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(),
      );
    }
    if (screens.isEmpty) {
      return _Note(
        tr('Windows did not report any screens, so this window cannot be moved for you. Drag it onto the customer\'s monitor and maximise it.'),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final screen in screens)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              screen.matches(chosen)
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: screen.matches(chosen) ? Brand.lime : Brand.inkSoft,
            ),
            title: Text(
              screen.label,
              style: const TextStyle(color: Brand.ink, fontSize: 14),
            ),
            onTap: () => onChosen(screen.key),
          ),

        // Offered whether or not a screen has been chosen, because the two
        // are separate questions. A single-screen machine has no screen worth
        // choosing and still wants full screen — and gating the fill on the
        // choice is exactly the bug that made this toggle do nothing there.
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Full screen')),
          subtitle: Text(
            chosen.isEmpty
                ? tr('Fills the screen this window is already on, with no title bar and nothing to drag. Press Escape to get the window back.')
                : tr('Fills the chosen screen, with no title bar and nothing to drag. Press Escape to get the window back.'),
          ),
          value: fullScreen,
          onChanged: onFullScreen,
        ),

        if (chosen.isEmpty)
          _Note(
            tr('No screen chosen, so this window fills whichever one it is already on. On a two-screen till that is the till\'s own screen until you pick the other one above.'),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.child,
    this.blurb,
    this.icon,
  });

  /// Drawn beside the heading. Sections are found by scanning down a long
  /// page, and a shape is quicker to scan for than a word.
  final IconData? icon;

  final String title;
  final String? blurb;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 22),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Brand.panelSoft,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Brand.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 20, color: Brand.lime),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Brand.ink,
                ),
              ),
            ),
          ],
        ),
        if (blurb != null) ...[
          const SizedBox(height: 6),
          Text(
            blurb!,
            style: const TextStyle(fontSize: 13, color: Brand.inkSoft),
          ),
        ],
        const SizedBox(height: 16),
        child,
      ],
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 12.5, color: Brand.inkSoft, height: 1.4),
  );
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.suffix,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String suffix;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Brand.ink)),
          Text(suffix, style: const TextStyle(color: Brand.lime)),
        ],
      ),
      Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        // Five-second steps: nobody sets a customer display to 47 seconds, and
        // a continuous slider makes landing on 45 fiddly.
        divisions: ((max - min) / 5).round(),
        onChanged: onChanged,
      ),
    ],
  );
}
