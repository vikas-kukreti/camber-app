package app.focuscore.planner

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Insets
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CaptureBarTest {
    private fun View.place(width: Int) {
        measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
        layout(0, 0, measuredWidth, measuredHeight)
    }

    @Test
    @Config(qualifiers = "w375dp-h817dp-night-307dpi")
    fun firstLetterAndClearKeepTheSameFocusedEditorAboveTheKeyboard() {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        val bar = CaptureBar(host) { _, _ -> }
        bar.bind("", Design.addToInbox, active = false, allowFocus = true)
        val field = bar.field
        val entry = field.parent as ViewGroup
        val send = entry.getChildAt(2)
        val timer = (entry.parent as ViewGroup).getChildAt(1)
        bar.root.place(720)
        assertTrue(field.requestFocus())
        bar.root.dispatchApplyWindowInsets(WindowInsets.Builder()
            .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, 520))
            .setVisible(WindowInsets.Type.ime(), true).build())
        val originalHeight = bar.root.height
        val originalLeft = field.left
        for (value in listOf("A", "", "B")) {
            field.setText(value)
            bar.root.place(720)
            assertSame(entry, field.parent)
            assertTrue(field.isFocused && entry.foreground != null)
            assertEquals(originalHeight, bar.root.height)
            assertEquals(originalLeft, field.left)
            assertEquals(value.isNotEmpty(), send.visibility == View.VISIBLE)
            assertEquals(value.isEmpty(), timer.visibility == View.VISIBLE)
            assertEquals(value, bar.drafts.getString("").orEmpty())
        }
        // A detached bar has no ViewRootImpl to leave touch mode on Tab.
        assertTrue(send.isFocusable)
        send.isFocusableInTouchMode = true
        assertTrue(send.requestFocus())
        assertNull(entry.foreground)
        assertTrue(send.foreground != null)
    }

    @Test
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Config(application = android.app.Application::class, qualifiers = "w375dp-h817dp-night-307dpi")
    fun darkSubmitCircleClearsTheOutline() = checkSubmit(720)

    @Test
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Config(application = android.app.Application::class, qualifiers = "w320dp-h640dp-notnight-xhdpi")
    fun lightSubmitCircleClearsTheOutline() = checkSubmit(640)

    private fun checkSubmit(width: Int) {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        // Draw the mounted controls before binding a destination: this sandbox
        // exercises native Android drawing without loading the parsing engine.
        val field = CaptureBar(host) { _, _ -> }.field
        val entry = field.parent as ViewGroup
        val send = entry.getChildAt(2)
        field.setText("A")
        assertTrue(field.requestFocus())
        assertTrue(send.isClickable && send.isFocusable)
        val stroke = host.dp(1)
        val inset = host.dp(2) + host.dp(4)
        for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
            entry.layoutDirection = direction
            entry.place(width - 2 * host.dp(Design.mobileGutter))
            assertEquals(host.dp(48), send.width)
            assertEquals(send.width, send.height)
            val image = Bitmap.createBitmap(entry.width, entry.height, Bitmap.Config.ARGB_8888)
            image.eraseColor(host.paper)
            entry.draw(Canvas(image))
            val x = send.left + send.width / 2
            val y = send.top + send.height / 2
            val rtl = direction == View.LAYOUT_DIRECTION_RTL
            assertEquals(if (rtl) 0 else entry.width - send.width, send.left)
            // Read inwards from the three outer tangents. A second focus ring
            // or a fill crossing the stroke would break the clear interval.
            for (d in 0..inset + 2) {
                val samples = listOf(image.getPixel(x, d), image.getPixel(x, entry.height - 1 - d),
                    image.getPixel(if (rtl) d else entry.width - 1 - d, y))
                for (color in samples) when {
                    d == stroke / 2 -> assertEquals(host.focusBorder, color)
                    d in stroke until inset -> {
                        assertTrue(color != host.focusBorder && color != host.accent && color != host.actionFill)
                    }
                    d == inset + 2 -> assertEquals(host.actionFill, color)
                }
            }
            for (d in 0..stroke) {
                val color = image.getPixel(entry.width / 2, d)
                assertEquals(d < stroke, color == host.focusBorder)
            }
        }
    }
}
