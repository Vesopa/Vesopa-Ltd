package com.vesopaepos.drop

/**
 * Where one order is now, as a message from the server says it (drop_push.js)
 * or as the open app has just read it (lib/data/push.dart). Both use the same
 * words for the same steps.
 */
internal data class OrderNews(
    val order: String,
    val number: Int,
    val restaurant: String,
    val key: String,
    val headline: String,
    val detail: String,
    /** Steps reached, of [stages]. */
    val stage: Int,
    val stages: Int,
    val state: String,
    /** A step the person is waiting for: it may make a sound. */
    val alert: Boolean,
    /** When the server said it, in seconds by its clock. Null: read by the open app. */
    val at: Long?,
) {
    /** Delivered, collected, refused or cancelled: nothing more will come. */
    val finished get() = state == DONE || state == STOPPED

    /** How far along it is; finished is past every step. */
    val rank get() = if (finished) FINISHED else stage

    /** Everything a person can see: two that are equal look the same. */
    val look get() = listOf(number, restaurant, headline, detail, stage, stages, state).hashCode()

    /**
     * Whether this is old news next to what was last told about the order.
     *
     * Messages can overtake each other on their way, and the open app may have
     * read the order just before a message came. Between two messages the
     * server's own time decides, so an order can go back a step when it really
     * did (a driver who could not deliver is sent again). Where the app is one
     * of the two there is no common clock, and the further step wins, unless
     * the other is clearly the later look.
     */
    fun isOld(last: Told, now: Long): Boolean {
        if (at != null) {
            return at < last.at || (rank < last.rank && (at == last.at || (last.byApp && at <= last.seen)))
        }
        if (last.finished) return !finished
        return !last.byApp && now - last.seen in 0..JUST_NOW && key != last.key && rank <= last.rank
    }

    companion object {
        const val ACTIVE = "active"
        const val PROBLEM = "problem"
        const val DONE = "done"
        const val STOPPED = "stopped"

        const val FINISHED = 100

        /** Seconds in which the app's look at an order may be older than a message: the app gives up on one after 20. */
        private const val JUST_NOW = 30L

        private val STATES = setOf(ACTIVE, PROBLEM, DONE, STOPPED)
        private val ID = Regex("[A-Za-z0-9]{16,64}")

        /** Only something that looks like an order's own id: a tap must not be able to name anything else. */
        fun isOrder(id: String?) = id != null && ID.matches(id)

        /** A message from the server, every value a string. [sent] is Google's own time for it, in seconds. */
        fun ofMessage(data: Map<String, String>, sent: Long): OrderNews? {
            if (data["type"] != "order") return null
            return of(
                data,
                number = data["number"]?.toIntOrNull(),
                stage = data["stage"]?.toIntOrNull(),
                stages = data["stages"]?.toIntOrNull(),
                alert = data["alert"] == "1",
                at = data["at"]?.toLongOrNull() ?: sent,
            )
        }

        /** What the open app read: `live` on the channel. */
        fun ofApp(args: Map<*, *>): OrderNews? = of(
            args,
            number = (args["number"] as? Number)?.toInt(),
            stage = (args["stage"] as? Number)?.toInt(),
            stages = (args["stages"] as? Number)?.toInt(),
            alert = false,
            at = null,
        )

        private fun of(words: Map<*, *>, number: Int?, stage: Int?, stages: Int?, alert: Boolean, at: Long?): OrderNews? {
            val order = words["order"] as? String
            val headline = words["headline"] as? String
            val state = words["state"] as? String
            if (!isOrder(order) || headline.isNullOrBlank() || state !in STATES || stage == null || stages == null) return null
            // Never a bar nobody could read, whatever was sent.
            val steps = stages.coerceIn(1, 8)
            return OrderNews(
                order = order!!,
                number = number ?: 0,
                restaurant = (words["restaurant"] as? String).orEmpty().take(80),
                key = (words["key"] as? String).orEmpty(),
                headline = headline.take(120),
                // A restaurant writes its own note when it refuses an order.
                detail = (words["detail"] as? String).orEmpty().take(300),
                stage = stage.coerceIn(0, steps),
                stages = steps,
                state = state!!,
                alert = alert,
                at = at,
            )
        }
    }
}
