package app.focuscore.planner

import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.LayerDrawable
import android.os.Build
import android.text.Layout
import android.text.SpannableStringBuilder
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.ceil

/** Draw inside the row so the divider follows its motion and never consumes layout space. */
internal class TaskSeparator(host: Surfaces, private val row: ViewGroup, private val title: TextView) : Drawable() {
    private val paint = Paint(0).apply { color = Design.divider(host.dark) }
    private val thickness = host.dp(1).coerceAtLeast(1)
    private val end = host.dp(Design.groupInset)
    private val slot = Rect()

    override fun draw(canvas: Canvas) {
        title.getDrawingRect(slot)
        row.offsetDescendantRectToMyCoords(title, slot)
        val rtl = row.layoutDirection == View.LAYOUT_DIRECTION_RTL
        val left = if (rtl) end else slot.left + title.compoundPaddingLeft
        val right = if (rtl) slot.right - title.compoundPaddingRight else bounds.width() - end
        if (right > left) canvas.drawRect((bounds.left + left).toFloat(), (bounds.bottom - thickness).toFloat(),
            (bounds.left + right).toFloat(), bounds.bottom.toFloat(), paint)
    }

    override fun setAlpha(alpha: Int) { paint.alpha = alpha; invalidateSelf() }
    override fun setColorFilter(filter: ColorFilter?) { paint.colorFilter = filter; invalidateSelf() }
    override fun getOpacity() = PixelFormat.TRANSLUCENT
}

internal fun ViewGroup.bindTaskSeparator(host: Surfaces, title: TextView, last: Boolean) {
    if (last) background = null
    else if (background !is TaskSeparator) background = TaskSeparator(host, this, title)
}

/** The two-dp gap belongs to the list; the title-aligned rule stays inside the upper row. */
internal fun ViewGroup.bindTaskSurface(host: Surfaces, title: TextView, first: Boolean, last: Boolean) {
    val top = host.dp(if (first) Design.rowOuter else Design.rowInner).toFloat()
    val bottom = host.dp(if (last) Design.rowOuter else Design.rowInner).toFloat()
    val fill = GradientDrawable().apply {
        setColor(Design.taskField(host.dark))
        cornerRadii = floatArrayOf(top, top, top, top, bottom, bottom, bottom, bottom)
    }
    background = if (last) fill else LayerDrawable(arrayOf(fill, TaskSeparator(host, this, title)))
}

internal fun Surfaces.taskRowHeight(details: Boolean) = dp(if (details) 66 else 58)

internal fun Surfaces.featuredSurface() = shape(Design.featuredField(dark), Design.bannerRadius)

/** When space runs out, move a whole detail to the next line and drop the joining dot.
 * Keep the original spans and spoken description independent of the available width. */
@android.annotation.SuppressLint("ViewConstructor")
internal class TaskMetadata(host: Surfaces) : TextView(host) {
    var inline: CharSequence = ""
        private set
    private var measuredFor = -1

    init {
        typeface = host.regular
        textSize = Design.metadata.toFloat()
        fontFeatureSettings = "tnum"
        includeFontPadding = false
        setTextColor(Design.taskDetail(host.dark))
    }

