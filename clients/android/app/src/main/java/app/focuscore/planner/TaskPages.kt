package app.focuscore.planner

import android.app.NotificationManager
import android.app.TimePickerDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.text.Editable
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.text.format.DateFormat
import android.view.*
import android.view.inputmethod.EditorInfo
import android.widget.*
import java.net.URI
import java.net.URISyntaxException
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import org.json.JSONObject

fun Agenda.clockText(value: LocalTime): String =
    value.format(
        DateTimeFormatter.ofPattern(if (DateFormat.is24HourFormat(this)) "HH:mm" else "h:mm a")
    )

internal fun JSONObject.repeatLabel(preview: Boolean): String? {
    val rule = getString("repeat")
    if (rule == "none") return null
    val label = rule.replaceFirstChar(Char::uppercase)
    return if (preview) "$label ${Design.preview}" else label
}

fun Agenda.taskDetails(task: JSONObject, showDay: Boolean, preview: Boolean = false): String {
    val parts = mutableListOf<String>()
    if (showDay) {
        val day = task.getString("day")
        parts += when (day) {
            "" -> Design.inbox
            LocalDate.now().toString() -> "Today"
            else -> LocalDate.parse(day).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
        }
    }
    val minutes = task.getLong("minutes")
    if (!task.isNull("minute")) {
        val minute = task.getLong("minute")
        val start = LocalTime.ofSecondOfDay(minute * 60)
        val suffix = if (minute + minutes >= 1440) " ${Design.nextDay}" else ""
        parts += if (minutes == 0L) clockText(start)
            else "${clockText(start)}–${clockText(start.plusMinutes(minutes))}$suffix"
    }
    if (minutes > 0) parts += "$minutes min"
    task.repeatLabel(preview)?.let(parts::add)
    task.optJSONArray("subtasks")?.takeIf { it.length() > 0 }?.let { steps ->
        val done = (0 until steps.length()).count { steps.getJSONObject(it).optBoolean("done") }
        parts += "$done/${steps.length()} " + if (steps.length() == 1) "subtask" else "subtasks"
    }
    if (task.optString("notes").isNotBlank()) parts += "Notes"
    return parts.joinToString(" · ").ifEmpty { "Anytime" }
}

private fun Agenda.pick(title: String, options: List<String>, current: Int, select: (Int) -> Unit) {
    prompt(title)
        .setSingleChoiceItems(options.toTypedArray(), current) { dialog, index ->
            dialog.dismiss()
            select(index)
        }
        .setNegativeButton("Cancel", null)
        .present()
}

private fun Agenda.option(symbol: Int, action: () -> Unit) =
    button("", paper, ink, action).apply {
        controlSurface(paper, Design.fieldRadius, outlined = true)
        leading(symbol, accent)
        gravity = Gravity.START or Gravity.CENTER_VERTICAL
        textSize = Design.metadata.toFloat()
        pad(10, 8)
    }

private fun Agenda.selectPreset(button: TextView, selected: Boolean) {
    button.isSelected = selected
    button.controlSurface(if (selected) accent else paper, outlined = !selected)
    button.setTextColor(if (selected) paper else ink)
}

private fun EditText.submitWithKeyboard(page: PlannerPage) {
    imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_FULLSCREEN
    setOnEditorActionListener { _, action, event ->
        if (action != EditorInfo.IME_ACTION_DONE && event?.keyCode != KeyEvent.KEYCODE_ENTER)
            return@setOnEditorActionListener false
        if (event == null || event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
            val save = page.fieldAction
            if (save?.isEnabled == true) save.performClick()
        }
        true
    }
}

// EditText.error uses a separate popup that can land underneath the keyboard.
private fun Surfaces.submissionError() =
    label("", Design.metadata, danger).apply {
        visibility = View.GONE
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }

private fun Agenda.validationFor(input: EditText): TextView {
    val message = submissionError()
    input.accessibilityDelegate = object : View.AccessibilityDelegate() {
        override fun onInitializeAccessibilityNodeInfo(
            host: View, info: android.view.accessibility.AccessibilityNodeInfo,
        ) {
            super.onInitializeAccessibilityNodeInfo(host, info)
            if (message.visibility == View.VISIBLE) {
                info.isContentInvalid = true
                info.error = message.text
            }
        }
    }
    message.clearWhenEditing(input)
    return message
}

private fun TextView.clearWhenEditing(vararg fields: EditText) {
    val changes = object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
        override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
        override fun afterTextChanged(s: Editable?) { visibility = View.GONE }
    }
    fields.forEach { it.addTextChangedListener(changes) }
}

private fun TextView.rejected(page: PlannerPage, reason: String) {
    page.restoreControls()
    text = reason
    visibility = View.VISIBLE
}

private fun Agenda.customDuration(duration: Int, saved: Bundle? = null, change: (Int) -> Unit): PlannerPage {
    val minutes = field("Minutes", duration.toString()).apply {
        inputType = InputType.TYPE_CLASS_NUMBER
        if (saved == null) setSelectAllOnFocus(true) else restoreInput(saved, "")
    }
    val validation = validationFor(minutes)
    val body = column().apply {
        add(minutes)
        add(validation, gap = 6)
    }
    val focus = minutes.takeIf { saved?.getBoolean("focused") != false }
    val page = formPage(Design.focusDuration, body, focus = focus, saveLabel = "Set", modal = true) { form ->
        val number = minutes.text.toString().toIntOrNull() ?: 0
        if (number !in 1..1440) {
            validation.text = Design.durationRange
            validation.visibility = View.VISIBLE
            minutes.beginEditing()
        } else {
            change(number)
            form.dismiss()
        }
    }
    page.retainInputs = { minutes.inputState() }
    minutes.submitWithKeyboard(page)
    return page
}

internal fun focusPreview(minutes: Int, rest: Int, intervals: Boolean): String {
    if (rest == 0) return "$minutes min focus · No breaks"
    val count = if (intervals) (minutes - 1) / 30 else 0
    if (count == 0) return "$minutes min focus · $rest min break after"
    val breaks = if (count == 1) "1 break" else "$count breaks"
    return "$minutes min focus · $breaks of $rest min along the way\nFocus resumes automatically. Final break: $rest min."
}

