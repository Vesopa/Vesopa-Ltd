import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/widgets.dart';
import '../state/staff_state.dart';

/// The signed-in token; only read under a signed-in Restaurant mode.
String staffToken(WidgetRef ref) => ref.read(staffProvider).value?.token ?? '';

/// The token once the stored session has been read (a screen's first load
/// can run before that).
Future<String> staffTokenNow(WidgetRef ref) async => (await ref.read(staffProvider.future)).token ?? '';

/// Whether an error means this person can no longer use Restaurant mode.
bool endsSession(Object e) =>
    e is ApiException && (e.status == 401 || (e.status == 403 && e.body['signed_out'] == true));

/// Runs a staff action: a refused session signs out, anything else is shown
/// in words. Returns true when it worked.
Future<bool> staffDo(BuildContext context, WidgetRef ref, Future<void> Function() action, {String? done}) async {
  try {
    await action();
    if (done != null && context.mounted) showMessage(context, done);
    return true;
  } on ApiException catch (e) {
    if (endsSession(e)) {
      await ref.read(staffProvider.notifier).expired();
      return false;
    }
    if (context.mounted) showMessage(context, e.message, error: true);
    return false;
  }
}

/// Reads [load] now and every [every] while on screen and the app is open.
mixin Polling<T extends ConsumerStatefulWidget> on ConsumerState<T>, WidgetsBindingObserver {
  Timer? _timer;
  // Which read is the latest. A pull-to-refresh or a resume while a read is
  // still out used to leave two timers running, each re-arming itself: the
  // screen then asked twice as often, and again for every overlap.
  int _generation = 0;
  bool _paused = false;
  Duration get every => const Duration(seconds: 10);
  Future<void> load();

  void startPolling() {
    WidgetsBinding.instance.addObserver(this);
    _tick();
  }

  Future<void> _tick() async {
    _timer?.cancel();
    final mine = ++_generation;
    await load();
    if (mounted && !_paused && mine == _generation) _timer = Timer(every, _tick);
  }

  Future<void> refreshNow() => _tick();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _paused = false;
      _tick();
    } else if (state == AppLifecycleState.paused) {
      _paused = true;
      _timer?.cancel();
    }
  }

  void stopPolling() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _timer?.cancel();
  }
}

Future<void> callNumber(BuildContext context, String phone) async {
  final ok = await launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^0-9+]'), '')));
  if (!ok && context.mounted) showMessage(context, 'This phone cannot make calls.', error: true);
}

/// Directions in the phone's own maps app: by the point when the postcode
/// was found, otherwise by the address.
Future<void> openDirections(BuildContext context, {double? lat, double? lng, required String address}) async {
  final dest = lat != null && lng != null ? '$lat,$lng' : address;
  final url = Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'destination': dest, 'travelmode': 'driving'});
  final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) showMessage(context, 'Could not open maps.', error: true);
}

String ago(DateTime? t) {
  if (t == null) return '';
  final m = DateTime.now().difference(t).inMinutes;
  if (m < 1) return 'just now';
  if (m < 60) return '$m min ago';
  final h = m ~/ 60;
  return '${h}h ${m % 60}m ago';
}

/// Asks for a short reason; null when cancelled.
Future<String?> askReason(BuildContext context, {required String title, required String hint, required String action, bool required = true}) async {
  final text = await showDialog<String>(
    context: context,
    builder: (_) => TextPromptDialog(
      title: title,
      hint: hint,
      action: action,
      cancel: 'Back',
      maxLength: 300,
      multiline: true,
      check: required ? (t) => t.trim().isEmpty ? 'Please say why.' : null : null,
    ),
  );
  return text?.trim();
}

/// A segmented switch on the black app bar: white on black, so the side not
/// chosen can still be read.
final onDarkSegments = SegmentedButton.styleFrom(
  backgroundColor: Brand.black,
  foregroundColor: Brand.white,
  selectedForegroundColor: Brand.black,
  selectedBackgroundColor: Brand.cream,
  side: const BorderSide(color: Brand.latte),
  visualDensity: VisualDensity.compact,
);
