/// The screen the customer looks at.
///
/// Two states, and the whole feature is the rule that moves between them:
///
///   * **Split.** The bill on one half, adverts on the other. This is what is
///     on screen while a sale is happening.
///   * **Full screen.** Adverts across the whole display. This is what is on
///     screen when there is no sale, and when there has been no change to one
///     for however long the venue set.
///
/// The timer is on *changes*, not on the presence of a bill. A bill left on
/// screen because a clerk walked away is exactly the case the venue asked to be
/// covered: after the idle time it goes to adverts, and the moment anything is
/// rung up it comes straight back. Coming back is instant and uncrossfaded —
/// a customer whose pint has just been rung up should see it, not a two-second
/// dissolve.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/adverts.dart';
import '../data/basket_feed.dart';
import '../data/control.dart';
import '../data/deep_links.dart';
import '../data/notifications.dart';
import '../data/pairing.dart';
import '../data/screens.dart';
import '../data/settings.dart';
import '../data/till_link.dart';
import '../data/vesopa_setup.dart' show commissionProvider, displayAppVersion;
import 'advert_panel.dart';
import 'board_scale.dart';
import 'connect_page.dart' show displayApiBase;
import 'tiles.dart';
import '../touch_gate.dart';
import 'bill_panel.dart';
import 'card_overlay.dart';
import 'settings_page.dart';
import 'theme.dart';

class DisplayPage extends ConsumerStatefulWidget {
  const DisplayPage({super.key});

  @override
  ConsumerState<DisplayPage> createState() => _DisplayPageState();
}

/// Whether the adverts take the screen, rather than the bill.
///
/// Lifted out of the widget so it can be tested on its own: everything in here
/// is three booleans and a duration, and everything around it is a Flutter tree
/// that needs a monitor. The same trick the back office plays with its crop
/// geometry, for the same reason.
///
/// THE ORDER OF THESE THREE RULES IS THE WHOLE FUNCTION
///
/// A code the till has put up wins over all of it. That is the fix for the bug
/// that made "Show on the customer screen" look broken: the move it exists for
/// is a customer at the counter who cannot find their loyalty card, and that
/// conversation happens BEFORE anything is rung up. So the basket was empty,
/// the screen was idle, the adverts had the whole of it, and the code was
/// handed to a bill panel that was not on screen — while the till said "Take it
/// off their screen", because from the till's side the write had succeeded.
bool shouldShowAdverts({
  required bool hasSale,
  required String customerQr,
  required int idleSeconds,
  required Duration sinceChange,
  bool paid = false,
  int thankYouSeconds = 20,
}) {
  if (customerQr.isNotEmpty) return false;

  // A finished sale holds for its own time, and it is checked BEFORE the empty
  // basket below. That order is the fix for the thank-you never appearing: a
  // paid snapshot that arrived without its items — which is what the till used
  // to send — reads as `hasSale == false` and was thrown out by the next line
  // as though nothing had been sold, a fraction of a second after the sale.
  //
  // The till now sends the items too, so both halves agree. This stays in this
  // order anyway: a screen told a sale has been paid for should say so, and
  // "paid, and I was sent no lines" is still a customer standing at a counter
  // waiting to be thanked.
  if (paid) {
    if (thankYouSeconds <= 0) return false;
    return sinceChange >= Duration(seconds: thankYouSeconds);
  }

  // Nothing rung up is not a quiet moment in a sale, it is no sale. Adverts
  // take the screen immediately rather than after the countdown.
  if (!hasSale) return true;

  // The idle countdown, for a bill still being rung up.
  //
  // Two different questions that used to share one answer. `idleSeconds` asks
  // "how long does a bill nobody is adding to stay up" — a minute or so,
  // because the clerk is talking to the customer and the bill is still live.
  // The paid case asks "how long do the total and the thank-you stay up after
  // the money has changed hands", which is a customer checking their change
  // and then walking away: twenty seconds, not forty-five.
  //
  // Ringing something up before it expires needs no rule of its own. A new
  // basket resets the clock this measures and is no longer paid, so the next
  // customer's items appear at once.
  //
  // Zero means never: a screen beside a busy bar may want the bill up
  // permanently, and that is an answer rather than a mistake.
  if (idleSeconds <= 0) return false;

  return sinceChange >= Duration(seconds: idleSeconds);
}

class _DisplayPageState extends ConsumerState<DisplayPage> {
  BasketFeed? _feed;
  AdvertLibrary? _library;
  StreamSubscription<Basket>? _baskets;
  StreamSubscription<List<Advert>>? _advertChanges;

  /// Owned here rather than by the advert widget, so going full screen and
  /// coming back does not restart the loop at the first poster.
  final _rotation = AdvertRotation();

  Basket _basket = Basket.unknown;
  List<Advert> _adverts = const [];

  /// Windows toasts, off unless BOTH the back office and this machine allow
  /// them. See `data/notifications.dart` for why a screen facing a queue is
  /// the one surface that defaults to silence.
  final _notifications = DisplayNotifications();
  Timer? _quietWatch;

