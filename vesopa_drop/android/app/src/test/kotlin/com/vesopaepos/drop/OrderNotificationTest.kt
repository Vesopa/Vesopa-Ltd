package com.vesopaepos.drop

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** What the person sees and hears, on the oldest Android the app runs on, the newest and between. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [24, 28, 33, 36, 37], application = android.app.Application::class)
class OrderNotificationTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val sdk = Build.VERSION.SDK_INT

    @Before
    fun allow() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
    }

    private fun shown(order: String = ORDER): Notification? = manager.activeNotifications.singleOrNull { it.tag == order }?.notification

    private fun sent(key: String, stage: Int, state: String = "active", at: Long = 100, alert: Boolean = true, order: String = ORDER) =
        OrderNotification.show(context, OrderNews.ofMessage(message(key, stage, state, at, alert, order), 0)!!)

    private fun seen(key: String, stage: Int, state: String = "active") =
        OrderNotification.show(context, OrderNews.ofApp(look(key, stage, state))!!)

    /** The person swipes it away: Android takes it off, then says so. */
    private fun swipe() {
        val told = shadowOf(shown()!!.deleteIntent).savedIntent
        manager.cancel(ORDER, 1)
        OrderClosed().onReceive(context, told)
    }

    /** From Android 8 one that is alone in its group and leaves the sound to a summary is silent; before, it says so itself. */
    private val Notification.heard
        get() = if (sdk >= 26) {
            NotificationCompat.getGroupAlertBehavior(this) != NotificationCompat.GROUP_ALERT_SUMMARY
        } else {
            defaults and Notification.DEFAULT_SOUND != 0 && defaults and Notification.DEFAULT_VIBRATE != 0
        }
    private val Notification.lasting get() = flags and Notification.FLAG_ONGOING_EVENT != 0

    @Test
    fun `one notification moves through the steps in place`() {
        assertTrue(seen("placed", 1))
        assertEquals("Headline placed", shown()!!.extras.getString(Notification.EXTRA_TITLE))
        assertTrue(sent("accepted", 2, at = 100))
        assertTrue(sent("packed", 3, at = 200, alert = false))
        assertTrue(sent("out", 4, at = 300))
        assertEquals(1, manager.activeNotifications.size)
        val n = shown()!!
        assertEquals("Headline out", n.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Detail out", n.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
        assertEquals("Order 12, The Test Kitchen", n.extras.getCharSequence(Notification.EXTRA_SUB_TEXT).toString())
        assertTrue(sent("accepted", 2, order = OTHER))
        assertEquals(2, manager.activeNotifications.size)
        // A restaurant with no name leaves no comma behind.
        OrderNotification.show(context, OrderNews.ofMessage(message("out", 4, at = 400, order = OTHER) + ("restaurant" to ""), 0)!!)
        assertEquals("Order 12", shown(OTHER)!!.extras.getCharSequence(Notification.EXTRA_SUB_TEXT).toString())
    }

    @Test
    fun `stays while the order is on its way and has a bar of its steps`() {
        sent("out", 4)
        val n = shown()!!
        assertEquals(sdk >= 26, n.lasting)
        assertEquals(4, n.extras.getInt(Notification.EXTRA_PROGRESS))
        if (sdk >= 26) {
            assertEquals("order_updates", n.channelId)
            assertEquals(12 * 3600 * 1000L, n.timeoutAfter)
            val channel = manager.getNotificationChannel("order_updates")
            assertEquals("Order updates", channel.name)
            assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)
        }
        if (sdk >= 36) {
            assertEquals("android.app.Notification\$ProgressStyle", n.extras.getString(Notification.EXTRA_TEMPLATE))
            assertTrue(NotificationCompat.isRequestPromotedOngoing(n))
            // Everything Android asks of a Live Update. The first Android 16
            // still had another rule, and no Live Updates to show.
            if (sdk >= 37) assertTrue(n.hasPromotableCharacteristics())
            assertEquals("On way", n.shortCriticalText)
            val style = Notification.Builder.recoverBuilder(context, n).style as Notification.ProgressStyle
            assertEquals(4, style.progress)
            assertEquals(5, style.progressMax)
            assertEquals(5, style.progressSegments.size)
            assertNotNull(style.progressTrackerIcon)
        } else {
            assertEquals(5, n.extras.getInt(Notification.EXTRA_PROGRESS_MAX))
        }
    }

    @Test
    fun `sounds for a step once, and moves quietly otherwise`() {
        seen("placed", 1)
        assertFalse(shown()!!.heard)
        // The open app saw it first; the message still sounds.
        seen("accepted", 2)
        assertFalse(shown()!!.heard)
        sent("accepted", 2, at = 100)
        assertTrue(shown()!!.heard)
        assertEquals(0, shown()!!.flags and Notification.FLAG_ONLY_ALERT_ONCE)
        // The app looks again because of it: not drawn again, which would cut the sound off.
        assertTrue(seen("accepted", 2))
        assertTrue(shown()!!.heard)
        // The same message a second time.
        sent("accepted", 2, at = 105)
        assertEquals(100_000L, shown()!!.`when`)
        sent("packed", 3, at = 200, alert = false)
        assertFalse(shown()!!.heard)
        assertTrue(shown()!!.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)
        sent("out", 4, at = 300)
        assertTrue(shown()!!.heard)
        // The driver could not go after all, and another one does: news again.
        sent("packed", 3, at = 400, alert = false)
        sent("out", 4, at = 500)
        assertTrue(shown()!!.heard)
    }

    @Test
    fun `an older message changes nothing`() {
        sent("out", 4, at = 300)
        assertTrue(sent("accepted", 2, at = 200))
        assertEquals("Headline out", shown()!!.extras.getString(Notification.EXTRA_TITLE))
        sent("delivered", 5, "done", at = 400)
        sent("out", 4, at = 390)
        assertTrue(seen("out", 4))
        assertEquals("Headline delivered", shown()!!.extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun `finished can be swiped away and goes after fifteen minutes`() {
        sent("out", 4, at = 300)
        sent("delivered", 5, "done", at = 400)
        val n = shown()!!
        assertFalse(n.lasting)
        assertTrue(n.flags and Notification.FLAG_AUTO_CANCEL != 0)
        assertFalse(NotificationCompat.isRequestPromotedOngoing(n))
        if (sdk >= 26) assertEquals(15 * 60 * 1000L, n.timeoutAfter)
        assertEquals("Detail delivered", n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT).toString())
        assertEquals(0, n.extras.getInt(Notification.EXTRA_PROGRESS_MAX))
    }

    @Test
    fun `a problem stays, and refused is told in full, each in its own colour`() {
        sent("failed", 4, "problem")
        assertEquals(sdk >= 26, shown()!!.lasting)
        val amber = shown()!!.color
        sent("cancelled", 4, "stopped", at = 200)
        assertFalse(shown()!!.lasting)
        val grey = shown()!!.color
        sent("out", 4, order = OTHER)
        assertEquals(3, setOf(amber, grey, shown(OTHER)!!.color).size)
        assertEquals(0xFFA5C715.toInt(), shown(OTHER)!!.color)
    }

    @Test
    fun `a finished order with nothing on screen is news only if it is told with a sound`() {
        assertFalse(seen("served", 4, "done"))
        assertFalse(sent("served", 4, "done", alert = false, order = OTHER))
        assertEquals(0, manager.activeNotifications.size)
        assertTrue(sent("delivered", 5, "done", at = 200))
        assertNotNull(shown())
    }

    @Test
    fun `swiped away it stays away, and the next sound comes as an ordinary one`() {
        sent("accepted", 2, at = 100)
        swipe()
        assertFalse(seen("accepted", 2))
        assertFalse(seen("packed", 3))
        assertFalse(sent("packed", 3, at = 200, alert = false))
        assertNull(shown())
        assertTrue(sent("out", 4, at = 300))
        val n = shown()!!
        assertTrue(n.heard)
        assertFalse(n.lasting)
        assertFalse(NotificationCompat.isRequestPromotedOngoing(n))
        assertTrue(n.flags and Notification.FLAG_AUTO_CANCEL != 0)
        // While that one is there the app keeps it right.
        assertTrue(seen("delivered", 5, "done"))
        assertEquals("Headline delivered", shown()!!.extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun `gone by itself, by a restart say, it comes back with the next news`() {
        sent("accepted", 2, at = 100)
        manager.cancelAll()
        assertTrue(sent("packed", 3, at = 200, alert = false))
        assertFalse(shown()!!.heard)
    }

    @Test
    fun `a tap opens that order, and nobody else can change what it opens`() {
        sent("accepted", 2)
        sent("accepted", 2, order = OTHER)
        for (order in listOf(ORDER, OTHER)) {
            val tap = shadowOf(shown(order)!!.contentIntent)
            assertTrue(tap.isImmutable)
            assertTrue(tap.isActivity)
            assertEquals(MainActivity::class.java.name, tap.savedIntent.component!!.className)
            assertEquals(order, tap.savedIntent.getStringExtra("order"))
            // Flutter takes an address for a page of its own.
            assertNull(tap.savedIntent.data)
            assertTrue(tap.savedIntent.flags and Intent.FLAG_ACTIVITY_SINGLE_TOP != 0)
            assertTrue(shadowOf(shown(order)!!.deleteIntent).isImmutable)
        }
    }

    @Test
    fun `nothing is shown when notifications or this kind of them are off`() {
        shadowOf(manager).setNotificationsEnabled(false)
        assertFalse(sent("accepted", 2))
        shadowOf(manager).setNotificationsEnabled(true)
        if (sdk >= 26) {
            NotificationManagerCompat.from(context).createNotificationChannel(
                NotificationChannelCompat.Builder("order_updates", NotificationManagerCompat.IMPORTANCE_NONE).setName("x").build(),
            )
            assertFalse(sent("accepted", 2, at = 200))
        }
        assertEquals(0, manager.activeNotifications.size)
    }

    @Test
    fun `switched off, everything goes and nothing more comes`() {
        sent("accepted", 2)
        sent("accepted", 2, order = OTHER)
        OrderNotification.switchOff(context)
        assertFalse(sent("out", 4, at = 300))
        assertEquals(0, manager.activeNotifications.size)
        // On again: as if never seen.
        OrderMemory(context).off = false
        assertTrue(seen("out", 4))
    }

    @Test
    fun `what was told is kept for three days`() {
        val memory = OrderMemory(context)
        val told = Told("out", 4, 1, seen = 1_000_000, byApp = false, sounded = true, closed = true, look = 7)
        memory[ORDER] = told
        assertEquals(told, memory[ORDER])
        memory[OTHER] = told.copy(seen = told.seen + 2 * 24 * 3600)
        assertNotNull(memory[ORDER])
        memory[OTHER] = told.copy(seen = told.seen + 4 * 24 * 3600)
        assertNull(memory[ORDER])
    }
}
