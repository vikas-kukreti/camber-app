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

fun Surfaces.signal(s: JSONObject) =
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

internal fun plannedDuration(minutes: Int) = when {
    minutes < 60 -> "${minutes}m"
    minutes % 60 == 0 -> "${minutes / 60}h"
    else -> "${minutes / 60}h ${minutes % 60}m"
}

internal fun Surfaces.phaseDetail(state: JSONObject, s: JSONObject): String {
    if (s.countUp) return "No time limit"
    val duration = (s.getLong("end") - s.getLong("start")) / 60000
    if (!s.isNull("pause") || s.optBoolean("preparing"))
        return "$duration min " + if (s.getBoolean("resting")) "break" else "focus"
    val finish = DateFormat.getTimeFormat(this).format(s.getLong("end") - state.getLong("offset"))
    val rest = s.optInt("rest")
    if (s.getBoolean("resting") && s.optInt("remainingFocus") > 0)
        return "Focus resumes at $finish"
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
            notice(when {
                s.getString("task").isNotEmpty() -> Design.sessionEnded
                s.countUp -> "Stopwatch stopped. Time saved."
                else -> Design.freeEnded
            })
    }
}

private fun Agenda.finishSession(state: JSONObject, s: JSONObject) {
    if (s.getBoolean("resting") || s.getString("task").isEmpty()) stopSession(s)
    else {
        state.tasks().find { it.getString("id") == s.getString("task") }?.let { complete(it, s.getString("id")) }
    }
}

internal fun morningTask(state: JSONObject): JSONObject? {
    val today = LocalDate.now().toString()
    val active = state.optJSONObject("session")?.optString("task")
    fun started(task: JSONObject): Boolean {
        if (task.optString("resumeNote").isNotBlank()) return true
        val steps = task.optJSONArray("subtasks") ?: return false
        val done = (0 until steps.length()).count { steps.getJSONObject(it).optBoolean("done") }
        return done > 0 && done < steps.length()
    }
    return state.tasks().filter {
        !it.getBoolean("done") && it.isNull("minute") && it.getString("day") == today && it.getString("id") != active
    }.minWithOrNull(compareBy({ !started(it) }, { it.optInt("minutes").takeIf { m -> m > 0 } ?: Design.defaultMinutes }))
}

internal fun nextOpen(state: JSONObject): List<JSONObject> {
    val today = LocalDate.now().toString()
    val session = state.optJSONObject("session")
    val first = if (session?.optBoolean("resting") == true && session.optBoolean("keepOpen"))
        session.optString("task") else state.optString("continueTask", "")
    return state.tasks().filter {
        !it.getBoolean("done") && (it.getString("id") == first ||
            it.getString("day").let { day -> day.isNotEmpty() && day <= today })
    }.sortedByDescending { first.isNotEmpty() && it.getString("id") == first }
}

internal fun upNext(state: JSONObject, session: JSONObject): String? {
    if (session.optInt("remainingFocus") > 0) {
        val minutes = minOf(30, session.getInt("remainingFocus"))
        return "${session.getString("title")} · $minutes min"
    }
    return nextOpen(state).firstOrNull()?.getString("title")
}

internal fun nextStep(state: JSONObject, session: JSONObject): String? {
    val id = session.getString("task")
    if (id.isEmpty() || session.getBoolean("resting")) return null
    return state.tasks().firstOrNull { it.getString("id") == id }?.nextStepTitle()
}

internal fun JSONObject.nextStepTitle(): String? {
    val steps = optJSONArray("subtasks") ?: return null
    for (i in 0 until steps.length()) {
        val step = steps.getJSONObject(i)
        if (!step.optBoolean("done")) return step.getString("title")
    }
    return null
}

internal enum class TimerAction { Toggle, Finish, Stop, Back, Expand, Add, Visibility, Capture, Note }

private fun View.emphasizePhase() {
    if (!ValueAnimator.areAnimatorsEnabled()) return
    scaleX = .94f
    scaleY = .94f
    animate().scaleX(1f).scaleY(1f).setDuration(Design.phaseMs.toLong())
        .setInterpolator(android.view.animation.DecelerateInterpolator()).start()
}