  /// A second loop, for the folder a venue plays beside a bill. Null whenever
  /// the same adverts serve both, which is the ordinary setup.
  AdvertLibrary? _saleLibrary;
  StreamSubscription<List<Advert>>? _saleAdvertChanges;
  List<Advert> _saleAdverts = const [];
  final _saleRotation = AdvertRotation();

  /// Whether the status panel is up, and the timer that takes it away.
  ///
  /// A customer display has no menu bar and nothing to press, so the way in has
  /// to be the screen itself — but a settings cog sitting permanently over the
  /// adverts is a button a customer will eventually press. Tapping anywhere
  /// brings the panel up; it goes on its own after the venue's chosen delay.
  bool _statusShowing = false;
  Timer? _statusHide;

  /// True when the bars are up because somebody tapped a locked screen. They
  /// then say the screen is locked and offer nothing, rather than the usual
  /// way in — see [_revealStatus].
  bool _lockRefused = false;

  /// When the basket last changed in a way the customer would notice. The idle
  /// countdown is measured from here.
  DateTime _lastChange = DateTime.now();
  Timer? _tick;

  /// The settings these subscriptions were built for, so a save that changes
  /// nothing relevant does not tear down a playing advert.
  String? _builtFor;

  /// The till's basket file, as the till itself named it when the two were
  /// paired. See `data/pairing.dart`: this application no longer works it out.
  String _basketPath = '';
  Timer? _findTill;

  /// The till's end of the settings. See `data/control.dart`: when the till has
  /// said anything, it is the authority and this screen follows.
  TillControlChannel? _control;
  StreamSubscription<TillControl>? _controlChanges;

  /// The monitors attached here, reported to the till so its screen picker can
  /// offer them by name. Re-read on the same slow timer that looks for the
  /// till, because a screen plugged in mid-setup should appear on the till
  /// without anything being restarted.
  List<Screen> _screens = const [];
  Timer? _screenSweep;

  /// The live link to the till: a WebSocket on this PC, or through the back
  /// office for a till on another computer. See `data/till_link.dart`.
  TillLink? _link;
  Timer? _statusPush;