internal fun Agenda.quickDuration(saved: Bundle? = null, taskId: String? = saved?.getString("id")) {
    val state = app.view ?: return
    val tasks = nextOpen(state).toMutableList()
    // Long-pressing a future task configures that task, even after rotation.
    if (taskId != null && tasks.none { it.getString("id") == taskId }) {
        val item = state.tasks().firstOrNull { it.getString("id") == taskId && !it.getBoolean("done") }
            ?: return notice("This task is no longer available.")
        tasks.add(0, item)
    }
    var chosen = tasks.firstOrNull { it.getString("id") == taskId }
    val defaults = focusDefault
    var countUp = saved?.getBoolean("countUp") ?: (defaults == FocusDefault.CountUp)
    val picker = PlannerPage(this, Presentation.Sheet)
    val initialMinutes = defaults.minutes(chosen).toString()
    val input = field("Min", initialMinutes).apply {
        inputType = InputType.TYPE_CLASS_NUMBER
        setSelectAllOnFocus(true)
        if (saved != null) restoreInput(saved, initialMinutes)
        contentDescription = "Focus minutes"
        textSize = if (resources.configuration.fontScale > 1.25f) 27f else 38f
        gravity = Gravity.CENTER
        background = null
        pad(0, 2)
        setOnFocusChangeListener { _, focused ->
            background = if (focused) shape(paper, Design.fieldRadius, accent) else null
        }
        fontFeatureSettings = "tnum"
    }
    val preview = label("", Design.metadata, muted).apply {
        gravity = Gravity.CENTER
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    val skip = CheckBox(this).apply {
        text = "Skip breaks this session"
        typeface = regular
        textSize = 15f
        minHeight = dp(Design.mobileTarget)
        setTextColor(ink)
        isChecked = saved?.getBoolean("skip") == true
    }
    fun adjust(by: Int) {
        val old = input.text.toString().toIntOrNull() ?: Design.defaultMinutes
        input.setText((old.coerceIn(1, 1440) + by).coerceIn(1, 1440).toString())
        input.selectAll()
    }
    val less = iconButton(R.drawable.minus, "Subtract 5 minutes", paper, ink) { adjust(-5) }.apply { focusPress() }
    val more = iconButton(R.drawable.add, "Add 5 minutes", paper, ink) { adjust(5) }.apply { focusPress() }
    val enlarged = resources.configuration.run { fontScale > 1.3f && screenWidthDp < 500 }
    val presets = column()
    val rows = List(if (enlarged) 2 else 1) { index ->
        row().also { presets.add(it, gap = if (index == 0) 0 else 6) }
    }
    val choices = listOf(5, 15, 25, 45)
    val buttons = choices.mapIndexed { index, length ->
        button("$length min", paper, ink) {
            input.setText(length.toString())
            input.selectAll()
        }.apply {
            pad(2, 6)
            focusPress()
            val line = rows[if (enlarged) index / 2 else 0]
            line.add(this, 1f, if (line.childCount == 0) 0 else 6)
        }
    }
    val task = option(R.drawable.subtask) {
        val options = listOf("Without a task") + tasks.map {
            "${it.getString("title")} · ${taskDetails(it, it.getString("day") != LocalDate.now().toString())}"
        }
        pick("Focus on", options, tasks.indexOf(chosen) + 1) { index ->
            chosen = tasks.getOrNull(index - 1)
            input.setText(defaults.minutes(chosen).toString())
        }
    }.apply {
        gravity = Gravity.CENTER_VERTICAL
        setCompoundDrawablesRelativeWithIntrinsicBounds(
            icon(R.drawable.subtask, accent), null, icon(R.drawable.chevron, muted), null)
        maxLines = 2
        ellipsize = TextUtils.TruncateAt.END
        visibility = if (tasks.isEmpty()) View.GONE else View.VISIBLE
    }
    var request: JSONObject? = null
    val start = barButton(Design.startFocus, R.drawable.play_solid, accent, paper) {
        val minutes = input.text.toString().toIntOrNull() ?: 0
        if ((countUp || minutes in 1..1440) && !picker.closing) {
            request = focusRequest(chosen, countUp, minutes, skip.isChecked)
            picker.dismiss()
        }
    }
    start.focusPress()
    picker.fieldAction = start
    picker.tag = Design.focusDuration
    picker.retainInputs = { input.inputState().apply {
        putString("id", chosen?.getString("id"))
        putBoolean("skip", skip.isChecked)
        putBoolean("countUp", countUp)
    } }
    picker.onClosed = { request?.let { startTimer(it, it.optString("target")) } }
    val modes = (if (enlarged) column() else row()).apply {
        background = shape(secondary, 26)
        pad(4, 0)
    }
    val timed = column().apply {
        add(row().apply {
            gravity = Gravity.CENTER
            square(less, Design.mobileTarget)
            addView(column().apply {
                add(input)
                add(label("minutes", Design.metadata, muted).apply { gravity = Gravity.CENTER }, gap = 3)
            }, LinearLayout.LayoutParams(dp(128), -2).apply { marginStart = dp(12); marginEnd = dp(12) })
            square(more, Design.mobileTarget)
        }, gap = 14)
        add(presets, gap = 14)
    }
    val body = column().apply {
        add(task)
        add(modes, gap = if (tasks.isEmpty()) 0 else 10)
        add(timed)
        add(preview.apply { pad(0, 10) })
        add(skip)
    }
    val content = column().apply {
        pad(Design.mobileGutter, if (compactHeight) 4 else 12)
        add(sheetHeader(Design.focusDuration, sheetAction("Cancel", picker::dismiss)))
        add(PageScroll(this@quickDuration).apply { addView(body) })
    }
    picker.install(content, focus = input.takeIf { !countUp && saved?.getBoolean("focused") == true }, footer = start)
    fun TextView.selectMode(selected: Boolean) {
        isSelected = selected
        controlSurface(if (selected) paper else Color.TRANSPARENT, outlined = false)
        setTextColor(if (selected) accent else muted)
    }
    fun refresh() {
        val minutes = input.text.toString().toIntOrNull() ?: 0
        val valid = countUp || minutes in 1..1440
        timed.visibility = if (countUp) View.GONE else View.VISIBLE
        skip.visibility = if (!countUp && state.optInt("rest") > 0) View.VISIBLE else View.GONE
        (modes.getChildAt(0) as TextView).selectMode(!countUp)
        (modes.getChildAt(1) as TextView).selectMode(countUp)
        start.isEnabled = valid
        start.alpha = if (valid) 1f else .5f
        less.isEnabled = minutes != 1
        more.isEnabled = minutes != 1440
        less.alpha = if (less.isEnabled) 1f else .4f
        more.alpha = if (more.isEnabled) 1f else .4f
        task.text = chosen?.getString("title") ?: "Without a task"
        task.contentDescription = "Focus on: ${task.text}"
        buttons.forEachIndexed { index, button -> selectPreset(button, choices[index] == minutes) }
        val rest = if (skip.isChecked) 0 else state.getInt("rest")
        preview.text = when {
            countUp -> "No time limit or automatic breaks. End the session to save your focus time."
            valid -> focusPreview(minutes, rest, state.optBoolean("intervals"))
            else -> Design.durationRange
        }
        preview.setTextColor(if (valid) muted else danger)
    }
    for (up in listOf(false, true)) {
        modes.add(button(if (up) "Count up" else "Countdown", paper, ink) {
            if (up && input.hasFocus()) picker.endEditing()
            countUp = up
            refresh()
        }, 1f, if (up) 6 else 0)
    }
    input.addTextChangedListener(object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
        override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
        override fun afterTextChanged(s: Editable?) = refresh()
    })
    skip.setOnCheckedChangeListener { _, _ -> refresh() }
    input.submitWithKeyboard(picker)
    refresh()
    picker.show()
}

