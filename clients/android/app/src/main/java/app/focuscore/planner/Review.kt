package app.focuscore.planner

import android.graphics.Color
import android.os.Build
import android.text.SpannableString
import android.text.Spanned
import android.text.TextUtils
import android.text.format.DateFormat
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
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
        val repeat = task.repeatLabel(date.toString() != task.getString("day"))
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

/** Completions belong to occurrences; focus time belongs to the underlying task. */
internal class WeekReport(
    dates: List<LocalDate>, logs: List<JSONObject>, tasks: List<JSONObject>, selected: LocalDate?,
) {
    data class Row(val id: String, val title: String, val ms: Long, val running: Boolean)
    data class Live(val index: Int, val asOf: Long, val until: Long) {
        fun delta(now: Long) = (minOf(now, until) - asOf).coerceAtLeast(0)
    }

    val totals = logs.map { it.getLong("total") }
    val completed: Int
    val rows: List<Row>
    val live: Live?

    init {
        val week = dates.mapTo(hashSetOf()) { it.toString() }
        val done = tasks.filter { it.getBoolean("done") && it.getString("day") in week }
            .mapTo(hashSetOf()) { it.getString("id") }
        val entries = mutableMapOf<String, Row>()
        var active: Live? = null
        for ((index, log) in logs.withIndex()) {
            val history = log.getJSONArray("completed")
            val series = mutableMapOf<String, String>()
            for (i in 0 until history.length()) {
                val task = history.getJSONObject(i)
                val id = task.getString("id")
                done.add(id)
                if (!task.isNull("series")) series[id] = task.getString("series")
            }
            val values = log.getJSONArray("entries")
            for (i in 0 until values.length()) {
                val item = values.getJSONObject(i)
                val running = item.optBoolean("running")
                if (running) active = Live(index, log.getLong("asOf"), log.getLong("until"))
                // The weekly summary continues ticking while another day is selected.
                if (selected != null && dates[index] != selected) continue
                val task = item.getString("task")
                val id = series[task] ?: task
                val prior = entries[id]
                val title = if (id.isEmpty()) "Without a task" else item.getString("title")
                entries[id] = Row(id, title, (prior?.ms ?: 0L) + item.getLong("ms"), running || prior?.running == true)
            }
        }
        completed = done.size
        rows = entries.values.sortedWith(compareByDescending<Row> { it.ms }.thenBy { it.title }.thenBy { it.id })
        live = active
    }
}

/** Keep week controls, chart buttons and selection attached through sync, pause and resume. */
internal class WeekProgress(private val host: Agenda, private val clock: () -> SessionClock?) {
    // Null follows the current week across midnight and timezone changes.
    var start: LocalDate? = null
    var selectedDay: LocalDate? = null
    private val weekday = DateTimeFormatter.ofPattern("EEEEE")
    private val full = DateTimeFormatter.ofPattern("EEEE, MMM d, uuuu")
    private val rtl = host.resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL
    private fun firstDay(date: LocalDate) = date.with(WeekFields.of(Locale.getDefault()).dayOfWeek(), 1L)

    private fun move(weeks: Long) {
        val current = firstDay(LocalDate.now())
        val target = (start ?: current).plusWeeks(weeks)
        if (target > current) return
        start = target.takeIf { it < current }
        selectedDay = null
        bind()
    }

    private val previous = host.iconButton(R.drawable.back, "Previous week", Color.TRANSPARENT, host.ink) {
        move(-1)
    }.apply { if (rtl) rotation = 180f }
    private val next = host.iconButton(R.drawable.back, "Next week", Color.TRANSPARENT, host.ink) {
        move(1)
    }.apply { if (!rtl) rotation = 180f }
    private val period = host.label("", Design.sectionTitle).apply {
        if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
    }
    private val range = host.label("", Design.metadata, host.muted).apply {
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val summary = host.label("", Design.summaryTitle).apply { fontFeatureSettings = "tnum" }
    private val completed = host.label("", Design.metadata, host.muted)

    private fun TextView.display(value: String) {
        if (text != value) text = value
    }

    private inner class Day {
        val bar = View(host)
        private var barFill = Color.TRANSPARENT
        val initial = host.label("", Design.weekday, host.muted)
        val number = host.label("", Design.dayNumber)
        val button = with(host) {
            column().apply {
                gravity = Gravity.CENTER_HORIZONTAL or Gravity.BOTTOM
                isFocusable = true
                buttonFocus(accent, Design.fieldRadius)
                accessibilityDelegate = object : View.AccessibilityDelegate() {
                    override fun onInitializeAccessibilityNodeInfo(view: View, info: AccessibilityNodeInfo) {
                        buttonRole.onInitializeAccessibilityNodeInfo(view, info)
                        info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                            AccessibilityNodeInfo.ACTION_CLICK, if (view.isSelected) Design.showWeek else "Filter by day"
                        ))
                    }
                }
                setOnClickListener {
                    selectedDay = (it.tag as LocalDate).takeUnless { date -> date == selectedDay }
                    bind()
                }
                addView(FrameLayout(host).apply {
                    addView(bar, FrameLayout.LayoutParams(dp(14), dp(2), Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
                }, LinearLayout.LayoutParams(-1, dp(82)))
                for (label in listOf(initial, number)) {
                    label.gravity = Gravity.CENTER
                    label.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                    label.maxLines = 1
                    label.setAutoSizeTextTypeUniformWithConfiguration(10,
                        if (label === initial) Design.weekday else Design.dayNumber, 1, TypedValue.COMPLEX_UNIT_SP)
                }
                add(initial, gap = 8)
                number.minHeight = dp(32)
                number.minWidth = dp(32)
                number.pad(0, 3)
                addView(number, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(2) })
            }
        }

        fun bind(date: LocalDate, today: LocalDate) = with(host) {
            val selected = date == selectedDay
            button.tag = date
            button.isSelected = selected
            initial.display(date.format(weekday))
            initial.setTextColor(if (selected || date == today) accent else muted)
            number.display(date.dayOfMonth.toString())
            number.background = if (selected) shape(accent, Design.dayRadius) else null
            number.setTextColor(if (selected) paper else if (date == today) accent else ink)
        }

        fun update(date: String, total: Long, peak: Long) = with(host) {
            val description = "$date, ${worked(total)} focused"
            if (button.contentDescription != description) button.contentDescription = description
            val height = dp(if (total == 0L) 2 else maxOf(5, (76 * total / peak).toInt()))
            val fill = if (total == 0L) muted else accent
            if (barFill != fill) {
                bar.background = shape(fill, 7)
                barFill = fill
            }
            if (bar.layoutParams.height != height) {
                bar.layoutParams = bar.layoutParams.apply { this.height = height }
            }
        }
    }

