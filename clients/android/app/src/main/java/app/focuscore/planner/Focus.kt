package app.focuscore.planner

import android.animation.ValueAnimator
import android.graphics.Color
import android.graphics.Typeface
import android.os.SystemClock
import android.text.TextUtils
import android.text.format.DateFormat
import android.text.format.DateUtils
import android.view.Gravity
import android.view.View
import android.widget.*
import java.time.LocalDate
import java.time.ZoneId
import org.json.JSONObject

fun Agenda.sessionField(s: JSONObject) =
    when {
        !s.isNull("pause") -> Design.pauseField(dark)
        s.getBoolean("resting") -> Design.breakField(dark)
        else -> Design.focusField(dark)
    }

fun Agenda.signal(s: JSONObject) =
    when {
        !s.isNull("pause") -> Design.pauseSignal(dark)
        s.getBoolean("resting") -> Design.breakSignal(dark)
        else -> Design.focusSignal(dark)
    }

private fun Agenda.phaseDetail(state: JSONObject, s: JSONObject): String {
    val duration = (s.getLong("end") - s.getLong("start")) / 60000
    if (!s.isNull("pause") || s.optBoolean("preparing"))
        return "$duration min " + if (s.getBoolean("resting")) "break" else "focus"
    val finish = DateFormat.getTimeFormat(this).format(s.getLong("end") - state.getLong("offset"))
    val rest = s.optInt("rest")
    return if (s.getBoolean("resting") || rest == 0) "Ends $finish"
    else "$rest min break at $finish"
}

internal fun dayLog(day: LocalDate): JSONObject {
    val zone = ZoneId.systemDefault()
    fun midnight(d: LocalDate) = d.atStartOfDay(zone).toInstant().toEpochMilli()
    return Engine.run(
        command("dayLog")
            .put("day", day.toString())
            .put("from", midnight(day))
            .put("to", midnight(day.plusDays(1)))
    )
}

internal fun TextView.bindWork(entry: JSONObject, log: JSONObject, clock: SessionClock?) {
    val elapsed = entry.getLong("displayMs")
    fun update(delta: Long) {
        text = "${Design.focused} ${DateUtils.formatElapsedTime((elapsed + delta) / 1000)}"
    }
    update(0)
    if (clock != null && entry.getBoolean("running")) {
        val asOf = log.getLong("asOf")
        val until = log.getLong("until")
        clock.onTick = { now -> update((minOf(now, until) - asOf).coerceAtLeast(0)) }
    }
}

private fun JSONObject.finishLabel() =
    when {
        getBoolean("resting") -> Design.skipBreak
        getString("task").isEmpty() -> Design.endSession
        else -> Design.finishTask
    }

private fun Agenda.stopSession(s: JSONObject) {
    window?.decorView?.tap()
    app.send(command("stop").put("target", s.getString("id"))) {
        if (!s.getBoolean("resting") && app.view?.isNull("session") == true)
            notice(if (s.getString("task").isEmpty()) Design.freeEnded else Design.sessionEnded)
    }
}

private fun Agenda.finishSession(state: JSONObject, s: JSONObject) {
    if (s.getBoolean("resting") || s.getString("task").isEmpty()) stopSession(s)
    else {
        window?.decorView?.confirm()
        state.tasks().find { it.getString("id") == s.getString("task") }?.let { complete(it, s.getString("id")) }
    }
}

// Engine order already puts overdue work first, then today's timed tasks, then Anytime.
internal fun nextOpen(state: JSONObject): List<JSONObject> {
    val today = LocalDate.now().toString()
    return state.tasks().filter {
        !it.getBoolean("done") && it.getString("day").let { day -> day.isNotEmpty() && day <= today }
    }
}

internal enum class TimerAction { Toggle, Finish, Stop, Back, Expand, Add }

private fun View.emphasizePhase() {
    if (!ValueAnimator.areAnimatorsEnabled()) return
    scaleX = .94f
    scaleY = .94f
    animate().scaleX(1f).scaleY(1f).setDuration(Design.phaseMs.toLong())
        .setInterpolator(android.view.animation.DecelerateInterpolator()).start()
}

