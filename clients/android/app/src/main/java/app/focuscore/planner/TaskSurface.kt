package app.focuscore.planner

import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.os.Build
import android.view.Gravity
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView

/** The gap between rows exposes the canvas, including along the inside corners. */
internal class TaskSurface(host: Surfaces, first: Boolean, last: Boolean) : GradientDrawable() {
    init {
        val outer = host.dp(Design.rowOuter).toFloat()
        val inner = host.dp(Design.rowInner).toFloat()
        val top = if (first) outer else inner
        val bottom = if (last) outer else inner
        cornerRadii = floatArrayOf(top, top, top, top, bottom, bottom, bottom, bottom)
        setColor(Design.taskField(host.dark))
    }
}

internal fun Surfaces.taskRowHeight(details: Boolean) = dp(if (details) 66 else 58)

internal fun Surfaces.featuredSurface() = shape(Design.featuredField(dark), Design.bannerRadius)

@android.annotation.SuppressLint("ViewConstructor")
internal class CompletionButton(host: Surfaces, title: String, done: Boolean, action: () -> Unit) : FrameLayout(host) {
    val ring = host.icon(R.drawable.task_ring, host.muted)

    init {
        contentDescription = if (done) "Reopen $title" else "Complete $title"
        with(host) { actionTarget(action = action) }
        focusPress()
        val size = host.dp(Design.mobileIcon)
        addView(ImageView(host).apply {
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            background = ring
            if (done) setImageDrawable(host.icon(R.drawable.check, host.muted))
        }, LayoutParams(size, size, Gravity.CENTER))
    }
}

/** Keep metadata readable as the label changes between ordinary, overdue and featured rows. */
internal fun Surfaces.taskBody(title: String, preview: Boolean, dense: Boolean, action: () -> Unit) =
    column().apply {
        actionTarget(radius = 12, action = action)
        accessibilityDelegate = object : View.AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                buttonRole.onInitializeAccessibilityNodeInfo(host, info)
                val verb = if (preview) Design.viewTask else Design.editTask
                info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                    AccessibilityNodeInfo.ACTION_CLICK, "$verb: $title"))
            }
        }
        val inset = dp(if (dense) 3 else 6)
        setPaddingRelative(0, inset, dp(4), inset)
        gravity = Gravity.CENTER_VERTICAL
    }

/** Keep scheduling separate from play. At large type, give the title the width
 * of the second target by placing the two actions in one trailing column. */
internal fun Surfaces.inboxActions(title: String, target: String, play: ImageButton, schedule: () -> Unit) =
    row().apply {
        val name = "Schedule $title for $target"
        val config = resources.configuration
        val stack = config.screenWidthDp < 400 && config.fontScale > 1.3f
        if (stack) orientation = android.widget.LinearLayout.VERTICAL
        if (config.screenWidthDp >= 390 && config.fontScale <= 1.15f) {
            add(textButton(target, action = schedule).apply {
                textSize = Design.metadata.toFloat()
                describe(name)
                leading(R.drawable.schedule, accent, 5)
                pad(5, 6)
            })
        } else {
            square(iconButton(R.drawable.schedule, name, fg = accent, action = schedule), Design.mobileTarget)
        }
        square(play, Design.mobileTarget)
    }

internal fun Surfaces.taskPlayButton(start: () -> Unit, duration: (View) -> Unit) =
    iconButton(R.drawable.play_solid, "", action = start).apply {
        focusPress(.96f)
        accessibilityDelegate = object : View.AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                super.onInitializeAccessibilityNodeInfo(host, info)
                if (host.isLongClickable) info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                    AccessibilityNodeInfo.ACTION_LONG_CLICK, Design.focusDuration))
            }
        }
        setOnLongClickListener { duration(it); true }
    }

/** The caption carries duration. Keep the solid play circle independent of the touch target. */
internal fun Surfaces.bindTaskPlay(
    play: ImageButton, title: CharSequence, switching: Boolean, timing: String?, dense: Boolean,
) {
    val primary = timing != null
    val large = primary && !compactHeight
    val size = if (large && !dense) 72 else if (large) 60 else Design.mobileTarget
    val face = when {
        !primary -> 36
        compactHeight -> 40
        dense -> Design.compactPlay
        else -> Design.featuredPlay
    }
    val tint = if (switching) muted else if (primary) Design.featuredPlayInk(dark) else Design.taskPlayInk(dark)
    play.contentDescription = if (switching) "Switch focus to $title" else "Start $title"
    play.tooltipText = if (primary) "${play.contentDescription} · $timing" else play.contentDescription
    if (Build.VERSION.SDK_INT >= 30) play.stateDescription = timing
    play.isLongClickable = !switching
    play.imageTintList = ColorStateList.valueOf(tint)
    val oval = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setColor(if (primary) Design.featuredSignal(dark) else Design.taskPlay(dark))
    }
    play.background = InsetDrawable(oval, dp((size - face) / 2))
    play.scaleType = ImageView.ScaleType.FIT_CENTER
    play.pad((size - if (large && !dense) 24 else 20) / 2)
    play.layoutParams = play.layoutParams.apply {
        width = dp(size)
        height = dp(size)
    }
}
