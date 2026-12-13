package app.focuscore.planner

import android.content.Context
import android.graphics.*
import android.widget.FrameLayout

/** Shares the decoded resource across cards. Recompute the crop only on layout. */
class Horizon(context: Context) : FrameLayout(context) {
    private val scene = context.getDrawable(R.drawable.horizon)!!.mutate()
    private val edge = Color.rgb(12, 74, 64)
    private val shade = Paint()

    init {
        setBackgroundColor(edge)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w == 0 || h == 0) return
        val width = h * scene.intrinsicWidth / scene.intrinsicHeight
        // Keep the sun to the right of the text, even in narrow split-screen windows.
        val right = w + maxOf(0, (width * .275f - w * .21f).toInt())
        scene.setBounds(right - width, 0, right, h)
        shade.shader =
            LinearGradient(
                0f,
                0f,
                w.toFloat(),
                0f,
                intArrayOf(edge, Color.argb(228, 12, 74, 64), Color.argb(0, 12, 74, 64)),
                floatArrayOf(0f, .48f, .86f),
                Shader.TileMode.CLAMP,
            )
    }

    override fun onDraw(canvas: Canvas) {
        scene.draw(canvas)
        canvas.drawPaint(shade)
    }
}
