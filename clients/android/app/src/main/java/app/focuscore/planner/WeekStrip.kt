package app.focuscore.planner

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import android.view.*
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

/** Keep the date together, giving the action its own line only if even the
 * date without its weekday would be split beside it. */
internal fun Surfaces.selectedDateRow(day: LocalDate, currentYear: Int, clear: () -> Unit): LinearLayout {
    val weekday = day.format(DateTimeFormatter.ofPattern("EEE,"))
    val date = day.format(DateTimeFormatter.ofPattern(if (day.year == currentYear) "MMM d" else "MMM d, uuuu"))
    val stamp = PairedCaption(this, ink, Design.sectionTitle).apply {
        bind(weekday, " ", date)
        contentDescription = "$weekday $date"
        if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
    }
    val action = textButton("All upcoming", action = clear).apply { pad(4, 0) }
    return object : LinearLayout(this) {
        init {
            gravity = Gravity.CENTER_VERTICAL
            isBaselineAligned = false
            add(stamp, 1f)
            add(action)
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val free = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
            action.measure(free, free)
            val stack = MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED &&
                action.measuredWidth + stamp.paint.measureText(date) > MeasureSpec.getSize(widthMeasureSpec)
            if (stack != (orientation == VERTICAL)) {
                orientation = if (stack) VERTICAL else HORIZONTAL
                (stamp.layoutParams as LayoutParams).apply {
                    width = if (stack) -1 else 0
                    weight = if (stack) 0f else 1f
                }
                (action.layoutParams as LayoutParams).gravity = if (stack) Gravity.END else Gravity.CENTER_VERTICAL
            }
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
}

/** One fixed weekday header and a window onto six weeks, anchored on the chosen week. */
internal class WeekStrip(
    private val host: Agenda,
    private val date: LocalDate,
    private val busy: Set<String>,
    open: Boolean,
    private val onExpand: (Boolean) -> Unit,
    private val selected: LocalDate?,
    private val browse: (LocalDate) -> Unit,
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
    private val enlarged = host.resources.configuration.fontScale > 1.3f
    private val dayDiameter = host.dp(Design.dayCircle + if (enlarged) 4 else 0)
    private val markerSpace = if (enlarged) host.dp(6) else 0
    val travel = rowHeight * 5
    private val viewport = FrameLayout(host)
    private val grid = host.column()
    private var neighbour: LinearLayout? = null
    private var returnDate: LocalDate? = null
    private var paging: ValueAnimator? = null
    private var pageFraction = 0f
    private val marker = Paint(Paint.ANTI_ALIAS_FLAG)
    private val listAction: TextView = with(host) {
        textButton("Show dates as a list", action = ::showDateList).apply {
            leading(R.drawable.date_list, accent)
            if (Build.VERSION.SDK_INT >= 29) breakStrategy = android.graphics.text.LineBreaker.BREAK_STRATEGY_BALANCED
            visibility = GONE
        }
    }
    private lateinit var selection: Day
    private var animation: ValueAnimator? = null
    var expanded = open
        private set
    var progress = if (open) 1f else 0f
        private set

    init {
        orientation = VERTICAL
        val short = DateTimeFormatter.ofPattern(if (enlarged) "EEEEE" else "EEE")
        val names = host.row()
        for (n in 0L..6L) {
            val name = host.label(first.plusDays(n).format(short), Design.weekday, calendarMuted)
            name.gravity = Gravity.CENTER
            name.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            name.maxLines = 1
            name.setAutoSizeTextTypeUniformWithConfiguration(9, Design.weekday, 1, android.util.TypedValue.COMPLEX_UNIT_SP)
            names.addView(name, LayoutParams(0, maxOf(host.dp(Design.weekdayHeight), host.sp(16)), 1f))
        }
        addView(names)
        // Most visits only need seven buttons. Add the other weeks on the first pull.
        grid.addView(week(weekStart))
        viewport.addView(grid, FrameLayout.LayoutParams(-1, rowHeight * 6))
        addView(viewport, LayoutParams(-1, rowHeight))
        addView(listAction, LayoutParams(-2, -2).apply { gravity = Gravity.CENTER_HORIZONTAL })
        if (open) reveal(1f)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Seven overlapping TouchDelegates would make boundary taps ambiguous.
        // Offer the same dates as full-width rows when each cell gets less than 48dp.
        listAction.visibility = if (MeasureSpec.getSize(widthMeasureSpec) < 7 * rowHeight) VISIBLE else GONE
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun showDateList() {
        val sheet = ActionSheet(host, Design.chooseDate)
        // The page stack restores the original keyboard and TalkBack focus.
        // A touch opener may have had no keyboard focus before a key dismissal.
        val closed = sheet.onClosed
        sheet.onClosed = {
            closed()
            if (listAction.isShown && !isInTouchMode && !listAction.isFocused) listAction.requestFocus()
        }
        val start = if (expanded) first else weekStart
        repeat(if (expanded) 42 else 7) { index ->
            val day = start.plusDays(index.toLong())
            val name = day.format(full)
            val details = listOfNotNull("Today".takeIf { day == today },
                "Has open tasks".takeIf { day.toString() in busy })
            val option = sheet.option((listOf(name) + details).joinToString(" · "), day) { choose(day) }
            if (day == selected) with(host) {
                option.isSelected = true
                option.background = shape(Design.focusField(dark), Design.fieldRadius)
                option.setTextColor(accent)
                option.leading(R.drawable.check, accent)
                option.pad(10, 10)
                option.buttonFocus(accent, Design.fieldRadius)
            }
        }
        sheet.show()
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
        private val selectedDay = day == selected
        private val inMonth = day.month == page.month

        init {
            text = day.dayOfMonth.toString()
            typeface = host.regular
            gravity = Gravity.CENTER
            includeFontPadding = false
            // Keep the canvas in cell coordinates. Single-line TextView enables
            // horizontal scrolling, which also shifts custom drawing offscreen.
            maxLines = 1
            // Reserve the same space for every two-digit date, including days
            // without a ring. The dot has its own space below enlarged circles.
            setPadding(0, 0, 0, markerSpace)
            textSize = Design.dayNumber.toFloat()
            setTextColor(when {
                selectedDay -> Color.WHITE
                current -> host.accent
                !inMonth -> calendarMuted
                else -> host.ink
            })
            isSelected = selectedDay && page == date
            isSoundEffectsEnabled = false
            if (day == date && page == date) selection = this
            isFocusable = true
            defaultFocusHighlightEnabled = false
            setOnFocusChangeListener { view, focused ->
                view.foreground = if (focused) host.focusOutline(host.accent, Design.dayRadius) else null
            }
            contentDescription = day.format(full)
            if (Build.VERSION.SDK_INT >= 30 && marked) stateDescription = "Has open tasks"
            accessibilityDelegate = host.buttonRole
            setOnClickListener { choose(day) }
        }

        private fun diameter(w: Int) = min(dayDiameter, (w - host.dp(4)).coerceAtLeast(0))

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val size = min(host.sp(Design.dayNumber).toFloat(), diameter(MeasureSpec.getSize(widthMeasureSpec)) * .58f)
            if (size > 0 && textSize != size) setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, size)
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }

        override fun onDraw(canvas: Canvas) {
            val x = width / 2f
            val y = (height - markerSpace) / 2f
            val radius = diameter(width) / 2f
            if (selectedDay) {
                marker.color = host.actionFill
                canvas.drawCircle(x, y, radius, marker)
            } else if (current) {
                marker.style = Paint.Style.STROKE
                marker.strokeWidth = host.dp(1).toFloat()
                marker.color = host.accent
                canvas.drawCircle(x, y, radius - marker.strokeWidth / 2, marker)
                marker.style = Paint.Style.FILL
            }
            super.onDraw(canvas)
            if (marked && !selectedDay) {
                marker.color = if (current || inMonth) host.accent else calendarMuted
                val dotY = if (enlarged) height - host.dp(4).toFloat() else y + host.dp(13)
                canvas.drawCircle(x, dotY, host.dp(Design.dayDot) / 2f, marker)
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
        if (!expanded) return date.plusWeeks(step)
        val target = date.plusMonths(step)
        // Return to the original week after a short month clamps the 29th–31st.
        val home = selected ?: today.plusDays(1)
        return if (target.year == home.year && target.month == home.month) home else target
    }

    private fun stopPaging() {
        paging?.removeAllListeners()
        paging?.cancel()
        paging = null
    }

    fun catchPage(): Float {
        stopPaging()
        return grid.translationX
    }

    private fun placePage(fraction: Float) {
        pageFraction = fraction
        grid.translationX = width * fraction
        neighbour?.translationX = grid.translationX + if (fraction < 0) width else -width
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        if (neighbour != null) placePage(pageFraction)
    }

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean =
        neighbour != null || super.onInterceptTouchEvent(event)

    private fun attachNeighbour(view: LinearLayout, forward: Boolean) {
        view.tag = forward
        view.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        view.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
        viewport.addView(view, -1, rowHeight * view.childCount)
        neighbour = view
    }

    // Only the date cells follow the finger. Keep weekday names and the agenda fixed.
    fun dragPage(dx: Float, forward: Boolean) {
        stopPaging()
        if (dx == 0f || width == 0) return discardNeighbour()
        if (neighbour?.tag != forward) {
            discardNeighbour()
            val target = destination(forward)
            val start = if (expanded) target.withDayOfMonth(1).with(weekday, 1L) else target.with(weekday, 1L)
            attachNeighbour(host.column().apply {
                repeat(if (expanded) 6 else 1) { addView(week(start.plusWeeks(it.toLong()), target)) }
            }, forward)
        }
        placePage((dx / width).coerceIn(-1f, 1f))
    }

    private fun discardNeighbour() {
        pageFraction = 0f
        returnDate = null
        grid.translationX = 0f
        neighbour?.let { viewport.removeView(it) }
        neighbour = null
    }

    // Selection rebuilds the strip synchronously. Carry the outgoing cells into
    // the new viewport so a second gesture can immediately reverse this one.
    fun arriveFrom(previous: WeekStrip, forward: Boolean, dx: Float) {
        if (previous.width == 0 || !ValueAnimator.areAnimatorsEnabled()) return
        val side = if (dx < 0f) 1f else -1f
        previous.viewport.removeView(previous.grid)
        attachNeighbour(previous.grid, !forward)
        returnDate = previous.date
        placePage(side + (dx / previous.width).coerceIn(-1f, 1f))
        clearDrag()
    }

    fun clearDrag() {
        stopPaging()
        if (pageFraction == 0f || !ValueAnimator.areAnimatorsEnabled()) return discardNeighbour()
        val glide = ValueAnimator.ofFloat(pageFraction, 0f).apply {
            duration = (260 * abs(pageFraction)).toLong().coerceIn(100, 260)
            interpolator = DecelerateInterpolator()
            addUpdateListener { placePage(it.animatedValue as Float) }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animator: Animator) {
                    paging = null
                    discardNeighbour()
                }
            })
        }
        paging = glide
        glide.start()
    }

    fun page(forward: Boolean) {
        // Reversing an in-flight month change must also restore dates like Jan 31.
        val original = returnDate?.takeIf { neighbour?.tag == forward }
        browse(original ?: destination(forward))
    }

    override fun onDetachedFromWindow() {
        interrupt()
        stopPaging()
        discardNeighbour()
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
    private var startOffset = 0f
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
            startOffset = 0f
            startX = event.x
            startY = event.y
            candidate = strip?.takeIf { it.isShown && it.height > 0 }
            candidate?.let {
                it.getDrawingRect(bounds)
                offsetDescendantRectToMyCoords(it, bounds)
                bounds.offset(0, -scrollY)
                if (bounds.contains(startX.toInt(), startY.toInt())) startOffset = it.catchPage()
            }
        }
        val calendar = candidate ?: return super.dispatchTouchEvent(event)
        val dx = event.x - startX
        val dy = event.y - startY
        if (strip !== calendar) {
            candidate = null
            return dragging || super.dispatchTouchEvent(event)
        }
        val end = action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL ||
            action == MotionEvent.ACTION_POINTER_DOWN
        if (!dragging && action == MotionEvent.ACTION_MOVE && maxOf(abs(dx), abs(dy)) > slop) {
            horizontal = abs(dx) > abs(dy)
            val canStart = when {
                horizontal -> bounds.contains(startX.toInt(), startY.toInt())
                scrollY != 0 -> false
                dy > 0 -> calendar.progress < 1f
                // If the month doesn't fit, let the list scroll to its last row.
                // The heading and Back still collapse the month.
                else -> calendar.progress > 0f && bounds.bottom <= height - getChildAt(0).paddingBottom
            }
            if (!canStart) {
                if (startOffset != 0f) calendar.clearDrag()
                candidate = null
                return super.dispatchTouchEvent(event)
            }
            dragging = true
            val cancel = MotionEvent.obtain(event)
            cancel.action = MotionEvent.ACTION_CANCEL
            super.dispatchTouchEvent(cancel)
            cancel.recycle()
            if (!horizontal) {
                if (startOffset != 0f) calendar.clearDrag()
                calendar.interrupt()
            }
            startProgress = calendar.progress
        }
        if (!dragging) {
            if (end) {
                if (startOffset != 0f) calendar.clearDrag()
                candidate = null
            }
            return super.dispatchTouchEvent(event)
        }
        val displacement = startOffset + dx
        val forward = (displacement < 0) != (layoutDirection == LAYOUT_DIRECTION_RTL)
        if (action == MotionEvent.ACTION_MOVE && ValueAnimator.areAnimatorsEnabled()) {
            if (horizontal) calendar.dragPage(displacement, forward)
            else calendar.reveal(startProgress + dy / calendar.travel)
        }
        if (end) {
            candidate = null
            val commit = action == MotionEvent.ACTION_UP
            if (horizontal) {
                if (commit && displacement * dx > 0 && abs(displacement) > calendar.width * .16f) {
                    calendar.page(forward)
                    val next = strip
                    if (next != null && next !== calendar) next.arriveFrom(calendar, forward, displacement)
                    else calendar.clearDrag()
                } else calendar.clearDrag()
            } else {
                val open = if (calendar.expanded) dy > -calendar.travel * .25f else dy > calendar.travel * .25f
                calendar.settle(if (commit) open else calendar.expanded)
            }
        }
        return true
    }
}
