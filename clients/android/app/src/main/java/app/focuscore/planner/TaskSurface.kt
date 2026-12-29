package app.focuscore.planner

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.view.View

/** One surface per run of ordinary tasks, with dividers aligned to the title. */
internal class TaskSurface(host: Agenda, first: Boolean, last: Boolean) : GradientDrawable() {
    private val divider = Paint().apply { color = host.stroke }
    private val inset = host.dp(Design.mobileTarget + 8)
    private val trailing = host.dp(14)
    private val rtl = host.resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL
    private val divided = !first

    init {
        val radius = host.dp(Design.bannerRadius).toFloat()
        val top = if (first) radius else 0f
        val bottom = if (last) radius else 0f
        cornerRadii = floatArrayOf(top, top, top, top, bottom, bottom, bottom, bottom)
        setColor(host.card)
    }

    override fun draw(canvas: Canvas) {
        super.draw(canvas)
        if (divided) {
            val start = if (rtl) trailing else inset
            val end = if (rtl) inset else trailing
            canvas.drawRect(start.toFloat(), 0f, (bounds.width() - end).toFloat(), 1f, divider)
        }
    }
}

/** A small analogue preview of the actual start action. No moving clock before focus begins. */
internal class StartDial(private val tint: Int, private val minutes: Int) : Drawable() {
    private val pen = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
    private val graduations = FloatArray(60 * 4).also { lines ->
        for (tick in 0 until 60) {
            val angle = Math.PI * tick / 30
            val dx = kotlin.math.sin(angle).toFloat()
            val dy = -kotlin.math.cos(angle).toFloat()
            val inner = if (tick % 5 == 0) 29f else 31f
            lines[tick * 4] = dx * inner
            lines[tick * 4 + 1] = dy * inner
            lines[tick * 4 + 2] = dx * 33
            lines[tick * 4 + 3] = dy * 33
        }
    }
    private var opacity = 255

    override fun draw(canvas: Canvas) {
        val checkpoint = canvas.save()
        canvas.translate(bounds.exactCenterX(), bounds.exactCenterY())
        val scale = minOf(bounds.width(), bounds.height()) / 72f
        canvas.scale(scale, scale)
        pen.color = tint
        pen.alpha = opacity
        pen.style = Paint.Style.FILL
        canvas.drawCircle(0f, 0f, 23f, pen)
        pen.style = Paint.Style.STROKE
        pen.strokeWidth = 1.3f
        pen.alpha = opacity / 4
        canvas.drawLines(graduations, pen)
        if (minutes > 0) {
            pen.alpha = opacity
            canvas.drawLines(graduations, 0, minOf(minutes, 60) * 4, pen)
            pen.strokeWidth = 1.8f
            canvas.drawArc(-26.5f, -26.5f, 26.5f, 26.5f, -90f, minOf(minutes, 60) * 6f, false, pen)
        }
        canvas.restoreToCount(checkpoint)
    }

    override fun setAlpha(alpha: Int) { opacity = alpha; invalidateSelf() }
    override fun setColorFilter(filter: ColorFilter?) { pen.colorFilter = filter; invalidateSelf() }
    @Deprecated("Deprecated in Android")
    override fun getOpacity() = PixelFormat.TRANSLUCENT
}

internal fun Agenda.featuredSurface() = GradientDrawable(
    if (resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL)
        GradientDrawable.Orientation.TR_BL else GradientDrawable.Orientation.TL_BR,
    intArrayOf(Design.focusField(dark), if (dark) Color.rgb(25, 52, 88) else Color.rgb(216, 232, 255)),
).apply { cornerRadius = dp(Design.bannerRadius).toFloat() }
