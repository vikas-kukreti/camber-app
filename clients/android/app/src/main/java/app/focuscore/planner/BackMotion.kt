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
    private val commit: () -> Unit,
) : OnBackAnimationCallback {
    override fun onBackStarted(backEvent: BackEvent) {
        reset()
        if (ValueAnimator.areAnimatorsEnabled()) preview()
    }

    override fun onBackProgressed(backEvent: BackEvent) {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        val progress = backEvent.progress.coerceIn(0f, 1f)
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
        if (!ValueAnimator.areAnimatorsEnabled()) return reset()
        surface.animate().translationX(0f).translationY(0f).scaleX(1f).scaleY(1f)
            .setDuration(Design.arrivalMs.toLong()).withEndAction { clearPreview() }.start()
    }

    override fun onBackInvoked() {
        reset()
        commit()
    }

    fun reset() {
        surface.animate().cancel()
        surface.translationX = 0f
        surface.translationY = 0f
        surface.scaleX = 1f
        surface.scaleY = 1f
        clearPreview()
    }
}
