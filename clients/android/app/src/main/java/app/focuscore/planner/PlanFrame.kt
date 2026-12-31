package app.focuscore.planner

import android.annotation.SuppressLint
import android.os.Build
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.widget.FrameLayout
import kotlin.math.abs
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
) : BarFrame(host, pager, host.paper) {
    private val gutter = host.dp(Design.mobileGutter)
    private val lower = listOf(dock, player, actions, undo)
    override var headerBottom = 0
        private set
    private var footerWithoutCapture = 0
    private var captureFraction = 1f
    private var pagingCapture = false
    override var footerTop = 0
        private set
    var captureAvailable = true
        set(value) {
            if (field == value) return
            field = value
            updateCapture()
        }
    private var followingKeyboard = false
    override val hasFloatingControls = true
    private val maxFeather = host.dp(16)
    override val headerFeather: Int
        get() {
            // Grow the fade with the first few dp of scroll. A resting calendar
            // or a short first row keeps its full contrast. During a tab change
            // follow the displayed fraction rather than the selected endpoint.
            if (pager.width == 0) return 0
            var extent = 0f
            for (i in 0 until pager.childCount) {
                val page = pager.getChildAt(i)
                val visible = (1f - abs(page.translationX) / pager.width).coerceAtLeast(0f)
                extent += visible * page.scrollY.coerceIn(0, maxFeather)
            }
            return extent.roundToInt()
        }
    private var keyboardBottom = 0
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }
    override val backdropBottom get() = (height - keyboardBottom).coerceAtLeast(0)
    // An ancestor can move without invalidating a child's display list
    // (e.g. a partial swipe, its reversal or an interactive keyboard).
    private fun alignSurface(view: View, x: Float, y: Float) {
        if (view.visibility != VISIBLE) return
        val surface = view.background as? FloatingSurface
        if (surface != null) {
            surface.align(if (filtering) this else null, x, y)
        } else if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                val child = view.getChildAt(i)
                alignSurface(child, x + child.x, y + child.y)
            }
        }
    }
    private var lastFeather = 0
    private val align = ViewTreeObserver.OnPreDrawListener {
        val extent = headerFeather
        if (extent != lastFeather) {
            lastFeather = extent
            invalidate()
        }
        for (view in lower) alignSurface(view, view.x, view.y)
        true
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (Build.VERSION.SDK_INT >= 31) viewTreeObserver.addOnPreDrawListener(align)
    }

    override fun onDetachedFromWindow() {
        viewTreeObserver.removeOnPreDrawListener(align)
        super.onDetachedFromWindow()
    }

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
    // height contributes to the blur, touch shield and notice position.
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
