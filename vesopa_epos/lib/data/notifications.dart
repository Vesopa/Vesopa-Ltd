/// Windows toasts on the till, and who is allowed to set one off.
///
/// WHY A TILL WANTS ONE AT ALL
///
/// It already has notifications of its own — the cards that slide in from the
/// side, in `ui/dinein_toasts.dart` — and those are better than a Windows toast
/// for the case they were built for: they carry Accept and Cancel, and they do
/// not disappear. But they are only ever seen by somebody looking at the till.
/// A clerk who has minimised it to do a stock count, or who is on the second
/// monitor with the back office open, sees nothing at all, and the venue asked
/// for "Microsoft native notifications should be added to every apps". A
/// Windows toast is the one thing that reaches somebody who is not looking at
/// this window.
///
/// So they are complementary, not alternatives: the in-app card is the one you
/// act on, and the toast is the one that makes you look.
///
/// THE RULE
///
///     effective = notify_master AND <the event's column> AND <local toggle>
///
/// Every AND, no OR. The back office can silence a class of notification for
/// every machine in the building; a machine can opt out of what it is allowed;
/// neither can switch on what the other has switched off. Stated identically
/// in the kitchen app and in schema_till_notifications.sql, because three
/// copies of a rule that drift are worse than no rule.
///
/// Since 2026-12-11 there is a third AND, the terminal's own "Windows
/// notifications" switches ([WindowsNotifyPrefs], Settings on the till), which
/// also cover what other tills do: refunds rung elsewhere, and sales if
/// somebody asks for them (`till_activity_toasts.dart`).
///
/// WINDOWS ONLY
///
/// A toast is shown on Windows and nowhere else. On Android, macOS or in a
/// test, [AppNotifications.show] quietly does nothing; the rule in
/// [AppNotifications.allows] still answers, so it can be tested anywhere.
library;

import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:flutter/foundation.dart';
// Why this package, and not local_notifier (which the till used until
// 2026-12-11) or the whole of flutter_local_notifications:
//
//  * local_notifier wraps WinToast, has not had a release since April 2024,
//    and makes itself known to Windows by writing a Start menu shortcut. A
//    Store (MSIX) till cannot do that: the package's writes to the Start menu
//    folder are kept inside the package, Windows never sees the shortcut, and
//    whether a toast appears at all was down to luck.
//  * flutter_local_notifications_windows is the Windows half of the most used
//    notifications plugin, kept up to date (4.0.1, November 2026). It asks
//    Windows whether the app has a package identity: inside the Store package
//    it uses that identity, outside it (a till run from the installer or
//    `flutter run`) it registers the AUMID below itself. One code path for both.
//  * Only the Windows half is named, deliberately. The full plugin brings an
//    Android part that needs core library desugaring switched on in Gradle and
//    a manifest receiver, for a feature the Android till does not have. This
//    one is plain Dart plus a DLL built on Windows; on every other platform it
//    is never loaded (see [AppNotifications.init]).
import 'package:flutter_local_notifications_windows/flutter_local_notifications_windows.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// What the back office says this venue's tills may do.
///
/// Field names are the columns on `epos_till_settings`, so the mapping is one
/// line each and there is nothing to get wrong in the middle.
@immutable
class NotifyPolicy {
  const NotifyPolicy({
    this.master = true,
    this.tillDineInNew = true,
    this.tillSound = true,
  });

  /// One tick that silences every terminal in the building.
  final bool master;

  /// A customer has ordered from a QR code.
  final bool tillDineInNew;

  /// Whether a toast may make a noise, decided separately from whether it may
  /// appear: a bar with music on wants the light and not the chime.
  final bool tillSound;

  static const standard = NotifyPolicy();

  factory NotifyPolicy.fromSettings(Map<String, Object?> row) {
    bool on(String key) {
      final v = row[key];
      if (v == null) return true;
      if (v is bool) return v;
      if (v is num) return v != 0;
      return '$v' == '1' || '$v'.toLowerCase() == 'true';
    }

    return NotifyPolicy(
      master: on('notify_master'),
      tillDineInNew: on('notify_till_dinein_new'),
      tillSound: on('notify_till_sound'),
    );
  }
}

/// What this terminal decides for itself.
@immutable
class NotifyLocal {
  const NotifyLocal({this.enabled = true, this.sound = true});

  final bool enabled;
  final bool sound;

