package app.focuscore.planner

import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.window.BackEvent
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowUiAutomation

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w320dp-h640dp-mdpi")
class CaptureMotionTest {
    private fun View.tree(): Sequence<View> = sequence {
        yield(this@tree)
        if (this@tree is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
    }

    @Test
    fun captureAndBackdropTrackTheVisiblePairThroughReversalAndCancellation() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val root = controller.get().window.decorView
        val main = shadowOf(Looper.getMainLooper())
        val pager = root.tree().filterIsInstance<TabPager>().single()
        val dock = root.tree().filterIsInstance<PlanDock>().single()
        val frame = dock.parent as PlanFrame
        val field = frame.tree().filterIsInstance<EditText>().single()
        val bar = field.parent.parent.parent as ViewGroup
        fun frames(count: Int) = repeat(count) { main.idleFor(Duration.ofMillis(16)) }
        fun tap(tab: PlanTab) = dock.getChildAt(tab.ordinal).performClick()
        try {
            val timeout = System.nanoTime() + 5_000_000_000L
            while ((!dock.isLaidOut || pager.childCount == 0) && System.nanoTime() < timeout) {
                main.idle()
                Thread.yield()
            }
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            ShadowChoreographer.setPaused(true)
            val baseline = dock.top
            fun checkFrame(shown: Float) {
                assertEquals(baseline, dock.top)
                assertEquals(frame.height, frame.backdropBottom)
                assertEquals(shown, bar.alpha, .001f)
                assertEquals(baseline - bar.measuredHeight * shown, frame.footerTop.toFloat(), .51f)
                if (shown > 0f) {
                    assertTrue(field.isShown)
                    assertEquals(baseline, bar.bottom)
                    assertEquals(frame.footerTop.toFloat(), bar.y, .51f)
                }
                if (shown > 0f && shown < 1f) {
                    assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS, bar.importantForAccessibility)
                    assertEquals(ViewGroup.FOCUS_BLOCK_DESCENDANTS, bar.descendantFocusability)
                    for (i in 0 until pager.childCount) {
                        val page = pager.getChildAt(i) as CalendarScroll
                        val clearance = frame.height - baseline + Design.mobileGutter +
                            if (pager.isProgressPage(page)) 0 else bar.measuredHeight
                        assertEquals(clearance, page.getChildAt(0).paddingBottom)
                    }
                }
            }
            field.setText("Sketch at 6pm")
            frames(16)
            val today = pager.getChildAt(0)
            checkFrame(1f)
            tap(PlanTab.Progress)
            frames(9)
            val held = 1f + today.translationX / pager.width
            assertTrue(held in .1f.. .9f)
            checkFrame(held)
            tap(PlanTab.Day)
            checkFrame(held)
            frames(25)
            checkFrame(1f)
            assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_AUTO, bar.importantForAccessibility)
            tap(PlanTab.Upcoming)
            frames(25)
            field.setText("Plan a trip")
            frames(16)
            val upcoming = pager.getChildAt(0)
            val start = SystemClock.uptimeMillis()
            fun swipe(action: Int, x: Float, dt: Long) {
                val event = MotionEvent.obtain(start, start + dt, action, x, pager.height * .55f, 0)
                pager.dispatchTouchEvent(event)
                event.recycle()
            }
            swipe(MotionEvent.ACTION_DOWN, 280f, 0)
            swipe(MotionEvent.ACTION_MOVE, 105f, 60)
            frames(2)
            assertTrue(upcoming.translationX < 0)
            checkFrame(1f + upcoming.translationX / pager.width)
            swipe(MotionEvent.ACTION_MOVE, 195f, 120)
            checkFrame(1f + upcoming.translationX / pager.width)
            swipe(MotionEvent.ACTION_CANCEL, 195f, 160)
            frames(25)
            checkFrame(1f)
            assertEquals("Plan a trip", field.text.toString())
            tap(PlanTab.Progress)
            frames(25)
            checkFrame(0f)
            assertFalse(field.isShown)
            val back = BackMotion({ null }, { pager }, commit = { tap(PlanTab.Day) })
            for (shown in listOf(.05f, .5f, .92f, .5f, .16f)) {
                back.onBackProgressed(BackEvent(1f, 60f, shown, BackEvent.EDGE_LEFT))
                frames(2)
                checkFrame(shown)
                assertEquals("Sketch at 6pm", field.text.toString())
                assertFalse(field.hasFocus())
            }
            back.onBackCancelled()
            frames(25)
            checkFrame(0f)
            pager.dragTo(PlanTab.Upcoming, .55f)
            frames(2)
            checkFrame(.55f)
            assertEquals("Plan a trip", field.text.toString())
            tap(PlanTab.Upcoming)
            checkFrame(.55f)
            frames(25)
            checkFrame(1f)
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            tap(PlanTab.Progress)
            frames(1)
            checkFrame(0f)
            tap(PlanTab.Day)
            frames(1)
            checkFrame(1f)
            assertEquals("Sketch at 6pm", field.text.toString())
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            controller.pause().stop().destroy()
        }
    }
}
