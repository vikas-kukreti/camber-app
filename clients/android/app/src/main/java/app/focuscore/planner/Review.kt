package app.focuscore.planner

import android.graphics.Color
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAdjusters
import java.time.temporal.WeekFields
import java.util.Locale
import org.json.JSONArray

/** Seven days of repeat previews plus all explicitly dated future work. */
internal fun Agenda.upcoming(open: (LocalDate) -> Unit) {
    val today = LocalDate.now()
    val state = app.view ?: return
    val tasks = state.tasks().filterNot { it.getBoolean("done") || it.getString("day").isEmpty() }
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
    val body = column()
    var destination: LocalDate? = null
    val page = formPage("Upcoming", body, dismissed = { destination?.let(open) })
    val fmt = DateTimeFormatter.ofPattern("EEE, MMM d")
    fun navigate(date: LocalDate) {
        destination = date
        page.dismiss()
    }
    if (byDay.isEmpty()) body.add(label("No tasks scheduled after today.", 16, muted), gap = 30)
    for ((date, list) in byDay) {
        val key = if (date == today.plusDays(1)) "Tomorrow" else date.format(fmt)
        val minutes = list.sumOf { it.getInt("minutes") }
        val details = if (minutes == 0) "" else " · ${plannedDuration(minutes)} planned"
        body.add(label("$key$details", Design.metadata, muted), gap = 22)
        for (task in list.sortedBy { it.optInt("minute", 1440) }) {
            body.add(row().apply {
                isFocusable = true
                accessibilityDelegate = buttonRole
                minimumHeight = dp(56)
                pad(14, 10)
                background = shape(card, Design.fieldRadius)
                buttonFocus(accent, Design.fieldRadius)
                add(label(task.getString("title"), Design.taskTitle).apply {
                    maxLines = 3
                    ellipsize = TextUtils.TruncateAt.END
                }, 1f)
                if (!task.isNull("minute")) add(label(clockText(java.time.LocalTime.ofSecondOfDay(
                    task.getInt("minute") * 60L)), Design.metadata, muted), gap = 8)
                setOnClickListener { navigate(date) }
            }, gap = 7)
        }
    }
    body.add(button("Plan tomorrow", Color.TRANSPARENT, accent) { navigate(today.plusDays(1)) }, gap = 16)
}

private fun worked(ms: Long): String = when {
    ms == 0L -> "0 min"
    ms < 60_000L -> "< 1 min"
    else -> plannedDuration((ms / 60_000L).toInt())
}

internal fun Agenda.progressWeek() {
    val firstDay = WeekFields.of(Locale.getDefault()).firstDayOfWeek
    val thisWeek = LocalDate.now().with(TemporalAdjusters.previousOrSame(firstDay))
    var start = thisWeek
    val body = column()
    val fmt = DateTimeFormatter.ofPattern("MMM d")
    fun drawWeek() {
        body.removeAllViews()
        val logs = (0L..6L).map { dayLog(start.plusDays(it)) }
        val totals = logs.map { it.getLong("total") }
        val peak = totals.max().coerceAtLeast(1)
        data class Total(val title: String, var ms: Long = 0)
        val entries = linkedMapOf<String, Total>()
        for (log in logs) {
            val completed = log.getJSONArray("completed")
            val series = (0 until completed.length()).associate {
                val task = completed.getJSONObject(it)
                task.getString("id") to task.optString("series", task.getString("id"))
            }
            val values = log.getJSONArray("entries")
            for (i in 0 until values.length()) {
                val item = values.getJSONObject(i)
                val id = item.getString("task")
                entries.getOrPut(series[id] ?: id) { Total(item.getString("title")) }.ms += item.getLong("ms")
            }
        }
        body.add(row().apply {
            square(iconButton(R.drawable.back, "Previous week", Color.TRANSPARENT, ink) {
                start = start.minusWeeks(1)
                drawWeek()
            }, Design.mobileTarget)
            val title = if (start == thisWeek) "This week" else "${start.format(fmt)} – ${start.plusDays(6).format(fmt)}"
            add(label(title, Design.taskTitle).apply { gravity = Gravity.CENTER }, 1f)
            square(iconButton(R.drawable.back, "Next week", Color.TRANSPARENT, ink) {
                start = start.plusWeeks(1)
                drawWeek()
            }.apply {
                rotation = 180f
                if (start == thisWeek) visibility = View.INVISIBLE
            }, Design.mobileTarget)
        })
        body.add(label("${worked(totals.sum())} focused", 26).apply { gravity = Gravity.CENTER }, gap = 18)
        body.add(row().apply {
            background = shape(card, Design.cardRadius)
            pad(8, 18)
            for ((index, total) in totals.withIndex()) {
                val day = start.plusDays(index.toLong())
                add(column().apply {
                    gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                    minimumHeight = dp(126)
                    val dayName = day.format(DateTimeFormatter.ofPattern("EEEE"))
                    contentDescription = "$dayName, ${worked(total)} focused"
                    isFocusable = true
                    buttonFocus(accent, 8)
                    setOnClickListener { app.message(contentDescription.toString()) }
                    val h = if (total == 0L) 2 else maxOf(5, (92 * total / peak).toInt())
                    addView(View(this@progressWeek).apply {
                        background = shape(if (total == 0L) edge else accent, 6)
                    }, LinearLayout.LayoutParams(dp(12), dp(h)))
                    add(label(dayName.take(1), Design.metadata, muted).apply { gravity = Gravity.CENTER }, gap = 10)
                }, 1f)
            }
        }, gap = 22)
        for ((title, total) in entries.values.sortedByDescending { it.ms }) {
            body.add(row().apply {
                add(label(title, Design.taskTitle), 1f)
                add(label(worked(total), Design.metadata, muted), gap = 10)
            }, gap = 18)
        }
        if (entries.isEmpty()) body.add(label("Focus time will appear here after a session.", 15, muted), gap = 18)
    }
    drawWeek()
    formPage("Progress", body)
}
