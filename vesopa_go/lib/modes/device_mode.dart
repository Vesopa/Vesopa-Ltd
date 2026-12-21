/// What this Vesopa Go device runs as: the till (EPOS), a Vesopa Kitchen
/// screen, or a customer display, one at a time (owner, 2026-11-03).
///
/// The back office decides (Devices › Vesopa Go devices; vesopa_server
/// go_modes.js). Set to a mode, the device opens in it and cannot change it.
/// Left on "Ask on the device", it shows the three after sign-in and keeps
/// the choice, which a manager can change in Settings.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/api.dart';
import '../data/models.dart' show VenueMode;
import '../data/session.dart';
import '../remote/go_remote.dart';
import '../ui/accent.dart';
import '../ui/appearance.dart';
import '../ui/go_frame.dart';
import '../ui/theme.dart';
import '../ui/tv.dart';

import 'package:vesopa_go/i18n/i18n.dart';
enum DeviceMode {
  epos('EPOS', 'Take orders and payments at the counter and the tables.', Icons.point_of_sale_rounded),
  kitchen('Vesopa Kitchen', 'Show the kitchen its tickets, and mark them done.', Icons.soup_kitchen_rounded),
  display('Customer display', 'Show the customer their bill, adverts and how to pay.', Icons.connected_tv_rounded),
  // A card machine for the venue's tills (2026-11-16, lib/modes/terminal_mode_page.dart).
  terminal('Card terminal', 'Take card payments sent from a till. Nothing is rung up here.', Icons.contactless_rounded);

  const DeviceMode(this.label, this.detail, this.icon);
  final String label;
  final String detail;
  final IconData icon;

  /// What a television can be (owner, 2026-11-19: "keep only the Kitchen
  /// and Customer display for Android TV"): a remote cannot ring up a sale or
  /// take a card, and Google's TV review turns away phone-only screens.
  bool get onTv => this == DeviceMode.kitchen || this == DeviceMode.display;

  /// The modes this device offers: all of them, or on a TV only [onTv]'s.
  static List<DeviceMode> get available => GoDevice.isTv ? values.where((m) => m.onTv).toList() : values;

  /// Whether this mode makes the device itself the card reader, so needs NFC.
  bool get needsNfc => this == DeviceMode.terminal;

  /// The note on a mode the venue's plan does not allow (server go_plan.js).
  static const lockNote = 'Needs a till plan';

  static DeviceMode? parse(String? v) => switch (v) {
        'epos' => DeviceMode.epos,
        'kitchen' => DeviceMode.kitchen,
        'display' => DeviceMode.display,
        'terminal' => DeviceMode.terminal,
        _ => null,
      };
}

@immutable
class DeviceModeState {
  const DeviceModeState({this.mode, this.fixed = false, this.loaded = false, this.locked = const {}});

  /// Null: not chosen yet, so the chooser is shown.
  final DeviceMode? mode;

  /// Set by the back office: not changeable on the device.
  final bool fixed;
  final bool loaded;

  /// Modes shown but locked: a venue registered through Vesopa Go (plan
  /// 'tap') has no Vesopa Kitchen or customer display (owner, 2026-12-12).
  final Set<DeviceMode> locked;

  DeviceModeState copyWith({Set<DeviceMode>? locked}) =>
      DeviceModeState(mode: mode, fixed: fixed, loaded: loaded, locked: locked ?? this.locked);
}

/// The modes [answer] (`GET /api/go/mode`, or the config's `locked_modes`)
/// says are locked for this venue.
Set<DeviceMode> lockedModesFrom(Object? list) =>
    {if (list is List) for (final m in list) ?DeviceMode.parse('$m')};

/// Every mode this venue may not use: what the device-mode answer said, and
/// what the venue's config says (whichever this device has heard).
final lockedModesProvider = Provider<Set<DeviceMode>>((ref) => {
      ...ref.watch(deviceModeProvider.select((s) => s.locked)),
      ...lockedModesFrom(ref.watch(tapProvider.select((s) => s.config.lockedModes)).toList()),
    });

final deviceModeProvider = NotifierProvider<DeviceModeController, DeviceModeState>(DeviceModeController.new);

class DeviceModeController extends Notifier<DeviceModeState> {
  static const _key = 'go_device_mode';
  static const _fixedKey = 'go_device_mode_fixed';
  static const _lockedKey = 'go_device_mode_locked';
  String? _loadedFor;

  @override
  DeviceModeState build() {
    // A manager made this screen a kitchen screen or a customer display from
    // their phone's remote (owner, 2026-11-26): the back office has the new
    // mode already, so read it now and open in it, without a restart.
    GoRemote.listen(_remoteKey);
    ref.onDispose(() => GoRemote.forget(_remoteKey));
    return const DeviceModeState();
  }

  bool _remoteKey(String key) {
    // The screen's colour and Day or Night, from the phone (owner,
    // 2026-11-27: "colors or the theme can be changed from the Vesopa Go
    // mobile app").
    if (key.startsWith('theme:')) {
      unawaited(ref.read(accentProvider.notifier).set(GoPalette.byId(key.substring(6))));
      return true;
    }
    if (key.startsWith('appearance:')) {
      final m = switch (key.substring(11)) { 'dark' => ThemeMode.dark, 'light' => ThemeMode.light, _ => ThemeMode.system };
      unawaited(ref.read(appearanceProvider.notifier).set(m));
      return true;
    }
    if (key != 'mode') return false;
    // Whatever was open over the old screen (settings, a ticket, a dialog)
    // goes first, so the new one is what shows (owner, 2026-11-27: the TV
    // "not changing the display immediately ... screen freeze").
    goNavigator.currentState?.popUntil((r) => r.isFirst);
    unawaited(load(again: true));
    return true;
  }

