package com.vesopa.go_notice

import android.annotation.TargetApi
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import org.json.JSONException
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Callable
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/**
 * The live notification while a TV shows Vesopa (owner, 2026-12-24): which
 * screen, on which TV, how the orders stand, and three buttons, the two other
 * screens and Stop.
 *
 * On Android 16 it is one of Google's Live Updates: at the top of the list and on
 * the lock screen, with a bar that has a piece for each order, and a chip in the
 * status bar. Their rules (developer.android.com, "Create live update
 * notifications"): no view of our own, no colour behind it, ongoing, a title, a
 * channel above "minimum", and never shown again to somebody who swiped it away.
 * On older Android it is an ordinary ongoing notification with the same words.
 *
 * What is shown is kept here, natively, words and all, so that a button can
 * change it and ask the server with Go closed. The server keeps it right after
 * that (vesopa_server/src/go_live.js, through Firebase).
 */
internal object LiveNotice {
    const val PRESSED = "com.vesopa.go_notice.PRESSED"
    const val SWIPED = "com.vesopa.go_notice.SWIPED"
    const val ID = "id"
    const val WHAT = "what"

    private const val NOTE = 7301 // with the cast's own id as the tag: two TVs are two notifications
    private const val STORE = "go_notice"
    private const val SHOWN = "shown:"
    private const val CLOSED = "closed:" // swiped away or stopped here: when
    private const val OVER = "over:" // the server said it is off: when it said so
    private const val LONGEST_MS = 12 * 60 * 60 * 1000L
    private const val ANSWER_MS = 8_000L
    private const val PURPLE = 0xFF6D45C4.toInt()
    private const val LIME = 0xFFA5C715.toInt()
    private const val AMBER = 0xFFF0A63A.toInt()
    private val BUTTONS = listOf("kitchen", "customer", "nowplaying", "stop")
    private val ORDERS = listOf("text", "chip", "readyParts", "makingParts")

