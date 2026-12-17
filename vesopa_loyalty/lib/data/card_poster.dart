import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'sun_phase.dart';
import 'venue_style.dart';

/// The members' card as a poster: a picture of the ground filling the card,
/// at night under the floodlights and by day in daylight, with the code over
/// the pitch, like Apple's poster passes.
///
/// ONLY WHERE THE BUILD CARRIES THE PICTURES. vesopa_loyalty/tool/card_art/
/// install_looks.py writes assets/venue/card_night.png and card_day.png into a
/// venue's overlay (Pontardawe RFC's), and tool/make_venue_app.py bundles
/// assets/venue/. The Kitchen, the Store app, the browser and every venue
/// without them have neither, and their card is exactly what it was.
///
/// The colours are the ones the club's Wallet passes take in each phase
/// (vesopa_server/src/venue_looks.js `card`), so the card in the app, the card
/// in Wallet and the page behind it are one colour top and bottom. A venue
/// elsewhere sets where it is with VENUE_CARD_LAT / VENUE_CARD_LON.
class CardPoster {
  CardPoster._();

  static const nightAsset = 'assets/venue/card_night.png';
  static const dayAsset = 'assets/venue/card_day.png';

  static const _latDefine = String.fromEnvironment('VENUE_CARD_LAT');
  static const _lonDefine = String.fromEnvironment('VENUE_CARD_LON');

  /// Where the sun is reckoned: Pontardawe RFC's ground unless the build says.
  static final double lat = double.tryParse(_latDefine) ?? 51.7205;
  static final double lon = double.tryParse(_lonDefine) ?? -3.8547;

  static const night = PosterLook(
    phase: SunPhase.night,
    asset: nightAsset,
    background: Color(0xFF0E0D0F),
    text: Color(0xFFFFFFFF),
    label: Color(0xFFE8A3A3),
  );

  static const day = PosterLook(
    phase: SunPhase.day,
    asset: dayAsset,
    background: Color(0xFFF5F2ED),
    text: Color(0xFF3F0000),
    label: Color(0xFF8F0000),
  );

  static PosterLook lookFor(SunPhase phase) => phase == SunPhase.night ? night : day;

  /// The clock the card goes by: the device's, or a test's.
  static DateTime Function() clock = DateTime.now;

  /// The look at [now] (the [clock] by default).
  static PosterLook lookAt([DateTime? now]) => lookFor(sunPhaseAt(now ?? clock(), lat, lon));

  /// When the look next changes after [now].
  static DateTime nextChange([DateTime? now]) => nextSunChange(now ?? clock(), lat, lon);

  /// Whether this build carries both pictures. Asked once; known (rather than
  /// pending) from the second ask on, which [preload] makes the first frame.
  static Future<bool> get available => _available ??= _check();
  static Future<bool>? _available;
  static bool? _known;

  /// What [available] said, or null before it has answered.
  static bool? get known => _known;

  /// Starts the check early, so the card page opens already knowing.
  static void preload() => unawaited(available);

  static Future<bool> _check() async {
    var ok = false;
    // Only a venue's own phone or desktop build carries assets/venue/.
    if (VenueStyle.art) {
      try {
        // The build's list of what it carries, not the pictures themselves.
        final assets = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
        ok = assets.contains(nightAsset) && assets.contains(dayAsset);
      } catch (_) {
        ok = false;
      }
    }
    _known = ok;
    return ok;
  }

  /// For tests: forget the answer, and go back to the device's clock.
  @visibleForTesting
  static void reset({bool? known}) {
    clock = DateTime.now;
    _known = known;
    _available = known == null ? null : Future.value(known);
  }
}

/// One phase's picture and the colours that go with it.
@immutable
class PosterLook {
  const PosterLook({
    required this.phase,
    required this.asset,
    required this.background,
    required this.text,
    required this.label,
  });

  final SunPhase phase;
  final String asset;

  /// The card's own colour, top and bottom of the picture.
  final Color background;

  /// Words: the club's name, the points, the member's name.
  final Color text;

  /// Small words above figures: "POINTS", "Member since".
  final Color label;

  bool get dark => phase == SunPhase.night;
}
