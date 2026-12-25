package app.focuscore.planner

import android.animation.ValueAnimator
import android.app.Activity
import android.app.AlertDialog
import android.app.DatePickerDialog
import android.app.Dialog
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.RippleDrawable
import android.graphics.drawable.StateListDrawable
import android.view.*
import android.widget.*
import java.time.LocalDate

/** Shared native controls for the planner and its sheets. */
abstract class Surfaces : Activity() {
    override fun attachBaseContext(base: android.content.Context) {
        super.attachBaseContext(base)
        val scale = base.resources.configuration.fontScale
        val bounded = scale.coerceIn(0.9f, 2f)
        if (bounded != scale) applyOverrideConfiguration(Configuration().apply { fontScale = bounded })
    }

    val app
        get() = application as DayApp

    private val sheets = mutableSetOf<Dialog>()
    private var opening: LinearLayout? = null
    private val showOpening: () -> Unit = {
        if (app.view != null) clearOpening()
        else opening?.apply {
            removeAllViews()
            val issue = app.openError
            if (issue == null) add(label(Design.openingPlan, 16, muted).apply { gravity = Gravity.CENTER })
            else {
                add(label(Design.openFailed, Design.summaryTitle, ink, true).apply { gravity = Gravity.CENTER })
                add(label(issue, 15, muted).apply { gravity = Gravity.CENTER }, gap = 8)
                addView(button(Design.retry, forest, Color.WHITE, app::retryOpen),
                    LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(12) })
            }
        }
    }

    override fun onStart() {
        super.onStart()
        if (app.view != null) return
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
        sheets.toList().asReversed().forEach {
            if (it is PlannerDialog) it.dismissNow() else it.dismiss()
        }
        sheets.clear()
        super.onDestroy()
    }

    val dark by lazy {
        resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
    }

    val ink by lazy { Design.ink(dark) }
    val muted by lazy { Design.muted(dark) }
    val paper by lazy { Design.canvas(dark) }
    val card by lazy { Design.surface(dark) }
    val stroke by lazy { Design.divider(dark) }
    val mint by lazy { Design.selection(dark) }
    val accent by lazy { if (dark) lime else forest }
    val forest by lazy { getColor(R.color.primary) }
    val lime by lazy { getColor(R.color.highlight) }
    val danger by lazy { Design.danger(dark) }

    fun dp(n: Int) = (resources.displayMetrics.density * n + .5f).toInt()

    fun column() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }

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

    fun View.feedback(fill: Int, radius: Int = 24, border: Int = 0) {
        background =
            RippleDrawable(
                ColorStateList.valueOf(if (dark || fill == forest) 0x30ffffff else 0x200c4a40),
                if (fill == Color.TRANSPARENT && border == 0) null else shape(fill, radius, border),
                shape(Color.WHITE, radius),
            )
    }

    fun View.arrive() {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        alpha = .5f
        animate().alpha(1f).setDuration(Design.arrivalMs.toLong()).start()
    }

    fun LinearLayout.add(v: View, weight: Float = 0f, gap: Int = 0) {
        val w = if (orientation == LinearLayout.VERTICAL) -1 else if (weight > 0f) 0 else -2
        addView(
            v,
            LinearLayout.LayoutParams(w, -2, weight).apply {
                if (orientation == LinearLayout.VERTICAL) topMargin = dp(gap)
                else marginStart = dp(gap)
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

    fun LinearLayout.divider(inset: Int = 0) {
        addView(
            View(this@Surfaces).apply { setBackgroundColor(stroke) },
            LinearLayout.LayoutParams(-1, dp(1)).apply { marginStart = dp(inset) },
        )
    }

    private val headline by lazy { resources.getFont(R.font.manrope_800) }
    private val semibold by lazy { resources.getFont(R.font.manrope_600) }

    fun label(value: String, size: Int = 15, color: Int = ink, bold: Boolean = false) =
        TextView(this).apply {
            text = value
            textSize = size.toFloat()
            setTextColor(color)
            includeFontPadding = false
            if (bold) typeface = if (size >= Design.summaryTitle) headline else semibold
            if (size >= Design.emptyTitle) letterSpacing = -.025f
            if (size == Design.metadata) fontFeatureSettings = "tnum"
        }

    // Keep press, arrival and completion feedback local to the view that changed.
    internal fun View.tap() {
        performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
    }

    internal fun View.confirm() {
        performHapticFeedback(
            if (android.os.Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM
            else HapticFeedbackConstants.LONG_PRESS
        )
    }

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

    // The ripple alone barely changes the fill when navigating with Tab.
    fun View.buttonFocus(color: Int, radius: Int = 24) {
        defaultFocusHighlightEnabled = false
        setOnFocusChangeListener { view, focused ->
            view.foreground = if (focused) focusOutline(color, radius) else null
        }
    }

    fun button(value: String, bg: Int = mint, fg: Int = accent, action: () -> Unit) =
        label(value, 15, fg, true).apply {
            accessibilityDelegate = buttonRole
            gravity = Gravity.CENTER
            minHeight = dp(Design.mobileTarget)
            minWidth = dp(Design.mobileTarget)
            pad(14, 8)
            feedback(bg)
            buttonFocus(fg)
            isFocusable = true
            setOnClickListener { action() }
        }

    fun icon(id: Int, tint: Int) = getDrawable(id)!!.mutate().apply { setTint(tint) }

    fun TextView.leading(id: Int, tint: Int, gap: Int = 8) {
        setCompoundDrawablesWithIntrinsicBounds(icon(id, tint), null, null, null)
        compoundDrawablePadding = dp(gap)
    }

    fun iconButton(id: Int, description: String, bg: Int, fg: Int, action: () -> Unit) =
        iconControl(id, description, fg, action).apply { feedback(bg) }

    // A phase change replaces the control before a ripple can finish. Use the
    // existing circle's fill for immediate feedback, even on the first press.
    fun phaseButton(id: Int, description: String, bg: Int, fg: Int, action: () -> Unit) =
        iconControl(id, description, fg, action).apply {
            val blend = android.animation.ArgbEvaluator()
            val colors = ColorStateList(
                arrayOf(intArrayOf(android.R.attr.state_pressed), intArrayOf(android.R.attr.state_hovered), intArrayOf()),
                intArrayOf(blend.evaluate(.18f, bg, fg) as Int, blend.evaluate(.09f, bg, fg) as Int, bg),
            )
            background = shape(bg, 24).apply { setColor(colors) }
        }

    private fun iconControl(id: Int, description: String, fg: Int, action: () -> Unit) =
        ImageButton(this).apply {
            setImageDrawable(icon(id, fg))
            contentDescription = description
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
            setSingleLine()
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            includeFontPadding = false
            setTextColor(ink)
            setHintTextColor(muted)
            background = StateListDrawable().apply {
                addState(intArrayOf(android.R.attr.state_focused), shape(paper, Design.fieldRadius, accent))
                addState(intArrayOf(), shape(paper, Design.fieldRadius))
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
        label(title, Design.summaryTitle, ink, true).apply {
            setPadding(dp(22), dp(20), dp(22), dp(8))
            maxLines = 3
            ellipsize = android.text.TextUtils.TruncateAt.END
            if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
        }
    )

    fun AlertDialog.Builder.present(destructive: Boolean = false) {
        val dialog = create()
        sheets.add(dialog)
        dialog.setOnDismissListener { sheets.remove(dialog) }
        dialog.window?.apply {
            setBackgroundDrawable(InsetDrawable(shape(card, Design.bannerRadius), dp(12)))
            // These prompts never edit text. Keep choices centered while the
            // editor keyboard underneath is sliding away.
            setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        }
        dialog.show()
        dialog.findViewById<TextView>(android.R.id.message)?.apply {
            setTextColor(muted)
            textSize = 15f
        }
        fun style(which: Int, color: Int) {
            dialog.getButton(which)?.apply {
                isAllCaps = false
                typeface = semibold
                setTextColor(color)
                minHeight = dp(Design.mobileTarget)
                feedback(Color.TRANSPARENT)
                pad(14, 8)
            }
        }
        style(AlertDialog.BUTTON_NEGATIVE, if (destructive) accent else muted)
        style(AlertDialog.BUTTON_POSITIVE, if (destructive) danger else accent)
    }

    fun sheetBackground() = shape(card, Design.bannerRadius).apply {
        val r = dp(Design.bannerRadius).toFloat()
        cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
    }

    /** Keep actions outside the scrollable form, including with a short screen and the IME open. */
    fun sheet(
        name: String,
        body: LinearLayout,
        dismissed: () -> Unit = {},
        confirmDiscard: (() -> Boolean)? = null,
        focus: EditText? = null,
        saveLabel: String = "Save",
        error: TextView? = null,
        save: ((PlannerDialog, View) -> Unit)? = null,
    ): PlannerDialog {
        val dialog = object : PlannerDialog(this) {
            override fun cancel() {
                if (fieldAction?.isEnabled == false) return
                if (confirmDiscard?.invoke() != true) return super.cancel()
                prompt(Design.discardChanges)
                    .setNegativeButton(Design.keepEditing, null)
                    .setPositiveButton("Discard") { _, _ -> dismiss() }
                    .present(destructive = true)
            }
        }
        sheets.add(dialog)
        dialog.setOnDismissListener {
            if (sheets.remove(dialog)) dismissed()
        }
        dialog.setTitle(name)
        val content =
            column().apply {
                pad(Design.mobileGutter, 14)
                val stacked = save != null && resources.configuration.fontScale > 1.3f
                if (stacked) add(label(name, Design.summaryTitle, ink, true))
                add(
                    row().apply {
                        if (save == null) {
                            add(label(name, Design.summaryTitle, ink, true), 1f)
                            add(
                                button("Done", card, accent) { dialog.dismiss() }
                                    .apply { pad(4, 5) }
                            )
                        } else {
                            add(
                                button("Cancel", card, muted) { dialog.cancel() }
                                    .apply { pad(3, 5) }
                            )
                            if (stacked) add(Space(this@Surfaces), 1f)
                            else add(label(name, Design.taskTitle, ink, true).apply { gravity = Gravity.CENTER }, 1f)
                            val done = button(saveLabel, forest, Color.WHITE) {}
                            done.tag = "save"
                            // A rejected submission must leave the field ready for correction.
                            dialog.fieldAction = done
                            done.setOnClickListener { save(dialog, done) }
                            add(done)
                        }
                    }
                )
                // Keep submission errors beside Save even when the keyboard
                // leaves only a small part of the scrolling form visible.
                if (error != null) add(error, gap = 6)
                addView(
                    ScrollView(this@Surfaces).apply {
                        isVerticalScrollBarEnabled = false
                        addView(body)
                    },
                    LinearLayout.LayoutParams(-1, -2, 1f).apply { topMargin = dp(14) },
                )
            }
        content.background = sheetBackground()
        dialog.install(content, focus = focus)
        dialog.show()
        return dialog
    }
}
