package app.focuscore.planner

import android.annotation.TargetApi
import android.app.Dialog
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.view.*
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.window.OnBackInvokedDispatcher

/** A fixed window lets the panel follow the IME instead of jumping between window sizes. */
open class PlannerDialog(private val host: Surfaces, private val fullPage: Boolean = false) : Dialog(host) {
    private val frame = object : PullFrame(host) {
        init {
            // Give focus a neutral home so hiding the keyboard doesn't refocus the first field.
            isFocusableInTouchMode = true
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val available = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
            if (!fullPage) panel.layoutParams.width = available.coerceIn(0, host.dp(580))
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
    private lateinit var panel: View
    private lateinit var slide: Slide
    internal val closing get() = slide.closing
    private var keyboardVisible = false
    private var pendingBlur: Runnable? = null
    private var initialField: EditText? = null
    internal var fieldAction: View? = null
    private val pendingControls = mutableListOf<View>()
    private val dimWhileSaving = Runnable { panel.alpha = .65f }
    private var previousFocus: View? = null

    // A write can outlast a tap or keystroke. Freeze the submitted draft,
    // including Delete and Cancel, until the editor closes or the write fails.
    internal fun beginWrite(): Boolean {
        if (fieldAction?.isEnabled != true) return false
        fun disable(view: View) {
            if (view.isEnabled && (view.isClickable || view is EditText)) {
                pendingControls.add(view)
                view.isEnabled = false
            }
            if (view is ViewGroup) for (i in 0 until view.childCount) disable(view.getChildAt(i))
        }
        previousFocus = currentFocus
        disable(panel)
        // Avoid flashing disabled styling on ordinary fast local writes.
        panel.postDelayed(dimWhileSaving, Design.pressMs.toLong())
        return true
    }

    internal fun restoreControls() {
        panel.removeCallbacks(dimWhileSaving)
        pendingControls.forEach { it.isEnabled = true }
        pendingControls.clear()
        panel.alpha = 1f
        if (isShowing && frame.hasWindowFocus() && (currentFocus == null || currentFocus === frame))
            previousFocus?.requestFocus()
        previousFocus = null
    }

    private val bounds = Rect()
    private var tappedOutside = false
    private var downX = 0f
    private var downY = 0f
    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private var touchedField: EditText? = null
    private var unregisterBack: (() -> Unit)? = null

    @Suppress("DEPRECATION")
    fun install(content: ViewGroup, expand: Boolean = false, focus: EditText? = null, scroll: View = content) {
        panel = content
        slide = if (fullPage) {
            content.pageMotion()
        } else {
            val shade = ColorDrawable(Color.BLACK).apply { alpha = 0 }
            frame.background = shade
            Slide(panel, vertical = true) { shade.alpha = (87 * it).toInt() }
        }
        if (expand || fullPage) {
            frame.pull = { slide.takeUnless { scroll.canScrollVertically(-1) || closing } }
            frame.released = { close -> if (close) cancel() else slide.restore() }
        }
        content.addOnLayoutChangeListener(object : View.OnLayoutChangeListener {
            override fun onLayoutChange(v: View, l: Int, t: Int, r: Int, b: Int, ol: Int, ot: Int, or: Int, ob: Int) {
                v.removeOnLayoutChangeListener(this)
                slide.enter()
            }
        })
        initialField = focus
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        frame.addView(
            content,
            FrameLayout.LayoutParams(-1, if (expand || fullPage) -1 else -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL),
        )
        setContentView(frame)
        window!!.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            setLayout(-1, -1)
            clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            setWindowAnimations(0)
            // Floating windows otherwise get an opaque black navigation strip,
            // even when edge-to-edge is enforced for the activity behind them.
            addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
            statusBarColor = Color.TRANSPARENT
            navigationBarColor = if (Build.VERSION.SDK_INT >= 30) Color.TRANSPARENT else if (fullPage) host.paper else host.card
            if (Build.VERSION.SDK_INT >= 29) isNavigationBarContrastEnforced = false
            if (!host.dark) decorView.systemUiVisibility =
                View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            if (Build.VERSION.SDK_INT >= 30) {
                setDecorFitsSystemWindows(false)
                attributes = attributes.apply { setFitInsetsTypes(0) }
                setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
                // Full pages handle safe areas like the timer. Their editors own the IME.
                if (!fullPage) followKeyboard()
            } else {
                setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
                frame.viewTreeObserver.addOnGlobalLayoutListener {
                    frame.getWindowVisibleDisplayFrame(bounds)
                    keyboardChanged(frame.rootView.height - bounds.bottom > host.dp(100))
                }
            }
        }
        (focus ?: frame).requestFocus()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) initialField?.let {
            initialField = null
            it.beginEditing()
        }
    }

    override fun onStart() {
        super.onStart()
        if (Build.VERSION.SDK_INT >= 34) registerBack()
    }

    @TargetApi(34)
    private fun registerBack() {
        val callback = BackMotion({ slide }) {
            if (keyboardVisible) blur() else cancel()
            // An unsaved draft or pending write can keep the sheet open.
            if (!closing) slide.restore()
        }
        // Use default priority: Android's predictive IME callback takes precedence while typing.
        onBackInvokedDispatcher.registerOnBackInvokedCallback(
            OnBackInvokedDispatcher.PRIORITY_DEFAULT, callback
        )
        unregisterBack = { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(callback) }
    }