internal fun Agenda.quickParse(title: String, day: String): JSONObject =
    Engine.run(command("parseCapture").put("title", title).put("day", day))

/** A single entry path for quick capture, dated work and routines. */
fun Agenda.taskEditor(
    task: JSONObject?,
    selected: String,
    saved: Bundle?,
    initialName: String,
    dismissed: () -> Unit,
): () -> Bundle? {
    // Preserve the remaining lines of a share as notes. Long passages need a
    // separate title, so leave the entire passage intact in the notes field.
    val firstLine = initialName.substringBefore('\n').takeIf { it.toByteArray().size <= 1024 }.orEmpty()
    val initialNotes = initialName.removePrefix(firstLine).trim()
    val title =
        field(Design.titleHint)
            .apply {
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                typeface = regular
                textSize = Design.summaryTitle.toFloat()
                restoreInput(saved, task?.getString("title") ?: firstLine)
            }
    var day = saved?.getString("day") ?: task?.getString("day") ?: selected
    var minute = saved?.getInt("minute") ?: task?.optInt("minute", -1) ?: -1
    var duration = saved?.getInt("duration") ?: task?.getInt("minutes") ?: 0
    val rules = listOf("none", "daily", "weekdays", "weekly", "monthly", "yearly")
    val options = listOf("Doesn’t repeat", "Daily", "Weekdays", "Weekly", "Monthly", "Yearly")
    var repeat =
        saved?.getInt("repeat")
            ?: rules.indexOf(task?.getString("repeat") ?: "none").coerceAtLeast(0)
    var interpret = task == null && saved?.getBoolean("interpret", true) != false
    var parsedTitle = saved?.getString("parsedTitle")
    val result = label("", Design.metadata, accent).apply {
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    val enlarged = resources.configuration.run { fontScale > 1.3f && screenWidthDp < 500 }
    val review = (if (enlarged) column() else row()).apply { add(result, 1f) }
    val schedule = if (enlarged) column() else row()
    val lengths = column()
    val preview = label("", Design.metadata, muted)
    val pastHint = label("This date is in the past. Saving will also show this task as overdue on Today.",
        Design.metadata, muted)
    val repetition = row()
    val details = column().apply {
        add(schedule)
        add(label("Time estimate", 14, muted), gap = 18)
        add(lengths, gap = 10)
        add(preview, gap = 6)
        add(repetition, gap = 14)
        if (task == null && saved?.getBoolean("details") != true) visibility = View.GONE
    }
    lateinit var summary: TextView
    summary = option(R.drawable.calendar) {
        summary.visibility = View.GONE
        details.visibility = View.VISIBLE
        schedule.getChildAt(0).requestFocus()
    }.apply {
        visibility = if (details.visibility == View.GONE) View.VISIBLE else View.GONE
        setCompoundDrawablesRelativeWithIntrinsicBounds(
            icon(R.drawable.calendar, accent), null, icon(R.drawable.chevron, muted), null)
        gravity = Gravity.CENTER_VERTICAL
        tooltipText = Design.taskOptions
    }
    var durationSheet: PlannerPage? = null
    fun refresh(manual: Boolean = true) {
        // Once the person adjusts a field, make its value authoritative.
        // Commit any recognized title so later edits can't reset their choices.
        if (manual && interpret) {
            interpret = false
            parsedTitle?.let {
                title.setText(it)
                title.setSelection(it.length)
            }
            parsedTitle = null
        }
        review.visibility = if (parsedTitle == null) View.GONE else View.VISIBLE
        if (parsedTitle != null) result.text = "Title: $parsedTitle"
        schedule.removeAllViews()
        lengths.removeAllViews()
        repetition.removeAllViews()
        val today = LocalDate.now()
        pastHint.visibility = if (task == null && day.isNotEmpty() && day < today.toString()) View.VISIBLE else View.GONE
        val dayLabel =
            when (day) {
                "" -> "Inbox"
                today.toString() -> "Today"
                today.plusDays(1).toString() -> "Tomorrow"
                else -> LocalDate.parse(day).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
            }
        val timeLabel = if (minute < 0) "Anytime" else clockText(LocalTime.ofSecondOfDay(minute * 60L))
        summary.text = buildList {
            add(dayLabel)
            if (minute >= 0) add(timeLabel)
            add(if (duration > 0) "$duration min" else "No estimate")
            if (repeat != 0) add(options[repeat])
        }.joinToString(" · ")
        summary.contentDescription = "${Design.taskOptions}: ${summary.text}"
        val rest = app.view?.optInt("rest") ?: 0
        preview.visibility = if (duration > 30 && rest > 0 && app.view?.optBoolean("intervals") == true &&
            focusDefault == FocusDefault.Estimate)
            View.VISIBLE else View.GONE
        if (preview.visibility == View.VISIBLE) preview.text = focusPreview(duration, rest, true)
        schedule.add(
            option(R.drawable.calendar) {
                    val dates = listOf("Today", "Tomorrow", "Choose date…", "Inbox")
                    pick("Schedule", dates, dates.indexOf(dayLabel)) {
                        when (it) {
                            0 -> day = today.toString()
                            1 -> day = today.plusDays(1).toString()
                            2 -> {
                                chooseDate(if (day.isEmpty()) today else LocalDate.parse(day)) { d
                                    ->
                                    day = d.toString()
                                    refresh()
                                }
                                return@pick
                            }
                            3 -> {
                                day = ""
                                minute = -1
                                repeat = 0
                            }
                        }
                        refresh()
                    }
                }
                .apply {
                    text = dayLabel
                    contentDescription = "Date: $dayLabel"
                },
            1f,
        )
        schedule.add(
            option(R.drawable.clock) {
                    val start = if (minute < 0) 540 else minute
                    TimePickerDialog(
                            this,
                            { _, h, m ->
                                minute = h * 60 + m
                                if (day.isBlank()) day = today.toString()
                                refresh()
                            },
                            start / 60,
                            start % 60,
                            DateFormat.is24HourFormat(this),
                        )
                        .apply {
                            setButton(TimePickerDialog.BUTTON_NEUTRAL, "Anytime") { _, _ ->
                                minute = -1
                                refresh()
                            }
                            show()
                        }
                }
                .apply {
                    text = timeLabel
                    contentDescription = "Time: $timeLabel"
                },
            1f,
            10,
        )
        val presets = Design.presets
        // A four-digit custom duration needs more room than a preset. Reflow
        // the buttons instead of reducing the user's chosen text size.
        val config = resources.configuration
        val columns = when {
            config.fontScale > 1.6f -> 2
            config.fontScale > 1.15f || config.screenWidthDp < 400 -> 3
            else -> 6
        }
        lateinit var line: LinearLayout
        for ((index, length) in (listOf(0) + presets + -1).withIndex()) {
            if (index % columns == 0) {
                line = row()
                lengths.add(line, gap = if (index == 0) 0 else 6)
            }
            val active = if (length < 0) duration > 0 && duration !in presets else duration == length
            val value = when (length) {
                -1 -> if (active) "${duration}m" else "More"
                0 -> "None"
                else -> "${length}m"
            }
            line.add(
                button(value, paper, ink) {
                        if (length >= 0) {
                            duration = length
                            refresh()
                        } else durationSheet = customDuration(duration.takeIf { it > 0 } ?: Design.defaultMinutes) {
                            duration = it
                            refresh()
                        }
                    }
                    .apply {
                        selectPreset(this, active)
                        textSize = 14f
                        minWidth = 0
                        pad(0, 6)
                        contentDescription = when (length) {
                            -1 -> if (duration == 0) "Custom duration, no estimate" else "Custom duration, $duration minutes"
                            0 -> "No estimate"
                            else -> "$length minutes"
                        }
                    },
                1f,
                if (index % columns == 0) 0 else 5,
            )
        }
        repetition.add(
            option(R.drawable.repeat) {
                    pick("Repeat", options, repeat) {
                        repeat = it
                        if (repeat != 0 && day.isEmpty()) day = today.toString()
                        refresh()
                    }
                }
                .apply {
                    text = options[repeat]
                    contentDescription = "Repeat: ${options[repeat]}"
                    setCompoundDrawablesRelativeWithIntrinsicBounds(
                        icon(R.drawable.repeat, accent),
                        null,
                        icon(R.drawable.chevron, muted),
                        null,
                    )
                },
            1f,
        )
    }
    fun parseTitle() {
        if (!interpret) return
        val raw = title.text.toString()
        val parsed = quickParse(raw, selected)
        val recognized = parsed.optString("title", raw.trim()).takeIf { it != raw.trim() }
        val newDay = parsed.optString("day", selected)
        val newMinute = parsed.optInt("minute", -1)
        val newDuration = parsed.optInt("minutes")
        val newRepeat = rules.indexOf(parsed.optString("repeat", "none")).coerceAtLeast(0)
        if (parsedTitle == recognized && day == newDay && minute == newMinute &&
            duration == newDuration && repeat == newRepeat) return
        parsedTitle = recognized
        day = newDay
        minute = newMinute
        duration = newDuration
        repeat = newRepeat
        refresh(manual = false)
    }
    review.add(button("Keep as typed", Color.TRANSPARENT, muted) {
        parsedTitle = null
        day = selected
        minute = -1
        duration = 0
        repeat = 0
        refresh()
    }.apply { textSize = Design.metadata.toFloat(); pad(6, 4) }, gap = 6)
    refresh(manual = false)
    if (interpret) {
        if (saved == null && title.text.isNotEmpty()) parseTitle()
        title.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) = parseTitle()
        })
    }
    val validation = validationFor(title)
    val contentDraft = saved?.getBundle("content") ?: initialNotes.takeIf { it.isNotEmpty() }?.let { notes ->
        Bundle().apply { putBundle("notes", Bundle().apply { putString("text", notes) }) }
    }
    val content = TaskContent(this, task, contentDraft)
    val originalNote = task?.optString("resumeNote").orEmpty()
    val resumeState = saved?.getBundle("resumeNote")
    val resume = if (originalNote.isBlank()) null else field(Design.resumeNote).apply {
        setSingleLine(false)
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or
            InputType.TYPE_TEXT_FLAG_MULTI_LINE
        imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN
        minLines = 2
        gravity = Gravity.START or Gravity.TOP
        restoreInput(resumeState, originalNote)
    }
    val body =
        column().apply {
            add(title)
            add(validation, gap = 6)
            add(review)
            add(summary, gap = Design.controlGap)
            add(pastHint, gap = 4)
            if (resume != null) {
                add(row().apply {
                    add(label(Design.resumeNote, Design.sectionTitle), 1f)
                    square(iconButton(R.drawable.clear, "Clear resume note", Color.TRANSPARENT, muted) {
                        resume.text.clear()
                    }, Design.mobileTarget)
                }, gap = 4)
                add(resume)
            }
            add(content.view)
            add(details, gap = Design.controlGap)
        }
    fun dirty() =
        title.text.toString() != (task?.getString("title") ?: "") ||
            day != (task?.getString("day") ?: selected) ||
            minute != (task?.optInt("minute", -1) ?: -1) ||
            duration != (task?.getInt("minutes") ?: 0) ||
            resume?.text?.toString().orEmpty() != originalNote ||
            rules[repeat] != (task?.getString("repeat") ?: "none") || content.dirty()
    fun stale() = task != null &&
        app.view?.tasks()?.find { it.getString("id") == task.getString("id") }?.getString("version") !=
            task.getString("version")
    val custom = saved?.getBundle("custom")
    val focus = if (custom != null) null else resume?.takeIf { resumeState?.getBoolean("focused") == true } ?:
        content.restoredFocus ?:
        title.takeIf { saved?.getBoolean("focused") ?: (task == null) }
    val error = submissionError()
    if (resume != null) error.clearWhenEditing(resume)
    val page =
        formPage(if (task == null) Design.newTask else Design.editTask, body, dismissed, ::dirty, focus,
            error = error, modal = true) { form ->
            val name = parsedTitle ?: title.text.toString().trim()
            val problem = when {
                name.isEmpty() -> "Enter a task name."
                name.toByteArray().size > 1024 -> Design.shortenTitle
                else -> null
            }
            if (problem != null) {
                validation.text = problem
                validation.visibility = View.VISIBLE
                title.beginEditing()
                return@formPage
            }
            error.visibility = View.GONE
            val resumeNote = resume?.text?.toString().orEmpty().trim()
            if (resumeNote.toByteArray().size > 16_384) {
                error.text = "Shorten the resume note to 16 KB or less."
                error.visibility = View.VISIBLE
                resume?.beginEditing()
                return@formPage
            }
            if (!content.validate(error)) return@formPage
            fun submit(copy: Boolean) {
                val item = (if (copy || task == null) JSONObject() else JSONObject(task.toString()))
                    .put("title", name)
                    .put("day", day)
                    .put("minute", if (minute < 0) JSONObject.NULL else minute)
                    .put("minutes", duration)
                    .put("repeat", rules[repeat])
                    .put("resumeNote", resumeNote)
                content.writeTo(item)
                if (!form.beginWrite()) return
                app.send(command("save").put("task", item), failure = { error.rejected(form, it) }) {
                    form.dismiss()
                    if (copy || day != selected && day != task?.getString("day")) showDestination(day)
                }
            }
            if (stale())
                prompt("${Design.saveCopy}?")
                    .setMessage(Design.taskChanged)
                    .setNegativeButton(Design.keepEditing, null)
                    .setPositiveButton(Design.saveCopy) { _, _ -> submit(true) }
                    .present()
            else submit(false)
        }
    page.inputTransfer = content.actions
    if (task != null)
        body.add(
            button("Delete task", card, danger) {
                val repeating = task.getString("repeat") != "none"
                val session = app.view?.optJSONObject("session")
                val message = buildList {
                    if (repeating) add(Design.seriesHint)
                    if (session?.getString("task") == task.getString("id") && !session.getBoolean("resting"))
                        add(Design.deleteTimer)
                }
                prompt(if (repeating) Design.deleteSeries else "Delete this task?")
                    .setMessage(message.joinToString("\n\n").ifEmpty { null })
                    .setNegativeButton("Cancel", null)
                    .setPositiveButton("Delete") { _, _ ->
                        if (page.beginWrite("Deleting…")) {
                            taskAction("delete", task, failure = { error.rejected(page, it) }) {
                                page.dismiss()
                            }
                        }
                    }
                    .present(destructive = true)
            },
            gap = 8,
        )
    title.submitWithKeyboard(page)
    if (custom != null) durationSheet = customDuration(duration, custom) {
        duration = it
        refresh()
    }
    return {
        if (page.closing) null else title.inputState().apply {
            putString("task", task?.toString())
            putString("destination", selected)
            putBoolean("interpret", interpret)
            putString("parsedTitle", parsedTitle)
            resume?.let { putBundle("resumeNote", it.inputState()) }
            putString("day", day)
            putInt("minute", minute)
            putInt("duration", duration)
            putInt("repeat", repeat)
            putBoolean("details", details.visibility == View.VISIBLE)
            putBundle("content", content.draft())
            durationSheet?.takeIf { it.isShowing && !it.closing }?.let { sheet ->
                putBundle("custom", sheet.retainInputs?.invoke())
            }
        }
    }
}

