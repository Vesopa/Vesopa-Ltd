package com.vesopaepos.drop

import android.content.Context
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailabilityLight
import com.google.android.gms.tasks.Task
import com.google.android.gms.tasks.Tasks
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * A message from the server: the next step of an order this device follows.
 *
 * It carries the facts and no notification of its own, so this is called
 * whether the app is open, in the background or closed, and what the person
 * sees is always drawn here (OrderNotification).
 */
class OrderMessages : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val news = OrderNews.ofMessage(message.data, sent = message.sentTime / 1000) ?: return
        if (OrderMemory(this).off) {
            // Sent before the server heard of it, or the token could not be
            // deleted then: there was no internet.
            Google.forget(this)
            return
        }
        OrderNotification.show(this, news)
        PushBridge.arrived(news.order)
    }

    /** The open app hands it to the server. A closed one asks for the token itself when it next starts. */
    override fun onNewToken(token: String) {
        if (!OrderMemory(this).off) PushBridge.replaced(token)
    }
}

/**
 * Google's delivery service: Android has no other way to wake an app that is
 * not running. It is only the road the messages take, and it is there only when
 * the app was built with a google-services.json (android/app/build.gradle.kts).
 *
 * It makes no address for this device by itself (firebase_messaging_auto_init_enabled
 * in the manifest): there is none until [token] asks for one.
 */
internal interface Cloud {
    fun ready(context: Context): Boolean

    /** This device's address, or null: no internet, or Google will not give one. */
    fun token(context: Context, answer: (String?) -> Unit)

    /** Deletes the address, if there is one. */
    fun forget(context: Context)
}

internal object Google : Cloud {
    /** Set and read on more than one thread: messages arrive on their own. */
    @Volatile
    private var deleting: Task<Void>? = null

    override fun ready(context: Context): Boolean {
        if (FirebaseApp.getApps(context).isEmpty()) return false
        // An old version or one that is just updating will do; none will not.
        return when (GoogleApiAvailabilityLight.getInstance().isGooglePlayServicesAvailable(context)) {
            ConnectionResult.SERVICE_MISSING, ConnectionResult.SERVICE_DISABLED, ConnectionResult.SERVICE_INVALID -> false
            else -> true
        }
    }

    override fun token(context: Context, answer: (String?) -> Unit) {
        // Switched off and on again at once: not the address that is just going.
        val gone = deleting ?: Tasks.forResult<Void>(null)
        gone.continueWithTask { FirebaseMessaging.getInstance().token }.addOnCompleteListener { task ->
            answer(if (task.isSuccessful) task.result else null)
        }
    }

    override fun forget(context: Context) {
        if (FirebaseApp.getApps(context).isEmpty()) return
        deleting = FirebaseMessaging.getInstance().deleteToken()
    }
}
