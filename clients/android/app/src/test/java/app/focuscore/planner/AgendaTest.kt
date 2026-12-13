package app.focuscore.planner

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.TextView
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowDialog

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AgendaTest {
    private fun View.tree(): Sequence<View> = sequence {
        yield(this@tree)
        if (this@tree is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
    }

    private fun until(check: () -> Boolean) {
        val limit = System.nanoTime() + 5_000_000_000L
        while (!check() && System.nanoTime() < limit) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.yield()
        }
        assertTrue(check())
    }

    @Test
    fun startFromTodayAndLeaveFullscreenWithoutCancelling() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val root = activity.window.decorView
        fun text(value: String) =
            root.tree().filterIsInstance<TextView>().firstOrNull { it.text.toString() == value }
        until { text("+   Add task") != null }
        text("+   Add task")!!.performClick()
        val form = ShadowDialog.getLatestDialog().window!!.decorView
        form.tree().filterIsInstance<EditText>().first().setText("Review")
        form
            .tree()
            .filterIsInstance<TextView>()
            .first { it.text.toString() == "Save" }
            .performClick()
        until { text("Review") != null }
        root.tree().first { it.contentDescription == "Start Review" }.performClick()
        until { text("Pause") != null }
        (text("Focusing")!!.parent as View).performClick()
        text("Back to plan")!!.performClick()
        assertTrue(text("Pause") != null)
        text("Stop")!!.performClick()
        until { text("Pause") == null }
        assertTrue(text("Review") != null)
        controller.pause().stop().destroy()
    }
}
