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

/** Child zero is always the selected tab. Only it can receive focus or accessibility events. */
@SuppressLint("ViewConstructor")
internal class TabPager(
    host: Agenda,
    private val dock: PlanDock,
    private val canDrag: (Float, Float) -> Boolean,
    private val preview: (PlanTab) -> ViewGroup,
    private val select: (PlanTab) -> Unit,
) : FrameLayout(host) {
    /**
     * The displayed pair and its 0..1 fraction, including direct jumps. Commit
     * continues toward 1, cancellation toward 0. An interruption can reverse
     * the pair or change it at a shared endpoint. Idle, including initial
     * display, reset and reduced motion, is (active, active, 1f) after selection.
     */
    var transition: (from: PlanTab, to: PlanTab, progress: Float) -> Unit = { _, _, _ -> }

    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private val fling = host.dp(500)
    private val pages = mutableMapOf<PlanTab, ViewGroup>()
    private var active: PlanTab? = null
    private var from = PlanTab.Day
    private var to = PlanTab.Day
    private var progress = 1f
    private var back: Route? = null
    private var animation: ValueAnimator? = null
    private val direction get() = if (layoutDirection == LAYOUT_DIRECTION_RTL) -1 else 1
    private var x = 0f
    private var y = 0f
    private var dragging = false
    private var caught = false
    private var anchor = PlanTab.Day
    private var neighbour: PlanTab? = null
    private var offset = 0f
    private var velocity: VelocityTracker? = null

    fun isProgressPage(page: ViewGroup) = pages[PlanTab.Progress] === page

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

    private fun page(tab: PlanTab): ViewGroup = pages.getOrPut(tab) {
        val view = preview(tab)
        view.previewOnly(true)
        addView(view, LayoutParams(-1, -1))
        view
    }

    private fun resetTouch() {
        velocity?.recycle()
        velocity = null
        dragging = false
        caught = false
    }

    fun reset() {
        resetTouch()
        stopAnimation()
        back = null
        val tab = active ?: return
        val entries = pages.entries.iterator()
        while (entries.hasNext()) {
            val (key, view) = entries.next()
            if (key == tab) continue
            removeView(view)
            view.translationX = 0f
            view.previewOnly(false)
            entries.remove()
        }
        getChildAt(0).translationX = 0f
        from = tab
        to = tab
        progress = 1f
        dock.transition(tab, tab, 1f)
        transition(tab, tab, 1f)
    }

    fun show(tab: PlanTab, page: ViewGroup, animate: Boolean) {
        val previous = active
        if (tab == previous) {
            if (childCount == 1) transition(tab, tab, 1f)
            return
        }
        resetTouch()
        stopAnimation()
        if (previous != null) pages.getValue(previous).previewOnly(true)
        active = tab
        if (pages.put(tab, page) == null) {
            addView(page, 0, LayoutParams(-1, -1))
        } else {
            // Promote the preview without detaching either scroll view.
            repeat(indexOfChild(page)) { bringChildToFront(getChildAt(0)) }
            page.previewOnly(false)
        }
        if (previous == null || !animate || !isLaidOut || width == 0) reset() else settle()
    }

    /** Predictive Back supplies absolute progress, including when it reverses. */
    fun dragTo(tab: PlanTab, fraction: Float) {
        if (active == null || active == tab || width == 0 || !ValueAnimator.areAnimatorsEnabled()) return
        if (back?.destination != tab) {
            stopAnimation()
            resetTouch()
            back = Route(tab)
        }
        back?.move(fraction.coerceIn(0f, 1f))
    }

    fun cancelDrag() {
        if (childCount > 1) settle()
    }

    private fun place(from: PlanTab, to: PlanTab, fraction: Float) {
        this.from = from
        this.to = to
        progress = fraction
        val distance = if (to < from) -direction * width else direction * width
        val outgoing = page(from)
        val incoming = page(to)
        // A third tap can select a page while two others are still visible.
        for (i in 0 until childCount) {
            val child = getChildAt(i)
            if (child !== outgoing && child !== incoming) child.translationX = width.toFloat()
        }
        outgoing.translationX = -distance * fraction
        incoming.translationX = outgoing.translationX + distance
        dock.transition(from, to, fraction, settling = animation != null)
        transition(from, to, fraction)
    }

    // Change pairs only when their shared page fills the viewport. A jump to
    // Day still travels directly there, without creating intermediate tabs.
    private inner class Route(val destination: PlanTab) {
        private val a = from
        private val b = to
        private val start = progress
        private val via = when {
            destination == a || destination == b -> destination
            destination < minOf(a, b) -> minOf(a, b)
            destination > maxOf(a, b) -> maxOf(a, b)
            start < .5f -> a
            else -> b
        }
        private val first = if (a == b) 0f else if (via == a) start else 1f - start
        val length = if (via == destination) first else first + 1f

        fun move(value: Float) {
            val travel = value * length
            if (via == destination || travel < first) {
                place(a, b, if (via == a) start - travel else start + travel)
            } else {
                place(via, destination, (travel - first).coerceIn(0f, 1f))
            }
        }
    }

    private fun settle() {
        stopAnimation()
        back = null
        val route = Route(checkNotNull(active))
        if (route.length == 0f || !ValueAnimator.areAnimatorsEnabled()) return reset()
        val glide = ValueAnimator.ofFloat(0f, 1f).apply {
            // One symmetric glide for the pages, heading and dock. A caught
            // gesture only needs the remaining fraction of a full transition.
            duration = (Design.tabMs * route.length).toLong().coerceIn(100, Design.tabMs.toLong())
            interpolator = PathInterpolator(.33f, 0f, .67f, 1f)
            addUpdateListener { route.move(it.animatedFraction) }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animator: Animator) {
                    this@TabPager.animation = null
                    reset()
                }
            })
        }
        animation = glide
        route.move(0f)
        glide.start()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val action = event.actionMasked
        if (action == MotionEvent.ACTION_DOWN) {
            resetTouch()
            x = event.x
            y = event.y
            if (active != null && width > 0 && dock.isShown && canDrag(x, y)) {
                velocity = VelocityTracker.obtain()
                velocity?.addMovement(event)
                caught = childCount > 1
                if (caught) {
                    stopAnimation()
                    back = null
                }
                anchor = when (active) {
                    from -> from
                    to -> to
                    else -> if (progress < .5f) from else to
                }
                neighbour = if (anchor == from) to else from
                offset = -page(anchor).translationX * direction
            }
            // A preview must never receive a tap intended to stop its motion.
            return childCount > 1 || super.dispatchTouchEvent(event) || velocity != null
        }
        val tracker = velocity ?: return childCount > 1 || super.dispatchTouchEvent(event)
        tracker.addMovement(event)
        val dx = event.x - x
        val dy = event.y - y
        val end = action == MotionEvent.ACTION_CANCEL || action == MotionEvent.ACTION_UP ||
            action == MotionEvent.ACTION_POINTER_DOWN
        if (!dragging && action == MotionEvent.ACTION_MOVE && maxOf(abs(dx), abs(dy)) > slop) {
            if (abs(dx) < abs(dy) * 1.35f) {
                if (caught) {
                    resetTouch()
                    settle()
                    return true
                }
                resetTouch()
                return super.dispatchTouchEvent(event)
            }
            dragging = true
            if (!caught) {
                val cancel = MotionEvent.obtain(event)
                cancel.action = MotionEvent.ACTION_CANCEL
                super.dispatchTouchEvent(cancel)
                cancel.recycle()
            }
        }
        if (!dragging) {
            val consume = caught
            if (end) {
                resetTouch()
                if (consume) settle()
            }
            return consume || super.dispatchTouchEvent(event)
        }
        if (end && action != MotionEvent.ACTION_UP) {
            resetTouch()
            cancelDrag()
            return true
        }
        val travel = (abs(dx) - slop).coerceAtLeast(0f)
        val delta = if (dx * direction < 0) travel else -travel
        val position = offset + delta
        val step = if (position > 0) 1 else -1
        val next = neighbour?.takeIf { it.compareTo(anchor) * step > 0 }
            ?: PlanTab.entries.getOrNull(anchor.ordinal + step)
        val passed = abs(position)
        if (ValueAnimator.areAnimatorsEnabled()) {
            if (next != null) place(anchor, next, (passed / width.coerceAtLeast(1)).coerceAtMost(1f))
            else if (from != to) place(anchor, if (anchor == from) to else from, 0f)
        }
        if (action == MotionEvent.ACTION_UP) {
            tracker.computeCurrentVelocity(1000)
            val speed = tracker.xVelocity * -step * direction
            // A resumed swipe toward the selected tab must not commit the
            // outgoing one just because much of it was still on screen.
            // A third tap may still be approaching the pair's shared page.
            // A short grab should resume that tap, not select the nearer preview.
            val distance = if (active == anchor) passed else minOf(passed, travel)
            val commit = position * delta > 0 && speed > -fling &&
                (distance > width * .28f || (distance > slop && speed > fling))
            resetTouch()
            if (commit && next != null && next != active) select(next) else cancelDrag()
        }
        return true
    }

    override fun onDetachedFromWindow() {
        reset()
        super.onDetachedFromWindow()
    }
}
