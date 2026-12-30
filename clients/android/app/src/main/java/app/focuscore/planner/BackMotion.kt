package app.focuscore.planner

import android.animation.ValueAnimator
import android.annotation.TargetApi
import android.window.BackEvent
import android.window.OnBackAnimationCallback

/** Keep navigation and any side effects out of the reversible part of a swipe. */
@TargetApi(34)
internal class BackMotion(
    private val activeSlide: () -> Slide?,
    private val tabs: () -> TabPager?,
    private val preview: () -> Unit = {},
    private val clearPreview: () -> Unit = {},
    private val openCalendar: () -> WeekStrip? = { null },
    private val commit: () -> Unit,
) : OnBackAnimationCallback {
    private val slide get() = activeSlide()
    private var folding: WeekStrip? = null
    private var start = 0f

    override fun onBackStarted(backEvent: BackEvent) {
        if (slide?.closing == true) return
        folding = null
        if (!ValueAnimator.areAnimatorsEnabled()) return
        folding = openCalendar()
        folding?.let {
            it.interrupt()
            it.stopFold()
            start = if (it.expanded) it.progress else it.alpha
            return
        }
        val pane = slide ?: return
        preview()
        start = pane.interrupt()
    }

    override fun onBackProgressed(backEvent: BackEvent) {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        val progress = backEvent.progress.coerceIn(0f, 1f)
        folding?.let {
            if (it.expanded) it.reveal(start * (1 - progress))
            else it.fold(start * (1 - progress))
            return
        }
        tabs()?.let {
            it.dragTo(PlanTab.Day, progress)
            return
        }
        slide?.let {
            val range = if (it.timerMotion) 1f else .5f
            it.drag(start + (1f - start) * progress * range, backEvent.swipeEdge == BackEvent.EDGE_RIGHT)
        }
    }

    override fun onBackCancelled() {
        folding?.let {
            folding = null
            if (it === openCalendar()) {
                if (it.expanded) it.settle(true) else it.settleFold(true)
            }
            return
        }
        tabs()?.cancelDrag()
        slide?.restore(clearPreview)
    }

    override fun onBackInvoked() {
        if (slide?.closing == true) return
        // The destination owns the rest of the motion, starting at the current offset.
        folding = null
        commit()
    }

    fun reset() {
        folding?.fold(1f)
        folding = null
        slide?.reset()
        clearPreview()
    }
}
