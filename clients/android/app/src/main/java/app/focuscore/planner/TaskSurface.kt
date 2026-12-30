package app.focuscore.planner

import android.graphics.drawable.GradientDrawable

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

internal fun Agenda.featuredSurface() = shape(Design.featuredField(dark), Design.bannerRadius)