private fun Agenda.timerSettings() {
    val manager = getSystemService(NotificationManager::class.java)
    val general =
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
    val target =
        when {
            !notificationsAllowed(manager) || manager.getNotificationChannel("timer") == null -> general
            timerImportance() <= NotificationManager.IMPORTANCE_MIN ->
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, "timer")
            Build.VERSION.SDK_INT >= 36 ->
                Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            else -> general
        }
    try {
        startActivity(target)
    } catch (_: ActivityNotFoundException) {
        startActivity(general)
    }
}

private fun Agenda.notificationOptions() {
    val chip =
        Switch(this).apply {
            controlSurface(Color.TRANSPARENT)
            text = "Text countdown"
            typeface = regular
            setTextColor(ink)
            textSize = 16f
            isChecked = app.textCountdown
            minimumHeight = dp(48)
            setOnCheckedChangeListener { _, checked -> app.textCountdown = checked }
        }
    val options =
        column().apply {
            add(chip)
            add(label("Turn on if the pill shows the task name instead of time left.", 14, muted))
            add(button("Live Update settings") { timerSettings() }, gap = 18)
        }
    formPage("Timer notifications", options).retainInputs = { Bundle().apply { putBoolean("notifications", true) } }
}

private fun serverError(server: String, current: String): String? {
    val address = try {
        URI(server)
    } catch (_: URISyntaxException) {
        null
    }
    return when {
        server.isEmpty() -> "Enter the server URL."
        address == null || address.scheme !in listOf("https", "http") || address.host.isNullOrEmpty() ||
            address.port == 0 || address.port > 65535 || address.rawAuthority.endsWith(':') ->
            "Enter a full server URL starting with https:// or http://."
        address.rawUserInfo != null || address.rawQuery != null || address.rawFragment != null ->
            "Remove credentials, query parameters and fragments from the server URL."
        current.isNotEmpty() && current != server.trimEnd('/') -> "Disconnect before changing servers."
        else -> null
    }
}

