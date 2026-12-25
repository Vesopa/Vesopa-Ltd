package com.vesopaepos.drop

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.annotation.ChecksSdkIntAtLeast
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * The Android half of order notifications (Dart: lib/data/push.dart).
 *
 * Nothing here asks the person anything unless Dart says `ask`, and Google is
 * asked for this device's token only once the person has said yes. In a build
 * without a google-services.json, or on a phone without Google Play services,
 * `status` says so and everything else answers "no".
 */
class PushBridge internal constructor(private val cloud: Cloud) :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    PluginRegistry.RequestPermissionsResultListener,
    PluginRegistry.NewIntentListener {
    constructor() : this(Google)

    private lateinit var context: Context
    private lateinit var memory: OrderMemory
    private var channel: MethodChannel? = null
    private var binding: ActivityPluginBinding? = null
    private val activity: Activity? get() = binding?.activity

    /** Dart has a page to open an order over (`opened`). Until then a tap waits. */
    private var ready = false
    private var launchedBy: String? = null

    /** `ask` calls waiting for the person's answer. */
    private val asking = mutableListOf<MethodChannel.Result>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        memory = OrderMemory(context)
        channel = MethodChannel(binding.binaryMessenger, "vesopa_drop/push").also { it.setMethodCallHandler(this) }
        current = this
        // Switched off with no internet, the token may still be there.
        if (memory.off) cloud.forget(context)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (current === this) current = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> {
                val permission = permission()
                result.success(mapOf("permission" to permission, "live" to (permission == GRANTED)))
            }
            "ask" -> ask(result)
            "token" -> token(result)
            "settings" -> {
                openSettings()
                result.success(null)
            }
            "opened" -> {
                ready = true
                result.success(launchedBy)
                launchedBy = null
            }
            "live" -> result.success(live(call.arguments as? Map<*, *>))
            "live.stop" -> {
                OrderNotification.switchOff(context)
                result.success(null)
            }
            "forget" -> {
                memory.off = true
                cloud.forget(context)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // ---- Permission --------------------------------------------------------

    private fun permission(): String = when {
        !cloud.ready(context) -> "unsupported"
        // Allowed by Android, but nobody has asked for order updates yet.
        OrderNotification.allowed(context) && !asks && !memory.wanted -> "ask"
        OrderNotification.allowed(context) -> {
            // Should they turn it off in Settings later, that was an answer.
            memory.answered = true
            GRANTED
        }
        !asks || hasPermission() || memory.answered || mayExplain() -> "denied"
        else -> "ask"
    }

    /**
     * Before Android 13 there is no question: notifications are on until the
     * person turns them off. The app's own button is the question there, and no
     * address leaves the phone before they have tapped it (the privacy page and
     * Google Play's Data safety answers say so).
     */
    @get:ChecksSdkIntAtLeast(api = Build.VERSION_CODES.TIRAMISU)
    private val asks get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU

    private fun hasPermission() =
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    /** True once the person has refused, and Android would let the app ask once more. */
    private fun mayExplain() = asks && activity?.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS) == true

    private fun ask(result: MethodChannel.Result) {
        if (!asks) memory.wanted = true
        val activity = activity
        if (!cloud.ready(context) || !asks || hasPermission() || activity == null) {
            result.success(cloud.ready(context) && OrderNotification.allowed(context))
            return
        }
        // One question on the screen at a time; everybody gets its answer.
        asking += result
        if (asking.size == 1) activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ASK)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != ASK) return false
        // Android calls it a refusal too when the question was only tapped away,
        // and then would show it again. After the second time it is taken as a
        // no: a button that does nothing helps nobody, Settings always works.
        if (hasPermission() || mayExplain() || ++memory.unanswered >= 2) memory.answered = true
        answerAll()
        return true
    }

    private fun answerAll() {
        val waiting = asking.toList()
        asking.clear()
        for (result in waiting) result.success(OrderNotification.allowed(context))
    }

    private fun openSettings() {
        // There from the start, so the person sees what can be turned on.
        OrderNotification.ensureChannel(context)
        // Whoever turns them on there has asked for them.
        if (!asks) memory.wanted = true
        val own = Intent("android.settings.APP_NOTIFICATION_SETTINGS")
            .putExtra("android.provider.extra.APP_PACKAGE", context.packageName)
            // Android 7's names for the same.
            .putExtra("app_package", context.packageName)
            .putExtra("app_uid", context.applicationInfo.uid)
        val app = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
        for (page in listOf(own, app)) {
            try {
                return (activity ?: context).startActivity(page.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (_: ActivityNotFoundException) {
                // The next one, then.
            }
        }
    }

    // ---- This device's token -----------------------------------------------

    /** Dart asks only while the switch is on, so this is also the person switching it on again. */
    private fun token(result: MethodChannel.Result) {
        if (permission() != GRANTED) {
            result.success(null)
            return
        }
        memory.off = false
        cloud.token(context) { token ->
            // Switched off while Google was thinking: that one goes as well.
            if (memory.off) cloud.forget(context)
            result.success(if (token.isNullOrEmpty() || memory.off) null else device(token))
        }
    }

    private fun live(args: Map<*, *>?): Boolean {
        val news = args?.let(OrderNews::ofApp) ?: return false
        if (permission() != GRANTED) return false
        memory.off = false
        return OrderNotification.show(context, news)
    }

    // ---- Taps --------------------------------------------------------------

    override fun onNewIntent(intent: Intent): Boolean {
        val order = tapped(intent) ?: return false
        if (ready) channel?.invokeMethod("open", order) else launchedBy = order
        return true
    }

    /**
     * The order whose notification started the app or brought it back, else null.
     * Any app may start this one with an intent of its own, so the id is
     * checked; it is taken off, so that it counts once.
     */
    private fun tapped(intent: Intent?): String? {
        val order = intent?.getStringExtra(OrderNotification.EXTRA_ORDER) ?: return null
        intent.removeExtra(OrderNotification.EXTRA_ORDER)
        // Opened again from the recent apps, with the intent of days ago.
        val again = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        return order.takeIf { !again && OrderNews.isOrder(it) }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addRequestPermissionsResultListener(this)
        binding.addOnNewIntentListener(this)
        tapped(binding.activity.intent)?.let { launchedBy = it }
    }

    override fun onDetachedFromActivity() {
        binding?.removeRequestPermissionsResultListener(this)
        binding?.removeOnNewIntentListener(this)
        binding = null
        // Its question went with it.
        answerAll()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    companion object {
        private const val GRANTED = "granted"

        /** Any number no plugin uses. */
        private const val ASK = 7301

        /** The open app, if it is. Messages reach OrderMessages, which does not know. */
        @Volatile
        private var current: PushBridge? = null

        private val main = Handler(Looper.getMainLooper())

        private fun device(token: String) = mapOf("kind" to "fcm", "token" to token)

        /** Something came in about this order: an open page of it can look again. */
        internal fun arrived(order: String) = tell("arrived", order)

        /** Google gave this device another address. */
        internal fun replaced(token: String) = tell("token", device(token))

        private fun tell(method: String, arguments: Any) {
            main.post { current?.channel?.invokeMethod(method, arguments) }
        }
    }
}
