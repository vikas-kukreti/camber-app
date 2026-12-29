package app.focuscore.planner

import android.graphics.Color
import android.os.Build
import android.text.SpannableString
import android.text.Spanned
import android.text.TextUtils
import android.text.format.DateFormat
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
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
    private data class Schedule(
        val today: LocalDate, val use24h: Boolean, val activeTask: String?, val versions: List<Pair<String, String>>,
    )
    private var schedule: Schedule? = null

    fun bind(all: List<JSONObject>, activeTask: String? = null): Unit = with(host) {
        val today = LocalDate.now()
        val tomorrow = today.plusDays(1)
        val tasks = all.filterNot { it.getBoolean("done") || it.getString("day").isEmpty() }
        // Keep focused rows in place and skip repeat expansion on timer-only updates.
        val next = Schedule(today, DateFormat.is24HourFormat(host), activeTask,
            tasks.map { it.getString("id") to it.getString("version") })
        if (next == schedule) return@with
        schedule = next
        // The pinned player owns the active occurrence, but later repeats still belong here.
        val byDay = tasks.filter { it.getString("id") != activeTask && it.getString("day") > today.toString() }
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
        val empty = byDay.isEmpty()
        body.gravity = if (empty) Gravity.CENTER_VERTICAL else Gravity.TOP
        val shortDate = DateTimeFormatter.ofPattern("MMM d")
        val longDate = DateTimeFormatter.ofPattern("MMM d, uuuu")
        val weekday = DateTimeFormatter.ofPattern("EEEE")
        fun dateText(date: LocalDate) = date.format(if (date.year == today.year) shortDate else longDate)
        if (empty) {
            body.add(label("No upcoming tasks", if (compactHeight) Design.summaryTitle else Design.emptyTitle).apply {
                gravity = Gravity.CENTER
            })
        }
        // When tomorrow already has work, its date heading opens the same plan.
        if (tomorrow !in byDay) {
            body.add(row().apply {
                if (empty) gravity = Gravity.CENTER
                add(button("Plan tomorrow  ·  ${dateText(tomorrow)}", Design.focusField(dark), accent) {
                    open(tomorrow, null)
                }.apply {
                    tag = "tomorrow"
                    leading(R.drawable.calendar, accent)
                    if (Build.VERSION.SDK_INT >= 30) {
                        contentDescription = "Plan tomorrow"
                        stateDescription = "${tomorrow.format(weekday)}, ${dateText(tomorrow)}"
                    }
                })
            }, gap = if (compactHeight) 4 else 14)
        }
        for ((date, list) in byDay) {
            val name = if (date == tomorrow) "Tomorrow" else date.format(weekday)
            val calendarDate = dateText(date)
            val key = if (date == tomorrow) name else "$name, $calendarDate"
            val minutes = list.sumOf { it.getInt("minutes") }
            body.add(row().apply {
                tag = if (date == tomorrow) "tomorrow" else date
                minimumHeight = dp(Design.mobileTarget)
                pad(0, 6)
                isFocusable = true
                buttonFocus(accent, Design.fieldRadius)
                accessibilityDelegate = buttonRole
                if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
                val count = if (list.size == 1) "1 task" else "${list.size} tasks"
                val total = if (minutes > 0) ", ${durationText(minutes)} planned" else ""
                contentDescription = "Open $name, $calendarDate, $count$total"
                setOnClickListener { open(date, null) }
                // Share a baseline, but let the secondary date wrap at large text sizes.
                add(label(name, Design.sectionTitle, accent).apply {
                    text = SpannableString("$name  $calendarDate").apply {
                        val start = name.length
                        setSpan(ForegroundColorSpan(muted), start, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        setSpan(RelativeSizeSpan(Design.metadata.toFloat() / Design.sectionTitle), start, length,
                            Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }, 1f)
                if (list.size > 1 && minutes > 0) add(label(plannedDuration(minutes), Design.metadata, muted).apply {
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }, gap = 8)
                square(ImageView(host).apply {
                    setImageDrawable(icon(R.drawable.back, accent))
                    if (resources.configuration.layoutDirection != View.LAYOUT_DIRECTION_RTL) rotation = 180f
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }, Design.mobileIcon, 4)
            }, gap = if (compactHeight) 0 else if (body.childCount == 0) 4 else 12)
            body.add(column().apply {
                background = shape(card, Design.cardRadius)
                for (task in list.sortedBy { it.optInt("minute", 1440) }) {
                    if (childCount > 0) addView(View(host).apply { setBackgroundColor(stroke) },
                        LinearLayout.LayoutParams(-1, 1).apply { setMargins(dp(16), 0, dp(16), 0) })
                    add(taskRow(date, key, task))
                }
            })
        }
        if (focus != null) body.findViewWithTag<View>(focus)?.requestFocus()
    }

    private fun taskRow(date: LocalDate, key: String, task: JSONObject): View = with(host) {
        val id = task.getString("id")
        val title = task.getString("title")
        val time = if (task.isNull("minute")) null else clockText(LocalTime.ofSecondOfDay(task.getInt("minute") * 60L))
        val estimate = task.getInt("minutes").takeIf { it > 0 }?.let(::durationText)
        val repeat = task.getString("repeat").takeUnless { it == "none" }?.replaceFirstChar(Char::uppercase)
        val details = listOfNotNull(time, estimate, repeat).joinToString(" · ")
        column().apply {
            tag = date to id
            isFocusable = true
            accessibilityDelegate = buttonRole
            val action = "Open $key: $title" + if (time == null) "" else ", $time"
            val extra = listOfNotNull(estimate, repeat).joinToString(", ")
            contentDescription = action
            if (extra.isNotEmpty()) {
                if (Build.VERSION.SDK_INT >= 30) stateDescription = extra
                else contentDescription = "$action, $extra"
            }
            minimumHeight = dp(if (compactHeight) Design.mobileTarget else 56)
            gravity = Gravity.CENTER_VERTICAL
            pad(16, if (compactHeight) 6 else 10)
            buttonFocus(accent, Design.cardRadius)
            add(label(title, Design.mobileTaskTitle).apply {
                maxLines = 3
                ellipsize = TextUtils.TruncateAt.END
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            })
            if (details.isNotEmpty()) add(label(details, Design.metadata, muted).apply {
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, gap = 3)
            setOnClickListener { open(date, id) }
        }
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