    fun bind(value: CharSequence) {
        inline = value
        measuredFor = -1
        text = value
        requestLayout()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val slot = if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) 0
            else MeasureSpec.getSize(widthMeasureSpec)
        if (slot != measuredFor) {
            measuredFor = slot
            val display = if (slot > 0 && Layout.getDesiredWidth(inline, paint) > slot) wrap(slot) else inline
            if (!TextUtils.equals(text, display)) text = display
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun wrap(slot: Int): CharSequence {
        // Pack from the end so "1 hr · Daily" stays together below the date.
        val result = SpannableStringBuilder(inline)
        var end = inline.length
        var dot = inline.lastIndexOf(" · ")
        while (dot >= 0) {
            val previous = inline.lastIndexOf(" · ", dot - 1)
            val start = if (previous < 0) 0 else previous + 3
            if (Layout.getDesiredWidth(inline, start, end, paint) > slot) {
                result.replace(dot, dot + 3, "\n")
                end = dot
            }
            dot = previous
        }
        // A compound estimate can itself be wider than a line. Allow a break
        // between hours and minutes while keeping each unit with its number.
        if (Layout.getDesiredWidth(result, paint) > slot) {
            for (space in unitSpace.findAll(result)) {
                result.replace(space.range.first, space.range.first + 1, "\u00a0")
            }
        }
        return result
    }

    private companion object {
        val unitSpace = Regex("""(?<=\d) (?=(?:hr|min)\b)""")
    }
}

/** Keep the accessible task details and the live work reading independent, even inline. */
@android.annotation.SuppressLint("ViewConstructor")
internal class TaskHistory(host: Surfaces, private val details: TextView, private val work: TextView) : LinearLayout(host) {
    private val gap = host.dp(4)
    private val dot = host.label(" · ", Design.metadata, Design.featuredDetail(host.dark)).apply {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    var featured = false
        set(value) {
            if (field != value) {
                field = value
                requestLayout()
            }
        }

    init {
        gravity = Gravity.TOP or Gravity.START
        addView(details, LayoutParams(-2, -2))
        addView(dot, LayoutParams(-2, -2))
        addView(work, LayoutParams(-2, -2))
    }

    private fun TextView.lineWidth() = ceil(Layout.getDesiredWidth(if (this is TaskMetadata) inline else text, paint)).toInt()

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Each TextView rounds its own width up, including inline note icons.
        val inline = featured && details.visibility == VISIBLE &&
            details.lineWidth() + dot.lineWidth() + work.lineWidth() <= MeasureSpec.getSize(widthMeasureSpec)
        orientation = if (inline) HORIZONTAL else VERTICAL
        dot.visibility = if (inline) VISIBLE else GONE
        (work.layoutParams as LayoutParams).topMargin = if (inline || details.visibility == GONE) 0 else gap
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }
}

/** At enlarged sizes the first line of the name anchors the check, even
 * when Up next wraps above it or the actions stack beside it. */
internal fun Surfaces.taskLine(title: TextView): LinearLayout {
    if (resources.configuration.fontScale <= 1.3f) return row()
    return object : LinearLayout(this) {
        init {
            gravity = Gravity.CENTER_VERTICAL
            isBaselineAligned = false
        }

        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            super.onLayout(changed, l, t, r, b)
            val check = getChildAt(0)
            val center = (title.parent as View).top + title.top + title.layout.getLineBottom(0) / 2
            val top = (center - check.height / 2).coerceIn(0, (height - check.height).coerceAtLeast(0))
            check.offsetTopAndBottom(top - check.top)
        }
    }
}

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
        minimumWidth = dp(Design.mobileTarget)
        minimumHeight = dp(Design.mobileTarget)
        if (preview) {
            // The whole preview is one button. Keep the same text slot as an editable task.
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        } else {
            buttonFocus(accent, radius = 8, inset = 0)
            isFocusable = true
            setOnClickListener { action() }
            accessibilityDelegate = object : View.AccessibilityDelegate() {
                override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                    buttonRole.onInitializeAccessibilityNodeInfo(host, info)
                    info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                        AccessibilityNodeInfo.ACTION_CLICK, "${Design.editTask}: $title"))
                }
            }
        }
        val inset = dp(if (dense) 3 else 6)
        // Keep the title gutter inside the focus ring on both sides.
        setPaddingRelative(dp(4), inset, dp(4), inset)
        gravity = Gravity.CENTER_VERTICAL
    }

/** Keep scheduling separate from play. At large type, give the title the width
 * of the second target by placing the two actions in one trailing column. */
internal fun Surfaces.scheduleActions(title: String, target: String?, play: ImageButton, schedule: () -> Unit) =
    row().apply {
        val name = if (target == null) "${Design.moveToToday}: $title" else "Schedule $title for $target"
        val config = resources.configuration
        val stack = config.screenWidthDp < 400 && config.fontScale > 1.3f
        if (stack) orientation = android.widget.LinearLayout.VERTICAL
        if (target != null && config.screenWidthDp >= 390 && config.fontScale <= 1.15f) {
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
    val targetHeight = if (large && !dense) 72 else if (large) 60 else Design.mobileTarget
    val targetWidth = minOf(targetHeight, Design.mobileTarget + 2 * Design.controlGap)
    val face = when {
        !primary -> 36
        compactHeight -> 40
        dense -> Design.compactPlay
        else -> Design.featuredPlay
    }
    val tint = if (primary) Design.featuredPlayInk(dark) else Design.taskPlayInk(dark)
    play.contentDescription = if (switching) "Switch focus to $title" else "Start $title"
    play.tooltipText = if (primary) "${play.contentDescription} · $timing" else play.contentDescription
    if (Build.VERSION.SDK_INT >= 30) play.stateDescription = timing
    play.isLongClickable = !switching
    play.imageTintList = ColorStateList.valueOf(tint)
    val oval = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setColor(if (primary) Design.featuredSignal(dark) else Design.taskPlay(dark))
    }
    val dx = dp((targetWidth - face) / 2)
    val dy = dp((targetHeight - face) / 2)
    play.background = InsetDrawable(oval, dx, dy, dx, dy)
    play.scaleType = ImageView.ScaleType.FIT_CENTER
    val glyph = if (large && !dense) 24 else 20
    play.pad((targetWidth - glyph) / 2, (targetHeight - glyph) / 2)
    play.layoutParams = play.layoutParams.apply {
        width = dp(targetWidth)
        height = dp(targetHeight)
    }
}
