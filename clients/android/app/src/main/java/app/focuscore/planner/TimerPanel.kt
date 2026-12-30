package app.focuscore.planner

import android.annotation.SuppressLint
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ImageView
import android.widget.TextView

/** Draw the two measured layouts in a common coordinate space while the card
 * is moving. Neither text layout nor the clock depends on the animation frame. */
@SuppressLint("ViewConstructor")
internal class TimerPanel(private val host: Agenda, private val player: TimerHandle) : LinearLayout(host) {
    init { orientation = VERTICAL }

    var opening = 1f
        private set
    private val a = Rect()
    private val b = Rect()
    private val tint = android.animation.ArgbEvaluator()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val parts = arrayOf("session-caption", "session-clock", "session-rail",
        TimerAction.Toggle, TimerAction.Finish, TimerAction.Options)
    private val details = mutableListOf<View>()

    fun place(progress: Float) {
        opening = progress
        val session = host.app.view?.optJSONObject("session")
        val color = if (progress == 1f || session == null) host.paper else
            tint.evaluate((progress * 1.6f).coerceAtMost(1f), host.phaseField(session), host.paper) as Int
        (background as? ColorDrawable)?.color = color
        invalidate()
    }

    private fun bounds(parent: ViewGroup, item: View, dest: Rect) {
        dest.set(0, 0, item.width, item.height)
        parent.offsetDescendantRectToMyCoords(item, dest)
        // Use the ink's centre for labels that are start-aligned inside a
        // wider slot. Include every line of a wrapped title.
        if (item is TextView) item.layout?.let { text ->
            if (text.lineCount == 0) return@let
            val x = dest.left + item.compoundPaddingLeft - item.scrollX
            dest.left = x + (0 until text.lineCount).minOf { text.getLineLeft(it) }.toInt()
            dest.right = x + (0 until text.lineCount).maxOf { text.getLineRight(it) }.toInt()
        }
    }

    private fun Canvas.part(view: View, x: Float, y: Float, sx: Float, sy: Float, opacity: Float) {
        if (opacity <= 0f || view.width == 0 || view.height == 0) return
        val save = save()
        translate(x, y)
        scale(sx, sy)
        if (opacity < 1f) saveLayerAlpha(0f, 0f, view.width.toFloat(), view.height.toFloat(), (255 * opacity).toInt())
        view.draw(this)
        restoreToCount(save)
    }

    private fun collectDetails(parent: ViewGroup) {
        for (i in 0 until parent.childCount) {
            val child = parent.getChildAt(i)
            if (child.tag == "session-detail" || child.tag == "session-header" || child.tag == "session-phase") details.add(child)
            else if (child is ViewGroup) collectDetails(child)
        }
    }

    /** Widen the button around a single icon, revealing its label once there
     * is room. Drawing two complete button faces produces overlapping glyphs. */
    private fun Canvas.button(source: View, target: LinearLayout, cx: Float, cy: Float, p: Float) {
        val icon = target.getChildAt(0) as ImageView
        val label = target.getChildAt(1) as TextView
        val startIcon = if (source is ViewGroup) source.getChildAt(0) else source
        val startLabel = (source as? ViewGroup)?.getChildAt(1)
        val width = source.width + p * (target.width - source.width)
        val height = source.height + p * (target.height - source.height)
        val primary = target.tag == TimerAction.Toggle
        val inset = host.dp(if (primary) 3 else 5) * (1f - p)
        val radius = (height * .5f - inset - host.dp(3) * p).coerceAtMost(host.dp(24).toFloat())
        val x = width / 2f - inset
        paint.color = if (primary) host.ink else host.secondary
        drawRoundRect(cx - x, cy - radius, cx + x, cy + radius, radius, radius, paint)
        val labelled = startLabel?.visibility == VISIBLE
        val show = if (labelled) 1f else ((width - host.dp(20)) / (target.width - host.dp(20)).coerceAtLeast(1))
            .let { ((it - .54f) / .42f).coerceIn(0f, 1f) }
        val ix = if (icon.visibility == VISIBLE) icon.left + icon.width * .5f - target.width * .5f else 0f
        val symbol = if (icon.visibility == VISIBLE) icon else startIcon
        val opacity = if (icon.visibility == VISIBLE) 1f else 1f - show
        part(symbol, cx - symbol.width * .5f + ix * show, cy - symbol.height * .5f, 1f, 1f, opacity)
        val lx = label.left + label.width * .5f - target.width * .5f
        val scale = .65f + .35f * show
        part(label, cx + lx - label.width * .5f * scale, cy - label.height * .5f * scale, scale, scale, show)
    }

