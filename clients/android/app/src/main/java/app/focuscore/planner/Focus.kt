package app.focuscore.planner

import android.os.SystemClock
import android.text.format.DateFormat
import android.text.format.DateUtils
import android.view.Gravity
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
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

// Only presentation follows a timer across automatic breaks and intervals.
// Commands and menu actions must still target the exact engine session ID.
internal fun sessionRoot(id: String) = id.substringBefore(':').removeSuffix("-rest")

internal fun JSONObject.phaseLabel(hideTime: Boolean) =
    if (hideTime && optBoolean("preparing") && isNull("pause")) "Starting soon" else phase()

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

internal fun JSONObject.finishIcon() = when {
    getBoolean("resting") -> R.drawable.skip
    getString("task").isEmpty() -> R.drawable.stop
    else -> R.drawable.check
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
    val session = state.optJSONObject("session")
    // A task may become due during a break. Use its expected end for
    // the preview so it agrees with the picker when the break ends.
    val now = java.time.ZonedDateTime.now()
    val at = if (session?.optBoolean("resting") == true) {
        val left = session.optLong("end") - session.optLong("pause", System.currentTimeMillis() + state.optLong("offset"))
        now.plus(java.time.Duration.ofMillis(left.coerceAtLeast(0)))
    } else now
    val today = at.toLocalDate().toString()
    val first = if (session?.optBoolean("resting") == true && session.optBoolean("keepOpen"))
        session.optString("task") else state.optString("continueTask", "")
    val open = state.tasks().filter {
        !it.getBoolean("done") && (it.getString("id") == first ||
            it.getString("day").let { day -> day.isNotEmpty() && day <= today })
    }
    if (open.size < 2) return open
    val preferred = if (first.isNotEmpty() && open.any { it.getString("id") == first }) first
        else suggestedFocus(at).optString("task")
    return open.sortedByDescending { it.getString("id") == preferred }
}

