package com.vesopaepos.drop

import android.annotation.SuppressLint
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * One notification for each order, moved along in place: it stays while the
 * order is on its way, with a bar of its steps, and goes by itself once the
 * order is finished. From Android 16 it asks to be a Live Update, which the
 * phone keeps at the top, on the lock screen and as a chip beside the clock.
 *
 * Only a step the person is waiting for makes a sound; the rest move quietly.
 * One that was swiped away is not put back. The next step with a sound then
 * comes as an ordinary notification.
 */
internal object OrderNotification {
    const val EXTRA_ORDER = "order"
    const val CHANNEL = "order_updates"

    /** The order's id is the notification's tag, so one order can never have two. */
    private const val ID = 1

    private const val MINUTES = 60 * 1000L
    private const val FINISHED_STAYS = 15 * MINUTES

    /** With no news for this long nobody closed the order: not a bar for ever. */
    private const val LONGEST = 12 * 60 * MINUTES

    /** Whether the person lets this app show order updates at all. */
    fun allowed(context: Context): Boolean {
        val manager = NotificationManagerCompat.from(context)
        val channel = manager.getNotificationChannelCompat(CHANNEL)
        return manager.areNotificationsEnabled() && channel?.importance != NotificationManagerCompat.IMPORTANCE_NONE
    }

    /** Android shows nothing on a channel it has not been told of. Again is fine: the person's own choices stay. */
    fun ensureChannel(context: Context) = NotificationManagerCompat.from(context).createNotificationChannel(
        NotificationChannelCompat.Builder(CHANNEL, NotificationManagerCompat.IMPORTANCE_HIGH)
            .setName(context.getString(R.string.order_updates))
            .setDescription(context.getString(R.string.order_updates_about))
            .setVibrationEnabled(true)
            .build(),
    )

    /** Shows this news, unless it is old. Whether the order has a notification now. */
    @Synchronized
    fun show(context: Context, news: OrderNews): Boolean {
        val memory = OrderMemory(context)
        if (memory.off || !allowed(context)) return false
        val last = memory[news.order]
        val now = System.currentTimeMillis() / 1000
        val showing = isShowing(context, news.order)
        if (last != null && news.isOld(last, now)) return showing

        val sounded = last != null && last.sounded && last.key == news.key
        val alert = news.alert && !sounded
        val closed = last?.closed == true
        memory[news.order] = Told(
            key = news.key,
            rank = news.rank,
            at = maxOf(news.at ?: 0, last?.at ?: 0),
            seen = now,
            byApp = news.at == null,
            sounded = sounded || alert,
            closed = closed,
            look = news.look,
        )
        if (!alert) {
            // Nothing new to see. Drawn again, it would also cut off the sound
            // of the message that has just said the same.
            if (showing && news.look == last?.look) return true
            if (!showing && (closed || news.finished)) return false
        }
        draw(context, news, alert, lasting = !closed && !news.finished, at = news.at ?: now)
        return true
    }

    /** The person swiped it away. */
    @Synchronized
    fun closed(context: Context, order: String) {
        val memory = OrderMemory(context)
        memory[order]?.let { memory[order] = it.copy(closed = true) }
    }

    /** The switch in the app was turned off: all of them go, no more come, and what was told is forgotten. */
    @Synchronized
    fun switchOff(context: Context) {
        val memory = OrderMemory(context)
        memory.off = true
        memory.forgetOrders()
        NotificationManagerCompat.from(context).cancelAll()
    }

    private fun isShowing(context: Context, order: String) =
        context.getSystemService(NotificationManager::class.java).activeNotifications.any { it.tag == order }

    @SuppressLint("MissingPermission") // show() has asked allowed()
    private fun draw(context: Context, news: OrderNews, alert: Boolean, lasting: Boolean, at: Long) {
        ensureChannel(context)
        // Android 7 has no time limit for a notification, so there the person
        // can always swipe it away; it would otherwise stay until a restart.
        val ongoing = lasting && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
        val colour = ContextCompat.getColor(
            context,
            when (news.state) {
                OrderNews.PROBLEM -> R.color.order_problem
                OrderNews.STOPPED -> R.color.order_stopped
                else -> R.color.order_going
            },
        )
        val number = context.getString(R.string.order_number, news.number)
        val builder = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(colour)
            .setContentTitle(news.headline)
            .setContentText(news.detail)
            .setSubText(listOf(number, news.restaurant).filter { it.isNotBlank() }.joinToString())
            .setWhen(at * 1000)
            .setShowWhen(true)
            .setCategory(if (news.finished) NotificationCompat.CATEGORY_STATUS else NotificationCompat.CATEGORY_PROGRESS)
            .setContentIntent(opens(context, news.order))
            .setDeleteIntent(closes(context, news.order))
            .setAutoCancel(!ongoing)
            .setOngoing(ongoing)
            .setRequestPromotedOngoing(ongoing)
            .setTimeoutAfter(if (news.finished) FINISHED_STAYS else LONGEST)
            // The order alone in its group: quiet is a matter of groups to
            // Android, and the group must not change when a sound is due.
            .setGroup(news.order)
            .setSilent(!alert)
            .setOnlyAlertOnce(!alert)
            // Android 7 reads these; later ones go by the channel.
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
        chip(news.key)?.let { builder.setShortCriticalText(context.getString(it)) }

        if (!news.finished && Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            builder.setStyle(
                NotificationCompat.ProgressStyle()
                    .setProgressSegments(List(news.stages) { NotificationCompat.ProgressStyle.Segment(1).setColor(colour) })
                    .setProgress(news.stage)
                    .setProgressTrackerIcon(IconCompat.createWithResource(context, R.drawable.ic_order_tracker)),
            )
        } else {
            // A restaurant's own note can be longer than one line.
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(news.detail))
            if (!news.finished) builder.setProgress(news.stages, news.stage, false)
        }
        NotificationManagerCompat.from(context).notify(news.order, ID, builder.build())
    }

    /** One short word for the chip beside the clock. */
    private fun chip(key: String) = when (key) {
        "placed" -> R.string.order_chip_placed
        "accepted" -> R.string.order_chip_accepted
        "ready" -> R.string.order_chip_ready
        "packed" -> R.string.order_chip_packed
        "out" -> R.string.order_chip_out
        "failed" -> R.string.order_chip_failed
        else -> null
    }

    /** A tap: the app comes to the front, over anything it had opened, and shows the order (PushBridge). */
    private fun opens(context: Context, order: String) = PendingIntent.getActivity(
        context,
        0,
        about(order, Intent(context, MainActivity::class.java))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun closes(context: Context, order: String) = PendingIntent.getBroadcast(
        context,
        0,
        about(order, Intent(context, OrderClosed::class.java)),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /**
     * Android tells two orders' intents apart by the action, never by an extra.
     * Not by an address either: Flutter would take that for a page to open.
     */
    private fun about(order: String, intent: Intent) =
        intent.setAction("com.vesopaepos.drop.ORDER.$order").putExtra(EXTRA_ORDER, order)
}

/** Android says here that the person swiped an order's notification away. */
internal class OrderClosed : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val order = intent.getStringExtra(OrderNotification.EXTRA_ORDER)
        if (OrderNews.isOrder(order)) OrderNotification.closed(context, order!!)
    }
}
