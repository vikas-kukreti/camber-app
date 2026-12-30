package app.focuscore.planner

import android.animation.ArgbEvaluator
import android.graphics.Canvas
import android.graphics.Paint
import android.util.TypedValue
import android.view.Gravity
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.time.LocalDate
import java.time.format.DateTimeFormatter

internal enum class PlanTab(val title: String, val icon: Int) {
    Day("Today", R.drawable.sun),
    Inbox(Design.inbox, R.drawable.inbox),
    Upcoming("Upcoming", R.drawable.calendar),
    Progress("Progress", R.drawable.progress_week),
}

/** Fixed hit targets. Selection belongs to bind; only the pager moves the visuals. */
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
    private val pillPadding = host.dp(10)
    private var selected: PlanTab? = null
    private var from = PlanTab.Day
    private var to = PlanTab.Day
    private var progress = 1f
    private val tabs = PlanTab.entries.map { destination ->
        with(host) {
            row().apply {
                gravity = Gravity.CENTER
                isSoundEffectsEnabled = false
                accessibilityDelegate = buttonRole
                isFocusable = true
                buttonFocus(accent)
                pad(4, 0)
                square(ImageView(host).apply {
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    setImageDrawable(host.icon(destination.icon, host.muted))
                }, 22)
                add(label(destination.title, Design.metadata, accent).apply {
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    alpha = 0f
                    visibility = INVISIBLE
                    maxLines = 1
                    setPaddingRelative(gap, 0, 0, 0)
                    setAutoSizeTextTypeUniformWithConfiguration(11, 15, 1, TypedValue.COMPLEX_UNIT_DIP)
                })
                setOnClickListener { open(destination) }
                focusPress()
            }
        }.also { addView(it, LayoutParams(0, host.dp(Design.mobileTarget), 1f)) }
    }

    init {
        isBaselineAligned = false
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
        place()
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Stack the selected caption on narrow phones so even Upcoming fits
        // without borrowing any of its neighbours' touch area.
        val available = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
        val stacked = available < tabs.size * host.dp(90)
        val axis = if (stacked) VERTICAL else HORIZONTAL
        for (tab in tabs) {
            if (tab.orientation == axis) continue
            tab.orientation = axis
            tab.getChildAt(1).setPaddingRelative(if (stacked) 0 else gap, 0, 0, 0)
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        place()
    }

    private fun place() {
        for (i in tabs.indices) {
            val tab = tabs[i]
            val emphasis = when (i) {
                to.ordinal -> if (from == to) 1f else progress
                from.ordinal -> 1f - progress
                else -> 0f
            }
            // Layout gives the fully labelled position, including in RTL.
            // Collapse toward the centre using transforms only.
            val icon = tab.getChildAt(0) as ImageView
            val label = tab.getChildAt(1)
            val collapse = 1f - emphasis
            icon.translationX = (tab.width - icon.left - icon.right) * .5f * collapse
            icon.translationY = (tab.height - icon.top - icon.bottom) * .5f * collapse
            label.translationX = icon.translationX * .5f
            label.translationY = icon.translationY * .5f
            if (label.alpha == emphasis) continue
            icon.scaleX = 1f + .06f * emphasis
            icon.scaleY = icon.scaleX
            icon.drawable?.setTint(tint.evaluate(emphasis, host.muted, host.accent) as Int)
            label.scaleX = 1f - .5f * collapse
            label.scaleY = label.scaleX
            label.alpha = emphasis
            label.visibility = if (emphasis == 0f) INVISIBLE else VISIBLE
        }
    }

    private fun pillWidth(tab: LinearLayout): Int {
        val icon = tab.getChildAt(0).width
        val label = tab.getChildAt(1).width
        val content = if (tab.orientation == VERTICAL) maxOf(icon, label) else icon + label
        return minOf(tab.width, maxOf(tab.height, content + 2 * pillPadding))
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val a = tabs[from.ordinal]
        val b = tabs[to.ordinal]
        val start = (a.left + a.right) * .5f
        val end = (b.left + b.right) * .5f
        val center = start + (end - start) * progress
        val radius = (height - paddingTop - paddingBottom) / 2f
        // Contract in transit, then expand to fit the incoming caption.
        val width = pillWidth(a) * (1f - progress) + pillWidth(b) * progress
        // Ease the width at both ends so two consecutive legs meet smoothly.
        val contraction = if (from == to) 0f else 4f * progress * (1f - progress)
        val half = width * .5f + (radius - width * .5f) * contraction * contraction
        canvas.drawRoundRect(center - half, paddingTop.toFloat(), center + half, (height - paddingBottom).toFloat(),
            radius, radius, pill)
    }
}
