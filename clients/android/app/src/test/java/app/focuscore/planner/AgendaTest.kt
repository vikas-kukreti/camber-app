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
        fun control(name: String) = root.tree().firstOrNull { it.contentDescription == name }
        until { control("Add task") != null }
        control("Add task")!!.performClick()
        val form = ShadowDialog.getLatestDialog().window!!.decorView
        form.tree().filterIsInstance<EditText>().first().setText("Review")
        form
            .tree()
            .filterIsInstance<TextView>()
            .first { it.text.toString() == "45m" }
            .performClick()
        form
            .tree()
            .filterIsInstance<TextView>()
            .first { it.text.toString() == "Save" }
            .performClick()
        until { text("45 min left") != null }
        root.tree().first { it.contentDescription == "Start Review" }.performClick()
        until { text("Pause") != null }
        control("Expand timer")!!.performClick()
        text("Back to plan")!!.performClick()
        assertTrue(text("Pause") != null)
        text("Pause")!!.performClick()
        until { text("Resume") != null }
        text("Resume")!!.performClick()
        until { text("Pause") != null }
        text("Stop")!!.performClick()
        until { text("Pause") == null }
        assertTrue(text("Review") != null)
        text("Inbox")!!.performClick()
        control("Add task")!!.performClick()
        val inbox = ShadowDialog.getLatestDialog().window!!.decorView
        assertTrue(inbox.tree().any { it.contentDescription == "Date: Inbox" })
        val draft = inbox.tree().filterIsInstance<EditText>().first()
        draft.setText("Inbox idea")
        draft.onEditorAction(android.view.inputmethod.EditorInfo.IME_ACTION_DONE)
        until { control("Complete Inbox idea") != null }
        text("Today")!!.performClick()
        assertTrue(text("Inbox idea") == null)
        control("Complete Review")!!.performClick()
        until { control("Reopen Review") != null }
        assertTrue(text("All caught up") != null)
        text("Undo")!!.performClick()
        until { control("Start Review") != null }
        control("Complete Review")!!.performClick()
        until { control("Reopen Review") != null }
        control("Hide completed tasks")!!.performClick()
        assertTrue(control("Reopen Review") == null)
        control("Show completed tasks")!!.performClick()
        control("Reopen Review")!!.performClick()
        until { control("Start Review") != null }
        control("Start Review")!!.performClick()
        until { control("Expand timer") != null }
        control("Expand timer")!!.performClick()
        text("Finish task")!!.performClick()
        until { control("Reopen Review") != null && text("Pause") == null }
        text("Undo")!!.performClick()
        until { control("Start Review") != null }
        controller.pause().stop().destroy()
    }
}
