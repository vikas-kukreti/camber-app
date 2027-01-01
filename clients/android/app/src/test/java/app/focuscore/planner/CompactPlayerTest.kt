package app.focuscore.planner

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = "w375dp-h817dp-night-307dpi")
class CompactPlayerTest {
    @Test fun taskKeepsItsReadoutAndControlsThroughPreparationAndPause() = checkPlayer(720, 1568, 1f)

    // At this width a title-based breakpoint alone fits the task but wraps the paused phase.
    @Test @Config(qualifiers = "w442dp-h817dp-notnight-xhdpi")
    fun largePhaseReservesSpaceBeforeTheButtonsMoveBesideIt() = checkPlayer(884, 1634, 2f)

    @Test @Config(qualifiers = "w320dp-h710dp-xhdpi")
    fun stackedContextAndCountUpKeepTheTrackInsetInEitherDirection() {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        try {
            val now = System.currentTimeMillis()
            val task = JSONObject().put("id", "a").put("title", "Review the latest draft")
                .put("subtasks", JSONArray().put(JSONObject().put("title", "Outline")))
            val state = JSONObject().put("offset", 0)
            val session = JSONObject().put("id", "s").put("task", "a").put("resting", false)
                .put("start", now - 61000).put("end", now + 1000)
            for (rtl in listOf(false, true)) for (hidden in listOf(false, true)) for (paused in listOf(false, true)) {
                host.focusPrefs.edit().putBoolean(hideFocusDigits, hidden).apply()
                session.put("countUp", !paused)
                if (paused) session.put("pause", now) else session.remove("pause")
                task.put("resumeNote", if (paused) "Read the last section" else "")
                val player = host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {})
                player.layoutDirection = if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
                player.measure(View.MeasureSpec.makeMeasureSpec(640, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(1420, View.MeasureSpec.AT_MOST))
                player.layout(0, 0, 640, player.measuredHeight)
                val summary = player.findViewWithTag<View>(TimerAction.Expand)
                val actions = player.findViewWithTag<View>(TimerAction.Toggle).parent as View
                assertTrue(summary.bottom < actions.top)
                val rail = player.findViewWithTag<View>("session-rail")
                assertEquals(!hidden && paused, rail != null)
                val context = player.findViewWithTag<TextView>("session-context")
                assertEquals(if (paused) "Read the last section" else "Outline", context.text.toString())
                for (key in listOf("session-phase", "session-caption", "session-context", "session-clock")) {
                    val view = player.findViewWithTag<TextView>(key)
                    if (hidden && view is SessionClock) {
                        assertTrue(view.text.isEmpty() && view.width == 0)
                        continue
                    }
                    val inset = if (rtl) summary.width - view.right else view.left
                    assertEquals(key, host.dp(8), inset)
                    for (line in 0 until view.lineCount) {
                        val layout = view.layout
                        val gap = if (rtl) layout.width - layout.getLineRight(line) else layout.getLineLeft(line)
                        assertEquals("$key line $line (rtl=$rtl)", 0f, gap, 1f)
                    }
                }
            }
        } finally {
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(original)
        }
    }

    private fun checkPlayer(width: Int, height: Int, scale: Float) {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(scale)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        try {
            val task = JSONObject().put("id", "a").put("title", "DSA")
            val state = JSONObject().put("offset", 0)
            val session = JSONObject().put("task", "a").put("id", "s").put("resting", false)
            var positions: List<Rect>? = null
            for (preparing in listOf(true, false)) for (paused in listOf(false, true)) {
                val now = System.currentTimeMillis()
                val start = now + if (preparing) 4000 else -900_000
                session.put("start", start).put("end", start + 3_600_000).put("preparing", preparing)
                if (paused) session.put("pause", now) else session.remove("pause")
                val clock = SessionClock(host, state, session)
                val player = host.currentTask(task, session, clock, {}, {}, {})
                player.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
                player.layout(0, 0, width, player.measuredHeight)
                fun bounds(view: View) = Rect(0, 0, view.width, view.height).also {
                    player.offsetDescendantRectToMyCoords(view, it)
                }
                val phase = player.findViewWithTag<TextView>("session-phase")
                val title = player.findViewWithTag<TextView>("session-caption")
                val rail = player.findViewWithTag<TimerRail>("session-rail")
                val grip = player.findViewWithTag<View>("session-grip")
                val readout = listOf(phase, title, clock, rail).map(::bounds)
                val actions = listOf(TimerAction.Toggle, TimerAction.Finish, TimerAction.Options)
                    .map { bounds(player.findViewWithTag(it)) }
                assertEquals(1, phase.lineCount)
                assertTrue(phase.textSize < title.textSize && title.textSize < clock.textSize)
                assertEquals(host.ink, clock.currentTextColor)
                assertTrue(bounds(grip).bottom + host.dp(5) <= readout.first().top)
                for (line in listOf(phase, title, clock)) {
                    assertEquals(line.text.toString(), bounds(rail).left.toFloat(),
                        bounds(line).left + line.layout.getLineLeft(0), 1f)
                }
                for ((a, b) in readout.zipWithNext()) {
                    assertEquals(a.centerX(), b.centerX())
                    assertTrue(a.bottom + host.dp(3) <= b.top)
                }
                assertTrue(actions.all { it.width() >= host.dp(48) && it.height() >= host.dp(48) })
                if (scale == 1f) {
                    assertTrue(readout.last().right < actions.first().left)
                    assertTrue(player.height - player.paddingBottom <= host.dp(116))
                }
                if (positions == null) positions = readout + actions
                assertEquals(session.phase(), positions, readout + actions)
                if (!paused) continue
                val card = phase.parent.parent as View
                val fill = (card.background as GradientDrawable).color!!.defaultColor
                assertEquals(host.card and 0xffffff, fill and 0xffffff)
                assertEquals(Design.pauseSignal(host.dark), phase.currentTextColor)
                assertEquals(phase.currentTextColor, rail.tint)
                assertEquals(if (preparing) "Paused before focus" else "Paused", phase.text.toString())
                assertEquals(if (preparing) "00:04" else "45:00", clock.text.toString())
                assertEquals(if (preparing) 0f else .25f, clock.progress, 0f)
                val image = Bitmap.createBitmap(rail.width, rail.height, Bitmap.Config.ARGB_8888)
                image.eraseColor(host.card)
                rail.draw(Canvas(image))
                val track = image.getPixel(rail.width / 2, rail.height / 2)
                assertNotEquals(host.card, track)
                assertNotEquals(rail.tint, track)
                assertEquals(if (preparing) track else rail.tint, image.getPixel(rail.height, rail.height / 2))
            }
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(original)
        }
    }
}
