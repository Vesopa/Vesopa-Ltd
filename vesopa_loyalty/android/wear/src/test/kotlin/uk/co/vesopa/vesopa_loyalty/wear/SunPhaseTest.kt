package uk.co.vesopa.vesopa_loyalty.wear

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The poster card's day and night (SunPhase.kt): the same answers as the
 * server's Wallet passes and the phone (test/sun_phase_test.dart) at
 * Pontardawe RFC.
 */
class SunPhaseTest {
    private val lat = 51.7205
    private val lon = -3.8547

    private fun at(iso: String) = SunPhase.at(Instant.parse(iso).toEpochMilli(), lat, lon)

    private fun hm(ms: Long?) = Instant.ofEpochMilli(ms!!).toString().substring(0, 16)

    @Test fun midsummer() {
        assertEquals(SunPhase.DAY, at("2026-06-21T12:00:00Z"))
        assertEquals(SunPhase.NIGHT, at("2026-06-21T22:00:00Z"))
    }

    @Test fun december() {
        assertEquals(SunPhase.DAY, at("2026-12-17T12:00:00Z"))
        assertEquals(SunPhase.NIGHT, at("2026-12-17T18:00:00Z"))
        assertEquals(SunPhase.NIGHT, at("2026-12-17T08:00:00Z"))
        assertEquals(SunPhase.NIGHT, at("2026-12-17T16:30:00Z"))
    }

    @Test fun sunriseAndSunsetAsTheServer() {
        val dec = Instant.parse("2026-12-17T12:00:00Z").toEpochMilli()
        assertEquals("2026-12-17T08:17", hm(SunPhase.event(dec, lat, lon, true)))
        assertEquals("2026-12-17T16:05", hm(SunPhase.event(dec, lat, lon, false)))
        val jun = Instant.parse("2026-06-21T12:00:00Z").toEpochMilli()
        assertEquals("2026-06-21T03:56", hm(SunPhase.event(jun, lat, lon, true)))
        assertEquals("2026-06-21T20:37", hm(SunPhase.event(jun, lat, lon, false)))
    }

    @Test fun nextChange() {
        assertEquals("2026-12-17T16:05", hm(SunPhase.nextChange(Instant.parse("2026-12-17T12:00:00Z").toEpochMilli(), lat, lon)))
        assertEquals("2026-12-18T08:17", hm(SunPhase.nextChange(Instant.parse("2026-12-17T18:00:00Z").toEpochMilli(), lat, lon)))
    }
}
