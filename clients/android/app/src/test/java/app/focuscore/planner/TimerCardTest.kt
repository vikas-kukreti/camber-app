package app.focuscore.planner

import android.app.Notification
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class TimerCardTest {
    @Test
    fun textChipTracksDeadlineAcrossSleepAndTheLastMinute() {
        val app = RuntimeEnvironment.getApplication()
        val timer = TimerDisplay("id", "Notes", false, 5400000, 5400000, null, true, true, true)
        val card = TimerCard(app, Notification.Builder(app, "timer"), timer)
        assertEquals("1h 30m", card.chipText(5399900))
        val remaining = timer.remaining(now = 5315000)
        assertEquals("2 min", card.chipText(remaining))
        val lastMinute = remaining - card.nextTick(remaining)
        assertEquals("60s", card.chipText(lastMinute))
        assertEquals("50s", card.chipText(lastMinute - card.nextTick(lastMinute)))
    }

    @Test
    fun breakUsesLocalDeadlineAndFreezesAtTheRemotePause() {
        val app = RuntimeEnvironment.getApplication()
        val session =
            JSONObject()
                .put("id", "remote-rest")
                .put("title", "DSA")
                .put("resting", true)
                .put("start", 600000)
                .put("end", 900000)
        fun card(): TimerCard {
            val timer =
                TimerDisplay.from(session, 12000, enabled = true, promote = false, text = false)
            return TimerCard(app, Notification.Builder(app, "timer"), timer)
        }
        session.put("preparing", true)
        val countdown = card()
        val starting = countdown.render(countdown.timer.remaining(now = 584000))
        assertEquals(588000L, starting.`when`)
        assertEquals(0, starting.extras.getInt(Notification.EXTRA_PROGRESS))
        assertTrue(starting.extras.getString(Notification.EXTRA_TEXT)!!.contains("5 min break"))
        session.put("preparing", false)
        val running = card()
        val halfway = running.render(running.timer.remaining(now = 738000))
        assertEquals(888000L, halfway.`when`)
        assertTrue(halfway.extras.getBoolean(Notification.EXTRA_CHRONOMETER_COUNT_DOWN))
        assertTrue(halfway.extras.getString(Notification.EXTRA_TEXT)!!.contains("5 min break"))
        assertEquals(50, halfway.extras.getInt(Notification.EXTRA_PROGRESS))
        session.put("pause", 750000)
        val paused = card()
        assertFalse(paused.animates)
        val frozen = paused.render(paused.timer.remaining(now = 1200000))
        assertFalse(frozen.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertEquals(50, frozen.extras.getInt(Notification.EXTRA_PROGRESS))
        assertEquals("Paused · 02:30 left", frozen.extras.getString(Notification.EXTRA_TEXT))
    }
}
