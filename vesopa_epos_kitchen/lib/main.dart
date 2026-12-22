import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'config/constants.dart';
import 'touch_gate.dart';
import 'data/activity_log.dart';
import 'data/app_update.dart';
import 'data/kitchen_branding.dart';
import 'data/lan/lan_identify.dart';
import 'data/providers.dart';
import 'package:flutter/services.dart';

import 'ui/board_scale.dart';
import 'ui/kitchen_shell.dart';
import 'ui/sign_in_page.dart';
import 'ui/licence_panel.dart';
import 'ui/splash_screen.dart';
import 'ui/theme.dart';
import 'ui/theme_controller.dart';
import 'dart:async';
import 'data/terminal_sync.dart';
import 'data/trusted_roots.dart';
import 'data/startup_repair.dart';
import 'dart:convert';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'l10n/tr.dart';

/// A kitchen screen runs as a kiosk: full screen, and with no way to close or
/// minimise it from the title bar.
///
/// The same lock the till uses, for a sharper version of the same reason. A
/// till that gets minimised stops taking money and somebody notices within
/// seconds. A kitchen screen that gets minimised keeps *looking* like a
/// computer that is working, and the orders behind it are only discovered when
/// a customer asks where their food is.
///
/// There are two ways out, both in the header and both behind a question:
/// **Sign out**, which asks for the kitchen password because it throws the
/// token away and strands the screen, and **Settings › Exit application**,
/// which only asks to confirm because starting the app again brings the screen
/// straight back — the token is on the machine.
Future<void> _lockWindowToKiosk() async {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return;

  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      title: VesopaBrand.appName,
      titleBarStyle: TitleBarStyle.hidden,
      fullScreen: true,
    ),
    () async {
      await windowManager.setClosable(false);
      await windowManager.setMinimizable(false);
      await windowManager.setFullScreen(true);
      await windowManager.show();
      await windowManager.focus();
    },
  );
}

Future<void> main() async {
  // First: the binding that can ignore fingers when the till turns touch
  // off (touch_gate.dart).
  TouchGateBinding.ensureInitialized();
  // Before any request: see data/trusted_roots.dart.
  trustOurServerRoots();
  // The activity log: taps, screens and errors, to a local file and to the
  // back office's Activity Log. See data/activity_log.dart.
  ActivityLog.instance
    ..configure(app: 'kitchen', appVersion: kitchenAppVersion, apiBase: Api.base)
    ..installErrorHandlers();
  // A Store copy moved to our installer hands its data over here, before
  // anything opens local storage (data/app_update.dart, Handover).
  await Handover.adopt(r'Vesopa EPOS Ltd\Vesopa Kitchen');
  // A preferences file left unreadable by a power cut stops the app at a
  // spinner on every launch; set it aside before anything reads it
  // (data/startup_repair.dart).
  await repairPreferencesIfNeeded(r'Vesopa EPOS Ltd\Vesopa Kitchen');
  // An update somebody chose to take "On next start" runs now, before
  // anything else opens (data/app_update.dart). Returns at once otherwise.
  await Updater.applyPending(kitchenAppVersion);
  // This screen's settings from the back office (data/terminal_sync.dart).
  await restoreTerminalSettings(apiBase: Api.base, version: kitchenAppVersion);
  startTerminalSettingsPush(apiBase: Api.base);
  await _lockWindowToKiosk();
  // English or Welsh before the first frame, then the venue's choice as the
  // back office has it (l10n/tr.dart).
  await Lang.load();
  Lang.followVenue(
    apiBase: Api.base,
    token: () async {
      final raw = (await SharedPreferences.getInstance()).getString('vesopa_kitchen_session');
      return raw == null ? null : (jsonDecode(raw) as Map<String, dynamic>)['token'] as String?;
    },
  );
  runApp(const ProviderScope(child: VesopaKitchenApp()));
}

class VesopaKitchenApp extends ConsumerStatefulWidget {
  const VesopaKitchenApp({super.key});

  @override
  ConsumerState<VesopaKitchenApp> createState() => _VesopaKitchenAppState();
}