  @override
  void initState() {
    super.initState();
    // A customer display has no business dimming or sleeping, and it is the one
    // screen in the building nobody is going to touch to wake up.
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive));
    HardwareKeyboard.instance.addHandler(_onKey);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });

    // Keep the handshake turning. While this screen is unpaired that is what
    // puts its request in front of the till; once it is paired it is what picks
    // up a till that has moved — see `data/pairing.dart` for why the grant is
    // re-read rather than remembered.
    //
    // Three seconds, so that pressing Connect on the till lights this screen up
    // while the manager is still looking at it. It costs one small file read.
    _findTill = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(ref.read(pairingProvider.notifier).refresh());
    });
    unawaited(_readScreens());
    _screenSweep = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_readScreens()),
    );

    // Has the till stopped talking to us?
    //
    // The one thing this application knows that nothing else does. The till is
    // running happily and the adverts are still playing, so the screen LOOKS
    // like it is working — while a customer at the counter is looking at
    // something that is no longer their bill. Checked on a slow timer because
    // the answer changes on the scale of minutes.
    unawaited(_startLink());
    // Status to the till over the link, on the same two-second beat the file
    // is written on: the till's page shows what this screen is really doing.
    _statusPush = Timer.periodic(const Duration(seconds: 2), (_) {
      final control = _control;
      final link = _link;
      if (control == null || link == null) return;
      link.sendStatus(control.report.toJson());
    });

    unawaited(_notifications.init());
    _quietWatch = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _checkTheTill(),
    );
  }

  Future<void> _startLink() async {
    final link = TillLink(
      deviceId: await displayDeviceId(),
      deviceName: await displayDeviceName(),
      appVersion: displayAppVersion,
      cloudBase: displayApiBase,
    );
    if (!mounted) return;
    link
      ..onBasket = ((raw) => _feed?.inject(raw))
      ..onControl = ((raw) => _control?.inject(raw))
      ..onPaired = ((terminal, name) => unawaited(
        ref.read(pairingProvider.notifier).setRemote(terminal, name),
      ))
      ..onUnpaired = (() => unawaited(ref.read(pairingProvider.notifier).clearRemote()))
      ..onChange = (() {
        if (mounted) setState(() {});
      });
    _link = link;
    link.start();
    if (mounted) setState(() {});
  }

  void _checkTheTill() {
    final feed = _feed;
    if (feed == null) return;
    _notifications
      ..allowedByVenue = _basket.notifyAllowed
      ..allowedHere =
          ref.read(displaySettingsProvider).value?.notifications ?? false;
    if (feed.isStale) {
      unawaited(_notifications.tillWentQuiet(terminal: _basket.terminal));
    } else {
      _notifications.tillCameBack();
    }
  }

  Future<void> _readScreens() async {
    final screens = await listScreens();
    if (mounted) setState(() => _screens = screens);
    // Back onto its own monitor, or out of the till's way while that monitor
    // sleeps (data/screens.dart, keepOnItsScreen).
    final settings = ref.read(displaySettingsProvider).value;
    if (settings != null) {
      await keepOnItsScreen(
        screens: screens,
        screenKey: settings.screenKey,
        fullScreen: settings.fullScreen,
      );
    }
  }

  /// Escape leaves full screen.
  ///
  /// The way out, and the reason full screen can be the default at all. A full
  /// screen window has no title bar, no close button and nothing to drag, so a
  /// display pointed at the wrong monitor — the till's, on a machine with one
  /// screen — would otherwise need Task Manager to undo. It is not offered
  /// anywhere on screen because it is not for the customer or the clerk; it is
  /// for whoever is standing there when it has gone wrong.
  ///
  /// Returns false: this is a display nothing else is listening to keys on, and
  /// claiming the key would only hide it from anything added later.
  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      unawaited(leaveFullScreen());
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _tick?.cancel();
    _findTill?.cancel();
    _screenSweep?.cancel();
    _quietWatch?.cancel();
    _statusPush?.cancel();
    _link?.stop();
    unawaited(_controlChanges?.cancel());
    unawaited(_control?.dispose());
    unawaited(_baskets?.cancel());
    unawaited(_advertChanges?.cancel());
    unawaited(_saleAdvertChanges?.cancel());
    unawaited(_feed?.dispose());
    unawaited(_library?.dispose());
    unawaited(_saleLibrary?.dispose());
    _statusHide?.cancel();
    super.dispose();
  }

  /// (Re)build the feed and the advert library for [settings].
  void _rewire(DisplaySettings settings) {
    final signature = '$_basketPath|${settings.advertFolder}'
        '|${settings.saleAdvertsSameFolder}|${settings.saleAdvertFolder}';
    if (_builtFor == signature) return;
    _builtFor = signature;

    unawaited(_baskets?.cancel());
    unawaited(_advertChanges?.cancel());
    unawaited(_saleAdvertChanges?.cancel());
    unawaited(_feed?.dispose());
    unawaited(_library?.dispose());
    unawaited(_saleLibrary?.dispose());

    final feed = BasketFeed(path: _basketPath);
    _feed = feed;
    _baskets = feed.baskets.listen((basket) {
      if (!mounted) return;
      setState(() {
        // The clock is reset only when the customer would see a difference.
        // The till already skips writes that would draw the same screen, so
        // anything arriving here is a real change.
        _lastChange = DateTime.now();
        _basket = basket;
      });
    });
    feed.start();

    final library = AdvertLibrary(folder: settings.advertDirectory);
    _library = library;
    _advertChanges = library.changes.listen((adverts) {
      if (mounted) setState(() => _adverts = adverts);
    });
    library.start();
    _adverts = library.adverts;

    // The second loop, only when the venue has actually asked for one. Playing
    // the same folder twice would be two file watchers on one directory for no
    // gain.
    if (settings.saleAdvertsSameFolder) {
      _saleLibrary = null;
      _saleAdverts = const [];
    } else {
      final beside = AdvertLibrary(folder: settings.saleAdvertDirectory);
      _saleLibrary = beside;
      _saleAdvertChanges = beside.changes.listen((adverts) {
        if (mounted) setState(() => _saleAdverts = adverts);
      });
      beside.start();
      _saleAdverts = beside.adverts;
    }

    // The till's end of the settings, in the same folder as the basket. Rebuilt
    // with the feed because it is derived from the same path — see
    // `data/control.dart` for why that is derived rather than resolved twice.
    unawaited(_controlChanges?.cancel());
    unawaited(_control?.dispose());

    final control = TillControlChannel(basketPath: _basketPath);
    _control = control;
    _controlChanges = control.controls.listen(_applyFromTill);
    control.start();
  }

  /// Take what the till has set and make it this screen's settings.
  ///
  /// Saved locally as well as applied, so a display that is switched on before
  /// the till in the morning comes up on the right monitor with the right
  /// adverts rather than waiting for the till to tell it again.
  void _applyFromTill(TillControl control) {
    final current = ref.read(displaySettingsProvider).value;
    if (current == null) return;

    final next = current.copyWith(
      advertFolder: control.advertFolder,
      idleSeconds: control.idleSeconds,
      dwellSeconds: control.dwellSeconds,
      showPrices: control.showPrices,
      thankYou: control.thankYou,
      thankYouSeconds: control.thankYouSeconds,
      advertVolume: control.advertVolume,
      billOnRight: control.billOnRight,
      billShare: control.billShare,
      fillScreen: control.fillScreen,
      standingMessage: control.standingMessage,
      customerQr: control.customerQr,
      customerQrCaption: control.customerQrCaption,
      screenKey: control.screenKey,
      fullScreen: control.fullScreen,
      childLock: control.childLock,
      screenSize: control.screenSize,
      zoom: control.zoom,
      touch: control.touch,
      tiles: control.tiles,
      tilePlace: control.tilePlace,
      welcomeText: control.welcomeText,
      specialTitle: control.specialTitle,
      specialText: control.specialText,
    );

    // Locking while the bars happen to be up has to take them down, or the
    // manager who just pressed Lock at the till watches the screen stay open.
    if (control.childLock && _statusShowing) {
      _statusHide?.cancel();
      _statusShowing = false;
    }

    unawaited(ref.read(displaySettingsProvider.notifier).save(next));

    // Only when it has actually changed. placeWindow leaves and re-enters full
    // screen, and doing that on every poll would be a screen that flickers at
    // the customer twice a second.
    if (control.screenKey != current.screenKey ||
        control.fullScreen != current.fullScreen) {
      unawaited(
        placeWindow(
          screenKey: control.screenKey,
          fullScreen: control.fullScreen,
        ),
      );
    }
  }

  /// Put the status panel up, and arrange for it to go again.
  ///
  /// Zero seconds means the venue wants it to stay, which is what somebody
  /// setting a screen up while standing at it wants. Every other value is a
  /// customer-facing screen, so it takes itself away.
  void _revealStatus() {
    final settings = ref.read(displaySettingsProvider).value;
    _statusHide?.cancel();

    // Locked: say so, briefly, and nothing else. Saying nothing at all would
    // read as a screen that has frozen, and the person tapping it is usually
    // staff who need to be told where the switch is.
    setState(() {
      _statusShowing = true;
      _lockRefused = settings?.childLock ?? false;
    });

    final after = settings?.statusHideAfter;
    if (after == null) return;
    _statusHide = Timer(after, () {
      if (mounted) setState(() => _statusShowing = false);
    });
  }

  /// Whether the adverts should have the whole screen.
  bool _isIdle(DisplaySettings settings) => shouldShowAdverts(
    hasSale: _basket.hasSale,
    customerQr: settings.customerQr,
    idleSeconds: settings.idleSeconds,
    sinceChange: DateTime.now().difference(_lastChange),
    paid: _basket.state == 'paid',
    thankYouSeconds: settings.thankYouSeconds,
  );

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(displaySettingsProvider).value;
    final pairing = ref.watch(pairingProvider).value;
    final size = MediaQuery.sizeOf(context);
    if (settings == null || pairing == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    // The live link follows what this screen knows: the basket file when it is
    // paired on this PC, otherwise the back office (for a till on another
    // computer), signed in with this display's token.
    _link?.configure(
      basketPath: pairing.isPaired ? pairing.basketPath : '',
      token: ref.watch(commissionProvider).value?.token,
      code: pairing.identity.code,
    );

    // Until a till has handed this screen a file there is nothing to draw a
    // bill from, and — since this application stopped guessing — nothing to
    // guess at either. The pairing card takes the whole screen, because asking
    // to be connected is the only thing anybody can usefully do here.
    if (!pairing.isPaired) return _PairingCard(state: pairing);

    // Just connected. Held for a few seconds before the bill takes over, so the
    // person who pressed Connect on the till sees that it worked from this side
    // of the counter too.
    if (pairing.justConnected) {
      return _ConnectedNow(name: pairing.pairing?.terminalName ?? '');
    }

    _basketPath = pairing.basketPath;

    // Tell the till what this screen is doing, every build. Cheap — it is
    // assigning a record; the channel writes it on its own two-second timer —
    // and it keeps the till's screen picker and its "connected" badge honest
    // without a second source of truth to keep in step.
    _control?.report = DisplayStatusReport(
      appVersion: appVersion,
      following: _basketPath,
      screens: [
        for (final screen in _screens) (key: screen.key, label: screen.label),
      ],
      screenKey: settings.screenKey,
      fullScreen: settings.fullScreen,
      advertCount: _adverts.length,
      childLock: settings.childLock,
      // What this window is actually running at, which is not the same question
      // as what its monitor could do. A display left windowed on a 4K panel
      // reports 1280x720, and that is the number the manager at the till needs
      // to see before they wonder why the bill looks small.
      width: size.width.round(),
      height: size.height.round(),
      screenSize: settings.screenSize,
      zoom: settings.zoom,
      touch: settings.touch,
      tiles: settings.tiles,
      link: _link?.route ?? 'file',
    );

    _rewire(settings);

    final adverts = AdvertPanel(
      adverts: _adverts,
      rotation: _rotation,
      dwell: settings.dwell,
      volume: settings.advertVolume,
      fillPanel: settings.fillScreen,
      fillPanelVideo: settings.fillScreenVideo,
      standingMessage: settings.standingMessage,
    );

    // What plays beside a bill. The same loop unless the venue has chosen a
    // second folder — and its own rotation either way, so the poster the idle
    // screen was on is still there when the sale finishes rather than having
    // been advanced by whatever played next to the bill.
    final besideTheBill = settings.saleAdvertsSameFolder
        ? adverts
        : AdvertPanel(
            adverts: _saleAdverts,
            rotation: _saleRotation,
            dwell: settings.dwell,
            volume: settings.advertVolume,
            fillPanel: settings.fillScreen,
            fillPanelVideo: settings.fillScreenVideo,
            standingMessage: settings.standingMessage,
          );

    return Scaffold(
      body: _bigScreen(settings, Stack(
        children: [
          Positioned.fill(
            child: _isIdle(settings)
                ? adverts
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final bill = BillPanel(
                        basket: _basket,
                        showPrices: settings.showPrices,
                        thankYou: settings.thankYou,
                        customerQr: settings.customerQr,
                        customerQrCaption: settings.customerQrCaption,
                      );

                      // The bill's share of the screen, and which side it is
                      // on, are both the venue's. A room where the customer
                      // stands to the left of the till wants the mirror image
                      // of one where they stand to the right, and a venue
                      // whose adverts are portrait posters wants a narrower
                      // bill than one ringing up long rounds.
                      final billFlex = (settings.billFraction * 1000).round();
                      final advertFlex = 1000 - billFlex;

                      final panels = <Widget>[
                        Expanded(flex: billFlex, child: bill),
                        Expanded(flex: advertFlex, child: besideTheBill),
                      ];
                      if (settings.billOnRight) {
                        panels.insert(0, panels.removeLast());
                      }

                      // Side by side on a landscape screen, stacked on a
                      // portrait one. A pole display mounted upright is a real
                      // shape, and half of a tall screen is a usable bill
                      // where half of its width would not be.
                      return constraints.maxWidth >= constraints.maxHeight
                          ? Row(
                              children: [
                                panels.first,
                                const VerticalDivider(
                                  width: 2,
                                  thickness: 2,
                                  color: Brand.line,
                                ),
                                panels.last,
                              ],
                            )
                          : Column(
                              children: [
                                panels.first,
                                const Divider(
                                  height: 2,
                                  thickness: 2,
                                  color: Brand.line,
                                ),
                                panels.last,
                              ],
                            );
                    },
                  ),
          ),

          // The card machine's progress while the till takes a card, over
          // everything else so the customer is never left guessing.
          // Except a card that did not go through: then nothing at all, the
          // order stays on screen and only the till says why (owner,
          // 2026-10-26, Pontardawe: "card declined on big screen, get it gone").
          if (_basket.card case final card? when !CardOverlay.hiddenFromCustomer(card))
            Positioned.fill(child: CardOverlay(card: card)),

          // Nothing at all over the adverts until somebody asks for it.
          //
          // A customer display has no menu bar, so the way in has to be the
          // screen itself — but a settings cog sitting permanently in the
          // corner is a button a customer eventually presses, and a status line
          // permanently along the bottom is chrome on what is meant to be a
          // poster. So a tap anywhere brings both up together, and they leave
          // on their own after the delay the venue chose.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _revealStatus,
              // Absorbs nothing when the panel is up, so the buttons on it are
              // reachable; the panel itself sits above this in the stack.
              child: const SizedBox.expand(),
            ),
          ),

          // The chrome, in the two places the venue asked for it: the controls
          // in the top right where a hand reaches without crossing the bill,
          // and what this screen is connected to along the bottom, out of the
          // way of both. They arrive and leave together — one tap, one thought
          // — and neither exists at all until that tap.
          _Chrome(
            showing: _statusShowing,
            top: _DisplayTopBar(
              locked: _lockRefused,
              volume: settings.advertVolume,
              onVolume: (value) {
                _keepStatusUp();
                unawaited(
                  ref
                      .read(displaySettingsProvider.notifier)
                      .save(settings.copyWith(advertVolume: value)),
                );
              },
              onSettings: () {
                _hideStatus();
                unawaited(
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsPage(),
                    ),
                  ),
                );
              },
              onDismiss: _hideStatus,
            ),
            bottom: _DisplayStatusBar(
              pairing: pairing,
              adverts: _adverts.length,
              locked: _lockRefused,
              // Away from the bill, always. Full width, it sat squarely on the
              // Total — which is the one number a customer is most likely to
              // have tapped the screen to look at, so the bar was covering the
              // thing it had just been asked to reveal something about.
              awayFromBill: settings.billOnRight,
            ),
          ),
        ],
      )),
    );
  }

  /// The big-screen frame (2026-10-17): the venue's tiles beside the screen,
  /// everything drawn at the TV's size, and no touch at all when the screen is
  /// one nobody can reach. All of it a no-op with the defaults.
  Widget _bigScreen(DisplaySettings settings, Widget content) {
    Widget body = content;
    if (TileStrip.anyVisible(settings, _basket)) {
      final side = settings.tilePlace == 'side';
      final strip = TileStrip(settings: settings, basket: _basket, vertical: side);
      body = LayoutBuilder(
        builder: (context, box) => side
            ? Row(
                children: [
                  Expanded(child: content),
                  SizedBox(width: box.maxWidth * 0.24, child: strip),
                ],
              )
            : Column(
                children: [
                  Expanded(child: content),
                  SizedBox(height: box.maxHeight * 0.2, child: strip),
                ],
              ),
      );
    }
    final scaled = body;
    body = LayoutBuilder(
      builder: (context, box) => ScaledBoard(
        scale: BoardScale.of(
          preset: settings.screenSize,
          width: box.maxWidth,
          zoomPercent: settings.zoom,
        ),
        child: scaled,
      ),
    );
    // Touch off: fingers do nothing (the binding drops them, touch_gate.dart);
    // a mouse and keyboard still work, and the till runs everything anyway.
    TouchGate.blocked = !settings.touch;
    return body;
  }

  /// Take the bars down now.
  void _hideStatus() {
    _statusHide?.cancel();
    setState(() => _statusShowing = false);
  }

  /// Restart the countdown without redrawing anything.
  ///
  /// For a control that is being used: a volume slider that vanished under the
  /// finger setting it would be the worst version of this feature.
  void _keepStatusUp() {
    final after = ref.read(displaySettingsProvider).value?.statusHideAfter;
    _statusHide?.cancel();
    if (after == null) return;
    _statusHide = Timer(after, () {
      if (mounted) setState(() => _statusShowing = false);
    });
  }
}

