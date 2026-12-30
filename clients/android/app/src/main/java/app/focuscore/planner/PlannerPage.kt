package app.focuscore.planner

import android.annotation.TargetApi
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.*
import android.view.inputmethod.InputMethodManager
import android.widget.AbsListView
import android.widget.EditText

internal enum class Presentation { Page, Sheet, ExpandedSheet }

/** A destination in the agenda's activity. Only the top page owns focus and Back. */
internal open class PlannerPage(
    private val host: Agenda,
    private val presentation: Presentation = Presentation.Page,
) : PullFrame(host) {
    internal val modal get() = presentation != Presentation.Page
    var previewParent: (Boolean) -> Unit = {}
    lateinit var slide: Slide
        private set
    var onClosed: () -> Unit = {}
    var retainInputs: (() -> Bundle)? = null
    val isShowing get() = parent != null
    private val currentFocus get() = findFocus()
    private lateinit var panel: PagePanel
    internal val closing get() = slide.closing
    private var keyboardVisible = false
    private var pendingBlur: Runnable? = null
    private var interruptedInput: EditText? = null
    private var initialField: EditText? = null
    internal var fieldAction: View? = null
    internal var inputTransfer: View? = null
    private val pendingControls = mutableListOf<View>()
    var showProgress: (String?) -> Unit = {}
    private var pendingLabel = "Saving…"
    private val showPending = Runnable { showProgress(pendingLabel) }
    private var previousFocus: View? = null

    // A write can outlast a tap or keystroke. Freeze the submitted draft,
    // including Delete and Back, until the editor closes or the write fails.
    internal fun beginWrite(label: String = "Saving…"): Boolean {
        if (closing || host.currentPage !== this || fieldAction?.isEnabled != true) return false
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
        pendingLabel = label
        panel.postDelayed(showPending, Design.arrivalMs.toLong())
        return true
    }

    internal fun restoreControls() {
        panel.removeCallbacks(showPending)
        showProgress(null)
        pendingControls.forEach { it.isEnabled = true }
        pendingControls.clear()
        if (isShowing && hasWindowFocus() && (currentFocus == null || currentFocus === this))
            previousFocus?.requestFocus()
        previousFocus = null
    }

    private val bounds = Rect()
    private var downX = 0f
    private var downY = 0f
    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private var touchedField: EditText? = null
    private var tappedOutside = false
    private val safe = Rect()
    private var keyboardBottom = 0

    // A page column ends in its scroll view. Existing menu sheets use the same convention.
    fun install(
        content: ViewGroup,
        focus: EditText? = null,
        scroll: View = content.getChildAt(content.childCount - 1),
        footer: View? = null,
    ) {
        isFocusableInTouchMode = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        panel = PagePanel(host, content, scroll as ViewGroup, footer, if (modal) host.card else host.paper)
        initialField = focus
        if (modal) {
            slide = sheetMotion(host, panel)
            val expanded = presentation == Presentation.ExpandedSheet
            if (expanded) {
                pull = {
                    // ListView's scrollbar estimate includes rows underneath the search header.
                    val scrolled = if (scroll is AbsListView) scroll.canScrollList(-1)
                        else scroll.canScrollVertically(-1)
                    slide.takeUnless { closing || scrolled }
                }
                released = { close -> if (close) cancel() else slide.restore() }
            }
            addView(panel, LayoutParams(-1, if (expanded) -1 else -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        } else {
            setBackgroundColor(host.paper)
            slide = Slide(this) { visible -> previewParent(visible < 1f) }
            addView(panel, LayoutParams(-1, -1))
        }
        if (Build.VERSION.SDK_INT >= 30) followKeyboard()
        else followLegacyInsets()
    }

    @Suppress("DEPRECATION")
    private fun followLegacyInsets() {
        setOnApplyWindowInsetsListener { _, insets ->
            // Older decor views may already have resized for the IME. Count only the
            // remaining insets delivered to this page.
            val inset = insets.systemWindowInsetBottom
            val bottom = if (inset > host.dp(100)) insets.stableInsetBottom else inset
            val keyboard = if (inset > bottom && host.currentPage === this) inset else 0
            val left = insets.systemWindowInsetLeft
            val top = insets.systemWindowInsetTop
            val right = insets.systemWindowInsetRight
            if (keyboardBottom != keyboard || safe.left != left || safe.top != top ||
                safe.right != right || safe.bottom != bottom) {
                keyboardBottom = keyboard
                safe.set(left, top, right, bottom)
                requestLayout()
            }
            insets
        }
    }

    private val legacyKeyboard = ViewTreeObserver.OnGlobalLayoutListener {
        getWindowVisibleDisplayFrame(bounds)
        keyboardChanged(rootView.height - bounds.bottom > host.dp(100))
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val compactSheet = presentation == Presentation.Sheet
        val gutter = host.pageGutter(MeasureSpec.getSize(widthMeasureSpec), safe.left, safe.right, compactSheet)
        val top = if (compactSheet) safe.top + host.dp(if (host.compactHeight) 6 else 20) else 0
        setPadding(gutter + safe.left, top, gutter + safe.right, keyboardBottom)
        panel.insets(if (compactSheet) 0 else safe.top, (safe.bottom - keyboardBottom).coerceAtLeast(0))
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    override fun addFocusables(views: ArrayList<View>, direction: Int, focusableMode: Int) {
        super.addFocusables(views, direction, focusableMode)
        // The frame takes focus when editing ends, but Tab and Shift+Tab
        // should cycle directly between the controls on the top sheet.
        if (modal) views.remove(this)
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
        if (keyboardVisible) endEditing() else cancel()
        if (!closing) slide.restore()
    }

    open fun cancel() = dismiss()

    fun dismiss(keepKeyboard: Boolean = false) {
        if (host.currentPage !== this || closing) return
        panel.removeCallbacks(showPending)
        if (!keepKeyboard && (keyboardVisible || currentFocus is EditText)) endEditing()
        slide.exit { host.popPage(this) }
    }

    override fun onDetachedFromWindow() {
        previewParent = {}
        slide.reset()
        panel.removeCallbacks(showPending)
        cancelPendingBlur()
        if (Build.VERSION.SDK_INT < 30) viewTreeObserver.removeOnGlobalLayoutListener(legacyKeyboard)
        super.onDetachedFromWindow()
    }

    internal fun endEditing() {
        interruptedInput = null
        cancelPendingBlur()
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
                interruptedInput = null
                cancelPendingBlur()
                downX = event.x
                downY = event.y
                tappedOutside = modal && !inside(panel)
                touchedField = (currentFocus as? EditText)?.takeUnless {
                    inside(it) || fieldAction?.let(::inside) == true || inputTransfer?.let(::inside) == true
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
                if (tappedOutside && !inside(panel)) {
                    if (keyboardVisible) endEditing() else cancel()
                    return true
                }
                // Wait for the tap to land before moving its target. Transferring focus
                // between fields must not dismiss and reopen the keyboard.
                val previous = touchedField
                touchedField = null
                super.dispatchTouchEvent(event)
                if (!closing && previous != null && previous.hasFocus() && host.currentPage === this) endEditing()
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
        if (visible) {
            cancelPendingBlur()
            // Android can finish hiding Search's IME after New task requests it.
            // Restore only a system-interrupted input, never one the user left.
            val interrupted = interruptedInput
            interruptedInput = null
            if (interrupted != null && currentFocus === this && interrupted.isShown &&
                hasWindowFocus() && !closing && host.currentPage === this) {
                interrupted.requestFocus()
            }
        }
        val field = currentFocus
        if (keyboardVisible && !visible && hasWindowFocus() && field is EditText) {
            // A keyboard restart can briefly report hidden insets between two
            // visible layouts. Don't strand the reopened IME on the neutral frame.
            val blur = Runnable {
                pendingBlur = null
                if (!keyboardVisible && hasWindowFocus() && field.isFocused && !closing && host.currentPage === this) {
                    interruptedInput = field
                    requestFocus()
                }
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
            val edges = insets.getInsets(bars)
            // Let content pass under navigation. Only the foreground panel stops at the IME.
            val keyboard = if (host.currentPage === this) insets.getInsets(ime).bottom else 0
            if (keyboard != keyboardBottom || safe.left != edges.left || safe.top != edges.top ||
                safe.right != edges.right || safe.bottom != edges.bottom) {
                keyboardBottom = keyboard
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
