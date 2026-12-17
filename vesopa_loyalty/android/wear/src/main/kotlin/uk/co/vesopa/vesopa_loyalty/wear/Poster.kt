package uk.co.vesopa.vesopa_loyalty.wear

import android.annotation.SuppressLint
import android.content.Context
import androidx.compose.ui.graphics.Color

/**
 * The poster card's two looks, where the build carries the pictures:
 * res/drawable-nodpi/card_night.png and card_day.png, which a venue's overlay
 * brings (vesopa_loyalty/tool/card_art/install_looks.py). Looked up by name,
 * so a build without them (the Kitchen, every other venue) compiles as it is
 * and keeps the card it always had.
 *
 * The colours are the club's Wallet passes' in each phase
 * (vesopa_server/src/venue_looks.js `card`) and the place is the club's
 * ground (Pontardawe RFC, the one venue whose build has the pictures).
 */
data class PosterLook(
    val phase: SunPhase,
    val drawable: Int,
    val background: Color,
    val text: Color,
    val label: Color,
)

object WearPoster {
    const val LAT = 51.7205
    const val LON = -3.8547

    /** The two pictures' resource ids (night, day), or null without them. */
    @SuppressLint("DiscouragedApi")
    fun drawables(context: Context): Pair<Int, Int>? {
        val res = context.resources
        // Named in full here so the release build's resource shrinker keeps
        // both (res/raw/poster_keep.xml says so too).
        val night = res.getIdentifier("card_night", "drawable", context.packageName)
        val day = res.getIdentifier("card_day", "drawable", context.packageName)
        return if (night != 0 && day != 0) night to day else null
    }

    fun look(epochMillis: Long, drawables: Pair<Int, Int>): PosterLook =
        if (SunPhase.at(epochMillis, LAT, LON) == SunPhase.NIGHT) {
            PosterLook(SunPhase.NIGHT, drawables.first, Color(0xFF0E0D0F), Color.White, Color(0xFFE8A3A3))
        } else {
            PosterLook(SunPhase.DAY, drawables.second, Color(0xFFF5F2ED), Color(0xFF3F0000), Color(0xFF8F0000))
        }
}
