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
    private fun layer() = ImageView(context).also {
        addView(it, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    private val desk = layer()
    private val head = layer()
    private val book = layer()
    private val accent = layer()
    private var current: Trail? = null

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        applyTrail(Trail.at())
    }

    fun applyTrail(trail: Trail) {
        if (trail == current) return
        current = trail
        // Change layers in place so a sunrise or sunset never replays the animation.
        val art = when (trail) {
            Trail.Blossom -> if (dark) intArrayOf(
                R.drawable.trail_blossom_pip_desk_dark, R.drawable.trail_blossom_pip_plan_dark,
                R.drawable.trail_blossom_pip_open_dark, R.drawable.trail_blossom_pip_rays_dark,
                R.drawable.trail_blossom_pip_done_dark, R.drawable.trail_blossom_pip_closed_dark, R.drawable.trail_blossom_pip_check_dark,
            ) else intArrayOf(
                R.drawable.trail_blossom_pip_desk, R.drawable.trail_blossom_pip_plan,
                R.drawable.trail_blossom_pip_open, R.drawable.trail_blossom_pip_rays,
                R.drawable.trail_blossom_pip_done, R.drawable.trail_blossom_pip_closed, R.drawable.trail_blossom_pip_check,
            )
            Trail.Summit -> if (dark) intArrayOf(
                R.drawable.trail_summit_pip_desk_dark, R.drawable.trail_summit_pip_plan_dark,
                R.drawable.trail_summit_pip_open_dark, R.drawable.trail_summit_pip_rays_dark,
                R.drawable.trail_summit_pip_done_dark, R.drawable.trail_summit_pip_closed_dark, R.drawable.trail_summit_pip_check_dark,
            ) else intArrayOf(
                R.drawable.trail_summit_pip_desk, R.drawable.trail_summit_pip_plan,
                R.drawable.trail_summit_pip_open, R.drawable.trail_summit_pip_rays,
                R.drawable.trail_summit_pip_done, R.drawable.trail_summit_pip_closed, R.drawable.trail_summit_pip_check,
            )
            Trail.Aurora -> if (dark) intArrayOf(
                R.drawable.trail_aurora_pip_desk_dark, R.drawable.trail_aurora_pip_plan_dark,
                R.drawable.trail_aurora_pip_open_dark, R.drawable.trail_aurora_pip_rays_dark,
                R.drawable.trail_aurora_pip_done_dark, R.drawable.trail_aurora_pip_closed_dark, R.drawable.trail_aurora_pip_check_dark,
            ) else intArrayOf(
                R.drawable.trail_aurora_pip_desk, R.drawable.trail_aurora_pip_plan,
                R.drawable.trail_aurora_pip_open, R.drawable.trail_aurora_pip_rays,
                R.drawable.trail_aurora_pip_done, R.drawable.trail_aurora_pip_closed, R.drawable.trail_aurora_pip_check,
            )
        }
        desk.setImageResource(art[0])
        head.setImageResource(art[if (finished) 4 else 1])
        book.setImageResource(art[if (finished) 5 else 2])
        accent.setImageResource(art[if (finished) 6 else 3])
    }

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