private fun Agenda.controls(state: JSONObject, s: JSONObject) =
    row().apply {
        val running = s.isNull("pause")
        fun act(op: String) {
            window?.decorView?.tap()
            app.send(command(op).put("target", s.getString("id")))
        }
        add(
            button(if (running) "Pause" else "Resume", signal(s), sessionField(s)) {
                    act(if (running) "pause" else "resume")
                }
                .apply {
                    tag = TimerAction.Toggle
                    pad(10, 8)
                },
            1f,
        )
        add(
            button(
                    s.finishLabel(),
                    sessionField(s),
                    signal(s),
                ) {
                    finishSession(state, s)
                }
                .apply { tag = TimerAction.Finish; pad(8, 8) },
            1f,
            10,
        )
    }

/** One visible tick updates the countdown, arc and optional daily total in the same frame. */
internal class SessionClock(
    activity: Agenda,
    state: JSONObject,
    session: JSONObject,
    expanded: Boolean = false,
) : TextView(activity) {
    private val end = session.clockEnd
    private val duration = (session.getLong("end") - session.getLong("start")).coerceAtLeast(1)
    private val preparing = session.optBoolean("preparing")
    private val epoch = System.currentTimeMillis() + state.getLong("offset") - SystemClock.elapsedRealtime()
    private val pausedAt = if (session.isNull("pause")) null else session.getLong("pause")
    private val tick = Runnable { refresh() }
    // Keep the same row layout when Pause rebuilds the timer below 1:00:00.
    val reservesHours = duration >= 3_600_000L
    val ring = if (expanded)
        ProgressRing(activity, activity.signal(session), Design.dialStroke, activity.paper)
    else ProgressRing(activity, activity.signal(session), 3)
    var onTick: ((Long) -> Unit)? = null

    init {
        fontFeatureSettings = "tnum"
        includeFontPadding = false
        typeface = Typeface.DEFAULT_BOLD
        setTextColor(activity.ink)
        gravity = Gravity.CENTER
        setSingleLine()
        setHorizontallyScrolling(false)
        refresh(schedule = false)
    }

    private fun refresh(schedule: Boolean = true) {
        val now = pausedAt ?: (epoch + SystemClock.elapsedRealtime())
        val remaining = (end - now).coerceAtLeast(0)
        // Chronometer rounds down, making the clock jump forward on pause and reach zero early.
        val seconds = (remaining + 999) / 1000
        text = DateUtils.formatElapsedTime(seconds)
        ring.fraction = remaining.toFloat() / if (preparing) 5000 else duration
        onTick?.invoke(now)
        if (schedule && pausedAt == null && remaining > 0)
            postDelayed(tick, (remaining - 1) % 1000 + 1)
    }

    override fun onVisibilityAggregated(isVisible: Boolean) {
        super.onVisibilityAggregated(isVisible)
        removeCallbacks(tick)
        if (isVisible) refresh()
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(tick)
        super.onDetachedFromWindow()
    }
}

