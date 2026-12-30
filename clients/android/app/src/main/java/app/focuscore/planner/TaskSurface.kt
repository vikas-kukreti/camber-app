package app.focuscore.planner

import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.View

/** The gap between rows exposes the canvas, including along the inside corners. */
internal class TaskSurface(host: Agenda, first: Boolean, last: Boolean) : GradientDrawable() {
    init {
        val outer = host.dp(Design.rowOuter).toFloat()
        val inner = host.dp(Design.rowInner).toFloat()
        val top = if (first) outer else inner
        val bottom = if (last) outer else inner
        cornerRadii = floatArrayOf(top, top, top, top, bottom, bottom, bottom, bottom)
        setColor(Design.taskField(host.dark))
    }
}

internal fun Agenda.taskRowHeight(details: Boolean) = dp(if (details) 66 else 58)

internal fun Agenda.featuredSurface() = GradientDrawable(
    if (resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL)
        GradientDrawable.Orientation.TR_BL else GradientDrawable.Orientation.TL_BR,
    intArrayOf(Design.focusField(dark), if (dark) Color.rgb(25, 52, 88) else Color.rgb(216, 232, 255)),
).apply { cornerRadius = dp(Design.bannerRadius).toFloat() }
