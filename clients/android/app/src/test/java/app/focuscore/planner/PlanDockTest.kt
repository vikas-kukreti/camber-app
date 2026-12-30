package app.focuscore.planner

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowUiAutomation

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w320dp-h640dp-mdpi")
class PlanDockTest {
    // Capture what the dock actually draws, including extra or faded pills.
    private fun PlanDock.pill(): RectF {
        val bounds = mutableListOf<RectF>()
        draw(object : Canvas() {
            override fun drawRoundRect(left: Float, top: Float, right: Float, bottom: Float,
                rx: Float, ry: Float, paint: Paint) {
                assertEquals(34, paint.alpha)
                bounds.add(RectF(left, top, right, bottom))
            }
        })
        return bounds.single()
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    fun oneCapsuleFollowsEveryPairWithFullSizeIconsAndWholeWords() {
        val scale = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        try {
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                val dock = PlanDock(controller.get()) {}.apply {
                    background = null
                    layoutDirection = direction
                    measure(View.MeasureSpec.makeMeasureSpec(284, View.MeasureSpec.EXACTLY),
                        View.MeasureSpec.makeMeasureSpec(58, View.MeasureSpec.EXACTLY))
                    layout(0, 0, measuredWidth, measuredHeight)
                }
                val tabs = PlanTab.entries.map { dock.getChildAt(it.ordinal) as ViewGroup }
                for (from in PlanTab.entries) for (to in PlanTab.entries) {
                    if (from == to) continue
                    dock.transition(to, to, 1f)
                    val end = dock.pill()
                    dock.transition(from, from, 1f)
                    dock.bind(from, 2)
                    val start = dock.pill()
                    assertEquals(direction == View.LAYOUT_DIRECTION_LTR, (start.centerX() < end.centerX()) == (from < to))
                    for (step in 0..20) {
                        val t = step / 20f
                        dock.transition(from, to, t, settling = true)
                        val frame = dock.pill()
                        assertEquals(start.centerX() + (end.centerX() - start.centerX()) * t, frame.centerX(), .01f)
                        assertEquals(start.width() + (end.width() - start.width()) * t, frame.width(), .01f)
                        assertEquals(tabs[from.ordinal], tabs.single { it.isSelected })
                        val bounds = tabs.flatMap { tab ->
                            assertTrue(tab.width >= 48 && tab.height >= 48)
                            val icon = tab.getChildAt(0)
                            assertEquals(1f, icon.scaleX * tab.scaleX, 0f)
                            assertEquals(1f, icon.scaleY * tab.scaleY, 0f)
                            assertTrue(icon.x >= 0f && icon.x + icon.width <= tab.width)
                            val word = tab.getChildAt(1) as TextView
                            assertEquals(0, word.layout.getEllipsisCount(0))
                            listOf(icon, word).filter { it.visibility == View.VISIBLE }.map {
                                val x = tab.left + it.x
                                x to x + it.width
                            }
                        }.sortedBy { it.first }
                        assertTrue(bounds.size <= 5 && bounds.first().first >= 0 && bounds.last().second <= dock.width)
                        assertTrue(bounds.zipWithNext().all { (a, b) -> a.second <= b.first + .01f })
                        dock.transition(to, from, 1f - t)
                        assertEquals(frame.centerX(), dock.pill().centerX(), .01f)
                    }
                }
            }
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(scale)
        }
    }

    private fun View.tree(): Sequence<View> = sequence {
        yield(this@tree)
        if (this@tree is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
    }

    @Test
    fun tapUsesTheWholeGlideAndCanBeCaughtReversedOrSkipped() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val main = shadowOf(Looper.getMainLooper())
        val root = controller.get().window.decorView
        val dock = root.tree().filterIsInstance<PlanDock>().single()
        val pager = root.tree().filterIsInstance<TabPager>().single()
        fun frames(count: Int) = repeat(count) { main.idleFor(Duration.ofMillis(16)) }
        fun tap(tab: PlanTab) = dock.getChildAt(tab.ordinal).performClick()
        try {
            val timeout = System.nanoTime() + 5_000_000_000L
            while ((!dock.isLaidOut || pager.childCount == 0) && System.nanoTime() < timeout) {
                main.idle()
                Thread.yield()
            }
            dock.background = null
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            ShadowChoreographer.setPaused(true)
            val today = pager.getChildAt(0)
            val start = dock.pill().centerX()
            tap(PlanTab.Progress)
            assertEquals(2, pager.childCount)
            frames(11)
            val middle = dock.pill().centerX()
            assertEquals(.5f, -today.translationX / pager.width, .12f)
            assertEquals(.5f, middle / dock.width, .12f)
            tap(PlanTab.Progress)
            assertEquals(middle, dock.pill().centerX(), .01f)
            frames(8)
            assertEquals(2, pager.childCount)
            frames(6)
            assertEquals(1, pager.childCount)
            val end = dock.pill().centerX()
            assertTrue(middle in (start + 1)..(end - 1))

            pager.dragTo(PlanTab.Day, .35f)
            val held = dock.pill().centerX()
            assertEquals(end + (start - end) * .35f, held, .01f)
            pager.cancelDrag()
            tap(PlanTab.Day)
            assertEquals(held, dock.pill().centerX(), .01f)
            val down = SystemClock.uptimeMillis()
            fun touch(action: Int, x: Float, dt: Long) {
                val event = MotionEvent.obtain(down, down + dt, action, x, pager.height / 2f, 0)
                pager.dispatchTouchEvent(event)
                event.recycle()
            }
            touch(MotionEvent.ACTION_DOWN, 180f, 0)
            touch(MotionEvent.ACTION_MOVE, 100f, 50)
            assertTrue(dock.pill().centerX() > held)
            touch(MotionEvent.ACTION_MOVE, 180f, 100)
            assertEquals(held, dock.pill().centerX(), .01f)
            touch(MotionEvent.ACTION_CANCEL, 180f, 150)
            tap(PlanTab.Inbox)
            assertEquals(held, dock.pill().centerX(), .01f)
            // Catch the original pair before it reaches the new destination.
            touch(MotionEvent.ACTION_DOWN, 180f, 200)
            touch(MotionEvent.ACTION_MOVE, 200f, 260)
            touch(MotionEvent.ACTION_UP, 200f, 320)
            frames(25)
            assertTrue(dock.getChildAt(1).isSelected)
            assertEquals(1, pager.childCount)

            ShadowUiAutomation.setAnimationScaleCompat(0f)
            tap(PlanTab.Progress)
            assertEquals(end, dock.pill().centerX(), .01f)
            assertEquals(1, pager.childCount)
            assertTrue(dock.getChildAt(3).isSelected)
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            controller.pause().stop().destroy()
        }
    }
}
