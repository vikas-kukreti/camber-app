package app.focuscore.planner

import android.annotation.SuppressLint
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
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
    private val phaseBox = Rect()
    private val tint = android.animation.ArgbEvaluator()
    private val toggleFace = host.controlFace(host.ink)
    private val finishFace = host.controlFace(host.secondary)
    private val digits = Paint()
    private val parts = arrayOf<Any>("session-caption", "session-phase", "session-clock", "session-rail",
        TimerAction.Toggle, TimerAction.Finish, TimerAction.Options)
    private val compactOnly = arrayOf<Any>("session-grip", "session-context", TimerAction.Add)
    private val details = mutableListOf<View>()
    private val change = TimerChange(this)

    fun onPlayerLayout(refresh: () -> Unit) {
        player.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (isAttachedToWindow) refresh()
        }
    }

    override fun onViewRemoved(child: View) {
        change.removed(child)
        super.onViewRemoved(child)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        change.layout(getChildAt(0))
    }

    override fun onDetachedFromWindow() {
        change.reset()
        super.onDetachedFromWindow()
    }

    override fun onDescendantInvalidated(child: View, target: View) {
        super.onDescendantInvalidated(child, target)
        // A held drag records the reading directly in this panel's display list.
        if (opening < 1f && (target is SessionClock || target is TimerRail)) invalidate()
    }

    fun place(progress: Float) {
        opening = progress
        val color = when {
            progress == 0f -> Color.TRANSPARENT // The live card paints its own material.
            progress >= 1f -> host.paper
            else -> {
                val card = player.findViewWithTag<View>(TimerAction.Expand)?.parent as? View
                val field = (card?.background as? GradientDrawable)?.color?.defaultColor ?: host.paper
                tint.evaluate((progress * 1.6f).coerceAtMost(1f), field, host.paper) as Int
            }
        }
        (background as? ColorDrawable)?.color = color
        invalidate()
    }

    private fun bounds(parent: ViewGroup, item: View, dest: Rect, ink: Boolean = true) {
        dest.set(0, 0, item.width, item.height)
        parent.offsetDescendantRectToMyCoords(item, dest)
        dest.offset(item.translationX.toInt(), item.translationY.toInt())
        // Use the ink's centre for labels that are start-aligned inside a
        // wider slot. Include every line of a wrapped title.
        if (ink && item is TextView) item.layout?.let { text ->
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
            if (child.tag == "session-detail" || child.tag == "session-header") details.add(child)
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
            if (target.tag == TimerAction.Toggle) change.draw(this, "toggle-icon", cx + shift, cy,
                opacity = if (sourceHasIcon) 1f else p)
            part(icon, cx - icon.width * .5f + shift, cy - icon.height * .5f, 1f, 1f,
                icon.alpha * if (sourceHasIcon) 1f else p)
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
        if (target.tag == TimerAction.Toggle) change.draw(this, TimerAction.Toggle, cx + lx, cy, scale, show)
        part(label, cx + lx - label.width * .5f * scale, cy - label.height * .5f * scale, scale, scale, show * label.alpha)
    }

    override fun dispatchDraw(canvas: Canvas) {
        if (opening >= 1f || player.childCount == 0) {
            super.dispatchDraw(canvas)
            change.draw(canvas)
            return
        }
        val p = opening
        fun range(start: Float, length: Float) = ((p - start) / length).coerceIn(0f, 1f)
        fun mix(start: Float, end: Float) = start + (end - start) * p
        val dx = player.left.toFloat()
        // Never resurrect a previous session or the visible-time player on Back.
        val identity = getChildAt(0)?.tag as? TimerIdentity ?: return super.dispatchDraw(canvas)
        if (player.getChildAt(0).tag != identity) return super.dispatchDraw(canvas)
        if (p == 0f) return canvas.part(player, dx, 0f, 1f, 1f, 1f)
        for (key in compactOnly) {
            val view = player.findViewWithTag<View>(key) ?: continue
            bounds(player, view, a, ink = false)
            val exit = range(0f, if (key == "session-grip") .45f else .30f)
            if (exit >= 1f) continue
            val anchor = when (key) {
                TimerAction.Add -> findViewWithTag<View>(TimerAction.Finish)
                "session-context" -> findViewWithTag<View>("session-rail") ?: findViewWithTag<View>("session-detail")
                else -> null
            }
            if (anchor != null) bounds(this, anchor, b, ink = false)
            val top = if (anchor == null) a.top - exit * host.dp(3) else
                mix(a.top.toFloat(), (b.top - if (key == "session-context") a.height() else 0).toFloat())
            canvas.part(view, dx + a.left, top, 1f, 1f, (1f - exit) * view.alpha)
        }
        val compactPhase = player.findViewWithTag<TextView>("session-phase")
        val expanded = findViewWithTag<TextView>("session-phase")
        var passBeside = !identity.hidden && !host.compactHeight && compactPhase != null && expanded != null &&
            compactPhase.text == expanded.text && compactPhase.lineCount == 1 && expanded.lineCount == 1
        if (passBeside) bounds(player, compactPhase, phaseBox)
        var titleTop = 0f
        var titleBottom = 0f
        for (key in parts) {
            val target = findViewWithTag<View>(key) ?: continue
            val source = player.findViewWithTag<View>(key) ?: continue
            if (source.height == 0 || target.height == 0 || source.width == 0 || target.width == 0) continue
            bounds(player, source, a)
            bounds(this, target, b)
            var cx = mix(a.exactCenterX() + dx, b.exactCenterX())
            val cy = mix(a.exactCenterY(), b.exactCenterY())
            if (target is LinearLayout) {
                canvas.button(source, target, cx, cy, p)
                continue
            }
            if (source is TimerRail && target is TimerRail) {
                val width = mix(a.width().toFloat(), b.width().toFloat())
                val height = mix(a.height().toFloat(), b.height().toFloat())
                val save = canvas.save()
                canvas.translate(cx - width * .5f, cy - height * .5f)
                val opacity = mix(source.alpha, target.alpha)
                if (opacity < 1f) canvas.saveLayerAlpha(0f, 0f, width, height, (opacity * 255).toInt())
                target.drawRail(canvas, width, height, tint.evaluate(p, source.tint, target.tint) as Int)
                canvas.restoreToCount(save)
                continue
            }
            if (source !is TextView || target !is TextView) {
                canvas.part(target, cx - target.width * .5f, cy - target.height * .5f, 1f, 1f, target.alpha)
                continue
            }
            val size = mix(source.textSize, target.textSize)
            if (target is SessionClock) {
                // One live reading throughout. The preparation clock may use a
                // shorter format in the card, but never hold a previous tick.
                digits.set(target.paint)
                digits.textSize = size
                digits.letterSpacing = mix(source.letterSpacing, target.letterSpacing)
                digits.color = tint.evaluate(p, source.currentTextColor, target.currentTextColor) as Int
                digits.textAlign = Paint.Align.CENTER
                val baseline = mix((a.top + source.baseline).toFloat(), (b.top + target.baseline).toFloat())
                val compactFormat = source.text.endsWith('s')
                val blend = range(.08f, .30f)
                fun reading(clock: TextView, opacity: Float) {
                    if (opacity <= 0f) return
                    digits.alpha = (255 * clock.alpha * opacity).toInt()
                    digits.isFakeBoldText = clock.paint.isFakeBoldText
                    val value = if (compactFormat) clock.text else target.text
                    canvas.drawText(value, 0, value.length, cx, baseline, digits)
                }
                if (compactFormat) {
                    reading(source, 1f - range(.08f, .15f))
                    reading(target, range(.23f, .15f))
                } else {
                    reading(target, 1f)
                    reading(source, 1f - blend)
                }
                continue
            }
            fun draw(view: TextView, parent: ViewGroup, ink: Rect, y: Float, alpha: Float) {
                if (alpha <= 0f) return
                val x = ink.exactCenterX()
                bounds(parent, view, ink, ink = false)
                val scale = size / view.textSize
                if (key == "session-phase") change.draw(canvas, key, cx, y, scale, alpha)
                canvas.part(view, cx - (x - ink.left) * scale, y - view.height * .5f * scale,
                    scale, scale, alpha * view.alpha)
            }
            if (key == "session-phase") {
                // The inline phase travels up the leading side of the title
                // before centering. Hidden time keeps the original order.
                val half = mix(source.height * .5f, target.height * .5f)
                val below = maxOf(cy, titleBottom + half)
                val above = minOf(cy, titleTop - half)
                if (identity.hidden) draw(target, this, b, cy, 1f)
                else if (passBeside) {
                    val x = a.exactCenterX() + dx
                    cx = x + (b.exactCenterX() - x) * range(.52f, .48f)
                    draw(target, this, b, below + (above - below) * range(.24f, .28f), 1f)
                } else if (p < .35f) draw(source, player, a, below, 1f - range(.05f, .30f))
                else draw(target, this, b, above, range(.35f, .30f))
            } else {
                val half = mix(source.height * .5f, target.height * .5f)
                titleTop = cy - half
                titleBottom = cy + half
                val rewrap = source.lineCount > 1 || target.lineCount > 1 || source.layout?.getEllipsisCount(0) != 0
                if (passBeside) {
                    val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
                    val gap = host.dp(8)
                    val halfWidth = maxOf(a.width(), b.width()) * .5f
                    val edge = dx + if (rtl) phaseBox.left - gap - halfWidth else phaseBox.right + gap + halfWidth
                    // Very long or wrapped text can't pass side by side. Use a
                    // fade-through in that case, as for a changing phase name.
                    passBeside = !rewrap && edge - halfWidth >= paddingLeft + gap &&
                        edge + halfWidth <= width - paddingRight - gap
                    if (passBeside) {
                        val clear = if (rtl) minOf(edge, cx) else maxOf(edge, cx)
                        cx += (clear - cx) * range(0f, .24f) * (1f - range(.52f, .48f))
                    }
                }
                // Use the actual compact face at the start, including its weight
                // and ellipsis. Never overlay two differently wrapped titles.
                if (rewrap && p < .17f) draw(source, player, a, cy, 1f - range(.02f, .15f))
                else if (rewrap) draw(target, this, b, cy, range(.17f, .16f))
                else {
                    val blend = range(.02f, .20f)
                    draw(source, player, a, cy, 1f - blend)
                    draw(target, this, b, cy, blend)
                }
            }
        }
        if (p > .55f) {
            details.clear()
            collectDetails(this)
            for (detail in details) {
                bounds(this, detail, b, ink = false)
                val enter = range(.55f, .45f)
                val distance = host.dp(if (detail.tag == "session-header") -8 else 8)
                canvas.part(detail, b.left.toFloat(), b.top + distance * (1f - enter), 1f, 1f, enter * detail.alpha)
            }
            details.clear()
        }
    }
}