internal fun upNext(state: JSONObject, session: JSONObject, hideTime: Boolean = false): String? {
    if (session.optInt("remainingFocus") > 0) {
        if (hideTime) return session.getString("title")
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

internal enum class TimerAction { Toggle, Finish, Stop, Back, Expand, Add, Immersive, Visibility, Capture, Note, Options, Edit }

internal const val endKeepingTask = "End session, keep task open"
internal fun resumeNoteLabel(hasNote: Boolean) = if (hasNote) Design.editResumeNote else Design.addResumeNote

internal fun Surfaces.pauseButton(s: JSONObject): SymbolButton {
    val running = s.isNull("pause")
    val title = if (running) Design.pauseTimer else Design.resumeTimer
    // A successful write replaces this button. Ignore queued clicks on the old
    // verb without delaying the new one or taking keyboard focus away.
    var submitted = false
    return barButton(title, if (running) R.drawable.pause_solid else R.drawable.play_solid) {
        if (submitted) return@barButton
        submitted = true
        val op = if (running) "pause" else "resume"
        app.send(command(op).put("target", s.getString("id")), failure = {
            submitted = false
            app.message(it)
        })
    }.apply { tag = TimerAction.Toggle }
}

internal fun Agenda.controls(state: JSONObject, s: JSONObject): LinearLayout {
    val pause = pauseButton(s)
    val end = barButton(s.finishLabel(), s.finishIcon(), secondary, ink) { finishSession(state, s) }.apply {
        tag = TimerAction.Finish
    }
    val id = s.getString("task")
    val task = if (id.isEmpty() || s.getBoolean("resting")) null else state.tasks().firstOrNull { it.getString("id") == id }
    val more = timerMenu(task, s, compact = false)
    return object : LinearLayout(this@controls) {
        private val gap = dp(Design.controlGap)
        private val target = dp(Design.mobileTarget)
        // Reserve the longer toggle label in both states. Reflow before either button wraps.
        private val buttonWidth = end.caption.run {
            val caption = maxOf(paint.measureText(Design.resumeTimer), paint.measureText(text.toString()))
            end.paddingLeft + end.paddingRight + end.glyph.layoutParams.width +
                (layoutParams as LayoutParams).marginStart + kotlin.math.ceil(caption).toInt()
        }

        init {
            clipChildren = false
            isBaselineAligned = false
            gravity = Gravity.CENTER
            addView(pause, LayoutParams(-2, -2))
            addView(end, LayoutParams(-2, -2))
            addView(more, LayoutParams(target, target))
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val slot = (MeasureSpec.getSize(widthMeasureSpec) - 2 * gap - target) / 2
            val stacked = slot < buttonWidth
            orientation = if (stacked) VERTICAL else HORIZONTAL
            for (i in 0 until childCount) {
                val child = getChildAt(i)
                val params = child.layoutParams as LayoutParams
                params.marginStart = if (i > 0 && !stacked) gap else 0
                params.resolveLayoutDirection(layoutDirection)
                params.topMargin = if (i > 0 && stacked) gap else 0
                if (child === more) continue
                params.width = if (stacked) LayoutParams.MATCH_PARENT else 0
                params.weight = if (stacked) 0f else 1f
            }
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
}

/** One tick drives the timer and daily totals, even when the player hides the digits. */
internal class SessionClock(
    activity: Surfaces,
    state: JSONObject,
    session: JSONObject,
    compact: Boolean = false,
    private val describeDuration: Boolean = false,
) : TextView(activity) {
    private val countUp = session.countUp
    private val anchor = session.clockAnchor
    private val duration = if (countUp) 0L else (session.getLong("end") - session.getLong("start")).coerceAtLeast(1)
    private val preparing = session.optBoolean("preparing")
    private val leadIn = compact && preparing && session.isNull("pause")
    private val epoch = System.currentTimeMillis() + state.getLong("offset") - SystemClock.elapsedRealtime()
    private val pausedAt = if (session.isNull("pause")) null else session.getLong("pause")
    private val tick = Runnable { refresh() }
    private var displayedSeconds = 0L
    var progress = 0f
        private set
    var onProgress: ((Float) -> Unit)? = null
    var onTick: ((Long) -> Unit)? = null
    var onGoal: ((Long) -> Unit)? = null
    val hideDigits = activity.focusPrefs.getBoolean(hideFocusDigits, false)

    init {
        if (hideDigits) importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        tag = "session-clock"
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
        if (!hideDigits) {
            displayedSeconds = clockSeconds(ms, countUp)
            text = if (leadIn) "${displayedSeconds}s" else DateUtils.formatElapsedTime(displayedSeconds)
            if (countUp && !describeDuration) contentDescription = "$text elapsed"
        }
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

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (!describeDuration) return
        // Describe the displayed tick only when queried. Updating a spoken label
        // every second would interrupt navigation. Keep the digits in node.text.
        if (hideDigits || context.focusPrefs.getBoolean(hideFocusDigits, false)) {
            info.text = null
            info.contentDescription = null
            return
        }
        val seconds = displayedSeconds
        val units = buildList<String> {
            fun unit(value: Long, name: String) = add("$value $name" + if (value == 1L) "" else "s")
            if (seconds >= 3600) unit(seconds / 3600, "hour")
            if (seconds / 60 % 60 != 0L) unit(seconds / 60 % 60, "minute")
            if (seconds == 0L || seconds % 60 != 0L) unit(seconds % 60, "second")
        }
        info.contentDescription = units.joinToString(", ") + if (countUp) " elapsed" else " remaining"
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
    phaseChanged: Boolean,
    capture: () -> Unit,
    expand: () -> Unit,
): LinearLayout {
    val options = timerMenu(null, s, capture = capture)
    return compactPlayer(s, clock, expand, options, phaseChanged = phaseChanged,
        finishLabel = s.finishLabel(), finish = { finishSession(state, s) })
}

fun Agenda.nextTask(
    state: JSONObject,
    start: (JSONObject) -> Unit,
    create: () -> Unit,
): ScrollView {
    val today = LocalDate.now().toString()
    val tasks = nextOpen(state)
    fun choice(index: Int): LinearLayout {
        val task = tasks[index]
        val suggested = index == 0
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
            pad(Design.groupInset, Design.groupVerticalInset)
            val titleLabel = label(title, if (suggested) Design.summaryTitle else Design.taskTitle,
                if (suggested) paper else ink)
            if (suggested) controlSurface(accent, Design.cardRadius)
            else bindTaskSeparator(this@nextTask, titleLabel, last = index == tasks.lastIndex)
            actionTarget(if (suggested) paper else accent, Design.cardRadius) { start(task) }
            val retained = suggested && task.getString("id") == state.optString("continueTask")
            contentDescription = if (retained) "Continue this task: $title, $details"
                else (if (suggested) "${Design.suggested}. " else "") + "Start $title, $details"
            add(
                column().apply {
                    if (suggested) add(label(if (retained)
                        "Continue this task" else Design.startFocus, 14, paper))
                    add(titleLabel, gap = if (suggested) 6 else 0)
                    add(label(details, Design.metadata, if (suggested) paper else muted), gap = 4)
                },
                1f,
            )
            square(symbol(R.drawable.play_solid, if (suggested) paper else accent), Design.mobileIcon, 10)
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
                if (tasks.isNotEmpty()) add(choice(0), gap = 12)
                if (tasks.size > 1) {
                    val others = column().apply {
                        visibility = if (nextChoices) View.VISIBLE else View.GONE
                    }
                    lateinit var toggle: TextView
                    toggle = textButton(
                        if (nextChoices) Design.hideOtherTasks else Design.chooseAnother,
                    ) {
                        nextChoices = !nextChoices
                        others.visibility = if (nextChoices) View.VISIBLE else View.GONE
                        toggle.text = if (nextChoices) Design.hideOtherTasks else Design.chooseAnother
                    }
                    add(toggle, gap = 10)
                    for (index in 1..tasks.lastIndex) others.add(choice(index), gap = 12)
                    add(others)
                }
                add(button(if (defaultCountUp) "Count up without a task" else Design.continueFocus,
                    if (tasks.isEmpty()) accent else secondary,
                    if (tasks.isEmpty()) paper else accent) { startTimer(preferredStart(null), "") }, gap = 14)
                add(textButton(Design.addTask, action = create), gap = Design.controlGap)
            }
        )
    }
}