// Sending includes the first connection attempt, before the relay has confirmed anything.
private fun JSONObject.syncFeedback(): String {
    val message = getString("syncDetail")
    val status = getString("status")
    return when {
        status == "On device" -> message
        status == "Live" && optString("issue").isEmpty() -> message
        optBoolean("syncVerified") -> "Server connection verified. $message"
        else -> "Sync settings saved on this device. $message"
    }
}

private fun Agenda.syncSettings(
    state: JSONObject,
    saved: Bundle?,
    dismissed: () -> Unit,
): (JSONObject, Boolean) -> Unit {
    val current = state.getString("url")
    val detail = label("", 14, muted).apply {
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    val url =
        field("https://sync.example.com").apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            imeOptions = EditorInfo.IME_ACTION_NEXT or EditorInfo.IME_FLAG_NO_FULLSCREEN or
                EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            restoreInput(saved?.getBundle("url"), current)
        }
    val token =
        field("").apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            restoreInput(saved?.getBundle("token"), "")
        }
    val urlError = validationFor(url)
    val tokenError = validationFor(token)
    url.setOnEditorActionListener { _, action, _ ->
        if (action == EditorInfo.IME_ACTION_NEXT) token.requestFocus() else false
    }
    val listen =
        Switch(this).apply {
            controlSurface(Color.TRANSPARENT)
            text = "Listen for sessions in the background"
            typeface = regular
            setTextColor(ink)
            textSize = 15f
            isChecked = saved?.getBoolean("listening") ?: app.companionEnabled
            minimumHeight = dp(56)
            switchPadding = dp(14)
        }
    val blocked = submissionError().apply {
        text = "Background listening is paused. Allow Camber notifications and turn on Live timer."
    }
    val notificationSettings = button("Open notification settings") { timerSettings() }
    val error = submissionError().apply { clearWhenEditing(url, token) }
    fun showAccess(allowed: Boolean) {
        blocked.visibility = if (listen.isChecked && !allowed) View.VISIBLE else View.GONE
        notificationSettings.visibility = blocked.visibility
    }
    listen.setOnCheckedChangeListener { _, checked ->
        error.visibility = View.GONE
        showAccess(timerImportance() > NotificationManager.IMPORTANCE_NONE)
        if (checked && blocked.visibility == View.VISIBLE) requestAlerts()
    }
    fun disconnect(page: PlannerPage) {
        prompt("Disconnect this device?")
            .setMessage("Your plan stays on this device. Sync and background listening will stop.")
            .setNegativeButton("Cancel", null)
            .setPositiveButton("Disconnect") { _, _ ->
                if (!page.beginWrite("Disconnecting…")) return@setPositiveButton
                app.send(command("connect").put("url", "").put("token", ""),
                    failure = { error.rejected(page, it) }) {
                    app.companionEnabled = false
                    page.dismiss()
                }
            }
            .present(destructive = true)
    }
    lateinit var form: PlannerPage
    val body =
        column().apply {
            add(detail)
            fun addInput(name: String, input: EditText, validation: TextView) {
                input.id = View.generateViewId()
                input.isSaveEnabled = false
                input.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
                if (Build.VERSION.SDK_INT >= 30) input.importantForContentCapture = View.IMPORTANT_FOR_CONTENT_CAPTURE_NO
                add(label(name, Design.metadata).apply { labelFor = input.id }, gap = 12)
                add(input, gap = 5)
                add(validation, gap = 4)
            }
            addInput("Server URL", url, urlError)
            addInput("Pairing token", token, tokenError)
            add(listen, gap = 8)
            add(
                label(
                    "Receive timers from other devices when Camber is closed. Android shows an ongoing notification, even between timers.",
                    14,
                    muted,
                )
            )
            add(blocked, gap = 8)
            add(notificationSettings, gap = 8)
            if (current.isNotEmpty()) add(button("Disconnect", card, danger) { disconnect(form) }, gap = 18)
        }
    fun changed() = url.text.toString() != current ||
        token.text.isNotEmpty() || listen.isChecked != app.companionEnabled
    val focus = when {
        saved?.getBundle("url")?.getBoolean("focused") == true -> url
        saved?.getBundle("token")?.getBoolean("focused") == true -> token
        saved == null && state.getString("status") == "Check token" -> token
        else -> null
    }
    form = formPage(Design.syncDevices, body, dismissed, ::changed, focus, error = error) { page ->
        val server = url.text.toString().trim()
        val secret = token.text.toString().trim()
        if (current.isNotEmpty() && server.isEmpty() && secret.isEmpty()) {
            disconnect(page)
            return@formPage
        }
        val serverProblem = serverError(server, current)
        val tokenProblem = when {
            secret.isEmpty() && current.isEmpty() -> "Enter the pairing token."
            secret.isEmpty() && app.view?.optString("status") == "Check token" &&
                listen.isChecked == app.companionEnabled -> "Enter a new pairing token."
            secret.any { it.isISOControl() } -> "Remove line breaks and control characters from the pairing token."
            secret.isNotEmpty() && secret.toByteArray().size < 24 -> "The pairing token must be at least 24 characters."
            else -> null
        }
        fun TextView.showProblem(reason: String?) {
            text = reason
            visibility = if (reason == null) View.GONE else View.VISIBLE
        }
        urlError.showProblem(serverProblem)
        tokenError.showProblem(tokenProblem)
        if (serverProblem != null || tokenProblem != null) {
            (if (serverProblem != null) url else token).beginEditing()
            return@formPage
        }
        error.visibility = View.GONE
        if (!page.beginWrite()) return@formPage
        fun finish() {
            app.companionEnabled = listen.isChecked
            page.dismiss()
        }
        // An unchanged server can keep its token without ever reading it back into the UI.
        if (secret.isEmpty()) finish()
        else
            app.send(
                command("connect").put("url", server).put("token", secret),
                failure = { error.rejected(page, it) },
            ) {
                token.text.clear()
                finish()
            }
    }
    token.submitWithKeyboard(form)
    token.imeOptions = token.imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
    form.retainInputs = {
        Bundle().apply {
            putBundle("url", url.inputState())
            putBundle("token", token.inputState())
            putBoolean("listening", listen.isChecked)
        }
    }
    return { latest, allowed ->
        val rejected = latest.getString("status") == "Check token"
        val message = if (rejected) "The server rejected the saved token. Enter the correct token below and tap Save."
            else latest.syncFeedback()
        if (detail.text != message) detail.text = message
        detail.setTextColor(if (rejected) danger else muted)
        token.hint = when {
            rejected -> "Enter a new pairing token"
            current.isNotEmpty() -> "Leave blank to keep the saved token"
            else -> ""
        }
        showAccess(allowed)
    }
}

