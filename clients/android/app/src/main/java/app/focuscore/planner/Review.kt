package app.focuscore.planner

import android.graphics.Color
import android.os.Build
import android.text.TextUtils
import android.text.format.DateFormat
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAdjusters
import java.time.temporal.WeekFields
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

/** Seven days of repeat previews plus all explicitly dated future work. */
internal class UpcomingList(private val host: Agenda, private val open: (LocalDate, String?) -> Unit) {
    val body = host.column()
    private data class Schedule(val today: LocalDate, val use24h: Boolean, val versions: List<Pair<String, String>>)
    private var schedule: Schedule? = null

    fun bind(all: List<JSONObject>): Unit = with(host) {
        val today = LocalDate.now()
        val tomorrow = today.plusDays(1)
        val tasks = all.filterNot { it.getBoolean("done") || it.getString("day").isEmpty() }
        // Keep focused rows in place and skip repeat expansion on timer-only updates.
        val next = Schedule(today, DateFormat.is24HourFormat(host), tasks.map { it.getString("id") to it.getString("version") })
        if (next == schedule) return@with
        schedule = next
        val byDay = tasks.filter { it.getString("day") > today.toString() }
            .groupBy { LocalDate.parse(it.getString("day")) }.toSortedMap()
        val series = tasks.filter { it.getString("repeat") != "none" }
        if (series.isNotEmpty()) {
            val request = command("occurrences").put("tasks", JSONArray(series))
            for (n in 1L..7L) {
                val day = today.plusDays(n)
                val ids = Engine.run(request.put("day", day.toString())).optJSONArray("ids") ?: continue
                val previews = (0 until ids.length()).map { ids.getString(it) }.toSet()
                if (previews.isNotEmpty()) byDay[day] = byDay[day].orEmpty() + series.filter { it.getString("id") in previews }
            }
        }
        val focus = body.findFocus()?.tag
        body.removeAllViews()
        body.gravity = if (byDay.isEmpty()) Gravity.CENTER_VERTICAL else Gravity.TOP
        if (byDay.isEmpty()) {
            body.add(column().apply {
                gravity = Gravity.CENTER
                square(ImageView(host).apply {
                    background = shape(card, 32)
                    setImageDrawable(icon(R.drawable.calendar, muted))
                    pad(14)
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }, 62)
                add(label("No tasks scheduled after today.", Design.sectionTitle, muted).apply {
                    gravity = Gravity.CENTER
                }, gap = 16)
            })
        }
        body.add(row().apply {
            if (byDay.isEmpty()) gravity = Gravity.CENTER
            add(button("Plan tomorrow", Design.focusField(dark), accent) { open(tomorrow, null) }.apply {
                tag = "tomorrow"
                if (byDay.isNotEmpty()) leading(R.drawable.calendar, accent)
            })
        }, gap = if (compactHeight) 4 else 14)
        val fmt = DateTimeFormatter.ofPattern("EEE, MMM d")
        val full = DateTimeFormatter.ofPattern("EEE, MMM d, uuuu")
        for ((date, list) in byDay) {
            val key = if (date == tomorrow) "Tomorrow" else date.format(if (date.year == today.year) fmt else full)
            val minutes = list.sumOf { it.getInt("minutes") }
            val details = if (minutes == 0) "" else " · ${plannedDuration(minutes)} planned"
            body.add(label("$key$details", Design.sectionTitle, muted).apply {
                if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
            }, gap = 22)
            for (task in list.sortedBy { it.optInt("minute", 1440) }) {
                val id = task.getString("id")
                val title = task.getString("title")
                val time = if (task.isNull("minute")) null else clockText(LocalTime.ofSecondOfDay(task.getInt("minute") * 60L))
                body.add(row().apply {
                    tag = date to id
                    isFocusable = true
                    accessibilityDelegate = buttonRole
                    contentDescription = "Open $key: $title" + if (time == null) "" else ", $time"
                    minimumHeight = dp(56)
                    pad(16, 10)
                    background = shape(card, Design.cardRadius)
                    buttonFocus(accent, Design.cardRadius)
                    add(label(title, Design.mobileTaskTitle).apply {
                        maxLines = 3
                        ellipsize = TextUtils.TruncateAt.END
                    }, 1f)
                    if (time != null) add(label(time, Design.metadata, muted), gap = 8)
                    setOnClickListener { open(date, id) }
                }, gap = 8)
            }
        }
        if (focus != null) body.findViewWithTag<View>(focus)?.requestFocus()
    }
}

private fun worked(ms: Long): String = when {
    ms == 0L -> "0 min"
    ms < 60_000L -> "< 1 min"
    else -> plannedDuration((ms / 60_000L).toInt())
}

