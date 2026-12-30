package app.focuscore.planner

import android.animation.ArgbEvaluator
import android.animation.ValueAnimator
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.view.ViewGroup
import android.widget.TextView

internal data class TimerIdentity(val id: String, val hidden: Boolean)

/** Keep the displayed geometry and tint across a sync. Only the live session
 * supplies the phase, action, symbol and clock, even on an interrupted change. */
internal class TimerChange(private val root: ViewGroup) {
    private val compact = root is TimerHandle
    private val keys = arrayOf<Any>("session-caption", "session-phase", "session-clock", "session-rail",
        "session-context", "session-grip", TimerAction.Toggle, TimerAction.Finish, TimerAction.Add, TimerAction.Options)
    private val tint = ArgbEvaluator()
    private var animation: ValueAnimator? = null
    private var before: Frame? = null

    private data class Frame(
        val identity: TimerIdentity, val phase: String, val alpha: Float, val color: Int, val field: Int?,
        val positions: Map<Any, Rect>, val toggleIconX: Float?,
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
    }

    fun removed(content: View) {
        reset()
        val identity = content.tag as? TimerIdentity ?: return
        if (content !is ViewGroup || content.width == 0 || !root.isShown || !ValueAnimator.areAnimatorsEnabled()) return
        val phase = content.findViewWithTag<TextView>("session-phase") ?: return
        val positions = mutableMapOf<Any, Rect>()
        for (key in keys) content.findViewWithTag<View>(key)?.let { positions[key] = bounds(content, it) }
        val toggle = content.findViewWithTag<SymbolButton>(TimerAction.Toggle)
        before = Frame(identity, phase.text.toString(), phase.alpha, phase.currentTextColor,
            card(content)?.color?.defaultColor, positions, toggle?.glyph?.x)
    }

    fun layout(content: View?) {
        val old = before ?: return
        before = null
        if (content !is ViewGroup || content.tag != old.identity || !root.isShown ||
            !ValueAnimator.areAnimatorsEnabled()) return
        val phase = content.findViewWithTag<TextView>("session-phase") ?: return
        val name = phase.text.toString()
        if (old.phase == name && old.alpha == 1f) return
        val initialAlpha = if (old.alpha < 1f) old.alpha else .85f
        val color = phase.currentTextColor
        val surface = card(content)
        val field = surface?.color?.defaultColor
        val grip = content.findViewWithTag<View>("session-grip")?.background as? GradientDrawable
        val rail = content.findViewWithTag<TimerRail>("session-rail")
        val clock = content.findViewWithTag<SessionClock>("session-clock")
        val toggle = content.findViewWithTag<SymbolButton>(TimerAction.Toggle)
        val icon = toggle?.glyph
        val shift = if (icon != null && old.toggleIconX != null) old.toggleIconX - icon.left else 0f
        val detail = content.findViewWithTag<View>("session-detail") as? TextView
        phase.animate().cancel()
        phase.translationY = 0f
        phase.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        // A paused countdown can replace a short phase with a wider phrase,
        // even moving the clock to a second line. Fade that new pair in place:
        // translating the digits from their old slot would cover the words.
        val priorPhase = old.positions["session-phase"]
        val reflow = compact && priorPhase != null &&
            (priorPhase.width() != phase.width || priorPhase.height() != phase.height)
        val moves = old.positions.mapNotNull { (key, from) ->
            val view = content.findViewWithTag<View>(key) ?: return@mapNotNull null
            if (reflow && (view === phase || view === clock)) return@mapNotNull null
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
                phase.alpha = initialAlpha + (1f - initialAlpha) * p
                if (reflow) clock?.alpha = phase.alpha
                // Move the live pair together as the caption changes width.
                // Never paint the previous verb beside the new symbol.
                icon?.translationX = shift * (1f - p)
                toggle?.caption?.translationX = shift * (1f - p)
                detail?.alpha = p
                if (root is TimerPanel && root.opening < 1f) root.place(root.opening) else root.invalidate()
                if (p == 1f) animation = null
            }
        }.also { it.start() }
    }
}
