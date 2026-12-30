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
    /**
     * The same 0..1 fraction that places the pages and dock. The endpoints stay
     * in their original order through commit (toward 1) or cancellation (toward
     * 0), even for a direct jump across tabs. Idle, including initial display,
     * reset and reduced motion, is always (active, active, 1f) after selection.
     * Install before the first show; there is no callback before a tab exists.
     */
    var transition: (from: PlanTab, to: PlanTab, progress: Float) -> Unit = { _, _, _ -> }

    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private val fling = host.dp(500)
    private var active: PlanTab? = null
    private var target: PlanTab? = null
    private var progress = 0f
    private var animation: ValueAnimator? = null
    private val direction get() = if (layoutDirection == LAYOUT_DIRECTION_RTL) -1 else 1
    private var x = 0f
    private var y = 0f
    private var dragging = false
    private var velocity: VelocityTracker? = null

    private fun ViewGroup.previewOnly(enabled: Boolean) {
        importantForAccessibility = if (enabled) IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            else IMPORTANT_FOR_ACCESSIBILITY_AUTO
        descendantFocusability = if (enabled) FOCUS_BLOCK_DESCENDANTS else FOCUS_BEFORE_DESCENDANTS
        if (enabled && hasFocus()) clearFocus()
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
            it.previewOnly(false)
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
        idle()
    }

    private fun idle() {
        val tab = active ?: return
        dock.transition(tab, tab, 1f)
        transition(tab, tab, 1f)
    }

    /** Taps and completed swipes use the same motion, starting at the current offset. */
    fun show(tab: PlanTab, page: ViewGroup, animate: Boolean) {
        val previous = active
        if (tab == previous) {
            if (target == null && animation == null) idle()
            return
        }
        resetTouch()
        val old = getChildAt(0) as? ViewGroup
        if (previous == null || old == null || !animate || !isLaidOut || width == 0 ||
            !ValueAnimator.areAnimatorsEnabled()) {
            clearPreview()
            if (old != null) removeView(old)
            active = tab
            addView(page, LayoutParams(-1, -1))
            idle()
            return
        }

        // Promote the attached preview in place. A tap back to the outgoing
        // page during a settle reverses the same motion without a position jump.
        val start = if (page === getChildAt(1)) {
            stopAnimation()
            page.previewOnly(false)
            bringChildToFront(old)
            if (target == tab) progress else 1f - progress
        } else {
            clearPreview()
            addView(page, 0, LayoutParams(-1, -1))
            0f
        }
        old.previewOnly(true)
        target = null
        active = tab
        settle(previous, tab, start, 1f)
    }

    fun dragTo(tab: PlanTab, fraction: Float) {
        val current = active ?: return
        if (current == tab) return
        if (width == 0 || !ValueAnimator.areAnimatorsEnabled()) {
            if (childCount > 1) {
                clearPreview()
                idle()
            }
            return
        }
        if (target != tab || animation != null) {
            clearPreview()
            target = tab
            addView(preview(tab).apply { previewOnly(true) }, LayoutParams(-1, -1))
        }
        place(current, tab, fraction.coerceIn(0f, 1f))
    }

    fun cancelDrag() {
        val tab = target ?: return
        settle(checkNotNull(active), tab, progress, 0f)
    }

    private fun place(from: PlanTab, to: PlanTab, fraction: Float) {
        progress = fraction
        val distance = if (to < from) -direction * width else direction * width
        val outgoing = if (active == from) 0 else 1
        val offset = -distance * fraction
        getChildAt(outgoing).translationX = offset
        getChildAt(1 - outgoing).translationX = offset + distance
        dock.transition(from, to, fraction)
        transition(from, to, fraction)
    }

    private fun settle(from: PlanTab, to: PlanTab, start: Float, end: Float) {
        stopAnimation()
        if (start == end || !ValueAnimator.areAnimatorsEnabled()) return reset()
        val glide = ValueAnimator.ofFloat(start, end).apply {
            duration = (280 * abs(end - start)).toLong().coerceIn(100, 280)
            interpolator = PathInterpolator(.2f, 0f, 0f, 1f)
            addUpdateListener { place(from, to, it.animatedValue as Float) }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animator: Animator) {
                    this@TabPager.animation = null
                    clearPreview()
                    idle()
                }
            })
        }
        animation = glide
        place(from, to, start)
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
        // Cancellation coordinates may be unrelated to the last visible drag.
        if (end && action != MotionEvent.ACTION_UP) {
            resetTouch()
            cancelDrag()
            return true
        }
        val step = if (dx * direction < 0) 1 else -1
        val next = PlanTab.entries.getOrNull(checkNotNull(active).ordinal + step)
        val passed = (abs(dx) - slop).coerceAtLeast(0f)
        if (next != null) dragTo(next, (passed / width.coerceAtLeast(1)).coerceAtMost(1f))
        else if (target != null) {
            clearPreview()
            idle()
        }
        if (action == MotionEvent.ACTION_UP) {
            tracker.computeCurrentVelocity(1000)
            val speed = tracker.xVelocity * -step * direction
            val commit = speed > -fling &&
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
