package app.focuscore.planner

import android.animation.ValueAnimator
import android.graphics.Rect
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.view.animation.PathInterpolator

private val settle = PathInterpolator(.22f, .74f, .24f, 1f)

internal fun View.revealControl(distance: Int = 0) {
    if (!ValueAnimator.areAnimatorsEnabled()) return
    animate().cancel()
    alpha = .35f
    translationY = distance.toFloat()
    animate().alpha(1f).translationY(0f).setDuration(Design.arrivalMs.toLong()).setInterpolator(settle).start()
}

/** Match by task ID, even if an edit replaced the row and its section.
 * Only store on-screen positions: hidden digits and old actions never survive
 * a state change. The new layout is authoritative for touch and accessibility. */
internal class PhoneMotion(private val root: ViewGroup) {
    private val before = mutableMapOf<String, Int>()
    private val screen = IntArray(2)
    private val visible = Rect()

    fun remember(id: String, view: View?) {
        if (view == null || !view.isLaidOut || !view.getGlobalVisibleRect(visible)) return
        view.getLocationOnScreen(screen)
        before[id] = screen[1]
    }

    fun moveAfterLayout(find: (String) -> View?) {
        if (before.isEmpty()) return
        root.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                root.viewTreeObserver.removeOnPreDrawListener(this)
                if (!root.isShown || !ValueAnimator.areAnimatorsEnabled()) return true
                for ((id, y) in before) {
                    val view = find(id) ?: continue
                    if (!view.isAttachedToWindow || !view.getGlobalVisibleRect(visible)) continue
                    view.getLocationOnScreen(screen)
                    val delta = y - screen[1] + view.translationY
                    if (kotlin.math.abs(delta) < 1f || kotlin.math.abs(delta) > root.rootView.height) continue
                    view.animate().cancel()
                    view.translationY = delta
                    view.animate().translationY(0f).alpha(1f).setInterpolator(settle)
                        .setDuration(Design.phaseMs.toLong()).start()
                }
                return true
            }
        })
    }
}