    private val days = List(7) { Day() }
    private val daySummary = host.label("", Design.metadata, host.muted)
    private val filter = with(host) {
        column().apply {
            add(daySummary)
            add(row().apply {
                add(button(Design.showWeek, Color.TRANSPARENT, accent) {
                    days.firstOrNull { it.button.isSelected }?.button?.requestFocus()
                    selectedDay = null
                    bind()
                }, 1f)
                add(button(Design.openDay, Design.focusField(dark), accent) {
                    selectedDay?.let { host.select(it) }
                }, 1f, gap = Design.controlGap)
            }, gap = 6)
        }
    }
    private val breakdown = host.column()
    val body = with(host) {
        column().apply {
            add(row().apply {
                add(column().apply {
                    add(period)
                    add(range, gap = 3)
                }, 1f)
                square(previous, Design.mobileTarget)
                square(next, Design.mobileTarget)
            }, gap = if (compactHeight) 0 else 8)
            add(column().apply {
                background = shape(card, Design.cardRadius)
                pad(0, 14)
                add(summary.apply { pad(Design.mobileGutter, 0) })
                add(completed.apply { pad(Design.mobileGutter, 0) }, gap = 5)
                add(row().apply {
                    pad(4, 0)
                    for (day in days) add(day.button, 1f)
                }, gap = 8)
            }, gap = 12)
            add(label(Design.focusByTask, Design.sectionTitle).apply {
                if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
            }, gap = 18)
            add(filter, gap = 6)
            add(breakdown)
        }
    }

    fun bind(): Unit = with(host) {
        val today = LocalDate.now()
        val current = firstDay(today)
        start = start?.let(::firstDay)?.takeIf { it < current }
        val first = start ?: current
        val dates = List(7) { first.plusDays(it.toLong()) }
        val last = dates.last()
        if (selectedDay !in dates) selectedDay = null
        val selected = dates.indexOf(selectedDay)
        period.display(when (first) {
            current -> "This week"
            current.minusWeeks(1) -> "Last week"
            else -> first.year.toString()
        })
        val showYear = first.year != last.year || first.year != today.year && first == current.minusWeeks(1)
        val fmt = DateTimeFormatter.ofPattern(if (showYear) "MMM d, uuuu" else "MMM d")
        range.display("${first.format(fmt)} – ${last.format(fmt)}")
        if (start == null && next.isFocused) previous.requestFocus()
        next.isEnabled = start != null
        next.alpha = if (next.isEnabled) 1f else .3f
        for (i in days.indices) days[i].bind(dates[i], today)
        filter.visibility = if (selected < 0) View.GONE else View.VISIBLE

        val report = WeekReport(dates, dates.map(::dayLog), app.view?.tasks().orEmpty(), selectedDay)
        completed.display("${report.completed} completed")
        breakdown.removeAllViews()
        var running: TextView? = null
        for (item in report.rows) {
            val duration = label(worked(item.ms), Design.metadata, if (item.running) accent else muted)
            if (item.running) running = duration
            breakdown.add(textRow().apply {
                add(label(item.title, Design.taskTitle), 1f)
                add(duration, gap = 10)
            }, gap = 14)
        }
        if (report.rows.isEmpty()) {
            val scope = if (selected < 0) "this week" else "on this day"
            breakdown.add(label("No focus time recorded $scope.", 15, muted), gap = 12)
        }

        val labels = dates.map { it.format(full) }
        val totals = report.totals.toLongArray()
        fun updateChart() {
            summary.display("${worked(totals.sum())} focused")
            if (selected >= 0) daySummary.display("${labels[selected]} · ${worked(totals[selected])} focused")
            val peak = totals.max().coerceAtLeast(60_000L)
            for (i in days.indices) days[i].update(labels[i], totals[i], peak)
        }
        updateChart()
        // Reuse the compact player's synced clock. Only a date change needs fresh logs.
        val timer = clock() ?: return@with
        timer.onTick = null
        val active = report.live ?: return@with
        val base = totals[active.index]
        val taskBase = report.rows.firstOrNull { it.running }?.ms ?: 0L
        timer.onTick = { now ->
            if (LocalDate.now() != today) bind()
            else {
                val delta = active.delta(now)
                totals[active.index] = base + delta
                running?.display(worked(taskBase + delta))
                updateChart()
            }
        }
    }
}
