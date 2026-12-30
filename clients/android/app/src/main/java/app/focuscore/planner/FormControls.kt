package app.focuscore.planner

import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.StateListDrawable
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.Switch
import android.widget.TextView
import kotlin.math.ceil

internal fun Surfaces.field(hintText: String, value: String = "") = EditText(this).apply {
    hint = hintText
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
    pad(12, Design.controlGap)
    textSize = Design.sectionTitle.toFloat()
    minimumHeight = dp(52)
}

internal fun Surfaces.sentenceField(hint: String, multiline: Boolean = false) = field(hint).apply {
    val sentence = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
    if (multiline) {
        setSingleLine(false)
        inputType = sentence or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN
        gravity = Gravity.START or Gravity.TOP
        minLines = 2
    } else inputType = sentence
    typeface = regular
}

/** Keep both targets fixed. Grow the field for the largest duration before fitting
 * its type to the space left by the sheet, independent of the current value. */
internal fun Surfaces.durationStepper(less: View, input: EditText, more: View): LinearLayout {
    input.textSize = 38f
    input.fontFeatureSettings = "tnum"
    val requested = input.textSize
    val sample = Paint(input.paint)
    val clearance = dp(8) + input.compoundPaddingLeft + input.compoundPaddingRight
    val required = ceil(sample.measureText("1440")).toInt() + clearance
    val preferred = maxOf(dp(128), required)
    val gap = Design.groupActionGap
    val sides = 2 * (dp(Design.mobileTarget) + dp(gap))
    val field = column().apply {
        add(input)
        add(label("minutes", Design.metadata, muted).apply { gravity = Gravity.CENTER }, gap = 3)
    }
    return object : LinearLayout(this) {
        init {
            gravity = Gravity.CENTER
            isBaselineAligned = false
            square(less, Design.mobileTarget)
            add(field, gap = gap, endGap = gap)
            square(more, Design.mobileTarget)
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val available = if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) preferred
                else (MeasureSpec.getSize(widthMeasureSpec) - sides).coerceAtLeast(0)
            val width = minOf(preferred, available)
            if (field.layoutParams.width != width) {
                field.layoutParams.width = width
                var size = requested
                if (width < required) {
                    var low = 1
                    var high = requested.toInt()
                    while (low < high) {
                        val mid = (low + high + 1) / 2
                        sample.textSize = mid.toFloat()
                        if (sample.measureText("1440") <= width - clearance) low = mid else high = mid - 1
                    }
                    size = low.toFloat()
                }
                input.setTextSize(TypedValue.COMPLEX_UNIT_PX, size)
            }
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
}

internal fun Surfaces.choiceField(symbol: Int, disclose: Boolean = false, action: () -> Unit) =
    button("", paper, ink, action).apply {
        controlSurface(paper, Design.fieldRadius, outlined = true)
        setCompoundDrawablesRelativeWithIntrinsicBounds(icon(symbol, accent), null,
            if (disclose) icon(R.drawable.chevron, muted) else null, null)
        compoundDrawablePadding = dp(Design.controlGap)
        gravity = Gravity.START or Gravity.CENTER_VERTICAL
        textSize = Design.metadata.toFloat()
        pad(10, Design.controlGap)
    }

internal fun Surfaces.switchRow(title: String, checked: Boolean, size: Int = Design.sectionTitle) =
    Switch(this).apply {
        controlSurface(Color.TRANSPARENT)
        text = title
        typeface = regular
        setTextColor(ink)
        textSize = size.toFloat()
        isChecked = checked
        minHeight = dp(Design.mobileTarget)
        switchPadding = dp(Design.groupActionGap)
    }

/** Keep each target attached while a field, a saved preference or a remote update changes selection. */
internal class PresetGroup<T>(
    private val host: Surfaces,
    name: String,
    values: List<T>,
    compact: Boolean = false,
    label: (T) -> String,
    choose: (T) -> Unit,
) {
    // Reserve room for a four-digit custom estimate. Session labels include the unit.
    private val columns = host.resources.configuration.run {
        when {
            compact && fontScale > 1.6f -> 2
            compact && (fontScale > 1.15f || screenWidthDp < 400) -> 3
            !compact && values.size > 3 && fontScale > 1.3f && screenWidthDp < 500 -> 2
            else -> values.size
        }
    }
    val view = host.column().apply {
        contentDescription = name
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        accessibilityDelegate = object : View.AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                super.onInitializeAccessibilityNodeInfo(host, info)
                val rows = (values.size + columns - 1) / columns
                @Suppress("DEPRECATION")
                info.collectionInfo = AccessibilityNodeInfo.CollectionInfo.obtain(
                    rows, columns, false, AccessibilityNodeInfo.CollectionInfo.SELECTION_MODE_SINGLE)
            }
        }
    }
    private val buttons = with(host) {
        val rows = values.chunked(columns)
        buildMap {
            for (items in rows) {
                val line = row()
                view.add(line, gap = if (view.childCount == 0) 0 else 6)
                for (item in items) {
                    val choice = button(label(item), paper, ink) { choose(item) }
                    if (compact) {
                        choice.textSize = Design.metadata.toFloat()
                        choice.pad(0, 6)
                    } else {
                        choice.pad(2, 6)
                        choice.focusPress()
                    }
                    choice.controlSurface(paper, outlined = true)
                    line.add(choice, 1f, gap = if (line.childCount == 0) 0 else if (compact) 5 else 6)
                    put(item, choice)
                }
            }
        }
    }

    operator fun get(value: T) = buttons.getValue(value)

    fun select(value: T) = with(host) {
        for ((key, button) in buttons) {
            val selected = key == value
            if (button.isSelected == selected) continue
            button.isSelected = selected
            val tint = if (selected) Color.WHITE else ink
            button.controlSurface(if (selected) actionFill else paper, outlined = !selected)
            button.setTextColor(tint)
            button.buttonFocus(tint)
        }
    }
}

internal fun EditText.onEdit(action: (Editable) -> Unit) {
    addTextChangedListener(object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
        override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
        override fun afterTextChanged(s: Editable) = action(s)
    })
}

internal fun EditText.submitWithKeyboard(page: PlannerPage, flags: Int = EditorInfo.IME_FLAG_NO_FULLSCREEN) {
    imeOptions = EditorInfo.IME_ACTION_DONE or flags
    setOnEditorActionListener { _, action, event ->
        if (action != EditorInfo.IME_ACTION_DONE && event?.keyCode != KeyEvent.KEYCODE_ENTER)
            return@setOnEditorActionListener false
        if (event == null || event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
            val save = page.fieldAction
            if (save?.isEnabled == true) save.performClick()
        }
        true
    }
}

// EditText.error uses a separate popup that can land underneath the keyboard.
internal fun Surfaces.submissionError() =
    label("", Design.metadata, danger).apply {
        visibility = View.GONE
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }

internal fun Surfaces.validationFor(input: EditText): TextView {
    val message = submissionError()
    input.accessibilityDelegate = object : View.AccessibilityDelegate() {
        override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
            super.onInitializeAccessibilityNodeInfo(host, info)
            if (message.visibility == View.VISIBLE) {
                info.isContentInvalid = true
                info.error = message.text
            }
        }
    }
    message.clearWhenEditing(input)
    return message
}

internal fun TextView.clearWhenEditing(vararg fields: EditText) {
    fields.forEach { it.onEdit { visibility = View.GONE } }
}

internal fun TextView.rejected(page: PlannerPage, reason: String) {
    page.restoreControls()
    text = reason
    visibility = View.VISIBLE
}
