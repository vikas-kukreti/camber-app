package app.focuscore.planner

import android.annotation.SuppressLint
import android.graphics.Canvas
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.widget.FrameLayout
import kotlin.math.roundToInt

/** Fixed controls share the window with the pager. Only the scrolling contents
 * reserve their height, so a row can travel all the way to the screen edge. */
@SuppressLint("ViewConstructor")
internal class PlanFrame(
    private val host: Agenda,
    private val pager: TabPager,
    private val header: View,
    private val undo: View,
    private val actions: ViewGroup,
    player: TimerHandle,
    private val dock: PlanDock,
) : FrameLayout(host) {
    private val gutter = host.dp(Design.mobileGutter)
    private val fade = host.dp(16)
    private val headerFade = host.dp(8)
    private var frost: PlanFrost? = null
    private val topShade = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
        intArrayOf(host.paper, host.paper and 0xffffff))
    private val bottomShade = GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP,
        intArrayOf(host.paper, host.paper and 0xffffff))
    private val lower = listOf(dock, player, actions, undo)
    private var headerBottom = 0
    private var footerWithoutCapture = 0
    private var captureFraction = 1f
    private var pagingCapture = false
    internal var footerTop = 0
        private set
    var captureAvailable = true
        set(value) {
            if (field == value) return
            field = value
            updateCapture()
        }
    private var followingKeyboard = false
    // System bars reserve space for controls, but the list and its blur
    // continue behind the gesture handle. Only the keyboard covers the list.
    private var keyboardBottom = 0
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }
    internal val backdropBottom get() = (height - keyboardBottom).coerceAtLeast(0)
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
        if (Build.VERSION.SDK_INT >= 30) followKeyboard()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        refreshFrost()
    }

    fun captureTransition(from: PlanTab, to: PlanTab, fraction: Float) {
        val moving = from != to && (from == PlanTab.Progress || to == PlanTab.Progress)
        val shown = when {
            from == to -> if (to == PlanTab.Progress) 0f else 1f
            from == PlanTab.Progress -> fraction
            to == PlanTab.Progress -> 1f - fraction
            else -> 1f
        }
        if (pagingCapture == moving && captureFraction == shown) return
        if (!pagingCapture) {
            // A timer may have just restored capture with its own reveal.
            actions.animate().cancel()
            actions.translationY = 0f
        }
        pagingCapture = moving
        captureFraction = shown
        updateCapture()
    }

    private fun updateCapture() {
        actions.visibility = when {
            !captureAvailable || !pagingCapture && captureFraction == 0f -> GONE
            captureFraction == 0f -> INVISIBLE
            else -> VISIBLE
        }
        actions.descendantFocusability = if (pagingCapture) FOCUS_BLOCK_DESCENDANTS else FOCUS_BEFORE_DESCENDANTS
        actions.importantForAccessibility = if (pagingCapture) IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            else IMPORTANT_FOR_ACCESSIBILITY_AUTO
        actions.alpha = captureFraction
        placeCapture()
        invalidate()
    }

    // Slide the measured row behind the stationary dock. Only its exposed
    // height contributes to the blur, tint, touch shield and notice position.
    private fun placeCapture() {
        val exposed = if (captureAvailable) (actions.measuredHeight * captureFraction).roundToInt() else 0
        // Keep both drawing and hit bounds above the dock. Children retain
        // their measured size so text never reflows or scales during a drag.
        if (actions.visibility != GONE) actions.top = actions.bottom - exposed
        footerTop = footerWithoutCapture - exposed
        if (undo.visibility != GONE) {
            val top = footerTop + (undo.layoutParams as LayoutParams).topMargin
            undo.offsetTopAndBottom(top - undo.top)
        }
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (pagingCapture && actions.visibility == VISIBLE && event.actionMasked == MotionEvent.ACTION_DOWN &&
            event.y >= actions.top && event.y < actions.bottom) return true
        return super.dispatchTouchEvent(event)
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        // Recheck contrast preferences on returning from system settings.
        if (hasWindowFocus) refreshFrost()
    }

    private fun refreshFrost() {
        if (Build.VERSION.SDK_INT < 31) return
        val enabled = isHardwareAccelerated && host.allowPlanFrost()
        if (enabled == (frost != null)) return
        frost?.release()
        frost = if (enabled) PlanFrost(host, headerFade, fade) else null
        invalidate()
    }

    override fun onDetachedFromWindow() {
        if (Build.VERSION.SDK_INT >= 31) frost?.release()
        frost = null
        super.onDetachedFromWindow()
    }

    override fun dispatchApplyWindowInsets(insets: WindowInsets): WindowInsets {
        if (Build.VERSION.SDK_INT >= 30 && !followingKeyboard) {
            keyboardBottom = insets.getInsets(WindowInsets.Type.ime()).bottom
        }
        return super.dispatchApplyWindowInsets(insets)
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
                keyboardBottom = keyboard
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
        footerWithoutCapture = h - paddingBottom
        for (child in lower) {
            if (child.visibility == GONE) continue
            measureChildWithMargins(child, widthMeasureSpec, 0, heightMeasureSpec, 0)
            val params = child.layoutParams as LayoutParams
            if (child !== actions) footerWithoutCapture -= params.bottomMargin + child.measuredHeight + params.topMargin
        }
        for (i in 0 until pager.childCount) {
            val scroll = pager.getChildAt(i) as CalendarScroll
            // Each list keeps its endpoint clearance. Changing the padding
            // mid-drag would clamp a scrolled-to-bottom page on cancellation.
            val extra = if (captureAvailable && !pager.isProgressPage(scroll)) actions.measuredHeight else 0
            scroll.getChildAt(0).setPadding(0, headerBottom, 0, h - footerWithoutCapture + extra + gutter)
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
        placeCapture()
    }

    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        if (child !== pager) return super.drawChild(canvas, child, drawingTime)
        val backdrop = frost?.takeIf {
            canvas.isHardwareAccelerated && pager.width > 0 && footerTop > headerBottom + headerFade + fade
        }
        val visibleBottom = backdropBottom
        val result: Boolean
        if (Build.VERSION.SDK_INT >= 31 && backdrop != null) {
            val recording = backdrop.begin(width, height)
            try {
                result = super.drawChild(recording, child, drawingTime)
            } finally {
                backdrop.end()
            }
            backdrop.draw(canvas, pager.left, pager.right, headerBottom, footerTop, visibleBottom)
        } else {
            result = super.drawChild(canvas, child, drawingTime)
        }
        // A solid underlay also makes translucent controls opaque on software
        // canvases, high contrast displays and very short keyboard layouts.
        val titleOpacity = if (backdrop != null) 166 else 255
        val controlsOpacity = if (backdrop != null) 76 else 255
        canvas.drawColorBand(host.paper, 0, headerBottom, titleOpacity)
        topShade.alpha = titleOpacity
        topShade.setBounds(0, headerBottom, width, headerBottom + headerFade)
        topShade.draw(canvas)
        bottomShade.alpha = controlsOpacity
        bottomShade.setBounds(0, footerTop - fade, width, footerTop)
        bottomShade.draw(canvas)
        canvas.drawColorBand(host.paper, footerTop, visibleBottom, controlsOpacity)
        if (visibleBottom < height) canvas.drawColorBand(host.paper, visibleBottom, height, 255)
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
