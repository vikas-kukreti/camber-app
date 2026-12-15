package app.focuscore.planner

import android.animation.ValueAnimator
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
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
    if (!s.isNull("pause"))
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

private class FocusChart(agenda: Agenda, val colors: IntArray) : View(agenda) {
    val shares = FloatArray(colors.size)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val gap = agenda.dp(2).toFloat()

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    override fun onDraw(canvas: Canvas) {
        var x = 0f
        for (i in shares.indices) {
            val span = width * shares[i]
            val end = x + span
            val inset = minOf(gap / 2, span / 5)
            paint.color = colors[i]
            canvas.drawRoundRect(
                if (i == 0) x else x + inset,
                0f,
                if (i == shares.lastIndex) end else end - inset,
                height.toFloat(),
                gap * 2,
                gap * 2,
                paint,
            )
            x = end
        }
    }
}

internal fun Agenda.focusTime(
    log: JSONObject,
    sessionClock: SessionClock?,
    expanded: Boolean,
    reveal: Boolean,
    toggle: () -> Unit,
) =
    column().apply {
        val entries = log.getJSONArray("entries")
        val total = log.getLong("total")
        val asOf = log.getLong("asOf")
        val limit = (log.getLong("until") - asOf).coerceAtLeast(0)
        val updates = mutableListOf<(Long) -> Unit>()
        val clock =
            TextView(this@focusTime).apply {
                textSize = 16f
                includeFontPadding = false
                setTextColor(accent)
                fontFeatureSettings = "tnum"
            }
        val rows = List(entries.length()) { entries.getJSONObject(it) }
        add(
            row().apply {
                minimumHeight = dp(Design.mobileTarget)
                feedback(paper, 12)
                isFocusable = true
                accessibilityDelegate = buttonRole
                if (android.os.Build.VERSION.SDK_INT >= 30)
                    stateDescription = if (expanded) "Expanded" else "Collapsed"
                setOnClickListener { toggle() }
                add(
                    textRow().apply {
                        add(label(Design.focusTime, Design.sectionTitle, ink, true), 1f)
                        add(clock)
                    },
                    1f,
                )
                square(
                    ImageView(this@focusTime).apply {
                        setImageDrawable(icon(R.drawable.chevron, muted))
                        rotation = if (expanded) 0f else -90f
                    },
                    24,
                    8,
                )
            }
        )
        if (expanded)
            add(
                column().apply {
                    background = shape(card, Design.cardRadius)
                    pad(16)
                    val palette =
                        intArrayOf(
                            Design.chartPine(dark),
                            Design.chartSky(dark),
                            Design.chartClay(dark),
                            Design.chartIris(dark),
                            Design.chartMoss(dark),
                        )
                    var task = 0
                    val colors =
                        IntArray(rows.size) {
                            if (rows[it].getBoolean("free")) Design.chartFree(dark)
                            else palette[task++ % palette.size]
                        }
                    val chart = FocusChart(this@focusTime, colors)
                    addView(chart, LinearLayout.LayoutParams(-1, dp(16)))
                    val stacked =
                        resources.configuration.fontScale > 1.3f ||
                            resources.configuration.screenWidthDp < 350
                    for ((i, entry) in rows.withIndex()) {
                        val ms = entry.getLong("ms")
                        val displayMs = entry.getLong("displayMs")
                        val running = entry.getBoolean("running")
                        val percent = label("", 14, muted)
                        val value =
                            label(DateUtils.formatElapsedTime(displayMs / 1000), 15, ink).apply {
                                fontFeatureSettings = "tnum"
                                gravity = Gravity.END
                                minWidth =
                                    paint
                                        .measureText(
                                            if (total + limit >= 3600000) "00:00:00" else "00:00"
                                        )
                                        .toInt()
                            }
                        val title = label(entry.getString("title"), 15, ink, true)
                        val line = textRow()
                        if (!stacked) line.add(title, 1f)
                        line.add(percent, if (stacked) 1f else 0f, if (stacked) 0 else 8)
                        line.add(value, gap = 12)
                        add(
                            row().apply {
                                square(
                                    View(this@focusTime).apply { background = shape(colors[i], 5) },
                                    10,
                                )
                                add(
                                    if (stacked)
                                        column().apply {
                                            add(title)
                                            add(line, gap = 3)
                                        }
                                    else line,
                                    1f,
                                    10,
                                )
                            },
                            gap = 12,
                        )
                        updates.add { delta ->
                            val elapsed = ms + if (running) delta else 0
                            if (running) value.text = DateUtils.formatElapsedTime((displayMs + delta) / 1000)
                            val share = elapsed.toFloat() / maxOf(1L, total + delta)
                            chart.shares[i] = share
                            val rounded = (share * 100 + .5f).toInt()
                            val text =
                                when {
                                    rounded == 0 && elapsed > 0 -> "<1%"
                                    rounded == 100 && elapsed < total + delta -> ">99%"
                                    else -> "$rounded%"
                                }
                            if (percent.text != text) percent.text = text
                        }
                    }
                    updates.add { chart.invalidate() }
                    if (reveal) arrive()
                }
            )
        fun refresh(delta: Long) {
            clock.text = DateUtils.formatElapsedTime((total + delta) / 1000)
            updates.forEach { it(delta) }
        }
        refresh(0)
        if (sessionClock != null && rows.any { it.getBoolean("running") }) {
            sessionClock.onTick = { now -> refresh((now - asOf).coerceIn(0L, limit)) }
        }
    }

