package app.focuscore.planner

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import kotlin.math.abs

/** Page zero is always the selected tab. Its neighbour shares the viewport
 * during a transition, without receiving focus or accessibility events. */
@SuppressLint("ViewConstructor")
internal class TabPager(
    host: Agenda,
    private val dock: PlanDock,
    private val canDrag: (Float, Float) -> Boolean,
    private val preview: (PlanTab) -> ViewGroup,
    private val select: (PlanTab) -> Unit,
) : FrameLayout(host) {
    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private val fling = host.dp(500)
    private var active: PlanTab? = null
    private var target: PlanTab? = null
    private var animation: ValueAnimator? = null
    private val direction get() = if (layoutDirection == LAYOUT_DIRECTION_RTL) -1 else 1
    private var x = 0f
    private var y = 0f
    private var dragging = false
    private var velocity: VelocityTracker? = null

    private fun attachPreview(page: ViewGroup) {
        page.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        page.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
        addView(page, LayoutParams(-1, -1))
    }

    private fun stopAnimation() {
        animation?.removeAllListeners()
        animation?.cancel()
        animation = null
    }

    private fun clearPreview() {
        stopAnimation()
        (getChildAt(1) as? ViewGroup)?.let {
            removeView(it)
            it.translationX = 0f
            it.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_AUTO
            it.descendantFocusability = FOCUS_BEFORE_DESCENDANTS
        }
        target = null
        getChildAt(0)?.translationX = 0f
    }

    private fun resetTouch() {
        velocity?.recycle()
        velocity = null
        dragging = false
    }

    fun reset() {
        resetTouch()
        clearPreview()
        dock.preview(null, 0f)
    }

    /** Taps and completed swipes use the same motion, starting at the current offset. */
    fun show(tab: PlanTab, page: ViewGroup, animate: Boolean) {
        if (tab == active) return
        val old = getChildAt(0) as? ViewGroup
        val previous = active
        val distance = if (previous != null && tab < previous) -direction else direction
        val offset = if (target == tab) page.translationX else width * distance.toFloat()
        clearPreview()
        resetTouch()
        active = tab
        if (old != null) removeView(old)
        addView(page, LayoutParams(-1, -1))
        if (old != null && animate && isLaidOut && width > 0 && ValueAnimator.areAnimatorsEnabled()) {
            attachPreview(old)
            settle(offset, distance, returning = false)
        }
    }

    fun dragTo(tab: PlanTab, fraction: Float) {
        val current = active ?: return
        if (current == tab || width == 0 || !ValueAnimator.areAnimatorsEnabled()) return
        if (target != tab || animation != null) {
            clearPreview()
            target = tab
            attachPreview(preview(tab))
        }
        val side = if (tab < current) -direction else direction
        val offset = -side * width * fraction
        getChildAt(0).translationX = offset
        getChildAt(1).translationX = offset + side * width
        dock.preview(tab, fraction)
    }

    fun cancelDrag() {
        val tab = target ?: return
        val side = if (tab < checkNotNull(active)) -direction else direction
        settle(getChildAt(0).translationX, side, returning = true)
    }

    private fun settle(offset: Float, side: Int, returning: Boolean) {
        stopAnimation()
        fun place(value: Float) {
            getChildAt(0).translationX = value
            getChildAt(1).translationX = value + (if (returning) side else -side) * width
            if (returning) dock.preview(target, abs(value) / width.coerceAtLeast(1))
        }
        if (offset == 0f || !ValueAnimator.areAnimatorsEnabled()) return reset()
        place(offset)
        val glide = ValueAnimator.ofFloat(offset, 0f).apply {
            duration = (280 * abs(offset) / width.coerceAtLeast(1)).toLong().coerceIn(100, 280)
            interpolator = PathInterpolator(.2f, 0f, 0f, 1f)
            addUpdateListener { place(it.animatedValue as Float) }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animator: Animator) {
                    this@TabPager.animation = null
                    clearPreview()
                }
            })
        }
        animation = glide
        glide.start()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val action = event.actionMasked
        if (action == MotionEvent.ACTION_DOWN) {
            if (animation != null) reset()
            resetTouch()
            x = event.x
            y = event.y
            if (active != null && width > 0 && dock.isShown && canDrag(x, y)) velocity = VelocityTracker.obtain()
            val handled = super.dispatchTouchEvent(event)
            velocity?.addMovement(event)
            return handled || velocity != null
        }
        val tracker = velocity ?: return super.dispatchTouchEvent(event)
        tracker.addMovement(event)
        val dx = event.x - x
        val dy = event.y - y
        if (!dragging && action == MotionEvent.ACTION_MOVE && maxOf(abs(dx), abs(dy)) > slop) {
            if (abs(dx) < abs(dy) * 1.35f) {
                resetTouch()
                return super.dispatchTouchEvent(event)
            }
            dragging = true
            val cancel = MotionEvent.obtain(event)
            cancel.action = MotionEvent.ACTION_CANCEL
            super.dispatchTouchEvent(cancel)
            cancel.recycle()
        }
        val end = action == MotionEvent.ACTION_CANCEL || action == MotionEvent.ACTION_UP ||
            action == MotionEvent.ACTION_POINTER_DOWN
        if (!dragging) {
            if (end) resetTouch()
            return super.dispatchTouchEvent(event)
        }
        val step = if (dx * direction < 0) 1 else -1
        val next = PlanTab.entries.getOrNull(checkNotNull(active).ordinal + step)
        val passed = (abs(dx) - slop).coerceAtLeast(0f)
        if (next != null) dragTo(next, (passed / width.coerceAtLeast(1)).coerceAtMost(1f))
        else if (target != null) {
            clearPreview()
            dock.preview(null, 0f)
        }
        if (end) {
            tracker.computeCurrentVelocity(1000)
            val speed = tracker.xVelocity * -step * direction
            val commit = action == MotionEvent.ACTION_UP && speed > -fling &&
                (passed > width * .28f || (passed > slop && speed > fling))
            resetTouch()
            if (commit && next != null) select(next) else cancelDrag()
        }
        return true
    }

    override fun onDetachedFromWindow() {
        reset()
        super.onDetachedFromWindow()
    }
}
