package app.focuscore.planner

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import kotlin.math.abs

/** Keep the backdrop fixed behind the system bars while only the rounded surface moves. */
internal fun ViewGroup.sheetMotion(
    host: Agenda, panel: View, anchor: (() -> Int)? = null, progress: ((Float) -> Unit)? = null,
): Slide {
    val dim = 87
    val scrim = ColorDrawable(Color.BLACK).apply { alpha = dim }
    background = scrim
    val radius = host.dp(Design.bannerRadius).toFloat()
    panel.background = host.shape(host.card, 0).apply {
        cornerRadii = floatArrayOf(radius, radius, radius, radius, 0f, 0f, 0f, 0f)
    }
    panel.clipToOutline = true
    return Slide(panel, vertical = true, anchor = anchor) { visible ->
        scrim.alpha = (dim * visible).toInt()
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
    var closing = false
        private set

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
        place(if (vertical || !fromRight) value else -value)
    }

    fun interrupt(): Float {
        animation?.cancel()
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
        if ((view.height == 0 && anchor == null) || position == target || !ValueAnimator.areAnimatorsEnabled()) {
            place(target)
            return end()
        }
        animation = ValueAnimator.ofFloat(position, target).apply {
            duration = (Design.arrivalMs * abs(position - target)).toLong().coerceAtLeast(90)
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                place(it.animatedValue as Float)
                if (it.animatedFraction == 1f) {
                    animation = null
                    end()
                }
            }
            start()
        }
    }

    fun reset() {
        animation?.cancel()
        animation = null
        closing = false
        place(0f)
    }
}

/** Intercept only a downward pull that started at the top of the scrollable content. */
internal open class PullFrame(context: Context) : FrameLayout(context) {
    var pull: (() -> Slide?)? = null
    var released: (Boolean) -> Unit = {}
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private var x = 0f
    private var y = 0f
    private var tracking = false
    private var slide: Slide? = null
    private var start = 0f

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                tracking = pull != null
                // Measure in screen coordinates throughout the gesture.
                x = event.rawX
                y = event.rawY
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
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> if (ValueAnimator.areAnimatorsEnabled())
                motion.drag((start + distance / height).coerceIn(0f, 1f), false)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                slide = null
                released(event.actionMasked == MotionEvent.ACTION_UP && distance > minOf(height / 5f, slop * 12f))
            }
        }
        return true
    }
}
