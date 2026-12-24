package com.vesopa.go

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.mediarouter.media.MediaRouteSelector
import androidx.mediarouter.media.MediaRouter
import com.google.android.gms.cast.CastDevice
import com.google.android.gms.cast.CastMediaControlIntent
import com.google.android.gms.cast.LaunchOptions
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastOptions
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.OptionsProvider
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.SessionProvider
import com.google.android.gms.cast.framework.media.CastMediaOptions
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Vesopa's Google Cast app (cast.google.com/publish) and what is said to it. */
const val CAST_APP = "A4D52737"
const val CAST_WORDS = "urn:x-cast:com.vesopa.go"

/**
 * Google's Cast framework for Vesopa Go on a phone or tablet (named in
 * AndroidManifest.xml). [LaunchOptions.Builder.setAndroidReceiverCompatible]:
 * a TV with Vesopa Go from the Play Store opens the app itself
 * (CastScreenActivity.kt), any other one the web page.
 */
class CastOptionsProvider : OptionsProvider {
    override fun getCastOptions(context: Context): CastOptions = CastOptions.Builder()
        .setReceiverApplicationId(CAST_APP)
        .setLaunchOptions(LaunchOptions.Builder().setAndroidReceiverCompatible(true).build())
        // The kitchen's screen stays on when the phone that put it there leaves.
        .setStopReceiverApplicationWhenEndingSession(false)
        // lib/play/cast.dart finds a TV that is already on, on every device.
        .setResumeSavedSession(false)
        .setEnableReconnectionService(false)
        // A screen, not a film: the only media notification is Vesopa Play's own.
        .setCastMediaOptions(CastMediaOptions.Builder().setNotificationOptions(null).setMediaSessionEnabled(false).build())
        .build()

    override fun getAdditionalSessionProviders(context: Context): List<SessionProvider>? = null
}

/**
 * Casting through Google's framework, and Intent to Join (owner, 2026-12-24):
 * Google opens vesopago://cast/join when somebody taps its own notification or
 * Google Home for a TV that shows Vesopa, and the session is joined here.
 *
 * Dart side: lib/play/cast.dart. It asks here first and speaks to the TV itself
 * when this says no (no Google Play services, or the TV not found this way).
 */
class CastBridge(private val activity: Activity, messenger: BinaryMessenger) : SessionManagerListener<CastSession> {
    private class Ask(val id: String, val host: String, val port: Int, val message: String, val result: MethodChannel.Result)

