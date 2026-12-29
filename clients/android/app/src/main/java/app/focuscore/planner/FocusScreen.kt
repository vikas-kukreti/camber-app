package app.focuscore.planner

import android.animation.ValueAnimator
import android.animation.ObjectAnimator
import android.animation.PropertyValuesHolder
import android.animation.StateListAnimator
import android.content.Context
import android.graphics.Color
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import org.json.JSONObject

internal val Surfaces.focusPrefs get() = getSharedPreferences("prefs", Context.MODE_PRIVATE)
internal const val hideFocusDigits = "hideFocusDigits"

internal fun View.focusPress() {
    fun scale(factor: Float) = ObjectAnimator.ofPropertyValuesHolder(this,
        PropertyValuesHolder.ofFloat(View.SCALE_X, factor),
        PropertyValuesHolder.ofFloat(View.SCALE_Y, factor),
    ).apply {
        duration = Design.pressMs.toLong()
        interpolator = PathInterpolator(.32f, .72f, 0f, 1f)
    }
    stateListAnimator = StateListAnimator().apply {
        addState(intArrayOf(android.R.attr.state_pressed), scale(.98f))
        addState(intArrayOf(), scale(1f))
    }
}

internal fun Agenda.focusScreen(
    state: JSONObject, session: JSONObject, title: String, phaseChanged: Boolean = false, back: () -> Unit,
): ScrollView {
    val rest = session.getBoolean("resting")
    val step = if (rest) upNext(state, session, focusPrefs.getBoolean(hideFocusDigits, false))?.let { "${Design.nextUp} · $it" }
        else nextStep(state, session)?.let { "${Design.nextStep} · $it" }
    val hasTask = !rest && session.getString("task").isNotEmpty()
    val task = if (!hasTask) null else state.tasks().find { it.getString("id") == session.getString("task") }
    val note = task?.optString("resumeNote")?.takeIf { it.isNotBlank() }
    val check = task?.takeIf { step != null }?.let {
        { taskAction("step", it, session.getString("id")) { window.decorView.phaseHaptic("complete") } }
    }
    return focusLayout(state, session, Design.backToPlan, back, title, step, check, note, phaseChanged,
        capture = { captureThought() }, toggleTime = { hide ->
            focusPrefs.edit().putBoolean(hideFocusDigits, hide).apply()
            app.view?.let { app.listener?.invoke(it) }
        }) {
        add(controls(state, session))
        if (hasTask) add(row().apply {
            if (task != null) {
                val hint = resumeNoteLabel(note != null)
                add(barButton(if (note == null) "Add note" else "Edit note", R.drawable.note,
                    Color.TRANSPARENT, muted) { resumeNote(session) }.apply {
                    tag = TimerAction.Note
                    contentDescription = hint
                    tooltipText = hint
                }, 1f)
            }
            add(column().apply {
                minimumHeight = dp(Design.mobileTarget)
                gravity = Gravity.CENTER
                accessibilityDelegate = buttonRole
                isFocusable = true
                buttonFocus(ink)
                tag = TimerAction.Stop
                contentDescription = endKeepingTask
                tooltipText = endKeepingTask
                setOnClickListener { stopSession(session) }
                add(label(Design.endSession, 15, muted).apply { gravity = Gravity.CENTER })
                add(label("Keep task open", 13, muted).apply { gravity = Gravity.CENTER })
            }, 1f, 10)
        }, gap = 4)
    }
}

