package app.focuscore.planner

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.os.Looper
import android.view.View
import android.view.ViewGroup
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
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowUiAutomation

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w390dp-h774dp-mdpi")
class TimerMotionTest {
    private val now = System.currentTimeMillis()
    private val session = JSONObject().put("task", "").put("title", "Review").put("id", "s")
        .put("resting", false).put("start", now - 30_000).put("end", now + 30_000)
    private val state = JSONObject().put("offset", 0).put("tasks", JSONArray()).put("session", session)

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun measuredPartsSurviveLiftAndBackAtTheSamePixels() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        try {
            val player = TimerHandle(host, {}, { _, _ -> })
            val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
            val slide = Slide(panel, vertical = true, anchor = { player.top }, shade = panel::place)
            val width = 390
            val height = 774
            fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
            fun layout() {
                player.addView(host.timer(state, session, SessionClock(host, state, session), "Add", false, {}, {}))
                player.measure(exact(width), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
                player.layout(0, height - 76 - player.measuredHeight, width, height - 76)
                panel.addView(host.focusScreen(state, session, "Review") {})
                panel.measure(exact(width), exact(height))
                panel.layout(0, 0, width, height)
            }
            fun frame(opening: Float): Bitmap {
                slide.drag(1f - opening, false)
                return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { panel.draw(Canvas(it)) }
            }
            fun checkPainted(key: Any, p: Float) {
                val views = listOfNotNull(player.findViewWithTag<View>(key), panel.findViewWithTag<View>(key))
                val original = frame(p)
                views.forEach { it.alpha = 0f }
                val without = frame(p)
                views.forEach { it.alpha = 1f }
                assertFalse("$key absent at $p", original.sameAs(without))
            }
            fun rail(parent: ViewGroup): Rect {
                val view = parent.findViewWithTag<TimerRail>("session-rail")
                return Rect(0, 0, view.width, view.height).also { parent.offsetDescendantRectToMyCoords(view, it) }
            }
            layout()
            for (p in listOf(.01f, .12f, .35f, .5f, .85f, .99f)) {
                checkPainted("session-phase", p)
                checkPainted("session-rail", p)
            }
            checkPainted("session-grip", .12f)
            checkPainted(TimerAction.Add, .12f)
            checkPainted("session-header", .8f)
            val halfway = frame(.5f)
            frame(.9f)
            assertTrue(halfway.sameAs(frame(.5f)))
            player.removeAllViews()
            panel.removeAllViews()
            session.put("pause", now)
            layout()
            val a = rail(player)
            val b = rail(panel)
            for (p in listOf(.04f, .35f, .7f, .96f)) {
                val bitmap = frame(p)
                val y = (a.exactCenterY() + p * (b.exactCenterY() - a.exactCenterY())).toInt()
                val x = a.left + p * (b.left - a.left)
                val w = a.width() + p * (b.width() - a.width())
                val fill = bitmap.getPixel((x + w * .25f).toInt(), y)
                val track = bitmap.getPixel((x + w * .94f).toInt(), y)
                val paper = bitmap.getPixel((x - 5).toInt(), y)
                assertEquals("elapsed at $p", host.signal(session), fill)
                assertNotEquals("remaining at $p", paper, track)
                assertNotEquals(fill, track)
            }
        } finally {
            controller.pause().stop().destroy()
        }
    }

    @Test @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun pauseReversesFromDisplayedTintAndReplacementAndHiddenTimeClearImmediately() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val player = TimerHandle(host, {}, { _, _ -> })
        val main = shadowOf(Looper.getMainLooper())
        val root = host.findViewById<ViewGroup>(android.R.id.content)
        root.addView(player, FrameLayout.LayoutParams(-1, -2))
        fun update() {
            player.removeAllViews()
            player.addView(host.timer(state, session, SessionClock(host, state, session), "Add", false, {}, {}))
            player.measure(View.MeasureSpec.makeMeasureSpec(320, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(640, View.MeasureSpec.AT_MOST))
            player.layout(0, 0, 320, player.measuredHeight)
        }
        fun phase() = player.findViewWithTag<TextView>("session-phase")
        fun frames(count: Int) = repeat(count) { main.idleFor(Duration.ofMillis(16)) }
        fun fill(): Int {
            val bar = player.findViewWithTag<TimerRail>("session-rail")
            val bounds = Rect(0, 0, bar.width, bar.height)
            player.offsetDescendantRectToMyCoords(bar, bounds)
            val bitmap = Bitmap.createBitmap(player.width, player.height, Bitmap.Config.ARGB_8888)
            player.draw(Canvas(bitmap))
            val painted = bitmap.getPixel(bounds.left + bar.width / 4, bounds.centerY())
            assertEquals(bar.tint, painted)
            assertEquals(painted, phase().currentTextColor)
            return painted
        }
        try {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            // Keep Robolectric from advancing all the way to the animator's end
            // while processing the first frame.
            ShadowChoreographer.setPaused(true)
            update()
            val running = fill()
            session.put("pause", now)
            update()
            assertEquals("first pause frame", running, fill())
            frames(6)
            val paused = host.signal(session)
            val intermediate = fill()
            assertNotEquals(running, intermediate)
            assertNotEquals(paused, intermediate)
            assertEquals(.5f, player.findViewWithTag<SessionClock>("session-clock").progress, 0f)
            assertEquals("Resume", player.findViewWithTag<View>(TimerAction.Toggle).contentDescription)
            session.remove("pause")
            update()
            assertEquals("first reverse frame", intermediate, fill())
            val returning = phase().alpha
            assertTrue(returning > 0f && returning < 1f)
            frames(7)
            val reversing = fill()
            assertTrue(Color.red(reversing) in (Color.red(running) + 1) until Color.red(intermediate))
            assertTrue(phase().alpha > returning && phase().alpha < 1f)
            frames(14)
            assertEquals(running, fill())
            assertEquals(1f, phase().alpha, 0f)
            session.put("pause", now)
            update()
            frames(5)
            host.focusPrefs.edit().putBoolean(hideFocusDigits, true).apply()
            update()
            assertNull(player.findViewWithTag<TimerRail>("session-rail"))
            assertTrue(player.findViewWithTag<SessionClock>("session-clock").text.isEmpty())
            session.put("id", "new").remove("pause")
            update()
            assertEquals(1f, phase().alpha, 0f)
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            session.put("pause", now)
            update()
            assertEquals(paused, phase().currentTextColor)
            assertEquals(1f, phase().alpha, 0f)
        } finally {
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            controller.pause().stop().destroy()
        }
    }
}