internal fun Surfaces.pauseButton(s: JSONObject): View {
    val running = s.isNull("pause")
    val title = if (running) "Pause" else "Resume"
    return barButton(title, if (running) R.drawable.pause else R.drawable.play, ink, paper) {
        val op = if (running) "pause" else "resume"
        app.send(command(op).put("target", s.getString("id")))
    }.apply { tag = TimerAction.Toggle; focusPress() }
}

internal fun Agenda.controls(state: JSONObject, s: JSONObject) =
    row().apply {
        fun finish() = finishSession(state, s)
        val pause = pauseButton(s)
        val end = barButton(s.finishLabel(),
                if (s.getBoolean("resting") || s.getString("task").isEmpty()) R.drawable.stop else R.drawable.check,
                secondary, ink, ::finish)
        add(pause, 1f)
        add(end.apply { tag = TimerAction.Finish; focusPress() }, 1f, 10)
        pause.layoutParams.height = LinearLayout.LayoutParams.MATCH_PARENT
        end.layoutParams.height = LinearLayout.LayoutParams.MATCH_PARENT
    }

/** One visible tick updates the time, progress and optional daily total in the same frame. */
internal class SessionClock(
    activity: Surfaces,
    state: JSONObject,
    session: JSONObject,
    compact: Boolean = false,
) : TextView(activity) {
    private val countUp = session.countUp
    private val anchor = session.clockAnchor
    private val duration = if (countUp) 0L else (session.getLong("end") - session.getLong("start")).coerceAtLeast(1)
    private val preparing = session.optBoolean("preparing")
    private val leadIn = if (compact && preparing && session.isNull("pause")) {
        if (session.getBoolean("resting")) Design.breakIn else Design.focusIn
    } else null
    private val epoch = System.currentTimeMillis() + state.getLong("offset") - SystemClock.elapsedRealtime()
    private val pausedAt = if (session.isNull("pause")) null else session.getLong("pause")
    private val tick = Runnable { refresh() }
    var progress = 0f
        private set
    var onProgress: ((Float) -> Unit)? = null
    var onTick: ((Long) -> Unit)? = null
    var onGoal: ((Long) -> Unit)? = null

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
        val ms = clockMillis(anchor, now, countUp)
        val seconds = clockSeconds(ms, countUp)
        text = if (leadIn != null) "$leadIn ${seconds}s" else DateUtils.formatElapsedTime(seconds)
        if (countUp) contentDescription = "$text elapsed"
        progress = when {
            preparing || countUp -> 0f
            else -> (1f - ms.toFloat() / duration).coerceIn(0f, 1f)
        }
        onProgress?.invoke(progress)
        onTick?.invoke(now)
        onGoal?.invoke(now)
        if (schedule && pausedAt == null && (countUp || ms > 0))
            postDelayed(tick, if (countUp) 1000 - ms % 1000 else (ms - 1) % 1000 + 1)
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
        pad(Design.mobileGutter, 0)
        val color = signal(s)
        val running = s.isNull("pause")
        val rest = s.getBoolean("resting")
        val title = if (rest) Design.breakTitle else s.getString("title")
        val caption = if (rest) Design.onBreak else title
        fun act(op: String) {
            app.send(command(op).put("target", s.getString("id")))
        }
        add(
            row().apply {
                background = shape(phaseField(s), Design.cardRadius)
                val inset = dp(if (compactHeight) 2 else 8)
                setPaddingRelative(dp(2), inset, dp(4), inset)
                square(iconButton(R.drawable.chevron, Design.expandTimer, Color.TRANSPARENT, ink, expand).apply {
                    rotation = 180f
                    tag = TimerAction.Expand
                }, Design.mobileTarget)
                add(
                    column().apply {
                        controlSurface(Color.TRANSPARENT, 10)
                        buttonFocus(color, 10)
                        accessibilityDelegate = buttonRole
                        setOnClickListener { expand() }
                        // Reserve a full line before autosizing long hour counts.
                        addView(clock.apply {
                            gravity = Gravity.START or Gravity.CENTER_VERTICAL
                            setAutoSizeTextTypeUniformWithConfiguration(
                                dp(12), dp(Design.mobileClock), 1, android.util.TypedValue.COMPLEX_UNIT_PX,
                            )
                            setTextColor(color)
                        }, LinearLayout.LayoutParams(-1, dp(30)))
                        add(label(caption, Design.metadata, ink).apply {
                            tag = "session-caption"
                            maxLines = if (!compactHeight && resources.configuration.fontScale > 1.3f) 2 else 1
                            ellipsize = TextUtils.TruncateAt.END
                            contentDescription = "${s.phase()} · $title"
                        }, gap = 2)
                    },
                    1f,
                    2,
                )
                square(
                    iconButton(
                        if (running) R.drawable.pause else R.drawable.play,
                        if (running) "Pause" else "Resume",
                        ink,
                        paper,
                    ) {
                        act(if (running) "pause" else "resume")
                    }.apply {
                        tag = TimerAction.Toggle
                        focusPress()
                        if (phaseChanged) emphasizePhase()
                    },
                    Design.mobileTarget,
                    2,
                )
                if (rest || s.getString("task").isEmpty()) square(
                    iconButton(
                        R.drawable.stop,
                        s.finishLabel(),
                        secondary,
                        ink,
                    ) {
                        finishSession(state, s)
                    }.apply { tag = TimerAction.Finish },
                    Design.mobileTarget,
                    2,
                )
                square(iconButton(R.drawable.add, addLabel, Color.TRANSPARENT, ink, capture).apply {
                    tag = TimerAction.Add
                }, Design.mobileTarget, 2)
            }
        )
        // An open-ended session has no progress target.
        if (s.countUp) {
            setPadding(paddingLeft, 0, paddingRight, dp(8))
            return@apply
        }
        // The daily total also uses this clock; keep its callback independent.
        val track = FrameLayout(this@timer).apply {
            background = shape(secondary, 2)
            clipToOutline = true
            val fill = View(this@timer).apply {
                setBackgroundColor(color)
                pivotX = 0f
                scaleX = clock.progress
            }
            addView(fill, FrameLayout.LayoutParams(-1, dp(2)))
            clock.onProgress = { fill.scaleX = it }
        }
        addView(track, LinearLayout.LayoutParams(-1, dp(2)).apply {
            setMargins(dp(Design.mobileGutter), -dp(2), dp(Design.mobileGutter), dp(8))
        })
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
        val metadata = taskDetails(task, task.getString("day") != today)
        val mode = focusDefault
        val timing = if (mode == FocusDefault.CountUp) mode.label else "${mode.minutes(task)} min"
        val details = when {
            mode == FocusDefault.Estimate && task.optInt("minutes") > 0 -> metadata
            metadata == "Anytime" || metadata.isBlank() -> timing
            mode == FocusDefault.Fixed && task.optInt("minutes") == Design.defaultMinutes -> metadata
            mode == FocusDefault.CountUp -> "$metadata · $timing"
            else -> "$metadata · $timing focus"
        }
        return row().apply {
            pad(16, 12)
            controlSurface(if (suggested) actionFill else paper, Design.cardRadius)
            isFocusable = true
            accessibilityDelegate = buttonRole
            val retained = suggested && task.getString("id") == state.optString("continueTask")
            contentDescription = if (retained) "Continue this task: $title, $details"
                else (if (suggested) "${Design.suggested}. " else "") + "Start $title, $details"
            setOnClickListener { start(task) }
            add(
                column().apply {
                    if (suggested) add(label(if (retained)
                        "Continue this task" else Design.startFocus, 14, Color.WHITE))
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
                    label(if (state.isNull("continueTask")) Design.breakComplete else "Focus time saved",
                        15, Design.breakSignal(dark)).apply {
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
                add(button(if (defaultCountUp) "Count up without a task" else Design.continueFocus,
                    if (tasks.isEmpty()) actionFill else secondary,
                    if (tasks.isEmpty()) Color.WHITE else accent) { startTimer(preferredStart(null), "") }, gap = 14)
                add(button(Design.addTask, Color.TRANSPARENT, accent, create), gap = 8)
            }
        )
    }
}
