package app.focuscore.planner

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.widget.FrameLayout
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** A rounded arc around the label. Only redraw when the value changes. */
class ProgressRing(context: Context, color: Int, strokeDp: Int, private val face: Int? = null) : FrameLayout(context) {
    private val density = resources.displayMetrics.density
    private val stroke = density * strokeDp
    private val pen =
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            strokeWidth = stroke
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
    private val mark = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
    private var pulse: ValueAnimator? = null
    private var reveal = 1f
    var fraction = 0f
        set(value) {
            if (value == field) return
            field = value.coerceIn(0f, 1f)
            invalidate()
        }

    init {
        setWillNotDraw(false)
    }

    /** A single outward sweep on entry or phase change; never animate the deadline. */
    fun revealPhase() {
        if (face == null || !ValueAnimator.areAnimatorsEnabled()) return
        pulse?.cancel()
        pulse = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = Design.dialMs.toLong()
            interpolator = android.view.animation.DecelerateInterpolator()
            addUpdateListener {
                reveal = it.animatedFraction
                invalidate()
            }
            start()
        }
    }

    override fun onDetachedFromWindow() {
        pulse?.cancel()
        pulse = null
        reveal = 1f
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        val inset = if (face == null) stroke / 2 else Design.dialInset * density
        pen.alpha = 52
        pen.strokeWidth = stroke
        canvas.drawOval(inset, inset, width - inset, height - inset, pen)
        pen.alpha = 255
        if (fraction > 0f)
            canvas.drawArc(
                inset,
                inset,
                width - inset,
                height - inset,
                -90f,
                fraction * 360,
                false,
                pen,
            )
        val paper = face ?: return
        val center = width / 2f
        val radius = center - inset
        val edge = inset + (18f - 6f * reveal) * density
        pen.strokeWidth = 2f * density
        canvas.save()
        for (i in 0 until 12) {
            val major = i % 3 == 0
            pen.alpha = ((if (major) 125 else 68) * reveal).toInt()
            canvas.drawLine(center, edge, center, edge + (if (major) 6 else 3) * density, pen)
            canvas.rotate(30f, center, center)
        }
        canvas.restore()
        if (fraction == 0f) return
        val angle = fraction * 2 * PI
        val x = center + radius * sin(angle).toFloat()
        val y = center - radius * cos(angle).toFloat()
        mark.color = paper
        canvas.drawCircle(x, y, 9f * density, mark)
        mark.color = pen.color
        mark.alpha = 255
        canvas.drawCircle(x, y, (4f + reveal * 2) * density, mark)
    }
}