/** Keep the week controls and chart attached through sync, pause and resume. */
internal class WeekProgress(private val host: Agenda, private val clock: () -> SessionClock?) {
    // Null follows the current week across midnight and timezone changes.
    var start: LocalDate? = null
    private val thisWeek get() = LocalDate.now().with(
        TemporalAdjusters.previousOrSame(WeekFields.of(Locale.getDefault()).firstDayOfWeek)
    )
    private val previous = host.iconButton(R.drawable.back, "Previous week", Color.TRANSPARENT, host.ink) {
        start = (start ?: thisWeek).minusWeeks(1)
        bind()
    }
    private val next = host.iconButton(R.drawable.back, "Next week", Color.TRANSPARENT, host.ink) {
        start = start?.plusWeeks(1)
        bind()
    }.apply { rotation = 180f }
    private val period = host.label("", Design.taskTitle).apply {
        gravity = Gravity.CENTER
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val summary = host.label("", 26).apply {
        gravity = Gravity.CENTER
        paint.isFakeBoldText = true
    }
    private val bars = List(7) { View(host) }
    private val chart = with(host) {
        row().apply {
            background = shape(card, Design.cardRadius)
            pad(8, 18)
            val first = thisWeek
            val fmt = DateTimeFormatter.ofPattern("EEEEE")
            for ((index, bar) in bars.withIndex()) add(column().apply {
                gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                minimumHeight = dp(126)
                isFocusable = true
                buttonFocus(accent, 8)
                accessibilityDelegate = buttonRole
                setOnClickListener { app.message(contentDescription.toString()) }
                addView(bar, LinearLayout.LayoutParams(dp(12), dp(2)))
                add(label(first.plusDays(index.toLong()).format(fmt), Design.metadata, muted).apply {
                    gravity = Gravity.CENTER
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }, gap = 10)
            }, 1f)
        }
    }
    private val breakdown = host.column()
    val body = with(host) {
        column().apply {
            add(row().apply {
                square(previous, Design.mobileTarget)
                add(period, 1f)
                square(next, Design.mobileTarget)
            }, gap = if (compactHeight) 0 else 8)
            add(summary, gap = 12)
            add(chart, gap = 20)
            add(breakdown)
        }
    }

    private data class Total(val title: String, var ms: Long = 0)

    fun bind(): Unit = with(host) {
        val current = thisWeek
        if (start?.isBefore(current) != true) start = null
        val first = start ?: current
        val fmt = DateTimeFormatter.ofPattern("MMM d")
        val title = if (start == null) "This week" else "${first.format(fmt)} – ${first.plusDays(6).format(fmt)}"
        if (period.text != title) period.text = title
        if (start == null && next.isFocused) previous.requestFocus()
        next.visibility = if (start == null) View.INVISIBLE else View.VISIBLE
        val logs = (0L..6L).map { dayLog(first.plusDays(it)) }
        val totals = logs.map { it.getLong("total") }.toLongArray()
        val entries = linkedMapOf<String, Total>()
        var runningDay = -1
        var running: Total? = null
        for ((index, log) in logs.withIndex()) {
            val completed = log.getJSONArray("completed")
            val series = (0 until completed.length()).associate {
                val task = completed.getJSONObject(it)
                task.getString("id") to task.optString("series", task.getString("id"))
            }
            val values = log.getJSONArray("entries")
            for (i in 0 until values.length()) {
                val item = values.getJSONObject(i)
                val id = item.getString("task")
                val entry = entries.getOrPut(series[id] ?: id) { Total(item.getString("title")) }
                entry.ms += item.getLong("ms")
                if (item.optBoolean("running")) {
                    running = entry
                    runningDay = index
                }
            }
        }
        breakdown.removeAllViews()
        val rows = entries.values.sortedByDescending { it.ms }
        val durations = rows.map { item ->
            val duration = label(worked(item.ms), Design.metadata, muted)
            breakdown.add(row().apply {
                add(label(item.title, Design.taskTitle), 1f)
                add(duration, gap = 10)
            }, gap = 18)
            duration
        }
        if (entries.isEmpty()) breakdown.add(label("Focus time will appear here after a session.", 15, muted), gap = 18)

        val full = DateTimeFormatter.ofPattern("EEEE, MMM d")
        val dates = logs.indices.map { first.plusDays(it.toLong()).format(full) }
        fun updateChart() {
            val focused = "${worked(totals.sum())} focused"
            if (summary.text != focused) summary.text = focused
            val peak = totals.max().coerceAtLeast(1)
            for ((index, bar) in bars.withIndex()) {
                val total = totals[index]
                val description = "${dates[index]}, ${worked(total)} focused"
                val day = chart.getChildAt(index)
                if (day.contentDescription != description) day.contentDescription = description
                val barHeight = dp(if (total == 0L) 2 else maxOf(5, (92 * total / peak).toInt()))
                if (bar.layoutParams.height != barHeight || bar.background == null) {
                    bar.background = shape(if (total == 0L) edge else accent, 6)
                    bar.layoutParams = bar.layoutParams.apply { height = barHeight }
                }
            }
        }
        updateChart()
        // The compact timer already tracks the synced clock. Never query the
        // engine or recreate the week on each elapsed second.
        val timer = clock() ?: return@with
        timer.onTick = null
        val active = running ?: return@with
        val log = logs[runningDay]
        val asOf = log.getLong("asOf")
        val until = log.getLong("until")
        val base = totals[runningDay]
        val duration = durations[rows.indexOfFirst { it === active }]
        timer.onTick = { now ->
            val delta = (minOf(now, until) - asOf).coerceAtLeast(0)
            totals[runningDay] = base + delta
            val text = worked(active.ms + delta)
            if (duration.text != text) duration.text = text
            updateChart()
        }
    }
}
