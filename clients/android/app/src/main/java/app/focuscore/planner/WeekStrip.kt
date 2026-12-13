package app.focuscore.planner

import android.animation.ValueAnimator
import android.content.Context
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.widget.LinearLayout
import kotlin.math.abs

/** Let the day buttons handle taps and the planner handle vertical scrolling. */
class WeekStrip(context: Context, private val jump: (Long) -> Unit) : LinearLayout(context) {
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private var startX = 0f
    private var startY = 0f

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                startX = event.x
                startY = event.y
            }
            MotionEvent.ACTION_MOVE -> {
                val distance = abs(event.x - startX)
                if (distance > slop && distance > abs(event.y - startY) * 2) {
                    parent.requestDisallowInterceptTouchEvent(true)
                    return true
                }
            }
        }
        return false
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        val dx = event.x - startX
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE ->
                if (ValueAnimator.areAnimatorsEnabled()) scrollTo((-dx * .25f).toInt(), 0)
            MotionEvent.ACTION_UP,
            MotionEvent.ACTION_CANCEL -> {
                scrollTo(0, 0)
                if (event.actionMasked == MotionEvent.ACTION_UP && abs(dx) > width * .16f) {
                    val forward = (dx < 0) != (layoutDirection == LAYOUT_DIRECTION_RTL)
                    jump(if (forward) 1 else -1)
                }
            }
        }
        return true
    }
}
