package uk.co.vesopa.vesopa_loyalty.wear

import kotlin.math.PI
import kotlin.math.acos
import kotlin.math.asin
import kotlin.math.atan
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.roundToLong
import kotlin.math.sin
import kotlin.math.tan

/**
 * Day or night at a place, for the poster card (Poster.kt): night from sunset
 * to sunrise, each the NOAA approximation (zenith 90.833°: the sun's upper
 * edge on the horizon, with refraction) on the UTC calendar day.
 *
 * THE SAME RULE AS the server's Wallet passes
 * (vesopa_server/src/wallet_daynight.js), the phone (lib/data/sun_phase.dart)
 * and the Apple Watch (ios/VesopaWatch/CardView.swift, SunPhase), so the card
 * on the wrist, on the phone and in Wallet change together. Times are epoch
 * milliseconds. SunPhaseTest pins it.
 */
enum class SunPhase {
    DAY,
    NIGHT;

    companion object {
        private const val RAD = PI / 180
        private const val DAY_MS = 86_400_000L

        private fun mod(x: Double, m: Double) = ((x % m) + m) % m

        /** Day of the year, 1-366, of the UTC calendar day of [epochMillis]. */
        private fun dayOfYear(epochMillis: Long): Int {
            val day = java.time.Instant.ofEpochMilli(epochMillis).atOffset(java.time.ZoneOffset.UTC)
            return day.dayOfYear
        }

        /**
         * Sunrise ([rising]) or sunset on the UTC calendar day of
         * [epochMillis], or null when the sun does not rise or set that day.
         */
        fun event(epochMillis: Long, lat: Double, lon: Double, rising: Boolean): Long? {
            val n = dayOfYear(epochMillis).toDouble()
            val lngHour = lon / 15
            val t = n + ((if (rising) 6 else 18) - lngHour) / 24
            val m = 0.9856 * t - 3.289
            val l = mod(m + 1.916 * sin(m * RAD) + 0.02 * sin(2 * m * RAD) + 282.634, 360.0)
            var ra = mod(atan(0.91764 * tan(l * RAD)) / RAD, 360.0)
            ra += floor(l / 90) * 90 - floor(ra / 90) * 90
            ra /= 15
            val sinDec = 0.39782 * sin(l * RAD)
            val cosDec = cos(asin(sinDec))
            val cosH = (cos(90.833 * RAD) - sinDec * sin(lat * RAD)) / (cosDec * cos(lat * RAD))
            if (cosH > 1 || cosH < -1) return null
            val h = (if (rising) 360 - acos(cosH) / RAD else acos(cosH) / RAD) / 15
            val ut = mod(h + ra - 0.06571 * t - 6.622 - lngHour, 24.0)
            val base = epochMillis - Math.floorMod(epochMillis, DAY_MS)
            return base + (ut * 3_600_000).roundToLong()
        }

        /** Day or night at [lat], [lon] at [epochMillis]. */
        fun at(epochMillis: Long, lat: Double, lon: Double): SunPhase {
            val rise = event(epochMillis, lat, lon, true) ?: return DAY
            val set = event(epochMillis, lat, lon, false) ?: return DAY
            return if (epochMillis >= rise && epochMillis < set) DAY else NIGHT
        }

        /** The next sunrise or sunset after [epochMillis] (six hours on if none). */
        fun nextChange(epochMillis: Long, lat: Double, lon: Double): Long {
            var best: Long? = null
            for (d in -1..2) {
                val day = epochMillis + d * DAY_MS
                for (rising in listOf(true, false)) {
                    val e = event(day, lat, lon, rising) ?: continue
                    if (e > epochMillis && (best == null || e < best)) best = e
                }
            }
            return best ?: (epochMillis + 6 * 3_600_000L)
        }
    }
}
