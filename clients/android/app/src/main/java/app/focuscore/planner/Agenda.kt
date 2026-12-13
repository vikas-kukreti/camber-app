package app.focuscore.planner

import android.app.*
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.*
import android.text.InputType
import android.view.*
import android.widget.*
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import org.json.JSONObject

class Agenda : Activity() {
    private val app
        get() = application as DayApp

    private val dark by lazy {
        resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
    }

    private fun shade(light: String, night: String) = Color.parseColor(if (dark) night else light)

    private val ink by lazy { shade("#162F29", "#F3F5ED") }
    private val muted by lazy { shade("#586D65", "#ABBFB6") }
    private val paper by lazy { if (dark) Color.parseColor("#101614") else getColor(R.color.paper) }
    private val card by lazy { shade("#FFFFFF", "#1D2824") }
    private val mint by lazy { shade("#DDEEE5", "#244439") }
    private val accent by lazy { if (dark) lime else forest }
    private val forest by lazy { getColor(R.color.primary) }
    private val lime by lazy { getColor(R.color.highlight) }
    private var page = "Today"
    private var date = LocalDate.now()
    private var immersive = false
    private var lastSession: JSONObject? = null
    private var scroll: ScrollView? = null

    private fun dp(n: Int) = (resources.displayMetrics.density * n).toInt()

