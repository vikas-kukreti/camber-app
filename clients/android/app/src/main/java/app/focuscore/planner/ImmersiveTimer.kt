package app.focuscore.planner

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.graphics.Color
import android.os.Build
import android.os.SystemClock
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.widget.FrameLayout
import android.widget.LinearLayout
import org.json.JSONObject

// Retained only across configuration changes, never across a background launch.
internal data class ImmersiveSession(val id: String, val entered: Long = SystemClock.uptimeMillis()) {
    fun follows(current: JSONObject) = sessionRoot(id) == sessionRoot(current.getString("id"))
}

/** The only visible and interactive surface while the planner is covered. */
@SuppressLint("ViewConstructor")
internal class ImmersiveTimer(
    private val host: Agenda,
    val session: ImmersiveSession,
    exit: () -> Unit,
) : FrameLayout(host) {
    private val group = host.column()
    private val topic = host.label("", Design.mobileClock, Design.immersiveTopic(host.dark)).apply {
        gravity = Gravity.CENTER
        ellipsize = TextUtils.TruncateAt.END
        if (Build.VERSION.SDK_INT >= 28) isScreenReaderFocusable = true
    }
    private var clock: SessionClock? = null
    private val period = Design.immersiveShiftSeconds * 1000L
    private val elapsed get() = SystemClock.uptimeMillis() - session.entered
    private val shift = Runnable { move(animated = true) }
    private var previousBehavior = 0
    private var previousFlags = 0

    init {
        setBackgroundColor(Color.BLACK)
        isFocusableInTouchMode = true
        defaultFocusHighlightEnabled = false
        isSoundEffectsEnabled = false
        contentDescription = Design.exitImmersive
        accessibilityDelegate = host.buttonRole
        if (Build.VERSION.SDK_INT >= 28) accessibilityPaneTitle = Design.immersiveMode
        setOnClickListener { exit() }
        group.addView(topic, LinearLayout.LayoutParams(-1, -2))
        addView(group, LayoutParams(-2, -2, Gravity.CENTER))
        // Stable insets keep the group still during a transient system-bar swipe.
        val margin = host.dp(Design.immersiveInset)
        setPadding(margin, margin, margin, margin)
        setOnApplyWindowInsetsListener { _, insets ->
            @Suppress("DEPRECATION")
            if (Build.VERSION.SDK_INT >= 30) {
                val safe = insets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                setPadding(margin + safe.left, margin + safe.top, margin + safe.right, margin + safe.bottom)
            } else if (Build.VERSION.SDK_INT >= 28) {
                val cutout = insets.displayCutout
                setPadding(margin + maxOf(insets.stableInsetLeft, cutout?.safeInsetLeft ?: 0),
                    margin + maxOf(insets.stableInsetTop, cutout?.safeInsetTop ?: 0),
                    margin + maxOf(insets.stableInsetRight, cutout?.safeInsetRight ?: 0),
                    margin + maxOf(insets.stableInsetBottom, cutout?.safeInsetBottom ?: 0))
            } else {
                setPadding(margin + insets.stableInsetLeft, margin + insets.stableInsetTop,
                    margin + insets.stableInsetRight, margin + insets.stableInsetBottom)
            }
            insets
        }
    }

    fun bind(state: JSONObject, current: JSONObject) {
        topic.text = when {
            current.getBoolean("resting") -> Design.onBreak
            current.optString("task").isEmpty() -> "Focus"
            else -> current.optString("title").trim().ifEmpty { "Focus" }
        }
        clock?.let(group::removeView)
        clock = if (host.focusPrefs.getBoolean(hideFocusDigits, false)) null else
            SessionClock(host, state, current).apply {
                textDirection = TEXT_DIRECTION_LTR
                letterSpacing = -.035f
                setTextColor(Design.immersiveDigits(host.dark))
                if (Build.VERSION.SDK_INT >= 28) isScreenReaderFocusable = true
                setAutoSizeTextTypeUniformWithConfiguration(8, Design.timerDigits * 3 / 2, 1, TypedValue.COMPLEX_UNIT_SP)
                group.addView(this, LinearLayout.LayoutParams(-1, -2))
            }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val height = MeasureSpec.getSize(heightMeasureSpec)
        val safeWidth = (width - paddingLeft - paddingRight).coerceAtLeast(1)
        val safeHeight = (height - paddingTop - paddingBottom).coerceAtLeast(1)
        // Leave travel on both axes even for a three-line title and an hour-long clock.
        // A fixed slot lets the native clock fit a longer reading without moving the topic.
        val boxWidth = minOf(safeWidth * 4 / 5, host.dp(520))
        val boxHeight = safeHeight * 3 / 4
        val digitsHeight = if (clock == null) 0 else
            minOf(boxHeight / 2, boxWidth * 2 / 5, host.sp(Design.timerDigits * 2))
        val gap = if (clock == null) 0 else minOf(host.dp(Design.controlGap), boxHeight / 16)
        clock?.let {
            (it.layoutParams as LinearLayout.LayoutParams).apply {
                this.height = digitsHeight
                topMargin = gap
            }
        }
        val titleHeight = boxHeight - digitsHeight - gap
        val size = minOf(host.sp(Design.mobileClock), titleHeight / 3,
            if (clock == null) titleHeight else minOf(digitsHeight / 2, boxWidth / 7)).coerceAtLeast(1)
        topic.setTextSize(TypedValue.COMPLEX_UNIT_PX, size.toFloat())
        val lines = (titleHeight / topic.lineHeight.coerceAtLeast(1)).coerceIn(1, 3)
        if (topic.maxLines != lines) topic.maxLines = lines
        group.measure(MeasureSpec.makeMeasureSpec(boxWidth, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(boxHeight, MeasureSpec.AT_MOST))
        setMeasuredDimension(width, height)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        val x = (width - paddingLeft - paddingRight - group.width).coerceAtLeast(0)
        val y = (height - paddingTop - paddingBottom - group.height).coerceAtLeast(0)
        if (x != travelX || y != travelY) {
            travelX = x
            travelY = y
            move(animated = false)
        }
    }

    private var travelX = -1
    private var travelY = -1
    private fun move(animated: Boolean) {
        val now = elapsed
        val positions = Design.immersivePositions
        val cell = positions[((now / period) % positions.size).toInt()]
        val dx = (cell % 3 - 1) * travelX * .45f
        val dy = (cell / 3 - 1) * travelY * .40f
        group.animate().cancel()
        if (animated && ValueAnimator.areAnimatorsEnabled()) {
            group.animate().translationX(dx).translationY(dy).setDuration(Design.phaseMs.toLong()).start()
        } else {
            group.translationX = dx
            group.translationY = dy
        }
        removeCallbacks(shift)
        postDelayed(shift, period - now % period)
    }

    @Suppress("DEPRECATION")
    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val window = host.window
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                previousBehavior = systemBarsBehavior
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                setSystemBarsAppearance(0, WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS)
                hide(WindowInsets.Type.systemBars())
            }
        } else {
            previousFlags = window.decorView.systemUiVisibility
            window.navigationBarColor = Color.BLACK
            window.decorView.systemUiVisibility = SYSTEM_UI_FLAG_IMMERSIVE_STICKY or SYSTEM_UI_FLAG_FULLSCREEN or
                SYSTEM_UI_FLAG_HIDE_NAVIGATION or SYSTEM_UI_FLAG_LAYOUT_STABLE or
                SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
        keepScreenOn = hasWindowFocus()
        requestApplyInsets()
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        keepScreenOn = hasWindowFocus
    }

    @Suppress("DEPRECATION")
    override fun onDetachedFromWindow() {
        keepScreenOn = false
        removeCallbacks(shift)
        travelX = -1
        group.animate().cancel()
        if (Build.VERSION.SDK_INT >= 30) {
            host.window.insetsController?.apply {
                systemBarsBehavior = previousBehavior
                show(WindowInsets.Type.systemBars())
            }
        } else host.window.decorView.systemUiVisibility = previousFlags
        host.styleBars(true)
        super.onDetachedFromWindow()
    }
}
