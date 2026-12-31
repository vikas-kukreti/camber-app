package app.focuscore.planner

import android.animation.ArgbEvaluator
import android.graphics.Canvas
import android.graphics.Paint
import android.util.TypedValue
import android.widget.LinearLayout
import kotlin.math.roundToInt

internal enum class PlanTab(val title: String, val icon: Int) {
    Day("Today", R.drawable.sun),
    Inbox(Design.inbox, R.drawable.inbox),
    Upcoming("Upcoming", R.drawable.calendar),
    Progress("Progress", R.drawable.progress_week),
}

/** Selection belongs to bind; the pager supplies one reversible travel fraction. */
@android.annotation.SuppressLint("ViewConstructor") // Constructed with the plan's navigation actions.
internal class PlanDock(
    private val host: Agenda, open: (PlanTab) -> Unit,
) : LinearLayout(host) {
    private val pill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = host.accent
        alpha = 34
    }
    private val tint = ArgbEvaluator()
    private val gap = host.dp(5) / 2
    private val target = host.dp(Design.mobileTarget)
    private val compactInset = host.dp(4)
    private val regularInset = host.dp(10)
    private var capsuleCenter = 0f
    private var capsuleHalf = 0f
    private var pitch = 0f
    private var fixedSlots = false
    private var fittedWidth = -1
    private var selected: PlanTab? = null
    private var settling = false
    private var from = PlanTab.Day
    private var to = PlanTab.Day
    private var progress = 1f
    private val tabs = PlanTab.entries.map { destination ->
        SymbolButton(host, destination.title, destination.icon, host.accent, Design.metadata, 0) {
            // Preserve scroll-to-top at rest without interrupting a glide on a repeat tap.
            if (from == to || destination != selected) open(destination)
        }.apply {
            // During a swipe the caption can extend beyond its idle slot.
            clipToPadding = false
            clipChildren = false
            glyph.drawable.setTint(host.muted)
            caption.apply {
                alpha = 0f
                visibility = INVISIBLE
                maxLines = 1
                setPaddingRelative(gap, 0, 0, 0)
            }
        }.also { addView(it, LayoutParams(LayoutParams.WRAP_CONTENT, target)) }
    }

    init {
        isBaselineAligned = false
        clipChildren = false
        background = host.floatingSurface(host.card, 32)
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
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val available = (width - paddingLeft - paddingRight).coerceAtLeast(0)
        if (available != fittedWidth) fit(available) else measureGroups()
        setMeasuredDimension(width, resolveSize(target + paddingTop + paddingBottom, heightMeasureSpec))
    }

    private fun measureGroups(size: Float = tabs.first().caption.textSize) {
        for (tab in tabs) {
            if (tab.caption.textSize != size) tab.caption.setTextSize(TypedValue.COMPLEX_UNIT_PX, size)
            tab.measure(MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
                MeasureSpec.makeMeasureSpec(target, MeasureSpec.EXACTLY))
        }
    }

    private fun fit(available: Int) {
        fittedWidth = available
        val others = tabs.lastIndex
        val slot = available / tabs.size.toFloat()
        // A fixed boundary must leave room for either neighbour's complete
        // selected group, plus a pixel for rounding. Try full-size type first.
        for (size in Design.metadata downTo 12) {
            measureGroups(host.sp(size).toFloat())
            val widest = tabs.maxOf { it.measuredWidth }
            val required = (0 until others).maxOf {
                (tabs[it].measuredWidth + tabs[it + 1].measuredWidth) * .5f + 1
            }
            val room = available - others * required
            if (widest + 2 * compactInset <= room) {
                fixedSlots = true
                capsuleHalf = minOf(widest + 2f * regularInset, room) * .5f
                pitch = minOf(slot, (available - 2 * capsuleHalf) / others)
                return
            }
        }
        // At enlarged type or narrow widths, share the remaining space among
        // three full targets. Keep one width and four equally spaced anchors.
        fixedSlots = false
        val limit = maxOf(slot, (available - others * target).toFloat())
        for (size in Design.metadata downTo 1) {
            measureGroups(host.sp(size).coerceAtLeast(1).toFloat())
            val widest = tabs.maxOf { it.measuredWidth }
            if (widest + 2 * compactInset <= limit || size == 1) {
                capsuleHalf = minOf(widest + 2f * regularInset, limit) * .5f
                pitch = minOf(slot, (available - 2 * capsuleHalf) / others)
                return
            }
        }
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        place(layout = true)
    }

    private fun boundary(index: Int, selection: PlanTab): Float {
        val available = width - paddingLeft - paddingRight
        if (index == 0) return 0f
        if (index == tabs.size) return available.toFloat()
        if (fixedSlots) {
            val left = anchor(index - 1) + tabs[index - 1].measuredWidth * .5f
            val right = anchor(index) - tabs[index].measuredWidth * .5f
            return (left + right) * .5f
        }
        return if (index <= selection.ordinal) index * pitch else available - (tabs.size - index) * pitch
    }

    // Work from the logical start edge, mirroring the completed geometry once.
    private fun physical(x: Float) =
        if (layoutDirection == LAYOUT_DIRECTION_RTL) width - paddingRight - x else paddingLeft + x

    private fun anchor(index: Int) =
        (width - paddingLeft - paddingRight) * .5f + (index - tabs.lastIndex * .5f) * pitch

    private fun blend(a: Float, b: Float, t: Float = progress) = a + (b - a) * t

    private fun iconCenter(i: Int, selection: PlanTab): Float {
        if (i == selection.ordinal) return anchor(i) - tabs[i].caption.measuredWidth * .5f
        return if (fixedSlots) anchor(i) else (boundary(i, selection) + boundary(i + 1, selection)) * .5f
    }

    // How far can the icons move before this word would meet its neighbour
    // (or the end of the dock)? Only narrow layouts need to limit their travel.
    private fun captionTravel(owner: PlanTab, other: PlanTab): Float {
        val i = owner.ordinal
        val icon = tabs[i].glyph.measuredWidth
        val word = tabs[i].caption.measuredWidth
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
        capsuleCenter = blend(anchor(from.ordinal), anchor(to.ordinal))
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
        if (layout || !fixedSlots && (settling || from == to)) layoutTabs(travel)
        for (i in tabs.indices) {
            val tab = tabs[i]
            val emphasis = when (i) {
                to.ordinal -> if (from == to) 1f else progress
                from.ordinal -> 1f - progress
                else -> 0f
            }
            val icon = tab.glyph
            val label = tab.caption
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
            // Include the gap in the full word width. Fade as soon as either
            // edge of the moving capsule approaches the group.
            val start = x - icon.width * .5f
            val end = start + icon.width + label.width
            val clearance = minOf(start - (capsuleCenter - capsuleHalf), capsuleCenter + capsuleHalf - end)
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
