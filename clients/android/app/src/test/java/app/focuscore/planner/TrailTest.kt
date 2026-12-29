package app.focuscore.planner

import android.app.AlertDialog
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.CheckBox
import android.widget.RadioButton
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
import org.robolectric.shadows.ShadowAlertDialog

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class TrailTest {
    @Test fun plannedTimeUsesCompactUnits() {
        assertEquals("50m", plannedDuration(50))
        assertEquals("1h", plannedDuration(60))
        assertEquals("1h 35m", plannedDuration(95))
        assertEquals("24h", plannedDuration(1440))
    }

    @Test fun waypointReactionsOnlyOnLiveCrossings() {
        for (quarter in listOf(.25f, .5f, .75f)) {
            assertTrue(crossedWaypoint(quarter - 1f / 60, quarter, 60000))
            assertFalse(crossedWaypoint(quarter, quarter + .001f, 60000))
            assertFalse(crossedWaypoint(quarter, quarter - .001f, 60000))
            assertFalse(crossedWaypoint(quarter - .002f, quarter, 1500000))
        }
        assertFalse(crossedWaypoint(.999f, 1f, 60000))
    }

    @Test fun automaticFollowsLocalHoursOnly() {
        for (hour in 0..23) {
            val expected = when (hour) {
                in 6..10 -> Trail.Blossom
                in 11..17 -> Trail.Summit
                else -> Trail.Aurora
            }
            assertEquals(expected, Trail.at(hour))
        }
    }

    private fun View.nodes(): Sequence<View> = sequence {
        yield(this@nodes)
        if (this@nodes is ViewGroup)
            for (i in 0 until childCount) yieldAll(getChildAt(i).nodes())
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
        val compact = host.timer(state, session, clock, "Add task", false, {}, {})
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
        assertEquals(.25f, walkPosition(600000), 0f)
        assertEquals(.5f, walkPosition(1800000), 0f)
        assertTrue(walkPosition(Long.MAX_VALUE) < 1f)
        controller.pause().stop().destroy()
    }

    @Test fun hiddenTimeSurvivesPauseAndPrivateActionsStayOffTheLockedLayout() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val start = System.currentTimeMillis()
        val task = JSONObject().put("id", "a").put("resumeNote", "Private note")
        val state = JSONObject().put("tasks", JSONArray().put(task)).put("offset", 0)
        val session = JSONObject().put("task", "a").put("title", "Private task").put("resting", false)
            .put("countUp", true).put("start", start).put("end", 0)
        fun focus() = host.trailScreen(state, session, host.focusScenery(), "Private task") {}
        fun options(view: View, scenery: String) {
            view.findViewWithTag<View>(TimerAction.Options).performClick()
            val dialog = ShadowAlertDialog.getLatestAlertDialog()
            val controls = dialog.window!!.decorView.nodes()
            controls.filterIsInstance<CheckBox>().single().performClick()
            controls.filterIsInstance<RadioButton>().first { it.text.startsWith(scenery) }.performClick()
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            shadowOf(Looper.getMainLooper()).idle()
        }
        assertEquals(Trail.at(), host.focusScenery())
        val timer = focus()
        assertEquals("Focus options", timer.findViewWithTag<View>(TimerAction.Options).contentDescription)
        assertNull(timer.findViewWithTag<View>(TimerAction.Note))
        assertTrue(timer.nodes().any { it.contentDescription == "Resume note: Private note" })
        options(timer, "Summit")
        assertEquals(Trail.Summit, host.focusScenery())
        val clock = focus().nodes().filterIsInstance<SessionClock>().single()
        assertEquals("", clock.text.toString())
        assertNull(clock.contentDescription)
        session.put("pause", start + 12600)
        val paused = focus()
        assertEquals("Edit resume note", paused.findViewWithTag<View>(TimerAction.Note).contentDescription)
        assertEquals("Capture thought", paused.findViewWithTag<View>(TimerAction.Capture).contentDescription)
        assertTrue(paused.nodes().filterIsInstance<SessionClock>().single().hideDigits)
        options(paused, "Minimal")
        assertEquals(Trail.Minimal, host.focusScenery())
        val minimal = focus()
        assertTrue(minimal.nodes().none { it is TrailView })
        assertEquals("00:12", minimal.nodes().filterIsInstance<SessionClock>().single().text.toString())
        val locked = host.trailLayout(state, session, Trail.Summit, false, "Hide timer", {}) {}
        assertTrue(locked.nodes().none {
            it.contentDescription?.contains("Private") == true || it is TextView && it.text.contains("Private")
        })
        for (action in listOf(TimerAction.Note, TimerAction.Capture, TimerAction.Options))
            assertNull(locked.findViewWithTag<View>(action))
        minimal.findViewWithTag<View>(TimerAction.Capture).performClick()
        assertTrue(host.currentPage!!.nodes().filterIsInstance<TextView>().any { it.text == "Capture a thought" })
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
        val timer = host.timer(state, session, SessionClock(host, state, session, compact = true), "Add task", false, {}, {})
        timer.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
        timer.layout(0, 0, width, timer.measuredHeight)
        val lines = timer.nodes().filterIsInstance<TextView>().toList()
        assertEquals(listOf("1:00:00", "Write project brief"), lines.map { it.text.toString() })
        assertEquals("Paused · Write project brief", lines.last().contentDescription)
        assertTrue(lines.all { it.lineCount == 1 && it.layout.getLineWidth(0) <= it.width + 1 })
        assertEquals(Design.pauseSignal(host.dark), lines.first().currentTextColor)
        assertTrue(timer.nodes().none { it is TrailView })
        for (trail in Trail.entries) {
            val view = host.trailScreen(state, session, trail, "Write project brief") {}
            view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
            view.layout(0, 0, width, height)
            val scene = view.nodes().filterIsInstance<TrailView>().singleOrNull()
            if (trail == Trail.Minimal) assertNull(scene)
            else assertTrue(scene != null && scene.width > 0 && scene.height > 0)
            val clock = view.nodes().filterIsInstance<SessionClock>().single()
            assertEquals("1:00:00", clock.text.toString())
            assertEquals(.5f, clock.progress, 0f)
            assertTrue(clock.layout.getLineWidth(0) < clock.width + 1)
            assertTrue(view.nodes().filterIsInstance<TextView>().any { it.text == "Next step · Outline" })
            for (action in listOf(TimerAction.Back, TimerAction.Toggle, TimerAction.Finish, TimerAction.Stop,
                TimerAction.Capture, TimerAction.Options, TimerAction.Note)) {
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
