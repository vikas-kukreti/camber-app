package app.focuscore.planner

import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(application = android.app.Application::class, sdk = [34], qualifiers = "w320dp-h640dp-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ComponentsTest {
    private fun View.place(width: Int) {
        measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
        layout(0, 0, measuredWidth, measuredHeight)
    }

    @Test fun presetGroupsKeepTheirNamesSelectionAndTargets() {
        val scale = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            for ((name, choices) in listOf("Time estimate" to Design.presets,
                Design.focusDuration to Design.focusPresets, Design.breakAfter to Design.breakPresets)) {
                var requested = -1
                val group = PresetGroup(host, name, choices, columns = 2,
                    label = { if (it == 0) "Off" else "$it min" }) { requested = it }
                group.view.place(host.dp(320 - 2 * Design.mobileGutter))
                val info = group.view.createAccessibilityNodeInfo()
                assertEquals(name, info.contentDescription)
                assertEquals(AccessibilityNodeInfo.CollectionInfo.SELECTION_MODE_SINGLE,
                    info.collectionInfo!!.selectionMode)
                for (value in choices) {
                    val choice = group[value]
                    choice.performClick()
                    assertEquals(value, requested)
                    group.select(requested)
                    assertSame(choice, group[value])
                    assertEquals(listOf(value), choices.filter { group[it].isSelected })
                    val node = choice.createAccessibilityNodeInfo()
                    assertEquals(Button::class.java.name, node.className)
                    assertTrue(node.isSelected && node.isClickable && choice.isFocusable)
                    assertTrue(choice.height >= host.dp(Design.mobileTarget))
                    assertTrue(choice.width >= host.dp(Design.mobileTarget))
                    val face = (choice.background as InsetDrawable).drawable as GradientDrawable
                    assertEquals(host.actionFill, face.color!!.defaultColor)
                    assertEquals(Color.WHITE, choice.currentTextColor)
                }
                group.select(87)
                assertFalse(choices.any { group[it].isSelected })
            }
        } finally {
            RuntimeEnvironment.setFontScale(scale)
        }
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    fun hiddenLabelAndSplitShortcutRetainIndependentAccessibleActions() {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        val calls = mutableListOf<String>()
        val clock = host.iconButton(R.drawable.clock, Design.pomodoro) { calls.add("start") }
        val options = host.iconButton(R.drawable.chevron, Design.focusDuration) { calls.add("choose") }
        val shortcut = host.floatingControls(clock, options)
        shortcut.place(2 * host.dp(Design.mobileTarget))
        assertEquals(host.dp(Design.mobileTarget), clock.width)
        assertEquals(clock.right, options.left)
        assertEquals(clock.width, options.width)
        for (control in listOf(clock, options)) {
            assertTrue(control.isFocusable && control.isClickable)
            assertEquals(control.contentDescription, control.tooltipText)
        }
        options.performClick()
        assertEquals(listOf("choose"), calls)
        clock.performClick()
        assertEquals(listOf("choose", "start"), calls)
        val action = host.barButton(Design.pauseTimer, R.drawable.pause_solid) {}
        action.caption.visibility = View.GONE
        action.place(host.dp(Design.mobileTarget))
        assertEquals(Design.pauseTimer, action.createAccessibilityNodeInfo().contentDescription)
        assertEquals(host.dp(Design.mobileIcon), action.glyph.width)
        action.actionEnabled(false)
        assertFalse(action.createAccessibilityNodeInfo().isEnabled)
    }
}