    override fun dispatchDraw(canvas: Canvas) {
        if (opening >= 1f || player.childCount == 0) return super.dispatchDraw(canvas)
        val p = opening
        fun range(start: Float, length: Float) = ((p - start) / length).coerceIn(0f, 1f)
        val dx = player.left.toFloat()
        // The underlying player is transparent but still measured and ticking.
        if (p == 0f) return canvas.part(player, dx, 0f, 1f, 1f, 1f)
        var titleTop = 0f
        for (key in parts) {
            val target = findViewWithTag<View>(key) ?: continue
            val source = player.findViewWithTag<View>(key) ?: continue
            if (source.height == 0 || target.height == 0) continue
            bounds(player, source, a)
            bounds(this, target, b)
            val text = source is TextView && target is TextView
            val rail = key == "session-rail"
            val controls = !text && !rail
            val t = if (controls) p else range(0f, .94f)
            val cx = (a.exactCenterX() + dx) * (1 - t) + b.exactCenterX() * t
            val cy = a.exactCenterY() * (1 - t) + b.exactCenterY() * t
            if (controls && target is LinearLayout) {
                canvas.button(source, target, cx, cy, t)
                continue
            }
            val factor = if (text) (target as TextView).textSize / (source as TextView).textSize else 1f
            val size = 1f + (factor - 1f) * t
            if (key == "session-caption") titleTop = cy - target.height * .5f * size / factor
            fun draw(view: View, parent: ViewGroup, ink: Rect, sx: Float, sy: Float, alpha: Float) {
                if (alpha <= 0f) return
                val offsetX = ink.exactCenterX()
                val offsetY = ink.exactCenterY()
                ink.set(0, 0, view.width, view.height)
                parent.offsetDescendantRectToMyCoords(view, ink)
                canvas.part(view, cx - (offsetX - ink.left) * sx, cy - (offsetY - ink.top) * sy, sx, sy, alpha)
            }
            val scale = when {
                rail -> t + (1f - t) * source.width / target.width
                controls -> t + (1f - t) * source.width / target.width
                else -> size / factor
            }
            val rewrap = key == "session-caption" && source is TextView && target is TextView &&
                (source.lineCount > 1 || target.lineCount > 1 || source.layout?.getEllipsisCount(0) != 0)
            // A two-line truncation and the complete title have incompatible line
            // breaks. Fade through the handoff rather than painting one over the other.
            if (rewrap) draw(source, player, a, size, size, 1 - range(.05f, .10f))
            draw(target, this, b, scale, if (rail) 1f else scale, if (rewrap) range(.15f, .10f) else 1f)
        }
        if (p > .58f) {
            details.clear()
            collectDetails(this)
            for (detail in details) {
                b.set(0, 0, detail.width, detail.height)
                offsetDescendantRectToMyCoords(detail, b)
                val phase = detail.tag == "session-phase"
                val top = if (phase && findViewWithTag<View>("session-clock") != null)
                    minOf(b.top.toFloat(), titleTop - b.height() - host.dp(if (host.compactHeight) 4 else 8))
                    else b.top.toFloat()
                canvas.part(detail, b.left.toFloat(), top, 1f, 1f, range(.64f, .32f))
            }
            details.clear()
        }
    }
}
