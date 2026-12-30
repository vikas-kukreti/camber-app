package app.focuscore.planner

import android.animation.ArgbEvaluator
import android.animation.ValueAnimator
import android.graphics.Canvas
import android.graphics.Rect
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.text.Layout
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.TextView

internal data class TimerIdentity(val id: String, val hidden: Boolean)

/** The plan replaces the contents of both timer hosts on a sync. Keep only
 * measured positions and the outgoing phase/action lettering. In particular,
 * never retain a clock, a clickable view or an image of the old timer. */
internal class TimerChange(private val root: ViewGroup) {
    private val compact = root is TimerHandle
    private val keys = arrayOf<Any>("session-caption", "session-phase", "session-clock", "session-rail",
        "session-context", "session-grip", TimerAction.Toggle, TimerAction.Finish, TimerAction.Add, TimerAction.Options)
    private val tint = ArgbEvaluator()
    private var animation: ValueAnimator? = null
    private var before: Frame? = null
    private var outgoing: List<Mark> = emptyList()

    private data class Mark(val key: Any, val x: Float, val y: Float, val alpha: Float, val text: Layout? = null,
        val icon: Drawable? = null)
    private data class Frame(
        val identity: TimerIdentity, val phase: String, val color: Int, val field: Int?,
        val positions: Map<Any, Rect>, val labels: List<Mark>,
    )

    private fun bounds(content: ViewGroup, view: View): Rect {
        val box = Rect(0, 0, view.width, view.height)
        content.offsetDescendantRectToMyCoords(view, box)
        // The card is bottom anchored; the expanded layout is top anchored.
        box.offset(view.translationX.toInt(), view.translationY.toInt() - if (compact) content.height else 0)
        return box
    }

    private fun card(content: ViewGroup) =
        (content.findViewWithTag<View>(TimerAction.Expand)?.parent as? View)?.background as? GradientDrawable

    fun reset() {
        animation?.cancel()
        animation = null
        before = null
        outgoing = emptyList()
    }

    fun removed(content: View) {
        val previous = outgoing
        reset()
        val identity = content.tag as? TimerIdentity ?: return
        if (content !is ViewGroup || content.width == 0 || !root.isShown || !ValueAnimator.areAnimatorsEnabled()) return
        val phase = content.findViewWithTag<TextView>("session-phase") ?: return
        val positions = mutableMapOf<Any, Rect>()
        for (key in keys) content.findViewWithTag<View>(key)?.let { positions[key] = bounds(content, it) }
        val labels = previous.toMutableList()
        fun remember(view: TextView) {
            if (view.visibility != View.VISIBLE || view.alpha <= 0f) return
            val layout = view.layout ?: return
            val box = bounds(content, view)
            labels += Mark(view.tag ?: TimerAction.Toggle, (box.left + view.compoundPaddingLeft).toFloat(),
                (box.top + view.baseline - layout.getLineBaseline(0)).toFloat(), view.alpha, text = layout)
        }
        remember(phase)
        val toggle = content.findViewWithTag<ViewGroup>(TimerAction.Toggle)
        (toggle?.getChildAt(1) as? TextView)?.let(::remember)
        val icon = toggle?.getChildAt(0) as? ImageView
        if (icon != null && icon.visibility == View.VISIBLE && icon.alpha > 0f) {
            val box = bounds(content, icon)
            val glyph = icon.drawable.constantState?.newDrawable(root.resources)?.mutate()
            glyph?.setBounds(0, 0, box.width(), box.height())
            if (glyph != null) labels += Mark("toggle-icon", box.left.toFloat(), box.top.toFloat(), icon.alpha, icon = glyph)
        }
        before = Frame(identity, phase.text.toString(), phase.currentTextColor, card(content)?.color?.defaultColor,
            positions, labels)
    }

