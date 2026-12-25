package com.vesopaepos.drop

import android.Manifest
import android.app.Activity
import android.app.Application
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.lang.reflect.Proxy
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The channel as Dart uses it, with Google's half played by the test. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [24, 33, 37], application = Application::class)
class PushBridgeTest {
    private class FakeCloud : Cloud {
        var there = true
        var forgotten = 0
        var asked = 0
        var late: ((String?) -> Unit)? = null
        var answersLate = false

        override fun ready(context: Context) = there
        override fun token(context: Context, answer: (String?) -> Unit) {
            asked++
            if (answersLate) late = answer else answer("the-token")
        }
        override fun forget(context: Context) {
            forgotten++
        }
    }

    private val app: Application = RuntimeEnvironment.getApplication()
    private val cloud = FakeCloud()
    private val bridge = PushBridge(cloud)
    private val told = mutableListOf<Pair<String, Any?>>()
    private val asks = Build.VERSION.SDK_INT >= 33
    private lateinit var activity: Activity

    private val messenger = object : BinaryMessenger {
        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            assertEquals("vesopa_drop/push", channel)
            message!!.rewind()
            val call = StandardMethodCodec.INSTANCE.decodeMethodCall(message)
            told += call.method to call.arguments
        }
        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
    }

    /** Answers kept by a call: each exactly once. */
    private class Answer : MethodChannel.Result {
        val all = mutableListOf<Any?>()
        override fun success(result: Any?) {
            all += result
        }
        override fun error(code: String, message: String?, details: Any?) = throw AssertionError(code)
        override fun notImplemented() {
            all += "not implemented"
        }
    }

    private fun attach(intent: Intent = Intent(app, Activity::class.java)) {
        bridge.onAttachedToEngine(
            FlutterPluginBinding::class.java.constructors.single().newInstance(app, null, messenger, null, null, null, null) as FlutterPluginBinding,
        )
        activity = Robolectric.buildActivity(Activity::class.java, intent).setup().get()
        bridge.onAttachedToActivity(
            Proxy.newProxyInstance(javaClass.classLoader, arrayOf(ActivityPluginBinding::class.java)) { _, method, _ ->
                if (method.name == "getActivity") activity else null
            } as ActivityPluginBinding,
        )
    }

    private fun call(method: String, arguments: Any? = null) = Answer().also { bridge.onMethodCall(MethodCall(method, arguments), it) }

    private fun allow() = shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun permission() = (call("status").all.single() as Map<*, *>)["permission"]

    /** The person answers, or taps the question away. */
    private fun answer(yes: Boolean, mayAskAgain: Boolean = false) {
        if (yes) allow()
        shadowOf(app.packageManager).setShouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS, mayAskAgain)
        assertTrue(
            bridge.onRequestPermissionsResult(
                7301,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                intArrayOf(if (yes) PackageManager.PERMISSION_GRANTED else PackageManager.PERMISSION_DENIED),
            ),
        )
    }

    private val shown get() = app.getSystemService(NotificationManager::class.java).activeNotifications.size

    @Before
    fun fresh() {
        // Before Android 13 notifications are on; from then on they follow the permission.
        shadowOf(app.getSystemService(NotificationManager::class.java)).setNotificationsEnabled(true)
        shadowOf(app).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        if (asks) follow(false)
    }

    /** Robolectric keeps the two apart; Android 13 does not. */
    private fun follow(on: Boolean) = shadowOf(app.getSystemService(NotificationManager::class.java)).setNotificationsEnabled(on)

    @Test
    fun `a build without Firebase answers no to everything and draws nothing`() {
        cloud.there = false
        allow()
        attach()
        assertEquals(mapOf("permission" to "unsupported", "live" to false), call("status").all.single())
        assertEquals(false, call("ask").all.single())
        assertNull(call("token").all.single())
        assertEquals(false, call("live", look("out", 4)).all.single())
        call("live.stop")
        call("forget")
        assertEquals(0, cloud.asked)
        assertEquals(0, shown)
    }

    @Test
    fun `asks once, and yes brings the token`() {
        attach()
        if (!asks) return
        assertEquals("ask", permission())
        assertNull(call("token").all.single())
        assertEquals(0, cloud.asked)
        val first = call("ask")
        val second = call("ask")
        assertTrue(first.all.isEmpty())
        assertEquals(listOf(Manifest.permission.POST_NOTIFICATIONS), shadowOf(activity).lastRequestedPermission.requestedPermissions.toList())
        follow(true)
        answer(yes = true)
        assertEquals(listOf<Any?>(true), first.all)
        assertEquals(listOf<Any?>(true), second.all)
        assertEquals("granted", permission())
        assertEquals(mapOf("kind" to "fcm", "token" to "the-token"), call("token").all.single())
        // Turned off later in Settings: that was an answer, not a question still to put.
        follow(false)
        shadowOf(app).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        assertEquals("denied", permission())
    }

    @Test
    fun `before Android 13 the app's own button is the question, and nothing is sent or drawn before it`() {
        attach()
        if (asks) return
        assertEquals(mapOf("permission" to "ask", "live" to false), call("status").all.single())
        assertNull(call("token").all.single())
        assertEquals(false, call("live", look("out", 4)).all.single())
        assertEquals(0, cloud.asked)
        assertEquals(0, shown)
        assertEquals(true, call("ask").all.single())
        assertEquals(mapOf("permission" to "granted", "live" to true), call("status").all.single())
        assertEquals(mapOf("kind" to "fcm", "token" to "the-token"), call("token").all.single())
        // Off and on in the phone's own Settings.
        follow(false)
        assertEquals("denied", permission())
        assertEquals(false, call("ask").all.single())
        follow(true)
        assertEquals("granted", permission())
    }

    @Test
    fun `before Android 13, on in the phone's Settings from here is a yes`() {
        attach()
        if (asks) return
        follow(false)
        assertEquals("denied", permission())
        call("settings")
        assertEquals("denied", permission())
        follow(true)
        assertEquals("granted", permission())
    }

    @Test
    fun `no is no, tapped away twice too`() {
        attach()
        if (!asks) return
        val away = call("ask")
        answer(yes = false)
        assertEquals(listOf<Any?>(false), away.all)
        assertEquals("ask", permission())
        call("ask")
        answer(yes = false)
        assertEquals("denied", permission())
    }

    @Test
    fun `refused is denied at once`() {
        attach()
        if (!asks) return
        call("ask")
        answer(yes = false, mayAskAgain = true)
        assertEquals("denied", permission())
        shadowOf(app.packageManager).setShouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS, false)
        assertEquals("denied", permission())
    }

    @Test
    fun `an answer that belongs to somebody else is left alone`() {
        attach()
        assertFalse(bridge.onRequestPermissionsResult(99, emptyArray(), IntArray(0)))
    }

    @Test
    fun `the window going away answers whoever waits`() {
        attach()
        if (!asks) return
        val waiting = call("ask")
        bridge.onDetachedFromActivity()
        assertEquals(listOf<Any?>(false), waiting.all)
    }

    @Test
    fun `live draws, moves and ends the order's notification`() {
        granted()
        assertEquals(true, call("live", look("accepted", 2)).all.single())
        assertEquals(true, call("live", look("out", 4)).all.single())
        assertEquals(1, shown)
        assertEquals(true, call("live", look("delivered", 5, "done")).all.single())
        assertEquals(false, call("live", look("delivered", 5, "done", order = OTHER)).all.single())
        assertEquals(false, call("live", mapOf("order" to "x")).all.single())
        assertEquals(false, call("live").all.single())
        assertEquals("not implemented", call("nonsense").all.single())
    }

    @Test
    fun `switched off nothing comes, and the token goes, even one still on its way`() {
        granted()
        call("live", look("accepted", 2))
        cloud.answersLate = true
        val asked = call("token")
        call("live.stop")
        call("forget")
        assertEquals(0, shown)
        assertTrue(OrderMemory(app).off)
        assertEquals(1, cloud.forgotten)
        cloud.late!!("the-token")
        assertEquals(listOf<Any?>(null), asked.all)
        assertEquals(2, cloud.forgotten)
        // The next start tries again: there may have been no internet.
        bridge.onAttachedToEngine(
            FlutterPluginBinding::class.java.constructors.single().newInstance(app, null, messenger, null, null, null, null) as FlutterPluginBinding,
        )
        assertEquals(3, cloud.forgotten)
        // On again.
        cloud.answersLate = false
        assertEquals(mapOf("kind" to "fcm", "token" to "the-token"), call("token").all.single())
        assertFalse(OrderMemory(app).off)
    }

    @Test
    fun `the tap that launched the app waits for Dart, later ones go straight there`() {
        attach(tap(ORDER))
        bridge.onNewIntent(tap(OTHER))
        assertTrue(told.isEmpty())
        assertEquals(OTHER, call("opened").all.single())
        assertNull(call("opened").all.single())
        assertTrue(bridge.onNewIntent(tap(ORDER)))
        assertEquals(listOf<Pair<String, Any?>>("open" to ORDER), told)
    }

    @Test
    fun `a tap counts once, and only for an order`() {
        val tap = tap(ORDER)
        attach(tap)
        assertEquals(ORDER, call("opened").all.single())
        assertFalse(bridge.onNewIntent(activity.intent))
        assertFalse(bridge.onNewIntent(tap("../../other/page/00")))
        assertFalse(bridge.onNewIntent(Intent(Intent.ACTION_MAIN)))
        assertFalse(bridge.onNewIntent(tap(ORDER).addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)))
        assertTrue(told.isEmpty())
    }

    @Test
    fun `the open app hears of messages and new tokens, a closed one does not`() {
        attach()
        PushBridge.arrived(ORDER)
        PushBridge.replaced("new")
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(listOf("arrived" to ORDER, "token" to mapOf("kind" to "fcm", "token" to "new")), told)
        bridge.onDetachedFromEngine(
            FlutterPluginBinding::class.java.constructors.single().newInstance(app, null, messenger, null, null, null, null) as FlutterPluginBinding,
        )
        PushBridge.arrived(ORDER)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, told.size)
    }

    @Test
    fun `settings opens this app's own notification page`() {
        attach()
        call("settings")
        val page = shadowOf(activity).nextStartedActivity
        assertEquals("android.settings.APP_NOTIFICATION_SETTINGS", page.action)
        assertEquals(app.packageName, page.getStringExtra("android.provider.extra.APP_PACKAGE"))
    }

    private fun granted() {
        allow()
        follow(true)
        attach()
        if (!asks) call("ask")
    }

    private fun tap(order: String) = Intent(app, Activity::class.java).putExtra("order", order)
}
