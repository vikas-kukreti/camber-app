package app.focuscore.planner

import android.animation.ValueAnimator
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import android.view.*
import android.view.accessibility.AccessibilityNodeInfo
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.WeekFields
import java.util.Locale
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

/** One fixed weekday header and a window onto six weeks, anchored on the chosen week. */
internal class WeekStrip(
    private val host: Agenda,
    private val date: LocalDate,
    private val busy: Set<String>,
    open: Boolean,
    private val onExpand: (Boolean) -> Unit,
    private val choose: (LocalDate) -> Unit,
) : LinearLayout(host) {
    private val weekday = WeekFields.of(Locale.getDefault()).dayOfWeek()
    private val first = date.withDayOfMonth(1).with(weekday, 1L)
    private val weekStart = date.with(weekday, 1L)
    private val anchor = (date.toEpochDay() - first.toEpochDay()).toInt() / 7
    private val today = LocalDate.now()
    private val calendarMuted = Design.calendarMuted(host.dark)
    private val full = DateTimeFormatter.ofPattern("EEEE, MMMM d, uuuu")
    private val rowHeight = host.dp(Design.mobileTarget)
    val travel = rowHeight * 5
    private val viewport = FrameLayout(host)
    private val grid = host.column()
    private var neighbour: LinearLayout? = null
    private val marker = Paint(Paint.ANTI_ALIAS_FLAG)
    private lateinit var selection: Day
    private var animation: ValueAnimator? = null
    var expanded = open
        private set
    var progress = if (open) 1f else 0f
        private set

    init {
        orientation = VERTICAL
        val short = DateTimeFormatter.ofPattern("EEE")
        val names = host.row()
        for (n in 0L..6L) {
            val name = host.label(first.plusDays(n).format(short), Design.weekday, calendarMuted)
            name.gravity = Gravity.CENTER
            name.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            name.maxLines = 1
            name.setAutoSizeTextTypeUniformWithConfiguration(9, Design.weekday, 1, android.util.TypedValue.COMPLEX_UNIT_DIP)
            names.addView(name, LayoutParams(0, host.dp(Design.weekdayHeight), 1f))
        }
        addView(names)
        // Most visits only need seven buttons. Add the other weeks on the first pull.
        grid.addView(week(weekStart))
        viewport.addView(grid, FrameLayout.LayoutParams(-1, rowHeight * 6))
        addView(viewport, LayoutParams(-1, rowHeight))
        if (open) reveal(1f)
    }

    private fun week(start: LocalDate, page: LocalDate = date) = host.row().apply {
        layoutParams = LayoutParams(-1, rowHeight)
        for (column in 0L..6L) {
            addView(Day(start.plusDays(column), page), LayoutParams(0, -1, 1f))
        }
    }

    private inner class Day(day: LocalDate, page: LocalDate) : TextView(host) {
        private val current = day == today
        private val marked = day.toString() in busy
        private val selectedDay = day == date && page == date
        private val inMonth = day.month == page.month

        init {
            text = day.dayOfMonth.toString()
            typeface = host.regular
            gravity = Gravity.CENTER
            includeFontPadding = false
            // Keep the canvas in cell coordinates. Single-line TextView enables
            // horizontal scrolling, which also shifts custom drawing offscreen.
            maxLines = 1
            setAutoSizeTextTypeUniformWithConfiguration(12, Design.dayNumber, 1, android.util.TypedValue.COMPLEX_UNIT_SP)
            setTextColor(when {
                selectedDay -> Color.WHITE
                current -> host.paper
                !inMonth -> calendarMuted
                else -> host.ink
            })
            isSelected = selectedDay
            isSoundEffectsEnabled = false
            if (selectedDay) selection = this
            isFocusable = true
            defaultFocusHighlightEnabled = false
            setOnFocusChangeListener { view, focused ->
                view.foreground = if (focused) host.focusOutline(host.accent, Design.dayRadius) else null
            }
            contentDescription = day.format(full)
            if (Build.VERSION.SDK_INT >= 30 && marked) stateDescription = "Has open tasks"
            accessibilityDelegate = host.buttonRole
            setOnClickListener { if (selectedDay) settle(!expanded) else choose(day) }
        }

        override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
            super.onInitializeAccessibilityNodeInfo(info)
            if (selectedDay) info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                AccessibilityNodeInfo.ACTION_CLICK, if (expanded) Design.showWeek else Design.showMonth
            ))
        }

        override fun onDraw(canvas: Canvas) {
            val x = width / 2f
            val y = height / 2f
            val radius = min(host.dp(Design.dayCircle) / 2f, x - 1)
            if (selectedDay || current) {
                marker.color = if (selectedDay) host.actionFill else host.accent
                canvas.drawCircle(x, y, radius, marker)
                if (current && !selectedDay) {
                    marker.style = Paint.Style.STROKE
                    marker.strokeWidth = host.dp(1).toFloat()
                    marker.color = host.accent
                    canvas.drawCircle(x, y, radius - marker.strokeWidth / 2, marker)
                    marker.style = Paint.Style.FILL
                }
            }
            super.onDraw(canvas)
            if (marked && !selectedDay) {
                marker.color = if (current) host.paper else if (inMonth) host.accent else calendarMuted
                canvas.drawCircle(x, y + host.dp(13), host.dp(Design.dayDot) / 2f, marker)
            }
        }
    }

    fun focusSelection() = selection.requestFocus()

    fun reveal(value: Float) {
        progress = value.coerceIn(0f, 1f)
        if (progress > 0 && grid.childCount == 1) {
            for (i in 0..5) if (i != anchor) grid.addView(week(first.plusWeeks(i.toLong())), i)
        }
        val extra = (travel * progress).roundToInt()
        grid.translationY = if (grid.childCount == 1) 0f else (extra - travel) * anchor / 5f
        if (viewport.layoutParams.height != rowHeight + extra) {
            viewport.layoutParams.height = rowHeight + extra
            viewport.requestLayout()
        }
        // Offscreen days must not receive keyboard or accessibility focus.
        if (grid.childCount > 1) for (i in 0..5) {
            grid.getChildAt(i).visibility = if (extra == 0 && i != anchor) INVISIBLE else VISIBLE
        }
    }

    fun interrupt() = animation?.cancel()

    fun settle(open: Boolean) {
        interrupt()
        if (!open && grid.hasFocus()) focusSelection()
        expanded = open
        onExpand(open)
        val end = if (open) 1f else 0f
        if (!ValueAnimator.areAnimatorsEnabled() || progress == end) return reveal(end)
        animation = ValueAnimator.ofFloat(progress, end).apply {
            duration = Design.arrivalMs.toLong()
            interpolator = DecelerateInterpolator()
            addUpdateListener { reveal(it.animatedValue as Float) }
            start()
        }
    }

    private fun destination(forward: Boolean): LocalDate {
        val step = if (forward) 1L else -1L
        if (expanded) return date.plusMonths(step)
        val start = weekStart.plusWeeks(step)
        return if (today.with(weekday, 1L) == start) today else start
    }

    // Only the date cells follow the finger. Keep weekday names and the agenda fixed.
    fun dragPage(dx: Float, forward: Boolean) {
        if (dx == 0f) return clearDrag()
        if (neighbour?.tag != forward) {
            clearDrag()
            val target = destination(forward)
            val start = if (expanded) target.withDayOfMonth(1).with(weekday, 1L) else target.with(weekday, 1L)
            neighbour = host.column().apply {
                tag = forward
                importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                descendantFocusability = FOCUS_BLOCK_DESCENDANTS
                repeat(if (expanded) 6 else 1) { addView(week(start.plusWeeks(it.toLong()), target)) }
                viewport.addView(this, -1, -2)
            }
        }
        grid.translationX = dx.coerceIn(-width.toFloat(), width.toFloat())
        neighbour?.translationX = grid.translationX + if (dx < 0) width else -width
    }

    fun clearDrag() {
        grid.translationX = 0f
        neighbour?.let { viewport.removeView(it) }
        neighbour = null
    }

    fun page(forward: Boolean) = choose(destination(forward))

    override fun onDetachedFromWindow() {
        interrupt()
        super.onDetachedFromWindow()
    }
}

