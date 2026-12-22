import 'data/startup_repair.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'config/constants.dart';
import 'data/activity_log.dart';
import 'data/app_update.dart';
import 'platform/kiosk_window.dart';
import 'ui/app.dart';
import 'data/trusted_roots.dart';
import 'l10n/tr.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Vesopa Express: the self-service ordering kiosk.
///
/// Full screen from the first frame, with no way to close or minimise it from
/// the screen -- see platform/kiosk_window.dart. Staff reach Settings by
/// holding the bottom-left corner for three seconds and typing the venue's
/// passcode, and leave from there.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before any request: see data/trusted_roots.dart.
  trustOurServerRoots();
  // The activity log: taps, screens and errors, to a local file and to the
  // back office's Activity Log. See data/activity_log.dart.
  ActivityLog.instance
    ..configure(app: 'express', appVersion: ExpressConfig.version, apiBase: ExpressConfig.resolvedBase)
    ..installErrorHandlers();
  // A Store copy moved to our installer hands its data over here, before
  // anything opens local storage (data/app_update.dart, Handover).
  await Handover.adopt(r'Vesopa EPOS Ltd\Vesopa Express');
  // A preferences file left unreadable by a power cut stops the app at a
  // spinner on every launch; set it aside before anything reads it
  // (data/startup_repair.dart).
  await repairPreferencesIfNeeded(r'Vesopa EPOS Ltd\Vesopa Express');
  // An update somebody chose to take "On next start" runs now, before
  // anything else opens (data/app_update.dart). Returns at once otherwise.
  await Updater.applyPending(ExpressConfig.version);
  // The kiosk's language before the first frame, then the venue's choice as the
  // back office has it (l10n/tr.dart).
  await AppLang.load();
  AppLang.followVenue(
    apiBase: ExpressConfig.resolvedBase,
    token: () async => ExpressConfig.seedToken.isNotEmpty
        ? ExpressConfig.seedToken
        : (await SharedPreferences.getInstance()).getString('express_token'),
  );
  await KioskWindow.lock();
  runApp(const ProviderScope(child: ExpressApp()));
}
