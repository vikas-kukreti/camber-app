package app.focuscore.planner

import android.animation.ValueAnimator
import android.app.Activity
import android.app.DatePickerDialog
import android.app.Dialog
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.view.*
import android.widget.*
import java.time.LocalDate

/** Shared native controls for the planner and its sheets. */
abstract class Surfaces : Activity() {
    val app
        get() = application as DayApp

    private var activeSheet: Dialog? = null

    override fun onDestroy() {
        activeSheet?.dismiss()
        activeSheet = null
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

    fun row() = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }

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
                shape(fill, radius, border),
                shape(Color.WHITE, radius),
            )
    }

    fun View.arrive() {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        alpha = .5f
        translationY = dp(7).toFloat()
        animate().alpha(1f).translationY(0f).setDuration(190).start()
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

    fun button(value: String, bg: Int = mint, fg: Int = accent, action: () -> Unit) =
        label(value, 15, fg, true).apply {
            gravity = Gravity.CENTER
            minHeight = dp(Design.mobileTarget)
            minWidth = dp(Design.mobileTarget)
            pad(14, 8)
            feedback(bg)
            isFocusable = true
            setOnClickListener { action() }
        }

    fun icon(id: Int, tint: Int) = getDrawable(id)!!.mutate().apply { setTint(tint) }

    fun TextView.leading(id: Int, tint: Int, gap: Int = 8) {
        setCompoundDrawablesWithIntrinsicBounds(icon(id, tint), null, null, null)
        compoundDrawablePadding = dp(gap)
    }

    fun iconButton(id: Int, description: String, bg: Int, fg: Int, action: () -> Unit) =
        ImageButton(this).apply {
            setImageDrawable(icon(id, fg))
            contentDescription = description
            minimumHeight = dp(Design.mobileTarget)
            minimumWidth = dp(Design.mobileTarget)
            pad(0)
            feedback(bg)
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
            background = shape(paper, 14)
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

    /** Keep actions outside the scrollable form, including with a short screen and the IME open. */
    fun sheet(
        name: String,
        body: LinearLayout,
        dismissed: () -> Unit = {},
        confirmDiscard: (() -> Boolean)? = null,
        save: ((Dialog, View) -> Unit)? = null,
    ): Dialog {
        val dialog = object : Dialog(this) {
            override fun cancel() {
                if (confirmDiscard?.invoke() != true) return super.cancel()
                android.app.AlertDialog.Builder(this@Surfaces)
                    .setTitle(Design.discardChanges)
                    .setNegativeButton(Design.keepEditing, null)
                    .setPositiveButton("Discard") { _, _ -> dismiss() }
                    .show()
            }
        }
        activeSheet = dialog
        dialog.setOnDismissListener {
            if (activeSheet === dialog) {
                activeSheet = null
                dismissed()
            }
        }
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
        val content =
            column().apply {
                pad(18, 14)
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
                            add(label(name, 17, ink, true).apply { gravity = Gravity.CENTER }, 1f)
                            val done = button("Save", forest, Color.WHITE) {}
                            done.tag = "save"
                            done.setOnClickListener { save(dialog, done) }
                            add(done)
                        }
                    }
                )
                addView(
                    ScrollView(this@Surfaces).apply {
                        isVerticalScrollBarEnabled = false
                        addView(body)
                    },
                    LinearLayout.LayoutParams(-1, -2, 1f).apply { topMargin = dp(14) },
                )
            }
        dialog.setContentView(content)
        dialog.setCanceledOnTouchOutside(true)
        dialog.window?.apply {
            setGravity(Gravity.BOTTOM)
            setBackgroundDrawable(
                shape(card, 26).apply {
                    val r = dp(26).toFloat()
                    cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
                }
            )
            setDimAmount(.34f)
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
            setLayout(minOf(resources.displayMetrics.widthPixels, dp(580)), -2)
        }
        dialog.show()
        content.arrive()
        return dialog
    }
}