private class BreakOptions(private val host: Agenda) {
    val choices = host.row()
    private val buttons: Map<Int, TextView> = with(host) {
        listOf(0, 5, 10).associateWith { minutes ->
            button(if (minutes == 0) "Off" else "$minutes min", paper, ink) {
                if (app.view?.optInt("rest") != minutes) {
                    select(minutes)
                    app.send(command("rest").put("minutes", minutes), failure = {
                        select(app.view?.optInt("rest") ?: 0)
                        app.message(it)
                    })
                }
            }.apply {
                pad(3, 8)
                selectPreset(this, false)
                focusPress()
                choices.add(this, 1f, if (minutes == 0) 0 else 6)
            }
        }
    }

    fun select(minutes: Int): Unit = with(host) {
        buttons.forEach { (value, choice) ->
            val chosen = minutes == value
            if (choice.isSelected != chosen) {
                selectPreset(choice, chosen)
            }
        }
    }
}

private fun Agenda.settingRow(name: String, value: TextView, action: () -> Unit) =
    row().apply {
        controlSurface(Color.TRANSPARENT, 12)
        pad(0, 12)
        minimumHeight = dp(56)
        val stacked = resources.configuration.run { fontScale > 1.15f || screenWidthDp < 360 }
        val labels = if (stacked) column() else textRow()
        if (stacked) value.gravity = Gravity.START
        labels.add(label(name, 16), if (stacked) 0f else 1f)
        labels.add(value, gap = if (stacked) 4 else 8)
        add(labels, 1f)
        add(
            ImageView(this@settingRow).apply {
                setImageDrawable(icon(R.drawable.back, muted))
                if (resources.configuration.layoutDirection != View.LAYOUT_DIRECTION_RTL) rotation = 180f
            },
            gap = 6,
        )
        isFocusable = true
        buttonFocus(accent, 12)
        accessibilityDelegate = buttonRole
        setOnClickListener { action() }
    }

