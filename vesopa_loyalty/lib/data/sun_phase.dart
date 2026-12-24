import 'dart:math' as math;

/// Day or night at a place, for a members' card with a day look and a night
/// look (Pontardawe RFC, owner 2026-12-17: "A3 for night and A4 for day").
///
/// THE SAME RULE IN EVERY PLACE THE CARD IS DRAWN: the server's Wallet passes
/// (vesopa_server/src/wallet_daynight.js), this app, the Apple Watch
/// (ios/VesopaWatch/SunPhase.swift) and Wear OS
/// (android/wear/.../SunPhase.kt). Night is from sunset to sunrise; both are
/// the NOAA approximation (zenith 90.833°: the sun's upper edge on the
/// horizon, with refraction), worked on the UTC calendar day, good to a
/// minute or two. Change one and change them all.
enum SunPhase { day, night }

const double _rad = math.pi / 180;

double _mod(double x, double m) => ((x % m) + m) % m;

/// Day of the year, 1-366, of [utc]'s UTC calendar day.
int _dayOfYear(DateTime utc) {
  final start = DateTime.utc(utc.year, 1, 1);
  final today = DateTime.utc(utc.year, utc.month, utc.day);
  return today.difference(start).inDays + 1;
}

/// Sunrise ([rising]) or sunset at [lat], [lon] on the UTC calendar day of
/// [date], in UTC; null when the sun does not rise or set that day.
DateTime? sunEvent(DateTime date, double lat, double lon, {required bool rising}) {
  final d = date.toUtc();
  final n = _dayOfYear(d);
  final lngHour = lon / 15;
  final t = n + ((rising ? 6 : 18) - lngHour) / 24;
  final m = 0.9856 * t - 3.289;
  var l = m + 1.916 * math.sin(m * _rad) + 0.02 * math.sin(2 * m * _rad) + 282.634;
  l = _mod(l, 360);
  var ra = math.atan(0.91764 * math.tan(l * _rad)) / _rad;
  ra = _mod(ra, 360);
  ra += (l / 90).floor() * 90 - (ra / 90).floor() * 90;
  ra /= 15;
  final sinDec = 0.39782 * math.sin(l * _rad);
  final cosDec = math.cos(math.asin(sinDec));
  final cosH = (math.cos(90.833 * _rad) - sinDec * math.sin(lat * _rad)) / (cosDec * math.cos(lat * _rad));
  if (cosH > 1 || cosH < -1) return null;
  var h = rising ? 360 - math.acos(cosH) / _rad : math.acos(cosH) / _rad;
  h /= 15;
  final tt = h + ra - 0.06571 * t - 6.622;
  final ut = _mod(tt - lngHour, 24);
  final base = DateTime.utc(d.year, d.month, d.day);
  return base.add(Duration(microseconds: (ut * Duration.microsecondsPerHour).round()));
}

/// Day or night at [lat], [lon] at the moment [now].
SunPhase sunPhaseAt(DateTime now, double lat, double lon) {
  final rise = sunEvent(now, lat, lon, rising: true);
  final set = sunEvent(now, lat, lon, rising: false);
  if (rise == null || set == null) return SunPhase.day;
  final t = now.toUtc();
  return !t.isBefore(rise) && t.isBefore(set) ? SunPhase.day : SunPhase.night;
}

/// The next sunrise or sunset after [now] at [lat], [lon] (six hours on when
/// there is none, which never happens at 51°N).
DateTime nextSunChange(DateTime now, double lat, double lon) {
  final t = now.toUtc();
  DateTime? best;
  for (var d = -1; d <= 2; d++) {
    final day = t.add(Duration(days: d));
    for (final rising in const [true, false]) {
      final e = sunEvent(day, lat, lon, rising: rising);
      if (e != null && e.isAfter(t) && (best == null || e.isBefore(best))) best = e;
    }
  }
  return best ?? t.add(const Duration(hours: 6));
}