  /// Read the device's choice and ask the back office, once per venue (and
  /// again when [again]). Offline, the last answer stands.
  bool _loading = false;

  Future<void> load({bool again = false}) async {
    final s = ref.read(tapProvider);
    final office = s.venue?.office ?? '';
    if (_loading || (!again && _loadedFor == office && state.loaded)) return;
    _loading = true;
    try {
      await _load(s, office);
    } finally {
      _loading = false;
    }
  }

  Future<void> _load(TapState s, String office) async {
    _loadedFor = office;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    var mode = DeviceMode.parse(prefs?.getString(_key));
    var fixed = prefs?.getBool(_fixedKey) ?? false;
    var locked = lockedModesFrom(prefs?.getStringList(_lockedKey));
    // A practice venue, or one with no tills, is the till only.
    if (s.demo || s.venue?.mode != VenueMode.connected) {
      state = const DeviceModeState(mode: DeviceMode.epos, loaded: true);
      return;
    }
    // What it ran as last, at once, so a device that starts with no signal
    // opens straight in its mode; the back office's answer follows.
    if (!state.loaded && mode != null && (!GoDevice.isTv || mode.onTv) && !locked.contains(mode)) {
      state = DeviceModeState(mode: mode, fixed: fixed, loaded: true, locked: locked);
    }
    try {
      final r = await ref.read(apiProvider).goMode();
      // An older back office does not say: nothing is locked.
      locked = lockedModesFrom(r['locked']);
      await prefs?.setStringList(_lockedKey, [for (final m in locked) m.name]);
      final server = DeviceMode.parse(r['mode'] as String?);
      fixed = r['fixed'] == true && server != null;
      if (fixed) mode = server;
      // Released by the back office: the device's own last choice stands.
      await prefs?.setBool(_fixedKey, fixed);
      if (mode != null) await prefs?.setString(_key, mode.name);
    } on TapApiError {
      // Offline or an older back office: what this device chose last.
    }
    // A TV set to the till or a card terminal (by the back office, or before
    // TVs were kept to these two) chooses again, between kitchen and display.
    if (GoDevice.isTv && mode != null && !mode.onTv) {
      mode = null;
      fixed = false;
    }
    // A mode this venue's plan does not allow (chosen before the lock): the
    // device chooses again, among what it may run.
    if (mode != null && locked.contains(mode)) {
      mode = null;
      fixed = false;
    }
    final was = state;
    state = DeviceModeState(mode: mode, fixed: fixed, loaded: true, locked: locked);
    // Another mode: nothing of the old one stays on top of the new screen.
    if (was.loaded && was.mode != mode) goNavigator.currentState?.popUntil((r) => r.isFirst);
    if (mode != null) _report(mode);
  }

  /// [lockedModesProvider]'s answer, read here without depending on it (it
  /// depends on this controller).
  Set<DeviceMode> _lockedNow() => {...state.locked, ...lockedModesFrom(ref.read(tapProvider).config.lockedModes.toList())};

  /// Which modes this venue may not use, before a mode is chosen (the first
  /// page after sign-in shows them locked). Offline, the last answer stands.
  Future<void> loadLocks() async {
    try {
      final locked = lockedModesFrom((await ref.read(apiProvider).goMode())['locked']);
      state = state.copyWith(locked: locked);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_lockedKey, [for (final m in locked) m.name]);
    } catch (_) {}
  }

  /// The device's own choice, when the back office leaves it to the device.
  /// A locked mode is never taken (the screens show it locked as well).
  Future<bool> choose(DeviceMode mode) async {
    if (state.fixed || _lockedNow().contains(mode)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, mode.name);
    } catch (_) {}
    state = DeviceModeState(mode: mode, fixed: false, loaded: true, locked: state.locked);
    _report(mode);
    return true;
  }

  /// A manager's change on the device, after their PIN. Told to the back office
  /// first, so the two never disagree, and it also holds when the back office
  /// had set this device: the manager is the one standing at it.
  Future<String?> switchTo(DeviceMode mode) async {
    if (_lockedNow().contains(mode)) return '${mode.label}: ${DeviceMode.lockNote.toLowerCase()}.';
    final s = ref.read(tapProvider.notifier);
    try {
      await ref.read(apiProvider).changeGoMode(s.deviceId, mode.name);
    } on TapApiError catch (e) {
      return e.message;
    }
    await load(again: true);
    return null;
  }

  /// Back to the chooser (Settings › Device mode).
  Future<void> forget() async {
    if (state.fixed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
    state = DeviceModeState(loaded: true, locked: state.locked);
  }

  void _report(DeviceMode mode) {
    if (ref.read(tapProvider).demo) return;
    ref.read(apiProvider).reportGoMode(mode.name).then((_) {}, onError: (Object _) {});
  }
}