    private fun column() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }

    private fun row() = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }

    private fun View.pad(x: Int, y: Int = x) = setPadding(dp(x), dp(y), dp(x), dp(y))

    private fun View.round(fill: Int, radius: Int = 18) {
        background =
            GradientDrawable().apply {
                setColor(fill)
                cornerRadius = dp(radius).toFloat()
            }
    }

    private fun LinearLayout.add(v: View, weight: Float = 0f, gap: Int = 0) {
        val w = if (orientation == LinearLayout.VERTICAL) -1 else if (weight > 0f) 0 else -2
        addView(v, LinearLayout.LayoutParams(w, -2, weight).apply { topMargin = dp(gap) })
    }

    private fun label(value: String, size: Int = 15, color: Int = ink, bold: Boolean = false) =
        TextView(this).apply {
            text = value
            textSize = size.toFloat()
            setTextColor(color)
            if (bold) typeface = Typeface.DEFAULT_BOLD
        }

    private fun button(value: String, bg: Int = mint, fg: Int = accent, action: () -> Unit) =
        label(value, 15, fg, true).apply {
            gravity = Gravity.CENTER
            minHeight = dp(48)
            minWidth = dp(48)
            pad(12, 8)
            round(bg, 24)
            isFocusable = true
            setOnClickListener { action() }
        }

    private fun selectedDay() =
        when (page) {
            "Inbox" -> ""
            "Today" -> LocalDate.now().toString()
            else -> date.toString()
        }

    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        setContentView(View(this).apply { setBackgroundColor(paper) })
        if (
            Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != 0
        ) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
        if (Build.VERSION.SDK_INT >= 30)
            window.insetsController?.setSystemBarsAppearance(
                if (dark) 0 else WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
            )
        if (Build.VERSION.SDK_INT >= 33)
            onBackInvokedDispatcher.registerOnBackInvokedCallback(0) { back() }
    }

    private fun back() {
        if (immersive) {
            immersive = false
            draw()
        } else moveTaskToBack(true)
    }

    @Deprecated("Legacy system callback") override fun onBackPressed() = back()

    override fun onStart() {
        super.onStart()
        app.listener = { draw() }
        app.reconcile()
        draw()
    }

    override fun onStop() {
        app.listener = null
        app.reconcile()
        super.onStop()
    }

    private fun draw() {
        val state = app.view ?: return
        val s = state.optJSONObject("session")
        val old = lastSession
        val changed = old?.getString("id") != s?.getString("id")
        lastSession = s
        if (s == null) immersive = false
        val root =
            column().apply {
                setBackgroundColor(if (immersive) forest else paper)
                setOnApplyWindowInsetsListener { v, i ->
                    @Suppress("DEPRECATION")
                    v.setPadding(
                        dp(18),
                        i.systemWindowInsetTop + dp(12),
                        dp(18),
                        i.systemWindowInsetBottom + dp(12),
                    )
                    i
                }
            }
        if (immersive && s != null) {
            root.gravity = Gravity.CENTER
            root.add(timer(state, s, true))
            root.add(
                button("Back to plan", forest, Color.WHITE) {
                    immersive = false
                    draw()
                },
                gap = 16,
            )
        } else {
            root.add(
                row().apply {
                    add(label(page, 32, ink, true), 1f)
                    add(
                        button(state.getString("status"), paper, accent) { settings(state) }
                            .apply { contentDescription = "Settings · $text" }
                    )
                }
            )
            val day = selectedDay()
            val tasks =
                state.tasks().filter {
                    val d = it.getString("day")
                    d == day ||
                        (page == "Today" && d.isNotEmpty() && d < day && !it.getBoolean("done"))
                }
            val open = tasks.filterNot { it.getBoolean("done") }
            if (page == "Plan")
                root.add(
                    row().apply {
                        add(
                            button("‹") {
                                date = date.minusDays(1)
                                draw()
                            }
                        )
                        add(
                            button(date.format(DateTimeFormatter.ofPattern("EEE, MMM d")), paper) {
                                chooseDate(date) {
                                    date = it
                                    draw()
                                }
                            },
                            1f,
                        )
                        add(
                            button("›") {
                                date = date.plusDays(1)
                                draw()
                            }
                        )
                    }
                )
            else {
                val prefix =
                    if (page == "Today")
                        LocalDate.now().format(DateTimeFormatter.ofPattern("EEEE, MMM d"))
                    else "Unscheduled"
                root.add(
                    label(
                        "$prefix   ·   ${open.sumOf { it.getInt("minutes") }} min planned",
                        14,
                        muted,
                    )
                )
            }
            if (s != null) root.add(timer(state, s, false), gap = 14)
            val pos = scroll?.scrollY ?: 0
            val list = column()
            if (tasks.isEmpty()) {
                list.add(
                    label(
                        if (page == "Today") "Your day is clear." else "Nothing here yet.",
                        23,
                        ink,
                        true,
                    ),
                    gap = 60,
                )
                list.add(
                    label("Add a task with a time slot, or keep it flexible.", 16, muted),
                    gap = 8,
                )
            }
            var section = ""
            for (t in tasks) {
                val heading =
                    when {
                        t.getBoolean("done") -> "Completed"
                        t.getString("day") < day -> "Overdue"
                        page == "Inbox" -> "Unscheduled"
                        t.isNull("minute") -> "Anytime"
                        else -> "Schedule"
                    }
                if (heading != section) {
                    section = heading
                    list.add(label(section, 14, muted, true), gap = 20)
                }
                list.add(taskRow(t, s), gap = 7)
            }
            val viewport =
                ScrollView(this).apply {
                    addView(list)
                    isVerticalScrollBarEnabled = false
                }
            scroll = viewport
            root.addView(viewport, LinearLayout.LayoutParams(-1, 0, 1f))
            viewport.post { viewport.scrollTo(0, pos) }
            root.add(button("+   Add task", forest, Color.WHITE) { editor(null) }, gap = 12)
            root.add(
                row().apply {
                    for (p in listOf("Today", "Plan", "Inbox")) add(
                        button(
                            p,
                            if (p == page) mint else paper,
                            if (p == page) accent else muted,
                        ) {
                            page = p
                            scroll = null
                            draw()
                        },
                        1f,
                    )
                },
                gap = 10,
            )
        }
        setContentView(root)
        if (changed) {
            root.alpha = 0.4f
            root.translationY = dp(12).toFloat()
            root.animate().alpha(1f).translationY(0f).setDuration(280).start()
        }
    }

    private fun timer(state: JSONObject, s: JSONObject, large: Boolean) =
        column().apply {
            round(forest, 24)
            pad(18)
            setOnClickListener {
                immersive = !large
                draw()
            }
            val running = s.isNull("pause")
            add(label(s.phase(), 14, lime, true))
            add(
                label(s.getString("title"), if (large) 28 else 18, Color.WHITE, true).apply {
                    maxLines = 2
                },
                gap = 4,
            )
            val ms = state.remaining(s)
            val clock =
                Chronometer(this@Agenda).apply {
                    isCountDown = true
                    textSize = if (large) 60f else 32f
                    setTextColor(Color.WHITE)
                    base = SystemClock.elapsedRealtime() + ms
                    if (running) start()
                    else text = "%02d:%02d".format((ms + 999) / 60000, ((ms + 999) / 1000) % 60)
                }
            add(clock, gap = 6)
            fun act(op: String) = app.send(command(op).put("target", s.getString("id")))
            add(
                row().apply {
                    add(
                        button(if (running) "Pause" else "Resume", lime, forest) {
                            act(if (running) "pause" else "resume")
                        },
                        1f,
                    )
                    add(
                        button(
                            if (s.getBoolean("resting")) "Skip" else "Stop",
                            forest,
                            Color.WHITE,
                        ) {
                            act("stop")
                        },
                        1f,
                    )
                },
                gap = 8,
            )
        }

    private fun taskRow(t: JSONObject, s: JSONObject?) =
        row().apply {
            round(card)
            pad(6, 8)
            val done = t.getBoolean("done")
            val title = t.getString("title")
            add(
                CheckBox(this@Agenda).apply {
                    isChecked = done
                    contentDescription = "Complete $title"
                    minWidth = dp(46)
                    minHeight = dp(48)
                    buttonTintList = android.content.res.ColorStateList.valueOf(accent)
                    setOnClickListener { taskAction("done", t) }
                }
            )
            add(
                column().apply {
                    setOnClickListener { editor(t) }
                    add(label(title, 17, if (done) muted else ink, true))
                    val info = mutableListOf<String>()
                    if (t.getString("day") < selectedDay()) info += t.getString("day")
                    val minutes = t.getInt("minutes")
                    if (!t.isNull("minute")) {
                        val start = LocalTime.ofSecondOfDay(t.getLong("minute") * 60)
                        info += "$start–${start.plusMinutes(minutes.toLong())}"
                    }
                    info += "${minutes}m"
                    if (t.getString("repeat") != "none") info += t.getString("repeat")
                    add(label(info.joinToString("  ·  "), 13, muted), gap = 3)
                },
                1f,
            )
            if (!done && s == null)
                add(
                    button("▶") { taskAction("start", t) }
                        .apply { contentDescription = "Start $title" }
                )
        }

    private fun taskAction(op: String, t: JSONObject) =
        app.send(
            command(op).put("target", t.getString("id")).put("version", t.getString("version"))
        )

    private fun chooseDate(d: LocalDate, change: (LocalDate) -> Unit) =
        DatePickerDialog(
                this,
                { _, y, m, n -> change(LocalDate.of(y, m + 1, n)) },
                d.year,
                d.monthValue - 1,
                d.dayOfMonth,
            )
            .show()

    private fun field(h: String, value: String = "") =
        EditText(this).apply {
            hint = h
            setText(value)
            setSingleLine()
        }

    private fun choices(options: List<String>, index: Int) =
        Spinner(this).apply {
            adapter =
                ArrayAdapter(this@Agenda, android.R.layout.simple_spinner_dropdown_item, options)
            setSelection(index.coerceAtLeast(0))
            minimumHeight = dp(48)
        }

    private fun dialog(
        title: String,
        body: LinearLayout,
        action: String,
        save: (AlertDialog) -> Unit,
    ): AlertDialog {
        body.pad(22, 12)
        val d =
            AlertDialog.Builder(this)
                .setTitle(title)
                .setView(ScrollView(this).apply { addView(body) })
                .setNegativeButton("Cancel", null)
                .setPositiveButton(action, null)
                .show()
        d.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener { save(d) }
        return d
    }

    private fun editor(t: JSONObject?) {
        val title = field("What needs doing?", t?.getString("title") ?: "")
        var day = t?.getString("day") ?: selectedDay()
        var minute = t?.takeUnless { it.isNull("minute") }?.getInt("minute")
        val duration =
            field("Minutes", (t?.getInt("minutes") ?: 25).toString()).apply {
                inputType = InputType.TYPE_CLASS_NUMBER
            }
        val rules = listOf("none", "daily", "weekdays", "weekly", "monthly", "yearly")
        val repeat = choices(rules, rules.indexOf(t?.optString("repeat") ?: "none"))
        val schedule = row()
        val slot = row()
        fun refresh() {
            schedule.removeAllViews()
            slot.removeAllViews()
            schedule.add(
                button(day.ifEmpty { "Choose day" }) {
                    chooseDate(if (day.isBlank()) LocalDate.now() else LocalDate.parse(day)) {
                        day = it.toString()
                        refresh()
                    }
                },
                1f,
            )
            schedule.add(
                button("Inbox", card) {
                    day = ""
                    minute = null
                    repeat.setSelection(0)
                    refresh()
                }
            )
            slot.add(
                button(
                    minute?.let { "Start  ${LocalTime.ofSecondOfDay(it*60L)}" } ?: "Choose time"
                ) {
                    val m = minute ?: 540
                    TimePickerDialog(
                            this,
                            { _, h, n ->
                                minute = h * 60 + n
                                if (day == "") day = LocalDate.now().toString()
                                refresh()
                            },
                            m / 60,
                            m % 60,
                            true,
                        )
                        .show()
                },
                1f,
            )
            slot.add(
                button("Anytime", card) {
                    minute = null
                    refresh()
                }
            )
        }
        refresh()
        val body =
            column().apply {
                add(title)
                add(schedule, gap = 12)
                add(slot, gap = 8)
                add(
                    row().apply {
                        add(label("Focus minutes", 15, Color.DKGRAY), 1f)
                        add(duration, 1f)
                    },
                    gap = 12,
                )
                add(
                    row().apply {
                        add(label("Repeat", 15, Color.DKGRAY), 1f)
                        add(repeat, 1f)
                    }
                )
            }
        val form =
            dialog(if (t == null) "New task" else "Edit task", body, "Save") { d ->
                val item =
                    JSONObject(t?.toString() ?: "{}")
                        .put("title", title.text.toString())
                        .put("day", day)
                        .put("minute", minute ?: JSONObject.NULL)
                        .put("minutes", duration.text.toString().toIntOrNull() ?: 0)
                        .put("repeat", rules[repeat.selectedItemPosition])
                app.send(command("save").put("task", item)) { d.dismiss() }
            }
        if (t != null)
            body.add(
                button("Delete task", card, Color.rgb(170, 58, 50)) {
                    AlertDialog.Builder(this)
                        .setMessage("Delete this task?")
                        .setNegativeButton("Cancel", null)
                        .setPositiveButton("Delete") { _, _ ->
                            taskAction("delete", t)
                            form.dismiss()
                        }
                        .show()
                },
                gap = 8,
            )
    }

    private fun settings(state: JSONObject) {
        val rests = listOf(0, 5, 10)
        val rest =
            choices(
                listOf("No break", "5 minutes", "10 minutes"),
                rests.indexOf(state.getInt("rest")),
            )
        val url = field("Server URL", state.getString("url"))
        val token =
            field("Pairing token").apply {
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            }
        val listen =
            CheckBox(this).apply {
                text = "Listen for sessions in the background"
                isChecked = app.companionEnabled
            }
        val body =
            column().apply {
                add(label("After focus", 15, Color.DKGRAY, true))
                add(rest)
                add(label("Sync devices", 15, Color.DKGRAY, true), gap = 12)
                add(url)
                add(token)
                add(listen)
            }
        dialog("Settings", body, "Save") { d ->
            fun finishSettings() {
                app.companionEnabled = listen.isChecked
                app.send(command("rest").put("minutes", rests[rest.selectedItemPosition])) {
                    d.dismiss()
                }
            }
            if (url.text.toString() == state.getString("url") && token.text.isBlank())
                finishSettings()
            else
                app.send(
                    command("connect")
                        .put("url", url.text.toString())
                        .put("token", token.text.toString())
                ) {
                    finishSettings()
                }
        }
    }
}
