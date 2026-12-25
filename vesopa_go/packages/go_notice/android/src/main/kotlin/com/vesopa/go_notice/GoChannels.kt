package com.vesopa.go_notice

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context

/**
 * One channel for each kind of notification (owner, 2026-12-24), so that the
 * phone's own Settings can silence sales and keep new orders loud. Made when Go
 * starts (VesopaGoApplication.kt); making one again only renews its name.
 *
 * The names are the server's too (vesopa_server/src/loyalty_push.js goLook).
 */
object GoChannels {
    const val TV = "vesopa_tv"

    fun make(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        fun channel(id: String, name: Int, about: Int, importance: Int) =
            NotificationChannel(id, context.getString(name), importance).apply { description = context.getString(about) }
        val high = NotificationManager.IMPORTANCE_HIGH
        val usual = NotificationManager.IMPORTANCE_DEFAULT
        try {
            manager.createNotificationChannels(
                listOf(
                    channel("vesopa_orders", R.string.go_channel_orders, R.string.go_channel_orders_about, high),
                    channel("vesopa_kitchen", R.string.go_channel_kitchen, R.string.go_channel_kitchen_about, high),
                    channel("vesopa_sales", R.string.go_channel_sales, R.string.go_channel_sales_about, usual),
                    channel("vesopa_refunds", R.string.go_channel_refunds, R.string.go_channel_refunds_about, usual),
                    channel("vesopa_offline", R.string.go_channel_offline, R.string.go_channel_offline_about, high),
                    channel("vesopa_daily", R.string.go_channel_daily, R.string.go_channel_daily_about, usual),
                    // The usual importance with no sound: a "low" one is put away under Silent,
                    // below Android's own notices, where nobody looks for a button (seen on 13 and 16).
                    channel(TV, R.string.go_channel_tv, R.string.go_channel_tv_about, usual).apply {
                        setShowBadge(false)
                        setSound(null, null)
                        enableVibration(false)
                    },
                )
            )
        } catch (_: Exception) {
            // A phone that refuses channels still opens Vesopa Go.
        }
    }
}
