package com.vesopaepos.drop

import android.content.Context
import androidx.core.content.edit
import org.json.JSONException
import org.json.JSONObject

/** What was last told about one order on this device. */
internal data class Told(
    val key: String,
    val rank: Int,
    /** The newest message's own time, in seconds by the server's clock; 0 before the first. */
    val at: Long,
    /** When this was told, in seconds by this device's clock. */
    val seen: Long,
    /** Read by the open app, not sent by the server. */
    val byApp: Boolean,
    /** [key] was told with a sound: the same message twice is heard once. */
    val sounded: Boolean,
    /** The person swiped its notification away. */
    val closed: Boolean,
    val look: Int,
) {
    val finished get() = rank == OrderNews.FINISHED
}

/**
 * What has to outlive the app being closed: messages arrive without it. Orders
 * are kept for three days at most, as on the server, and never leave the device.
 */
internal class OrderMemory(context: Context) {
    private val kept = context.applicationContext.getSharedPreferences("order_updates", Context.MODE_PRIVATE)

    /** Order notifications are switched off in the app (`forget`). */
    var off: Boolean
        get() = kept.getBoolean(OFF, false)
        set(value) {
            if (value != off) kept.edit { putBoolean(OFF, value) }
        }

    /** The person has answered Android's question, one way or the other. */
    var answered: Boolean
        get() = kept.getBoolean(ANSWERED, false)
        set(value) {
            if (value != answered) kept.edit { putBoolean(ANSWERED, value) }
        }

    /** Before Android 13, where Android asks nothing: the person has asked the app for order updates. */
    var wanted: Boolean
        get() = kept.getBoolean(WANTED, false)
        set(value) {
            if (value != wanted) kept.edit { putBoolean(WANTED, value) }
        }

    /** How often Android's question went away without an answer. */
    var unanswered: Int
        get() = kept.getInt(UNANSWERED, 0)
        set(value) = kept.edit { putInt(UNANSWERED, value) }

    operator fun get(order: String): Told? = kept.getString(ORDER + order, null)?.let(::read)

    operator fun set(order: String, told: Told) = kept.edit {
        val oldest = told.seen - KEPT_FOR
        for ((name, value) in kept.all) {
            if (name.startsWith(ORDER) && ((value as? String)?.let(::read)?.seen ?: 0) < oldest) remove(name)
        }
        putString(ORDER + order, write(told))
    }

    fun forgetOrders() = kept.edit {
        for (name in kept.all.keys) if (name.startsWith(ORDER)) remove(name)
    }

    private fun write(t: Told) = JSONObject()
        .put("key", t.key).put("rank", t.rank).put("at", t.at).put("seen", t.seen).put("byApp", t.byApp)
        .put("sounded", t.sounded).put("closed", t.closed).put("look", t.look)
        .toString()

    private fun read(text: String): Told? = try {
        val j = JSONObject(text)
        Told(
            key = j.getString("key"), rank = j.getInt("rank"), at = j.getLong("at"), seen = j.getLong("seen"),
            byApp = j.getBoolean("byApp"), sounded = j.getBoolean("sounded"), closed = j.getBoolean("closed"), look = j.getInt("look"),
        )
    } catch (_: JSONException) {
        null
    }

    private companion object {
        const val OFF = "off"
        const val ANSWERED = "answered"
        const val WANTED = "wanted"
        const val UNANSWERED = "unanswered"
        const val ORDER = "order."
        const val KEPT_FOR = 3 * 24 * 3600L
    }
}
