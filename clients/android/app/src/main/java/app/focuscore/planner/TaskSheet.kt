package app.focuscore.planner

import android.app.AlertDialog
import android.app.NotificationManager
import android.app.TimePickerDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.text.InputType
import android.text.format.DateFormat
import android.view.*
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import org.json.JSONObject

fun Agenda.clockText(value: LocalTime): String =
    value.format(
        DateTimeFormatter.ofPattern(if (DateFormat.is24HourFormat(this)) "HH:mm" else "h:mm a")
    )

fun Agenda.taskDetails(task: JSONObject, showDay: Boolean): String {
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
        parts += "${clockText(start)}–${clockText(start.plusMinutes(minutes))}$suffix"
    }
    parts += "$minutes min"
    if (task.getString("repeat") != "none")
        parts += task.getString("repeat").replaceFirstChar(Char::uppercase)
    return parts.joinToString(" · ")
}

private fun Agenda.pick(title: String, options: List<String>, current: Int, select: (Int) -> Unit) {
    AlertDialog.Builder(this)
        .setTitle(title)
        .setSingleChoiceItems(options.toTypedArray(), current) { dialog, index ->
            dialog.dismiss()
            select(index)
        }
        .setNegativeButton("Cancel", null)
        .show()
}

private fun Agenda.option(symbol: Int, action: () -> Unit) =
    button("", paper, ink, action).apply {
        feedback(paper, 14)
        leading(symbol, accent)
        textSize = 14f
        pad(10, 8)
    }

