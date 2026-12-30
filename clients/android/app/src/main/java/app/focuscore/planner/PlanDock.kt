package app.focuscore.planner

import android.animation.ArgbEvaluator
import android.graphics.Canvas
import android.graphics.Paint
import android.text.TextUtils
import android.view.Gravity
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import kotlin.math.abs
import kotlin.math.roundToInt

internal enum class PlanTab(val title: String, val icon: Int) {
    Day("Today", R.drawable.sun),
    Inbox(Design.inbox, R.drawable.inbox),
    Upcoming("Upcoming", R.drawable.calendar),
    Progress("Progress", R.drawable.progress_week),
}

/** Selection belongs to bind; the pager controls the space reserved for each caption. */
@android.annotation.SuppressLint("ViewConstructor") // Constructed with the plan's navigation actions.
internal class PlanDock(
    private val host: Agenda, open: (PlanTab) -> Unit,
) : LinearLayout(host) {
    private val pill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = host.accent
        alpha = 34
    }
    private val tint = ArgbEvaluator()
    private val gap = host.dp(5)
    private val target = host.dp(Design.mobileTarget)
    private var selected: PlanTab? = null
    private var slots = PlanTab.Day
    private var from = PlanTab.Day
    private var to = PlanTab.Day
    private var progress = 1f
    // Move the extra space only as the two captions trade places. This must be
    // symmetric: catching a glide can swap its endpoints at the same frame.
    private val shift: Float
        get() {
            val t = ((progress - .36f) / .28f).coerceIn(0f, 1f)
            return t * t * (3 - 2 * t)
        }
    private val tabs = PlanTab.entries.map { destination ->
        with(host) {
            row().apply {
                gravity = Gravity.CENTER
                // During a swipe the caption can extend beyond its idle slot.
                clipToPadding = false
                clipChildren = false
                isSoundEffectsEnabled = false
                accessibilityDelegate = buttonRole
                isFocusable = true
                buttonFocus(accent)
                pad(if (resources.configuration.fontScale > 1.3f) 4 else 10, 0)
                square(ImageView(host).apply {
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    setImageDrawable(host.icon(destination.icon, host.muted))
                }, 22)
                add(label(destination.title, Design.metadata, accent).apply {
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    alpha = 0f
                    visibility = INVISIBLE
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                    if (resources.configuration.fontScale > 1.15f)
                        setAutoSizeTextTypeUniformWithConfiguration(10, Design.metadata, 1, android.util.TypedValue.COMPLEX_UNIT_SP)
                    setPaddingRelative(gap, 0, 0, 0)
                })
                setOnClickListener { open(destination) }
                focusPress()
            }
        }.also { addView(it, LayoutParams(LayoutParams.WRAP_CONTENT, target)) }
    }

    init {
        isBaselineAligned = false
        clipChildren = false
        background = host.shape(host.card, 32)
        setWillNotDraw(false)
        val inset = host.dp(5)
        setPadding(inset, inset, inset, inset)
    }

    fun bind(destination: PlanTab, count: Int, date: LocalDate) {
        val today = date == LocalDate.now()
        val day = if (today) "Today" else "Day"
        (tabs[0].getChildAt(1) as TextView).apply { if (text != day) text = day }
        for ((i, tab) in tabs.withIndex()) {
            val item = PlanTab.entries[i]
            val name = when {
                item == PlanTab.Inbox && count > 0 -> "Inbox, $count open"
                item == PlanTab.Day && !today -> {
                    val value = date.format(DateTimeFormatter.ofPattern("MMM d, uuuu"))
                    if (item == destination) "Today, viewing $value" else value
                }
                else -> item.title
            }
            tab.contentDescription = "Open $name"
            tab.tooltipText = name
            tab.isSelected = item == destination
        }
        if (selected == null) transition(destination, destination, 1f)
        selected = destination
    }

    fun preview(destination: PlanTab?, fraction: Float) {
        val current = selected ?: return
        transition(current, destination ?: current, fraction.coerceIn(0f, 1f))
    }

    fun transition(from: PlanTab, to: PlanTab, progress: Float) {
        if (this.from == from && this.to == to && this.progress == progress) return
        this.from = from
        this.to = to
        this.progress = progress
        // Keep touch targets still during a drag. Commit their new bounds
        // only once the pager settles, including when motion is disabled.
        if (from == to && slots != to) {
            slots = to
            if (width > 0) layoutTabs()
        }
        place()
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Measure each possible selection once. Leave a full target for each
        // other icon, even with Upcoming selected on a 320dp phone.
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val available = width - paddingLeft - paddingRight
        val limit = maxOf(available / tabs.size, available - target * (tabs.size - 1), 0)
        for (tab in tabs) {
            tab.measure(MeasureSpec.makeMeasureSpec(limit, MeasureSpec.AT_MOST),
                MeasureSpec.makeMeasureSpec(target, MeasureSpec.EXACTLY))
        }
        setMeasuredDimension(width, resolveSize(target + paddingTop + paddingBottom, heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        layoutTabs()
        place()
    }

    private fun boundary(index: Int, selection: PlanTab): Float {
        val available = width - paddingLeft - paddingRight
        val expanded = maxOf(available / tabs.size.toFloat(), tabs[selection.ordinal].measuredWidth.toFloat())
        val other = (available - expanded) / (tabs.size - 1)
        val offset = if (index <= selection.ordinal) index * other else (index - 1) * other + expanded
        return if (layoutDirection == LAYOUT_DIRECTION_RTL) width - paddingRight - offset else paddingLeft + offset
    }

    private fun center(index: Int, selection: PlanTab) =
        (boundary(index, selection) + boundary(index + 1, selection)) * .5f

    private fun layoutTabs() {
        var edge = boundary(0, slots).roundToInt()
        for (i in tabs.indices) {
            val next = boundary(i + 1, slots).roundToInt()
            tabs[i].layout(minOf(edge, next), paddingTop, maxOf(edge, next), paddingTop + target)
            edge = next
        }
    }

    private fun place() {
        if (width == 0) return
        val position = shift
        for (i in tabs.indices) {
            val tab = tabs[i]
            val emphasis = when (i) {
                to.ordinal -> if (from == to) 1f else progress
                from.ordinal -> 1f - progress
                else -> 0f
            }
            val icon = tab.getChildAt(0) as ImageView
            val label = tab.getChildAt(1)
            // Keep the word at its reading size throughout a reversible swipe.
            val x = center(i, from) * (1f - position) + center(i, to) * position
            val offset = x - tab.left - tab.width * .5f
            val collapse = ((.56f - emphasis) / .15f).coerceIn(0f, 1f)
            icon.translationX = offset + (tab.width - icon.left - icon.right) * .5f * collapse
            val opacity = ((emphasis - .56f) / .15f).coerceIn(0f, 1f)
            label.translationX = offset
            icon.scaleX = 1f + .06f * emphasis
            icon.scaleY = icon.scaleX
            icon.drawable?.setTint(tint.evaluate(emphasis, host.muted, host.accent) as Int)
            label.alpha = opacity
            label.visibility = if (opacity == 0f) INVISIBLE else VISIBLE
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val a = tabs[from.ordinal]
        val b = tabs[to.ordinal]
        val radius = (height - paddingTop - paddingBottom) / 2f
        val position = shift
        fun draw(center: Float, half: Float, opacity: Float) {
            pill.alpha = (34 * opacity).roundToInt()
            canvas.drawRoundRect(center - half, paddingTop.toFloat(), center + half,
                (height - paddingBottom).toFloat(), radius, radius, pill)
        }
        if (abs(from.ordinal - to.ordinal) > 1) {
            // A direct jump never selects the intervening tabs. Crossfade
            // between the two actual controls, keeping each tint on its icon.
            fun highlight(tab: LinearLayout, opacity: Float) {
                if (opacity <= 0f) return
                val icon = tab.getChildAt(0)
                val label = tab.getChildAt(1)
                val extension = label.width * label.alpha * .5f
                val x = tab.left + icon.x + icon.width * .5f
                val half = radius + (tab.measuredWidth * .5f - radius) * label.alpha
                draw(if (layoutDirection == LAYOUT_DIRECTION_RTL) x - extension else x + extension, half, opacity)
            }
            highlight(a, 1f - position)
            highlight(b, position)
            return
        }
        val start = center(from.ordinal, from)
        val end = center(to.ordinal, to)
        val center = start + (end - start) * position
        // Contract in transit, then expand to fit the incoming caption.
        val width = a.measuredWidth * (1f - position) + b.measuredWidth * position
        // Ease the width at both ends so two consecutive legs meet smoothly.
        val contraction = if (from == to) 0f else 4f * position * (1f - position)
        val half = width * .5f + (radius - width * .5f) * contraction * contraction
        draw(center, half, 1f)
    }
}
