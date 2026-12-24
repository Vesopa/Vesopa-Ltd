/// Links into Go from outside it (owner, 2026-11-18: "Scanning a QR from the
/// TV opening a browser page, I want to use deeplink to the app").
///
/// A screen or TV shows a QR holding https://go.vesopa.com/link/?c=CODE. On a
/// phone or iPad with Go, the camera opens Go itself (iOS universal links:
/// `applinks:go.vesopa.com`; Android verified app links, AndroidManifest.xml),
/// straight at "Connect `<the TV's name>`?" (link_screen_page.dart). Without Go,
/// the same address is a web page that says how to get it.
///
/// The Alexa app does the same with https://play.vesopa.com/alexa/app when
/// somebody enables the Vesopa Play skill (owner, 2026-12-22: "Authenticate
/// using your mobile application"): Go asks "Connect to Alexa?"
/// (pages/play_alexa.dart). Without Go it is the ordinary web sign-in. The
/// answer to Connect Alexa, pressed in Go, comes back to the same address.
///
/// Google Cast opens vesopago://cast/join for a TV that shows Vesopa (Intent to
/// Join, owner, 2026-12-24): CastBridge.kt joins it, and Go opens Vesopa Play.
/// So does the live notification of a TV, touched anywhere but on its buttons:
/// vesopago://play (packages/go_notice).
library;

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/session.dart';
import '../play/cast.dart' show VesopaCast;
import '../play/play_state.dart' show playNowProvider;
import 'go_frame.dart' show goNavigator;
import 'pages/link_screen_page.dart' show connectScreenCode, linkCodeFrom;
import 'pages/play_alexa.dart' show AlexaAllowPage, alexaAnswer, alexaAsk, alexaOnTheWeb, finishAlexa;
import 'pages/play_page.dart' show PlayPage;
import 'tv.dart';
import 'package:vesopa_go/l10n/tr.dart';

class GoLinks extends ConsumerStatefulWidget {
  const GoLinks({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<GoLinks> createState() => _GoLinksState();
}

class _GoLinksState extends ConsumerState<GoLinks> {
  StreamSubscription<Uri>? _links;
  String? _waiting;
  Map<String, String>? _alexa;
  Map<String, String>? _answer;
  bool _join = false;

  @override
  void initState() {
    super.initState();
    // A TV is the screen being connected, never the one connecting.
    if (GoDevice.isTv) return;
    VesopaCast.listen();
    try {
      _links = AppLinks().uriLinkStream.listen(_open, onError: (_) {});
    } catch (_) {
      // No link plugin on this platform (tests, desktop): nothing to hear.
    }
  }

  @override
  void dispose() {
    _links?.cancel();
    super.dispose();
  }

  void _open(Uri uri) {
    // Amazon's answer to Connect Alexa, pressed in Go.
    final answer = alexaAnswer(uri);
    if (answer != null) {
      _answer = answer;
      _tryAlexa();
      return;
    }
    final alexa = alexaAsk(uri);
    if (alexa != null) {
      _alexa = alexa;
      _tryAlexa();
      return;
    }
    if (uri.scheme == 'vesopago' && uri.host == 'cast') {
      _join = uri.path == '/join';
      _tryJoin();
      return;
    }
    if (uri.scheme == 'vesopago' && uri.host == 'play') {
      _join = true;
      _tryJoin();
      return;
    }
    // https://go.vesopa.com/link/?c=CODE (the QR, a universal link), or
    // vesopago://link?c=CODE (the web page handing over when a browser opened
    // the QR anyway: iPad camera, or Safari chosen once for the site).
    final https = uri.host == 'go.vesopa.com' && uri.path.startsWith('/link');
    final own = uri.scheme == 'vesopago' && uri.host == 'link';
    if (!https && !own) return;
    final code = linkCodeFrom(uri.toString());
    if (code == null) return;
    _waiting = code;
    _tryConnect();
  }

  /// Vesopa Play, which finds the TV and shows what is on it, once somebody is
  /// signed on. Already open, it needs no second one.
  void _tryJoin() {
    if (!_join || ref.read(tapProvider).phase != Phase.ready) return;
    _join = false;
    if (ref.read(playNowProvider.notifier).pageOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => goNavigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const PlayPage())));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Once somebody is signed on: connecting a venue is not for whoever finds
  /// the PIN pad open. A device with no venue goes on to the web sign-in.
  void _tryAlexa() {
    final asked = _alexa;
    final answer = _answer;
    if (asked == null && answer == null) return;
    final s = ref.read(tapProvider);
    // The PIN pad may have come up while the Alexa app was open: the answer
    // waits for a clerk (Amazon's code lasts five minutes).
    if (!s.demo && (s.phase == Phase.booting || s.phase == Phase.locked)) return;
    if (answer != null) {
      _answer = null;
      if (!s.demo && s.phase == Phase.ready) unawaited(finishAlexa(ref.read(apiProvider), answer));
    }
    if (asked == null) return;
    _alexa = null;
    if (s.demo || s.phase != Phase.ready) {
      unawaited(alexaOnTheWeb(asked));
      return;
    }
    // After this frame: the PIN pad may be giving way to the first page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      goNavigator.currentState?.push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => AlexaAllowPage(asked: asked)));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Once the device is signed in to its venue (it may be on the PIN pad or
  /// still opening when the link arrives).
  Future<void> _tryConnect() async {
    final code = _waiting;
    if (code == null) return;
    final s = ref.read(tapProvider);
    final context = goNavigator.currentState?.overlay?.context;
    if (context == null) return;
    if (s.demo || (s.phase != Phase.ready && s.phase != Phase.locked)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(tr('Sign in to your venue in Vesopa Go first, then scan the screen\'s code again.')),
      ));
      _waiting = null;
      return;
    }
    _waiting = null;
    await connectScreenCode(context, ref, code);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(tapProvider.select((s) => s.phase), (_, _) {
      if (_waiting != null) unawaited(_tryConnect());
      _tryAlexa();
      _tryJoin();
    });
    return widget.child;
  }
}