/** A single entry path for quick capture, dated work and routines. */
fun Agenda.taskSheet(
    task: JSONObject?,
    selected: String,
    saved: Bundle?,
    dismissed: () -> Unit,
): () -> Bundle {
    val title =
        field("What needs doing?", saved?.getString("title") ?: task?.getString("title") ?: "")
            .apply {
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                typeface = Typeface.DEFAULT_BOLD
                textSize = 19f
                background = null
                pad(2, 8)
                setSelection(text.length)
                imeOptions = EditorInfo.IME_ACTION_DONE
            }
    var day = saved?.getString("day") ?: task?.getString("day") ?: selected
    var minute = saved?.getInt("minute") ?: task?.optInt("minute", -1) ?: -1
    var duration = saved?.getInt("duration") ?: task?.getInt("minutes") ?: Design.defaultMinutes
    val rules = listOf("none", "daily", "weekdays", "weekly", "monthly", "yearly")
    val options = listOf("Doesn’t repeat", "Daily", "Weekdays", "Weekly", "Monthly", "Yearly")
    var repeat =
        saved?.getInt("repeat")
            ?: rules.indexOf(task?.getString("repeat") ?: "none").coerceAtLeast(0)
    val schedule = row()
    val lengths = row()
    val repetition = row()
    fun refresh() {
        schedule.removeAllViews()
        lengths.removeAllViews()
        repetition.removeAllViews()
        val today = LocalDate.now()
        val dayLabel =
            when (day) {
                "" -> "Inbox"
                today.toString() -> "Today"
                today.plusDays(1).toString() -> "Tomorrow"
                else -> LocalDate.parse(day).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
            }
        schedule.add(
            option(R.drawable.calendar) {
                    val dates = listOf("Today", "Tomorrow", "Choose date…", "Inbox")
                    pick("Schedule", dates, dates.indexOf(dayLabel)) {
                        when (it) {
                            0 -> day = today.toString()
                            1 -> day = today.plusDays(1).toString()
                            2 ->
                                chooseDate(if (day.isEmpty()) today else LocalDate.parse(day)) { d
                                    ->
                                    day = d.toString()
                                    refresh()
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
        val timeLabel =
            if (minute < 0) "Anytime" else clockText(LocalTime.ofSecondOfDay(minute * 60L))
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
        for (length in presets + 0) {
            val active = if (length == 0) duration !in presets else duration == length
            val value = if (length != 0) "${length}m" else if (active) "${duration}m" else "More"
            lengths.add(
                button(value, if (active) forest else paper, if (active) Color.WHITE else ink) {
                        if (length > 0) {
                            duration = length
                            refresh()
                        } else {
                            val minutes =
                                field("Minutes", duration.toString()).apply {
                                    inputType = InputType.TYPE_CLASS_NUMBER
                                    selectAll()
                                }
                            val custom =
                                AlertDialog.Builder(this)
                                    .setTitle(Design.focusDuration)
                                    .setView(
                                        column().apply {
                                            pad(22, 10)
                                            add(minutes)
                                        }
                                    )
                                    .setNegativeButton("Cancel", null)
                                    .setPositiveButton("Set", null)
                                    .show()
                            minutes.requestFocus()
                            custom.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                                val number = minutes.text.toString().toIntOrNull() ?: 0
                                if (number !in 1..1440) minutes.error = Design.durationRange
                                else {
                                    duration = number
                                    refresh()
                                    custom.dismiss()
                                }
                            }
                        }
                    }
                    .apply {
                        isSelected = active
                        textSize = 14f
                        minWidth = 0
                        pad(0, 6)
                        contentDescription =
                            if (length == 0) "Custom duration, $duration minutes"
                            else "$length minutes"
                    },
                1f,
                if (length == presets.first()) 0 else 5,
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
                    gravity = Gravity.CENTER_VERTICAL
                    setCompoundDrawablesWithIntrinsicBounds(
                        icon(R.drawable.repeat, accent),
                        null,
                        icon(R.drawable.chevron, muted),
                        null,
                    )
                    pad(14, 8)
                },
            1f,
        )
    }
    refresh()
    val body =
        column().apply {
            add(title)
            add(schedule, gap = 10)
            add(label(Design.focusDuration, 14, muted, true), gap = 18)
            add(lengths, gap = 10)
            add(repetition, gap = 14)
        }
    fun dirty() =
        title.text.toString() != (task?.getString("title") ?: "") ||
            day != (task?.getString("day") ?: selected) ||
            minute != (task?.optInt("minute", -1) ?: -1) ||
            duration != (task?.getInt("minutes") ?: Design.defaultMinutes) ||
            rules[repeat] != (task?.getString("repeat") ?: "none")
    fun stale() = task != null &&
        app.view?.tasks()?.find { it.getString("id") == task.getString("id") }?.getString("version") !=
            task.getString("version")
    val dialog =
        sheet(if (task == null) "New task" else "Edit task", body, dismissed, ::dirty) { sheet, save ->
            if (title.text.isBlank()) {
                title.error = "Enter a task name"
                title.requestFocus()
                return@sheet
            }
            if (title.text.toString().trim().toByteArray().size > 1024) {
                title.error = Design.shortenTitle
                title.requestFocus()
                return@sheet
            }
            fun submit(copy: Boolean) {
                val item = (if (copy || task == null) JSONObject() else JSONObject(task.toString()))
                    .put("title", title.text.toString().trim())
                    .put("day", day)
                    .put("minute", if (minute < 0) JSONObject.NULL else minute)
                    .put("minutes", duration)
                    .put("repeat", rules[repeat])
                save.isEnabled = false
                app.send(command("save").put("task", item), failure = { save.isEnabled = true }) {
                    sheet.dismiss()
                    if (copy || day != selected && day != task?.getString("day")) showDestination(day)
                }
            }
            if (stale())
                AlertDialog.Builder(this)
                    .setMessage(Design.taskChanged)
                    .setNegativeButton(Design.keepEditing, null)
                    .setPositiveButton(Design.saveCopy) { _, _ -> submit(true) }
                    .show()
            else submit(false)
        }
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
                AlertDialog.Builder(this)
                    .setTitle(if (repeating) Design.deleteSeries else "Delete this task?")
                    .setMessage(message.joinToString("\n\n").ifEmpty { null })
                    .setNegativeButton("Cancel", null)
                    .setPositiveButton("Delete") { _, _ ->
                        taskAction("delete", task) { dialog.dismiss() }
                    }
                    .show()
            },
            gap = 8,
        )
    title.setOnEditorActionListener { _, action, event ->
        if (
            action == EditorInfo.IME_ACTION_DONE ||
                event?.keyCode == KeyEvent.KEYCODE_ENTER && event.action == KeyEvent.ACTION_DOWN
        ) {
            val save = dialog.window?.decorView?.findViewWithTag<View>("save")
            if (save?.isEnabled == true) save.performClick()
            true
        } else false
    }
    if (task == null) {
        title.requestFocus()
        dialog.window?.setSoftInputMode(
            WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
                WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
        )
        title.post {
            if (dialog.isShowing)
                getSystemService(InputMethodManager::class.java).showSoftInput(title, 0)
        }
    }
    return {
        Bundle().apply {
            putString("task", task?.toString())
            putString("title", title.text.toString())
            putString("day", day)
            putInt("minute", minute)
            putInt("duration", duration)
            putInt("repeat", repeat)
        }
    }
}

private fun SettingsPage.timerSettings() {
    val manager = getSystemService(NotificationManager::class.java)
    val general =
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
    val target =
        when {
            !manager.areNotificationsEnabled() -> general
            (manager.getNotificationChannel("timer")?.importance ?: 0) <=
                NotificationManager.IMPORTANCE_MIN ->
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

private fun SettingsPage.notificationOptions() {
    val chip =
        Switch(this).apply {
            text = "Text countdown"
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
    sheet("Timer notifications", options)
}

private fun SettingsPage.syncSettings(state: JSONObject) {
    val url =
        field("Server URL", state.getString("url")).apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            setOnFocusChangeListener { _, focused ->
                hint = if (focused) "https://sync.example.com" else "Server URL"
            }
        }
    val token =
        field("Pairing token").apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        }
    val listen =
        Switch(this).apply {
            text = "Listen for sessions in the background"
            setTextColor(ink)
            textSize = 15f
            isChecked = app.companionEnabled
            minimumHeight = dp(56)
            switchPadding = dp(14)
        }
    val body =
        column().apply {
            add(syncLabel(state, detail = true))
            if (state.getString("url").isNotBlank())
                add(label("Clear the server URL to disconnect.", 14, muted), gap = 6)
            add(url, gap = 12)
            add(token, gap = 8)
            add(listen, gap = 8)
            add(
                label(
                    "Show a timer here when you start focus on another device, even when Camber is closed.",
                    14,
                    muted,
                )
            )
        }
    sheet("Sync devices", body) { dialog, save ->
        save.isEnabled = false
        val failed = { save.isEnabled = true }
        fun finish() {
            app.companionEnabled = listen.isChecked && url.text.isNotBlank()
            dialog.dismiss()
        }
        if (url.text.toString() == state.getString("url") && token.text.isBlank()) finish()
        else
            app.send(
                command("connect")
                    .put("url", url.text.toString().trim())
                    .put("token", token.text.toString()),
                failure = failed,
            ) {
                finish()
            }
    }
}

private fun SettingsPage.breakOptions(initial: Int): LinearLayout {
    val choices = row()
    fun select(minutes: Int) {
        choices.removeAllViews()
        listOf(0, 5, 10).forEach { value ->
            val chosen = minutes == value
            val name = if (value == 0) "Off" else "$value min"
            val choice =
                button(name, if (chosen) forest else paper, if (chosen) Color.WHITE else ink) {
                    if (!chosen) {
                        select(value)
                        app.send(
                            command("rest").put("minutes", value),
                            failure = {
                                select(app.view?.optInt("rest") ?: initial)
                            },
                        )
                    }
                }
            choice.isSelected = chosen
            choice.pad(3, 8)
            choices.add(choice, 1f, if (value == 0) 0 else 6)
        }
    }
    select(initial)
    return choices
}

private fun SettingsPage.syncLabel(state: JSONObject, detail: Boolean = false) =
    label("", 14, muted).apply {
        val key = if (detail) "syncDetail" else "status"
        fun update(value: JSONObject) {
            text = value.getString(key)
        }
        update(state)
        val observe: (JSONObject) -> Unit = ::update
        addOnAttachStateChangeListener(
            object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v: View) {
                    app.syncListener = observe
                    app.view?.let(::update)
                }

                override fun onViewDetachedFromWindow(v: View) {
                    if (app.syncListener === observe) app.syncListener = null
                }
            }
        )
    }

private fun SettingsPage.settingRow(name: String, value: TextView, action: () -> Unit) =
    row().apply {
        feedback(card, 12)
        pad(2, 12)
        minimumHeight = dp(56)
        add(
            textRow().apply {
                add(label(name, 16, ink, true), 1f)
                add(value, gap = 8)
            },
            1f,
        )
        add(
            ImageView(this@settingRow).apply {
                setImageDrawable(icon(R.drawable.back, muted))
                rotation = 180f
            },
            gap = 6,
        )
        isFocusable = true
        setOnClickListener { action() }
    }

class SettingsPage : Surfaces() {
    private val status by lazy { label("", 14, muted) }
    private val mode by lazy { label("", 14, muted) }
    private var loaded = false
    private val observe: (JSONObject) -> Unit = { state ->
        status.text = state.getString("status")
        if (!loaded) buildPage(state)
    }

    override fun onCreate(saved: Bundle?) {
        if (dark) setTheme(android.R.style.Theme_Material_NoActionBar)
        super.onCreate(saved)
        window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(paper))
    }

    override fun onStart() {
        super.onStart()
        app.listener = observe
        app.view?.let(observe)
        app.reconcile()
    }

    override fun onStop() {
        if (app.listener === observe) app.listener = null
        app.reconcile()
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        mode.text = notificationStatus()
        app.live?.refresh()
    }

    private fun notificationStatus(): String {
        val manager = getSystemService(NotificationManager::class.java)
        val importance = manager.getNotificationChannel("timer")?.importance ?: 0
        return when {
            !manager.areNotificationsEnabled() || importance == 0 -> "Off"
            Build.VERSION.SDK_INT >= 36 &&
                importance > NotificationManager.IMPORTANCE_MIN &&
                manager.canPostPromotedNotifications() -> "Live"
            else -> "Standard"
        }
    }

    private fun buildPage(state: JSONObject) {
        loaded = true
        val page =
            column().apply {
                setBackgroundColor(paper)
                // On non-edge-to-edge windows the decor may consume all insets.
                pad(Design.mobileGutter, 12)
                setOnApplyWindowInsetsListener { v, i ->
                    val gutter = maxOf(dp(Design.mobileGutter), (v.width - dp(580)) / 2)
                    @Suppress("DEPRECATION")
                    v.setPadding(
                        gutter + i.systemWindowInsetLeft,
                        i.systemWindowInsetTop + dp(8),
                        gutter + i.systemWindowInsetRight,
                        i.systemWindowInsetBottom + dp(16),
                    )
                    i
                }
                add(
                    button(Design.backToPlan, paper, muted) { finish() }
                        .apply {
                            leading(R.drawable.back, muted)
                            gravity = Gravity.CENTER_VERTICAL
                            pad(0, 6)
                        }
                )
                add(label("Settings", Design.pageTitle, ink, true), gap = 14)
                add(
                    column().apply {
                        background = shape(card, Design.cardRadius)
                        pad(16, 14)
                        add(label("Break after focus", 16, ink, true))
                        add(breakOptions(state.getInt("rest")), gap = 12)
                        add(
                            settingRow("Timer notifications", mode) {
                                if (Build.VERSION.SDK_INT < 36) timerSettings()
                                else notificationOptions()
                            },
                            gap = 8,
                        )
                    },
                    gap = 22,
                )
                add(
                    column().apply {
                        background = shape(card, Design.cardRadius)
                        pad(16, 4)
                        add(settingRow("Sync devices", status) { syncSettings(app.view ?: state) })
                    },
                    gap = 14,
                )
                if (Updates.enabled(this@SettingsPage))
                    add(
                        column().apply {
                            background = shape(card, Design.cardRadius)
                            pad(16, 12)
                            add(updatePanel(settings = true))
                        },
                        gap = 14,
                    )
            }
        setContentView(
            ScrollView(this).apply {
                isFillViewport = true
                addView(page)
            }
        )
        // PhoneWindow creates its decor while installing the content view.
        if (Build.VERSION.SDK_INT >= 30) {
            val light =
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            window.insetsController?.setSystemBarsAppearance(if (dark) 0 else light, light)
        }
    }
}
