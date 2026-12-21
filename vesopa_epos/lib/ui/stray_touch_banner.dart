import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;

import '../data/activity_log.dart';
import '../data/customer_display_control.dart';

import 'package:vesopa_epos/i18n/i18n.dart';
/// "Touches are going to the customer screen", over everything, idle screen
/// included.
///
/// Pontardawe RFC's lounge till, 2026-11-30: after a few quiet minutes the
/// till took no touches (a Windows beep on each one) while TeamViewer's mouse
/// worked, and only a restart helped. On a PC with a second monitor (the
/// customer display), Windows can map the touchscreen onto that monitor when
/// the screens sleep and come back: every touch then lands on the customer
/// display. The till and display now keep their screens awake, which is what
/// stops it happening; this says so plainly if it happens anyway, so nobody
/// switches the till off mid-service.
///
/// The display (1.7.13+) reports the last touch it had while customers are not
/// meant to touch it; any such touch was meant for this till. Read from the
/// display's status file every few seconds (same PC, which is the only case
/// where the till's touchscreen can be mapped onto the display). Takes no
/// touches itself, except its own button, which a mouse can press.
class StrayTouchBanner extends StatefulWidget {
  const StrayTouchBanner({super.key});

  /// The last pointer down on this till (main.dart's root listener).
  static DateTime lastTillTouch = DateTime.now();

  @override
  State<StrayTouchBanner> createState() => _StrayTouchBannerState();
}

class _StrayTouchBannerState extends State<StrayTouchBanner> {
  Timer? _timer;
  DateTime? _strayAt;
  DateTime? _logged;
  bool _hidden = false;

  static const _recent = Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      _timer = Timer.periodic(const Duration(seconds: 4), (_) => _read());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    final status = await readDisplayStatus();
    if (!mounted) return;
    final at = status?.strayTouchAt;
    // Meant for the till when customers may not touch the display at all, or
    // when the till itself has had nothing for a while as the display is
    // being touched (a customer tapping a touch-enabled display while staff
    // use the till never counts).
    final now = DateTime.now();
    final tillQuiet = now.difference(StrayTouchBanner.lastTillTouch) > _recent;
    final fresh = status != null &&
        status.isLive &&
        at != null &&
        now.difference(at).abs() < _recent &&
        (!status.touch || tillQuiet);
    final next = fresh ? at : null;
    if (next != _strayAt) {
      if (next != null && (_logged == null || next.difference(_logged!).inMinutes >= 5)) {
        _logged = next;
        ActivityLog.instance.record('touch_on_customer_display',
            detail: 'touches reached the customer display: touchscreen mapped to the wrong monitor');
      }
      if (next == null) _hidden = false;
      setState(() => _strayAt = next);
    }
  }

  Future<void> _fix() async {
    try {
      // Windows' own "which screen is the touchscreen" setup (Tablet PC
      // Settings > Setup > Touch input): touch this screen when it asks.
      await Process.start('MultiDigiMon.exe', const ['-touch'], mode: ProcessStartMode.detached);
    } catch (_) {
      try {
        await Process.start('control.exe', const ['/name', 'Microsoft.TabletPCSettings'], mode: ProcessStartMode.detached);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_strayAt == null || _hidden) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topCenter,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Material(
            color: const Color(0xF2B00020),
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.touch_app, color: Colors.white, size: 32),
                    const SizedBox(width: 14),
                    const Flexible(
                      child: Text(
                        'Touches are going to the customer screen. Windows has put this '
                        'touchscreen on the wrong monitor. With a mouse, press Fix touch '
                        'screen and touch this screen when Windows asks (then Enter). '
                        'Restarting the PC also fixes it.',
                        style: TextStyle(color: Colors.white, fontSize: 16, height: 1.35, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFFB00020)),
                      onPressed: _fix,
                      child: const Text('Fix touch screen'),
                    ),
                    IconButton(
                      tooltip: tr('Hide'),
                      color: Colors.white,
                      onPressed: () => setState(() => _hidden = true),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
