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
import android.widget.TextView
import kotlin.math.asin
import kotlin.math.sin

/** Draw the two measured layouts in a common coordinate space while the card
 * is moving. Neither text layout nor the clock depends on the animation frame. */
@SuppressLint("ViewConstructor")
internal class TimerPanel(private val host: Agenda, private val player: TimerHandle) : LinearLayout(host) {
    init { orientation = VERTICAL }

    var opening = 1f
        private set
    private val a = Rect()
    private val b = Rect()
    private val toggleBox = Rect()
    private val tint = android.animation.ArgbEvaluator()
    private val toggleFace = host.controlFace(host.accent)
    private val finishFace = host.controlFace(host.secondary)
    private val lettering = Paint()
    private val parts = arrayOf<Any>("session-phase", "session-caption", "session-clock", "session-rail",
        TimerAction.Toggle, TimerAction.Finish, TimerAction.Options)
    private val compactOnly = arrayOf<Any>("session-grip", "session-context")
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
                // The plan filters only the resting card. Once it moves, use
                // the same tint over solid paper so rows cannot show through.
                val alpha = Color.alpha(field)
                fun overPaper(fg: Int, bg: Int) = (fg * alpha + bg * (255 - alpha) + 127) / 255
                val start = Color.rgb(overPaper(Color.red(field), Color.red(host.paper)),
                    overPaper(Color.green(field), Color.green(host.paper)),
                    overPaper(Color.blue(field), Color.blue(host.paper)))
                // In dark mode the dimmed plan is also black. Keep the phase
                // tint visible along the moving edge until it reaches the top.
                val blend = if (host.dark) progress * progress else (progress * 1.6f).coerceAtMost(1f)
                tint.evaluate(blend, start, host.paper) as Int
            }
        }
        (background as? ColorDrawable)?.color = color
        invalidate()
    }

    private fun bounds(parent: ViewGroup, item: View, dest: Rect) {
        dest.set(0, 0, item.width, item.height)
        parent.offsetDescendantRectToMyCoords(item, dest)
        dest.offset(item.translationX.toInt(), item.translationY.toInt())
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

    private fun smooth(value: Float): Float {
        val t = value.coerceIn(0f, 1f)
        return t * t * (3f - 2f * t)
    }

    /** Separate all three action rows before letting the faces grow. Keep the
     * bottom row on its measured path so it stays inside the lifting card. */
    private inner class Travel {
        var readout = 0f
        var spread = 0f
        var lift = 0f
        var turn = 0f
        var widened = 0f

        fun measure() {
            readout = opening
            spread = opening
            lift = 0f
            turn = 0f
            widened = 1f
            val compact = player.findViewWithTag<View>(TimerAction.Toggle) ?: return
            val expanded = findViewWithTag<View>(TimerAction.Toggle) ?: return
            val last = when {
                findViewWithTag<View>("session-rail") != null -> "session-rail"
                findViewWithTag<View>("session-clock") != null -> "session-clock"
                else -> "session-caption"
            }
            bounds(player, player.findViewWithTag<View>(last) ?: return, a)
            bounds(this@TimerPanel, findViewWithTag<View>(last) ?: return, b)
            val controls = expanded.parent as LinearLayout
            val step = if (controls.orientation == VERTICAL) compact.height + host.dp(Design.controlGap) else 0
            bounds(player, compact, toggleBox)
            val gap = host.dp(6)
            val start = toggleBox.top - a.bottom - gap
            bounds(this@TimerPanel, expanded, toggleBox)
            val room = toggleBox.top - b.bottom - gap
            val need = (2 * step - start).coerceAtLeast(0).toFloat()
            val clear = if (room > 0) need / (need + room) else 0f
            turn = maxOf(if (step > 0) .36f else 0f, clear)
            if (step > 0) lift = step * (minOf(1f, opening / turn) - opening)
            widened = turn + .75f * (1f - turn)
            spread = smooth((opening - turn) / (widened - turn))
            // In landscape both columns stay beside one another. In portrait
            // wait for the controls to clear before widening the track.
            readout = when {
                room <= 0 -> spread
                start >= 0 -> opening
                else -> smooth((opening - turn) / (.55f * (1f - turn)))
            }
        }

        fun reveal(start: Float, end: Float, required: Float): Float {
            // Invert smoothstep to get the first frame that fits the whole
            // label and its padding, independent of drag speed or direction.
            val share = ((required - start) / maxOf(1f, end - start)).coerceIn(0f, 1f)
            val ready = turn + (widened - turn) * (.5f - sin(asin(1f - 2f * share) / 3f))
            return ((opening - ready) / minOf(.18f, 1f - ready)).coerceIn(0f, 1f)
        }
    }
    private val travel = Travel()

    /** Widen the button around a single icon, revealing its label once there
     * is room. Drawing two complete button faces produces overlapping glyphs. */
    private fun Canvas.button(source: View, target: SymbolButton, cx: Float, cy: Float, p: Float) {
        val icon = target.glyph
        val label = target.caption
        val startIcon = (source as? SymbolButton)?.glyph ?: source
        val startLabel = (source as? SymbolButton)?.caption
        val width = source.width + p * (target.width - source.width)
        val height = source.height + p * (target.height - source.height)
        val face = if (target.tag == TimerAction.Toggle) toggleFace else finishFace.apply {
            setColor(tint.evaluate(p, Design.taskPlay(host.dark), host.secondary) as Int)
        }
        val inset = host.dp(3)
        val x = width * .5f - inset * (1f - p)
        val y = height * .5f - inset
        val faceSave = save()
        translate(cx - x, cy - y)
        face.setBounds(0, 0, (2 * x + .5f).toInt(), (2 * y + .5f).toInt())
        face.draw(this)
        restoreToCount(faceSave)
        val labelled = startLabel?.visibility == VISIBLE
        // Move the icon clear of the whole verb, then fade the measured label
        // in at native size. The pair settles together within the spare width.
        val offset = icon.x + icon.width * .5f - target.width * .5f
        val initial = if (labelled) startIcon.x + startIcon.width * .5f - source.width * .5f else 0f
        val captionWidth = label.width + (label.layoutParams as LayoutParams).marginStart
        val required = icon.width + target.paddingLeft + target.paddingRight + captionWidth
        val reveal = if (labelled) 1f else travel.reveal(source.width - 2f * inset, target.width.toFloat(), required.toFloat())
        val opacity = smooth((reveal - .4f) / .6f)
        val spare = (x - required * .5f).coerceIn(0f, host.dp(5).toFloat())
        val slide = (if (layoutDirection == LAYOUT_DIRECTION_RTL) -spare else spare) * (1f - opacity)
        val shift = if (labelled) initial + (offset - initial) * p else (offset + slide) * smooth(reveal / .4f)
        part(icon, cx - icon.width * .5f + shift, cy - icon.height * .5f, 1f, 1f, 1f)
        if (opacity == 0f) return
        val endX = label.x + label.width * .5f - target.width * .5f
        val lx = if (labelled) {
            val startX = startLabel.x + startLabel.width * .5f - source.width * .5f
            startX + (endX - startX) * p
        } else endX + slide
        part(label, cx + lx - label.width * .5f, cy - label.height * .5f, 1f, 1f, opacity * label.alpha)
    }

    override fun dispatchDraw(canvas: Canvas) {
        if (opening >= 1f || player.childCount == 0) return super.dispatchDraw(canvas)
        val p = opening
        fun range(start: Float, length: Float) = ((p - start) / length).coerceIn(0f, 1f)
        fun mix(start: Float, end: Float, fraction: Float = p) = start + (end - start) * fraction
        val dx = player.left.toFloat()
        // Never resurrect a previous session or the visible-time player on Back.
        val identity = getChildAt(0)?.tag as? TimerIdentity ?: return super.dispatchDraw(canvas)
        if (player.getChildAt(0).tag != identity) return super.dispatchDraw(canvas)
        if (p == 0f) return canvas.part(player, dx, 0f, 1f, 1f, 1f)
        for (key in compactOnly) {
            val view = player.findViewWithTag<View>(key) ?: continue
            bounds(player, view, a)
            val exit = range(0f, if (key == "session-grip") .45f else .30f)
            if (exit >= 1f) continue
            val anchor = when (key) {
                "session-context" -> findViewWithTag<View>("session-rail") ?: findViewWithTag<View>("session-detail")
                else -> null
            }
            if (anchor != null) bounds(this, anchor, b)
            val top = if (anchor == null) a.top - exit * host.dp(3) else
                mix(a.top.toFloat(), (b.top - if (key == "session-context") a.height() else 0).toFloat())
            canvas.part(view, dx + a.left, top, 1f, 1f, (1f - exit) * view.alpha)
        }
        travel.measure()
        var detailOffset = 0f
        var actionTop = Float.POSITIVE_INFINITY
        var expandedActionTop = Float.POSITIVE_INFINITY
        for (key in parts) {
            val target = findViewWithTag<View>(key) ?: continue
            val source = player.findViewWithTag<View>(key) ?: continue
            if (source.height == 0 || target.height == 0 || source.width == 0 || target.width == 0) continue
            bounds(player, source, a)
            bounds(this, target, b)
            if (key == "session-rail" || key == "session-clock" || key == "session-caption") {
                // Keep the details below the moving rail (or last visible
                // reading) instead of fading them across the action faces.
                detailOffset = (a.bottom - b.bottom) * (1f - p)
            }
            var cy = mix(a.exactCenterY(), b.exactCenterY())
            if (key == TimerAction.Toggle) cy -= 2 * travel.lift
            if (key == TimerAction.Finish) cy -= travel.lift
            val stretch = if (key is TimerAction) travel.spread else travel.readout
            val cx = mix(a.exactCenterX() + dx, b.exactCenterX(), stretch)
            if (key is TimerAction) {
                // The stacked controls separate before they widen. Use their actual
                // moving tops, even when the expanded footer scrolls off screen.
                val h = if (target is SymbolButton) mix(source.height.toFloat(), target.height.toFloat(), stretch)
                    else target.height.toFloat()
                actionTop = minOf(actionTop, cy - h * .5f)
                expandedActionTop = minOf(expandedActionTop, b.top.toFloat())
            }
            if (target is SymbolButton) {
                canvas.button(source, target, cx, cy, stretch)
                continue
            }
            if (source is TimerRail && target is TimerRail) {
                val width = mix(a.width().toFloat(), b.width().toFloat(), stretch)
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
            val compact = source.layout ?: continue
            val expanded = target.layout ?: continue
            if (compact.lineCount == 0 || expanded.lineCount == 0 || source.text.isEmpty() || target.text.isEmpty()) continue
            val growth = if (target is SessionClock) p * smooth(range(0f, .52f)) else p
            val size = mix(source.textSize, target.textSize, growth)
            // The views fill the column, but the compact lines start at its
            // leading edge. Follow each rendered line, including in RTL.
            fun TextView.lineCenter(line: Int): Float = compoundPaddingLeft +
                (layout.getLineLeft(line) + layout.getLineRight(line)) * .5f
            fun lineX(line: Int) = mix(dx + a.left + source.lineCenter(line), b.exactCenterX())
            fun singleLine(text: CharSequence, opacity: Float, bold: Float) {
                if (opacity <= 0f) return
                // Draw one run. Blending the compact and expanded layouts
                // doubles the edges of letters with different advances.
                lettering.set(target.paint)
                lettering.textSize = size
                lettering.letterSpacing = mix(source.letterSpacing, target.letterSpacing)
                lettering.color = tint.evaluate(p, source.currentTextColor, target.currentTextColor) as Int
                lettering.textAlign = Paint.Align.CENTER
                lettering.alpha = (255 * opacity).toInt()
                if (source.paint.isFakeBoldText && bold > 0f) {
                    lettering.style = Paint.Style.FILL_AND_STROKE
                    lettering.strokeWidth = size * .04f * bold
                }
                val baseline = mix((a.top + source.baseline).toFloat(), (b.top + target.baseline).toFloat())
                canvas.drawText(text, 0, text.length, lineX(0), baseline, lettering)
            }
            if (target is SessionClock) {
                // One live reading throughout. The preparation clock may use a
                // shorter format in the card, but never hold a previous tick.
                val compactFormat = source.text.endsWith('s')
                if (compactFormat) {
                    singleLine(source.text, source.alpha * (1f - range(.08f, .15f)), 1f)
                    singleLine(target.text, target.alpha * range(.23f, .15f), 0f)
                } else {
                    singleLine(target.text, target.alpha, 1f - range(.08f, .30f))
                }
                continue
            }
            val rewrap = compact.lineCount != expanded.lineCount || (0 until compact.lineCount).any {
                compact.getLineEnd(it) != expanded.getLineEnd(it) ||
                    compact.getEllipsisCount(it) != expanded.getEllipsisCount(it)
            }
            fun draw(view: TextView, alpha: Float) {
                if (alpha <= 0f) return
                val scale = size / view.textSize
                val top = cy - view.height * .5f * scale
                val y = top + view.totalPaddingTop * scale
                for (line in 0 until view.lineCount) {
                    val center = if (rewrap && view === target) {
                        // A new line may be much wider than the one it replaces.
                        // Project its own width back to the compact start edge.
                        val half = (expanded.getLineRight(line) - expanded.getLineLeft(line)) *
                            .5f * source.textSize / target.textSize
                        val start = if (source.layoutDirection == LAYOUT_DIRECTION_RTL) a.right - half else a.left + half
                        mix(dx + start, b.exactCenterX())
                    } else lineX(line)
                    val save = canvas.save()
                    canvas.clipRect(0f, y + view.layout.getLineTop(line) * scale,
                        width.toFloat(), y + view.layout.getLineBottom(line) * scale)
                    canvas.part(view, center - view.lineCenter(line) * scale, top,
                        scale, scale, alpha * view.alpha)
                    canvas.restoreToCount(save)
                }
            }
            if (rewrap && p < .17f) draw(source, 1f - range(.02f, .15f))
            else if (rewrap) draw(target, range(.17f, .16f))
            else if (expanded.lineCount > 1 || expanded.getEllipsisCount(0) != 0 ||
                expanded.isRtlCharAt(0)) draw(target, 1f)
            else singleLine(target.text, target.alpha, 1f - range(.02f, .20f))
        }
        if (p > .55f) {
            details.clear()
            collectDetails(this)
            for (detail in details) {
                bounds(this, detail, b)
                var enter = range(.55f, .45f)
                val header = detail.tag == "session-header"
                val offset = if (header) -host.dp(8) * (1f - enter) else detailOffset
                // Fade each whole caption only once it clears the controls. Limit the
                // fade distance to the final gap so even short layouts settle fully.
                // In landscape the controls can sit beside the caption instead.
                val finalGap = expandedActionTop - b.bottom
                val gap = host.dp(Design.controlGap).toFloat()
                if (!header && finalGap > gap) {
                    val fade = minOf(host.dp(24).toFloat(), finalGap - gap)
                    enter *= smooth((actionTop - (b.bottom + offset) - gap) / fade)
                }
                canvas.part(detail, b.left.toFloat(), b.top + offset, 1f, 1f, enter * detail.alpha)
            }
            details.clear()
        }
    }
}
