package app.focuscore.planner

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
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
    private val wash = if (face == null) null else Paint(Paint.ANTI_ALIAS_FLAG)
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
            interpolator = android.view.animation.LinearInterpolator()
            addUpdateListener {
                reveal = it.animatedFraction
                invalidate()
            }
            start()
        }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        val radius = w / 2f - Design.dialInset * density
        if (radius <= 0) return
        wash?.shader = RadialGradient(
            w / 2f, h / 2f, radius,
            intArrayOf(pen.color and 0xffffff, pen.color and 0xffffff, pen.color or 0xff000000.toInt()),
            floatArrayOf(0f, .58f, 1f), Shader.TileMode.CLAMP,
        )
    }

    override fun onDetachedFromWindow() {
        pulse?.cancel()
        pulse = null
        reveal = 1f
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        val inset = if (face == null) stroke / 2 else Design.dialInset * density
        wash?.let {
            it.alpha = 16
            canvas.drawCircle(width / 2f, height / 2f, width / 2f - inset, it)
        }
        pen.alpha = if (face == null) 52 else 40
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
        // The marks settle in two short waves from noon. Only the real deadline moves the hand.
        val stride = if (width >= 270 * density) 1 else 5
        canvas.save()
        for (i in 0 until 60 step stride) {
            val quarter = i % 15 == 0
            val hour = i % 5 == 0
            val t = (reveal * 2 - minOf(i, 60 - i) / 30f).coerceIn(0f, 1f)
            val edge = inset + (12f + 6f * (1 - t) * (1 - t)) * density
            val length = if (quarter) 7f else if (hour) 5f else 2f
            val intensity = if (quarter) 165 else if (hour) 110 else 65
            pen.strokeWidth = (if (hour) 2f else 1.5f) * density
            pen.alpha = (intensity * t * if (i < fraction * 60) 1f else .42f).toInt()
            canvas.drawLine(center, edge, center, edge + length * density, pen)
            canvas.rotate(6f * stride, center, center)
        }
        canvas.restore()
        if (fraction == 0f) return
        val angle = fraction * 2 * PI
        val x = center + radius * sin(angle).toFloat()
        val y = center - radius * cos(angle).toFloat()
        mark.color = paper
        canvas.drawCircle(x, y, 11f * density, mark)
        mark.color = pen.color
        mark.alpha = 255
        canvas.drawCircle(x, y, (6f + reveal * 2) * density, mark)
        mark.color = paper
        canvas.drawCircle(x, y, 3f * density, mark)
    }
}