internal fun Agenda.timer(
    state: JSONObject,
    s: JSONObject,
    clock: SessionClock,
    addLabel: String,
    phaseChanged: Boolean,
    capture: () -> Unit,
    expand: () -> Unit,
) =
    column().apply {
        setBackgroundColor(card)
        divider()
        val color = signal(s)
        val ring = clock.ring
        val running = s.isNull("pause")
        val rest = s.getBoolean("resting")
        fun act(op: String) {
            window?.decorView?.tap()
            app.send(command(op).put("target", s.getString("id")))
        }
        add(
            row().apply {
                pad(10, 9)
                ring.addView(
                    iconButton(
                            R.drawable.chevron,
                            Design.expandTimer,
                            Color.TRANSPARENT,
                            color,
                            expand,
                        )
                        .apply { rotation = 180f; tag = TimerAction.Expand }
                )
                square(ring, 48)
                add(
                    column().apply {
                        feedback(card, 10)
                        accessibilityDelegate = buttonRole
                        setOnClickListener { expand() }
                        add(
                            (if (
                                    resources.configuration.screenWidthDp < 380 ||
                                        clock.reservesHours ||
                                        resources.configuration.fontScale > 1.1f
                                )
                                    column()
                                else textRow())
                                .apply {
                                    add(
                                        clock.apply {
                                            gravity = Gravity.START or Gravity.CENTER_VERTICAL
                                            textSize = 21f
                                            setAutoSizeTextTypeUniformWithConfiguration(
                                                dp(12), dp(24), 1, android.util.TypedValue.COMPLEX_UNIT_PX,
                                            )
                                            setTextColor(color)
                                        }
                                    )
                                    add(
                                        label(s.phase(), 14, color, true).apply {
                                            if (phaseChanged) emphasizePhase()
                                        },
                                        gap = if (orientation == LinearLayout.VERTICAL) 0 else 6,
                                    )
                                }
                        )
                        add(
                            label(if (rest) Design.breakTitle else s.getString("title"), 14, ink)
                                .apply {
                                    maxLines = 1
                                    ellipsize = TextUtils.TruncateAt.END
                                },
                            gap = 2,
                        )
                    },
                    1f,
                    8,
                )
                square(
                    phaseButton(
                        if (running) R.drawable.pause else R.drawable.play,
                        if (running) "Pause" else "Resume",
                        sessionField(s),
                        color,
                    ) {
                        act(if (running) "pause" else "resume")
                    }.apply { tag = TimerAction.Toggle },
                    48,
                    6,
                )
                square(
                    phaseButton(
                        if (rest || s.getString("task").isEmpty()) R.drawable.stop
                        else R.drawable.check,
                        s.finishLabel(),
                        sessionField(s),
                        color,
                    ) {
                        finishSession(state, s)
                    }.apply { tag = TimerAction.Finish },
                    48,
                    4,
                )
                square(iconButton(R.drawable.add, addLabel, forest, Color.WHITE, capture).apply {
                    tag = TimerAction.Add
                }, 48, 8)
            }
        )
    }

fun Agenda.nextTask(
    state: JSONObject,
    start: (JSONObject) -> Unit,
    back: () -> Unit,
    create: () -> Unit,
): ScrollView {
    val today = LocalDate.now().toString()
    val tasks = nextOpen(state)
    fun choice(task: JSONObject, suggested: Boolean): LinearLayout {
        val title = task.getString("title")
        val details = taskDetails(task, task.getString("day") != today)
        return row().apply {
            pad(16, 12)
            feedback(card, Design.cardRadius, if (suggested) accent else 0)
            isFocusable = true
            accessibilityDelegate = buttonRole
            contentDescription =
                (if (suggested) "${Design.suggested}. " else "") + "Start $title, $details"
            setOnClickListener { start(task) }
            add(
                column().apply {
                    if (suggested) add(
                        row().apply {
                            add(
                                label(Design.suggested, 13, accent, true).apply {
                                    background = shape(mint, 10)
                                    pad(8, 3)
                                }
                            )
                        }
                    )
                    add(label(title, Design.taskTitle, ink, true), gap = if (suggested) 6 else 0)
                    add(label(details, Design.metadata, muted), gap = 4)
                },
                1f,
            )
            square(
                ImageView(this@nextTask).apply {
                    setImageDrawable(icon(R.drawable.play, accent))
                },
                24,
                10,
            )
        }
    }
    return ScrollView(this).apply {
        addView(
            column().apply {
                pad(Design.mobileGutter, 24)
                add(
                    button(Design.backToPlan, paper, muted, back).apply {
                        leading(R.drawable.back, muted)
                        gravity = Gravity.CENTER_VERTICAL
                        pad(8, 8)
                    }
                )
                add(
                    label(Design.breakComplete, 15, Design.breakSignal(dark), true).apply {
                        leading(R.drawable.sun, Design.breakSignal(dark))
                    },
                    gap = 26,
                )
                add(label(Design.whatsNext, Design.pageTitle, ink, true), gap = 6)
                add(button(Design.continueFocus) { startPomodoro() }, gap = 14)
                if (tasks.isEmpty()) add(label(Design.emptyDay, 16, muted), gap = 18)
                tasks.firstOrNull()?.let { add(choice(it, true), gap = 12) }
                if (tasks.size > 1) {
                    val others = column().apply {
                        visibility = if (nextChoices) View.VISIBLE else View.GONE
                    }
                    lateinit var toggle: TextView
                    toggle = button(
                        if (nextChoices) Design.hideOtherTasks else Design.chooseAnother,
                        Color.TRANSPARENT,
                        accent,
                    ) {
                        nextChoices = !nextChoices
                        others.visibility = if (nextChoices) View.VISIBLE else View.GONE
                        toggle.text = if (nextChoices) Design.hideOtherTasks else Design.chooseAnother
                    }
                    add(toggle, gap = 10)
                    tasks.drop(1).forEach { task -> others.add(choice(task, false), gap = 12) }
                    add(others)
                }
                add(button(Design.addTask, forest, Color.WHITE, create), gap = 20)
            }
        )
    }
}