internal class SettingsPage(private val agenda: Agenda, state: JSONObject) : PlannerPage(agenda) {
    private val status = agenda.label("", 14, agenda.muted)
    private val syncFeedback = agenda.label("", 14, agenda.muted).apply {
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        setPadding(0, 0, 0, agenda.dp(10))
    }
    private val listeningBlocked = agenda.button("Allow timer notifications for background listening") {
        agenda.timerSettings()
    }
    private var refreshSync: ((JSONObject, Boolean) -> Unit)? = null
    private var timerAllowed: Boolean? = null
    private val mode = agenda.label("", 14, agenda.muted)
    private val reminder = agenda.label("", 14, agenda.muted)
    private var minute = state.getInt("reminder")
    private val goal = agenda.label("", 14, agenda.muted)
    private val focus = agenda.label(agenda.focusDefault.summary, 14, agenda.muted).apply {
        maxWidth = agenda.dp(resources.configuration.screenWidthDp / 2)
        gravity = Gravity.END
    }
    private val breaks = BreakOptions(agenda)
    private val intervals = agenda.settingSwitch("Break every 30 min", state, "intervals")
    private val keepOpen = agenda.settingSwitch("Keep tasks open", state, "keepOpen")
    private val sounds = agenda.settingSwitch(Design.timerSounds, state, "sounds")
    private val quiet = agenda.settingSwitch("Do Not Disturb during focus", state, null)
    private var requestingAccess = false

    fun returned() {
        if (requestingAccess) {
            requestingAccess = false
            if (agenda.app.quiet.allowed) agenda.app.quiet.enable(true)
        }
        agenda.app.view?.let(::refresh)
    }

    fun openSync() = openSync(null)

    private fun openSync(saved: Bundle?) {
        val state = agenda.app.view ?: return
        if (agenda.currentPage !== this || closing) return
        refreshSync = agenda.syncSettings(state, saved) {
            refreshSync = null
            refreshNotifications()
        }
        refreshNotifications()
    }

    fun restoreDetail(saved: Bundle) {
        if (saved.getBoolean("notifications")) agenda.notificationOptions()
        else openSync(saved)
    }

    fun refresh(state: JSONObject) {
        status.text = state.getString("status")
        status.setTextColor(when (status.text) {
            "Live" -> Design.breakSignal(agenda.dark)
            "Check token" -> agenda.danger
            else -> agenda.muted
        })
        val feedback = if (state.getString("url").isEmpty()) "" else state.syncFeedback()
        if (syncFeedback.text != feedback) syncFeedback.text = feedback
        syncFeedback.visibility = if (feedback.isEmpty()) View.GONE else View.VISIBLE
        breaks.select(state.getInt("rest"))
        intervals.isChecked = state.optBoolean("intervals")
        keepOpen.isChecked = state.optBoolean("keepOpen")
        sounds.isChecked = state.optBoolean("sounds")
        minute = state.getInt("reminder")
        goal.text = state.optInt("goal").let { if (it == 0) "Off" else "$it min" }
        intervals.isEnabled = state.optInt("rest") > 0
        intervals.alpha = if (intervals.isEnabled) 1f else .5f
        refreshNotifications(state)
    }

    private fun NotificationManager.remindersBlocked() = !areNotificationsEnabled() ||
        getNotificationChannel("anytime")?.importance == NotificationManager.IMPORTANCE_NONE

