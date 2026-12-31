package app.focuscore.planner

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject

internal val Context.focusPrefs get() = getSharedPreferences("prefs", Context.MODE_PRIVATE)
internal const val hideFocusDigits = "hideFocusDigits"

internal fun Agenda.focusScreen(
    state: JSONObject, session: JSONObject, title: String, phaseChanged: Boolean = false, back: () -> Unit,
): ScrollView {
    val rest = session.getBoolean("resting")
    val task = if (rest || session.getString("task").isEmpty()) null else
        state.tasks().firstOrNull { it.getString("id") == session.getString("task") }
    val step = if (rest) upNext(state, session, focusPrefs.getBoolean(hideFocusDigits, false))?.let { "${Design.nextUp} · $it" }
        else task?.nextStepTitle()?.let { "${Design.nextStep} · $it" }
    val note = task?.optString("resumeNote")?.takeIf { it.isNotBlank() }
    val check = task?.takeIf { step != null }?.let {
        { taskAction("step", it, session.getString("id")) { window.decorView.phaseHaptic("complete") } }
    }
    return focusLayout(state, session, Design.backToPlan, back, title, step, check, note, phaseChanged,
        capture = { captureThought() }, immersive = { enterImmersive(session.getString("id")) }) {
        add(controls(state, session))
    }.apply {
        if (note != null || step != null || focusPrefs.getBoolean(hideFocusDigits, false))
            addOnAttachStateChangeListener(privateContent)
    }
}