private fun JSONObject.finishLabel() =
    when {
        getBoolean("resting") -> Design.skipBreak
        getString("task").isEmpty() -> Design.endSession
        else -> Design.finishTask
    }

private fun Agenda.stopSession(s: JSONObject) {
    app.send(command("stop").put("target", s.getString("id"))) {
        if (!s.getBoolean("resting") && app.view?.isNull("session") == true)
            notice(if (s.getString("task").isEmpty()) Design.freeEnded else Design.sessionEnded)
    }
}

private fun Agenda.finishSession(state: JSONObject, s: JSONObject) {
    if (s.getBoolean("resting") || s.getString("task").isEmpty()) stopSession(s)
    else state.tasks().find { it.getString("id") == s.getString("task") }?.let { complete(it, s.getString("id")) }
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
        fun act(op: String) = app.send(command(op).put("target", s.getString("id")))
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
    private val end = session.getLong("end")
    private val duration = (end - session.getLong("start")).coerceAtLeast(1)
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
        ring.fraction = remaining.toFloat() / duration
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
        fun act(op: String) = app.send(command(op).put("target", s.getString("id")))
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
) =
    ScrollView(this).apply {
        val today = LocalDate.now().toString()
        val tasks =
            state.tasks().filter {
                !it.getBoolean("done") &&
                    it.getString("day").let { day -> day.isNotEmpty() && day <= today }
            }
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
                if (tasks.isEmpty()) add(label(Design.emptyDay, 16, muted), gap = 18)
                tasks.forEach { task ->
                    val title = task.getString("title")
                    val details = taskDetails(task, task.getString("day") != today)
                    add(
                        row().apply {
                            pad(16, 12)
                            feedback(card, Design.cardRadius)
                            isFocusable = true
                            accessibilityDelegate = buttonRole
                            contentDescription = "Start $title, $details"
                            setOnClickListener { start(task) }
                            add(
                                column().apply {
                                    add(label(title, Design.taskTitle, ink, true))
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
                        },
                        gap = 12,
                    )
                }
                add(button(Design.addTask, forest, Color.WHITE, create), gap = 20)
            }
        )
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
                if (s.getBoolean("resting"))
                    add(
                        label(Design.breakHint, 16, muted).apply {
                            gravity = Gravity.CENTER
                        },
                        gap = 8,
                    )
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
