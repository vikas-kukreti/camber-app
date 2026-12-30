package app.focuscore.planner

import android.annotation.SuppressLint
import android.graphics.Canvas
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
    private val toggleFace = host.controlFace(host.ink)
    private val finishFace = host.controlFace(host.secondary)
    private val parts = arrayOf<Any>("session-caption", "session-clock", "session-rail",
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
        val face = if (target.tag == TimerAction.Toggle) toggleFace else finishFace
        val inset = host.dp(3)
        val x = width * .5f - inset * (1f - p)
        val y = height * .5f - inset
        val faceSave = save()
        translate(cx - x, cy - y)
        face.setBounds(0, 0, (2 * x + .5f).toInt(), (2 * y + .5f).toInt())
        face.draw(this)
        restoreToCount(faceSave)
        val labelled = startLabel?.visibility == VISIBLE
        val reveal = if (labelled) 1f else ((p - .4f) / .4f).coerceIn(0f, 1f)
        val scale = if (labelled) 1f else minOf(reveal, width / target.width)
        val sourceHasIcon = startIcon.visibility == VISIBLE
        if (icon.visibility == VISIBLE) {
            // Center the icon and just the revealed width of the label as one group.
            val offset = icon.left + icon.width * .5f - target.width * .5f
            val initial = if (labelled && sourceHasIcon) startIcon.left + startIcon.width * .5f - source.width * .5f else 0f
            val shift = if (labelled) initial + (offset - initial) * p else offset * scale
            part(icon, cx - icon.width * .5f + shift, cy - icon.height * .5f, 1f, 1f, if (sourceHasIcon) 1f else p)
        } else if (sourceHasIcon && startIcon is ImageView && p < .52f) {
            // On narrow phones the final buttons are text-only. Draw the
            // compact glyph without painting the old button background again.
            val glyph = startIcon.drawable
            val opacity = ((.52f - p) / .16f).coerceIn(0f, 1f)
            val save = save()
            val offset = if (labelled) startIcon.left + startIcon.width * .5f - source.width * .5f else 0f
            translate(cx + offset - startIcon.width * .5f, cy - startIcon.height * .5f)
            saveLayerAlpha(null, (opacity * 255).toInt())
            translate(startIcon.paddingLeft.toFloat(), startIcon.paddingTop.toFloat())
            concat(startIcon.imageMatrix)
            glyph.draw(this)
            restoreToCount(save)
        }
        val show = if (labelled) 1f else ((reveal - .3f) / .7f).coerceIn(0f, 1f)
        if (show == 0f) return
        val endX = label.left + label.width * .5f - target.width * .5f
        val lx = if (labelled && startLabel != null) {
            val startX = startLabel.left + startLabel.width * .5f - source.width * .5f
            startX + (endX - startX) * p
        } else endX * scale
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
            if (source.height == 0 || target.height == 0 || source.width == 0 || target.width == 0) continue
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
                rail || controls -> t + (1f - t) * source.width / target.width
                else -> size / factor
            }
            val rewrap = key == "session-caption" && source is TextView && target is TextView &&
                (source.lineCount > 1 || target.lineCount > 1 || source.layout?.getEllipsisCount(0) != 0)
            // A two-line truncation and the complete title have incompatible line
            // breaks. Fade through the handoff rather than painting one over the other.
            if (rewrap && p < .15f) draw(source, player, a, size, size, 1 - .6f * range(.05f, .10f))
            else draw(target, this, b, scale, if (rail) 1f else scale, if (rewrap) .4f + .6f * range(.15f, .10f) else 1f)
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