  NotifyLocal copyWith({bool? enabled, bool? sound}) =>
      NotifyLocal(enabled: enabled ?? this.enabled, sound: sound ?? this.sound);
}

/// This terminal's "Windows notifications" switches (Settings on the till).
///
/// Stored on the machine, like the order alerts beside them, for the same
/// reason: the bar till facing customers and the manager's till in the office
/// want different answers, and the person who wants it changed is standing at
/// the till, not at the back office.
///
/// The defaults are the owner's (2026-12-11): orders and refunds on, sales off.
/// An order is somebody waiting; a refund is money going out, which a manager
/// wants to hear about wherever they are. A sale on another till is good news
/// but, on a busy night, one every few seconds: only on if somebody asks.
@immutable
class WindowsNotifyPrefs {
  const WindowsNotifyPrefs({
    this.enabled = true,
    this.orders = true,
    this.refunds = true,
    this.sales = false,
  });

  /// Every Windows notification from this till, of any kind.
  final bool enabled;

  /// New orders from a table's QR code, Vesopa Go or a kiosk.
  final bool orders;

  /// Refunds (and voids, when the server says) rung on another till.
  final bool refunds;

  /// Sales taken on another till: "£4.05 in".
  final bool sales;

  WindowsNotifyPrefs copyWith({
    bool? enabled,
    bool? orders,
    bool? refunds,
    bool? sales,
  }) => WindowsNotifyPrefs(
    enabled: enabled ?? this.enabled,
    orders: orders ?? this.orders,
    refunds: refunds ?? this.refunds,
    sales: sales ?? this.sales,
  );
}

/// Reads once at start, writes on change: the same shape as UpdatePrefsStore.
class WindowsNotifyPrefsStore extends Notifier<WindowsNotifyPrefs> {
  static const _k = 'till.win_notify_';

  @override
  WindowsNotifyPrefs build() {
    unawaited(_load());
    return const WindowsNotifyPrefs();
  }

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      state = WindowsNotifyPrefs(
        enabled: p.getBool('${_k}enabled') ?? true,
        orders: p.getBool('${_k}orders') ?? true,
        refunds: p.getBool('${_k}refunds') ?? true,
        sales: p.getBool('${_k}sales') ?? false,
      );
    } catch (_) {
      // Preferences that will not open leave the defaults, which are the ones
      // a till wants. Nothing about selling depends on this.
    }
  }

  Future<void> set({bool? enabled, bool? orders, bool? refunds, bool? sales}) async {
    state = state.copyWith(
      enabled: enabled,
      orders: orders,
      refunds: refunds,
      sales: sales,
    );
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('${_k}enabled', state.enabled);
      await p.setBool('${_k}orders', state.orders);
      await p.setBool('${_k}refunds', state.refunds);
      await p.setBool('${_k}sales', state.sales);
    } catch (_) {
      // Applied for this session, which is what the person who pressed it sees.
    }
  }
}

final windowsNotifyPrefsProvider =
    NotifierProvider<WindowsNotifyPrefsStore, WindowsNotifyPrefs>(
      WindowsNotifyPrefsStore.new,
    );

/// What a toast is about.
enum NotifyKind {
  dineInOrder,

  /// Paid at a Vesopa Express kiosk. Its own tick lives on the Express
  /// settings (`notify_till`), and a feed with that off raises nothing to
  /// announce, so only the master switch and this terminal are asked here.
  expressOrder,

  /// A refund or void rung on another till: money going out.
  refund,

  /// A sale taken on another till: money coming in.
  sale,
}

/// Shows toasts, or does not. Never throws.
///
/// A toast is the least important thing this application does — it sells food
/// and takes money — so a notification API that is unavailable, unregistered
/// or refused by Focus Assist costs a clerk nothing at all. Focus Assist (Do
/// not disturb) needs nothing from us: Windows holds the toast back itself and
/// puts it in the notification centre.
class AppNotifications {
  AppNotifications({this.appName = 'Vesopa EPOS'});

  final String appName;

  /// Who Windows thinks is sending the toast, when the till is NOT running
  /// from the Store package (the installer build, or `flutter run`). Inside
  /// the package Windows uses the package's own identity and ignores this.
  ///
  /// Company.Product.Part, as Windows asks. Never change it: Windows keeps a
  /// venue's "allow notifications from" choice against this name, and a new
  /// name would be a new app as far as Settings > Notifications is concerned.
  static const appUserModelId = 'Vesopa.EPOS.Till';