/// The top and bottom bars, sliding in and out together.
///
/// One widget so they cannot disagree about whether they are on screen, and so
/// the animation is written once. Built even while hidden — an AnimatedSlide of
/// a widget that does not exist does not animate out, it disappears.
class _Chrome extends StatelessWidget {
  const _Chrome({
    required this.showing,
    required this.top,
    required this.bottom,
  });

  final bool showing;
  final Widget top;
  final Widget bottom;

  static const _slide = Duration(milliseconds: 220);

  @override
  Widget build(BuildContext context) => IgnorePointer(
    // Nothing behind the bars when they are away, so a customer's tap on the
    // top right corner of an advert reaches the reveal handler underneath
    // rather than an invisible Settings button.
    ignoring: !showing,
    child: AnimatedOpacity(
      opacity: showing ? 1 : 0,
      duration: _slide,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AnimatedSlide(
              offset: showing ? Offset.zero : const Offset(0, -1),
              duration: _slide,
              curve: Curves.easeOutCubic,
              child: top,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AnimatedSlide(
              offset: showing ? Offset.zero : const Offset(0, 1),
              duration: _slide,
              curve: Curves.easeOutCubic,
              child: bottom,
            ),
          ),
        ],
      ),
    ),
  );
}

/// The controls, in the top right corner.
///
/// The corner is the venue's choice and it is the right one. A customer display
/// is read from the middle outwards — the bill on one side, a photograph on the
/// other — and the top right is the one part of it nothing important ever
/// occupies. It is also where a hand already goes: whoever is setting the
/// screen up is standing beside the till, reaching across the counter.
///
/// Volume sits here rather than only in Settings because it is the one thing on
/// this screen anybody changes twice a day. A function room at lunchtime and
/// the same room at nine in the evening want different answers, and neither is
/// worth walking into a settings page for.
class _DisplayTopBar extends StatefulWidget {
  const _DisplayTopBar({
    required this.locked,
    required this.volume,
    required this.onVolume,
    required this.onSettings,
    required this.onDismiss,
  });