fun Agenda.focusScreen(state: JSONObject, s: JSONObject, reveal: Boolean, dismiss: () -> Unit) =
    ScrollView(this).apply {
        isFillViewport = true
        addView(
            column().apply {
                gravity = Gravity.CENTER
                pad(Design.mobileGutter, 16)
                add(
                    button(Design.backToPlan, Color.TRANSPARENT, muted, dismiss).apply {
                        tag = TimerAction.Back
                        leading(R.drawable.chevron, muted)
                        gravity = Gravity.CENTER_VERTICAL
                        pad(8, 8)
                    }
                )
                addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(20), 1f))
                add(
                    label(
                            if (s.getBoolean("resting")) Design.breakTitle
                            else s.getString("title"),
                            Design.timerTitle,
                            ink,
                            true,
                        )
                        .apply {
                            gravity = Gravity.CENTER
                            val config = resources.configuration
                            maxLines = if (config.screenHeightDp >= 800 && config.fontScale <= 1.1f) 5 else 3
                            ellipsize = TextUtils.TruncateAt.END
                        }
                )
                if (s.getBoolean("resting")) {
                    add(
                        label(Design.breakHint, 16, muted).apply {
                            gravity = Gravity.CENTER
                        },
                        gap = 8,
                    )
                    nextOpen(state).firstOrNull()?.let { task ->
                        add(
                            label("${Design.nextUp} · ${task.getString("title")}", Design.metadata, muted).apply {
                                gravity = Gravity.CENTER
                                maxLines = 1
                                ellipsize = TextUtils.TruncateAt.END
                            },
                            gap = 4,
                        )
                    }
                }
                val color = signal(s)
                val clock = SessionClock(this@focusScreen, state, s, expanded = true)
                val ring = clock.ring
                if (reveal) ring.revealPhase()
                val size = (resources.configuration.screenWidthDp - Design.mobileGutter * 2)
                    .coerceIn(156, Design.dialSize)
                val outside = size < 270 || resources.configuration.fontScale > 1.3f
                val badge = row().apply {
                    gravity = Gravity.CENTER
                    add(label(s.phase(), Design.phaseLabel, color, true).apply {
                        if (reveal) emphasizePhase()
                        background = shape(sessionField(s), 22)
                        pad(14, 7)
                        leading(
                            when {
                                !s.isNull("pause") -> R.drawable.pause
                                s.getBoolean("resting") -> R.drawable.sun
                                else -> R.drawable.clock
                            },
                            color,
                        )
                    })
                }
                val detail = label(phaseDetail(state, s), Design.metadata, muted).apply {
                    gravity = Gravity.CENTER
                }
                if (outside) add(badge, gap = 14)
                ring.addView(
                    column().apply {
                        gravity = Gravity.CENTER
                        pad(34, 0)
                        if (!outside) add(badge)
                        addView(
                            clock.apply {
                                setAutoSizeTextTypeUniformWithConfiguration(
                                    dp(16), dp(Design.timerDigits), 1, android.util.TypedValue.COMPLEX_UNIT_PX,
                                )
                            },
                            LinearLayout.LayoutParams(-1, dp(82)),
                        )
                        if (!outside) add(detail)
                    },
                    FrameLayout.LayoutParams(-1, -1),
                )
                add(
                    row().apply {
                        gravity = Gravity.CENTER
                        square(ring, size)
                    },
                    gap = 22,
                )
                if (outside) add(detail, gap = 12)
                addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(32), 1f))
                add(controls(state, s))
                if (!s.getBoolean("resting") && s.getString("task").isNotEmpty()) {
                    add(
                        button(Design.endSession, Color.TRANSPARENT, muted) { stopSession(s) }
                            .apply { tag = TimerAction.Stop },
                        gap = 10,
                    )
                }
                addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(24)))
            }
        )
    }
