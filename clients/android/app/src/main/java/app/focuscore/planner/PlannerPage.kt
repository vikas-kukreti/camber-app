package app.focuscore.planner

import android.annotation.TargetApi
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.*
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout

/** A destination in the agenda's activity. Only the top page owns focus and Back. */
internal open class PlannerPage(private val host: Agenda) : FrameLayout(host) {
    var previewParent: (Boolean) -> Unit = {}
    val slide = Slide(this) { visible -> previewParent(visible < 1f) }
    var onClosed: () -> Unit = {}
    val isShowing get() = parent != null
    private val currentFocus get() = findFocus()
    private lateinit var panel: View
    internal val closing get() = slide.closing
    private var keyboardVisible = false
    private var pendingBlur: Runnable? = null
    private var initialField: EditText? = null
    internal var fieldAction: View? = null
    private val pendingControls = mutableListOf<View>()
    private val dimWhileSaving = Runnable { panel.alpha = .65f }
    private var previousFocus: View? = null

    // A write can outlast a tap or keystroke. Freeze the submitted draft,
    // including Delete and Back, until the editor closes or the write fails.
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
        if (isShowing && hasWindowFocus() && (currentFocus == null || currentFocus === this))
            previousFocus?.requestFocus()
        previousFocus = null
    }

    private val bounds = Rect()
    private var downX = 0f
    private var downY = 0f
    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private var touchedField: EditText? = null
    private val safe = Rect()

    fun install(content: ViewGroup, focus: EditText? = null) {
        setBackgroundColor(host.paper)
        isFocusableInTouchMode = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        panel = content
        initialField = focus
        addView(content, LayoutParams(-1, -1))
        if (Build.VERSION.SDK_INT >= 30) followKeyboard()
    }

    private val legacyKeyboard = ViewTreeObserver.OnGlobalLayoutListener {
        getWindowVisibleDisplayFrame(bounds)
        keyboardChanged(rootView.height - bounds.bottom > host.dp(100))
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val gutter = maxOf(0, (MeasureSpec.getSize(widthMeasureSpec) - host.dp(680)) / 2)
        setPadding(gutter + safe.left, safe.top, gutter + safe.right, safe.bottom)
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    fun show() {
        host.pushPage(this)
        if (Build.VERSION.SDK_INT < 30) viewTreeObserver.addOnGlobalLayoutListener(legacyKeyboard)
        (initialField ?: this).requestFocus()
        requestApplyInsets()
        addOnLayoutChangeListener(object : OnLayoutChangeListener {
            override fun onLayoutChange(v: View, l: Int, t: Int, r: Int, b: Int, ol: Int, ot: Int, or: Int, ob: Int) {
                removeOnLayoutChangeListener(this)
                if (!closing) slide.enter()
                post { startInput() }
            }
        })
    }

    private fun startInput() {
        if (!closing && isLaidOut && hasWindowFocus() && host.currentPage === this) initialField?.let {
            initialField = null
            if (it.isFocused) it.beginEditing()
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) startInput()
    }

    fun back() {
        if (keyboardVisible) blur() else cancel()
        if (!closing) slide.restore()
    }

    open fun cancel() = dismiss()

    fun dismiss() {
        if (host.currentPage !== this || closing) return
        panel.removeCallbacks(dimWhileSaving)
        if (keyboardVisible || currentFocus is EditText) blur()
        slide.exit { host.popPage(this) }
    }

    override fun onDetachedFromWindow() {
        previewParent = {}
        slide.reset()
        panel.removeCallbacks(dimWhileSaving)
        cancelPendingBlur()
        if (Build.VERSION.SDK_INT < 30) viewTreeObserver.removeOnGlobalLayoutListener(legacyKeyboard)
        super.onDetachedFromWindow()
    }

    private fun blur() {
        if (Build.VERSION.SDK_INT >= 30) windowInsetsController?.hide(WindowInsets.Type.ime())
        else host.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(windowToken, 0)
        requestFocus()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (closing) return true
        fun inside(view: View) = view.getGlobalVisibleRect(bounds) &&
            bounds.contains(event.rawX.toInt(), event.rawY.toInt())
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                cancelPendingBlur()
                downX = event.x
                downY = event.y
                touchedField = (currentFocus as? EditText)?.takeUnless {
                    inside(it) || fieldAction?.let(::inside) == true
                }
            }
            MotionEvent.ACTION_MOVE -> {
                if (kotlin.math.abs(event.x - downX) > slop || kotlin.math.abs(event.y - downY) > slop) {
                    touchedField = null
                }
            }
            MotionEvent.ACTION_CANCEL -> {
                touchedField = null
            }
            MotionEvent.ACTION_UP -> {
                // Wait for the tap to land before moving its target. Transferring focus
                // between fields must not dismiss and reopen the keyboard.
                val previous = touchedField
                touchedField = null
                super.dispatchTouchEvent(event)
                if (previous != null && previous.hasFocus() && host.currentPage === this) blur()
                return true
            }
        }
        super.dispatchTouchEvent(event)
        return true
    }

    private fun cancelPendingBlur() {
        pendingBlur?.let { removeCallbacks(it) }
        pendingBlur = null
    }

    private fun keyboardChanged(visible: Boolean) {
        if (visible) cancelPendingBlur()
        val field = currentFocus
        if (keyboardVisible && !visible && hasWindowFocus() && field is EditText) {
            // A keyboard restart can briefly report hidden insets between two
            // visible layouts. Don't strand the reopened IME on the neutral frame.
            val blur = Runnable {
                pendingBlur = null
                if (!keyboardVisible && hasWindowFocus() && field.isFocused) requestFocus()
            }
            pendingBlur = blur
            postDelayed(blur, Design.pressMs.toLong())
        }
        keyboardVisible = visible
    }

    @TargetApi(30)
    private fun followKeyboard() {
        val ime = WindowInsets.Type.ime()
        val bars = WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
        var running: WindowInsetsAnimation? = null
        fun apply(insets: WindowInsets) {
            val edges = insets.getInsets(if (host.currentPage === this) bars or ime else bars)
            if (safe.left != edges.left || safe.top != edges.top || safe.right != edges.right || safe.bottom != edges.bottom) {
                safe.set(edges.left, edges.top, edges.right, edges.bottom)
                requestLayout()
            }
            if (running == null) keyboardChanged(host.currentPage === this && insets.isVisible(ime))
        }
        setOnApplyWindowInsetsListener { _, insets ->
            // During an animation this is the *final* geometry, not the current frame.
            if (running == null) apply(insets)
            insets
        }
        setWindowInsetsAnimationCallback(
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
                    rootWindowInsets?.let(::apply)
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
