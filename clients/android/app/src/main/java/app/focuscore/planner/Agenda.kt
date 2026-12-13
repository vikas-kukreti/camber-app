package app.focuscore.planner

import android.animation.ValueAnimator
import android.app.*
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.*
import android.text.Editable
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.view.*
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.temporal.WeekFields
import java.util.Locale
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
    private var folded = false
    private var minutes = 25
    private var submitting = false
    private val input by lazy { field("Quick add a task…") }
    private val headingArea by lazy { column() }
    private val update by lazy {
        button("Install update") { Updates.install(this) }.apply { visibility = View.GONE }
    }
    private val root by lazy { planner() }
    private val scene by lazy { FrameLayout(this) }
    private val list by lazy { column() }
    private val tabs by lazy { row() }
    private val scroll by lazy { ScrollView(this) }
    private val rowCache = mutableMapOf<String, View>()
    private var lastPage = ""
    private var lastDay = ""
    private var fullScreen = false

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

    private fun View.feedback(fill: Int, radius: Int) {
        round(fill, radius)
        background =
            RippleDrawable(
                ColorStateList.valueOf(if (dark || fill == forest) 0x30ffffff else 0x200c4a40),
                background,
                background.constantState?.newDrawable()?.mutate()?.apply { setTint(Color.WHITE) },
            )
    }

    private fun View.arrive() {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        alpha = 0.55f
        translationY = dp(6).toFloat()
        animate().alpha(1f).translationY(0f).setDuration(185).start()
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
            feedback(bg, 24)
            isFocusable = true
            setOnClickListener { action() }
        }

    private fun icon(id: Int, color: Int) = getDrawable(id)!!.mutate().apply { setTint(color) }

    private fun iconButton(id: Int, description: String, bg: Int, fg: Int, action: () -> Unit) =
        button("", bg, fg, action).apply {
            setCompoundDrawablesWithIntrinsicBounds(icon(id, fg), null, null, null)
            pad(if (id == R.drawable.submit) 12 else 13, 0)
            contentDescription = description
        }

    private fun selectedDay() =
        when (page) {
            "Inbox" -> ""
            "Today" -> LocalDate.now().toString()
            else -> date.toString()
        }

    override fun onCreate(saved: Bundle?) {
        if (dark) setTheme(android.R.style.Theme_Material_NoActionBar)
        super.onCreate(saved)
        page = saved?.getString("page") ?: page
        date = saved?.getString("date")?.let(LocalDate::parse) ?: date
        minutes = saved?.getInt("length", 25) ?: 25
        immersive = saved?.getBoolean("immersive") ?: false
        input.setText(saved?.getString("draft").orEmpty())
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        setContentView(root)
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

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        out.putString("page", page)
        out.putString("date", date.toString())
        out.putString("draft", input.text.toString())
        out.putInt("length", minutes)
        out.putBoolean("immersive", immersive)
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
        Updates.check(this, ready = ::showUpdate)
    }

    private fun showUpdate(version: String?) {
        update.visibility = if (version == null) View.GONE else View.VISIBLE
        update.text = "Install update · $version"
    }

    override fun onStop() {
        app.listener = null
        app.reconcile()
        super.onStop()
    }

    private fun planner() =
        column().apply {
            pad(16, 6)
            setBackgroundColor(paper)
            isFocusableInTouchMode = true
            requestFocus()
            setOnApplyWindowInsetsListener { v, i ->
                val gutter = maxOf(dp(16), (v.width - dp(680)) / 2)
                @Suppress("DEPRECATION")
                v.setPadding(
                    gutter + i.systemWindowInsetLeft,
                    i.systemWindowInsetTop + dp(6),
                    gutter + i.systemWindowInsetRight,
                    i.systemWindowInsetBottom + dp(6),
                )
                i
            }
            scroll.isVerticalScrollBarEnabled = false
            scroll.addView(
                column().apply {
                    pad(0, 12)
                    add(headingArea)
                    add(update, gap = 10)
                    add(
                        column().apply {
                            round(card, 22)
                            clipToOutline = true
                            elevation = dp(2).toFloat()
                            add(scene)
                            add(quickEntry())
                        },
                        gap = 16,
                    )
                    add(list)
                }
            )
            addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
            add(tabs, gap = 5)
        }

    private fun quickEntry() =
        row().apply {
            pad(8, 6)
            val submit =
                iconButton(R.drawable.submit, "Save task", forest, Color.WHITE) {
                    val title = input.text.toString().trim()
                    if (title.isEmpty() || submitting) return@iconButton
                    submitting = true
                    val task =
                        JSONObject()
                            .put("title", title)
                            .put("day", selectedDay())
                            .put("minutes", minutes)
                            .put("repeat", "none")
                    app.send(command("save").put("task", task), failure = { submitting = false }) {
                        submitting = false
                        if (input.text.toString().trim() == title) input.text.clear()
                    }
                }
            input.apply {
                background = null
                setTextColor(ink)
                setHintTextColor(muted)
                pad(10, 0)
                textSize = 16f
                minHeight = dp(48)
                imeOptions = EditorInfo.IME_ACTION_DONE
                setOnEditorActionListener { _, action, event ->
                    if (
                        action == EditorInfo.IME_ACTION_DONE ||
                            (event?.keyCode == KeyEvent.KEYCODE_ENTER &&
                                event.action == KeyEvent.ACTION_DOWN)
                    )
                        submit.performClick()
                    else false
                }
                fun update() {
                    submit.isEnabled = text.isNotBlank()
                    submit.alpha = if (submit.isEnabled) 1f else .36f
                }
                addTextChangedListener(
                    object : TextWatcher {
                        override fun afterTextChanged(s: Editable?) = update()

                        override fun beforeTextChanged(
                            s: CharSequence?,
                            start: Int,
                            count: Int,
                            after: Int,
                        ) {}

                        override fun onTextChanged(
                            s: CharSequence?,
                            start: Int,
                            before: Int,
                            count: Int,
                        ) {}
                    }
                )
                update()
            }
            add(input, 1f)
            val length = button("${minutes}m ⌄", card) {}
            length.contentDescription = "Focus length, $minutes minutes"
            length.setOnClickListener {
                PopupMenu(this@Agenda, length).apply {
                    for (n in listOf(5, 10, 15, 25, 30, 45, 60, 90)) menu.add(0, n, n, "$n min")
                    setOnMenuItemClickListener {
                        minutes = it.itemId
                        length.text = "${minutes}m ⌄"
                        length.contentDescription = "Focus length, $minutes minutes"
                        true
                    }
                    show()
                }
            }
            add(length)
            add(submit)
        }

    private fun select(value: LocalDate) {
        date = value
        page = if (value == LocalDate.now()) "Today" else "Plan"
        draw()
    }

    private fun navigation() {
        tabs.removeAllViews()
        for ((name, symbol) in
            listOf(
                "Today" to R.drawable.sun,
                "Plan" to R.drawable.calendar,
                "Inbox" to R.drawable.inbox,
            )) {
            val active = page == name
            val tint = if (active) accent else muted
            val tab =
                button(name, if (active) mint else paper, tint) {
                        if (name == "Plan" && page != name) date = LocalDate.now()
                        page = name
                        draw()
                        scroll.smoothScrollTo(0, 0)
                    }
                    .apply {
                        isSelected = active
                        setCompoundDrawablesWithIntrinsicBounds(
                            null,
                            icon(symbol, tint),
                            null,
                            null,
                        )
                        compoundDrawablePadding = dp(3)
                        textSize = 13f
                        pad(2, 7)
                    }
            tabs.add(tab, 1f)
            if (active) tab.arrive()
        }
    }

    private fun week(value: LocalDate, tasks: List<JSONObject>) =
        row().apply {
            val start = value.with(WeekFields.of(Locale.getDefault()).dayOfWeek(), 1L)
            val upcoming =
                tasks.filterNot { it.getBoolean("done") }.mapTo(hashSetOf()) { it.getString("day") }
            val short = DateTimeFormatter.ofPattern("EEE")
            for (n in 0L..6L) {
                val d = start.plusDays(n)
                val selected = d == value
                val tint = if (selected) Color.WHITE else ink
                add(
                    column().apply {
                        feedback(if (selected) forest else paper, 15)
                        pad(0, 6)
                        contentDescription = d.format(DateTimeFormatter.ofPattern("EEEE, MMMM d"))
                        isSelected = selected
                        isFocusable = true
                        setOnClickListener { select(d) }
                        add(
                            label(d.format(short), 12, if (selected) Color.WHITE else muted).apply {
                                gravity = Gravity.CENTER
                                maxLines = 1
                            }
                        )
                        add(
                            label("${d.dayOfMonth}", 17, tint, true).apply {
                                gravity = Gravity.CENTER
                            },
                            gap = 2,
                        )
                        addView(
                            View(this@Agenda).apply {
                                round(if (selected) lime else accent)
                                visibility =
                                    if (d.toString() in upcoming) View.VISIBLE else View.INVISIBLE
                            },
                            LinearLayout.LayoutParams(dp(4), dp(4)).apply {
                                gravity = Gravity.CENTER_HORIZONTAL
                                topMargin = dp(4)
                            },
                        )
                    },
                    1f,
                )
            }
        }

    private fun draw() {
        val state = app.view ?: return
        val s = state.optJSONObject("session")
        val changed = lastSession?.getString("id") != s?.getString("id")
        lastSession = s
        if (s == null) immersive = false
        val switching = immersive != fullScreen
        fullScreen = immersive
        if (switching) {
            input.clearFocus()
            getSystemService(InputMethodManager::class.java)
                .hideSoftInputFromWindow(input.windowToken, 0)
            root.setBackgroundColor(if (immersive) forest else paper)
            scroll.visibility = if (immersive) View.GONE else View.VISIBLE
            tabs.visibility = scroll.visibility
            if (Build.VERSION.SDK_INT >= 30)
                window.insetsController?.setSystemBarsAppearance(
                    if (dark || immersive) 0
                    else WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
                    WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
                )
        }
        if (root.childCount > 2) root.removeViewAt(2)
        scene.removeAllViews()
        if (immersive && s != null) {
            val focus =
                ScrollView(this).apply {
                    isFillViewport = true
                    addView(
                        column().apply {
                            gravity = Gravity.CENTER
                            add(timer(state, s, true))
                            add(
                                button("Back to plan", forest, Color.WHITE) {
                                    immersive = false
                                    draw()
                                },
                                gap = 16,
                            )
                        }
                    )
                }
            root.addView(focus, LinearLayout.LayoutParams(-1, -1))
            if (switching || changed) focus.arrive()
            return
        }
        val day = selectedDay()
        val value = if (page == "Today") LocalDate.now() else date
        val all = state.tasks()
        val tasks = all.filter {
            val d = it.getString("day")
            d == day || (page == "Today" && d.isNotEmpty() && d < day && !it.getBoolean("done"))
        }
        val open = tasks.filterNot { it.getBoolean("done") }
        val moved = lastPage != page || lastDay != day
        if (lastPage != page) navigation()
        lastPage = page
        lastDay = day
        headingArea.removeAllViews()
        headingArea.add(
            row().apply {
                add(
                    column().apply {
                        add(label(page, 32, ink, true))
                        val subtitle =
                            if (day.isEmpty()) "Tasks without a date"
                            else value.format(DateTimeFormatter.ofPattern("EEEE, MMMM d"))
                        add(label(subtitle, 14, muted))
                    },
                    1f,
                )
                add(
                    iconButton(
                        R.drawable.settings,
                        "Settings · ${state.getString("status")}",
                        paper,
                        accent,
                    ) {
                        settings(state)
                    }
                )
                add(
                    button("+", forest, Color.WHITE) { editor(null) }
                        .apply {
                            textSize = 24f
                            contentDescription = "Add task"
                        }
                )
            }
        )
        if (page == "Plan")
            headingArea.add(
                row().apply {
                    add(
                        button("‹") { select(date.minusWeeks(1)) }
                            .apply { contentDescription = "Previous week" }
                    )
                    add(button("Jump to date", paper) { chooseDate(date, ::select) }, 1f)
                    add(
                        button("›") { select(date.plusWeeks(1)) }
                            .apply { contentDescription = "Next week" }
                    )
                },
                gap = 10,
            )
        if (day.isNotEmpty()) headingArea.add(week(value, all), gap = 12)
        val banner = Horizon(this)
        if (s != null) banner.addView(timer(state, s, false))
        else banner.addView(overview(open.firstOrNull(), tasks.isNotEmpty()))
        scene.addView(banner)
        if (changed || switching || moved) {
            scene.arrive()
            if (!input.hasFocus()) scroll.scrollTo(0, 0)
        }
        list.removeAllViews()
        if (tasks.isEmpty()) {
            list.add(label("Quick actions", 14, muted, true), gap = 22)
            for ((title, id) in
                listOf(
                    "Schedule a task" to R.drawable.calendar,
                    "Create a routine" to R.drawable.repeat,
                )) {
                list.add(
                    button(title, paper) {
                            editor(null, routine = id == R.drawable.repeat, scheduled = true)
                        }
                        .apply {
                            gravity = Gravity.CENTER_VERTICAL
                            setCompoundDrawablesWithIntrinsicBounds(
                                icon(id, accent),
                                null,
                                null,
                                null,
                            )
                            compoundDrawablePadding = dp(14)
                        },
                    gap = 6,
                )
            }
        } else {
            list.add(
                row().apply {
                    add(
                        label("${tasks.size - open.size} of ${tasks.size} done", 14, muted, true),
                        1f,
                    )
                    add(label("${open.sumOf { it.getInt("minutes") }} min left", 14, muted))
                },
                gap = 16,
            )
            list.add(
                ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
                    max = tasks.size
                    progressTintList = ColorStateList.valueOf(accent)
                    progress = tasks.size - open.size
                }
            )
        }
        var section = ""
        val keys = hashSetOf<String>()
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
                if (section == "Completed") {
                    list.add(
                        button(if (folded) "Completed   ›" else "Completed   ⌄", paper, muted) {
                                folded = !folded
                                draw()
                            }
                            .apply {
                                gravity = Gravity.CENTER_VERTICAL
                                pad(0)
                            },
                        gap = 8,
                    )
                } else list.add(label(section, 15, muted, true), gap = 14)
            }
            if (heading == "Completed" && folded) continue
            val key = "${t.getString("version")}:$heading:${s?.getString("task")}"
            keys.add(key)
            val row =
                rowCache.getOrPut(key) {
                    taskRow(t, s).also { if (!moved && !changed && !switching) it.arrive() }
                }
            list.add(row, gap = 7)
        }
        rowCache.keys.retainAll(keys)
    }

    private fun overview(next: JSONObject?, complete: Boolean) =
        column().apply {
            minimumHeight = dp(154)
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(20), dp(18), dp(80), dp(18))
            if (next != null) {
                add(
                    label(
                        if (selectedDay() > LocalDate.now().toString()) "Planned" else "Up next",
                        14,
                        lime,
                        true,
                    )
                )
                add(
                    label(next.getString("title"), 22, Color.WHITE, true).apply {
                        maxLines = 2
                        ellipsize = TextUtils.TruncateAt.END
                    },
                    gap = 5,
                )
                add(
                    row().apply {
                        add(
                            button("Start · ${next.getInt("minutes")} min", lime, forest) {
                                    taskAction("start", next)
                                }
                                .apply {
                                    setCompoundDrawablesWithIntrinsicBounds(
                                        icon(R.drawable.play, forest),
                                        null,
                                        null,
                                        null,
                                    )
                                    compoundDrawablePadding = dp(5)
                                }
                        )
                    },
                    gap = 12,
                )
            } else {
                val inbox = page == "Inbox"
                addView(
                    ImageView(this@Agenda).apply {
                        setImageDrawable(
                            icon(if (inbox) R.drawable.inbox else R.drawable.sun, lime)
                        )
                    },
                    LinearLayout.LayoutParams(dp(24), dp(24)),
                )
                add(
                    label(
                        if (complete) "All caught up"
                        else if (inbox) "Inbox clear" else "Your day is open",
                        22,
                        Color.WHITE,
                        true,
                    ),
                    gap = 8,
                )
                add(
                    label(
                        if (complete) "All tasks complete."
                        else if (inbox) "Capture a task now. Plan it later."
                        else "Add a task below to get started.",
                        15,
                        Color.WHITE,
                    ),
                    gap = 5,
                )
            }
        }

    private fun timer(state: JSONObject, s: JSONObject, large: Boolean) =
        column().apply {
            if (!large) setBackgroundColor(0x33000000)
            pad(18)
            val running = s.isNull("pause")
            add(
                row().apply {
                    add(label(s.phase(), 14, lime, true), 1f)
                    if (!large)
                        add(
                            iconButton(R.drawable.expand, "Expand timer", 0x55000000, Color.WHITE) {
                                immersive = true
                                draw()
                            }
                        )
                }
            )
            add(
                label(s.getString("title"), if (large) 28 else 18, Color.WHITE, true).apply {
                    maxLines = 2
                    ellipsize = TextUtils.TruncateAt.END
                    if (!large) setPadding(0, 0, dp(62), 0)
                },
                gap = 4,
            )
            val ms = state.remaining(s)
            val duration = s.getLong("end") - s.getLong("start")
            val progress =
                ProgressBar(this@Agenda, null, android.R.attr.progressBarStyleHorizontal).apply {
                    max = duration.toInt()
                    progressTintList = ColorStateList.valueOf(lime)
                    progressBackgroundTintList = ColorStateList.valueOf(0x55ffffff)
                    progress = (duration - ms).toInt()
                    contentDescription = "Session progress"
                }
            val clock =
                Chronometer(this@Agenda).apply {
                    isCountDown = true
                    textSize = if (large) 60f else 38f
                    fontFeatureSettings = "tnum"
                    typeface = Typeface.DEFAULT_BOLD
                    setTextColor(Color.WHITE)
                    base = SystemClock.elapsedRealtime() + ms
                    setOnChronometerTickListener {
                        progress.progress = (duration - state.remaining(s)).toInt()
                    }
                    if (running) start()
                    else text = "%02d:%02d".format((ms + 999) / 60000, ((ms + 999) / 1000) % 60)
                }
            add(clock, gap = 6)
            add(progress)
            fun act(op: String) = app.send(command(op).put("target", s.getString("id")))
            add(
                row().apply {
                    add(
                        button(if (running) "Pause" else "Resume", lime, forest) {
                            act(if (running) "pause" else "resume")
                        },
                        1f,
                    )
                    addView(Space(this@Agenda), LinearLayout.LayoutParams(dp(10), 1))
                    add(
                        button(
                            if (s.getBoolean("resting")) "Skip" else "Stop",
                            0x66000000,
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
            val done = t.getBoolean("done")
            round(if (s?.getString("task") == t.getString("id") && !done) mint else card)
            pad(6, 8)
            val title = t.getString("title")
            add(
                CheckBox(this@Agenda).apply {
                    isChecked = done
                    contentDescription = if (done) "Reopen $title" else "Complete $title"
                    minWidth = dp(46)
                    minHeight = dp(48)
                    buttonTintList = android.content.res.ColorStateList.valueOf(accent)
                    setOnClickListener {
                        isChecked = done
                        performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                        taskAction("done", t)
                    }
                }
            )
            add(
                column().apply {
                    feedback(Color.TRANSPARENT, 12)
                    isFocusable = true
                    minimumHeight = dp(48)
                    gravity = Gravity.CENTER_VERTICAL
                    setOnClickListener { editor(t) }
                    add(
                        label(title, 16, if (done) muted else ink, true).apply {
                            if (done)
                                paintFlags =
                                    paintFlags or android.graphics.Paint.STRIKE_THRU_TEXT_FLAG
                        }
                    )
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
                    iconButton(R.drawable.play, "Start $title", mint, accent) {
                        taskAction("start", t)
                    }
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
            setTextColor(ink)
            setHintTextColor(muted)
            backgroundTintList = ColorStateList.valueOf(accent)
            minimumHeight = dp(48)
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
        d.window?.setBackgroundDrawable(
            GradientDrawable().apply {
                setColor(card)
                cornerRadius = dp(24).toFloat()
            }
        )
        d.getButton(AlertDialog.BUTTON_NEGATIVE).setTextColor(muted)
        d.getButton(AlertDialog.BUTTON_POSITIVE).apply {
            setTextColor(accent)
            setOnClickListener { save(d) }
        }
        return d
    }

    private fun editor(t: JSONObject?, routine: Boolean = false, scheduled: Boolean = false) {
        val title =
            field("What needs doing?", t?.getString("title") ?: "").apply {
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                typeface = Typeface.DEFAULT_BOLD
            }
        var day = t?.getString("day") ?: selectedDay()
        var minute = t?.takeUnless { it.isNull("minute") }?.getInt("minute")
        if (scheduled && day.isEmpty()) day = LocalDate.now().toString()
        if (scheduled && !routine) minute = 540
        val duration =
            field("Minutes", (t?.getInt("minutes") ?: 25).toString()).apply {
                inputType = InputType.TYPE_CLASS_NUMBER
                gravity = Gravity.END or Gravity.CENTER_VERTICAL
                setSelectAllOnFocus(true)
            }
        val rules = listOf("none", "daily", "weekdays", "weekly", "monthly", "yearly")
        val repeat =
            choices(
                rules.map { it.replaceFirstChar(Char::uppercase) },
                if (routine) 1 else rules.indexOf(t?.optString("repeat") ?: "none"),
            )
        val schedule = row()
        val slot = row()
        fun refresh() {
            repeat.isEnabled = day.isNotEmpty()
            schedule.removeAllViews()
            slot.removeAllViews()
            schedule.add(
                button(
                    if (day.isEmpty()) "Choose day"
                    else LocalDate.parse(day).format(DateTimeFormatter.ofPattern("EEE, MMM d"))
                ) {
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
                        add(label("Focus minutes", 15, ink), 1f)
                        add(duration, 1f)
                    },
                    gap = 12,
                )
                add(
                    row().apply {
                        for (length in listOf(15, 25, 45, 60)) {
                            add(
                                button("${length}m", card) {
                                        duration.setText(length.toString())
                                    }
                                    .apply { pad(2, 6) },
                                1f,
                            )
                        }
                    }
                )
                add(
                    row().apply {
                        add(label("Repeat", 15, ink), 1f)
                        add(repeat, 1f)
                    }
                )
            }
        val form =
            dialog(
                if (routine) "New routine" else if (t == null) "New task" else "Edit task",
                body,
                "Save",
            ) { d ->
                if (title.text.isBlank()) {
                    title.error = "Enter a task name"
                    title.requestFocus()
                    return@dialog
                }
                if ((duration.text.toString().toIntOrNull() ?: 0) !in 1..1440) {
                    duration.error = "Enter 1 to 1,440 minutes"
                    duration.requestFocus()
                    return@dialog
                }
                val item =
                    JSONObject(t?.toString() ?: "{}")
                        .put("title", title.text.toString())
                        .put("day", day)
                        .put("minute", minute ?: JSONObject.NULL)
                        .put("minutes", duration.text.toString().toIntOrNull() ?: 0)
                        .put("repeat", rules[repeat.selectedItemPosition])
                val save = d.getButton(AlertDialog.BUTTON_POSITIVE)
                save.isEnabled = false
                app.send(command("save").put("task", item), failure = { save.isEnabled = true }) {
                    d.dismiss()
                }
            }
        title.requestFocus()
        if (t != null)
            body.add(
                button("Delete task", card, shade("#AA3A32", "#FFB7A9")) {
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
                add(label("After focus", 15, ink, true))
                add(rest)
                add(label("Sync devices · ${state.getString("status")}", 15, ink, true), gap = 12)
                add(url)
                add(token)
                add(listen)
                if (Updates.enabled(this@Agenda))
                    add(
                        button("Check for updates") {
                            Updates.check(this@Agenda, manual = true) { version ->
                                showUpdate(version)
                                if (version != null) Updates.install(this@Agenda)
                            }
                        },
                        gap = 12,
                    )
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
