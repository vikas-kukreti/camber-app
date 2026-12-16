package app.focuscore.planner

import android.animation.ValueAnimator
import android.view.View
import android.view.animation.DecelerateInterpolator
import kotlin.math.abs

/** One position for entry, interactive Back and the remaining travel after release. */
internal class Slide(
    private val view: View,
    private val vertical: Boolean = false,
    private val shade: (Float) -> Unit = {},
) {
    private var position = 0f
    private var animation: ValueAnimator? = null
    var closing = false
        private set

    private fun place(value: Float) {
        position = value
        val parent = view.parent as? View
        if (vertical) view.translationY = value * ((parent?.height ?: view.bottom) - view.top)
        else view.translationX = value * (parent?.width ?: view.width)
        shade(1f - abs(value))
    }

    fun drag(value: Float, fromRight: Boolean) {
        if (closing) return
        animation?.cancel()
        place(if (vertical || !fromRight) value else -value)
    }

    fun enter() {
        if (closing) return
        if (!ValueAnimator.areAnimatorsEnabled()) return place(0f)
        place(1f)
        restore()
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
        if (view.height == 0 || position == target || !ValueAnimator.areAnimatorsEnabled()) {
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
