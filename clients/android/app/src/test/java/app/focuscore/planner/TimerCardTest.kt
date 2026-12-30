package app.focuscore.planner

import android.app.Notification
import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.widget.Chronometer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class TimerCardTest {
    @Test
    fun pendingWritesScheduleARetryWithoutOptingInToListening() {
        val app = RuntimeEnvironment.getApplication() as DayApp
        val scheduler = app.getSystemService(android.app.job.JobScheduler::class.java)
        val recovery = SyncRecovery(app)
        val state = JSONObject().put("url", "https://sync.example.org").put("status", "Offline")
            .put("syncPending", true)
        assertFalse(app.companionEnabled)
        recovery.update(state, live = false)
        val pending = scheduler.allPendingJobs.single { it.service.className == PendingSyncJob::class.java.name }
        assertTrue(pending.isPersisted)
        assertTrue(pending.extras.isEmpty)
        assertNotNull(pending.requiredNetwork)
        assertEquals(android.app.job.JobInfo.BACKOFF_POLICY_EXPONENTIAL, pending.backoffPolicy)
        recovery.update(state.put("syncPending", false), live = false)
        assertNull(scheduler.getPendingJob(pending.id))
        assertFalse(app.companionEnabled)
    }

    @Test
    fun activeSyncWarningsNeverExposeDetailsOrAppearOnTheLockScreen() {
        val state = JSONObject().put("status", "Live").put("issue", "")
        assertNull(state.timerSyncWarning())
        state.put("status", "Check token").put("issue", "Private server detail")
        assertEquals("Check sync token", state.timerSyncWarning())
        val session = JSONObject().put("id", "a").put("title", "Writing")
            .put("start", 0L).put("end", 300000L).put("resting", false)
        for (locked in listOf(true, false)) {
            val display = TimerDisplay.from(session, 0, true, false, false, privateMode = locked,
                syncWarning = state.timerSyncWarning())
            assertEquals(if (locked) null else "Check sync token", display.syncWarning)
        }
    }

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
                val card = TimerCard(app, Notification.Builder(app, "timer"), timer.copy(pausedMs = paused))
                val notification = card.render(5000)
                assertFalse(notification.extras.toString().contains("Private"))
                assertEquals(paused == null, notification.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
                val hidden = TimerCard(app, Notification.Builder(app, "timer"), card.timer.copy(hideTime = true))
                val extras = hidden.render(5000).extras
                assertFalse(hidden.animates)
                assertFalse(extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
                assertFalse(extras.containsKey(Notification.EXTRA_PROGRESS))
                assertNull(extras.getString(Notification.EXTRA_SUB_TEXT))
                for (key in listOf(Notification.EXTRA_TITLE, Notification.EXTRA_TEXT)) {
                    val label = extras.getString(key)!!
                    assertFalse(label.contains("Private") || label.any(Char::isDigit))
                }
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
    fun stopwatchCountsFromTheRemoteStartWithoutAProgressTargetOrDeadline() {
        val app = RuntimeEnvironment.getApplication()
        val session = JSONObject().put("id", "watch").put("title", "Private project")
            .put("resting", false).put("countUp", true).put("start", 32000L).put("end", 0)
            .put("since", 80000L)
        fun card(text: Boolean, locked: Boolean = false) = TimerCard(app, Notification.Builder(app, "timer"),
            TimerDisplay.from(session, 12000L, true, true, text, privateMode = locked))
        val running = card(false)
        assertFalse(running.animates)
        assertEquals(0L, running.timer.milliseconds(19999))
        assertEquals(3600999L, running.timer.milliseconds(3620999))
        val record = running.render(0)
        assertEquals(20000L, record.`when`)
        assertTrue(record.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertFalse(record.extras.getBoolean(Notification.EXTRA_CHRONOMETER_COUNT_DOWN))
        assertFalse(record.extras.containsKey(Notification.EXTRA_PROGRESS))
        assertEquals("Counting up", record.extras.getString(Notification.EXTRA_TEXT))
        val fallback = card(true)
        assertTrue(fallback.animates)
        assertEquals("0s", fallback.chipText(999))
        assertEquals("1m", fallback.chipText(60000))
        assertEquals("1h", fallback.chipText(3600999))
        assertEquals(1000L, fallback.nextTick(0))
        assertEquals(60000L, fallback.nextTick(60000))
        assertEquals(500L, fallback.nextTick(119500))
        session.put("pause", 92999L)
        val paused = card(true, locked = true)
        assertFalse(paused.animates)
        assertEquals(60999L, paused.timer.milliseconds(400000))
        val frozen = paused.render(60999L)
        assertFalse(frozen.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertFalse(frozen.extras.toString().contains("Private"))
        assertEquals("Paused · 01:00 elapsed", frozen.extras.getString(Notification.EXTRA_TEXT))
        assertEquals("01:00", paused.chipText(60999))
    }

    @Test
    fun switchingToStopwatchCancelsTheAlarmAndChangesWidgetDirection() {
        val app = RuntimeEnvironment.getApplication() as DayApp
        val alarms = shadowOf(app.getSystemService(AlarmManager::class.java))
        // Anytime reminders are independent of the service's deadline.
        fun deadlines() = alarms.scheduledAlarms.count {
            it.operation?.let { intent -> shadowOf(intent).savedIntent.action == "wake" } == true
        }
        val widgets = shadowOf(AppWidgetManager.getInstance(app))
        val widget = widgets.createWidget(TodayWidget::class.java, R.layout.widget)
        fun clock() = widgets.getViewFor(widget).findViewById<Chronometer>(R.id.timer)
        val service = Robolectric.buildService(Live::class.java).create()
        val now = System.currentTimeMillis()
        val session = JSONObject().put("id", "a").put("title", "Sample").put("task", "t")
            .put("resting", false).put("start", now).put("end", now + 60000)
        val state = JSONObject().put("tasks", JSONArray()).put("offset", 0).put("session", session)
        val before = app.view
        try {
            app.view = state
            service.get().refresh()
            TodayWidget.update(app, state)
            assertTrue(clock().isCountDown)
            assertEquals(1, deadlines())
            session.put("id", "b").put("countUp", true).put("end", 0)
            service.get().refresh()
            TodayWidget.update(app, state)
            assertEquals(0, deadlines())
            assertFalse(clock().isCountDown)
            session.put("pause", now + 15999)
            TodayWidget.update(app, state)
            assertEquals("00:15", clock().text.toString())
        } finally {
            // Destroy drains the main looper, including pending widget reads.
            // Publish those against the real serial, never this fixture.
            app.view = before
            service.destroy()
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
        val remaining = timer.milliseconds(now = 5315000)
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
        val paused = extras(timer.copy(pausedMs = 60000, breakMinutes = 10))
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
        val starting = countdown.render(countdown.timer.milliseconds(now = 584000))
        assertEquals(588000L, starting.`when`)
        assertEquals(0, starting.extras.getInt(Notification.EXTRA_PROGRESS))
        assertEquals("5 min break", starting.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Starting soon", starting.extras.getString(Notification.EXTRA_TEXT))
        session.put("preparing", false)
        val running = card()
        val halfway = running.render(running.timer.milliseconds(now = 738000))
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
        val frozen = paused.render(paused.timer.milliseconds(now = 1200000))
        assertFalse(frozen.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
        assertEquals(500, frozen.extras.getInt(Notification.EXTRA_PROGRESS))
        assertEquals("Paused · 02:30 left", frozen.extras.getString(Notification.EXTRA_TEXT))
    }
}