    override fun dismiss() {
        if (!isShowing || host.isFinishing || host.isDestroyed || host.isChangingConfigurations)
            return dismissNow()
        panel.removeCallbacks(dimWhileSaving)
        if (keyboardVisible) blur()
        slide.exit { super.dismiss() }
    }

    internal fun dismissNow() {
        slide.reset()
        super.dismiss()
    }

    override fun onStop() {
        panel.removeCallbacks(dimWhileSaving)
        cancelPendingBlur()
        unregisterBack?.invoke()
        unregisterBack = null
        super.onStop()
    }

    private fun blur() {
        if (Build.VERSION.SDK_INT >= 30) frame.windowInsetsController?.hide(WindowInsets.Type.ime())
        else host.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(frame.windowToken, 0)
        frame.requestFocus()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (closing) return true
        fun inside(view: View) = view.getGlobalVisibleRect(bounds) &&
            bounds.contains(event.x.toInt(), event.y.toInt())
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                cancelPendingBlur()
                downX = event.x
                downY = event.y
                tappedOutside = !inside(panel)
                touchedField = (currentFocus as? EditText)?.takeUnless {
                    inside(it) || fieldAction?.let(::inside) == true
                }
            }
            MotionEvent.ACTION_MOVE -> {
                if (kotlin.math.abs(event.x - downX) > slop || kotlin.math.abs(event.y - downY) > slop) {
                    tappedOutside = false
                    touchedField = null
                }
            }
            MotionEvent.ACTION_CANCEL -> {
                tappedOutside = false
                touchedField = null
            }
            MotionEvent.ACTION_UP -> {
                // Wait for the tap to land before moving its target. Transferring focus
                // between fields must not dismiss and reopen the keyboard.
                if (tappedOutside && !inside(panel)) {
                    if (keyboardVisible) blur() else cancel()
                    return true
                }
                val previous = touchedField
                touchedField = null
                val handled = super.dispatchTouchEvent(event)
                if (previous != null && previous.hasFocus() && isShowing) blur()
                return handled
            }
        }
        return super.dispatchTouchEvent(event) || tappedOutside
    }

    private fun cancelPendingBlur() {
        pendingBlur?.let { frame.removeCallbacks(it) }
        pendingBlur = null
    }

    private fun keyboardChanged(visible: Boolean) {
        if (visible) cancelPendingBlur()
        val field = currentFocus
        if (keyboardVisible && !visible && frame.hasWindowFocus() && field is EditText) {
            // A keyboard restart can briefly report hidden insets between two
            // visible layouts. Don't strand the reopened IME on the neutral frame.
            val blur = Runnable {
                pendingBlur = null
                if (!keyboardVisible && frame.hasWindowFocus() && field.isFocused) frame.requestFocus()
            }
            pendingBlur = blur
            frame.postDelayed(blur, Design.pressMs.toLong())
        }
        keyboardVisible = visible
    }

    @TargetApi(30)
    private fun followKeyboard() {
        val ime = WindowInsets.Type.ime()
        val safe = WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
        val bottom = panel.paddingBottom
        var running: WindowInsetsAnimation? = null
        fun apply(insets: WindowInsets) {
            val edges = insets.getInsets(safe or ime)
            // Continue the sheet's surface under system navigation. Keep the
            // keyboard outside the sheet and never count both insets twice.
            val nav = if (insets.getInsets(ime).bottom == 0) edges.bottom else 0
            panel.setPadding(panel.paddingLeft, panel.paddingTop, panel.paddingRight, bottom + nav)
            frame.setPadding(edges.left, edges.top, edges.right, edges.bottom - nav)
            if (running == null) keyboardChanged(insets.isVisible(ime))
        }
        frame.setOnApplyWindowInsetsListener { _, insets ->
            // During an animation this is the *final* geometry, not the current frame.
            if (running == null) apply(insets)
            insets
        }
        frame.setWindowInsetsAnimationCallback(
            object : WindowInsetsAnimation.Callback(DISPATCH_MODE_STOP) {
                override fun onPrepare(animation: WindowInsetsAnimation) {
                    if (animation.typeMask and ime != 0) {
                        cancelPendingBlur()
                        running = animation
                    }
                }

                override fun onProgress(
                    insets: WindowInsets,
                    runningAnimations: MutableList<WindowInsetsAnimation>,
                ): WindowInsets {
                    apply(insets)
                    return insets
                }

                override fun onEnd(animation: WindowInsetsAnimation) {
                    if (running !== animation) return
                    running = null
                    frame.rootWindowInsets?.let(::apply)
                }
            }
        )
    }
}

internal fun EditText.beginEditing() {
    if (!requestFocus()) return
    if (Build.VERSION.SDK_INT >= 30) windowInsetsController?.show(WindowInsets.Type.ime())
    else context.getSystemService(InputMethodManager::class.java).showSoftInput(this, 0)
}

internal fun EditText.inputState() = Bundle().apply {
    putString("text", text.toString())
    putBoolean("focused", hasFocus())
    putInt("start", selectionStart)
    putInt("end", selectionEnd)
}

internal fun EditText.restoreInput(saved: Bundle?, initial: String) {
    setText(saved?.getString("text") ?: initial)
    val start = saved?.getInt("start") ?: text.length
    val end = saved?.getInt("end") ?: text.length
    setSelection(start.coerceIn(0, text.length), end.coerceIn(0, text.length))
}