    private fun store(context: Context): SharedPreferences = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)

    private fun read(context: Context, id: String): JSONObject? =
        store(context).getString(SHOWN + id, null)?.let { try { JSONObject(it) } catch (_: JSONException) { null } }

    /**
     * Shows [n], or changes what is there. `at` is when the server said it; 0 is
     * this phone, which has just cast to the TV.
     */
    @Synchronized
    fun show(context: Context, n: JSONObject): Boolean {
        val id = n.optString(ID)
        if (id.isEmpty() || context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) return false
        tidy(context)
        val here = n.optLong("at") == 0L
        val had = read(context, id)
        if (here) {
            // Cast again on purpose: a notification swiped away before is wanted now.
            store(context).edit().remove(CLOSED + id).apply()
            if (had != null) {
                // Another screen on the same TV: on since before, and the orders
                // as last heard until the server says them again.
                n.put("since", had.optLong("since")).put("at", had.optLong("at"))
                if (n.optString("text").isEmpty()) for (k in ORDERS) had.opt(k)?.let { n.put(k, it) }
            }
        } else {
            if (store(context).contains(CLOSED + id)) return false
            // Firebase may bring an older message after a newer one.
            if (n.optLong("at") < maxOf(had?.optLong("at") ?: 0L, store(context).getLong(OVER + id, 0L))) return false
        }
        if (left(n) <= 0) {
            over(context, id, n.optLong("at"))
            return false
        }
        store(context).edit().putString(SHOWN + id, n.toString()).apply()
        return post(context, n)
    }

    /** The TV is off. When this phone turned it off ([at] is 0), a late message does not bring it back. */
    @Synchronized
    fun over(context: Context, id: String, at: Long) {
        val had = read(context, id)
        if (had != null && at != 0L && at < had.optLong("at")) return
        if (at != 0L) store(context).edit().putLong(OVER + id, at).apply()
        close(context, id, forGood = at == 0L)
    }

    /** ... whatever this phone put on the TV of that name. */
    @Synchronized
    fun overOn(context: Context, tv: String) {
        for (id in shown(context)) if (read(context, id)?.optString("tv") == tv) close(context, id, forGood = true)
    }

    /** Google: "Don't repost Live Updates that the user dismissed." */
    @Synchronized
    fun swiped(context: Context, id: String) = close(context, id, forGood = true)

    @Synchronized
    fun role(context: Context, id: String): String? = read(context, id)?.optString("role")?.ifEmpty { null }

    private fun close(context: Context, id: String, forGood: Boolean) {
        val edit = store(context).edit().remove(SHOWN + id)
        if (forGood) edit.putLong(CLOSED + id, System.currentTimeMillis())
        edit.apply()
        context.getSystemService(NotificationManager::class.java)?.cancel(id, NOTE)
    }

    private fun shown(context: Context): List<String> =
        store(context).all.keys.filter { it.startsWith(SHOWN) }.map { it.removePrefix(SHOWN) }

    private fun left(n: JSONObject): Long = n.optLong("since") * 1000 + LONGEST_MS - System.currentTimeMillis()

    /** What is over is not kept: a TV's twelve hours, and twice that for one closed. */
    private fun tidy(context: Context) {
        val now = System.currentTimeMillis()
        val edit = store(context).edit()
        for ((key, value) in store(context).all) {
            if ((key.startsWith(CLOSED) || key.startsWith(OVER)) && (value as? Long ?: 0L) < now - 2 * LONGEST_MS) edit.remove(key)
            if (key.startsWith(SHOWN) && (read(context, key.removePrefix(SHOWN))?.let { left(it) } ?: 0L) <= 0) edit.remove(key)
        }
        edit.apply()
    }

    // ---- A button ---------------------------------------------------------------------

    /** On a thread of the receiver's own. Go is never opened. */
    fun press(context: Context, id: String, what: String) {
        val asked = synchronized(this) {
            val n = read(context, id) ?: return
            post(context, n, n.optString("wait"))
            n
        }
        val key = asked.optJSONObject("act")?.optString(what).orEmpty()
        val code = ask(asked.optString("api"), key)
        synchronized(this) {
            // The server may have changed it meanwhile, or somebody swiped it away.
            val n = read(context, id) ?: return
            when {
                code in 200..299 && what == "stop" -> close(context, id, forGood = true)
                code in 200..299 -> {
                    // At once here; the server's own word follows in a moment.
                    n.put("role", what)
                    store(context).edit().putString(SHOWN + id, n.toString()).apply()
                    post(context, n)
                }
                code == 401 -> post(context, n, n.optString("late"))
                else -> post(context, n, n.optString("no"))
            }
        }
    }

    /** POST /live/act {t}: the answer's code, or 0 for no answer in time. */
    private fun ask(api: String, key: String): Int {
        if (api.isEmpty() || key.isEmpty()) return 401
        val call = FutureTask(Callable {
            val to = URL("$api/live/act").openConnection() as HttpURLConnection
            try {
                to.requestMethod = "POST"
                to.connectTimeout = 4_000
                to.readTimeout = 5_000
                to.instanceFollowRedirects = false
                to.useCaches = false
                to.doOutput = true
                to.setRequestProperty("Content-Type", "application/json")
                to.outputStream.use { it.write(JSONObject().put("t", key).toString().toByteArray()) }
                to.responseCode
            } finally {
                to.disconnect()
            }
        })
        // Looking an address up has no time limit of its own.
        Thread(call, "go-notice-ask").apply { isDaemon = true }.start()
        return try { call.get(ANSWER_MS, TimeUnit.MILLISECONDS) } catch (_: Exception) { call.cancel(true); 0 }
    }

    // ---- Drawing it ---------------------------------------------------------------------

    private fun post(context: Context, n: JSONObject, instead: String? = null): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return false
        if (!manager.areNotificationsEnabled()) return false
        GoChannels.make(context)
        val id = n.optString(ID)
        val role = n.optString("role")
        val icon = mark(context)
        val b = Notification.Builder(context, GoChannels.TV)
            .setSmallIcon(icon)
            .setColor(PURPLE)
            .setContentTitle(n.optJSONObject("titles")?.optString(role).orEmpty().ifEmpty { n.optString("tv") })
            .setContentText(if (instead.isNullOrEmpty()) n.optString("text") else instead)
            .setSubText(n.optString("about"))
            // How long it has been on, counted by Android itself.
            .setWhen(n.optLong("since") * 1000)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_STATUS)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setTimeoutAfter(left(n).coerceAtLeast(1_000))
            .setContentIntent(play(context))
            .setDeleteIntent(send(context, SWIPED, id, ""))
        val names = n.optJSONObject("buttons")
        for (what in BUTTONS) {
            if (what == role) continue
            b.addAction(Notification.Action.Builder(icon, names?.optString(what).orEmpty(), send(context, PRESSED, id, what)).build())
        }
        if (Build.VERSION.SDK_INT >= 36) Android16.live(b, n.optString("chip"), n.optInt("readyParts"), n.optInt("makingParts"))
        return try {
            manager.notify(id, NOTE, b.build())
            true
        } catch (_: RuntimeException) {
            false // refused by this phone: casting goes on without it
        }
    }

    /** Vesopa Go's mark, the app's own drawable (res/drawable/ic_stat_go.xml). */
    private fun mark(context: Context): Icon {
        val own = context.resources.getIdentifier("ic_stat_go", "drawable", context.packageName)
        return Icon.createWithResource(context, if (own != 0) own else context.applicationInfo.icon)
    }

    /** Touched anywhere else, it opens Vesopa Play (lib/ui/deep_links.dart). */
    private fun play(context: Context): PendingIntent? {
        val go = context.packageManager.getLaunchIntentForPackage(context.packageName)?.component ?: return null
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("vesopago://play"))
            .setComponent(go)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /** The address tells one button of one TV from another; the key to the server is never in it. */
    private fun send(context: Context, action: String, id: String, what: String): PendingIntent {
        val intent = Intent(context, NoticeReceiver::class.java)
            .setAction(action)
            .setData(Uri.Builder().scheme("vesopago-notice").authority("tv").appendPath(id).appendPath(what).build())
            .putExtra(ID, id)
            .putExtra(WHAT, what)
            .addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /** API 36. In a class of its own, so older Android never meets the names. */
    @TargetApi(36)
    private object Android16 {
        fun live(b: Notification.Builder, chip: String, ready: Int, making: Int) {
            // Notification.EXTRA_REQUEST_PROMOTED_ONGOING. The builder's own
            // setRequestPromotedOngoing came only with 36.1, and sets just this.
            b.addExtras(Bundle().apply { putBoolean("android.requestPromotedOngoing", true) })
            if (chip.isNotEmpty()) b.setShortCriticalText(chip)
            val all = ready + making
            if (all <= 0) return
            val bar = Notification.ProgressStyle().setStyledByProgress(false).setProgress(all * PIECE)
            repeat(ready) { bar.addProgressSegment(Notification.ProgressStyle.Segment(PIECE).setColor(LIME)) }
            repeat(making) { bar.addProgressSegment(Notification.ProgressStyle.Segment(PIECE).setColor(AMBER)) }
            b.setStyle(bar)
        }

        private const val PIECE = 100
    }
}
