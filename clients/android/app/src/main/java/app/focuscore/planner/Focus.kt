package app.focuscore.planner

import android.animation.ValueAnimator
import android.graphics.Color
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

internal fun durationText(minutes: Int) =
    when {
        minutes < 60 -> "$minutes min"
        minutes % 60 == 0 -> "${minutes / 60} hr"
        else -> "${minutes / 60} hr ${minutes % 60} min"
    }

internal fun Agenda.phaseDetail(state: JSONObject, s: JSONObject): String {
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

internal fun Agenda.stopSession(s: JSONObject) {
    app.send(command("stop").put("target", s.getString("id"))) {
        if (!s.getBoolean("resting") && app.view?.isNull("session") == true)
            notice(if (s.getString("task").isEmpty()) Design.freeEnded else Design.sessionEnded)
    }
}

private fun Agenda.finishSession(state: JSONObject, s: JSONObject) {
    if (s.getBoolean("resting") || s.getString("task").isEmpty()) stopSession(s)
    else {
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

internal fun nextStep(state: JSONObject, session: JSONObject): String? {
    val id = session.getString("task")
    if (id.isEmpty() || session.getBoolean("resting")) return null
    val steps = state.tasks().firstOrNull { it.getString("id") == id }?.optJSONArray("subtasks") ?: return null
    for (i in 0 until steps.length()) {
        val step = steps.getJSONObject(i)
        if (!step.optBoolean("done")) return step.getString("title")
    }
    return null
}

internal enum class TimerAction { Toggle, Finish, Stop, Back, Expand, Add, Style }

private fun View.emphasizePhase() {
    if (!ValueAnimator.areAnimatorsEnabled()) return
    scaleX = .94f
    scaleY = .94f
    animate().scaleX(1f).scaleY(1f).setDuration(Design.phaseMs.toLong())
        .setInterpolator(android.view.animation.DecelerateInterpolator()).start()
}

internal fun Agenda.controls(state: JSONObject, s: JSONObject, trail: Trail? = null) =
    row().apply {
        val running = s.isNull("pause")
        fun toggle() {
            val op = if (running) "pause" else "resume"
            app.send(command(op).put("target", s.getString("id")))
        }
        fun finish() = finishSession(state, s)
        val title = if (running) "Pause" else "Resume"
        val pause = if (trail == null) button(title, signal(s), sessionField(s), ::toggle).apply { pad(10, 8) }
            else barButton(title, if (running) R.drawable.pause else R.drawable.play,
                trail.accent, trail.ground, outlined = false, action = ::toggle)
        val end = if (trail == null) button(s.finishLabel(), sessionField(s), signal(s), ::finish).apply { pad(8, 8) }
            else barButton(s.finishLabel(),
                if (s.getBoolean("resting") || s.getString("task").isEmpty()) R.drawable.stop else R.drawable.check,
                Color.TRANSPARENT, Trail.footerInk, outlined = false, action = ::finish)
        add(pause.apply { tag = TimerAction.Toggle }, 1f)
        add(end.apply { tag = TimerAction.Finish }, 1f, 10)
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
        ProgressRing(activity, activity.signal(session), Design.mobileDialStroke, activity.card)
    else ProgressRing(activity, activity.signal(session), 3)
    var onTick: ((Long) -> Unit)? = null

    init {
        fontFeatureSettings = "tnum"
        includeFontPadding = false
        typeface = activity.regular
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
                        controlSurface(card, 10)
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
                                        label(s.phase(), 14, color).apply {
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
                    iconButton(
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
                    iconButton(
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
                square(iconButton(R.drawable.add, addLabel, actionFill, Color.WHITE, capture).apply {
                    tag = TimerAction.Add
                }, 48, 8)
            }
        )
    }

fun Agenda.nextTask(
    state: JSONObject,
    start: (JSONObject) -> Unit,
    create: () -> Unit,
): ScrollView {
    val today = LocalDate.now().toString()
    val tasks = nextOpen(state)
    fun choice(task: JSONObject, suggested: Boolean): LinearLayout {
        val title = task.getString("title")
        val details = taskDetails(task, task.getString("day") != today)
        return row().apply {
            pad(16, 12)
            controlSurface(if (suggested) actionFill else paper, Design.cardRadius)
            isFocusable = true
            accessibilityDelegate = buttonRole
            contentDescription =
                (if (suggested) "${Design.suggested}. " else "") + "Start $title, $details"
            setOnClickListener { start(task) }
            add(
                column().apply {
                    if (suggested) add(label(Design.startFocus, 14, Color.WHITE))
                    add(label(title, if (suggested) Design.summaryTitle else Design.taskTitle,
                        if (suggested) Color.WHITE else ink), gap = if (suggested) 6 else 0)
                    add(label(details, Design.metadata, if (suggested) Color.WHITE else muted), gap = 4)
                },
                1f,
            )
            square(
                ImageView(this@nextTask).apply {
                    setImageDrawable(icon(R.drawable.play, if (suggested) Color.WHITE else accent))
                },
                24,
                10,
            )
        }
    }
    return ScrollView(this).apply {
        addView(
            column().apply {
                pad(Design.mobileGutter, 14)
                add(
                    label(Design.breakComplete, 15, Design.breakSignal(dark)).apply {
                        leading(R.drawable.sun, Design.breakSignal(dark))
                    },
                )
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
                add(button(Design.continueFocus, if (tasks.isEmpty()) actionFill else secondary,
                    if (tasks.isEmpty()) Color.WHITE else accent) { startPomodoro() }, gap = 14)
                add(button(Design.addTask, Color.TRANSPARENT, accent, create), gap = 8)
            }
        )
    }
}

fun Agenda.focusScreen(state: JSONObject, s: JSONObject, reveal: Boolean) =
    ScrollView(this).apply {
        isFillViewport = true
        val config = resources.configuration
        val landscape = compactHeight && config.screenWidthDp >= 520
        val step = nextStep(state, s)?.let { "${Design.nextStep} · $it" }
        val body = if (landscape) row() else column()
        addView(body.apply {
            pad(Design.mobileGutter, if (compactHeight) 4 else 14)
            val stack = if (landscape) column() else body
            with(stack) {
                gravity = Gravity.CENTER
                if (!landscape) addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, 0, 1f))
                if (step != null && !landscape) {
                    add(label(step, Design.sectionTitle, muted).apply {
                        gravity = Gravity.CENTER
                        maxLines = if (config.screenHeightDp < 700) 1 else 2
                        ellipsize = TextUtils.TruncateAt.END
                    })
                }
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
                if (reveal && s.isNull("pause")) ring.revealPhase()
                // In short windows keep the clock and primary controls visible together.
                val available = if (landscape) {
                    // Reserve the header and system bars above/below, and room for both actions beside the dial.
                    minOf(config.screenHeightDp - 124, config.screenWidthDp - 344)
                } else minOf(config.screenWidthDp - Design.mobileGutter * 2,
                    (config.screenHeightDp - 336).coerceAtLeast(270))
                val size = available.coerceIn(156, Design.mobileDialSize)
                // Reserve the narrower chord above and below the digits for the longest time label.
                // Keep both labels in the same place across Pause, Resume and the five-second countdown.
                val outside = landscape || size < 112 + 184 * config.fontScale.coerceAtLeast(1f) ||
                    config.fontScale > 1.3f
                val badge = row().apply {
                    gravity = Gravity.CENTER
                    add(label(s.phase(), Design.phaseLabel, color).apply {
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
                // In short windows use the one line below the badge for the current step.
                val hint = if (landscape && step != null) step else phaseDetail(state, s)
                val detail = label(hint, Design.metadata, muted).apply {
                    gravity = Gravity.CENTER
                    if (landscape) {
                        maxLines = 1
                        ellipsize = TextUtils.TruncateAt.END
                    }
                }
                if (outside) add(badge, gap = if (!landscape && (step != null || s.getBoolean("resting"))) 8 else 0)
                ring.addView(
                    column().apply {
                        gravity = Gravity.CENTER
                        pad(if (size >= 270) 38 else 34, 0)
                        if (!outside) add(badge)
                        addView(
                            clock.apply {
                                setAutoSizeTextTypeUniformWithConfiguration(
                                    dp(16), dp(Design.mobileTimerDigits), 1, android.util.TypedValue.COMPLEX_UNIT_PX,
                                )
                            },
                            LinearLayout.LayoutParams(-1, dp(82)),
                        )
                        if (!outside) add(detail)
                    },
                    FrameLayout.LayoutParams(-1, -1),
                )
                if (landscape) body.square(ring, size)
                else add(
                    row().apply {
                        gravity = Gravity.CENTER
                        square(ring, size)
                    },
                    gap = if (outside) 4 else 22,
                )
                if (outside) add(detail, gap = 6)
                if (!landscape) addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(if (outside) 12 else 22), 1f))
                add(controls(state, s), gap = if (landscape) 12 else 0)
                if (!s.getBoolean("resting") && s.getString("task").isNotEmpty()) {
                    add(
                        button(Design.endSession, Color.TRANSPARENT, muted) { stopSession(s) }
                            .apply { tag = TimerAction.Stop },
                        gap = if (landscape) 2 else 10,
                    )
                }
                if (!landscape) addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(24)))
            }
            if (landscape) add(stack, 1f, gap = Design.mobileGutter)
        })
    }
