package app.focuscore.planner

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import java.time.LocalDate
import java.time.temporal.WeekFields
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class WeekProgressTest {
    @Test
    fun countsOccurrencesButGroupsFocusBySeriesAcrossNewYear() {
        val dates = List(7) { LocalDate.of(2025, 12, 29).plusDays(it.toLong()) }
        fun task(id: String, date: LocalDate, done: Boolean = true) =
            JSONObject().put("id", id).put("day", date.toString()).put("done", done)
        val tasks = listOf(task("single", dates[0]), task("series", dates[4], false),
            task("outside", dates.last().plusDays(1)), task("history:1", dates[2]))
        val logs = dates.map {
            JSONObject().put("total", 0L).put("completed", JSONArray()).put("entries", JSONArray())
        }
        fun work(index: Int, id: String, ms: Long, running: Boolean = false) {
            val log = logs[index]
            log.put("total", log.getLong("total") + ms)
            log.getJSONArray("entries").put(JSONObject().put("task", id).put("title", "Read")
                .put("ms", ms).put("running", running))
        }
        for (index in 2..3) {
            val snapshot = "history:${index - 1}"
            logs[index].getJSONArray("completed").put(task(snapshot, dates[index]).put("series", "series"))
            work(index, snapshot, 60_000)
        }
        work(4, "single", 75_000)
        work(4, "", 30_000)
        work(4, "series", 10_000, true)
        logs[4].put("asOf", 100_000L).put("until", 180_000L)
        fun report(day: LocalDate?) = WeekReport(dates, logs, tasks, day)
        val week = report(null)
        assertEquals(3, week.completed)
        assertEquals(235_000L, week.totals.sum())
        assertEquals(listOf("series", "single", ""), week.rows.map { it.id })
        assertEquals(130_000L, week.rows.first().ms)
        assertTrue(week.rows.first().running)
        val filtered = report(dates[2])
        assertEquals(week.completed, filtered.completed)
        assertEquals(week.totals, filtered.totals)
        assertEquals(WeekReport.Row("series", "Read", 60_000, false), filtered.rows.single())
        val live = checkNotNull(filtered.live)
        assertEquals(4, live.index)
        assertEquals(0L, live.delta(99_000))
        assertEquals(25_000L, live.delta(125_000))
        assertEquals(80_000L, live.delta(190_000))
        assertTrue(report(dates[6]).rows.isEmpty())
    }

    private fun View.tree(): Sequence<View> = sequence {
        yield(this@tree)
        if (this@tree is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun daySelectionSurvivesRebindAndOnlyOpenDayLeavesProgress() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        val limit = System.nanoTime() + 5_000_000_000L
        while (host.app.view == null && System.nanoTime() < limit) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.yield()
        }
        checkNotNull(host.app.view)
        root.tree().single { it.contentDescription == "Open Progress" }.performClick()
        val today = LocalDate.now()
        val first = today.with(WeekFields.of(Locale.getDefault()).dayOfWeek(), 1L)
        fun control(name: String) = root.tree().single { it.isShown && it.contentDescription == name }
        fun label(name: String) = root.tree().filterIsInstance<TextView>().single { it.isShown && it.text == name }
        fun day(date: LocalDate) = root.tree().single { it.isShown && it.tag == date && it.isClickable }
        assertFalse(control("Next week").isEnabled)
        assertTrue(label(Design.focusByTask).isAccessibilityHeading)
        for (i in 0..6) {
            val date = first.plusDays(i.toLong())
            val button = day(date)
            assertTrue(button.isFocusable && button.contentDescription.endsWith("focused"))
            assertTrue(button.tree().filterIsInstance<TextView>().any { it.text == date.dayOfMonth.toString() })
        }
        val current = day(today)
        current.performClick()
        assertTrue(current.isSelected)
        host.app.listener?.invoke(checkNotNull(host.app.view))
        assertTrue(day(today) === current && current.isSelected)
        label(Design.showWeek).performClick()
        assertFalse(current.isSelected)
        current.performClick()
        current.performClick()
        assertFalse(current.isSelected)
        current.performClick()
        control("Previous week").performClick()
        assertTrue(label("Last week").isShown)
        assertTrue(control("Next week").isEnabled)
        assertFalse(current.isSelected)
        val target = first.minusDays(1)
        day(target).performClick()
        assertTrue(day(target).isSelected)
        assertEquals(null, host.app.selectedDate)
        label(Design.openDay).performClick()
        assertEquals(target, host.app.selectedDate)
        controller.pause().stop().destroy()
    }
}
