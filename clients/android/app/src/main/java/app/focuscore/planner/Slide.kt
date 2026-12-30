package app.focuscore.planner

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.VelocityTracker
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import kotlin.math.abs
import kotlin.math.roundToInt

/** Keep the backdrop fixed behind the system bars while only the rounded surface moves. */
internal fun ViewGroup.sheetMotion(
    host: Agenda, panel: View, anchor: (() -> Int)? = null, timer: () -> Boolean = { false },
    progress: ((Float) -> Unit)? = null,
): Slide {
    val dim = 87
    val scrim = ColorDrawable(Color.argb(dim, 0, 0, 0))
    background = scrim
    val radius = host.dp(Design.bannerRadius).toFloat()
    panel.background = host.shape(host.card, 0).apply {
        cornerRadii = floatArrayOf(radius, radius, radius, radius, 0f, 0f, 0f, 0f)
    }
    panel.clipToOutline = true
    return Slide(panel, vertical = true, anchor = anchor) { visible ->
        scrim.color = if (timer()) {
            // Fade the mounted plan into its own canvas, beneath the moving
            // timer. Keep the first 15% clear and finish by 65% on either path.
            val alpha = (255 * ((visible - .15f) / .5f).coerceIn(0f, 1f)).roundToInt()
            (host.paper and 0xffffff) or (alpha shl 24)
        } else Color.argb((dim * visible).toInt(), 0, 0, 0)
        progress?.invoke(visible)
    }
}

/** One position for entry, interactive Back and the remaining travel after release. */
internal class Slide(
    private val view: View,
    private val vertical: Boolean = false,
    private val anchor: (() -> Int)? = null,
    private val shade: (Float) -> Unit = {},
) {
    private var position = 0f
    private var animation: ValueAnimator? = null
    var timerMotion = false
    var releaseVelocity = 0f
    val travel get() = (anchor?.invoke() ?: view.height).coerceAtLeast(1)
    val inFlight get() = animation != null
    var closing = false
        private set

    init {
        // On the first Back preview the plan can still be measuring the player.
        // Reapply the held position when the real anchor becomes available.
        if (view is TimerPanel) view.onPlayerLayout {
            if (timerMotion && position != 0f) place(position)
        }
    }

    private fun place(value: Float) {
        position = value
        val parent = view.parent as? View
        if (vertical) view.translationY = value * (anchor?.invoke() ?: ((parent?.height ?: view.bottom) - view.top))
        else view.translationX = value * (parent?.width ?: view.width)
        shade(1f - abs(value))
    }

    fun drag(value: Float, fromRight: Boolean) {
        if (closing) return
        animation?.cancel()
        animation = null
        place(if (vertical || !fromRight) value else -value)
    }

    fun interrupt(): Float {
        animation?.cancel()
        animation = null
        closing = false
        return abs(position)
    }

    fun enter(end: () -> Unit = {}) {
        if (closing) return
        place(1f)
        restore(end)
    }

    fun restore(end: () -> Unit = {}) {
        if (!closing) animate(0f, end)
    }

    fun exit(end: () -> Unit) {
        if (closing) return
        closing = true
        animate(if (position < 0f) -1f else 1f, end)
    }

    private fun animate(target: Float, end: () -> Unit) {
        animation?.cancel()
        animation = null
        val speed = releaseVelocity
        releaseVelocity = 0f
        if ((view.height == 0 && anchor == null) || position == target || !ValueAnimator.areAnimatorsEnabled()) {
            place(target)
            return end()
        }
        val glide = ValueAnimator.ofFloat(position, target).apply {
            val distance = abs(position - target)
            duration = if (timerMotion) ((175 + 165 * distance) / (1 + .1f * abs(speed).coerceAtMost(5f))).toLong()
                else (Design.arrivalMs * distance).toLong().coerceAtLeast(90)
            interpolator = if (timerMotion) {
                // Match release direction without carrying momentum through an endpoint.
                val slope = (speed * duration / 1000f / (target - position)).coerceIn(0f, 3f)
                android.view.animation.PathInterpolator(.22f, if (speed == 0f) .52f else slope * .22f, .32f, 1f)
            }
                else DecelerateInterpolator()
            addUpdateListener {
                place(it.animatedValue as Float)
                if (it.animatedFraction == 1f) {
                    animation = null
                    end()
                }
            }
        }
        animation = glide
        glide.start()
    }

    fun reset() {
        animation?.cancel()
        animation = null
        closing = false
        releaseVelocity = 0f
        place(0f)
    }
}

/** Intercept only a downward pull that started at the top of the scrollable content. */
internal open class PullFrame(context: Context) : FrameLayout(context) {
    var pull: (() -> Slide?)? = null
    var catchSlide: (() -> Slide?)? = null
    var released: (Boolean) -> Unit = {}
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private var x = 0f
    private var y = 0f
    private var tracking = false
    private var slide: Slide? = null
    private var start = 0f
    private var caught = false
    private var velocity: VelocityTracker? = null
    private val fling = resources.displayMetrics.density * 540

    fun cancelPull() {
        velocity?.recycle()
        velocity = null
        tracking = false
        caught = false
        slide = null
    }

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                cancelPull()
                tracking = pull != null
                // Measure in screen coordinates throughout the gesture.
                x = event.rawX
                y = event.rawY
                // A returning timer can be caught and dragged either way.
                catchSlide?.invoke()?.let {
                    tracking = false
                    slide = it
                    caught = true
                    start = it.interrupt()
                    velocity = VelocityTracker.obtain()
                    return true
                }
            }
            MotionEvent.ACTION_MOVE -> if (tracking) {
                val dx = abs(event.rawX - x)
                val dy = event.rawY - y
                if (maxOf(dx, abs(dy)) <= slop) return false
                tracking = false
                if (dy <= dx) return false
                val motion = pull?.invoke() ?: return false
                slide = motion
                start = motion.interrupt()
                y += slop
                if (motion.timerMotion) {
                    velocity = VelocityTracker.obtain().apply { addMovement(event) }
                    if (ValueAnimator.areAnimatorsEnabled())
                        motion.drag((start + (event.rawY - y) / motion.travel).coerceIn(0f, 1f), false)
                }
                return true
            }
            MotionEvent.ACTION_POINTER_DOWN -> tracking = false
        }
        return false
    }

    // Empty header space has no child touch target, so subsequent moves arrive here directly.
    @android.annotation.SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (tracking && event.actionMasked == MotionEvent.ACTION_MOVE) onInterceptTouchEvent(event)
        if (tracking && slide == null) return true
        val motion = slide ?: return super.onTouchEvent(event)
        val distance = event.rawY - y
        val travel = if (motion.timerMotion) motion.travel else height.coerceAtLeast(1)
        val progress = (start + distance / travel).coerceIn(0f, 1f)
        velocity?.addMovement(event)
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> if (ValueAnimator.areAnimatorsEnabled())
                motion.drag(progress, false)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                val commit = if (motion.timerMotion) {
                    velocity?.computeCurrentVelocity(1000)
                    val speed = velocity?.yVelocity ?: 0f
                    motion.releaseVelocity = speed / travel
                    speed > -fling && (progress > (if (caught) .5f else .23f) || distance > slop && speed > fling)
                } else distance > minOf(height / 5f, slop * 12f)
                cancelPull()
                released(event.actionMasked == MotionEvent.ACTION_UP && commit)
            }
        }
        return true
    }
}
