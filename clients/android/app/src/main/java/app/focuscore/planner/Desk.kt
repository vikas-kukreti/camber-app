package app.focuscore.planner

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.view.View
import android.view.animation.OvershootInterpolator
import android.widget.FrameLayout
import android.widget.ImageView

/** All four layers share the SVG's 480 by 144 coordinates. */
internal class Desk(host: Agenda, private val finished: Boolean) : FrameLayout(host) {
    private val limit = host.dp(480)
    private val dark = host.dark
    private val motion = mutableListOf<ObjectAnimator>()
    private fun layer(light: Int, night: Int) = ImageView(context).also {
        it.setImageResource(if (dark) night else light)
        addView(it, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        layer(R.drawable.companion_desk, R.drawable.companion_desk_dark)
    }
    private val head = if (finished) layer(R.drawable.companion_done, R.drawable.companion_done_dark)
        else layer(R.drawable.companion_plan, R.drawable.companion_plan_dark)
    private val book = if (finished) layer(R.drawable.companion_closed, R.drawable.companion_closed_dark)
        else layer(R.drawable.companion_open, R.drawable.companion_open_dark)
    private val accent = if (finished) layer(R.drawable.companion_check, R.drawable.companion_check_dark)
        else layer(R.drawable.companion_rays, R.drawable.companion_rays_dark)

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = resolveSize(limit, widthMeasureSpec)
        super.onMeasure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(w * 3 / 10, MeasureSpec.EXACTLY))
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        head.pivotX = w * .5f
        head.pivotY = h * .63f
        book.pivotX = w * .5f
        book.pivotY = h * .86f
        accent.pivotX = w * (if (finished) 323f else 150f) / 480f
        accent.pivotY = h * (if (finished) 45f else 65f) / 144f
        if (oldw != 0 || !ValueAnimator.areAnimatorsEnabled()) return

        // Read across the pages, or give a quick nod as the book closes.
        val turns = if (finished) floatArrayOf(6f, -3f, 1f, 0f) else floatArrayOf(-10f, 0f, 0f, -8f, 0f)
        motion += ObjectAnimator.ofFloat(head, View.ROTATION, *turns).apply {
            duration = if (finished) 940L else 2600L
        }
        motion += ObjectAnimator.ofFloat(book, View.SCALE_Y, if (finished) 1.42f else .8f, 1f).apply {
            duration = 430
        }
        for (axis in listOf(View.SCALE_X, View.SCALE_Y)) {
            motion += ObjectAnimator.ofFloat(accent, axis, 0f, 1f).apply {
                startDelay = if (finished) 350L else 150L
                duration = 480
                interpolator = OvershootInterpolator(1.25f)
            }
        }
        accent.scaleX = 0f
        accent.scaleY = 0f
        motion.forEach { it.start() }
    }

    override fun onDetachedFromWindow() {
        motion.forEach { it.end() }
        motion.clear()
        super.onDetachedFromWindow()
    }
}
