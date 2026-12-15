package app.focuscore.planner

import android.animation.ValueAnimator
import android.annotation.TargetApi
import android.view.View
import android.window.BackEvent
import android.window.OnBackAnimationCallback

/** Keep navigation and any side effects out of the reversible part of a swipe. */
@TargetApi(34)
internal class BackMotion(
    private val surface: View,
    private val bottomSheet: Boolean = false,
    private val preview: () -> Unit = {},
    private val clearPreview: () -> Unit = {},
    private val openMonth: () -> WeekStrip? = { null },
    private val commit: () -> Unit,
) : OnBackAnimationCallback {
    private var folding: WeekStrip? = null
    private var start = 0f

    override fun onBackStarted(backEvent: BackEvent) {
        reset()
        if (!ValueAnimator.areAnimatorsEnabled()) return
        folding = openMonth()
        folding?.let {
            it.interrupt()
            start = it.progress
        } ?: preview()
    }

    override fun onBackProgressed(backEvent: BackEvent) {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        val progress = backEvent.progress.coerceIn(0f, 1f)
        folding?.let {
            it.reveal(start * (1 - progress))
            return
        }
        if (bottomSheet) {
            surface.translationY = surface.height * .35f * progress
        } else {
            val direction = if (backEvent.swipeEdge == BackEvent.EDGE_LEFT) 1 else -1
            surface.translationX = direction * surface.width * .32f * progress
        }
        surface.scaleX = 1f - .08f * progress
        surface.scaleY = surface.scaleX
    }

    override fun onBackCancelled() {
        folding?.let {
            folding = null
            if (it === openMonth()) it.settle(true)
            return
        }
        if (!ValueAnimator.areAnimatorsEnabled()) return reset()
        surface.animate().translationX(0f).translationY(0f).scaleX(1f).scaleY(1f)
            .setDuration(Design.arrivalMs.toLong()).withEndAction { clearPreview() }.start()
    }

    override fun onBackInvoked() {
        reset()
        commit()
    }

    fun reset() {
        folding = null
        surface.animate().cancel()
        surface.translationX = 0f
        surface.translationY = 0f
        surface.scaleX = 1f
        surface.scaleY = 1f
        clearPreview()
    }
}
