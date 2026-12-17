// Day and night for the poster card (lib/data/sun_phase.dart): the same
// answers as the server's Wallet passes (vesopa_server/src/wallet_daynight.js)
// at Pontardawe RFC, so the card in the app and the card in Wallet agree.

import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_loyalty/data/card_poster.dart';
import 'package:vesopa_loyalty/data/sun_phase.dart';

const _lat = 51.7205;
const _lon = -3.8547;

SunPhase _at(String iso) => sunPhaseAt(DateTime.parse(iso), _lat, _lon);

void main() {
  test('midsummer noon is day, midsummer 10pm is night', () {
    expect(_at('2026-06-21T12:00:00Z'), SunPhase.day);
    expect(_at('2026-06-21T22:00:00Z'), SunPhase.night);
  });

  test('a December noon is day, a December 6pm is night', () {
    expect(_at('2026-12-17T12:00:00Z'), SunPhase.day);
    expect(_at('2026-12-17T18:00:00Z'), SunPhase.night);
    // Before sunrise (08:17) and after sunset (16:05).
    expect(_at('2026-12-17T08:00:00Z'), SunPhase.night);
    expect(_at('2026-12-17T16:30:00Z'), SunPhase.night);
  });

  test('sunrise and sunset to the minute the server works out', () {
    String hm(DateTime? t) => t!.toIso8601String().substring(0, 16);
    final dec = DateTime.utc(2026, 12, 17, 12);
    expect(hm(sunEvent(dec, _lat, _lon, rising: true)), '2026-12-17T08:17');
    expect(hm(sunEvent(dec, _lat, _lon, rising: false)), '2026-12-17T16:05');
    final jun = DateTime.utc(2026, 6, 21, 12);
    expect(hm(sunEvent(jun, _lat, _lon, rising: true)), '2026-06-21T03:56');
    expect(hm(sunEvent(jun, _lat, _lon, rising: false)), '2026-06-21T20:37');
  });

  test('a local time means the same moment as UTC', () {
    final utc = DateTime.utc(2026, 12, 17, 18);
    expect(sunPhaseAt(utc.toLocal(), _lat, _lon), SunPhase.night);
  });

  test('the next change is the next sunrise or sunset', () {
    String hm(DateTime t) => t.toIso8601String().substring(0, 16);
    expect(hm(nextSunChange(DateTime.utc(2026, 12, 17, 12), _lat, _lon)), '2026-12-17T16:05');
    expect(hm(nextSunChange(DateTime.utc(2026, 12, 17, 18), _lat, _lon)), '2026-12-18T08:17');
    expect(hm(nextSunChange(DateTime.utc(2026, 12, 17, 8), _lat, _lon)), '2026-12-17T08:17');
    expect(hm(nextSunChange(DateTime.utc(2026, 6, 21, 22), _lat, _lon)), '2026-06-22T03:56');
  });

  test('every minute of a year is day or night, with day between sunrise and sunset', () {
    // No exceptions and no nulls at 51°N, any day of the year.
    for (var d = 0; d < 366; d++) {
      final day = DateTime.utc(2026, 1, 1).add(Duration(days: d));
      final rise = sunEvent(day, _lat, _lon, rising: true)!;
      final set = sunEvent(day, _lat, _lon, rising: false)!;
      expect(rise.isBefore(set), isTrue, reason: '$day');
      expect(sunPhaseAt(rise.add(const Duration(minutes: 1)), _lat, _lon), SunPhase.day);
      expect(sunPhaseAt(set.add(const Duration(minutes: 1)), _lat, _lon), SunPhase.night);
    }
  });

  test('the poster card is Pontardawe RFC\'s by default and has the Wallet colours', () {
    expect(CardPoster.lat, _lat);
    expect(CardPoster.lon, _lon);
    expect(CardPoster.lookAt(DateTime.utc(2026, 12, 17, 18)).background.toARGB32(), 0xFF0E0D0F);
    expect(CardPoster.lookAt(DateTime.utc(2026, 12, 17, 12)).background.toARGB32(), 0xFFF5F2ED);
  });

  test('a build without the pictures has no poster card', () async {
    CardPoster.reset();
    expect(await CardPoster.available, isFalse);
    expect(CardPoster.known, isFalse);
  });
}
