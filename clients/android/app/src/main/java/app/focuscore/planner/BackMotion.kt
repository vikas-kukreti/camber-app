package app.focuscore.planner

import android.animation.ValueAnimator
import android.annotation.TargetApi
import android.window.BackEvent
import android.window.OnBackAnimationCallback

/** Keep navigation and any side effects out of the reversible part of a swipe. */
@TargetApi(34)
internal class BackMotion(
    private val activeSlide: () -> Slide,
    private val preview: () -> Unit = {},
    private val clearPreview: () -> Unit = {},
    private val openMonth: () -> WeekStrip? = { null },
    private val commit: () -> Unit,
) : OnBackAnimationCallback {
    private val slide get() = activeSlide()
    private var folding: WeekStrip? = null
    private var start = 0f

    override fun onBackStarted(backEvent: BackEvent) {
        if (slide.closing) return
        folding = null
        if (!ValueAnimator.areAnimatorsEnabled()) return
        folding = openMonth()
        folding?.let {
            it.interrupt()
            start = it.progress
            return
        }
        preview()
        start = slide.interrupt()
    }

    override fun onBackProgressed(backEvent: BackEvent) {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        val progress = backEvent.progress.coerceIn(0f, 1f)
        folding?.let {
            it.reveal(start * (1 - progress))
            return
        }
        slide.drag(start + (1f - start) * progress * .5f, backEvent.swipeEdge == BackEvent.EDGE_RIGHT)
    }

    override fun onBackCancelled() {
        folding?.let {
            folding = null
            if (it === openMonth()) it.settle(true)
            return
        }
        slide.restore(clearPreview)
    }

    override fun onBackInvoked() {
        if (slide.closing) return
        // The destination owns the rest of the motion, starting at the current offset.
        folding = null
        commit()
    }

    fun reset() {
        folding = null
        slide.reset()
        clearPreview()
    }
}