    private val channel = MethodChannel(messenger, "com.vesopa.go/castsdk")
    private val main = Handler(Looper.getMainLooper())
    private val router by lazy { MediaRouter.getInstance(activity.applicationContext) }
    private var cast: CastContext? = null
    private var ask: Ask? = null
    private var joined: Intent? = null
    private var gone = false

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "show") return@setMethodCallHandler result.notImplemented()
            val message = call.argument<String>("message")
                ?: return@setMethodCallHandler result.error("args", "message", null)
            // Asked for another TV before the first one opened: the first is over.
            refuse("REPLACED", "Another TV was asked for")
            val a = Ask(plain(call.argument<String>("id")), call.argument<String>("host") ?: "", call.argument<Int>("port") ?: 0, message, result)
            ask = a
            withCast({ refuse("NO_CAST", it) }) { if (ask === a) open(it, a) }
        }
    }

    /** Google Play services' Cast, started the first time it is wanted. */
    private fun withCast(no: (String) -> Unit, go: (CastContext) -> Unit) {
        cast?.let { return go(it) }
        val play = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(activity)
        if (play != ConnectionResult.SUCCESS) return no("Google Play services: $play")
        CastContext.getSharedInstance(activity.applicationContext, background)
            .addOnSuccessListener {
                if (gone) return@addOnSuccessListener
                if (cast == null) it.sessionManager.addSessionManagerListener(this, CastSession::class.java)
                cast = it
                go(it)
            }
            .addOnFailureListener { no(it.message ?: "Google Cast did not start") }
    }

    // ---- Putting a screen on a TV ------------------------------------------------

    private fun open(cast: CastContext, a: Ask) {
        val now = cast.sessionManager.currentCastSession
        if (now?.isConnected == true && isIt(now.castDevice, a)) return send(now, a)
        val tvs = MediaRouteSelector.Builder().addControlCategory(CastMediaControlIntent.categoryForCast(CAST_APP)).build()
        router.addCallback(tvs, found, MediaRouter.CALLBACK_FLAG_REQUEST_DISCOVERY or MediaRouter.CALLBACK_FLAG_PERFORM_ACTIVE_SCAN)
        main.postDelayed(late, FIND_MS)
        choose()
    }

    private val found = object : MediaRouter.Callback() {
        override fun onRouteAdded(router: MediaRouter, route: MediaRouter.RouteInfo) = choose()
        override fun onRouteChanged(router: MediaRouter, route: MediaRouter.RouteInfo) = choose()
    }

    private val late = Runnable { refuse("LATE", "The TV did not answer Google Cast in time") }

    private fun choose() {
        val a = ask ?: return
        val route = router.routes.firstOrNull { it.isEnabled && isIt(it.extras?.let(CastDevice::getFromBundle), a) } ?: return
        stopLooking()
        main.postDelayed(late, OPEN_MS)
        // The framework starts the session: onSessionStarted.
        router.selectRoute(route)
    }

    private fun stopLooking() {
        router.removeCallback(found)
        main.removeCallbacks(late)
    }

    /** The TV Dart means: by its Cast id, or by its address (a group of speakers has a TV's address, not its port). */
    private fun isIt(d: CastDevice?, a: Ask): Boolean = d != null &&
        (a.id.isNotEmpty() && plain(d.deviceId) == a.id || a.host.isNotEmpty() && d.inetAddress?.hostAddress == a.host && d.servicePort == a.port)

    private fun send(session: CastSession, a: Ask) {
        try {
            session.sendMessage(CAST_WORDS, a.message).setResultCallback { s ->
                if (ask !== a) return@setResultCallback
                if (s.isSuccess) settle { it.success(true) } else refuse("SEND", s.statusMessage ?: "${s.statusCode}")
            }
        } catch (e: Exception) {
            refuse("SEND", e.message)
        }
    }

    private fun settle(say: (MethodChannel.Result) -> Unit) {
        val a = ask ?: return
        ask = null
        stopLooking()
        say(a.result)
    }

    private fun refuse(code: String, why: String?) = settle { it.error(code, why, null) }

    // ---- Intent to Join ------------------------------------------------------------

    /** MainActivity.onResume, as Google asks: each link is joined once, and not again from the list of recent apps. */
    fun join(intent: Intent?) {
        if (intent == null || intent === joined || !isJoin(intent)) return
        joined = intent
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        // Without it Vesopa Play still opens (lib/ui/deep_links.dart) and looks for the TV itself.
        withCast({}) { it.sessionManager.startSession(intent) }
    }

    // ---- What the session says -----------------------------------------------------

    override fun onSessionStarted(session: CastSession, sessionId: String) {
        val a = ask
        if (a != null && isIt(session.castDevice, a)) return send(session, a)
        val d = session.castDevice ?: return
        if (session.startedByIntentToJoin()) channel.invokeMethod("joined", mapOf(
            "id" to plain(d.deviceId), "name" to (d.friendlyName ?: ""), "model" to (d.modelName ?: ""),
            "host" to (d.inetAddress?.hostAddress ?: ""), "port" to d.servicePort,
        ))
    }

    override fun onSessionStartFailed(session: CastSession, error: Int) {
        if (ask?.let { isIt(session.castDevice, it) } == true) refuse("START", "Google Cast: $error")
    }

    /** Stopped with the TV's remote or by another device: Dart looks at the TV now, not in 20 seconds. */
    override fun onSessionEnded(session: CastSession, error: Int) = channel.invokeMethod("ended", null)

    override fun onSessionStarting(session: CastSession) {}
    override fun onSessionEnding(session: CastSession) {}
    override fun onSessionResuming(session: CastSession, sessionId: String) {}
    override fun onSessionResumed(session: CastSession, wasSuspended: Boolean) {}
    override fun onSessionResumeFailed(session: CastSession, error: Int) {}
    override fun onSessionSuspended(session: CastSession, reason: Int) {}

    /** The activity is going: nothing here may hold on to it. */
    fun close() {
        gone = true
        refuse("GONE", "Vesopa Go closed")
        cast?.sessionManager?.removeSessionManagerListener(this, CastSession::class.java)
    }

    companion object {
        private const val FIND_MS = 5_000L
        private const val OPEN_MS = 15_000L
        private val background by lazy { Executors.newSingleThreadExecutor() }

        /** The same address as in AndroidManifest.xml and in the Cast console's "Intent to Join URI". */
        fun isJoin(intent: Intent): Boolean = intent.data?.let { it.scheme == "vesopago" && it.host == "cast" && it.path == "/join" } == true

        /** Bonjour writes a Cast id without dashes, Google's framework with. */
        private fun plain(id: String?): String = (id ?: "").replace("-", "").lowercase()
    }
}
