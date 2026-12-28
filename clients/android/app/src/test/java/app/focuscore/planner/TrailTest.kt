package app.focuscore.planner

import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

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
            val scene = view.nodes().filterIsInstance<TrailView>().single()
            assertTrue(scene.width > 0 && scene.height > 0)
            val clock = view.nodes().filterIsInstance<SessionClock>().single()
            assertEquals("1:00:00", clock.text.toString())
            assertEquals(.5f, clock.progress, 0f)
            assertTrue(clock.layout.getLineWidth(0) < clock.width + 1)
            assertTrue(view.nodes().filterIsInstance<TextView>().any { it.text == "Next step · Outline" })
            for (action in listOf(TimerAction.Back, TimerAction.Toggle, TimerAction.Finish, TimerAction.Stop)) {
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
