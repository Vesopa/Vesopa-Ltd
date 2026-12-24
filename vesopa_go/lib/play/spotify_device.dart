// Vesopa Play on this phone or iPad (owner, 2026-12-19): Spotify's official
// SDK (App Remote, package spotify_sdk) connects to the Spotify app installed
// on this device. The first time, the Spotify app asks the person to allow
// Vesopa Play (no password typed into Go); after that the device plays the
// venue's music through the Spotify app, and it shows in the speaker list
// like any Spotify Connect speaker, so the till and other Go devices can
// steer it too.
//
// Spotify gives no SDK that plays inside another app, so the Spotify app must
// be installed; Spotify shows its own lock-screen controls.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:spotify_sdk/spotify_sdk.dart';

import '../config/constants.dart' show spotifyClientId, spotifySdkRedirect;
import 'package:vesopa_go/l10n/tr.dart';

class SpotifyOnDevice {
  SpotifyOnDevice._();

  static bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// Whether the Spotify app is on this device (Android can tell; iOS answers
  /// by trying).
  static Future<bool> installed() async {
    if (!supported) return false;
    if (defaultTargetPlatform == TargetPlatform.iOS) return true;
    try {
      return await SpotifySdk.isSpotifyInstalled();
    } catch (_) {
      return true;
    }
  }

  /// Stands in for the Spotify app in tests.
  @visibleForTesting
  static Future<String?> Function(String uri)? debugConnect;

  /// The Spotify app on this device is playing now, whoever's account it has.
  static Future<bool> playing() async {
    if (!supported || debugConnect != null) return false;
    try {
      final s = await SpotifySdk.getPlayerState().timeout(const Duration(seconds: 3));
      return s != null && !s.isPaused && s.track != null;
    } catch (_) {
      return false;
    }
  }

  /// Connect to the Spotify app and make this device play. [uri] chooses what
  /// starts (empty: the last song), as Spotify's iOS app always starts playing
  /// when it is woken.
  static Future<String?> connect({String uri = ''}) async {
    if (debugConnect != null) return debugConnect!(uri);
    if (!supported) return tr('Spotify on this device needs Android, iPhone or iPad.');
    try {
      final ok = await SpotifySdk.connectToSpotifyRemote(
        clientId: spotifyClientId,
        redirectUrl: spotifySdkRedirect,
        spotifyUri: uri,
        playerName: 'Vesopa Go',
        scope: 'app-remote-control,user-modify-playback-state,user-read-playback-state,user-read-currently-playing',
      );
      return ok ? null : tr('Spotify did not connect. Open the Spotify app once and try again.');
    } catch (e) {
      final text = '$e';
      if (text.contains('NotInstalled') || text.toLowerCase().contains('not installed')) {
        return tr('Install the Spotify app on this device first, then try again.');
      }
      if (text.contains('UserNotAuthorized') || text.contains('AUTHENTICATION')) {
        return tr('Spotify was not allowed. Try again and choose Agree in the Spotify app.');
      }
      return tr('Spotify did not connect: {0}', [text]);
    }
  }

  static const _signIn = MethodChannel('com.vesopa.go/spotify');

  /// Whether there is a Spotify app here to ask ([askApp]).
  static Future<bool> canAskApp() async {
    if (!supported) return false;
    try {
      return await _signIn.invokeMethod<bool>('installed') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Asks the Spotify app on this device to connect the venue's account
  /// (owner, 2026-12-23: "Spotify should be connected using the app"), and
  /// gives back the code for the back office. [asked] is the back office's own
  /// `app` answer (vesopa_server src/play.js beginSpotifyApp).
  ///
  /// Null: there is no Spotify app here, so Spotify's web sign-in is used. A
  /// [PlatformException] with 'CANCELED' when the person said no.
  /// ios/Runner/SpotifySignIn.swift, android SpotifySignIn.kt.
  static Future<String?> askApp(Map<String, dynamic> asked) async {
    if (!supported) return null;
    try {
      final code = await _signIn.invokeMethod<String>('authorize', {
        'clientId': '${asked['client_id']}',
        'redirect': '${asked['redirect_uri']}',
        'scopes': [for (final s in (asked['scopes'] as List? ?? const [])) '$s'],
        'state': '${asked['state']}',
      });
      return (code ?? '').isEmpty ? null : code;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'NO_APP') return null;
      rethrow;
    }
  }

  static Future<void> disconnect() async {
    try {
      await SpotifySdk.disconnect();
    } catch (_) {}
  }
}