  /// The COM class Windows calls when a toast is clicked. The same GUID is
  /// `msix_config.toast_activator.clsid` in pubspec.yaml: the Store package
  /// declares it, and this process registers itself as it while it runs, so
  /// a click reaches this window rather than starting a second till.
  /// Never change one without the other.
  static const toastActivatorGuid = '9c09f954-98be-41f1-8392-2110e6a6af10';

  /// One plugin for the whole process, however many times the provider that
  /// owns an [AppNotifications] is rebuilt (every settings refetch rebuilds
  /// it): Windows only wants to be told who we are once.
  static FlutterLocalNotificationsWindows? _plugin;
  static Future<bool>? _starting;

  /// Toast ids. Windows uses the id as the toast's tag: showing another with
  /// the same id replaces the first in the notification centre, which is what
  /// a running total wants ([showReplacing]) and what nothing else should get.
  static int _nextId = 1000;

  NotifyPolicy policy = NotifyPolicy.standard;
  NotifyLocal local = const NotifyLocal();
  WindowsNotifyPrefs windows = const WindowsNotifyPrefs();

  Future<bool> init() {
    if (kIsWeb || !Platform.isWindows) return Future.value(false);
    return _starting ??= _start();
  }

  Future<bool> _start() async {
    try {
      final plugin = FlutterLocalNotificationsWindows();
      final ok = await plugin.initialize(
        settings: WindowsInitializationSettings(
          appName: appName,
          appUserModelId: appUserModelId,
          guid: toastActivatorGuid,
          iconPath: _iconPath(),
        ),
        onDidReceiveNotificationResponse: (_) => unawaited(_bringToFront()),
      );
      if (ok) _plugin = plugin;
      return ok;
    } catch (e) {
      debugPrint(tr('Notifications unavailable: {0}', [e]));
      return false;
    }
  }

  /// The Vesopa mark beside the toast, for the till run outside the Store
  /// package (the package's own logo is used inside it). Shipped already as a
  /// Flutter asset, so there is nothing new to bundle; null, and Windows'
  /// plain icon, if it is not where it should be.
  static String? _iconPath() {
    try {
      final exe = File(Platform.resolvedExecutable).parent.path;
      final icon = '$exe\\data\\flutter_assets\\assets\\brand\\512x512.png';
      return File(icon).existsSync() ? icon : null;
    } catch (_) {
      return null;
    }
  }

  /// A toast was clicked: the till comes to the front.
  ///
  /// It is a kiosk window that cannot be minimised, so "to the front" is all
  /// there is to do — over the back office, a stock spreadsheet or whatever
  /// else somebody had open on the same PC.
  static Future<void> _bringToFront() async {
    try {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {
      // A window that will not come forward is still a till that works.
    }
  }

  bool allows(NotifyKind kind) {
    if (!policy.master || !windows.enabled) return false;
    return switch (kind) {
      NotifyKind.dineInOrder =>
        local.enabled && policy.tillDineInNew && windows.orders,
      NotifyKind.expressOrder => local.enabled && windows.orders,
      NotifyKind.refund => windows.refunds,
      NotifyKind.sale => windows.sales,
    };
  }

  bool get audible => policy.tillSound && local.sound;

  Future<void> show(
    NotifyKind kind, {
    required String title,
    required String body,
    bool? silent,
  }) => _show(kind, title: title, body: body, silent: silent, id: _nextId++);

  /// Like [show], but replaces the last toast shown with the same [slot]
  /// rather than adding another, so a running "3 sales £12.40 in" is one line
  /// in the notification centre, not one per minute.
  Future<void> showReplacing(
    NotifyKind kind,
    int slot, {
    required String title,
    required String body,
    bool? silent,
  }) => _show(kind, title: title, body: body, silent: silent, id: slot);

  Future<void> _show(
    NotifyKind kind, {
    required String title,
    required String body,
    required int id,
    bool? silent,
  }) async {
    if (!allows(kind)) return;
    if (!await init()) return;
    final plugin = _plugin;
    if (plugin == null) return;

    try {
      final quiet = silent ?? !audible;
      await plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: quiet
            ? WindowsNotificationDetails(audio: WindowsNotificationAudio.silent())
            : null,
      );
    } catch (e) {
      debugPrint(tr('Notification failed: {0}', [e]));
    }
  }
}
