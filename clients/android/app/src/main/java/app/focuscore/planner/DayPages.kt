package app.focuscore.planner

import android.animation.ValueAnimator
import android.view.Gravity
import android.view.MotionEvent
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView

/** Only the day rows move. The scroll view, calendar and timer stay in their own coordinates. */
internal class DayPages(private val scroll: ScrollView, private var current: LinearLayout) :
    FrameLayout(scroll.context) {
    private var other: LinearLayout? = null
    private var direction = 1
    private var progress = 0f
    private var returningFrom = 0
    private var animation: ValueAnimator? = null

    init {
        addView(current, -1, -2)
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        // A long neighbouring list must not push the empty illustration below the viewport.
        val available = scroll.measuredHeight - top - (parent as LinearLayout).paddingBottom
        for (i in 0 until childCount) {
            val page = getChildAt(i) as LinearLayout
            if (page.gravity and Gravity.VERTICAL_GRAVITY_MASK == Gravity.CENTER_VERTICAL && page.height < available)
                page.offsetTopAndBottom((available - page.height) / 2)
        }
    }

    private fun attach(page: LinearLayout, forward: Boolean) {
        other = page
        page.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        page.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
        direction = if (forward != (layoutDirection == LAYOUT_DIRECTION_RTL)) 1 else -1
    }

    fun preview(page: LinearLayout, forward: Boolean) {
        reset()
        addView(page, -1, -2)
        attach(page, forward)
        // Preview the top of Today even when the selected list is scrolled far down.
        page.translationY = scroll.scrollY.toFloat()
        seek(0f)
    }

    fun seek(progress: Float) {
        val neighbour = other ?: return
        this.progress = progress
        val distance = direction * (width + (parent as LinearLayout).paddingLeft)
        current.translationX = -distance * progress
        neighbour.translationX = current.translationX + distance
    }

    fun show(page: LinearLayout, forward: Boolean) {
        val offset = direction * progress
        reset()
        val previous = current
        current = page
        addView(page, -1, -2)
        attach(previous, !forward)
        returningFrom = scroll.scrollY
        settle((1f + offset * direction).coerceAtMost(1f))
    }

    fun cancelPreview() = settle(progress)

    private fun settle(start: Float) {
        if (width == 0 || start <= 0f || !ValueAnimator.areAnimatorsEnabled()) return reset()
        seek(start)
        animation = ValueAnimator.ofFloat(start, 0f).apply {
            duration = (Design.arrivalMs * start).toLong()
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                seek(it.animatedValue as Float)
                if (returningFrom > 0) {
                    // Bring a scrolled-off header back without shifting the rows on either page.
                    val y = (minOf(returningFrom, top) * (1f - it.animatedFraction)).toInt()
                    scroll.scrollTo(0, y)
                    current.translationY = y.toFloat()
                    other?.translationY = (y - returningFrom).toFloat()
                }
                if (it.animatedFraction == 1f) reset()
            }
            start()
        }
    }

    override fun onInterceptTouchEvent(event: MotionEvent) = other != null

    fun reset() {
        animation?.cancel()
        animation = null
        if (returningFrom > 0) scroll.scrollTo(0, 0)
        returningFrom = 0
        progress = 0f
        other?.let { removeView(it) }
        other = null
        current.translationX = 0f
        current.translationY = 0f
    }

    override fun onDetachedFromWindow() {
        reset()
        super.onDetachedFromWindow()
    }
}
