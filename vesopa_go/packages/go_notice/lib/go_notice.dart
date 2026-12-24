/// Vesopa Go's live notification on Android, while a TV shows one of its
/// screens (owner, 2026-12-24). Drawn natively (android/.../LiveNotice.kt), so
/// that its buttons work with Go closed, and a plugin of its own, so that
/// Firebase's background isolate, which has no activity, can draw it too.
///
/// The words come from the app (lib/data/live_cast.dart), in its language.
/// Everywhere but on an Android phone or tablet these do nothing.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class GoNoticeChannel {
  GoNoticeChannel._();

  static const channel = MethodChannel('com.vesopa.go/notice');

  static bool get _here => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Shows it, or changes the one there. False when it is not shown: swiped
  /// away, older than what is there, on a TV, or not allowed.
  static Future<bool> show(Map<String, Object?> notice) async {
    if (!_here) return false;
    try {
      return await channel.invokeMethod<bool>('show', jsonEncode(notice)) ?? false;
    } catch (_) {
      return false; // a build without the plugin: no notification, and nothing breaks
    }
  }

  /// The TV is off: [id] is that one's, [tv] whatever this phone put on a TV of
  /// that name. [at] is when the server said so (0: this phone did).
  static Future<void> over({String? id, String? tv, int at = 0}) async {
    if (!_here) return;
    try {
      await channel.invokeMethod<void>('over', {'id': id, 'tv': tv, 'at': at});
    } catch (_) {}
  }

  /// The screen the TV of [id] shows as far as its notification knows: one of
  /// its buttons may have changed it while Go was closed. Null when there is none.
  static Future<String?> role(String id) async {
    if (!_here) return null;
    try {
      return await channel.invokeMethod<String>('role', id);
    } catch (_) {
      return null;
    }
  }
}
