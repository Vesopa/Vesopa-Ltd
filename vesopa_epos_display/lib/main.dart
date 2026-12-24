/// Vesopa Customer Display.
///
/// The screen the customer looks at while their round is being rung up: their
/// bill on one half, the venue's adverts on the other, and the adverts across
/// the whole screen when the till has been quiet for a while.
///
/// **A separate application, on purpose.** It reads a small file the till
/// writes and has no other connection to it — no shared process, no plugin, no
/// port. A display doing video work cannot slow the till down, and a display
/// that falls over takes nothing with it: the till carries on selling and the
/// only thing anybody loses is the picture facing the customer.
///
/// It is also, in almost every venue, a second window on the *same PC* as the
/// till: one machine, two monitors, the till on one and this on the other. That
/// is why the window is put on its monitor before it is ever shown — see
/// `data/screens.dart`.
///
/// See `vesopa_epos/lib/data/customer_display.dart` for the other end of the
/// file, and `lib/data/basket_feed.dart` for how this one reads it.
library;

import 'data/startup_repair.dart';
import 'package:flutter/material.dart';

import 'touch_gate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'data/activity_log.dart';
import 'data/control.dart' show lastStrayTouch;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'data/lan/lan_identify.dart';
import 'data/app_update.dart';
import 'data/deep_links.dart';
import 'data/screens.dart';
import 'data/settings.dart';
import 'data/vesopa_setup.dart' show displayAppVersion;
import 'ui/connect_page.dart';
import 'ui/display_page.dart';
import 'ui/settings_page.dart';
import 'ui/theme.dart';
import 'data/terminal_sync.dart';
import 'data/trusted_roots.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/tr.dart';

/// [args] is the command line, which on Windows is how a deep link arrives:
/// the runner passes it straight through, so following `com.vesopa.display:`
/// from a browser starts this application with that URI as an argument.
///
/// See `data/deep_links.dart` for the scheme and why it is reverse DNS.

Future<void> main(List<String> args) async {
  // First: the binding that can ignore fingers when the till turns touch
  // off (touch_gate.dart).
  TouchGateBinding.ensureInitialized();
  // Before any request: see data/trusted_roots.dart.
  trustOurServerRoots();

  // Whether somebody arrived here deliberately. A screen opened from a link is
  // one somebody is setting up right now, so it opens with its settings in
  // front of them rather than with whatever it happened to be showing.
  final fromLink = launchedByLink(args);

  // The activity log: taps, screens and errors. Local file only
  // (%LOCALAPPDATA%\Vesopa\display\logs): this screen has no network
  // capability, deliberately, so nothing is sent anywhere. See
  // data/activity_log.dart.
  ActivityLog.instance
    ..configure(app: 'display', appVersion: displayAppVersion)
    ..installErrorHandlers();
  // A Store copy moved to our installer hands its data over here, before
  // anything opens local storage (data/app_update.dart, Handover).
  await Handover.adopt(r'Vesopa EPOS Limited\Vesopa Customer Display');
  // A preferences file left unreadable by a power cut stops the app at a
  // spinner on every launch; set it aside before anything reads it
  // (data/startup_repair.dart).
  await repairPreferencesIfNeeded(r'Vesopa EPOS Limited\Vesopa Customer Display');
  // An update somebody chose to take "On next start" runs now, before
  // anything else opens (data/app_update.dart). Returns at once otherwise.
  await Updater.applyPending(displayAppVersion);

  // The advert player's own decoder, before anything can ask it to play. It is
  // bundled rather than borrowed from Windows — see `ui/advert_panel.dart` for
  // what depending on the machine's own codecs cost.
  MediaKit.ensureInitialized();

  await windowManager.ensureInitialized();

  // Positioned before it is shown, not after. The alternative is a window that
  // appears on the till's screen and jumps to the customer's a moment later,
  // which looks like a fault every time the machine is switched on.
  await windowManager.waitUntilReadyToShow(
    WindowOptions(
      title: 'Vesopa Customer Display',
      // No title bar, the same as the till. This is a screen pointed at the
      // public: a customer reading a bill should not also be reading a close
      // button, and there is nothing on it anybody is meant to drag.
      titleBarStyle: TitleBarStyle.hidden,
      // The size the window falls back to whenever it is not full screen —
      // after Escape, or on a machine where full screen was turned off.
      size: Size(1280, 720),
      center: true,
    ),
    () async {
      await _placeFromSettings();
      await windowManager.show();
      await windowManager.focus();
    },
  );

  // This display's settings from the back office (data/terminal_sync.dart).
  await restoreTerminalSettings(apiBase: displayApiBase, version: displayAppVersion);
  startTerminalSettingsPush(apiBase: displayApiBase);

  // English or Welsh before the first frame, then the venue's choice as the
  // back office has it (l10n/tr.dart).
  await Lang.load();
  Lang.followVenue(
    apiBase: displayApiBase,
    token: () async => (await SharedPreferences.getInstance()).getString('display.vesopa_token'),
  );

  runApp(ProviderScope(child: VesopaDisplayApp(openSettings: fromLink)));
}

/// Read the chosen monitor straight out of preferences and move there.
///
/// Read here rather than through the Riverpod provider because this runs before
/// there is a widget tree to hold one, and because a window that is already on
/// screen cannot be moved without the customer seeing it happen. The provider
/// reads the same two keys a moment later for the settings screen.
Future<void> _placeFromSettings() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await placeWindow(
      screenKey: prefs.getString(keyScreen) ?? '',
      fullScreen: prefs.getBool(keyFullScreen) ?? true,
    );
  } catch (_) {
    // A window in the position Windows chose. See placeWindow.
  }
}

class VesopaDisplayApp extends StatelessWidget {
  const VesopaDisplayApp({this.openSettings = false, super.key});

  /// Start on the settings screen rather than the display.
  ///
  /// True only when this application was opened by following its own deep
  /// link — see `data/deep_links.dart`. Somebody who has just clicked a link to
  /// this screen is setting it up, and putting them on the setup page saves
  /// them hunting for the faint cog in the corner.
  final bool openSettings;

  @override
  Widget build(BuildContext context) => LanguageScope(builder: (context) => MaterialApp(
    locale: Lang.locale,
    supportedLocales: const [Locale('en', 'GB'), Locale('cy')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    title: 'Vesopa Customer Display',
    debugShowCheckedModeBanner: false,
    theme: buildDisplayTheme(),
    navigatorObservers: [ActivityLog.instance.observer],
    builder: (context, child) => Listener(
      // Touches (not the mouse) noted for the till: see lastStrayTouch.
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        if (e.kind == PointerDeviceKind.touch) lastStrayTouch = DateTime.now();
      },
      child: ActivityLog.instance.wrap(LanIdentifyBanner(child: child ?? const SizedBox.shrink())),
    ),
    // One theme, not a light and a dark one. See ui/theme.dart: this screen
    // faces a customer across a counter and a white panel at that distance is
    // a lamp pointed at them.
    // Not DisplayPage directly: a screen that has never been connected to
    // Vesopa is offered that first, once, and everything else goes straight
    // through. See ui/connect_page.dart -- it never traps a screen.
    home: const DisplayEntry(),
    // Pushed rather than swapped for the home, so Back still leads to the
    // display and a screen opened from a link cannot be left with no way to the
    // thing it exists to show.
    onGenerateInitialRoutes: openSettings
        ? (_) => [
            MaterialPageRoute<void>(builder: (_) => const DisplayPage()),
            MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
          ]
        : null,
  ));
}
