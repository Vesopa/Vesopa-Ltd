package com.vesopa.go_notice

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * A button of the live notification, or the notification swiped away. Named in
 * the manifest, so Android starts Go's process for it when Go is closed; Go
 * itself never comes to the front.
 */
class NoticeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        val id = intent.getStringExtra(LiveNotice.ID) ?: return
        when (intent.action) {
            LiveNotice.SWIPED -> LiveNotice.swiped(app, id)
            LiveNotice.PRESSED -> {
                val what = intent.getStringExtra(LiveNotice.WHAT) ?: return
                // The answer comes from the internet: not on this thread, and
                // well inside the ten seconds Android allows.
                val pending = goAsync()
                Thread({
                    try {
                        LiveNotice.press(app, id, what)
                    } catch (_: Exception) {
                    } finally {
                        pending.finish()
                    }
                }, "go-notice").start()
            }
        }
    }
}