// The lock screen supplies only the session phase, clock and its own safe actions.
internal fun Surfaces.focusLayout(
    state: JSONObject, session: JSONObject, backLabel: String, back: () -> Unit,
    title: String? = null, step: String? = null, check: (() -> Unit)? = null, note: String? = null,
    phaseChanged: Boolean = false, capture: (() -> Unit)? = null, immersive: (() -> Unit)? = null,
    actions: LinearLayout.() -> Unit,
): ScrollView {
    val wide = compactHeight && resources.configuration.screenWidthDp >= 520
    val tight = resources.configuration.screenHeightDp < 600
    val hideTime = focusPrefs.getBoolean(hideFocusDigits, false)
    val tint = signal(session)
    val phaseText = session.phaseLabel(hideTime)
    val header = row().apply {
        tag = "session-header"
        pad(8, if (wide) 0 else 4)
        square(iconButton(R.drawable.chevron, backLabel, action = back)
            .apply { tag = TimerAction.Back }, Design.mobileTarget)
        val warning = state.syncWarning()
        if (warning.isNotEmpty() && this@focusLayout is Agenda) {
            add(textButton(warning, Design.pauseSignal(dark), ::reviewSync).apply {
                textSize = Design.metadata.toFloat()
                pad(2, 4)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }, 1f)
        } else add(android.widget.Space(this@focusLayout), 1f)
        if (capture != null)
            square(iconButton(R.drawable.capture_thought, "Capture thought", action = capture)
                .apply { tag = TimerAction.Capture }, Design.mobileTarget)
        if (immersive != null)
            square(iconButton(R.drawable.eye, Design.immersiveMode, action = immersive)
                .apply { tag = TimerAction.Immersive }, Design.mobileTarget)
    }
    val clock = if (hideTime) null else SessionClock(this, state, session).apply {
        textDirection = View.TEXT_DIRECTION_LTR
        letterSpacing = -.035f
        val size = if (wide) 52 else if (tight) 92 else 108
        setAutoSizeTextTypeUniformWithConfiguration(16, size, 1, TypedValue.COMPLEX_UNIT_SP)
    }
    val contextGap = if (wide) 6 else if (hideTime) 12 else if (tight) 16 else 24
    val contextLines = if (wide) 1 else 2
    val hasTask = title != null && !session.getBoolean("resting") && session.optString("task").isNotEmpty()
    val staysOpen = hasTask && !session.countUp && session.optBoolean("keepOpen") && session.optInt("remainingFocus") == 0
    val detail = if (clock == null) "" else phaseDetail(state, session)
    val inlineDetail = if (staysOpen) "$detail · Task stays open" else detail
    val info = object : LinearLayout(this@focusLayout) {
        var timing: TextView? = null

        init {
            orientation = VERTICAL
            clipChildren = false
            clipToPadding = false
        }

        // Keep the two clauses together when possible. On a narrow panel the
        // line break replaces the separator, leaving one live, animated label.
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            if (staysOpen) timing?.let { label ->
                val width = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
                val wrap = MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED &&
                    label.paint.measureText(inlineDetail) > width
                val caption = if (wrap) "$detail\nTask stays open" else inlineDetail
                if (label.text != caption) label.text = caption
            }
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }

        // Keep the clock anchored as the note and checklist change. Wrapped titles
        // can use the space above it; the whole surface scrolls when necessary.
        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            super.onLayout(changed, l, t, r, b)
            val last = getChildAt(childCount - 1).bottom
            // Allow for both context rows even before a note or a first step is added.
            val reserved = timing?.takeIf { hasTask }?.let {
                val lines = it.lineHeight * contextLines
                it.bottom + dp(contextGap) + maxOf(lines, dp(24)) + maxOf(lines, dp(Design.mobileTarget))
            } ?: 0
            val spare = (height - paddingBottom - maxOf(last, reserved)).coerceAtLeast(0)
            val anchor = (height * (if (wide) .39f else .43f)).toInt()
            val shift = if (clock == null) spare / 2 else
                (anchor - (clock.top + clock.bottom) / 2).coerceIn(0, spare)
            if (shift > 0) for (i in 0 until childCount) getChildAt(i).offsetTopAndBottom(shift)
        }
    }.apply {
        pad(Design.mobileGutter, if (wide) 2 else if (tight) 12 else 20)
        val phase = label(phaseText, Design.metadata, tint).apply {
            tag = "session-phase"
            gravity = Gravity.CENTER
            if (phaseChanged) accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val caption = title?.let {
            label(it, if (wide) 21 else Design.timerTitle).apply {
                tag = "session-caption"
                gravity = Gravity.CENTER
                if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
                maxLines = if (wide && !hideTime) 2 else 3
                ellipsize = TextUtils.TruncateAt.END
            }
        }
        add(phase)
        if (caption != null) add(caption, gap = if (wide) 4 else 10)
        if (clock != null) {
            addView(clock, LinearLayout.LayoutParams(-1, dp(if (wide) 64 else if (tight) 112 else 132)).apply {
                topMargin = dp(if (wide) 2 else if (tight) 10 else 16)
            })
            // Match the player's stationary, zero-progress preparation track.
            if (!session.countUp) {
                addView(timerProgress(clock, tint), LinearLayout.LayoutParams(-1, dp(3)).apply {
                    setMargins(dp(28), dp(if (wide) 2 else 10), dp(28), 0)
                })
            }
            add(label(inlineDetail, Design.metadata, muted).apply {
                tag = "session-detail"
                gravity = Gravity.CENTER
                if (android.os.Build.VERSION.SDK_INT >= 29)
                    breakStrategy = android.graphics.text.LineBreaker.BREAK_STRATEGY_BALANCED
            }.also { timing = it }, gap = if (wide) 4 else 12)
        }
        if (note != null) add(row().apply {
            tag = "session-detail"
            gravity = Gravity.CENTER
            add(label(note, Design.metadata, muted).apply {
                leading(R.drawable.note, muted)
                maxLines = contextLines
                ellipsize = TextUtils.TruncateAt.END
                contentDescription = "Resume note: $note"
            })
        }, gap = contextGap)
        if (step != null) add(row().apply {
            tag = "session-detail"
            gravity = Gravity.CENTER
            if (check != null) {
                minimumHeight = dp(Design.mobileTarget)
                buttonFocus(tint)
                accessibilityDelegate = buttonRole
                isFocusable = true
                contentDescription = "Complete step: ${step.substringAfter(" · ")}"
                setOnClickListener { check() }
                square(View(this@focusLayout).apply { background = shape(Color.TRANSPARENT, 5, muted) }, 18)
            }
            add(label(step, Design.metadata, muted).apply {
                gravity = Gravity.CENTER
                if (check != null) importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                maxLines = contextLines
                ellipsize = TextUtils.TruncateAt.END
            }, gap = if (check != null) 8 else 0)
        }, gap = if (note == null) contextGap else if (check != null) 0 else 6)
    }
    val footer = column().apply {
        clipChildren = false
        clipToPadding = false
        gravity = Gravity.CENTER_VERTICAL
        pad(Design.mobileGutter, if (tight) 4 else 16)
        actions()
    }
    return ScrollView(this).apply {
        tag = TimerIdentity(session.optString("id"), hideTime)
        isFillViewport = true
        clipChildren = false
        clipToPadding = false
        setBackgroundColor(paper)
        addView(column().apply {
            clipChildren = false
            add(header)
            if (wide) {
                addView(row().apply {
                    clipChildren = false
                    add(info, 1f)
                    add(footer, 1f)
                    info.layoutParams.height = LinearLayout.LayoutParams.MATCH_PARENT
                    footer.layoutParams.height = LinearLayout.LayoutParams.MATCH_PARENT
                }, LinearLayout.LayoutParams(-1, -2, 1f))
            } else {
                addView(info, LinearLayout.LayoutParams(-1, -2, 1f))
                add(footer)
            }
        })
    }
}

internal fun Surfaces.timerProgress(clock: SessionClock, tint: Int) = TimerRail(this, clock, tint)

/** A single drawing for the card, moving panel and fullscreen. Even at zero
 * elapsed time the entire track is visible against the tinted card. */
internal class TimerRail(host: Surfaces, private val clock: SessionClock, var tint: Int) : View(host) {
    private val pen = Paint(Paint.ANTI_ALIAS_FLAG)

    init {
        tag = "session-rail"
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        clock.onProgress = { invalidate() }
    }

    override fun onDraw(canvas: Canvas) = drawRail(canvas, width.toFloat(), height.toFloat(), tint)

    fun drawRail(canvas: Canvas, w: Float, h: Float, color: Int) {
        val radius = h * .5f
        pen.color = color
        pen.alpha = 84
        canvas.drawRoundRect(0f, 0f, w, h, radius, radius, pen)
        if (clock.progress <= 0f) return
        // The first seconds of a long interval would otherwise be subpixel.
        // Show one round cap only once the interval has actually started.
        val elapsed = (w * clock.progress).coerceAtLeast(h).coerceAtMost(w)
        val x = if (layoutDirection == LAYOUT_DIRECTION_RTL) w - elapsed else 0f
        pen.alpha = 255
        canvas.drawRoundRect(x, 0f, x + elapsed, h, radius, radius, pen)
    }
}
