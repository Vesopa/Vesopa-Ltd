package com.vesopaepos.drop

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What is read from a message or from Dart, and which of two looks at an order is the older. */
class OrderNewsTest {
    @Test
    fun `reads a message as the server writes it`() {
        val news = OrderNews.ofMessage(message("accepted", 2, at = 1798137354), sent = 5)!!
        assertEquals(ORDER, news.order)
        assertEquals(12, news.number)
        assertEquals("accepted", news.key)
        assertEquals(2, news.stage)
        assertEquals(5, news.stages)
        assertEquals(1798137354L, news.at)
        assertTrue(news.alert)
        assertFalse(news.finished)
    }

    @Test
    fun `takes nothing that is not an order's message`() {
        fun without(vararg change: Pair<String, String?>) =
            OrderNews.ofMessage((message("out", 4) + change).filterValues { it != null }.mapValues { it.value!! }, 0)
        assertNotNull(without())
        assertNull(without("type" to "offer"))
        assertNull(without("type" to null))
        assertNull(without("order" to "../../settings12345"))
        assertNull(without("order" to "$ORDER\n"))
        assertNull(without("order" to "short"))
        assertNull(without("order" to "a".repeat(65)))
        assertNull(without("order" to null))
        assertNull(without("headline" to " "))
        assertNull(without("stage" to "four"))
        assertNull(without("stages" to null))
        assertNull(without("state" to "asleep"))
    }

    @Test
    fun `keeps what it draws within bounds`() {
        val news = OrderNews.ofMessage(message("out", 4) + mapOf("stage" to "900", "stages" to "70", "detail" to "x".repeat(5000)), 0)!!
        assertEquals(8, news.stages)
        assertEquals(8, news.stage)
        assertEquals(300, news.detail.length)
        val sent = OrderNews.ofMessage(message("out", 4) - "at", sent = 77)!!
        assertEquals(77L, sent.at)
    }

    @Test
    fun `reads what Dart gives`() {
        val news = OrderNews.ofApp(look("ready", 3))!!
        assertEquals(3, news.stage)
        assertNull(news.at)
        assertFalse(news.alert)
        // A number can come as a Long.
        assertEquals(12, OrderNews.ofApp(look("ready", 3) + ("number" to 12L))!!.number)
        assertNull(OrderNews.ofApp(look("ready", 3) - "stage"))
        assertNull(OrderNews.ofApp(emptyMap<String, Any>()))
    }

    @Test
    fun `between messages the server's time decides`() {
        val out = sent("out", 4, at = 100)
        assertTrue(sent("accepted", 2, at = 95).isOld(out.told(), NOW))
        assertFalse(sent("delivered", 5, at = 130, state = "done").isOld(out.told(), NOW))
        // The driver could not deliver, and another is being found.
        assertFalse(sent("packed", 3, at = 160).isOld(sent("failed", 4, at = 150, state = "problem").told(), NOW))
        // In the same second the further step is the later one.
        assertTrue(sent("accepted", 2, at = 100).isOld(out.told(), NOW))
        assertFalse(sent("delivered", 5, at = 100, state = "done").isOld(out.told(), NOW))
        // Refused after the driver had gone, then a late one from before.
        val stopped = sent("cancelled", 1, at = 200, state = "stopped")
        assertFalse(stopped.isOld(out.told(), NOW))
        assertTrue(sent("out", 4, at = 199).isOld(stopped.told(), NOW))
    }

    @Test
    fun `a message sent before the app looked does not take the order back`() {
        val seen = seen("out", 4).told(at = 0)
        assertTrue(sent("accepted", 2, at = NOW - 3).isOld(seen, NOW + 5))
        assertFalse(sent("packed", 3, at = NOW + 60).isOld(seen, NOW + 60))
        assertFalse(sent("delivered", 5, at = NOW - 3, state = "done").isOld(seen, NOW))
        // The same step again: that one may still have to be heard.
        assertFalse(sent("out", 4, at = NOW - 3).isOld(seen, NOW + 5))
    }

    @Test
    fun `the app's look from just before a message does not take the order back`() {
        val out = sent("out", 4, at = 100).told()
        assertTrue(seen("packed", 3).isOld(out, NOW + 2))
        assertFalse(seen("delivered", 5, state = "done").isOld(out, NOW + 2))
        assertFalse(seen("out", 4).isOld(out, NOW + 2))
        // Long after the message, what the app reads is how it is.
        assertFalse(seen("packed", 3).isOld(out, NOW + 600))
        val failed = sent("failed", 4, at = 100, state = "problem").told()
        assertTrue(seen("out", 4).isOld(failed, NOW + 2))
        assertFalse(seen("out", 4).isOld(failed, NOW + 600))
        // Finished is finished.
        assertTrue(seen("out", 4).isOld(sent("delivered", 5, at = 100, state = "done").told(), NOW + 600))
    }

    private fun sent(key: String, stage: Int, at: Long, state: String = "active") = OrderNews.ofMessage(message(key, stage, state, at), 0)!!

    private fun seen(key: String, stage: Int, state: String = "active") = OrderNews.ofApp(look(key, stage, state))!!

    private fun OrderNews.told(at: Long = this.at!!) =
        Told(key, rank, at = at, seen = NOW, byApp = this.at == null, sounded = false, closed = false, look = look)

    private companion object {
        const val NOW = 1_798_137_354L
    }
}