  /// Somebody has tapped a locked screen. The bar says so and offers nothing.
  final bool locked;

  final int volume;
  final ValueChanged<int> onVolume;
  final VoidCallback onSettings;
  final VoidCallback onDismiss;

  @override
  State<_DisplayTopBar> createState() => _DisplayTopBarState();
}

class _DisplayTopBarState extends State<_DisplayTopBar> {
  /// Whether the slider is out. Shut to begin with — the icon alone says the
  /// state, and a slider that is already open is a slider somebody nudges on
  /// the way to Settings.
  bool _slider = false;

  IconData get _speaker {
    if (widget.volume == 0) return Icons.volume_off_rounded;
    if (widget.volume < 34) return Icons.volume_mute_rounded;
    if (widget.volume < 67) return Icons.volume_down_rounded;
    return Icons.volume_up_rounded;
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        // Hard right. The left of this strip is over the bill on a split
        // screen, and chrome sitting on a customer's prices is chrome in the
        // wrong place.
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Material(
            color: Brand.panelSoft.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(28),
            elevation: 8,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: widget.locked
                  ? const Padding(
                      padding: EdgeInsets.fromLTRB(10, 8, 12, 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock, size: 18, color: Brand.inkSoft),
                          SizedBox(width: 8),
                          Text(
                            'Screen locked',
                            style: TextStyle(
                              color: Brand.inkSoft,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // The slider grows out of the speaker rather than
                        // living beside it, so the bar stays two icons wide
                        // until somebody wants it to be more.
                        AnimatedSize(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOut,
                          child: _slider
                              ? SizedBox(
                                  width: 210,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Slider(
                                          value: widget.volume.toDouble(),
                                          max: 100,
                                          divisions: 20,
                                          label: '${widget.volume}%',
                                          onChanged: (v) =>
                                              widget.onVolume(v.round()),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 44,
                                        child: Text(
                                          '${widget.volume}%',
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            color: Brand.lime,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        IconButton(
                          tooltip: widget.volume == 0
                              ? 'Silent'
                              : '${widget.volume}%',
                          onPressed: () => setState(() => _slider = !_slider),
                          icon: Icon(
                            _speaker,
                            color: widget.volume == 0
                                ? Brand.inkSoft
                                : Brand.lime,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Settings',
                          onPressed: widget.onSettings,
                          icon: const Icon(Icons.tune, color: Brand.ink),
                        ),
                        IconButton(
                          tooltip: 'Hide',
                          onPressed: widget.onDismiss,
                          icon: const Icon(Icons.close, color: Brand.inkSoft),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// What this screen is connected to, along the bottom.
///
/// CONNECTED MEANS CONNECTED
///
/// This bar reports the pairing and nothing else. It used to report whether the
/// till process had written a heartbeat in the last twenty seconds, and told
/// two different lies with it: it said "The till is not running" at a screen
/// that was at that moment drawing that till's bill, and it said it during
/// every quiet spell in a working service.
///
/// The pairing is the honest answer to "what is this screen connected to",
/// because it is the thing that would have to be undone for the answer to
/// change. A till that is merely quiet has not disconnected from anything.
class _DisplayStatusBar extends StatelessWidget {
  const _DisplayStatusBar({
    required this.pairing,
    required this.adverts,
    required this.locked,
    required this.awayFromBill,
  });

  final PairingState pairing;
  final int adverts;
  final bool locked;

  /// Which end of the bottom to sit at.
  ///
  /// The opposite end from the bill, so the total is never underneath it. True
  /// puts it at the left, which is where it belongs when the venue has the bill
  /// on the right.
  final bool awayFromBill;

  @override
  Widget build(BuildContext context) {
    final name =
        pairing.pairing?.terminalName ?? pairing.till?.terminalName ?? '';
    final venue = pairing.pairing?.venueName ?? '';

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(14),
        // Sized to its own content rather than to the screen, so it is a label
        // in a corner and not a band across the bottom of somebody's bill.
        child: Row(
          mainAxisAlignment:
              awayFromBill ? MainAxisAlignment.start : MainAxisAlignment.end,
          children: [
            Flexible(
              child: Material(
          color: Brand.panelSoft.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(14),
          elevation: 8,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              // Min, and Flexible rather than Expanded — an Expanded child
              // takes every pixel the constraint allows, which put the bar
              // straight back across the whole width and defeated the point of
              // moving it. It now grows to its text and stops.
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  locked ? Icons.lock : Icons.link,
                  size: 20,
                  color: locked ? Brand.inkSoft : Brand.lime,
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name.isEmpty ? 'Connected' : 'Connected to $name',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Brand.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (venue.isNotEmpty) venue,
                          if (adverts == 0)
                            'No adverts chosen'
                          else
                            '$adverts advert${adverts == 1 ? '' : 's'} playing',
                          if (locked) 'Unlock it from the till',
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Brand.inkSoft,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A screen that has been mounted and switched on and not yet connected.
///
/// This is what replaced "point this at a folder". There is nothing to fill in
/// and nothing to browse to.
///
/// FIVE STATES, BECAUSE THERE ARE FIVE DIFFERENT JOBS
///
/// "No code yet" has four causes and each one sends the person standing here
/// somewhere different: install the till, start the till, sign the till in, or
/// read the code out to whoever is at it. One message for all four would send
/// most of them to do the wrong thing, and the person mounting a display is
/// very often not the person who knows the till.
///
/// So each state says the one thing that is true and offers the one action that
/// helps — including a way to check again, because somebody who has just gone
/// and started the till should not have to stand here waiting for a timer they
/// cannot see.
class _PairingCard extends ConsumerWidget {
  const _PairingCard({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/brand/vesopa_logo_on_dark.png',
                  width: 200,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
                const SizedBox(height: 24),
                const Text(
                  'Customer Display',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: Brand.ink,
                  ),
                ),
                const SizedBox(height: 22),

                switch (state.stage) {
                  PairingStage.unavailable => const _Unavailable(),
                  PairingStage.tillMissing => const _TillMissing(),
                  PairingStage.tillIdle => const _TillIdle(),
                  PairingStage.tillSignedOut => _TillSignedOut(state: state),
                  PairingStage.waiting => _Waiting(state: state),
                  // Only reachable for the moment between the grant landing and
                  // the display page rebuilding. Drawn rather than left blank
                  // so that moment is never an empty screen.
                  PairingStage.paired => const _ConnectedNow(name: ''),
                },

                // A till on another computer (2026-10-17): the same code,
                // connected from that till through the back office.
                if (state.stage != PairingStage.paired) ...[
                  const SizedBox(height: 24),
                  _OtherComputer(code: state.identity.code),
                ],

                const SizedBox(height: 24),
                if (state.stage != PairingStage.unavailable)
                  TextButton.icon(
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Check again'),
                    onPressed: () => unawaited(
                      ref.read(pairingProvider.notifier).checkNow(),
                    ),
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.settings, size: 18),
                  label: const Text('Settings'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// The till is on another computer: connect from there with this code.
class _OtherComputer extends ConsumerWidget {
  const _OtherComputer({required this.code});

  final String code;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(commissionProvider).value != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Brand.panelSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Brand.line, width: 1.5),
      ),
      child: Column(
        children: [
          const Text(
            'Till on another computer?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Brand.ink),
          ),
          const SizedBox(height: 8),
          if (signedIn) ...[
            Text(
              code,
              style: const TextStyle(
                fontSize: 34,
                letterSpacing: 6,
                fontWeight: FontWeight.w700,
                color: Brand.lime,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'On that till, open Customer display and press Connect beside this code.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, height: 1.4, color: Brand.inkSoft),
            ),
          ] else
            const Text(
              'Sign this display in first (restart it and sign in with the till '
              'email and password), then connect it from that till.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, height: 1.4, color: Brand.inkSoft),
            ),
        ],
      ),
    );
  }
}

/// Vesopa EPOS is not on this PC.
class _TillMissing extends StatefulWidget {
  const _TillMissing();

  @override
  State<_TillMissing> createState() => _TillMissingState();
}

class _TillMissingState extends State<_TillMissing> {
  /// Set when Windows refused the Store link. Worth showing: on a managed till
  /// with the Store removed the button does nothing, and a button that appears
  /// broken is worse than one that explains itself.
  bool _storeRefused = false;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const Text(
        'Vesopa EPOS is not installed on this PC',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: Brand.ink),
      ),
      const SizedBox(height: 12),
      const Text(
        'This screen shows the bill from a till running on the same computer. '
        'Install Vesopa EPOS here, start it, and this screen will find it.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14.5, height: 1.5, color: Brand.inkSoft),
      ),
      const SizedBox(height: 22),
      FilledButton.icon(
        icon: const Icon(Icons.storefront_outlined),
        label: const Text('Get Vesopa EPOS'),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        ),
        onPressed: () async {
          final opened = await openTillInStore();
          if (mounted) setState(() => _storeRefused = !opened);
        },
      ),
      if (_storeRefused) ...[
        const SizedBox(height: 12),
        const Text(
          'The Microsoft Store would not open on this machine. Search the '
          'Store for "Vesopa EPOS", or install it the way the rest of this '
          'venue was set up.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.4, color: Brand.inkSoft),
        ),
      ],
    ],
  );
}

/// Installed, and not running.
class _TillIdle extends StatelessWidget {
  const _TillIdle();

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      Text(
        'Vesopa EPOS is not running',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: Brand.ink),
      ),
      SizedBox(height: 12),
      Text(
        'It is installed on this PC. Start it, and this screen will offer a '
        'code to connect the two.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14.5, height: 1.5, color: Brand.inkSoft),
      ),
    ],
  );
}

/// Running, and nobody has signed in.
class _TillSignedOut extends StatelessWidget {
  const _TillSignedOut({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context) {
    final name = state.till?.terminalName ?? 'The till';
    return Column(
      children: [
        Text(
          '$name is running, but nobody is signed in',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w600,
            color: Brand.ink,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'A customer display belongs to a venue, so the till has to be signed '
          'in before it can connect one. Sign in at the till and this screen '
          'will show a code.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14.5, height: 1.5, color: Brand.inkSoft),
        ),
      ],
    );
  }
}

/// Running, signed in, and asking. The code is up.
class _Waiting extends StatelessWidget {
  const _Waiting({required this.state});

  final PairingState state;

  @override
  Widget build(BuildContext context) {
    final till = state.till;

    return Column(
      children: [
        Text(
          till == null
              ? 'Ready to connect'
              : 'Connect this screen to ${till.terminalName}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: Brand.ink),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
          decoration: BoxDecoration(
            color: Brand.panelSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Brand.line, width: 2),
          ),
          child: Column(
            children: [
              const Text(
                'CODE',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 2.4,
                  fontWeight: FontWeight.w700,
                  color: Brand.inkSoft,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                state.identity.code,
                style: const TextStyle(
                  fontSize: 52,
                  height: 1.05,
                  letterSpacing: 9,
                  fontWeight: FontWeight.w700,
                  color: Brand.lime,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'The till is showing a request with this code on it. Check the '
          'numbers match and press Connect there.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14.5, height: 1.45, color: Brand.inkSoft),
        ),
        const SizedBox(height: 10),
        const Text(
          'If it is not on screen, open Settings on the till and choose '
          'Customer display.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, height: 1.4, color: Brand.inkSoft),
        ),
      ],
    );
  }
}

/// The moment after a pairing lands.
///
/// Somebody has just pressed a button on a machine facing the other way. This
/// is the only confirmation they get on this side of the counter, and a screen
/// that went straight to adverts would leave them wondering whether it worked.
class _ConnectedNow extends StatelessWidget {
  const _ConnectedNow({required this.name});

  /// The till's name, or empty during the instant before it is known.
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle, size: 76, color: Brand.lime),
            const SizedBox(height: 22),
            const Text(
              'Connected',
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w700,
                color: Brand.ink,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              name.isEmpty
                  ? 'This screen is now showing the till.'
                  : 'This screen is now showing $name.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, color: Brand.inkSoft),
            ),
            const SizedBox(height: 16),
            const Text(
              'It stays connected through updates and reinstalls.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: Brand.inkSoft),
            ),
          ],
        ),
      ),
    ),
  );
}

/// No ProgramData to meet the till in — which in practice means this build is
/// running somewhere it was never meant to.
class _Unavailable extends StatelessWidget {
  const _Unavailable();

  @override
  Widget build(BuildContext context) => const Text(
    'This screen cannot reach the folder it shares with the till, so it has '
    'no way to be connected on this machine.',
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 15, height: 1.45, color: Brand.inkSoft),
  );
}
