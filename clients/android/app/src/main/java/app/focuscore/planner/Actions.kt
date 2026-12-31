package app.focuscore.planner

import android.animation.ObjectAnimator
import android.animation.PropertyValuesHolder
import android.animation.StateListAnimator
import android.graphics.Color
import android.os.Build
import android.view.Gravity
import android.view.View
import android.view.animation.PathInterpolator
import android.widget.EditText
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout

/** The default button is secondary. Text-only actions retain the same target and focus ring. */
internal fun Surfaces.button(value: String, bg: Int = secondary, fg: Int = ink, action: () -> Unit) =
    label(value, Design.actionLabelSize, fg).apply {
        gravity = Gravity.CENTER
        minHeight = dp(Design.mobileTarget)
        minWidth = dp(Design.mobileTarget)
        controlSurface(bg)
        pad(14, Design.controlGap)
        actionTarget(fg, action = action)
    }

internal fun Surfaces.primaryButton(value: String, action: () -> Unit) =
    button(value, actionFill, Color.WHITE, action)

internal fun Surfaces.textButton(value: String, tint: Int = accent, action: () -> Unit) =
    button(value, Color.TRANSPARENT, tint, action)

internal fun Surfaces.iconButton(
    id: Int, description: String, bg: Int = Color.TRANSPARENT, fg: Int = ink, action: () -> Unit,
) = ImageButton(this).apply {
    controlSurface(bg)
    // Keep the native ImageButton role and intrinsic glyph size inside the full target.
    scaleType = ImageView.ScaleType.CENTER_INSIDE
    setImageDrawable(icon(id, fg))
    describe(description)
    minimumHeight = dp(Design.mobileTarget)
    minimumWidth = dp(Design.mobileTarget)
    pad(0)
    buttonFocus(fg)
    setOnClickListener { action() }
}

internal fun View.describe(name: CharSequence) {
    contentDescription = name
    tooltipText = name
}

internal fun View.actionEnabled(enabled: Boolean, disabledAlpha: Float = .5f) {
    isEnabled = enabled
    alpha = if (enabled) 1f else disabledAlpha
}

internal fun Surfaces.navigationButton(
    name: String, forward: Boolean, tint: Int = ink, action: () -> Unit,
) = iconButton(R.drawable.back, name, fg = tint, action = action).apply {
    if (forward != (resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL)) rotation = 180f
}

internal fun Surfaces.symbol(id: Int, tint: Int) = ImageView(this).apply {
    setImageDrawable(icon(id, tint))
    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
}

internal fun Surfaces.disclosure(tint: Int = muted) = symbol(R.drawable.back, tint).apply {
    if (resources.configuration.layoutDirection != View.LAYOUT_DIRECTION_RTL) rotation = 180f
}

/** Two independent targets share a backdrop. An optional input takes the remaining space. */
internal fun Agenda.floatingControls(leading: View, trailing: View, input: EditText? = null) = row().apply {
    val radius = Design.mobileTarget / 2
    background = floatingSurface(card, radius)
    square(leading, Design.mobileTarget)
    if (input != null) {
        add(input, 1f)
        input.setOnFocusChangeListener { _, focused ->
            // Trace the plate edge itself so the idle hairline is covered.
            foreground = if (focused) focusOutline(accent, radius, inset = 0) else null
            requestApplyInsets()
        }
    }
    square(trailing, Design.mobileTarget)
}

/** The dock and timer move the glyph and text independently while the target stays intact. */
@android.annotation.SuppressLint("ViewConstructor")
internal class SymbolButton(
    host: Surfaces, title: String, icon: Int, tint: Int, size: Int, gap: Int, action: () -> Unit,
) : LinearLayout(host) {
    val glyph = host.symbol(icon, tint)
    val caption = host.label(title, size, tint)

    init {
        gravity = Gravity.CENTER
        isBaselineAligned = false
        contentDescription = title
        caption.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        with(host) {
            actionTarget(tint, action = action)
            square(glyph, Design.mobileIcon)
            add(caption, gap = gap)
        }
    }
}

internal fun Surfaces.barButton(
    title: String, icon: Int, fill: Int = accent, tint: Int = paper, action: () -> Unit,
) = SymbolButton(this, title, icon, tint, Design.actionLabelSize, 5, action).apply {
    controlSurface(fill, outlined = fill == secondary, compact = true)
    pad(6, Design.controlGap)
    caption.gravity = Gravity.CENTER
    if (Build.VERSION.SDK_INT >= 29) caption.breakStrategy = android.graphics.text.LineBreaker.BREAK_STRATEGY_BALANCED
    focusPress()
}

internal fun View.focusPress(pressedScale: Float = .98f) {
    fun scale(factor: Float) = ObjectAnimator.ofPropertyValuesHolder(this,
        PropertyValuesHolder.ofFloat(View.SCALE_X, factor),
        PropertyValuesHolder.ofFloat(View.SCALE_Y, factor),
    ).apply {
        duration = Design.pressMs.toLong()
        interpolator = PathInterpolator(.32f, .72f, 0f, 1f)
    }
    stateListAnimator = StateListAnimator().apply {
        addState(intArrayOf(android.R.attr.state_pressed), scale(pressedScale))
        addState(intArrayOf(), scale(1f))
    }
}
