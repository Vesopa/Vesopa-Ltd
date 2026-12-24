// What went wrong with the venue's music, told apart so that each trouble gets
// its own words and its own way out (owner, 2026-12-23: a developer's text about
// a refused account stood in the Speakers list).

import '../data/api.dart';
import 'package:vesopa_go/l10n/tr.dart';

enum PlayTrouble {
  /// Spotify does not let this account use Vesopa Play yet.
  refused,
  premium,
  noSpeaker,
  notConnected,
  other,
}

/// The back office's `code`, or the words of one from before there were codes.
PlayTrouble troubleOf(TapApiError e) {
  switch (e.body['code']) {
    case 'spotify_refused':
      return PlayTrouble.refused;
    case 'spotify_premium':
      return PlayTrouble.premium;
    case 'spotify_no_speaker':
      return PlayTrouble.noSpeaker;
    case 'spotify_not_connected':
      return PlayTrouble.notConnected;
  }
  final m = e.message;
  if (m.startsWith('Spotify refused this account')) return PlayTrouble.refused;
  if (m.startsWith('Spotify Premium is needed')) return PlayTrouble.premium;
  if (m.startsWith('No speaker is awake') || m.startsWith('No Spotify device is playing')) return PlayTrouble.noSpeaker;
  if (m.startsWith('Spotify is not connected')) return PlayTrouble.notConnected;
  return PlayTrouble.other;
}

/// GET /till/play/status, its spotify part: the account was refused.
bool spotifyRefused(Map<String, dynamic>? status) {
  final s = status?['spotify'];
  return s is Map && (s['refused'] == true || s['status'] == 'refused');
}

/// Words for a person, for whatever the back office answered.
String playWords(TapApiError e) => switch (troubleOf(e)) {
      PlayTrouble.refused => tr('Spotify has not accepted this account yet.'),
      PlayTrouble.premium => tr('Spotify lets only Premium accounts be controlled.'),
      PlayTrouble.noSpeaker => tr('No speaker is on. Choose one under Speakers, or open Spotify on one.'),
      PlayTrouble.notConnected => tr('Connect Spotify first.'),
      PlayTrouble.other => e.message,
    };