class _VesopaKitchenAppState extends ConsumerState<VesopaKitchenApp> {
  /// Whether the branded start screen is still up.
  ///
  /// State on the app rather than a page in the router, because the splash is a
  /// *layer over* the app and not a step before it: the board mounts, reads its
  /// cache and fires its first poll underneath this, so the hold costs the
  /// moment the orders are looked at rather than the moment they arrive. See
  /// the note at the top of ui/splash_screen.dart — the original objection to a
  /// splash here was two seconds of a kitchen not seeing its orders, and this
  /// is the shape that answers it.
  ///
  /// Shown once per launch. Signing out and back in does not replay it: that
  /// happens mid-service, in front of somebody who is waiting.
  bool _splashDone = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Ctrl + / Ctrl - / Ctrl 0 make this screen bigger, smaller, or as set,
  /// for a TV with a keyboard and no touch (2026-10-17). Handled globally so
  /// it works whatever has focus.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keys = HardwareKeyboard.instance;
    if (!keys.isControlPressed) return false;
    final key = event.logicalKey;
    final int? direction;
    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      direction = 1;
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      direction = -1;
    } else if (key == LogicalKeyboardKey.digit0 ||
        key == LogicalKeyboardKey.numpad0) {
      direction = 0;
    } else {
      direction = null;
    }
    if (direction == null) return false;
    ref.read(kitchenSessionProvider.notifier).nudgeZoom(direction);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(kitchenSessionProvider);

    // The venue's own, once it is known; the built-in look before that. A first
    // run has nothing cached and gets the Vesopa mark, which is correct — there
    // is no venue yet to be branded as.
    final branding = session.value?.branding ?? KitchenBranding.standard;

    // The activity log sends with this screen's own token, read at send time.
    final activityToken = session.value?.token;
    ActivityLog.instance
      ..token = (() => activityToken)
      ..actor = session.value?.userName
      ..deviceName = session.value?.screenId == null
          ? 'Kitchen screen'
          : 'Kitchen screen ${session.value!.screenId}';

    return LanguageScope(builder: (context) => MaterialApp(
      locale: Lang.locale,
      supportedLocales: const [Locale('en', 'GB'), Locale('cy')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: VesopaBrand.appName,
      debugShowCheckedModeBanner: false,
      // Both themes are handed over and `themeMode` picks; Flutter then follows
      // the panel's own setting on System without this having to listen for it.
      theme: Kds.theme(),
      darkTheme: Kds.theme(brightness: Brightness.dark),
      themeMode: ref.watch(kdsThemeProvider).value ?? ThemeMode.light,
      navigatorObservers: [ActivityLog.instance.observer],
      builder: (context, child) => ActivityLog.instance.wrap(LanIdentifyBanner(child: MediaQuery.withNoTextScaling(
        // The board's type sizes are chosen for a specific reading distance —
        // see `ui/theme.dart` — and a Windows display scale set for somebody's
        // desktop would reflow a card mid-service into something that no longer
        // fits. The screen's own settings decide how much fits, not the
        // operating system's.
        child: Stack(
          children: [
            // The screen's size, for a TV across the kitchen: the venue's or
            // this screen's preset and zoom, and this machine's nudge. See
            // ui/board_scale.dart.
            LayoutBuilder(
              builder: (context, box) {
                final s = session.value;
                // Touch off: fingers do nothing, a mouse and keyboard still
                // work, and the till runs the screen (touch_gate.dart).
                TouchGate.blocked = s != null && s.signedIn && !s.touch;
                final scale = s == null || !s.signedIn
                    ? 1.0
                    : BoardScale.of(
                        preset: s.tvSize,
                        width: box.maxWidth,
                        zoomPercent: s.zoom,
                        // This machine's A+ / A- sizes the orders, not the
                        // whole screen (2026-10-29) -- see BoardGrid.cardScale.
                      );
                return ScaledBoard(
                  scale: scale,
                  child: child ?? const SizedBox.shrink(),
                );
              },
            ),
            if (!_splashDone && branding.splashEnabled)
              SplashScreen(
                branding: branding,
                onDone: () {
                  if (mounted) setState(() => _splashDone = true);
                },
              ),
          ],
        ),
      ))),
      home: session.when(
        // Only ever seen for the instant it takes to read the stored session
        // off disk — and, on a normal launch, seen behind the start screen
        // rather than instead of it. This is deliberately still a bare spinner
        // and not a second piece of branding: the start screen is a layer over
        // the app (see the builder above), so whatever is underneath it is a
        // thing nobody looks at.
        loading: () => const _Booting(),
        error: (e, _) => _Booting(message: '$e'),
        // Keyed on the office, so signing out and into a *different* venue
        // builds a fresh shell rather than handing the new venue's board to the
        // old one's state — which would leave the previous kitchen's orders on
        // screen until the first poll landed.
        data: (data) => data.signedIn
            ? const _LicensedShell()
            : const SignInPage(),
      ),
    ));
  }
}

class _Booting extends StatelessWidget {
  const _Booting({this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final skin = Kds.of(context);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            if (message != null) ...[
              const SizedBox(height: 16),
              Text(message!, style: TextStyle(color: skin.inkMuted)),
            ],
          ],
        ),
      ),
    );
  }
}

/// The board, unless this venue's kitchen licence has lapsed past its grace.
///
/// Replaces the shell rather than sitting inside it: a screen that may not be
/// used has no orders worth showing, and leaving the board up invites a chef
/// to work from tickets that are no longer being kept.
///
/// `.value` is null while it loads and when the server could not be asked, and
/// both carry on into the board. Locking is something we were TOLD, never
/// assumed from silence -- a kitchen must not go dark because a licence lookup
/// timed out mid-service.
class _LicensedShell extends ConsumerWidget {
  const _LicensedShell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final licence = ref.watch(kitchenLicenceProvider).value;
    if (licence != null && licence.locked) {
      return LicenceLockedPage(
        state: licence,
        onRetry: () => ref.invalidate(kitchenLicenceProvider),
      );
    }
    // The version this screen's venue is set to on admin.vesopa.com
    // (Versions), offered as Update now or On next start. data/app_update.dart.
    ref.listen(kitchenLicenceProvider, (_, next) {
      final update = next.value?.update;
      if (update == null) return;
      unawaited(offerUpdate(context, update: update, appName: 'Vesopa Kitchen', builtVersion: kitchenAppVersion));
    });
    final office = ref.watch(kitchenSessionProvider).value?.office ?? '';
    // Keyed on the office, as before: signing into a different venue builds a
    // fresh shell rather than handing the new venue's board to the old state.
    // Vesopa's pause notice, while its grace day runs, across the top of the
    // board, where the chefs and the manager will see it. Always the same
    // tree, so the notice arriving does not rebuild the board under them.
    return Column(
      children: [
        LicenceNoticeStrip(state: licence),
        Expanded(child: KitchenShell(key: ValueKey(office))),
      ],
    );
  }
}
