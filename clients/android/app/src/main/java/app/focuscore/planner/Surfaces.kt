package app.focuscore.planner

import android.animation.ValueAnimator
import android.app.Activity
import android.app.AlertDialog
import android.app.DatePickerDialog
import android.app.Dialog
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.StateListDrawable
import android.os.Build
import android.view.*
import android.widget.*
import java.time.LocalDate

/** Shared native controls for the planner. */
abstract class Surfaces : Activity() {
    override fun attachBaseContext(base: android.content.Context) {
        super.attachBaseContext(base)
        val scale = base.resources.configuration.fontScale
        val bounded = scale.coerceIn(0.9f, 2f)
        if (bounded != scale) applyOverrideConfiguration(Configuration().apply { fontScale = bounded })
    }

    val app
        get() = application as DayApp

    private val prompts = mutableSetOf<Dialog>()
    private var opening: LinearLayout? = null
    private val showOpening: () -> Unit = {
        if (app.view != null) clearOpening()
        else opening?.apply {
            removeAllViews()
            val issue = app.openError
            if (issue == null) {
                if (ValueAnimator.areAnimatorsEnabled()) {
                    val spinner = progressIndicator()
                    spinner.visibility = View.INVISIBLE
                    spinner.postDelayed({ spinner.visibility = View.VISIBLE }, Design.arrivalMs.toLong())
                    addView(spinner, LinearLayout.LayoutParams(dp(24), dp(24)))
                }
                add(label(Design.openingPlan, 16, muted).apply { gravity = Gravity.CENTER }, gap = 12)
            }
            else {
                add(label(Design.openFailed, Design.summaryTitle).apply { gravity = Gravity.CENTER })
                add(label(issue, 15, muted).apply { gravity = Gravity.CENTER }, gap = 8)
                addView(button(Design.retry, actionFill, Color.WHITE, app::retryOpen),
                    LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(12) })
            }
        }
    }

    override fun onStart() {
        super.onStart()
        if (app.view != null || this !is Agenda) return
        opening = column().apply {
            setBackgroundColor(paper)
            gravity = Gravity.CENTER
            pad(Design.mobileGutter)
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            addContentView(this, ViewGroup.LayoutParams(-1, -1))
        }
        app.openingChanged = showOpening
        showOpening()
    }

    private fun clearOpening() {
        if (app.openingChanged === showOpening) app.openingChanged = null
        opening?.let { (it.parent as? ViewGroup)?.removeView(it) }
        opening = null
    }

    override fun onStop() {
        clearOpening()
        super.onStop()
    }

    override fun onDestroy() {
        prompts.toList().forEach { it.dismiss() }
        prompts.clear()
        super.onDestroy()
    }

    val dark by lazy {
        resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    }

    val ink by lazy { Design.ink(dark) }
    val muted by lazy { Design.muted(dark) }
    val paper by lazy { Design.canvas(dark) }
    val card by lazy { Design.surface(dark) }
    val stroke by lazy { Design.divider(dark) }
    val edge by lazy { Design.edge(dark) }
    val secondary by lazy { Design.selection(dark) }
    val accent by lazy { Design.focusSignal(dark) }
    val actionFill by lazy { Design.actionFill(dark) }
    val danger by lazy { Design.danger(dark) }
    val compactHeight get() = resources.configuration.screenHeightDp < 480
    val headerInset get() = if (compactHeight) 6 else Design.mobileGutter

    fun dp(n: Int) = (resources.displayMetrics.density * n + .5f).toInt()
    fun sp(n: Int) = android.util.TypedValue.applyDimension(
        android.util.TypedValue.COMPLEX_UNIT_SP, n.toFloat(), resources.displayMetrics).toInt()

    @Suppress("DEPRECATION")
    internal fun styleBars(edgeToEdge: Boolean) {
        val secondaryPage = this is Agenda && currentPage != null
        val extend = edgeToEdge || secondaryPage
        if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = !extend
        if (Build.VERSION.SDK_INT < 35) {
            window.statusBarColor = Color.TRANSPARENT
            if (Build.VERSION.SDK_INT >= 29) window.isStatusBarContrastEnforced = false
            window.navigationBarColor = when {
                !extend -> paper
                Build.VERSION.SDK_INT >= 30 || secondaryPage -> Color.TRANSPARENT
                else -> paper
            }
            if (Build.VERSION.SDK_INT >= 28) {
                window.attributes = window.attributes.apply {
                    layoutInDisplayCutoutMode = if (extend) WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                        else WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT
                }
            }
        }
        if (Build.VERSION.SDK_INT >= 30) {
            val status = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
            val nav = WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            val appearance = if (dark) 0 else status or nav
            window.insetsController?.setSystemBarsAppearance(appearance, status or nav)
        } else {
            val status = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            val nav = View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            val decor = window.decorView
            val behindNavigation = View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            val layout = (decor.systemUiVisibility and behindNavigation.inv()) or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or (if (secondaryPage) behindNavigation else 0)
            decor.systemUiVisibility = (layout and (status or nav).inv()) or
                (if (dark) 0 else status or nav)
        }
    }

    internal fun pageGutter(width: Int, left: Int, right: Int, modal: Boolean = false) =
        maxOf(0, (width - left - right - dp(if (modal) 580 else 680)) / 2)

    protected fun View.plannerInsets(apply: (Int, Int, Int, Int) -> Unit) = plannerInsets(null, apply)

    protected fun View.plannerInsets(followInput: (() -> Boolean)?, apply: (Int, Int, Int, Int) -> Unit) {
        // Insets can arrive before the first measure, especially in multi-window mode.
        addOnLayoutChangeListener { view, l, _, r, _, oldL, _, oldR, _ ->
            if (r - l != oldR - oldL && maxOf(r - l, oldR - oldL) > dp(680)) view.requestApplyInsets()
        }
        setOnApplyWindowInsetsListener { v, i ->
            val width = v.width.takeIf { it > 0 } ?: dp(resources.configuration.screenWidthDp)
            fun applySafeArea(left: Int, top: Int, right: Int, bottom: Int) {
                val gutter = pageGutter(width, left, right)
                apply(gutter + left, top, gutter + right, bottom)
            }
            @Suppress("DEPRECATION")
            if (Build.VERSION.SDK_INT >= 30) {
                val ime = if (followInput?.invoke() == true) WindowInsets.Type.ime() else 0
                val safe = i.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or ime)
                applySafeArea(safe.left, safe.top, safe.right, safe.bottom)
            } else applySafeArea(i.systemWindowInsetLeft, i.systemWindowInsetTop, i.systemWindowInsetRight, i.systemWindowInsetBottom)
            i
        }
    }

    // Center the icon and caption as one group inside the full-width touch target.
    internal fun barButton(title: String, symbol: Int, fill: Int, tint: Int, action: () -> Unit) =
        row().apply {
            gravity = Gravity.CENTER
            controlSurface(fill, outlined = fill == card || fill == secondary, compact = true)
            pad(if (title == Design.addToInbox) 14 else 6, 8)
            minimumHeight = dp(Design.mobileTarget)
            accessibilityDelegate = buttonRole
            contentDescription = title
            buttonFocus(tint)
            isFocusable = true
            setOnClickListener { action() }
            square(ImageView(this@Surfaces).apply {
                setImageDrawable(icon(symbol, tint))
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, Design.mobileIcon)
            add(label(title, 15, tint).apply {
                if (Build.VERSION.SDK_INT >= 29) breakStrategy = android.graphics.text.LineBreaker.BREAK_STRATEGY_BALANCED
                gravity = Gravity.CENTER
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, gap = 5)
        }

    fun column() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }

    fun progressIndicator() = ProgressBar(this, null, android.R.attr.progressBarStyleSmall).apply {
        indeterminateTintList = android.content.res.ColorStateList.valueOf(accent)
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun row() = LinearLayout(this).apply {
        gravity = Gravity.CENTER_VERTICAL
        // Weighted children only need their final width. Baseline measurement
        // forces an extra unconstrained pass through each nested task body.
        isBaselineAligned = false
    }

    // LinearLayout only lines up text baselines with TOP or BOTTOM gravity.
    fun textRow() = LinearLayout(this).apply { gravity = Gravity.TOP or Gravity.START }

    fun View.pad(x: Int, y: Int = x) = setPadding(dp(x), dp(y), dp(x), dp(y))

    fun shape(fill: Int, radius: Int, border: Int = 0) =
        GradientDrawable().apply {
            setColor(fill)
            cornerRadius = dp(radius).toFloat()
            if (border != 0) setStroke(dp(1), border)
        }

    fun controlFace(fill: Int, radius: Int = 24, outlined: Boolean = fill == secondary) =
        shape(fill, radius, if (outlined) edge else 0).apply { if (outlined) alpha = 235 }

    fun View.controlSurface(fill: Int, radius: Int = 24, outlined: Boolean = fill == secondary, compact: Boolean = this is TextView) {
        isSoundEffectsEnabled = false
        val face = controlFace(fill, radius, outlined)
        // Leave the full 48 dp hit area around the smaller capsule.
        background = if (compact && radius == 24 && fill != Color.TRANSPARENT)
            InsetDrawable(face, 0, dp(3), 0, dp(3)) else face
    }

    fun View.arrive() {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        alpha = .5f
        animate().alpha(1f).setDuration(Design.arrivalMs.toLong()).start()
    }

    fun LinearLayout.add(v: View, weight: Float = 0f, gap: Int = 0, endGap: Int = 0) {
        val w = if (orientation == LinearLayout.VERTICAL) -1 else if (weight > 0f) 0 else -2
        addView(
            v,
            LinearLayout.LayoutParams(w, -2, weight).apply {
                if (orientation == LinearLayout.VERTICAL) topMargin = dp(gap)
                else marginStart = dp(gap)
                if (endGap > 0) marginEnd = dp(endGap)
            },
        )
    }

    fun LinearLayout.square(view: View, size: Int, gap: Int = 0) {
        addView(
            view,
            LinearLayout.LayoutParams(dp(size), dp(size)).apply {
                marginStart = dp(gap)
                gravity = Gravity.CENTER
            },
        )
    }

    fun LinearLayout.divider(opacity: Float = 1f) {
        addView(View(this@Surfaces).apply {
            setBackgroundColor(stroke)
            alpha = opacity
        }, LinearLayout.LayoutParams(-1, dp(1)))
    }

    val regular by lazy { resources.getFont(R.font.google_sans_400) }
    fun label(value: String, size: Int = 15, color: Int = ink) =
        TextView(this).apply {
            text = value
            textSize = size.toFloat()
            setTextColor(color)
            includeFontPadding = false
            typeface = regular
            if (size == Design.metadata) fontFeatureSettings = "tnum"
        }

    // Natural timer transitions have their own cues, independent of task completion.
    internal fun View.phaseHaptic(kind: String) {
        performHapticFeedback(
            when (kind) {
                "complete" -> if (android.os.Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM
                    else HapticFeedbackConstants.LONG_PRESS
                "break" -> HapticFeedbackConstants.CONTEXT_CLICK
                else -> HapticFeedbackConstants.VIRTUAL_KEY
            }
        )
    }

    val buttonRole = object : View.AccessibilityDelegate() {
        override fun onInitializeAccessibilityNodeInfo(
            host: View, info: android.view.accessibility.AccessibilityNodeInfo,
        ) {
            super.onInitializeAccessibilityNodeInfo(host, info)
            info.className = Button::class.java.name
        }
    }

    // Keep the stroke inside the rounded parent without changing layout.
    fun focusOutline(color: Int, radius: Int): InsetDrawable {
        val inset = 3
        val outline = shape(Color.TRANSPARENT, radius - inset).apply { setStroke(dp(2), color) }
        return InsetDrawable(outline, dp(inset))
    }

    fun View.buttonFocus(color: Int, radius: Int = 24) {
        isSoundEffectsEnabled = false
        defaultFocusHighlightEnabled = false
        if (isFocused) foreground = focusOutline(color, radius)
        setOnFocusChangeListener { view, focused ->
            view.foreground = if (focused) focusOutline(color, radius) else null
        }
    }

    fun button(value: String, bg: Int = secondary, fg: Int = ink, action: () -> Unit) =
        label(value, 15, fg).apply {
            accessibilityDelegate = buttonRole
            gravity = Gravity.CENTER
            minHeight = dp(Design.mobileTarget)
            minWidth = dp(Design.mobileTarget)
            controlSurface(bg)
            pad(14, 8)
            buttonFocus(fg)
            isFocusable = true
            setOnClickListener { action() }
        }

    fun icon(id: Int, tint: Int) = getDrawable(id)!!.mutate().apply { setTint(tint) }

    fun TextView.leading(id: Int, tint: Int, gap: Int = 8) {
        setCompoundDrawablesRelativeWithIntrinsicBounds(icon(id, tint), null, null, null)
        compoundDrawablePadding = dp(gap)
    }

    fun iconButton(id: Int, description: String, bg: Int, fg: Int, action: () -> Unit) =
        ImageButton(this).apply {
            controlSurface(bg)
            // Keep the drawable at its intrinsic size inside the full touch target.
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setImageDrawable(icon(id, fg))
            contentDescription = description
            tooltipText = description
            minimumHeight = dp(Design.mobileTarget)
            minimumWidth = dp(Design.mobileTarget)
            pad(0)
            buttonFocus(fg)
            setOnClickListener { action() }
        }

    fun field(h: String, value: String = "") =
        EditText(this).apply {
            hint = h
            setText(value)
            typeface = regular
            setSingleLine()
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            includeFontPadding = false
            setTextColor(ink)
            setHintTextColor(muted)
            background = StateListDrawable().apply {
                addState(intArrayOf(android.R.attr.state_focused), shape(paper, Design.fieldRadius, accent))
                addState(intArrayOf(), shape(paper, Design.fieldRadius, edge))
            }
            pad(12, 8)
            textSize = 16f
            minimumHeight = dp(52)
        }

    fun chooseDate(d: LocalDate, change: (LocalDate) -> Unit) =
        DatePickerDialog(
                this,
                { _, y, m, n -> change(LocalDate.of(y, m + 1, n)) },
                d.year,
                d.monthValue - 1,
                d.dayOfMonth,
            )
            .show()

    /** Retain the system choice list, button stacking, accessibility and Back behavior. */
    fun prompt(title: String) = AlertDialog.Builder(this).setCustomTitle(
        label(title, Design.summaryTitle).apply {
            setPadding(dp(22), dp(20), dp(22), dp(8))
            maxLines = 3
            ellipsize = android.text.TextUtils.TruncateAt.END
            if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
        }
    )

    // Floating system dialogs own their window insets and button layout. Fade overflowing
    // choices and messages into that surface without adding the activity's safe area again.
    private fun ViewGroup.dialogEdges() {
        val gap = dp(10)
        clipToPadding = false
        setPadding(paddingLeft, maxOf(gap, paddingTop), paddingRight, maxOf(gap, paddingBottom))
        isVerticalFadingEdgeEnabled = true
        setFadingEdgeLength(gap)
    }

    fun AlertDialog.Builder.present(destructive: Boolean = false) {
        val dialog = create()
        prompts.add(dialog)
        dialog.setOnDismissListener { prompts.remove(dialog) }
        dialog.window?.apply {
            setBackgroundDrawable(InsetDrawable(shape(card, Design.bannerRadius, edge), dp(12)))
            // These prompts never edit text. Keep choices centered while the
            // editor keyboard underneath is sliding away.
            setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        }
        dialog.show()
        dialog.listView?.apply {
            isSoundEffectsEnabled = false
            selector = shape(secondary, 12)
            dialogEdges()
        }
        dialog.findViewById<TextView>(android.R.id.message)?.apply {
            typeface = regular
            setTextColor(muted)
            textSize = 15f
            (parent as? ScrollView)?.dialogEdges()
        }
        fun style(which: Int, color: Int) {
            dialog.getButton(which)?.apply {
                isAllCaps = false
                typeface = regular
                letterSpacing = 0f
                setTextColor(color)
                minHeight = dp(Design.mobileTarget)
                controlSurface(Color.TRANSPARENT)
                buttonFocus(color)
                pad(14, 8)
            }
        }
        style(AlertDialog.BUTTON_NEGATIVE, if (destructive) accent else muted)
        style(AlertDialog.BUTTON_POSITIVE, if (destructive) danger else accent)
    }

    fun pageBack(back: () -> Unit) = iconButton(R.drawable.back, "Back", Color.TRANSPARENT, ink, back).apply {
        if (resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL) rotation = 180f
    }

    fun sheetAction(action: String, close: () -> Unit) =
        button(action, Color.TRANSPARENT, muted, close).apply { pad(6, 4) }

    fun sheetHeader(title: String, action: View) = row().apply {
        add(label(title, Design.summaryTitle).apply {
            paint.isFakeBoldText = true
            if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
            maxLines = if (compactHeight) 2 else 3
            ellipsize = android.text.TextUtils.TruncateAt.END
        }, 1f)
        add(action, gap = 8)
    }

    fun pageHeader(title: CharSequence, action: View? = null, back: () -> Unit) = row().apply {
        square(pageBack(back), Design.mobileTarget)
        add(label("", 24).apply {
            text = title
            paint.isFakeBoldText = true
            letterSpacing = -.015f
            if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
            maxLines = 2
            setAutoSizeTextTypeUniformWithConfiguration(16, 24, 1, android.util.TypedValue.COMPLEX_UNIT_SP)
            ellipsize = android.text.TextUtils.TruncateAt.END
        }, 1f)
        if (action is ImageButton) {
            square(action, Design.mobileTarget)
            setPaddingRelative(0, 0, dp(Design.mobileGutter - 15), 0)
        } else {
            if (action != null) add(action, gap = 6)
            setPaddingRelative(0, 0, dp(Design.mobileGutter), 0)
        }
    }
}

/** Save stays in the header while the form scrolls above the keyboard. */
internal fun Agenda.formPage(
    name: String,
    body: LinearLayout,
    dismissed: () -> Unit = {},
    confirmDiscard: (() -> Boolean)? = null,
    focus: EditText? = null,
    saveLabel: String = "Save",
    error: TextView? = null,
    modal: Boolean = false,
    save: ((PlannerPage) -> Unit)? = null,
): PlannerPage {
    val page = object : PlannerPage(this, if (modal) Presentation.Sheet else Presentation.Page) {
        override fun cancel() {
            if (fieldAction?.isEnabled == false) return
            if (confirmDiscard?.invoke() != true) return super.cancel()
            prompt(Design.discardChanges)
                .setNegativeButton(Design.keepEditing, null)
                .setPositiveButton("Discard") { _, _ -> dismiss() }
                .present(destructive = true)
        }
    }
    page.onClosed = dismissed
    val done = save?.let { submit ->
        val action = button(saveLabel, actionFill, Color.WHITE) { submit(page) }
        page.fieldAction = action
        // Overlay the progress indicator so slow writes never move the other controls.
        FrameLayout(this).apply {
            addView(action, FrameLayout.LayoutParams(-2, -2))
            val spinner = progressIndicator().apply { visibility = View.GONE }
            addView(spinner, FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER))
            action.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            page.showProgress = { message ->
                action.contentDescription = message
                action.alpha = if (message == null) 1f else .5f
                val animate = message != null && ValueAnimator.areAnimatorsEnabled()
                if (animate) action.alpha = 0f
                spinner.visibility = if (animate) View.VISIBLE else View.GONE
            }
        }
    }
    val content = column().apply {
        // Leave room for a full input row above a landscape keyboard.
        pad(0, if (!modal) headerInset else if (compactHeight) 4 else 14)
        if (modal) {
            val stacked = resources.configuration.run {
                (screenWidthDp < 500 && fontScale > 1.3f) || (screenWidthDp < 350 && name == Design.focusDuration)
            }
            if (stacked) add(label(name, Design.summaryTitle).apply { pad(Design.mobileGutter, 0) })
            add(row().apply {
                pad(Design.mobileGutter, 0)
                add(button("Cancel", Color.TRANSPARENT, muted, page::cancel).apply { pad(3, 5) })
                if (stacked) add(Space(this@formPage), 1f)
                else add(label(name, Design.taskTitle).apply {
                    gravity = Gravity.CENTER
                    paint.isFakeBoldText = true
                }, 1f)
                if (done != null) add(done)
            })
        } else add(pageHeader(name, done, page::cancel))
        // Leave submission errors visible with the keyboard open.
        if (error != null) add(error.apply { pad(Design.mobileGutter, 0) }, gap = 6)
        addView(
            PageScroll(this@formPage).apply {
                pad(Design.mobileGutter, 0)
                addView(body)
            },
            LinearLayout.LayoutParams(-1, -2).apply {
                topMargin = dp(if (compactHeight) 4 else 14)
            },
        )
    }
    page.install(content, focus)
    page.show()
    return page
}
