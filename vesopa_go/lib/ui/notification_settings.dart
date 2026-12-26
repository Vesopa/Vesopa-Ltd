/// The notification switches, as rows for a card in Settings (owner,
/// 2026-12-25): on the EPOS in Vesopa Go's own Settings (counter/ui/shell.dart),
/// on a kitchen screen in the sheet behind the manager's PIN
/// (modes/mode_settings.dart). Which ones follow what the device runs as
/// (data/go_notify.dart).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../data/go_live.dart';
import '../data/go_notify.dart';
import '../data/go_push.dart';
import '../data/session.dart';
import '../modes/device_mode.dart';
import '../play/cast.dart';
import 'theme.dart';
import 'tv.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Whether the phone lets Go notify: read again each time Go comes back to the
/// screen, as it may have been changed in the phone's own settings.
final notifyAccessProvider = FutureProvider.autoDispose<NotifyAccess>((ref) {
  final life = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(life.dispose);
  return GoPush.access();
});

/// The state of the switches in a few words, for the row that leads to them.
String notificationSummary(WidgetRef ref) {
  if (GoDevice.isTv) return tr('None on a TV');
  if (ref.watch(tapProvider.select((s) => s.demo))) return tr('None in the demo');
  final mode = ref.watch(notifyModeProvider);
  final on = ref.watch(notifyChoicesProvider);
  final access = ref.watch(notifyAccessProvider).value;
  switch (mode) {
    case null:
      return '';
    case DeviceMode.display:
      return tr('None on a customer display');
    case DeviceMode.terminal:
      return tr('None on a card terminal');
    case DeviceMode.epos || DeviceMode.kitchen when access == NotifyAccess.none:
      return tr('Not available on this device');
    case DeviceMode.epos || DeviceMode.kitchen when access == NotifyAccess.blocked:
      return tr('Off in this device\'s own settings');
    case DeviceMode.kitchen:
      return on[GoNotify.kitchen]! ? tr('Kitchen orders: on') : tr('Kitchen orders: off');
    case DeviceMode.epos:
      final n = GoNotify.byMode[mode]!.where((k) => on[k]!).length;
      return n == 0 ? tr('EPOS: off') : tr('EPOS: {0} on', [n]);
  }
}

/// The rows alone: no card and no title.
class NotificationRows extends ConsumerWidget {
  const NotificationRows({super.key});

  /// Each switch's name, and what it is about.
  static (String, String) _words(String kind) => switch (kind) {
        'sales' => (tr('Sales'), tr('Money taken on a till or in Vesopa Go')),
        'refunds' => (tr('Refunds and voids'), tr('Money given back, and items taken off a bill')),
        'orders' => (tr('New orders'), tr('Online, table and kiosk')),
        'offline' => (tr('Till or Vesopa Reader offline'), tr('When one has gone quiet')),
        'daily' => (tr('Day\'s takings'), tr('The day in one line, late in the evening')),
        GoNotify.kitchen => (tr('Kitchen orders'), tr('Each new order, and when it is ready, also while this device is locked')),
        _ => (tr('On the TV'), tr('What this device put on a TV, with buttons to change or stop it')),
      };

  static Future<void> _turn(WidgetRef ref, String kind, bool on) async {
    // On only when the phone lets Go notify: a kitchen screen is asked here.
    if (!on || await GoPush.allow()) await GoNotify.set(kind, on);
    if (kind == GoNotify.tv) unawaited(VesopaCast.live?.tell());
    if (on && ref.context.mounted) ref.invalidate(notifyAccessProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(notifyChoicesProvider);
    final mode = ref.watch(notifyModeProvider);
    final demo = ref.watch(tapProvider.select((s) => s.demo));
    if (GoDevice.isTv) return _line(context, tr('A TV gets no notifications.'));
    if (demo) return _line(context, tr('No notifications in the demo.'));
    final access = ref.watch(notifyAccessProvider).value;
    final may = access != NotifyAccess.blocked && access != NotifyAccess.none;
    return ValueListenableBuilder(
      valueListenable: VesopaCast.phase,
      builder: (context, _, _) {
        final kinds = [
          ...?GoNotify.byMode[mode],
          // Only while a TV shows what this device put on it.
          if (VesopaCast.on != null) GoNotify.tv,
        ];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (access == NotifyAccess.blocked && kinds.isNotEmpty)
            ListTile(
              key: const ValueKey('notify-blocked'),
              leading: const Icon(Icons.notifications_off_rounded, color: Tp.amber),
              title: Text(tr('Notifications are off in this device\'s own settings')),
              // Under the words: beside them, big letters leave these no room.
              // Read again when Go comes back to the screen (notifyAccessProvider).
              subtitle: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48)),
                  onPressed: openAppSettings,
                  child: Text(tr('Settings')),
                ),
              ),
            ),
          if (access == NotifyAccess.none && kinds.isNotEmpty) _line(context, tr('Notifications are not available on this device.')),
          for (final kind in kinds)
            SwitchListTile(
              key: ValueKey('notify-$kind'),
              title: Text(_words(kind).$1),
              subtitle: Text(_words(kind).$2),
              value: on[kind]!,
              onChanged: may ? (v) => _turn(ref, kind, v) : null,
            ),
          if (mode == DeviceMode.epos)
            // Named here too, so that whoever looks for it finds where it is.
            ListTile(
              textColor: context.goMuted,
              title: Text(tr('Kitchen orders')),
              subtitle: Text(tr('These come only to a device running as Vesopa Kitchen. This one runs as EPOS.')),
            ),
          if (mode == DeviceMode.display || mode == DeviceMode.terminal) _line(context, tr('No notifications here: this screen faces the customer.')),
          if (mode == null) _line(context, tr('Choose what this device runs as first.')),
          // Apple tells a box's own token only to an app that is still open.
          if (defaultTargetPlatform == TargetPlatform.iOS && !GoLive.instance.none && (kinds.contains(GoNotify.kitchen) || kinds.contains(GoNotify.tv)))
            _line(context, tr('Leave Vesopa Go open in the background. If you swipe it away, the Lock Screen box cannot change.')),
        ]);
      },
    );
  }

  static Widget _line(BuildContext context, String words) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Text(words, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.goMuted)),
      );
}
