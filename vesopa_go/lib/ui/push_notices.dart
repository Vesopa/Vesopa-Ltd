/// Notifications while Go is open, and where a tapped one leads
/// (lib/data/go_push.dart has the Firebase side).
///
/// Open, a notification is a snackbar like every other message in Go, with
/// Open when Go has the screen for it. Only of what this device is told as it
/// runs now (data/go_notify.dart): a sale is not for the customer in front of a
/// customer display or a card terminal. Tapped in the phone's tray, it opens
/// that screen: Sales for a sale, refund or void, Reports for the day's
/// takings, the connection page for a till gone offline. Only for a clerk
/// signed on at the counter: on the PIN pad, a kitchen screen or anything
/// else it just brings Go to the front, so a notification is never a way
/// round the PIN.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../counter/ui/reports_page.dart';
import '../counter/ui/sales_page.dart';
import '../data/go_notify.dart';
import '../data/go_push.dart';
import '../data/session.dart';
import '../modes/device_mode.dart';
import 'go_frame.dart' show goNavigator;
import 'pages/connection_page.dart';
import 'tv.dart';
import 'package:vesopa_go/l10n/tr.dart';

class GoNotices extends ConsumerStatefulWidget {
  const GoNotices({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<GoNotices> createState() => _GoNoticesState();
}

class _GoNoticesState extends ConsumerState<GoNotices> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    GoPush.attach(onForeground: _show, onOpened: _open);
    WidgetsBinding.instance.addObserver(this);
    GoNotify.choices.addListener(_signedIn);
    unawaited(GoNotify.load());
    // Already signed in from an earlier day: sign the phone up again (a new
    // FCM token, a reinstall), without asking anything on a cold start.
    WidgetsBinding.instance.addPostFrameCallback((_) => _signedIn());
  }

  @override
  void dispose() {
    GoNotify.choices.removeListener(_signedIn);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Perhaps back from the phone's own settings, where Go may notify now; and a
  /// switch the server did not hear of goes to it again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _signedIn();
  }

  /// Not a TV on the wall, not the demo: a phone or tablet in a venue.
  bool get _wanted => !GoDevice.isTv && !ref.read(tapProvider).demo;

  void _signedIn({bool ask = false}) {
    if (!mounted || !_wanted) return;
    final phase = ref.read(tapProvider).phase;
    if (phase != Phase.setup && phase != Phase.locked && phase != Phase.ready) return;
    final mode = ref.read(notifyModeProvider);
    unawaited(GoPush.signedIn(
      ref.read(apiProvider),
      // The EPOS's question. A kitchen's waits for its switch, and a screen that
      // faces the customer never asks.
      ask: ask && phase == Phase.ready && mode == DeviceMode.epos,
      device: ref.read(tapProvider.notifier).deviceId,
      mode: mode,
    ));
  }

  /// The screen this kind of notice opens, if Go has one.
  (String, Widget)? _pageFor(String kind) => switch (kind) {
        'sales' || 'refunds' => (tr('Receipts'), const SalesPage()),
        'daily' => (tr('Reports'), const ReportsPage()),
        'offline' => ('', const ConnectionPage()),
        _ => null,
      };

  // Beside tills a device may be a kitchen or display screen instead.
  bool get _atCounter => ref.read(tapProvider).phase == Phase.ready && ref.read(notifyModeProvider) == DeviceMode.epos;

  void _open(GoNotice n) {
    if (!mounted || !_atCounter) return;
    final page = _pageFor(n.kind);
    final nav = goNavigator.currentState;
    if (page == null || nav == null) return;
    final (title, body) = page;
    nav.push(MaterialPageRoute<void>(
      // ConnectionPage is a whole page; Receipts and Reports are bodies, opened
      // as the counter's own menu opens them.
      builder: (_) => title.isEmpty ? body : Scaffold(appBar: AppBar(title: Text(title)), body: body),
    ));
  }

  void _show(GoNotice n) {
    if (!mounted || !GoNotify.wanted(n.kind, ref.read(notifyModeProvider))) return;
    // The kitchen's board fills the screen with a new ticket and chimes itself.
    if (n.kind == GoNotify.kitchen) return;
    final context = goNavigator.currentState?.overlay?.context;
    if (context == null) return;
    final text = [n.title, n.body].where((s) => s.isNotEmpty).join('\n');
    if (text.isEmpty) return;
    final canOpen = _atCounter && _pageFor(n.kind) != null;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        action: canOpen ? SnackBarAction(label: tr('Open'), onPressed: () => _open(n)) : null,
      ));
  }

  @override
  Widget build(BuildContext context) {
    // Asked when a clerk signs on: after sign-in, never on a cold start. The venue
    // may be changed on the PIN pad, with no other phase between the two.
    ref.listen(tapProvider.select((s) => (s.phase, s.venue?.office)), (prev, next) {
      if (prev != next) _signedIn(ask: true);
    });
    // What it runs as was found out, or changed: it is told other things now.
    ref.listen(notifyModeProvider, (prev, next) {
      if (prev != next && next != null) _signedIn(ask: true);
    });
    return widget.child;
  }
}
