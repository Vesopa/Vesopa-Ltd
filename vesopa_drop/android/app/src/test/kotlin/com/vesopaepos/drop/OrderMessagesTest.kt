package com.vesopaepos.drop

import android.Manifest
import android.app.Application
import android.app.NotificationManager
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.RemoteMessage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** A message as Firebase hands it over, and Google's half in a build without a google-services.json. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [24, 36], application = Application::class)
class OrderMessagesTest {
    private val app: Application = RuntimeEnvironment.getApplication()
    private val service = Robolectric.buildService(OrderMessages::class.java).create().get()

    private val shown get() = app.getSystemService(NotificationManager::class.java).activeNotifications

    @Before
    fun allow() = shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun receive(data: Map<String, String>) = service.onMessageReceived(RemoteMessage.Builder("test").setData(data).build())

    @Test
    fun `a message is drawn, whether the app is open or not`() {
        receive(message("accepted", 2))
        assertEquals(ORDER, shown.single().tag)
        receive(mapOf("type" to "news", "headline" to "Buy one get one free"))
        receive(emptyMap())
        assertEquals(1, shown.size)
    }

    @Test
    fun `with the switch off a message is let go`() {
        OrderMemory(app).off = true
        receive(message("accepted", 2))
        service.onNewToken("new")
        assertTrue(shown.isEmpty())
    }

    @Test
    fun `without Google there is no address, and nothing breaks`() {
        assertTrue(FirebaseApp.getApps(app).isEmpty())
        assertFalse(Google.ready(app))
        Google.forget(app)
    }
}
