package app.focuscore.planner

import android.animation.ArgbEvaluator
import android.graphics.Canvas
import android.graphics.Paint
import android.text.TextUtils
import android.view.Gravity
import android.widget.ImageView
import android.widget.LinearLayout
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
    private val compactInset = host.dp(4)
    private val regularInset = host.dp(10)
    private var capsuleCenter = 0f
    private var capsuleHalf = 0f
    private var selected: PlanTab? = null
    private var settling = false
    private var from = PlanTab.Day
    private var to = PlanTab.Day
    private var progress = 1f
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
                val inset = if (resources.configuration.fontScale > 1.3f) compactInset else regularInset
                setPadding(inset, 0, inset, 0)
                square(ImageView(host).apply {
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    setImageDrawable(host.icon(destination.icon, host.muted))
                }, Design.mobileIcon)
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
                setOnClickListener {
                    // A repeat tap during a glide must not reset the pager to
                    // its endpoint. Keep the usual scroll-to-top at rest.
                    if (from == to || destination != selected) open(destination)
                }
            }
        }.also { addView(it, LayoutParams(LayoutParams.WRAP_CONTENT, target)) }
    }

    init {
        isBaselineAligned = false
        clipChildren = false
        // The dock shares the header's live backdrop. Only the moving
        // selection has a fill; padding still reserves the full hit targets.
        setWillNotDraw(false)
        val inset = host.dp(5)
        setPadding(inset, inset, inset, inset)
    }

    fun bind(destination: PlanTab, count: Int) {
        for ((i, tab) in tabs.withIndex()) {
            val item = PlanTab.entries[i]
            val name = when {
                item == PlanTab.Inbox && count > 0 -> "Inbox, $count open"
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

    fun transition(from: PlanTab, to: PlanTab, progress: Float, settling: Boolean = false) {
        if (this.from == from && this.to == to && this.progress == progress && this.settling == settling) return
        this.from = from
        this.to = to
        this.progress = progress.coerceIn(0f, 1f)
        this.settling = settling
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
        place(layout = true)
    }

    private fun boundary(index: Int, selection: PlanTab): Float {
        val available = width - paddingLeft - paddingRight
        val expanded = maxOf(available / tabs.size.toFloat(), tabs[selection.ordinal].measuredWidth.toFloat())
        val other = (available - expanded) / (tabs.size - 1)
        return if (index <= selection.ordinal) index * other else (index - 1) * other + expanded
    }

    // Work from the logical start edge, mirroring the completed geometry once.
    private fun physical(x: Float) =
        if (layoutDirection == LAYOUT_DIRECTION_RTL) width - paddingRight - x else paddingLeft + x

    private fun center(index: Int, selection: PlanTab) =
        (boundary(index, selection) + boundary(index + 1, selection)) * .5f

    private fun blend(a: Float, b: Float, t: Float = progress) = a + (b - a) * t

    private fun iconCenter(i: Int, selection: PlanTab): Float {
        val word = if (i == selection.ordinal) tabs[i].getChildAt(1).measuredWidth else 0
        return center(i, selection) - word * .5f
    }

    // How far can the icons move before this word would meet its neighbour
    // (or the end of the dock)? Only narrow layouts need to limit their travel.
    private fun captionTravel(owner: PlanTab, other: PlanTab): Float {
        val i = owner.ordinal
        val icon = tabs[i].getChildAt(0).measuredWidth
        val word = tabs[i].getChildAt(1).measuredWidth
        fun room(selection: PlanTab): Float {
            val end = if (i == tabs.lastIndex) (width - paddingLeft - paddingRight).toFloat()
                else iconCenter(i + 1, selection) - icon * .5f - gap
            return end - iconCenter(i, selection) - icon * .5f
        }
        val start = room(owner)
        val finish = room(other)
        return if (finish >= start) .4f else ((start - word) / (start - finish)).coerceIn(0f, .4f)
    }

    private fun slotEnd(i: Int, travel: Float) =
        blend(boundary(i + 1, from), boundary(i + 1, to), travel)

    private fun layoutTabs(travel: Float) {
        var edge = physical(0f).roundToInt()
        for (i in tabs.indices) {
            val next = physical(slotEnd(i, travel)).roundToInt()
            tabs[i].layout(minOf(edge, next), paddingTop, maxOf(edge, next), paddingTop + target)
            edge = next
        }
    }

    private fun place(layout: Boolean = false) {
        if (width == 0) return
        // A direct jump moves the capsule farther than either icon. Use the
        // same logical edges for the caption fade and the painted selection.
        capsuleCenter = blend(center(from.ordinal, from), center(to.ordinal, to))
        capsuleHalf = blend(tabs[from.ordinal].measuredWidth * .5f, tabs[to.ordinal].measuredWidth * .5f)
        // Interpolate the whole row together so no icon reverses or jumps
        // when a large caption hands its space to the next one.
        val leave = captionTravel(from, to)
        val arrive = 1f - captionTravel(to, from)
        val travel = when {
            progress < .4f -> leave * (progress / .4f)
            progress > .6f -> 1f - (1f - arrive) * ((1f - progress) / .4f)
            else -> blend(leave, arrive, (progress - .4f) / .2f)
        }
        // Keep targets still under a gesture. During a glide a second tap
        // should hit the icon where it is now, even on a narrow phone.
        if (layout || settling || from == to) layoutTabs(travel)
        for (i in tabs.indices) {
            val tab = tabs[i]
            val emphasis = when (i) {
                to.ordinal -> if (from == to) 1f else progress
                from.ordinal -> 1f - progress
                else -> 0f
            }
            val icon = tab.getChildAt(0) as ImageView
            val label = tab.getChildAt(1)
            val x = blend(iconCenter(i, from), iconCenter(i, to), travel)
            icon.x = physical(x) - tab.left - icon.width * .5f
            label.x = physical(x + (icon.width + label.width) * .5f) - tab.left - label.width * .5f
            icon.drawable?.setTint(tint.evaluate(emphasis, host.muted, host.accent) as Int)
            val handoff = emphasis * 2.5f - 1.5f
            if (handoff <= 0f) {
                label.visibility = INVISIBLE
                label.alpha = 0f
                continue
            }
            label.visibility = VISIBLE
            // Include the gap in the full word width. The visual slot follows
            // the icons even when the hit targets stay fixed under a finger.
            val start = x - icon.width * .5f
            val end = start + icon.width + label.width
            val clearance = minOf(start - (capsuleCenter - capsuleHalf),
                capsuleCenter + capsuleHalf - end, slotEnd(i, travel) - end)
            val inset = (capsuleHalf - (icon.width + label.width) * .5f)
                .coerceIn(compactInset.toFloat(), regularInset.toFloat())
            label.alpha = minOf(handoff, (clearance / inset).coerceAtLeast(0f))
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val radius = (height - paddingTop - paddingBottom) / 2f
        // The pager already eased this fraction. One uninterrupted capsule
        // follows it even when the page pair spans the whole dock.
        val x = physical(capsuleCenter)
        canvas.drawRoundRect(x - capsuleHalf, paddingTop.toFloat(), x + capsuleHalf,
            (height - paddingBottom).toFloat(), radius, radius, pill)
    }
}
