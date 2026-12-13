package app.focuscore.planner

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.widget.FrameLayout

/** A rounded arc around the label. Only redraw when the value changes. */
class ProgressRing(context: Context, color: Int, strokeDp: Int) : FrameLayout(context) {
    private val pen =
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            strokeWidth = strokeDp * resources.displayMetrics.density
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
    var fraction = 0f
        set(value) {
            if (value == field) return
            field = value.coerceIn(0f, 1f)
            invalidate()
        }

    init {
        setWillNotDraw(false)
    }

    override fun onDraw(canvas: Canvas) {
        val inset = pen.strokeWidth / 2
        pen.alpha = 52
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
    }
}
