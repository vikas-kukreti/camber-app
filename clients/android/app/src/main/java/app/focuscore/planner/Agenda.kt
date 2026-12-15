package app.focuscore.planner

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.os.*
import android.text.TextUtils
import android.view.*
import android.widget.*
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.WeekFields
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

class Agenda : Surfaces() {
    private var startingTask: String? = null
    private val observe: (JSONObject) -> Unit = { state ->
        // Either the observer or the command can publish first. Let the start
        // callback present the matching timer without building a hidden plan.
        val session = state.optJSONObject("session")
        if (startingTask == null || session == null || session.getString("task") != startingTask ||
            session.getBoolean("resting") || session.getString("id") == lastSession) draw()
        search?.refresh()
    }
    private var search: TaskSearch? = null
    private var pendingQuery: Bundle? = null
    private val dayChanged =
        object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = draw()
        }
    private var inbox = false
    private var date: LocalDate? = null
    private val selected
        get() = date ?: LocalDate.now()

    private var immersive = false
    private var folded = false
    private var showTimes = false
    private var inboxFolded = true
    private var lastInbox = false
    private var lastDay = ""
    private var lastSession: String? = null
    private var lastPhase: String? = null
    private data class Header(
        val inbox: Boolean,
        val date: LocalDate,
        val today: LocalDate,
        val inboxCount: Int,
        val status: String,
        val busy: Set<String>,
    )

    private data class ListLayout(
        val day: String,
        val selected: LocalDate,
        val today: LocalDate,
        val collapsed: Boolean,
        val previews: Set<String>,
        val tasks: List<Pair<String, String>>,
    )

    private inner class Plan {
        val player = FrameLayout(this@Agenda)
        val headingArea = column()
        var header: Header? = null
        val scene = FrameLayout(this@Agenda)
        val list = column()
        var layout: ListLayout? = null
        val sections = mutableMapOf<String, LinearLayout>()
        val summary = FrameLayout(this@Agenda)
        val actions = row()
        val scroll = ScrollView(this@Agenda)
        val rowCache = mutableMapOf<String, TaskRow>()
        val undo = row().apply { visibility = View.GONE }
        val root = planner(this)
    }
    private val plan by lazy { Plan() }
    private val undo get() = plan.undo
    private val pages by lazy { FrameLayout(this) }
    private val dismissUndo = Runnable { undo.visibility = View.GONE }
    private var draft: (() -> Bundle)? = null
    private var pending: Bundle? = null

    private fun selectedDay() = if (inbox) "" else selected.toString()

    override fun onCreate(saved: Bundle?) {
        if (dark) setTheme(android.R.style.Theme_Material_NoActionBar)
        super.onCreate(saved)
        inbox = saved?.getBoolean("inbox") ?: false
        date = saved?.getString("date")?.let(LocalDate::parse)
        immersive = saved?.getBoolean("immersive") ?: false
        folded = saved?.getBoolean("folded") ?: false
        showTimes = saved?.getBoolean("showTimes") ?: false
        pending = saved?.getBundle("draft")
        pages.addView(plan.root)
        setContentView(pages)
        systemBars()
        pendingQuery = saved?.getBundle("query")
    }

    override fun onDestroy() {
        search?.dismiss()
        super.onDestroy()
    }

    // Leave root navigation to the system so it can preview the launcher.
    private var registeredBack = false
    private val backHandler by lazy {
        if (Build.VERSION.SDK_INT >= 34) animatedBack()
        else android.window.OnBackInvokedCallback { back() }
    }

    @android.annotation.TargetApi(34)
    private fun animatedBack(): android.window.OnBackInvokedCallback =
        BackMotion(
            plan.root,
            preview = ::previewPlan,
            clearPreview = {
                if (pages.childCount > 1) pages.removeViewAt(0)
                plan.root.elevation = 0f
            },
            commit = ::back,
        )

    // Render the destination once, behind the live page. Never switch the selected date,
    // dismiss a break, or issue a session command until the gesture commits.
    private fun previewPlan() {
        val state = app.view ?: return
        val destination = Plan()
        destination.root.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        destination.root.descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        destination.root.foreground = android.graphics.drawable.ColorDrawable(0x29000000)
        renderPlan(
            destination, state, state.optJSONObject("session"),
            inbox = immersive && inbox,
            value = if (immersive || inbox) selected else LocalDate.now(),
        )
        pages.addView(destination.root, 0)
        plan.root.elevation = dp(12).toFloat()
        destination.root.requestApplyInsets()
    }

    private fun updateBack() {
        if (Build.VERSION.SDK_INT < 33) return
        val intercept = immersive || inbox || date != null
        if (intercept == registeredBack) return
        registeredBack = intercept
        if (intercept) onBackInvokedDispatcher.registerOnBackInvokedCallback(0, backHandler)
        else {
            if (Build.VERSION.SDK_INT >= 34) (backHandler as BackMotion).reset()
            onBackInvokedDispatcher.unregisterOnBackInvokedCallback(backHandler)
        }
    }

    @Suppress("DEPRECATION")
    private fun systemBars() {
        val light = !dark
        // Before edge-to-edge enforcement, the platform can leave black bars
        // behind dark system icons, especially with three-button navigation.
        if (Build.VERSION.SDK_INT < 35) {
            window.statusBarColor = paper
            window.navigationBarColor = if (immersive) paper else card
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
        out.putBoolean("inbox", inbox)
        out.putString("date", date?.toString())
        out.putBoolean("immersive", immersive)
        out.putBoolean("folded", folded)
        out.putBoolean("showTimes", showTimes)
        out.putBundle("draft", draft?.invoke() ?: pending)
        out.putBundle("query", search?.saveQuery() ?: pendingQuery)
    }

    private fun back() {
        val prompt =
            app.view?.takeUnless { it.isNull("breakPrompt") }?.getString("breakPrompt").orEmpty()
        if (prompt.isNotEmpty()) {
            app.send(command("dismissBreak").put("target", prompt))
        } else if (immersive) {
            immersive = false
            draw()
        } else if (inbox) {
            showInbox(false)
        } else if (date != null) {
            select(LocalDate.now())
        } else moveTaskToBack(true)
    }

    // Android 13+ registers a callback only for in-app destinations.
    @SuppressLint("GestureBackNavigation")
    @Deprecated("Back navigation on Android 12 and earlier")
    override fun onBackPressed() = back()

    override fun onStart() {
        super.onStart()
        registerReceiver(
            dayChanged,
            IntentFilter(Intent.ACTION_DATE_CHANGED).apply {
                addAction(Intent.ACTION_TIMEZONE_CHANGED)
                addAction(Intent.ACTION_TIME_CHANGED)
            },
        )
        app.listener = observe
        app.reconcile()
        draw()
        Updates.check(this)
    }

    override fun onResume() {
        super.onResume()
        // The first notification grant can resume the activity without another onStart.
        app.live?.refresh(force = true)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (app.listener === observe) app.agendaFocused = hasFocus
    }

    override fun onPause() {
        app.agendaFocused = false
        super.onPause()
    }

    override fun onStop() {
        unregisterReceiver(dayChanged)
        lastSession = null
        if (app.listener === observe) app.listener = null
        app.reconcile()
        super.onStop()
    }

    private fun planner(plan: Plan) =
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
            plan.scroll.isVerticalScrollBarEnabled = false
            plan.scroll.isFillViewport = true
            plan.scroll.addView(
                column().apply {
                    pad(Design.mobileGutter)
                    add(plan.headingArea)
                    if (Updates.enabled(this@Agenda)) add(updatePanel(), gap = 10)
                    add(plan.scene, 1f, gap = 16)
                    add(plan.list)
                }
            )
            addView(plan.scroll, LinearLayout.LayoutParams(-1, 0, 1f))
            add(plan.player)
            addView(
                plan.undo,
                LinearLayout.LayoutParams(-1, -2).apply {
                    setMargins(dp(12), dp(4), dp(12), dp(8))
                },
            )
            add(plan.actions)
        }

    private fun showInbox(open: Boolean) {
        inbox = open
        draw()
        plan.scroll.scrollTo(0, 0)
    }

    private fun select(value: LocalDate) {
        date = value.takeUnless { it == LocalDate.now() }
        draw()
        plan.scroll.scrollTo(0, 0)
    }

    private fun edit(task: JSONObject? = null, restore: Bundle? = null) {
        draft = taskSheet(task, selectedDay(), restore) { draft = null }
    }

    private fun findTask(saved: Bundle? = null) {
        val dialog = TaskSearch(this, saved) { task ->
            val day = task.getString("day")
            inbox = day.isEmpty()
            if (inbox) showInbox(true) else select(LocalDate.parse(day))
            val row = plan.list.findViewWithTag<View>(task.getString("id")) ?: return@TaskSearch
            row.post {
                row.requestRectangleOnScreen(android.graphics.Rect(0, 0, row.width, row.height), true)
                val outline = focusOutline(accent, Design.cardRadius)
                row.foreground = outline
                row.postDelayed({ if (row.foreground === outline) row.foreground = null }, 2500)
            }
        }
        search = dialog
        dialog.setOnDismissListener { if (search === dialog) search = null }
        dialog.show()
    }

    private fun searchButton() = iconButton(R.drawable.search, Design.searchTasks, card, ink) {
        findTask()
    }.apply { tooltipText = Design.searchTasks }

    private fun actionBar(actions: LinearLayout, inbox: Boolean, selected: LocalDate, addLabel: String) {
        actions.removeAllViews()
        actions.pad(Design.mobileGutter, 10)
        val withFreeFocus = !inbox && selected == LocalDate.now()
        if (withFreeFocus) {
            actions.add(
                button(Design.freeFocus, card, accent) {
                        val options = Design.presets.map { "$it min" }.toTypedArray()
                        prompt("Focus without a task")
                            .setItems(options) { _, index ->
                                startTimer(
                                    command("free").put("minutes", Design.presets[index]),
                                    "",
                                )
                            }
                            .setNegativeButton("Cancel", null)
                            .present()
                    }
                    .apply {
                        leading(R.drawable.clock, accent)
                        pad(6, 8)
                    }
            )
        }
        actions.add(Space(this), 1f)
        if (withFreeFocus && resources.configuration.fontScale > 1.3f) {
            actions.square(iconButton(R.drawable.add, addLabel, forest, Color.WHITE) { edit() }, Design.mobileTarget)
            return
        }
        actions.add(
            button(addLabel, forest, Color.WHITE) { edit() }
                .apply {
                    leading(R.drawable.add, Color.WHITE)
                    contentDescription = addLabel
                }
        )
    }

    private fun week(value: LocalDate, busy: Set<String>) =
        WeekStrip(this, { select(value.plusWeeks(it)) }).apply {
            val start = value.with(WeekFields.of(Locale.getDefault()).dayOfWeek(), 1L)
            val short = DateTimeFormatter.ofPattern("EEE")
            val full = DateTimeFormatter.ofPattern("EEEE, MMMM d")
            for (n in 0L..6L) {
                val d = start.plusDays(n)
                val selected = d == value
                val tint = if (selected) Color.WHITE else ink
                add(
                    column().apply {
                        feedback(if (selected) forest else paper, Design.dayRadius)
                        pad(0, 7)
                        contentDescription = d.format(full)
                        if (Build.VERSION.SDK_INT >= 30 && d.toString() in busy)
                            stateDescription = "Has open tasks"
                        isSelected = selected
                        isFocusable = true
                        accessibilityDelegate = buttonRole
                        setOnClickListener { select(d) }
                        add(
                            label(
                                    d.format(short),
                                    Design.weekday,
                                    if (selected) Color.WHITE else muted,
                                )
                                .apply {
                                    gravity = Gravity.CENTER
                                    maxLines = 1
                                    setAutoSizeTextTypeUniformWithConfiguration(
                                        10,
                                        Design.weekday,
                                        1,
                                        android.util.TypedValue.COMPLEX_UNIT_SP,
                                    )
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
                                visibility = if (d.toString() in busy) View.VISIBLE else View.INVISIBLE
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

    private fun header(
        surface: Plan,
        inbox: Boolean,
        state: JSONObject,
        value: LocalDate,
        all: List<JSONObject>,
        repeats: Set<String>,
    ) {
        val today = LocalDate.now()
        val busy = repeats.toMutableSet()
        var count = 0
        for (task in all) {
            if (task.getBoolean("done")) continue
            val day = task.getString("day")
            if (day.isEmpty()) count++ else if (!inbox) busy.add(day)
        }
        // Retain week controls and keyboard focus across timer changes. The
        // predictive Back destination owns a different header from the live plan.
        val header = Header(inbox, value, today, count, state.getString("status"), busy)
        if (surface.header == header) return
        surface.header = header
        val headingArea = surface.headingArea
        headingArea.removeAllViews()
        if (inbox) {
            headingArea.add(
                row().apply {
                    add(
                        button(Design.backToDay, paper, accent) { showInbox(false) }.apply {
                            leading(R.drawable.back, accent)
                            gravity = Gravity.CENTER_VERTICAL
                            pad(0, 6)
                        },
                        1f,
                    )
                    square(searchButton(), 48)
                }
            )
            headingArea.add(label(Design.inbox, Design.pageTitle, ink, true), gap = 8)
            headingArea.add(label("Unscheduled · $count open", 15, muted), gap = 4)
            return
        }
        val text = value.format(DateTimeFormatter.ofPattern("MMM d, uuuu"))
        val subtitle = label(text, 14, muted).apply {
            setCompoundDrawablesWithIntrinsicBounds(null, null, icon(R.drawable.chevron, muted), null)
            compoundDrawablePadding = dp(3)
        }
        headingArea.add(
            row().apply {
                add(
                    column().apply {
                        val title =
                            when (value) {
                                today -> "Today"
                                today.plusDays(1) -> "Tomorrow"
                                today.minusDays(1) -> "Yesterday"
                                else -> value.format(DateTimeFormatter.ofPattern("EEEE"))
                            }
                        add(
                            label(title, Design.pageTitle, ink, true).apply {
                                maxLines = 1
                                setAutoSizeTextTypeUniformWithConfiguration(
                                    18,
                                    Design.pageTitle,
                                    1,
                                    android.util.TypedValue.COMPLEX_UNIT_SP,
                                )
                            }
                        )
                        if (value == today) add(row().apply { add(subtitle) }, gap = 3)
                        minimumHeight = dp(48)
                        gravity = Gravity.CENTER_VERTICAL
                        contentDescription = "Choose date, $text"
                        isFocusable = true
                        accessibilityDelegate = buttonRole
                        defaultFocusHighlightEnabled = false
                        setOnFocusChangeListener { _, focused ->
                            subtitle.setTextColor(if (focused) accent else muted)
                            subtitle.setTypeface(
                                null,
                                if (focused) Typeface.BOLD else Typeface.NORMAL,
                            )
                        }
                        setOnClickListener { chooseDate(value, ::select) }
                    },
                    1f,
                )
                square(searchButton(), 48, 4)
                val inboxLabel = if (count > 0) "Inbox · $count" else Design.inbox
                val compact =
                    value != today ||
                        resources.configuration.screenWidthDp < 395 ||
                        resources.configuration.fontScale > 1.2f
                add(
                    button(
                            if (compact) (if (count > 0) "$count" else "") else inboxLabel,
                            card,
                            accent,
                        ) {
                            showInbox(true)
                        }
                        .apply {
                            contentDescription = inboxLabel
                            leading(R.drawable.inbox, accent, if (this.text.isEmpty()) 0 else 5)
                            pad(if (compact) 6 else 10, 8)
                        },
                    gap = 6,
                )
                square(
                    iconButton(
                        R.drawable.settings,
                        "Settings · ${state.getString("status")}",
                        card,
                        ink,
                    ) {
                        startActivity(android.content.Intent(this@Agenda, SettingsPage::class.java))
                    },
                    48,
                    6,
                )
            }
        )
        if (value != today) {
            headingArea.add(row().apply {
                add(subtitle.apply {
                    minHeight = dp(48)
                    gravity = Gravity.CENTER_VERTICAL
                    isFocusable = true
                    accessibilityDelegate = buttonRole
                    setOnClickListener { chooseDate(value, ::select) }
                })
                add(button("Today") { select(LocalDate.now()) }.apply { pad(12, 6) }, gap = 12)
            }, gap = 4)
        }
        headingArea.add(week(value, busy), gap = if (value == today) 18 else 6)
    }

    private fun draw() {
        val state = app.view ?: return
        val root = plan.root
        val scroll = plan.scroll
        val s = state.optJSONObject("session")
        val changed = lastSession != s?.getString("id")
        val phaseChanged = lastPhase != s?.phase()
        if (
            changed &&
                lastSession != null &&
                s?.getBoolean("resting") == true &&
                hasWindowFocus() &&
                draft == null &&
                s.isNull("pause")
        ) {
            immersive = true
        }
        lastPhase = s?.phase()
        lastSession = s?.getString("id")
        val prompt = if (state.isNull("breakPrompt")) null else state.getString("breakPrompt")
        if (s == null) immersive = prompt != null
        updateBack()
        val switching = immersive != (scroll.visibility == View.GONE)
        // Restore hardware-keyboard focus by action, never by caption or
        // position. A replacement session must not inherit a focused action.
        val action = if (switching || changed) null else root.findFocus()?.tag as? TimerAction
        if (changed && s != null) undo.visibility = View.GONE
        if (switching) {
            scroll.visibility = if (immersive) View.GONE else View.VISIBLE
            undo.visibility = View.GONE
            systemBars()
        }
        if (root.childCount > 4) root.removeViewAt(4)
        plan.player.removeAllViews()
        plan.actions.visibility = if (s == null && prompt == null) View.VISIBLE else View.GONE
        plan.scene.removeAllViews()
        if (prompt != null) {
            val picker =
                nextTask(state, ::startFocus, ::back) {
                    app.send(command("dismissBreak").put("target", prompt)) {
                        inbox = false
                        select(LocalDate.now())
                        edit()
                    }
                }
            root.addView(picker, LinearLayout.LayoutParams(-1, -1))
            if (switching || changed) picker.arrive()
            return
        }
        if (immersive && s != null) {
            val focus = focusScreen(state, s, switching || phaseChanged || changed) { back() }
            root.addView(focus, LinearLayout.LayoutParams(-1, -1))
            if (action != null) focus.findViewWithTag<View>(action)?.requestFocus()
            if (switching) focus.arrive()
            return
        }
        renderPlan(plan, state, s, inbox, selected, changed, switching, phaseChanged)
        if (action != null) plan.player.findViewWithTag<View>(action)?.requestFocus()
        pendingQuery?.let {
            pendingQuery = null
            findTask(it)
        }
        pending?.let {
            pending = null
            edit(it.getString("task")?.let(::JSONObject), it)
        }
    }

    private fun renderPlan(
        surface: Plan,
        state: JSONObject,
        s: JSONObject?,
        inbox: Boolean,
        value: LocalDate,
        changed: Boolean = false,
        switching: Boolean = false,
        phaseChanged: Boolean = false,
    ) {
        val live = surface === plan
        val scene = surface.scene
        val day = if (inbox) "" else value.toString()
        val addLabel = if (inbox) Design.addToInbox else Design.addTask
        val all = state.tasks()
        val series = all.filter {
            !inbox && !it.getBoolean("done") && it.getString("repeat") != "none"
        }
        val repeats =
            if (series.isEmpty()) null
            else Engine.run(command("occurrences").put("day", day).put("tasks", JSONArray(series)))
        fun projected(key: String): Set<String> {
            val values = repeats?.optJSONArray(key) ?: return emptySet()
            return (0 until values.length()).mapTo(hashSetOf()) { values.getString(it) }
        }
        val previews = if (value == LocalDate.now()) emptySet() else projected("ids")
        val log = if (inbox) null else dayLog(value)
        val completed = log?.optJSONArray("completed")
        val tasks =
            all.filter {
                    val d = it.getString("day")
                    d == day ||
                        it.getString("id") in previews ||
                        (!inbox &&
                            value == LocalDate.now() &&
                            d.isNotEmpty() &&
                            d < day &&
                            !it.getBoolean("done"))
                }
                .let { items ->
                    if (previews.isEmpty()) items
                    else
                        items.sortedWith(
                            compareBy(
                                { it.getBoolean("done") },
                                { it.optInt("minute", 1440) },
                                { it.getString("title") },
                            )
                        )
                }
        val items =
            if (completed == null || completed.length() == 0) tasks
            else tasks + List(completed.length()) { completed.getJSONObject(it) }
        val moved = live && (lastInbox != inbox || lastDay != value.toString())
        if (s == null) actionBar(surface.actions, inbox, value, addLabel)
        else surface.actions.visibility = View.GONE
        if (moved) {
            undo.visibility = View.GONE
            lastInbox = inbox
            lastDay = value.toString()
        }
        header(surface, inbox, state, value, all, projected("busy"))
        val empty = !inbox && items.isEmpty() && s == null && log?.optLong("total") == 0L
        val params = scene.layoutParams as LinearLayout.LayoutParams
        params.weight = if (empty) 1f else 0f
        scene.layoutParams = params
        scene.visibility = if (empty) View.VISIBLE else View.GONE
        if (empty) scene.addView(emptyState())
        val clock = s?.let { SessionClock(this, state, it) }
        if (s != null && clock != null) {
            val entering = switching || changed
            surface.player.addView(timer(state, s, clock, addLabel, phaseChanged && !entering, { edit() }) { expandTimer() })
            if (entering) surface.player.arrive()
        }
        if (empty && (changed || switching || moved)) scene.arrive()
        if (moved || switching) surface.list.arrive()
        if (changed || switching || moved) {
            surface.scroll.scrollTo(0, 0)
        }
        showList(surface, inbox, value, items, s, live && !moved && !switching && !changed, previews, log, clock)
    }

    private fun emptyState() =
        column().apply {
            setOnClickListener { edit() }
            gravity = Gravity.CENTER
            pad(0, 22)
            addView(
                ImageView(this@Agenda).apply { setImageResource(R.drawable.meadow) },
                LinearLayout.LayoutParams(-1, dp(156)),
            )
            add(
                label(
                        Design.emptyDay,
                        Design.emptyTitle,
                        ink,
                        true,
                    )
                    .apply {
                        gravity = Gravity.CENTER
                    },
                gap = 8,
            )
            add(
                label(Design.dayHint, 15, muted).apply {
                    gravity = Gravity.CENTER
                },
                gap = 8,
            )
        }

    private fun expandTimer() {
        immersive = true
        draw()
    }

    private fun startTimer(request: JSONObject, id: String) {
        if (startingTask != null) return
        startingTask = id
        app.send(request, failure = {
            startingTask = null
            if (app.listener === observe) {
                draw()
                // Keep a stale switch warning on the plan it describes.
                // A queued system toast can appear over the next successful start.
                if (!immersive) notice(it) else app.message(it)
            } else app.message(it)
        }) {
            startingTask = null
            if (isDestroyed || isFinishing || app.listener !== observe) return@send
            val session = app.view?.optJSONObject("session")
            if (session != null && !session.getBoolean("resting") && session.getString("task") == id) {
                expandTimer()
                requestAlerts()
            } else draw()
        }
    }

    private fun startFocus(task: JSONObject) {
        val previous = app.view?.optJSONObject("session")
        fun start() {
            val request =
                command(if (previous == null) "start" else "switch")
                    .put("target", task.getString("id"))
                    .put("version", task.getString("version"))
                    .put("previous", previous?.getString("id"))
            startTimer(request, task.getString("id"))
        }
        if (previous == null) return start()
        prompt("Switch focus to “${task.getString("title")}”?")
            .setMessage(
                when {
                    previous.getBoolean("resting") -> Design.skipHint
                    previous.getString("task").isEmpty() -> Design.switchFreeHint
                    else -> Design.switchHint
                }
            )
            .setNegativeButton("Cancel", null)
            .setPositiveButton(Design.switchFocus) { _, _ -> start() }
            .present()
    }

    private fun durationText(minutes: Int) =
        when {
            minutes < 60 -> "$minutes min"
            minutes % 60 == 0 -> "${minutes/60} hr"
            else -> "${minutes/60} hr ${minutes%60} min"
        }

    private fun showList(
        surface: Plan,
        inbox: Boolean,
        selected: LocalDate,
        tasks: List<JSONObject>,
        session: JSONObject?,
        animate: Boolean,
        previews: Set<String>,
        log: JSONObject?,
        clock: SessionClock?,
    ) {
        val list = surface.list
        val rowCache = surface.rowCache
        val keys = hashSetOf<String>()
        val day = if (inbox) "" else selected.toString()
        val collapsed = if (inbox) inboxFolded else folded
        // Task versions change with every edit. A timer-only update needs
        // neither new section headers nor a detach/attach of every other row.
        val layout = ListLayout(day, selected, LocalDate.now(), collapsed, previews,
            tasks.map { it.getString("id") to it.getString("version") })
        val rebuild = layout != surface.layout
        if (rebuild) {
            list.removeAllViews()
            surface.sections.clear()
            if (surface.layout?.today != layout.today) rowCache.clear()
            surface.layout = layout
        }
        val open = tasks.filterNot { it.getBoolean("done") }
        val first = open.firstOrNull { it.getString("id") !in previews }
        if (rebuild && !inbox && tasks.isNotEmpty() && open.isEmpty()) {
            list.add(
                row().apply {
                    add(
                        label(Design.caughtUp, Design.summaryTitle, accent, true).apply {
                            leading(R.drawable.check, accent)
                        },
                        1f,
                    )
                    addView(
                        ImageView(this@Agenda).apply { setImageResource(R.drawable.meadow) },
                        LinearLayout.LayoutParams(dp(84), dp(52)),
                    )
                    if (animate && !caughtUp) arrive()
                },
                gap = 14,
            )
        } else if (rebuild && !inbox && open.isNotEmpty()) {
            list.add(
                textRow().apply {
                    add(
                        label("${tasks.size - open.size} of ${tasks.size} done", 14, muted, true),
                        1f,
                    )
                    add(
                        label(
                            "${durationText(open.sumOf { it.getInt("minutes") })} left",
                            14,
                            muted,
                        )
                    )
                },
                gap = 14,
            )
            list.add(
                ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
                    max = tasks.size
                    progressTintList = android.content.res.ColorStateList.valueOf(accent)
                    progressBackgroundTintList = android.content.res.ColorStateList.valueOf(stroke)
                    progress = tasks.size - open.size
                },
                gap = 3,
            )
        }
        if (surface === plan) caughtUp = !inbox && tasks.isNotEmpty() && open.isEmpty()
        val groups = tasks.groupBy {
            when {
                it.getBoolean("done") -> "Completed"
                it.getString("day") < day && it.getString("id") !in previews -> "Overdue"
                inbox -> Design.inbox
                it.isNull("minute") -> "Anytime"
                else -> "Schedule"
            }
        }
        if (rebuild && inbox && Design.inbox !in groups) {
            list.add(
                column().apply {
                    background = shape(card, Design.cardRadius)
                    pad(16)
                    add(label(Design.emptyInbox, 16, ink, true))
                    add(label(Design.inboxHint, 14, muted), gap = 6)
                },
                gap = 12,
            )
        }
        fun summary() {
            val slot = surface.summary
            if (rebuild) list.add(slot, gap = 12)
            slot.removeAllViews()
            if (log != null && log.optJSONArray("entries")?.let { it.length() > 0 } == true) {
                slot.visibility = View.VISIBLE
                slot.addView(
                    focusTime(log, clock, showTimes, revealTimes) {
                        showTimes = !showTimes
                        revealTimes = showTimes
                        draw()
                        revealTimes = false
                    },
                    FrameLayout.LayoutParams(-1, -2),
                )
            } else slot.visibility = View.GONE
        }
        // The preview cannot scroll. Avoid building offscreen rows on the gesture path.
        var remaining = if (surface === plan) Int.MAX_VALUE else resources.configuration.screenHeightDp / 48 + 1
        for ((heading, items) in groups) {
            if (remaining <= 0) break
            val completed = heading == "Completed"
            if (completed) summary()
            if (rebuild && heading != Design.inbox)
                list.add(
                    row().apply {
                        add(
                            textRow().apply {
                                add(
                                    label(
                                        heading,
                                        Design.sectionTitle,
                                        if (heading == "Overdue") danger else ink,
                                        true,
                                    )
                                )
                                add(label("${items.size}", 14, muted), gap = 8)
                            }
                        )
                        if (completed) {
                            minimumHeight = dp(48)
                            feedback(paper, 12)
                            addView(Space(this@Agenda), LinearLayout.LayoutParams(0, 1, 1f))
                            square(
                                ImageView(this@Agenda).apply {
                                    setImageDrawable(icon(R.drawable.chevron, muted))
                                    rotation = if (collapsed) -90f else 0f
                                },
                                24,
                            )
                            isFocusable = true
                            accessibilityDelegate = buttonRole
                            contentDescription =
                                if (collapsed) "Show completed tasks" else "Hide completed tasks"
                            setOnClickListener {
                                if (inbox) inboxFolded = !inboxFolded else folded = !folded
                                draw()
                            }
                        }
                    },
                    gap = if (completed) 8 else 22,
                )
            if (completed && collapsed) continue
            val group = surface.sections.getOrPut(heading) {
                column().apply {
                    background = shape(card, Design.cardRadius)
                    clipToOutline = true
                }
            }
            for ((index, task) in items.withIndex()) {
                if (remaining-- <= 0) break
                if (rebuild && index > 0) group.divider(52)
                val id = task.getString("id")
                val next = !inbox && session == null && task === first
                val preview = id in previews
                // Only the active row displays the phase. Secondary play buttons
                // can switch mode without rebuilding the entire row.
                val active = !completed && !preview && session != null &&
                    !session.getBoolean("resting") && session.getString("task") == id
                val action = if (active) session!!.phase() else ""
                val key =
                    "$id:${task.getString("version")}:$heading:$action:$selected:$next:$preview"
                keys.add(key)
                val item =
                    rowCache.getOrPut(key) {
                        taskRow(task, session, active, next, preview, inbox, selected).also {
                            if (animate && !active) it.view.arrive()
                        }
                    }
                item.updatePlay(session != null)
                val position = index * 2 // Rows alternate with dividers.
                if (group.getChildAt(position) === item.view) continue
                (item.view.parent as? ViewGroup)?.removeView(item.view)
                if (rebuild) group.add(item.view)
                else {
                    group.removeViewAt(position)
                    group.addView(item.view, position, LinearLayout.LayoutParams(-1, -2))
                }
            }
            if (rebuild) list.add(group, gap = if (completed) 0 else 10)
        }
        if ("Completed" !in groups) summary()
        rowCache.keys.retainAll(keys)
    }

    private var caughtUp = false
    private var revealTimes = false

    private inner class TaskRow(val view: View, val title: String, val play: ImageButton?) {
        private var switching: Boolean? = null

        fun updatePlay(switch: Boolean) {
            if (play == null || switch == switching) return
            switching = switch
            play.contentDescription = if (switch) "Switch focus to $title" else "Start $title"
            play.setColorFilter(if (switch) muted else accent)
        }
    }

    private fun taskRow(t: JSONObject, s: JSONObject?, active: Boolean, next: Boolean, preview: Boolean,
                        inbox: Boolean, selected: LocalDate): TaskRow {
        val title = t.getString("title")
        var play: ImageButton? = null
        val view = row().apply {
            tag = t.getString("id")
            val done = t.getBoolean("done")
            val archived = t.getString("id").startsWith("history:")
            fun viewSeries() = select(LocalDate.parse(t.getString("day")))
            if (active) setBackgroundColor(sessionField(s!!))
            pad(4, 8)
            val toggle =
                if (preview)
                    iconButton(
                        R.drawable.repeat,
                        "View next open $title",
                        card,
                        muted,
                        ::viewSeries,
                    )
                else
                    FrameLayout(this@Agenda).apply {
                        if (!archived) feedback(Color.TRANSPARENT)
                        isFocusable = !archived
                        contentDescription =
                            if (archived) "Completed $title"
                            else if (done) "Reopen $title" else "Complete $title"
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
                        if (!archived) {
                            accessibilityDelegate = buttonRole
                            setOnClickListener {
                                performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                                complete(t)
                            }
                        }
                    }
            square(toggle, 48)
            add(
                column().apply {
                    if (!archived) feedback(Color.TRANSPARENT, 12)
                    isFocusable = !archived
                    minimumHeight = dp(56)
                    setPadding(0, dp(6), dp(4), dp(6))
                    gravity = Gravity.CENTER_VERTICAL
                    if (!archived) {
                        accessibilityDelegate = buttonRole
                        setOnClickListener { if (preview) viewSeries() else edit(t) }
                    }
                    add(
                        label(title, Design.taskTitle, if (done) muted else ink, true).apply {
                            setLineSpacing(dp(2).toFloat(), 1f)
                            maxLines = 3
                            ellipsize = TextUtils.TruncateAt.END
                            if (done)
                                paintFlags =
                                    paintFlags or android.graphics.Paint.STRIKE_THRU_TEXT_FLAG
                        }
                    )
                    val showDay = !inbox && !preview && t.getString("day") < selected.toString()
                    val details = label(taskDetails(t, showDay), Design.metadata, muted)
                    if (inbox && !done) {
                        val day = selected
                        val target =
                            if (day == LocalDate.now()) "Today"
                            else day.format(DateTimeFormatter.ofPattern("MMM d"))
                        add(
                            row().apply {
                                add(details, 1f)
                                add(
                                    button(target) { schedule(t, day) }
                                        .apply {
                                            leading(R.drawable.calendar, accent, 5)
                                            contentDescription = "Schedule $title for $target"
                                            background =
                                                android.graphics.drawable.InsetDrawable(
                                                    background,
                                                    0,
                                                    dp(4),
                                                    0,
                                                    dp(4),
                                                )
                                            pad(12, 4)
                                        }
                                )
                            },
                            gap = 4,
                        )
                    } else add(details, gap = 5)
                },
                1f,
            )
            if (
                next &&
                    resources.configuration.screenWidthDp >= 360 &&
                    resources.configuration.fontScale <= 1.2f
            )
                add(
                    button(Design.startFocus, mint, accent) { startFocus(t) }
                        .apply {
                            contentDescription = "Start $title"
                            textSize = 14f
                            leading(R.drawable.play, accent, 4)
                            background =
                                android.graphics.drawable.InsetDrawable(
                                    background,
                                    0,
                                    dp(4),
                                    dp(6),
                                    dp(4),
                                )
                            setPadding(dp(7), dp(6), dp(19), dp(6))
                        }
                )
            else if (preview)
                add(button(Design.viewTask, card, accent, ::viewSeries).apply { pad(8, 6) })
            else if (!done && !inbox && !active)
                square(
                    iconButton(R.drawable.play, "", if (next) mint else card, accent) { startFocus(t) }
                        .apply {
                            play = this
                            background = android.graphics.drawable.InsetDrawable(background, dp(5))
                        },
                    48,
                    4,
                )
            else if (active)
                square(
                    iconButton(
                        if (s!!.isNull("pause")) R.drawable.clock else R.drawable.pause,
                        "${s.phase()} · $title",
                        sessionField(s),
                        signal(s),
                    ) {
                        expandTimer()
                    },
                    48,
                    4,
                )
        }
        return TaskRow(view, title, play)
    }

    private fun requestAlerts() {
        if (
            Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                    PackageManager.PERMISSION_GRANTED &&
                !getPreferences(MODE_PRIVATE).getBoolean("asked", false)
        ) {
            getPreferences(MODE_PRIVATE).edit().putBoolean("asked", true).apply()
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    private fun schedule(task: JSONObject, target: LocalDate) {
        val scheduled = JSONObject(task.toString()).put("day", target.toString())
        app.send(command("save").put("task", scheduled)) {
            val updated =
                app.view?.tasks()?.find { it.getString("id") == task.getString("id") }
                    ?: return@send
            if (
                updated.getString("day") != target.toString() ||
                    updated.getBoolean("done") ||
                    !updated.isNull("minute") ||
                    updated.getString("repeat") != "none"
            )
                return@send
            showInbox(false)
            val label =
                if (target == LocalDate.now()) "Today"
                else target.format(DateTimeFormatter.ofPattern("MMM d"))
            val original = JSONObject(updated.toString()).put("day", "")
            notice("Added to $label", "Undo") {
                app.send(command("save").put("task", original)) { showInbox(true) }
            }
        }
    }

    fun complete(t: JSONObject, sessionId: String? = null) {
        val done = t.getBoolean("done")
        undo.visibility = View.GONE
        val op = if (sessionId == null) "done" else "finish"
        taskAction(op, t, target = sessionId ?: t.getString("id")) {
            if (done || immersive) return@taskAction
            val updated =
                app.view?.tasks()?.find { it.getString("id") == t.getString("id") }
                    ?: return@taskAction
            if (t.getString("repeat") != "none") {
                val reversible = app.view?.optJSONObject("repeatUndo")?.optString(t.getString("id")) ==
                    t.getString("version")
                showDestination(updated.getString("day"), true, updated.takeIf { reversible })
            } else if (updated.getBoolean("done")) notice("Task completed", "Undo") { complete(updated) }
        }
    }

    fun showDestination(day: String, recurring: Boolean = false, undoRepeat: JSONObject? = null) {
        val target =
            when (day) {
                "" -> "Inbox"
                LocalDate.now().toString() -> "Today"
                LocalDate.now().plusDays(1).toString() -> "Tomorrow"
                else -> LocalDate.parse(day).format(DateTimeFormatter.ofPattern("EEE, MMM d"))
            }
        notice(if (recurring) "Next: $target" else "Saved to $target", "View", undoRepeat) {
            if (day.isEmpty()) showInbox(true)
            else {
                inbox = false
                select(LocalDate.parse(day))
            }
        }
    }

    internal fun notice(
        message: String,
        action: String? = null,
        undoRepeat: JSONObject? = null,
        click: () -> Unit = {},
    ) {
        undo.removeCallbacks(dismissUndo)
        undo.removeAllViews()
        undo.background = shape(getColor(R.color.deep), 18)
        val stacked = undoRepeat != null &&
            (resources.configuration.screenWidthDp < 360 || resources.configuration.fontScale > 1.15f)
        undo.orientation = if (stacked) LinearLayout.VERTICAL else LinearLayout.HORIZONTAL
        undo.setPadding(dp(16), dp(if (stacked) 12 else 4), dp(12), dp(4))
        undo.minimumHeight = dp(Design.mobileTarget)
        undo.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        undo.add(label(message, 15, Color.WHITE), if (stacked) 0f else 1f)
        val actions = if (stacked) row().apply { gravity = Gravity.END } else undo
        if (action != null) {
            actions.add(button(action, Color.TRANSPARENT, lime) {
                undo.visibility = View.GONE
                click()
            })
        }
        if (undoRepeat != null) {
            actions.add(button("Undo", Color.TRANSPARENT, lime) {
                undo.visibility = View.GONE
                taskAction("undoRepeat", undoRepeat)
            })
        }
        if (stacked) undo.add(actions)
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

    fun taskAction(
        op: String,
        t: JSONObject,
        target: String = t.getString("id"),
        failure: (String) -> Unit = app::message,
        success: (() -> Unit)? = null,
    ) =
        app.send(
            command(op).put("target", target).put("version", t.getString("version")),
            failure = failure,
            success = success,
        )
}
