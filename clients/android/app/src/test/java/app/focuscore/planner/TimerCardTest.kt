package app.focuscore.planner

import android.app.Notification
import org.json.JSONArray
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
    fun lockedCardsAndCompletionAlertsOmitTaskNames() {
        val app = RuntimeEnvironment.getApplication() as DayApp
        val session = JSONObject().put("id", "a").put("title", "Private project")
            .put("start", 0L).put("end", 300000L)
        for (rest in listOf(false, true)) {
            val timer = TimerDisplay.from(session.put("resting", rest), 0, true, false, false, "Private next", true)
            assertNull(timer.nextTask)
            assertFalse(timer.title.contains("Private"))
            for (paused in listOf(null, 5000L)) {
                val card = TimerCard(app, Notification.Builder(app, "timer"), timer.copy(pausedLeft = paused))
                val notification = card.render(5000)
                assertFalse(notification.extras.toString().contains("Private"))
                assertEquals(paused == null, notification.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
            }
        }
        for ((alert, action) in listOf(
            app.phaseAlert(session, false) to "View break",
            app.phaseAlert(null, true) to "Choose next",
            app.phaseAlert(null, false) to "View plan",
        )) {
            assertEquals(action, alert.actions.single().title)
            assertTrue(alert.actions.single().actionIntent.isActivity)
            assertFalse(alert.extras.toString().contains("Private"))
            assertNull(alert.fullScreenIntent)
            assertEquals("phase", alert.channelId)
        }
    }

    @Test
    fun focusOnlyPreviewsTheFirstOpenStepOfTheCurrentTask() {
        val open = JSONObject().put("title", "Draft")
        val steps = JSONArray().put(JSONObject().put("title", "Plan").put("done", true))
            .put(open).put(JSONObject().put("title", "Send"))
        val tasks = JSONArray().put(JSONObject().put("id", "other"))
            .put(JSONObject().put("id", "current").put("subtasks", steps))
        val plan = JSONObject().put("tasks", tasks)
        val session = JSONObject().put("task", "current").put("resting", false)
        assertEquals("Draft", nextStep(plan, session))
        open.put("done", true)
        assertEquals("Send", nextStep(plan, session))
        assertNull(nextStep(plan, session.put("resting", true)))
        steps.getJSONObject(2).put("done", true)
        assertNull(nextStep(plan, session.put("resting", false)))
        assertNull(nextStep(plan, session.put("task", "")))
    }

    @Test
    fun textChipTracksDeadlineAcrossSleepAndTheLastMinute() {
        val app = RuntimeEnvironment.getApplication()
        val timer = TimerDisplay("id", "Notes", false, 5400000, 5400000, null, true, true, true)
        val card = TimerCard(app, Notification.Builder(app, "timer"), timer)
        assertEquals("1h 30m", card.chipText(5399900))
        val remaining = timer.remaining(now = 5315000)
        assertEquals("2m", card.chipText(remaining))
        val lastMinute = remaining - card.nextTick(remaining)
        assertEquals("60s", card.chipText(lastMinute))
        assertEquals("55s", card.chipText(lastMinute - card.nextTick(lastMinute)))
        assertEquals("9s", card.chipText(10000 - card.nextTick(10000)))
        assertEquals("1h", card.chipText(3600000))
        assertEquals("23h 59m", card.chipText(86340000))
    }

    @Test
    fun focusShowsTheNextTransitionAndHidesTheDeadlineOnPause() {
        val app = RuntimeEnvironment.getApplication()
        val timer = TimerDisplay("id", "Notes", false, 5400000, 5400000, null, true, false, false)
        fun extras(t: TimerDisplay) = TimerCard(app, Notification.Builder(app, "timer"), t).render(60000).extras
        val active = extras(timer.copy(breakMinutes = 10))
        assertEquals("Notes", active.getString(Notification.EXTRA_TITLE))
        assertEquals("1 hr 30 min focus", active.getString(Notification.EXTRA_SUB_TEXT))
        assertTrue(active.getString(Notification.EXTRA_TEXT)!!.startsWith("10 min break at "))
        assertTrue(extras(timer).getString(Notification.EXTRA_TEXT)!!.startsWith("Ends at "))
        val paused = extras(timer.copy(pausedLeft = 60000, breakMinutes = 10))
        assertEquals("Paused · 01:00 left", paused.getString(Notification.EXTRA_TEXT))
        assertFalse(paused.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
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
        assertEquals("5 min break", starting.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Starting soon", starting.extras.getString(Notification.EXTRA_TEXT))
        session.put("preparing", false)
        val running = card()
        val halfway = running.render(running.timer.remaining(now = 738000))
        assertNotNull(halfway.getLargeIcon())
        assertNotNull(halfway.smallIcon)
        assertEquals(888000L, halfway.`when`)
        assertTrue(halfway.extras.getBoolean(Notification.EXTRA_CHRONOMETER_COUNT_DOWN))
        assertTrue(halfway.extras.getString(Notification.EXTRA_TITLE)!!.startsWith("5 min break · Ends "))
        assertEquals("Completed · DSA", halfway.extras.getString(Notification.EXTRA_TEXT))
        assertEquals(500, halfway.extras.getInt(Notification.EXTRA_PROGRESS))
        val next = TimerCard(app, Notification.Builder(app, "timer"), running.timer.copy(nextTask = "Review"))
        assertEquals("Up next · Review", next.render(150000).extras.getString(Notification.EXTRA_TEXT))
        session.put("pause", 750000)
        val paused = card()
        assertFalse(paused.animates)
        val frozen = paused.render(paused.timer.remaining(now = 1200000))
        assertFalse(frozen.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertEquals(500, frozen.extras.getInt(Notification.EXTRA_PROGRESS))
        assertEquals("Paused · 02:30 left", frozen.extras.getString(Notification.EXTRA_TEXT))
    }
}
