package app.focuscore.planner

import android.annotation.SuppressLint
import android.graphics.Canvas
import android.graphics.drawable.GradientDrawable
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.widget.FrameLayout

/** Fixed controls share the window with the pager. Only the scrolling contents
 * reserve their height, so a row can travel all the way to the screen edge. */
@SuppressLint("ViewConstructor")
internal class PlanFrame(
    private val host: Agenda,
    private val pager: TabPager,
    private val header: View,
    undo: View,
    actions: View,
    player: TimerHandle,
    private val dock: PlanDock,
) : FrameLayout(host) {
    private val gutter = host.dp(Design.mobileGutter)
    private val fade = host.dp(36)
    private val headerFade = host.dp(18)
    private val topShade = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
        intArrayOf(host.paper, host.paper and 0xffffff))
    private val bottomShade = GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP,
        intArrayOf(host.paper and 0xffffff or (206 shl 24), host.paper and 0xffffff))
    private val lower = listOf(dock, player, actions, undo)
    private var headerBottom = 0
    private var footerTop = 0
    private var followingKeyboard = false
    private val shield = object : View(host) {
        override fun dispatchTouchEvent(event: MotionEvent) = event.y < headerBottom || event.y >= footerTop
    }

    init {
        setBackgroundColor(host.paper)
        clipToPadding = false
        isFocusableInTouchMode = true
        addView(pager)
        addView(shield)
        addView(header, LayoutParams(-1, -2))
        addView(undo, LayoutParams(-1, -2).apply {
            setMargins(gutter, host.dp(4), gutter, host.dp(if (host.compactHeight) 2 else 8))
        })
        addView(actions, LayoutParams(-1, -2))
        addView(player, LayoutParams(-1, -2))
        addView(dock, LayoutParams(-1, -2).apply { setMargins(gutter, 0, gutter, host.dp(10)) })
        if (android.os.Build.VERSION.SDK_INT >= 30) followKeyboard()
    }

    fun applyInsets(left: Int, top: Int, right: Int, bottom: Int) {
        // Android sends the end state before the first frame of an IME animation.
        if (followingKeyboard) return
        setPadding(left, top, right, bottom)
        dock.visibility = if (host.compactHeight || bottom > host.dp(100)) GONE else VISIBLE
        dock.alpha = 1f
    }

    @android.annotation.TargetApi(30)
    private fun followKeyboard() {
        val ime = WindowInsets.Type.ime()
        var active: WindowInsetsAnimation? = null
        setWindowInsetsAnimationCallback(object : WindowInsetsAnimation.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
            override fun onPrepare(animation: WindowInsetsAnimation) {
                if (animation.typeMask and ime == 0 || !isShown || !hasFocus() ||
                    host.currentPage != null || !android.animation.ValueAnimator.areAnimatorsEnabled()) return
                active = animation
                followingKeyboard = true
            }

            override fun onProgress(insets: WindowInsets, runningAnimations: MutableList<WindowInsetsAnimation>): WindowInsets {
                if (!followingKeyboard) return insets
                val safe = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                val keyboard = insets.getInsets(ime).bottom
                // The keyboard covers the dock first. Only then should it push the
                // composer upward. Never reserve both the dock and the keyboard.
                val space = if (host.compactHeight) 0 else host.dp(Design.mobileTarget + 20)
                val covered = (keyboard - safe.bottom).coerceAtLeast(0)
                dock.visibility = if (covered < space) VISIBLE else GONE
                dock.alpha = if (space > 0) (1f - covered.toFloat() / space).coerceIn(0f, 1f) else 1f
                setPadding(paddingLeft, safe.top, paddingRight, if (covered < space) safe.bottom else maxOf(safe.bottom, keyboard))
                return insets
            }

            override fun onEnd(animation: WindowInsetsAnimation) {
                if (animation !== active) return
                active = null
                followingKeyboard = false
                requestApplyInsets()
            }
        })
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
        shield.measure(widthMeasureSpec, heightMeasureSpec)
        measureChildWithMargins(header, widthMeasureSpec, 0, heightMeasureSpec, 0)
        headerBottom = paddingTop + header.measuredHeight
        footerTop = h - paddingBottom
        for (child in lower) {
            if (child.visibility == GONE) continue
            measureChildWithMargins(child, widthMeasureSpec, 0, heightMeasureSpec, 0)
            val params = child.layoutParams as LayoutParams
            footerTop -= params.bottomMargin + child.measuredHeight + params.topMargin
        }
        for (i in 0 until pager.childCount) {
            val scroll = pager.getChildAt(i) as CalendarScroll
            scroll.getChildAt(0).setPadding(0, headerBottom, 0, h - footerTop + gutter)
        }
        pager.measure(MeasureSpec.makeMeasureSpec((w - paddingLeft - paddingRight).coerceAtLeast(0), MeasureSpec.EXACTLY),
            heightMeasureSpec)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        pager.layout(paddingLeft, 0, width - paddingRight, height)
        shield.layout(0, 0, width, height)
        header.layout(paddingLeft, paddingTop, width - paddingRight, headerBottom)
        var y = height - paddingBottom
        for (child in lower) {
            if (child.visibility == GONE) continue
            val params = child.layoutParams as LayoutParams
            y -= params.bottomMargin
            val x = paddingLeft + params.leftMargin
            child.layout(x, y - child.measuredHeight, x + child.measuredWidth, y)
            y -= child.measuredHeight + params.topMargin
        }
    }

    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        val result = super.drawChild(canvas, child, drawingTime)
        if (child === pager) {
            // Keep system icons legible while allowing the list to show through
            // around the floating surfaces. Never tint a resting row.
            val edge = headerBottom + headerFade
            canvas.drawColorBand(host.paper, 0, headerBottom, 255)
            topShade.setBounds(0, headerBottom, width, edge)
            topShade.draw(canvas)
            bottomShade.setBounds(0, footerTop - gutter, width, footerTop - gutter + fade)
            bottomShade.draw(canvas)
            canvas.drawColorBand(host.paper, footerTop - gutter + fade, height, 206)
        }
        return result
    }

    private val paperPaint = android.graphics.Paint()
    private fun Canvas.drawColorBand(color: Int, top: Int, bottom: Int, opacity: Int) {
        paperPaint.color = color
        paperPaint.alpha = opacity
        drawRect(0f, top.toFloat(), width.toFloat(), bottom.toFloat(), paperPaint)
    }

}