    fun refreshNotifications() {
        agenda.app.view?.let(::refreshNotifications)
    }

    private fun refreshNotifications(state: JSONObject) {
        if (Build.VERSION.SDK_INT >= 29) quiet.isChecked = agenda.app.quiet.enabled
        val manager = agenda.getSystemService(NotificationManager::class.java)
        reminder.text = when {
            minute < 0 -> "Off"
            manager.remindersBlocked() -> "Blocked"
            else -> agenda.clockText(LocalTime.ofSecondOfDay(minute * 60L))
        }
        val importance = agenda.timerImportance()
        val allowed = importance > NotificationManager.IMPORTANCE_NONE
        val listening = agenda.app.companionEnabled && state.getString("url").isNotEmpty()
        listeningBlocked.visibility = if (listening && !allowed) View.VISIBLE else View.GONE
        refreshSync?.invoke(state, allowed)
        if (listening && timerAllowed != null && timerAllowed != allowed) agenda.app.reconcile()
        timerAllowed = allowed
        mode.text = when {
            importance == NotificationManager.IMPORTANCE_NONE -> "Off"
            Build.VERSION.SDK_INT >= 36 &&
                importance > NotificationManager.IMPORTANCE_MIN &&
                manager.canPostPromotedNotifications() -> "Live"
            else -> "Standard"
        }
    }

    init {
        refresh(state)
        install(agenda.settingsContent())
    }

    private fun Agenda.settingSwitch(title: String, state: JSONObject, key: String?) =
        Switch(this).apply {
            controlSurface(Color.TRANSPARENT)
            text = title
            typeface = regular
            textSize = 16f
            setTextColor(ink)
            minHeight = dp(Design.mobileTarget)
            switchPadding = dp(12)
            if (key != null) {
                isChecked = state.optBoolean(key)
                setOnClickListener {
                    isEnabled = false
                    app.send(command(key).put("value", isChecked), failure = {
                        isChecked = !isChecked
                        isEnabled = true
                        app.message(it)
                    }) { isEnabled = true }
                }
            }
        }

    private fun Agenda.pickReminder() {
        val start = if (minute >= 0) minute else 540
        fun save(value: Int) {
            app.send(command("reminder").put("minute", value)) {
                val manager = getSystemService(NotificationManager::class.java)
                if (value >= 0 && manager.remindersBlocked() && !isFinishing && !isDestroyed) {
                    if (requestAlerts()) return@send
                    if (!manager.areNotificationsEnabled()) timerSettings()
                    else startActivity(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        .putExtra(Settings.EXTRA_CHANNEL_ID, "anytime"))
                }
            }
        }
        TimePickerDialog(this, { _, h, m -> save(h * 60 + m) },
            start / 60, start % 60, DateFormat.is24HourFormat(this)).apply {
            setTitle("Remind me about tasks without a time")
            setButton(TimePickerDialog.BUTTON_NEUTRAL, "Off") { _, _ -> save(-1) }
            show()
        }
    }

    private fun Agenda.settingsContent(): ViewGroup {
        fun group(content: LinearLayout.() -> Unit) = column().apply {
            background = shape(card, Design.bannerRadius)
            pad(14, 4)
            content()
        }
        return column().apply {
            pad(0, headerInset)
            add(pageHeader("Settings", back = ::dismiss))
            add(PageScroll(this@settingsContent).apply {
                addView(
                    column().apply {
                        pad(Design.mobileGutter, 0)
                        add(group {
                            add(settingRow(Design.syncDevices, status) { openSync() })
                            add(syncFeedback)
                            add(listeningBlocked)
                        })
                        add(group {
                            add(settingRow("Default focus", focus) {
                                pick("Default focus on this device", FocusDefault.entries.map { it.label },
                                    focusDefault.ordinal) { index ->
                                    focusDefault = FocusDefault.entries[index]
                                    focus.text = focusDefault.summary
                                    app.view?.let { app.listener?.invoke(it) }
                                }
                            })
                            divider(.65f)
                            add(label(Design.breakAfter, Design.sectionTitle), gap = 12)
                            add(breaks.choices, gap = 8)
                            add(intervals, gap = 4)
                            divider(.65f)
                            add(keepOpen)
                            add(label("Keep the task unchecked when the timer ends. Focus time still counts.",
                                Design.metadata, muted).apply { setPadding(0, 0, 0, dp(10)) })
                        }, gap = 14)
                        add(group {
                            add(sounds)
                            if (Build.VERSION.SDK_INT >= 29) add(quiet.apply {
                                setOnClickListener {
                                    if (isChecked && !app.quiet.allowed) {
                                        isChecked = false
                                        requestingAccess = true
                                        try {
                                            startActivity(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS))
                                        } catch (_: ActivityNotFoundException) {
                                            requestingAccess = false
                                            app.message("Do Not Disturb access isn’t available on this device.")
                                        }
                                    } else {
                                        app.quiet.enable(isChecked)
                                        isChecked = app.quiet.enabled
                                    }
                                }
                            })
                            divider(.65f)
                            add(settingRow("Timer notifications", mode) {
                                // With notifications blocked, the Live Update options cannot
                                // take effect. Go straight to the disabled app or channel.
                                if (Build.VERSION.SDK_INT < 36 ||
                                    timerImportance() == NotificationManager.IMPORTANCE_NONE
                                ) timerSettings()
                                else notificationOptions()
                            })
                        }, gap = 14)
                        add(group {
                            add(settingRow("Daily focus goal", goal) {
                                val lengths = listOf(0, 25, 30, 60, 90, 120, 180, 240)
                                pick("Daily focus goal", lengths.map { if (it == 0) "Off" else "$it min" },
                                    lengths.indexOf(app.view?.optInt("goal"))) {
                                    app.send(command("goal").put("minutes", lengths[it]))
                                }
                            })
                            divider(.65f)
                            add(settingRow(Design.anytimeReminder, reminder) { pickReminder() })
                        }, gap = 14)
                        if (Updates.enabled(this@settingsContent)) {
                            add(updatePanel(settings = true), gap = 12)
                        }
                    }
                )
            }, gap = 14)
        }
    }
}
