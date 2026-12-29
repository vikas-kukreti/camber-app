package app.focuscore.planner

import android.animation.ValueAnimator
import android.graphics.Canvas
import android.graphics.Paint
import android.util.TypedValue
import android.view.Gravity
import android.view.animation.PathInterpolator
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

/** Keep the four destinations in the same order as the selected label changes. */
@android.annotation.SuppressLint("ViewConstructor") // Constructed with the plan's navigation actions.
internal class PlanDock(
    private val host: Agenda, open: (PlanTab) -> Unit,
) : LinearLayout(host) {
    private val pill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = host.accent
        alpha = 34
    }
    private var leftEdge = 0f
    private var rightEdge = 0f
    private var startLeft = 0f
    private var startRight = 0f
    private val glide = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 300
        interpolator = PathInterpolator(.2f, .85f, .2f, 1f)
        addUpdateListener { place(it.animatedFraction) }
    }
    private var selected = -1
    private var animateSelection = false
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
                }, 22)
                add(label(destination.title, Design.metadata).apply {
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    maxLines = 1
                    setAutoSizeTextTypeUniformWithConfiguration(11, 15, 1, TypedValue.COMPLEX_UNIT_DIP)
                }, gap = 6)
                setOnClickListener { open(destination) }
                focusPress()
            }
        }.also { addView(it, LayoutParams(0, host.dp(Design.mobileTarget), 1f)) }
    }

    init {
        background = host.shape(host.card, 32)
        setWillNotDraw(false)
        val inset = host.dp(5)
        setPadding(inset, inset, inset, inset)
    }

    fun bind(destination: PlanTab, count: Int, date: LocalDate) {
        val next = destination.ordinal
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
            val active = i == next
            tab.isSelected = active
            if (selected == next) continue
            val tint = if (active) host.accent else host.muted
            (tab.getChildAt(0) as ImageView).setImageDrawable(host.icon(item.icon, tint))
            (tab.getChildAt(1) as TextView).apply {
                visibility = if (active) VISIBLE else GONE
                setTextColor(tint)
            }
            (tab.layoutParams as LayoutParams).weight = if (active) 1.75f else 1f
        }
        if (selected != next) {
            animateSelection = isLaidOut && isShown && ValueAnimator.areAnimatorsEnabled()
            selected = next
            requestLayout()
        }
    }

    fun preview(destination: PlanTab?, fraction: Float) {
        val from = tabs.getOrNull(selected) ?: return
        val to = destination?.let { tabs[it.ordinal] } ?: from
        glide.cancel()
        animateSelection = false
        leftEdge = from.left + (to.left - from.left) * fraction
        rightEdge = from.right + (to.right - from.right) * fraction
        invalidate()
    }

    private fun place(fraction: Float) {
        val tab = tabs.getOrNull(selected) ?: return
        leftEdge = startLeft + (tab.left - startLeft) * fraction
        rightEdge = startRight + (tab.right - startRight) * fraction
        invalidate()
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        if (!changed && !animateSelection && glide.isRunning) return
        glide.cancel()
        startLeft = leftEdge
        startRight = rightEdge
        if (!animateSelection) return place(1f)
        animateSelection = false
        glide.start()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val radius = (height - paddingTop - paddingBottom) / 2f
        canvas.drawRoundRect(leftEdge, paddingTop.toFloat(), rightEdge, (height - paddingBottom).toFloat(),
            radius, radius, pill)
    }

    override fun onDetachedFromWindow() {
        if (glide.isStarted) glide.end()
        super.onDetachedFromWindow()
    }
}