    fun layout(content: View?) {
        val old = before ?: return
        before = null
        if (content !is ViewGroup || content.tag != old.identity || !root.isShown ||
            !ValueAnimator.areAnimatorsEnabled()) return
        val phase = content.findViewWithTag<TextView>("session-phase") ?: return
        val name = phase.text.toString()
        if (old.phase == name && old.labels.none { it.alpha < 1f }) return
        // An early reversal can bring back the phase still fading out. Pick
        // up its displayed opacity instead of taking the same words to zero.
        val returning = old.labels.firstOrNull { it.key == "session-phase" && it.text?.text?.toString() == name }
        val color = phase.currentTextColor
        val surface = card(content)
        val field = surface?.color?.defaultColor
        val grip = content.findViewWithTag<View>("session-grip")?.background as? GradientDrawable
        val rail = content.findViewWithTag<TimerRail>("session-rail")
        val clock = content.findViewWithTag<SessionClock>("session-clock")
        val toggle = content.findViewWithTag<ViewGroup>(TimerAction.Toggle)
        val detail = content.findViewWithTag<View>("session-detail") as? TextView
        phase.animate().cancel()
        phase.translationY = 0f
        phase.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        val moves = old.positions.mapNotNull { (key, from) ->
            val view = content.findViewWithTag<View>(key) ?: return@mapNotNull null
            val to = bounds(content, view)
            val x = from.left - to.left
            val y = from.top - to.top
            if (x == 0 && y == 0) null else Triple(view, x, y)
        }
        animation = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = Design.phaseMs.toLong()
            addUpdateListener {
                val p = it.animatedValue as Float
                val signal = tint.evaluate(p, old.color, color) as Int
                if (field != null && old.field != null) surface?.setColor(tint.evaluate(p, old.field, field) as Int)
                grip?.setColor(signal)
                phase.setTextColor(signal)
                if (compact) clock?.setTextColor(signal)
                rail?.apply {
                    this.tint = signal
                    if ("session-rail" !in old.positions) alpha = p
                    invalidate()
                }
                for ((view, x, y) in moves) {
                    view.translationX = x * (1f - p)
                    view.translationY = y * (1f - p)
                }
                val enter = if (returning == null) ((p - .45f) / .55f).coerceIn(0f, 1f)
                    else returning.alpha + (1f - returning.alpha) * p
                val exit = if (returning == null) (1f - p / .45f).coerceAtLeast(0f) else 0f
                phase.alpha = enter
                toggle?.getChildAt(1)?.alpha = enter
                toggle?.getChildAt(0)?.alpha = enter
                detail?.alpha = p
                outgoing = if (exit > 0f) old.labels.map { label -> label.copy(alpha = label.alpha * exit) } else emptyList()
                if (root is TimerPanel && root.opening < 1f) root.place(root.opening) else root.invalidate()
                if (p == 1f) animation = null
            }
        }.also { it.start() }
    }

    fun draw(canvas: Canvas, key: Any? = null, x: Float = 0f, y: Float = 0f, scale: Float = 1f, opacity: Float = 1f) {
        for (label in outgoing) {
            if (key != null && key != label.key) continue
            val save = canvas.save()
            if (key == null) {
                canvas.translate(label.x + root.paddingLeft, label.y + if (compact) root.height else root.paddingTop)
            } else {
                // A remote pause can arrive while the finger is still down.
                // Use the moving part's center instead of either resting layout.
                canvas.translate(x, y)
                canvas.scale(scale, scale)
                label.text?.let { canvas.translate(-(it.getLineLeft(0) + it.getLineRight(0)) * .5f, -it.height * .5f) }
                label.icon?.let { canvas.translate(-it.bounds.exactCenterX(), -it.bounds.exactCenterY()) }
            }
            val a = (label.alpha * opacity * 255).toInt()
            label.text?.let {
                canvas.saveLayerAlpha(0f, 0f, it.width.toFloat(), it.height.toFloat(), a)
                it.draw(canvas)
            }
            label.icon?.apply {
                alpha = a
                draw(canvas)
            }
            canvas.restoreToCount(save)
        }
    }
}
