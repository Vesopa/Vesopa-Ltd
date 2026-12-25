/// Notifications while Go is open, and where a tapped one leads
/// (lib/data/go_push.dart has the Firebase side).
///
/// Open, a notification is a snackbar like every other message in Go, with
/// Open when Go has the screen for it. Tapped in the phone's tray, it opens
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
import '../data/go_push.dart';
import '../data/models.dart' show VenueMode;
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

class _GoNoticesState extends ConsumerState<GoNotices> {
  @override
  void initState() {
    super.initState();
    GoPush.attach(onForeground: _show, onOpened: _open);
    // Already signed in from an earlier day: sign the phone up again (a new
    // FCM token, a reinstall), without asking anything on a cold start.
    WidgetsBinding.instance.addPostFrameCallback((_) => _signedIn(ref.read(tapProvider).phase, ask: false));
  }

  /// Not a TV on the wall, not the demo: a phone or tablet in a venue.
  bool get _wanted => !GoDevice.isTv && !ref.read(tapProvider).demo;

  void _signedIn(Phase phase, {required bool ask}) {
    if (!_wanted) return;
    if (phase != Phase.setup && phase != Phase.locked && phase != Phase.ready) return;
    unawaited(GoPush.signedIn(ref.read(apiProvider), ask: ask));
  }

  /// The screen this kind of notice opens, if Go has one.
  (String, Widget)? _pageFor(String kind) => switch (kind) {
        'sales' || 'refunds' => (tr('Receipts'), const SalesPage()),
        'daily' => (tr('Reports'), const ReportsPage()),
        'offline' => ('', const ConnectionPage()),
        _ => null,
      };

  bool get _atCounter {
    final s = ref.read(tapProvider);
    if (s.phase != Phase.ready) return false;
    // Beside tills a device may be a kitchen or display screen instead.
    if (s.venue?.mode == VenueMode.connected && !s.demo) {
      return ref.read(deviceModeProvider).mode == DeviceMode.epos;
    }
    return true;
  }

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
    if (!mounted) return;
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
    ref.listen(tapProvider.select((s) => s.phase), (prev, next) {
      // Asked when a clerk signs on: after sign-in, never on a cold start.
      if (prev != next) _signedIn(next, ask: next == Phase.ready);
    });
    return widget.child;
  }
}
