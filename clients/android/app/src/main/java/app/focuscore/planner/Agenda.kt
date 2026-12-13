package app.focuscore.planner

import android.animation.ValueAnimator
import android.graphics.Color
import android.os.*
import android.text.TextUtils
import android.view.*
import android.widget.*
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.temporal.WeekFields
import java.util.Locale
import org.json.JSONObject

class Agenda : Surfaces() {
    val app
        get() = application as DayApp

    private var page = "Today"
    private var date = LocalDate.now()
    private var immersive = false
    private var folded = false
    private var lastPage = ""
    private var lastDay = ""
    private var lastSession: String? = null
    private var progress = 0f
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
    private val undo by lazy { row().apply { visibility = View.GONE } }
    private val dismissUndo = Runnable { undo.visibility = View.GONE }
    private var draft: (() -> Bundle)? = null
    private var pending: Bundle? = null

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
        immersive = saved?.getBoolean("immersive") ?: false
        folded = saved?.getBoolean("folded") ?: false
        pending = saved?.getBundle("draft")
        setContentView(root)
        systemBars()
        if (Build.VERSION.SDK_INT >= 33)
            onBackInvokedDispatcher.registerOnBackInvokedCallback(0) { back() }
    }

    @Suppress("DEPRECATION")
    private fun systemBars() {
        val light = !dark && !immersive
        // Before edge-to-edge enforcement, the platform can leave black bars
        // behind dark system icons, especially with three-button navigation.
        if (Build.VERSION.SDK_INT < 35) {
            window.statusBarColor = if (immersive) forest else paper
            window.navigationBarColor = if (immersive) forest else card
        }
        if (Build.VERSION.SDK_INT >= 30) {
            val flags =
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            window.insetsController?.setSystemBarsAppearance(if (light) flags else 0, flags)
        } else {
            val flags =
                View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            val decor = window.decorView
            decor.systemUiVisibility =
                if (light) decor.systemUiVisibility or flags
                else decor.systemUiVisibility and flags.inv()
        }
    }

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        out.putString("page", page)
        out.putString("date", date.toString())
        out.putBoolean("immersive", immersive)
        out.putBoolean("folded", folded)
        out.putBundle("draft", draft?.invoke() ?: pending)
    }

    private fun back() {
        if (immersive) {
            immersive = false
            draw()
        } else if (page != "Today") {
            move("Today")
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

    fun showUpdate(version: String?) {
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
            setBackgroundColor(paper)
            setOnApplyWindowInsetsListener { v, i ->
                val gutter = maxOf(0, (v.width - dp(680)) / 2)
                @Suppress("DEPRECATION")
                v.setPadding(
                    gutter + i.systemWindowInsetLeft,
                    i.systemWindowInsetTop,
                    gutter + i.systemWindowInsetRight,
                    i.systemWindowInsetBottom,
                )
                i
            }
            scroll.isVerticalScrollBarEnabled = false
            scroll.isFillViewport = true
            scroll.addView(
                column().apply {
                    pad(18, 18)
                    add(headingArea)
                    add(update, gap = 10)
                    add(scene, 1f, gap = 16)
                    add(list)
                }
            )
            addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
            addView(
                undo,
                LinearLayout.LayoutParams(-1, -2).apply {
                    setMargins(dp(12), dp(4), dp(12), dp(8))
                },
            )
            add(tabs)
        }

    private fun move(to: String, day: LocalDate = LocalDate.now()) {
        page = to
        date = day
        draw()
        scroll.scrollTo(0, 0)
    }

    private fun select(value: LocalDate) {
        move(if (value == LocalDate.now()) "Today" else "Plan", value)
    }

    private fun edit(task: JSONObject? = null, restore: Bundle? = null) {
        draft = taskSheet(task, selectedDay(), restore) { draft = null }
    }

    private fun navigation() {
        tabs.removeAllViews()
        tabs.setBackgroundColor(card)
        tabs.pad(12, 10)
        for ((name, symbol) in
            listOf(
                "Today" to R.drawable.sun,
                "Plan" to R.drawable.calendar,
                "Inbox" to R.drawable.inbox,
            )) {
            val active = page == name
            val tint = if (active) accent else muted
            val tab =
                button(name, card, tint) { move(name, if (page == name) date else LocalDate.now()) }
                    .apply {
                        isSelected = active
                        setCompoundDrawablesWithIntrinsicBounds(
                            null,
                            icon(symbol, tint),
                            null,
                            null,
                        )
                        compoundDrawablePadding = dp(4)
                        textSize = 12f
                        pad(2, 5)
                        if (active) feedback(mint, 18)
                    }
            tabs.add(tab, 1f)
            if (active) tab.arrive()
        }
        tabs.square(
            iconButton(R.drawable.add, "Add task", forest, Color.WHITE) { edit() }
                .apply {
                    feedback(forest, 18)
                    elevation = dp(3).toFloat()
                },
            54,
            12,
        )
    }

    private fun week(value: LocalDate, tasks: List<JSONObject>) =
        WeekStrip(this, { move("Plan", value.plusWeeks(it)) }).apply {
            val start = value.with(WeekFields.of(Locale.getDefault()).dayOfWeek(), 1L)
            val upcoming =
                tasks.filterNot { it.getBoolean("done") }.mapTo(hashSetOf()) { it.getString("day") }
            val short = DateTimeFormatter.ofPattern("EEE")
            val full = DateTimeFormatter.ofPattern("EEEE, MMMM d")
            for (n in 0L..6L) {
                val d = start.plusDays(n)
                val selected = d == value
                val tint = if (selected) Color.WHITE else ink
                add(
                    column().apply {
                        feedback(if (selected) forest else paper, 19)
                        pad(0, 7)
                        contentDescription = d.format(full)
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
                            gap = 4,
                        )
                        addView(
                            View(this@Agenda).apply {
                                background = shape(if (selected) lime else accent, 2)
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

    private fun header(state: JSONObject, value: LocalDate, all: List<JSONObject>) {
        headingArea.removeAllViews()
        headingArea.add(
            row().apply {
                add(
                    column().apply {
                        add(label(page, 32, ink, true))
                        if (page == "Inbox") add(label("Tasks without a date", 14, muted), gap = 4)
                        else {
                            val text = value.format(DateTimeFormatter.ofPattern("EEEE, MMMM d"))
                            add(
                                row().apply {
                                    add(
                                        label(text, 14, muted).apply {
                                            setCompoundDrawablesWithIntrinsicBounds(
                                                null,
                                                null,
                                                icon(R.drawable.chevron, muted),
                                                null,
                                            )
                                            compoundDrawablePadding = dp(3)
                                        }
                                    )
                                },
                                gap = 3,
                            )
                            feedback(paper, 12)
                            contentDescription = "Choose date, $text"
                            isFocusable = true
                            setOnClickListener { chooseDate(value, ::select) }
                        }
                    },
                    1f,
                )
                if (page == "Plan") {
                    square(
                        iconButton(R.drawable.back, "Previous week", paper, accent) {
                            move("Plan", date.minusWeeks(1))
                        },
                        48,
                    )
                    square(
                        iconButton(R.drawable.back, "Next week", paper, accent) {
                                move("Plan", date.plusWeeks(1))
                            }
                            .apply { rotation = 180f },
                        48,
                    )
                }
                square(
                    iconButton(
                        R.drawable.settings,
                        "Settings · ${state.getString("status")}",
                        card,
                        ink,
                    ) {
                        settings(state)
                    },
                    48,
                )
            }
        )
        if (page != "Inbox") headingArea.add(week(value, all), gap = 18)
    }

    private fun draw() {
        val state = app.view ?: return
        val s = state.optJSONObject("session")
        val changed = lastSession != s?.getString("id")
        lastSession = s?.getString("id")
        if (s == null) immersive = false
        val switching = immersive != (scroll.visibility == View.GONE)
        if (switching) {
            root.setBackgroundColor(if (immersive) forest else paper)
            scroll.visibility = if (immersive) View.GONE else View.VISIBLE
            tabs.visibility = scroll.visibility
            undo.visibility = View.GONE
            systemBars()
        }
        if (root.childCount > 3) root.removeViewAt(3)
        scene.removeAllViews()
        if (immersive && s != null) {
            val focus = focusScreen(state, s) { back() }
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
        if (moved) undo.visibility = View.GONE
        lastPage = page
        lastDay = day
        header(state, value, all)
        val empty = tasks.isEmpty() && s == null
        val params = scene.layoutParams as LinearLayout.LayoutParams
        params.weight = if (empty) 1f else 0f
        scene.layoutParams = params
        val ratio = if (tasks.isEmpty()) 0f else 1f - open.size.toFloat() / tasks.size
        if (empty) scene.addView(emptyState())
        else
            scene.addView(
                Horizon(this).apply {
                    background = shape(forest, 24)
                    clipToOutline = true
                    if (s != null)
                        addView(
                            timer(state, s) {
                                immersive = true
                                draw()
                            }
                        )
                    else addView(summary(open, tasks.size, ratio, moved))
                }
            )
        progress = ratio
        if (changed || switching || moved) {
            scene.arrive()
            scroll.scrollTo(0, 0)
        }
        showList(tasks, s, !moved && !switching && !changed)
        pending?.let {
            pending = null
            edit(it.getString("task")?.let(::JSONObject), it)
        }
    }

    private fun emptyState() =
        column().apply {
            gravity = Gravity.CENTER
            pad(0, 22)
            addView(
                ImageView(this@Agenda).apply { setImageResource(R.drawable.meadow) },
                LinearLayout.LayoutParams(-1, dp(156)),
            )
            val inbox = page == "Inbox"
            add(
                label(if (inbox) "Your inbox is clear" else "Your day is open", 24, ink, true)
                    .apply {
                        gravity = Gravity.CENTER
                    },
                gap = 8,
            )
            add(
                label(
                        if (inbox) "Capture a thought and plan it later."
                        else "What would you like to get done?",
                        15,
                        muted,
                    )
                    .apply {
                        gravity = Gravity.CENTER
                    },
                gap = 8,
            )
            add(
                row().apply {
                    gravity = Gravity.CENTER
                    add(
                        button("Add a task", forest, Color.WHITE) { edit() }
                            .apply {
                                leading(R.drawable.add, Color.WHITE)
                                pad(20, 12)
                            }
                    )
                },
                gap = 24,
            )
        }

    private fun summary(open: List<JSONObject>, total: Int, ratio: Float, moved: Boolean) =
        row().apply {
            pad(18, 20)
            minimumHeight = dp(108)
            val ring =
                ProgressRing(this@Agenda, lime, 5).apply {
                    fraction = ratio
                    addView(
                        label("${Math.round(ratio*100)}%", 14, Color.WHITE, true).apply {
                            gravity = Gravity.CENTER
                        },
                        FrameLayout.LayoutParams(-1, -1),
                    )
                }
            if (!moved && progress != ratio && ValueAnimator.areAnimatorsEnabled()) {
                ValueAnimator.ofFloat(progress, ratio).apply {
                    duration = 280
                    addUpdateListener { ring.fraction = it.animatedValue as Float }
                    start()
                }
            }
            square(ring, 62)
            val remaining = open.sumOf { it.getInt("minutes") }
            add(
                column().apply {
                    setPadding(0, 0, dp(30), 0)
                    add(
                        label(
                            if (open.isEmpty()) "All caught up"
                            else "${total-open.size} of $total done",
                            20,
                            Color.WHITE,
                            true,
                        )
                    )
                    add(
                        label(
                            if (open.isEmpty()) "No tasks left"
                            else "${durationText(remaining)} left",
                            14,
                            lime,
                        ),
                        gap = 5,
                    )
                },
                1f,
                14,
            )
        }

    private fun durationText(minutes: Int) =
        when {
            minutes < 60 -> "$minutes min"
            minutes % 60 == 0 -> "${minutes/60} hr"
            else -> "${minutes/60} hr ${minutes%60} min"
        }

    private fun showList(tasks: List<JSONObject>, session: JSONObject?, animate: Boolean) {
        list.removeAllViews()
        val keys = hashSetOf<String>()
        val day = selectedDay()
        val groups = tasks.groupBy {
            when {
                it.getBoolean("done") -> "Completed"
                it.getString("day") < day -> "Overdue"
                page == "Inbox" -> "Unscheduled"
                it.isNull("minute") -> "Anytime"
                else -> "Schedule"
            }
        }
        for ((heading, items) in groups) {
            val completed = heading == "Completed"
            list.add(
                row().apply {
                    add(label(heading, 17, if (heading == "Overdue") danger else ink, true))
                    add(label("${items.size}", 14, muted), gap = 8)
                    if (completed) {
                        minimumHeight = dp(48)
                        feedback(paper, 12)
                        addView(Space(this@Agenda), LinearLayout.LayoutParams(0, 1, 1f))
                        square(
                            ImageView(this@Agenda).apply {
                                setImageDrawable(icon(R.drawable.chevron, muted))
                                rotation = if (folded) -90f else 0f
                            },
                            24,
                        )
                        isFocusable = true
                        contentDescription =
                            if (folded) "Show completed tasks" else "Hide completed tasks"
                        setOnClickListener {
                            folded = !folded
                            draw()
                        }
                    }
                },
                gap = if (completed) 8 else 22,
            )
            if (completed && folded) continue
            val group =
                column().apply {
                    background = shape(card, 20)
                    clipToOutline = true
                }
            for ((index, task) in items.withIndex()) {
                if (index > 0) group.divider(52)
                val key = "${task.getString("version")}:$heading:${session?.getString("task")}"
                keys.add(key)
                val item =
                    rowCache.getOrPut(key) {
                        taskRow(task, session).also { if (animate) it.arrive() }
                    }
                (item.parent as? ViewGroup)?.removeView(item)
                group.add(item)
            }
            list.add(group, gap = if (completed) 0 else 10)
        }
        rowCache.keys.retainAll(keys)
    }

    private fun taskRow(t: JSONObject, s: JSONObject?) =
        row().apply {
            val done = t.getBoolean("done")
            val title = t.getString("title")
            val active = s?.getString("task") == t.getString("id") && !done
            if (active) setBackgroundColor(mint)
            pad(4, 8)
            val toggle =
                FrameLayout(this@Agenda).apply {
                    feedback(Color.TRANSPARENT)
                    isFocusable = true
                    contentDescription = if (done) "Reopen $title" else "Complete $title"
                    addView(
                        ImageView(this@Agenda).apply {
                            background =
                                shape(
                                    if (done) forest else Color.TRANSPARENT,
                                    14,
                                    if (done) 0 else muted,
                                )
                            if (done) setImageDrawable(icon(R.drawable.check, Color.WHITE))
                        },
                        FrameLayout.LayoutParams(dp(23), dp(23), Gravity.CENTER),
                    )
                    setOnClickListener {
                        performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                        complete(t)
                    }
                }
            square(toggle, 48)
            add(
                column().apply {
                    feedback(Color.TRANSPARENT, 12)
                    isFocusable = true
                    minimumHeight = dp(56)
                    setPadding(0, dp(6), dp(4), dp(6))
                    gravity = Gravity.CENTER_VERTICAL
                    setOnClickListener { edit(t) }
                    add(
                        label(title, 16, if (done) muted else ink, true).apply {
                            maxLines = 3
                            ellipsize = TextUtils.TruncateAt.END
                            if (done)
                                paintFlags =
                                    paintFlags or android.graphics.Paint.STRIKE_THRU_TEXT_FLAG
                        }
                    )
                    val info = mutableListOf<String>()
                    if (t.getString("day") < selectedDay())
                        info +=
                            LocalDate.parse(t.getString("day"))
                                .format(DateTimeFormatter.ofPattern("MMM d"))
                    if (!t.isNull("minute")) {
                        val start = LocalTime.ofSecondOfDay(t.getLong("minute") * 60)
                        info += clockText(start)
                    }
                    info += durationText(t.getInt("minutes"))
                    if (t.getString("repeat") != "none")
                        info += t.getString("repeat").replaceFirstChar(Char::uppercase)
                    add(label(info.joinToString("  ·  "), 13, muted), gap = 5)
                },
                1f,
            )
            if (!done && s == null)
                square(
                    iconButton(R.drawable.play, "Start $title", mint, accent) {
                            taskAction("start", t) { requestAlerts() }
                        }
                        .apply {
                            background = android.graphics.drawable.InsetDrawable(background, dp(5))
                        },
                    48,
                    4,
                )
        }

    private fun requestAlerts() {
        if (
            Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != 0 &&
                !getPreferences(MODE_PRIVATE).getBoolean("asked", false)
        ) {
            getPreferences(MODE_PRIVATE).edit().putBoolean("asked", true).apply()
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    fun complete(t: JSONObject) {
        val done = t.getBoolean("done")
        undo.visibility = View.GONE
        taskAction("done", t) {
            if (done || immersive) return@taskAction
            val updated =
                app.view?.tasks()?.find { it.getString("id") == t.getString("id") }
                    ?: return@taskAction
            if (updated.getBoolean("done")) notice("Task completed", "Undo") { complete(updated) }
            else showDestination(updated.getString("day"), true)
        }
    }

    fun showDestination(day: String, recurring: Boolean = false) {
        val target =
            when (day) {
                "" -> "Inbox"
                LocalDate.now().toString() -> "Today"
                LocalDate.now().plusDays(1).toString() -> "Tomorrow"
                else -> LocalDate.parse(day).format(DateTimeFormatter.ofPattern("EEE, MMM d"))
            }
        notice(if (recurring) "Next: $target" else "Saved to $target", "View") {
            if (day.isEmpty()) move("Inbox") else select(LocalDate.parse(day))
        }
    }

    private fun notice(message: String, action: String, click: () -> Unit) {
        undo.removeCallbacks(dismissUndo)
        undo.removeAllViews()
        undo.background = shape(getColor(R.color.deep), 18)
        undo.pad(16, 4)
        undo.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        undo.add(label(message, 15, Color.WHITE), 1f)
        undo.add(
            button(action, Color.TRANSPARENT, lime) {
                undo.visibility = View.GONE
                click()
            }
        )
        undo.visibility = View.VISIBLE
        undo.arrive()
        val timeout =
            if (Build.VERSION.SDK_INT >= 29) {
                val accessibility =
                    getSystemService(android.view.accessibility.AccessibilityManager::class.java)
                accessibility.getRecommendedTimeoutMillis(
                    6000,
                    android.view.accessibility.AccessibilityManager.FLAG_CONTENT_CONTROLS or
                        android.view.accessibility.AccessibilityManager.FLAG_CONTENT_TEXT,
                )
            } else 6000
        undo.postDelayed(dismissUndo, timeout.toLong())
    }

    fun taskAction(op: String, t: JSONObject, success: (() -> Unit)? = null) =
        app.send(
            command(op).put("target", t.getString("id")).put("version", t.getString("version")),
            success = success,
        )
}