/** A pull can start on the strip or in the agenda, but never steals an in-progress scroll. */
internal class CalendarScroll(host: Agenda) : ScrollView(host) {
    var strip: WeekStrip? = null
    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private val bounds = Rect()
    private var candidate: WeekStrip? = null
    private var startX = 0f
    private var startY = 0f
    private var startProgress = 0f
    private var horizontal = false
    private var dragging = false

    // A keyboard focus change or search reveal must clear both overlays.
    override fun computeScrollDeltaToGetChildRectOnScreen(rect: Rect): Int {
        val content = getChildAt(0) ?: return 0
        val top = scrollY + content.paddingTop
        val bottom = scrollY + height - content.paddingBottom
        return when {
            rect.top < top -> rect.top - top
            rect.bottom > bottom -> minOf(rect.top - top, rect.bottom - bottom)
            else -> 0
        }.coerceIn(-scrollY, (content.height - height).coerceAtLeast(0) - scrollY)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val action = event.actionMasked
        if (action == MotionEvent.ACTION_DOWN) {
            dragging = false
            startX = event.x
            startY = event.y
            candidate = strip?.takeIf { it.isShown }
            candidate?.let {
                it.getDrawingRect(bounds)
                offsetDescendantRectToMyCoords(it, bounds)
                bounds.offset(0, -scrollY)
            }
        }
        val calendar = candidate ?: return super.dispatchTouchEvent(event)
        val dx = event.x - startX
        val dy = event.y - startY
        val forward = (dx < 0) != (layoutDirection == LAYOUT_DIRECTION_RTL)
        if (!dragging && action == MotionEvent.ACTION_MOVE && maxOf(abs(dx), abs(dy)) > slop) {
            horizontal = abs(dx) > abs(dy)
            val canStart = when {
                horizontal -> bounds.contains(startX.toInt(), startY.toInt())
                scrollY != 0 -> false
                dy > 0 -> calendar.progress < 1f
                // If the month doesn't fit, let the list scroll to its last row.
                // The selected date and Back still collapse the month.
                else -> calendar.progress > 0f && bounds.bottom <= height - getChildAt(0).paddingBottom
            }
            if (!canStart) {
                candidate = null
                return super.dispatchTouchEvent(event)
            }
            dragging = true
            val cancel = MotionEvent.obtain(event)
            cancel.action = MotionEvent.ACTION_CANCEL
            super.dispatchTouchEvent(cancel)
            cancel.recycle()
            if (!horizontal) calendar.interrupt()
            startProgress = calendar.progress
        }
        if (!dragging) return super.dispatchTouchEvent(event)
        when (action) {
            MotionEvent.ACTION_MOVE -> if (ValueAnimator.areAnimatorsEnabled()) {
                if (horizontal) calendar.dragPage(dx, forward)
                else calendar.reveal(startProgress + dy / calendar.travel)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                candidate = null
                val commit = action == MotionEvent.ACTION_UP && strip === calendar
                if (horizontal) {
                    calendar.clearDrag()
                    if (commit && abs(dx) > calendar.width * .16f) calendar.page(forward)
                } else {
                    val open = if (calendar.expanded) dy > -calendar.travel * .25f else dy > calendar.travel * .25f
                    if (strip === calendar) calendar.settle(if (commit) open else calendar.expanded)
                }
            }
        }
        return true
    }
}
