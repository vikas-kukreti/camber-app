package app.focuscore.planner

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.widget.FrameLayout
import android.widget.TextView
import java.time.Duration
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowToast

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class FocusScreenTest {
    @Test fun plannedTimeUsesCompactUnits() {
        assertEquals("50m", plannedDuration(50))
        assertEquals("1h", plannedDuration(60))
        assertEquals("1h 35m", plannedDuration(95))
        assertEquals("24h", plannedDuration(1440))
    }

    private fun View.nodes(): Sequence<View> = sequence {
        yield(this@nodes)
        if (this@nodes is ViewGroup)
            for (i in 0 until childCount) yieldAll(getChildAt(i).nodes())
    }

    @Test fun repeatedToggleClicksSubmitOnceButTheNewVerbAndFailedRetriesRemainAvailable() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        fun settle() {
            val limit = System.nanoTime() + 5_000_000_000L
            while ((app.view == null || app.pendingCommands != 0) && System.nanoTime() < limit) {
                shadowOf(Looper.getMainLooper()).idle()
                Thread.yield()
            }
            assertNotNull(app.view)
            assertEquals(0, app.pendingCommands)
        }
        try {
            settle()
            // Keep the main looper paused between clicks. A stale target exercises
            // the real error path without modifying the shared native plan.
            val session = JSONObject().put("id", "replaced-session")
            val pause = host.pauseButton(session)
            val resume = host.pauseButton(JSONObject(session.toString()).put("pause", 1234))
            for ((index, button) in listOf(pause, resume).withIndex()) {
                assertEquals(if (index == 0) "Pause" else "Resume", button.contentDescription)
                assertTrue(button.performClick())
                assertTrue(button.performAccessibilityAction(
                    android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK, null))
                assertTrue(button.isEnabled && button.isFocusable)
                assertEquals(index + 1, app.pendingCommands)
            }
            settle()
            assertTrue(ShadowToast.getTextOfLatestToast().startsWith("The plan changed"))
            pause.performClick()
            assertEquals(1, app.pendingCommands)
            settle()
        } finally {
            controller.pause().stop().destroy()
        }
    }

    @Test fun stopwatchStartsAtZeroCountsFullSecondsAndKeepsSyncedPauseTime() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.findViewById<ViewGroup>(android.R.id.content)
        val state = JSONObject().put("offset", 17000)
        val start = System.currentTimeMillis() + 17000
        val session = JSONObject().put("task", "").put("title", "Stopwatch").put("resting", false)
            .put("countUp", true).put("start", start).put("end", 0)
        val clock = SessionClock(host, state, session, compact = true)
        val compact = host.timer(state, session, clock, false, {}, {})
        root.addView(compact)
        clock.onVisibilityAggregated(true)
        val main = shadowOf(Looper.getMainLooper())
        assertEquals("00:00", clock.text.toString())
        main.idleFor(Duration.ofMillis(1200))
        assertEquals("00:01", clock.text.toString())
        assertEquals("00:01 elapsed", clock.contentDescription)
        clock.onVisibilityAggregated(false)
        main.idleFor(Duration.ofSeconds(3))
        assertEquals("00:01", clock.text.toString())
        clock.onVisibilityAggregated(true)
        assertEquals("00:04", clock.text.toString())
        root.removeView(compact)
        session.put("pause", start + 3600999)
        assertEquals("1:00:00", SessionClock(host, state, session).text.toString())
        assertEquals("No time limit", host.phaseDetail(state, session))
        controller.pause().stop().destroy()
    }

    @Suppress("DEPRECATION")
    @Test fun immersiveAnnouncesEachForegroundPhaseOnceAndNeverReadsTicks() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.findViewById<ViewGroup>(android.R.id.content)
        val manager = host.getSystemService(AccessibilityManager::class.java)
        val enabled = manager.isEnabled
        val focused = host.app.agendaFocused
        val announcements = mutableListOf<String>()
        val parent = object : FrameLayout(host) {
            override fun onRequestSendAccessibilityEvent(child: View, event: AccessibilityEvent): Boolean {
                if (event.eventType == AccessibilityEvent.TYPE_ANNOUNCEMENT) {
                    assertNull(event.contentDescription)
                    announcements.add(event.text.single().toString())
                }
                return super.onRequestSendAccessibilityEvent(child, event)
            }
        }
        val screen = ImmersiveTimer(host, ImmersiveSession("s")) {}
        val state = JSONObject().put("offset", 0)
        val now = System.currentTimeMillis()
        val session = JSONObject().put("id", "s").put("task", "a").put("title", "Break")
            .put("resting", false).put("start", now).put("end", now + 1_500_000)
        fun publish() {
            screen.bind(state, session)
            screen.bind(state, JSONObject(session.toString())) // Same phase from sync.
        }
        fun tick() {
            val clock = screen.nodes().filterIsInstance<SessionClock>().single()
            clock.onVisibilityAggregated(true)
            val before = clock.text.toString()
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(2200))
            assertNotEquals(before, clock.text.toString())
            assertTrue(screen.nodes().all { it.accessibilityLiveRegion == View.ACCESSIBILITY_LIVE_REGION_NONE })
        }
        try {
            shadowOf(manager).setEnabled(true)
            host.app.agendaFocused = true
            root.addView(parent)
            parent.addView(screen)
            publish()
            tick()
            assertTrue(announcements.isEmpty())

            // The visible title is already "Break". Preparation and rest are
            // distinct transitions even though the title never changes.
            session.put("id", "s-rest").put("resting", true).put("preparing", true)
                .put("start", now + 7_000).put("end", now + 307_000)
            publish()
            assertEquals(listOf("Preparing for break"), announcements)
            session.put("preparing", false)
            publish()
            tick()
            assertEquals(listOf("Preparing for break", "Break"), announcements)

            host.focusPrefs.edit().putBoolean(hideFocusDigits, true).apply()
            publish()
            assertTrue(screen.nodes().none { it is SessionClock })
            session.put("id", "s:1").put("resting", false).put("title", "Private task")
            publish()
            session.put("title", "Edited private task")
            publish()
            assertTrue(screen.nodes().none { it is SessionClock })
            assertEquals(listOf("Preparing for break", "Break", "Focusing"), announcements)

            // A background break belongs to the notification. Refocusing,
            // rebinding and changing visibility must not repeat the alert.
            host.app.agendaFocused = false
            session.put("id", "s:1-rest").put("resting", true)
            publish()
            host.app.agendaFocused = true
            publish()
            host.focusPrefs.edit().putBoolean(hideFocusDigits, false).apply()
            publish()
            assertTrue(screen.nodes().any { it is SessionClock })
            assertEquals(listOf("Preparing for break", "Break", "Focusing"), announcements)
        } finally {
            root.removeView(parent)
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            host.app.agendaFocused = focused
            shadowOf(manager).setEnabled(enabled)
            controller.pause().stop().destroy()
        }
    }

    @Test fun immersivePhaseAndDurationAreAvailableSeparatelyWithoutExtraLabels() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.findViewById<ViewGroup>(android.R.id.content)
        val now = System.currentTimeMillis()
        val state = JSONObject().put("offset", 0)
        val session = JSONObject().put("id", "s").put("task", "a").put("title", "Plan summer trip")
            .put("resting", false).put("start", now).put("pause", now).put("end", now + 1_500_000)
        val screen = ImmersiveTimer(host, ImmersiveSession("s")) {}
        fun checkLabels(title: String, description: String, reading: String? = null, duration: String? = null) {
            screen.bind(state, session)
            assertTrue(screen.nodes().all { it.isAttachedToWindow })
            val labels = screen.nodes().filterIsInstance<TextView>().toList()
            val visible = listOfNotNull(title, reading)
            assertEquals(visible, labels.map { it.text.toString() })
            assertEquals(visible, labels.map { it.createAccessibilityNodeInfo().text.toString() })
            assertEquals(listOfNotNull(Design.exitImmersive, description, duration),
                screen.nodes().mapNotNull { it.createAccessibilityNodeInfo().contentDescription?.toString() }.toList())
            assertTrue(screen.nodes().all { it.accessibilityLiveRegion == View.ACCESSIBILITY_LIVE_REGION_NONE })
            assertTrue(screen.nodes().single { it.isClickable } === screen)
            assertNull(labels.filterIsInstance<SessionClock>().singleOrNull()?.contentDescription)
        }
        try {
            // Android populates the standard accessibility descriptions only on attached views.
            root.addView(screen)
            checkLabels("Plan summer trip", "Paused · Plan summer trip", "25:00", "25 minutes remaining")
            session.put("title", "Break")
            checkLabels("Break", "Paused · Task: Break", "25:00", "25 minutes remaining")
            session.put("resting", true).put("title", "Private task").put("end", now + 61_000)
            checkLabels("Break", "Paused · Break", "01:01", "1 minute, 1 second remaining")
            session.put("resting", false).put("countUp", true).put("pause", now + 3_602_000)
            checkLabels("Private task", "Paused · Private task", "1:00:02", "1 hour, 2 seconds elapsed")
            session.put("pause", now)
            checkLabels("Private task", "Paused · Private task", "00:00", "0 seconds elapsed")
            host.focusPrefs.edit().putBoolean(hideFocusDigits, true).apply()
            checkLabels("Private task", "Paused · Private task")
            session.remove("pause")
            checkLabels("Private task", "Counting up · Private task")
            session.put("countUp", false).put("title", "Break")
            checkLabels("Break", "Focusing · Task: Break")
            session.put("resting", true).put("preparing", true)
            checkLabels("Break", "Preparing for break")
            session.put("pause", now)
            checkLabels("Break", "Paused · Preparing for break")
            session.remove("pause")
            session.put("preparing", false)
            checkLabels("Break", "Break")
        } finally {
            root.removeView(screen)
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            controller.pause().stop().destroy()
        }
    }

    @Test fun hiddenTimeSurvivesPauseAndPrivateActionsStayOffTheLockedLayout() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val start = System.currentTimeMillis()
        val task = JSONObject().put("id", "a").put("resumeNote", "Private note")
        val state = JSONObject().put("tasks", JSONArray().put(task)).put("offset", 0)
        val session = JSONObject().put("task", "a").put("title", "Private task").put("resting", false)
            .put("countUp", true).put("start", start).put("end", 0)
        host.getSharedPreferences("prefs", 0).edit().putString("focusScenery", "summit").apply()
        fun focus() = host.focusScreen(state, session, "Private task") {}
        fun locked() = host.focusLayout(state, session, "Hide timer", {}) {}
        val timer = focus()
        assertEquals(Design.immersiveMode, timer.findViewWithTag<View>(TimerAction.Immersive).contentDescription)
        assertEquals("Timer options", timer.findViewWithTag<View>(TimerAction.Options).contentDescription)
        assertNull(timer.findViewWithTag<View>("session-rail"))
        assertTrue(timer.nodes().any { it.contentDescription == "Resume note: Private note" })
        host.focusPrefs.edit().putBoolean(hideFocusDigits, true).apply()
        val hidden = focus()
        assertTrue(hidden.nodes().none { it is SessionClock || it is TextView && it.text == "No time limit" })
        assertEquals(listOf("Counting up", "Private task", "Private note"),
            hidden.nodes().filterIsInstance<TextView>().take(3).map { it.text.toString() }.toList())
        val compactClock = SessionClock(host, state, session)
        val bar = host.currentTask(task.put("title", "Private task"), session, compactClock, {}, {}, {})
        assertNull(bar.findViewWithTag<View>(TimerAction.Add))
        for (action in listOf(TimerAction.Toggle, TimerAction.Finish, TimerAction.Options))
            assertTrue(bar.findViewWithTag<View>(action).isClickable)
        assertTrue(compactClock.hideDigits && compactClock.text.isEmpty())
        assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO, compactClock.importantForAccessibility)
        val rest = JSONObject(session.toString()).put("resting", true).put("remainingFocus", 15)
        assertEquals("Private task", upNext(state, rest, hideTime = true))
        assertEquals("Private task · 15 min", upNext(state, rest))
        val timed = JSONObject(session.toString()).put("countUp", false).put("end", start + 60000)
            .put("keepOpen", true).put("preparing", true)
        val quiet = host.focusScreen(state, timed, "Private task") {}
        assertEquals("Starting soon", quiet.findViewWithTag<TextView>("session-phase").text.toString())
        assertTrue(quiet.nodes().none { it is SessionClock || it.tag == "session-rail" ||
            it.tag == "session-detail" && it is TextView })
        assertTrue(locked().nodes().none { it is SessionClock })
        session.put("pause", start + 12600)
        val paused = focus()
        assertEquals("Resume", paused.findViewWithTag<View>(TimerAction.Toggle).contentDescription)
        assertNotNull(paused.findViewWithTag<View>(TimerAction.Options))
        assertEquals("Capture thought", paused.findViewWithTag<View>(TimerAction.Capture).contentDescription)
        assertTrue(paused.nodes().none { it is SessionClock })
        assertEquals(Design.immersiveMode, paused.findViewWithTag<View>(TimerAction.Immersive).contentDescription)
        host.focusPrefs.edit().putBoolean(hideFocusDigits, false).apply()
        val minimal = focus()
        assertEquals("00:12", minimal.nodes().filterIsInstance<SessionClock>().single().text.toString())
        val locked = locked()
        assertTrue(locked.nodes().none {
            it.contentDescription?.contains("Private") == true || it is TextView && it.text.contains("Private")
        })
        for (action in listOf(TimerAction.Note, TimerAction.Capture, TimerAction.Immersive, TimerAction.Options,
            TimerAction.Stop, TimerAction.Finish, "session-caption"))
            assertNull(locked.findViewWithTag<View>(action))
        minimal.findViewWithTag<View>(TimerAction.Capture).performClick()
        assertTrue(host.currentPage!!.nodes().filterIsInstance<TextView>().any { it.text == "Capture a thought" })
        controller.pause().stop().destroy()
    }

    @Test fun allTimersHaveVisibilityOptionsButOnlyTasksHaveSeparateStopAndFinish() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val task = JSONObject().put("id", "a").put("title", "Brief").put("resumeNote", "Continue here")
        val state = JSONObject().put("tasks", JSONArray().put(task)).put("offset", 0)
        val now = System.currentTimeMillis()
        val session = JSONObject().put("id", "s").put("task", "a").put("title", "Brief")
            .put("resting", false).put("start", now).put("end", now + 60000)
        val free = JSONObject(session.toString()).put("task", "")
        val rest = JSONObject(session.toString()).put("resting", true).put("remainingFocus", 5)
        for ((s, action) in listOf(free to Design.endSession, rest to Design.skipBreak)) {
            val timer = host.focusScreen(state, s, "Timer") {}
            assertEquals(action, timer.findViewWithTag<View>(TimerAction.Finish).contentDescription)
            timer.findViewWithTag<View>(TimerAction.Options).performClick()
            val menu = host.currentPage!!
            assertEquals("Hide time", menu.findViewWithTag<View>(TimerAction.Visibility).contentDescription)
            assertNull(menu.findViewWithTag<View>(TimerAction.Stop))
            menu.dismiss()
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
            assertTrue(timer.nodes().none { it.contentDescription == "Resume note: Continue here" })
        }
        val timer = host.focusScreen(state, session, "Brief") {}
        assertEquals(Design.finishTask, timer.findViewWithTag<View>(TimerAction.Finish).contentDescription)
        assertNull(timer.findViewWithTag<View>(TimerAction.Note))
        assertNull(timer.findViewWithTag<View>(TimerAction.Stop))
        timer.findViewWithTag<View>(TimerAction.Options).performClick()
        val menu = host.currentPage!!
        assertEquals(listOf(TimerAction.Add, TimerAction.Note, TimerAction.Edit, TimerAction.Visibility, TimerAction.Stop),
            menu.nodes().mapNotNull { it.tag as? TimerAction }.toList())
        assertEquals("Edit resume note", menu.findViewWithTag<View>(TimerAction.Note).contentDescription)
        assertEquals(endKeepingTask, menu.findViewWithTag<View>(TimerAction.Stop).contentDescription)
        controller.pause().stop().destroy()
    }

    private fun checkLayout(width: Int, height: Int) {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val task = JSONObject().put("id", "a").put("day", "").put("done", false)
            .put("subtasks", JSONArray().put(JSONObject().put("title", "Outline")))
        val state = JSONObject().put("tasks", JSONArray().put(task)).put("offset", 25000)
        val now = System.currentTimeMillis() + 25000
        val session = JSONObject().put("task", "a").put("resting", false).put("pause", now)
            .put("start", now - 3600000).put("end", now + 3600000)
            .put("title", "Write project brief")
        val timer = host.timer(state, session, SessionClock(host, state, session, compact = true), false, {}, {})
        timer.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
        timer.layout(0, 0, width, timer.measuredHeight)
        val lines = timer.findViewWithTag<View>(TimerAction.Expand).nodes().filterIsInstance<TextView>().toList()
        assertEquals(listOf("Paused", "Write project brief", "1:00:00"), lines.map { it.text.toString() })
        assertEquals("Paused · Write project brief", lines[1].contentDescription)
        assertTrue(lines.all { it.lineCount == 1 && it.layout.getLineWidth(0) <= it.width + 1 })
        assertEquals(Design.pauseSignal(host.dark), lines.first().currentTextColor)
        assertEquals(host.ink, lines.last().currentTextColor)
        assertNotNull(timer.findViewWithTag<View>("session-rail"))
        run {
            fun fullscreen() = host.focusScreen(state, session, "Write project brief") {}.also {
                it.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
                it.layout(0, 0, width, height)
            }
            val before = fullscreen()
            task.put("resumeNote", "Start here")
            val view = fullscreen()
            for (key in listOf("session-phase", "session-caption", "session-clock", "session-rail")) {
                assertEquals(key, before.findViewWithTag<View>(key).top, view.findViewWithTag<View>(key).top)
            }
            assertEquals(host.paper, (view.background as android.graphics.drawable.ColorDrawable).color)
            val clock = view.nodes().filterIsInstance<SessionClock>().single()
            assertEquals("1:00:00", clock.text.toString())
            assertEquals(.5f, clock.progress, 0f)
            assertEquals("tnum", clock.fontFeatureSettings)
            assertTrue(clock.layout.getLineWidth(0) < clock.width + 1)
            assertNotNull(view.findViewWithTag<View>("session-header"))
            val phase = view.findViewWithTag<TextView>("session-phase")
            val rail = view.findViewWithTag<View>("session-rail")
            val caption = view.findViewWithTag<TextView>("session-caption")
            val details = view.nodes().filter { it.tag == "session-detail" }.toList()
            assertNull(phase.background)
            assertEquals(Design.pauseSignal(host.dark), phase.currentTextColor)
            assertEquals(3, details.size)
            assertEquals("120 min focus", (details.first() as TextView).text.toString())
            assertTrue(listOf(phase, caption, clock, rail, details[0], details[1], details[2])
                .zipWithNext().all { (a, b) -> a.bottom <= b.top })
            assertEquals("Complete step: Outline", details.last().contentDescription)
            assertTrue(details.last().isClickable && details.last().height >= Design.mobileTarget)
            assertTrue(view.nodes().filterIsInstance<TextView>().any { it.text == "Next step · Outline" })
            for (action in listOf(TimerAction.Back, TimerAction.Toggle, TimerAction.Finish, TimerAction.Options,
                TimerAction.Capture, TimerAction.Immersive)) {
                val button = view.findViewWithTag<View>(action)
                assertTrue(button.height >= Design.mobileTarget && button.width >= Design.mobileTarget)
            }
        }
        controller.pause().stop().destroy()
    }

    @Test @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    fun smallPhone() = checkLayout(320, 565)

    @Test @Config(qualifiers = "w640dp-h320dp-land-mdpi")
    fun landscape() = checkLayout(598, 270)
}