// The lock screen supplies only the session phase, clock and its own safe actions.
internal fun Surfaces.focusLayout(
    state: JSONObject, session: JSONObject, backLabel: String, back: () -> Unit,
    title: String? = null, step: String? = null, check: (() -> Unit)? = null, note: String? = null,
    phaseChanged: Boolean = false, capture: (() -> Unit)? = null, toggleTime: ((Boolean) -> Unit)? = null,
    actions: LinearLayout.() -> Unit,
): ScrollView {
    val wide = compactHeight && resources.configuration.screenWidthDp >= 520
    val tight = resources.configuration.screenHeightDp < 600
    val hideTime = focusPrefs.getBoolean(hideFocusDigits, false)
    val tint = signal(session)
    val phaseText = session.phaseLabel(hideTime)
    val header = row().apply {
        pad(8, if (wide) 0 else 4)
        square(iconButton(R.drawable.chevron, backLabel, Color.TRANSPARENT, ink, back)
            .apply { tag = TimerAction.Back }, Design.mobileTarget)
        val warning = state.syncWarning()
        if (warning.isNotEmpty() && this@focusLayout is Agenda && toggleTime != null) {
            add(button(warning, Color.TRANSPARENT, Design.pauseSignal(dark), ::reviewSync).apply {
                textSize = Design.metadata.toFloat()
                pad(2, 4)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }, 1f)
        } else add(android.widget.Space(this@focusLayout), 1f)
        if (capture != null)
            square(iconButton(R.drawable.capture_thought, "Capture thought", Color.TRANSPARENT, ink, capture)
                .apply { tag = TimerAction.Capture }, Design.mobileTarget)
        if (toggleTime != null)
            square(iconButton(if (hideTime) R.drawable.eye else R.drawable.eye_off,
                if (hideTime) "Show time" else "Hide time", Color.TRANSPARENT, ink) { toggleTime(!hideTime) }
                .apply { tag = TimerAction.Visibility }, Design.mobileTarget)
    }
    val info = column().apply {
        gravity = Gravity.CENTER
        pad(Design.mobileGutter, if (tight) 4 else 20)
        add(row().apply {
            gravity = Gravity.CENTER
            add(label(phaseText, Design.metadata, tint).apply {
                gravity = Gravity.CENTER
                pad(14, 6)
                background = shape(phaseField(session), 24)
                if (phaseChanged && ValueAnimator.areAnimatorsEnabled()) {
                    alpha = .5f
                    translationY = dp(4).toFloat()
                    animate().alpha(1f).translationY(0f).setDuration(Design.phaseMs.toLong())
                        .setInterpolator(PathInterpolator(.32f, .72f, 0f, 1f)).start()
                }
            })
        })
        if (title != null) add(label(title, if (wide) 21 else Design.timerTitle).apply {
            gravity = Gravity.CENTER
            maxLines = if (wide) 1 else 3
            ellipsize = TextUtils.TruncateAt.END
        }, gap = if (wide) 4 else if (tight) 12 else 18)
        if (note != null) add(row().apply {
            gravity = Gravity.CENTER
            add(label(note, Design.metadata, muted).apply {
                leading(R.drawable.note, muted)
                maxLines = if (wide) 1 else 2
                ellipsize = TextUtils.TruncateAt.END
                contentDescription = "Resume note: $note"
            })
        }, gap = if (wide) 2 else 8)
        if (step != null) add(row().apply {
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
                maxLines = if (wide) 1 else 2
                ellipsize = TextUtils.TruncateAt.END
            }, gap = if (check != null) 8 else 0)
        }, gap = if (wide || check != null) 0 else 6)
        if (!hideTime) {
            val clock = SessionClock(this@focusLayout, state, session).apply {
                letterSpacing = -.035f
                setAutoSizeTextTypeUniformWithConfiguration(dp(16), dp(if (wide) 54 else 100), 1, TypedValue.COMPLEX_UNIT_PX)
            }
            addView(clock, LinearLayout.LayoutParams(-1, dp(if (wide) 54 else if (tight) 100 else 116)).apply {
                topMargin = dp(if (wide) 0 else if (step != null) 6 else 20)
            })
            if (!session.countUp && !session.optBoolean("preparing")) {
                addView(timerProgress(clock, tint), LinearLayout.LayoutParams(-1, dp(3)).apply {
                    setMargins(dp(30), dp(if (wide) 2 else 12), dp(30), 0)
                })
            }
        }
        val staysOpen = title != null && !session.countUp && !session.getBoolean("resting") &&
            session.optString("task").isNotEmpty() && session.optBoolean("keepOpen") && session.optInt("remainingFocus") == 0
        if (!hideTime || staysOpen) {
            val detail = when {
                hideTime -> "Task stays open"
                staysOpen -> "${phaseDetail(state, session)} · Task stays open"
                else -> phaseDetail(state, session)
            }
            add(label(detail, Design.metadata, muted).apply {
                gravity = Gravity.CENTER
            }, gap = if (wide) 4 else 14)
        }
    }
    val footer = column().apply {
        pad(Design.mobileGutter, if (tight) 4 else 16)
        actions()
    }
    return ScrollView(this).apply {
        isFillViewport = true
        setBackgroundColor(paper)
        addView(column().apply {
            add(header)
            if (wide) {
                addView(row().apply {
                    add(info, 1f)
                    add(footer, 1f)
                }, LinearLayout.LayoutParams(-1, -2, 1f))
            } else {
                addView(info, LinearLayout.LayoutParams(-1, -2, 1f))
                add(footer)
            }
        })
    }
}

internal fun Surfaces.timerProgress(clock: SessionClock, tint: Int) = FrameLayout(this).apply {
    background = shape(secondary, 2)
    val fill = View(context).apply {
        background = shape(tint, 2)
        pivotX = 0f
        scaleX = clock.progress
    }
    addView(fill)
    clock.onProgress = { fill.scaleX = it }
}