/** Only the destination-specific part of the toolbar changes during paging. */
@SuppressLint("ViewConstructor")
internal class TabHeadings(private val host: Agenda) : FrameLayout(host) {
    fun show(from: ViewGroup, to: ViewGroup, fraction: Float, forward: Boolean, active: ViewGroup) {
        for (i in childCount - 1 downTo 0) {
            val view = getChildAt(i)
            if (view !== from && view !== to) removeViewAt(i)
        }
        val distance = host.dp(7) * if (forward == (layoutDirection != LAYOUT_DIRECTION_RTL)) 1 else -1
        fun place(view: ViewGroup, alpha: Float, offset: Float) {
            if (view.parent == null) addView(view, LayoutParams(-1, -2))
            view.alpha = alpha
            view.translationX = offset
            view.importantForAccessibility = if (view === active) IMPORTANT_FOR_ACCESSIBILITY_AUTO
                else IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            view.descendantFocusability = if (view === active) FOCUS_BEFORE_DESCENDANTS else FOCUS_BLOCK_DESCENDANTS
        }
        if (from === to) place(to, 1f, 0f)
        else {
            // Fade through the midpoint. A held Back gesture must never
            // superimpose two words, even when their baselines differ.
            val phase = fraction * 2f - 1f
            fun opacity(value: Float): Float {
                val x = (value * 1.75f).coerceIn(0f, 1f)
                return x * (2f - x)
            }
            place(from, opacity(-phase), -distance * fraction)
            place(to, opacity(phase), distance * (1f - fraction))
        }
    }

    override fun onInterceptTouchEvent(event: MotionEvent) = childCount > 1
}
