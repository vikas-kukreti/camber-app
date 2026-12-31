package app.focuscore.planner

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.RotateDrawable
import android.hardware.display.DisplayManager
import android.os.*
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import android.text.style.ImageSpan
import android.util.TypedValue
import android.view.*
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.*
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import org.json.JSONArray
import org.json.JSONObject

private const val installPermissionRequest = 720

internal fun JSONObject.syncWarning(): String = when (optString("status")) {
    "Offline" -> "Offline · Check sync"
    "Check token" -> "Sync paused · Check token"
    "Sending" -> if (optString("issue").isNotBlank()) "Still sending · Check sync" else ""
    "Live" -> if (optString("issue").isNotBlank()) "Sync conflict · Review" else ""
    else -> ""
}

class Agenda : Surfaces() {
    private var startingTask: String? = null
    private val observe: (JSONObject) -> Unit = { state ->
        // Either the observer or the command can publish first. Let the start
        // callback present the matching timer without building a hidden plan.
        val session = state.optJSONObject("session")
        val wasImmersive = immersiveTimer != null
        if (startingTask == null || session == null || session.getString("task") != startingTask ||
            session.getBoolean("resting") || session.getString("id") == lastSession) draw()
        search?.refresh()
        settings?.refresh(state)
        (currentPage as? Suggestions)?.refresh(state)
        if (resumed && !wasImmersive && settings == null && unlocked) requestReminderAlerts(state)
    }
    private var search: TaskSearch? = null
    private var pendingQuery: Bundle? = null
    private var settings: SettingsPage? = null
    private var restoreSettings = false
    private var pendingPreferences: Bundle? = null
    private var pendingDuration: Bundle? = null
    private var restoreSuggestions = false
    private var incoming: String? = null
    internal var jotDraft: (() -> Bundle?)? = null
    private var pendingJot: Bundle? = null
    private val dayChanged =
        object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == Intent.ACTION_SCREEN_OFF) {
                    if (resumed) coverTimer()
                    return
                }
                if (intent.action == Intent.ACTION_TIME_TICK && resumed) Updates.check(context, tick = true)
                if (intent.action == Intent.ACTION_TIME_TICK &&
                    (expanded || app.view?.isNull("session") != true || tab != PlanTab.Day || selected != LocalDate.now())) return
                draw()
                app.view?.let { (currentPage as? Suggestions)?.refresh(it) }
            }
        }
    private var tab = PlanTab.Day
    internal val inbox get() = tab == PlanTab.Inbox
    private var scrollPositions = Bundle()
    // Browsing another week never changes which day receives a draft.
    private var calendarPage: LocalDate? = null
    private val anchor get() = calendarPage ?: app.selectedDate ?: LocalDate.now().plusDays(1)
    private var overviewScroll = 0
    private var overviewFocus: Any? = null
    private var choosingDate = false
    private data class Origin(
        val tab: PlanTab, val scroll: Int, val date: LocalDate?, val page: LocalDate?,
        val choosingDate: Boolean, val month: Boolean,
    )
    private var origin: Origin? = null
    private var monthOpen = false
    private fun dateFor(page: PlanTab) = if (page == PlanTab.Upcoming) app.selectedDate ?: LocalDate.now().plusDays(1)
        else LocalDate.now()
    private val selected get() = dateFor(tab)

    private var expanded = false
    private var immersiveTimer: ImmersiveTimer? = null
    private var interruptedTimer: ImmersiveSession? = null
    private var restoreImmersive: ImmersiveSession? = null
    private var suggestAnytime = false
    private var requestedTimer: String? = null
    private var folded = true
    private var collapsedFinishedDay: String? = null
    private var inboxFolded = true
    internal var nextChoices = false
    private var lastPrompt: String? = null
    private var lastSession: String? = null
    private var lastPhase: String? = null
    private val cueHaptic: (String) -> Unit = { kind -> window?.decorView?.phaseHaptic(kind) }
    private data class Header(
        val tab: PlanTab,
        val date: LocalDate,
        val today: LocalDate,
        val inboxCount: Int,
        val busy: Set<String>,
        val page: LocalDate?,
        val detail: Boolean,
    )

    private data class ListLayout(
        val day: String,
        val selected: LocalDate,
        val today: LocalDate,
        val collapsed: Boolean,
        val active: String?,
        val featured: String?,
        val allDone: Boolean,
        val done: Int,
        val finishedMinutes: Int?,
        val previews: Set<String>,
        val tasks: List<Pair<String, String>>,
    )

    private inner class Day {
        val list = column()
        var layout: ListLayout? = null
        var emptyState: Pair<LocalDate, Long>? = null
        val sections = mutableMapOf<String, LinearLayout>()
        val summary = FrameLayout(this@Agenda)
        val rowCache = mutableMapOf<String, TaskRow>()
    }

    private inner class Pane(val destination: PlanTab) {
        val clock: SessionClock? get() = if (destination == tab) plan.clock else null
        val toolbar = column()
        val headingArea = column()
        val goalRing = GoalRing(this@Agenda)
        val goal = FrameLayout(this@Agenda).apply {
            addView(goalRing, FrameLayout.LayoutParams(dp(Design.mobileIcon), dp(Design.mobileIcon), Gravity.CENTER))
            actionTarget { moreActions() }
        }
        var totals = ""
        var goalText = ""
        var header: Header? = null
        val scroll = CalendarScroll(this@Agenda)
        val contents = column()
        val day by lazy { Day() }
        val upcoming by lazy { UpcomingList(this@Agenda, ::openUpcoming) }
        init {
            scroll.isVerticalScrollBarEnabled = false
            scroll.isFillViewport = true
            scroll.addView(contents.apply {
                add(headingArea)
                // Keep the permission prompt on Today so it never moves calendar content while browsing.
                if (destination == PlanTab.Day && Updates.enabled(this@Agenda)) {
                    add(updatePanel().apply { pad(Design.mobileGutter, 0) }, gap = 10)
                }
                val body = when (destination) {
                    PlanTab.Day, PlanTab.Inbox -> day.list
                    PlanTab.Upcoming -> upcoming.body
                    PlanTab.Progress -> plan.progress.value.body
                }
                add(body.apply { pad(Design.mobileGutter, 0) }, 1f)
                if (destination == PlanTab.Upcoming) {
                    add(day.list.apply { pad(Design.mobileGutter, 0); visibility = View.GONE }, 1f)
                }
            })
        }

        // A new list can be taller than its predecessor. ScrollView clamps to
        // the old height until the next layout, including after rotation.
        var pendingScroll: Int? = scrollPositions.getInt(destination.name)
        val position get() = pendingScroll ?: scroll.scrollY

        init {
            scroll.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                pendingScroll?.let {
                    pendingScroll = null
                    scroll.scrollTo(0, it)
                }
            }
        }
    }

    private inner class Plan {
        val player = TimerHandle(this@Agenda, ::liftTimer, ::releaseTimer)
        var playerSession: JSONObject? = null
        val dock = PlanDock(this@Agenda, ::showTab)
        val headings = TabHeadings(this@Agenda)
        val warning = textButton("", Design.pauseSignal(dark), ::reviewSync).apply {
            visibility = View.GONE
            textSize = Design.metadata.toFloat()
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val bar = column().apply {
            val toolMargin = Design.mobileGutter - (Design.mobileTarget - 18) / 2
            // Trim the outer whitespace only; keep full-size targets and date.
            val below = dp(if (compactHeight) 2 else 4)
            val inset = if (compactHeight) headerInset else headerInset - 8
            setPaddingRelative(0, dp(inset) - below, 0, below)
            add(row().apply {
                add(headings, 1f)
                headerActions()
            }, endGap = toolMargin)
            add(warning)
        }
        var clock: SessionClock? = null
        val capture = CaptureBar(this@Agenda) { day, text -> edit(initialName = text, day = day) }
        val actions = capture.root
        val undo = row().apply { visibility = View.GONE }
        val progress = lazy { WeekProgress(this@Agenda) { if (tab == PlanTab.Progress) clock else null } }
        val panes = mutableMapOf<PlanTab, Pane>()
        fun pane(destination: PlanTab) = panes.getOrPut(destination) { Pane(destination) }
        val current get() = pane(tab)
        val scroll get() = current.scroll
        val header get() = current.header
        var pendingScroll: Int?
            get() = current.pendingScroll
            set(value) { current.pendingScroll = value }
        val pager = TabPager(this@Agenda, dock, ::canSwipeTab, ::previewTab, ::showTab)
        val root = planner(this)
        private var captureTab: PlanTab? = null

        fun bindCapture(destination: PlanTab, refresh: Boolean = false) {
            if (!refresh && captureTab == destination) return
            captureTab = destination
            if (destination == PlanTab.Progress) return
            capture.bind(selectedDay(destination), addLabel(destination), clock != null,
                destination == PlanTab.Day || destination == PlanTab.Inbox)
        }

        init {
            pager.transition = { from, to, progress ->
                headings.show(pane(from).toolbar, pane(to).toolbar, progress, from < to, current.toolbar)
                // A preview from Progress needs the other page's hint and
                // draft before selection, including when a glide is caught.
                bindCapture(when {
                    from == PlanTab.Progress -> to
                    to == PlanTab.Progress -> from
                    else -> tab
                })
                root.captureTransition(from, to, progress)
            }
            val focus = capture.field.onFocusChangeListener
            capture.field.setOnFocusChangeListener { field, focused ->
                focus?.onFocusChange(field, focused)
                if (!focused && clock != null) root.captureAvailable = false
            }
        }
    }
    private val plan: Plan by lazy { Plan() }
    private val undo get() = plan.undo
    private val pages by lazy { FrameLayout(this).apply { setBackgroundColor(paper) } }
    private val navigation by lazy {
        object : FrameLayout(this) {
            override fun addChildrenForAccessibility(outChildren: ArrayList<View>) {
                val start = outChildren.size
                super.addChildrenForAccessibility(outChildren)
                // Services requesting unimportant views also receive the roots
                // marked NO_HIDE_DESCENDANTS. Keep the dimmed plan out of that
                // tree without hiding its pixels during the sheet transition.
                if (childCount > 1) {
                    val active = getChildAt(childCount - 1)
                    outChildren.subList(start, outChildren.size).removeAll { it.parent === this && it !== active }
                }
            }
        }
    }
    private val top get() = navigation.getChildAt(navigation.childCount - 1)
    internal val currentPage get() = top as? PlannerPage

    // Track the actual private surfaces, including a form under a nested sheet
    // and both players during a drag. Do not scan the whole plan on every tick.
    private val privateViews = ArrayList<View>()
    private val privateBounds = android.graphics.Rect()
    internal val privateContent = object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(view: View) {
            privateViews.add(view)
            protectRecents(true)
        }

        override fun onViewDetachedFromWindow(view: View) {
            privateViews.remove(view)
        }
    }
    internal var recentsProtected = false
        private set

    private fun protectRecents(protect: Boolean) {
        if (recentsProtected == protect) return
        recentsProtected = protect
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!protect)
        else if (protect) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    private fun privateFrame(): Boolean {
        for (i in privateViews.lastIndex downTo 0) {
            val view = privateViews[i]
            // A scrolled note can remain attached far outside the viewport.
            // Include the full window under both blurred bars. TimerPanel
            // draws its own moving parts, so protect the entire player.
            if (view.isShown && (view !is TextView || view.getGlobalVisibleRect(privateBounds))) return true
        }
        return false
    }

    // Leave protection in place through the last private frame, even when
    // onPause tears down immersive mode before Android takes its snapshot.
    private val restorePreview = Runnable {
        if (resumed && unlocked && !privateFrame()) protectRecents(false)
    }

    private fun View.accessibilityFocus(): View? {
        if (isAccessibilityFocused) return this
        if (this is ViewGroup) for (i in 0 until childCount) {
            getChildAt(i).accessibilityFocus()?.let { return it }
        }
        return null
    }

    internal fun pushPage(page: PlannerPage) {
        plan.pager.reset()
        val previous = top as ViewGroup
        val focus = previous.findFocus()
        val readerFocus = if (getSystemService(AccessibilityManager::class.java).isTouchExplorationEnabled)
            previous.accessibilityFocus() else null
        val accessibility = previous.importantForAccessibility
        val focusability = previous.descendantFocusability
        previous.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        previous.descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        // A sheet's own keyboard-dismissal target is focusable too.
        if (previous is PlannerPage) previous.isFocusable = false
        // Only expose the previous screen while the top page is moving.
        page.previewParent = { visible -> previous.visibility = if (visible) View.VISIBLE else View.INVISIBLE }
        val closed = page.onClosed
        page.onClosed = {
            previous.visibility = View.VISIBLE
            previous.importantForAccessibility = accessibility
            previous.descendantFocusability = focusability
            if (previous is PlannerPage) previous.isFocusableInTouchMode = true
            if (!previous.isInTouchMode && focus?.isShown == true) focus.requestFocus()
            previous.requestApplyInsets()
            closed()
            if (top === previous && readerFocus?.isShown == true && readerFocus.isImportantForAccessibility)
                readerFocus.performAccessibilityAction(AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, null)
        }
        navigation.addView(page)
        systemBars()
        updateBack()
    }

    internal fun popPage(page: PlannerPage) {
        if (page !== currentPage) return
        navigation.removeView(page)
        systemBars()
        page.onClosed()
        updateBack()
        scheduleUpdate()
        if (incoming != null) navigation.post { deliverCapture() }
    }

    private val focusPanel by lazy { TimerPanel(this, plan.player) }
    private var lifting = false
    private var showingTimer = false
    private var focusScroll: ScrollView? = null
    private var focusTop = 0
    private var focusBottom = 0
    private fun insetFocusContent() {
        focusScroll?.apply {
            clipToPadding = false
            setPadding(paddingLeft, if (showingTimer) focusTop else 0, paddingRight, focusBottom)
        }
    }
    private var startBounds: android.graphics.Rect? = null
    private val focusLayer by lazy {
        PullFrame(this).apply {
            addView(focusPanel)
            plannerInsets { left, top, right, bottom ->
                focusTop = top
                focusBottom = bottom
                if (showingTimer) {
                    setPadding(0, 0, 0, 0)
                    focusPanel.setPadding(left, 0, right, 0)
                } else {
                    setPadding(left, top, right, 0)
                    focusPanel.setPadding(0, 0, 0, 0)
                }
                insetFocusContent()
            }
            isClickable = true
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            catchSlide = { focusSlide.takeIf { showingTimer && startBounds == null && it.inFlight } }
            pull = {
                if (!expanded || focusScroll?.canScrollVertically(-1) == true) null
                else {
                    previewPlan()
                    focusSlide
                }
            }
            released = { close -> if (close) back() else focusSlide.restore(::clearPreview) }
        }
    }
    private val focusSlide: Slide by lazy {
        // Expand from the tapped task on first start. Subsequent gestures
        // follow the player, including when Back reverses mid-transition.
        val outline = TimerOutline(this, plan.player)
        val origin = object : ViewOutlineProvider() {
            var fraction = 0f
            override fun getOutline(view: View, outline: android.graphics.Outline) {
                val rect = startBounds ?: return
                val left = (rect.left * fraction).toInt()
                val right = view.width - ((view.width - rect.right) * fraction).toInt()
                val height = view.height - ((view.height - rect.height()) * fraction).toInt()
                outline.setRoundRect(left, 0, right, height, dp(Design.cardRadius) * fraction)
            }
        }
        fun anchored() = showingTimer && plan.player.isShown && plan.player.childCount > 0 && plan.player.height > 0
        focusLayer.sheetMotion(this, focusPanel, anchor = {
            (startBounds?.top ?: if (anchored()) plan.player.top else pages.height) - focusPanel.top
        }, timer = { showingTimer }) { visible ->
            val shared = visible < 1f && startBounds == null && anchored()
            if (shared) plan.player.animate().cancel()
            if (shared) plan.player.translationY = 0f
            plan.player.alpha = if (shared) 0f else 1f
            // Retire the whole toolbar, including Search and More, with the
            // dock before the timer header appears. Keep the list measured.
            val controls = if (showingTimer) (1f - 3f * visible).coerceAtLeast(0f) else 1f
            plan.bar.alpha = controls
            plan.dock.alpha = controls
            focusPanel.place(if (shared) visible else 1f)
            if (visible < 1f && (startBounds != null || shared)) {
                outline.collapsed = 1f - visible
                origin.fraction = 1f - visible
                focusPanel.outlineProvider = if (startBounds != null) origin else outline
                focusPanel.invalidateOutline()
                focusPanel.alpha = if (shared) 1f else (visible * 3f).coerceIn(0f, 1f)
            } else {
                focusPanel.outlineProvider = ViewOutlineProvider.BACKGROUND
                focusPanel.alpha = 1f
            }
        }
    }
    private val dismissUndo = Runnable {
        undo.visibility = View.GONE
        scheduleUpdate()
    }
    private var draft: (() -> Bundle?)? = null
    private var pending: Bundle? = null

    private fun selectedDay(page: PlanTab = tab) = if (page == PlanTab.Inbox) "" else dateFor(page).toString()

    private fun addLabel(destination: PlanTab) = when (destination) {
        PlanTab.Day -> Design.addTask
        PlanTab.Upcoming -> if (app.selectedDate == null) Design.addToTomorrow else {
            val date = dateFor(destination)
            val today = LocalDate.now()
            val pattern = if (today.year == date.year) "MMM d" else "MMM d, uuuu"
            if (date == today) "Add to today" else "Add to ${date.format(DateTimeFormatter.ofPattern(pattern))}"
        }
        PlanTab.Inbox -> Design.addToInbox
        PlanTab.Progress -> "Add task for today"
    }

    // Task controls stay attached through tab changes. Resolve the destination
    // when the user opens the menu, even if the session started on another tab.
    internal val timerAddLabel get() = addLabel(tab)

    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        tab = PlanTab.entries.find { it.name == saved?.getString("tab") }
            ?: if (saved?.getBoolean("inbox") == true) PlanTab.Inbox else PlanTab.Day
        scrollPositions = saved?.getBundle("scrollPositions") ?: Bundle()
        saved?.getString("week")?.let { plan.progress.value.start = LocalDate.parse(it) }
        saved?.getString("progressDay")?.let { plan.progress.value.selectedDay = LocalDate.parse(it) }
        inboxFolded = saved?.getBoolean("inboxFolded", true) ?: true
        if (saved != null) app.selectedDate = saved.getString("date")?.let(LocalDate::parse)
        monthOpen = saved?.getBoolean("monthOpen") == true
        calendarPage = saved?.getString("calendarPage")?.let(LocalDate::parse)
        overviewScroll = saved?.getInt("overviewScroll") ?: 0
        choosingDate = saved?.getBoolean("choosingDate") == true
        if (choosingDate || saved?.getBoolean("returnToDateAction") == true) overviewFocus = Design.chooseDate
        origin = saved?.getString("origin")?.let {
            Origin(PlanTab.valueOf(it), saved.getInt("originScroll"),
                saved.getString("originDate")?.let(LocalDate::parse), saved.getString("originPage")?.let(LocalDate::parse),
                saved.getBoolean("originChoosing"), saved.getBoolean("originMonth"))
        }
        expanded = saved?.getBoolean("immersive") ?: false
        restoreImmersive = lastNonConfigurationInstance as? ImmersiveSession
        if (saved == null) requestedTimer = intent.getStringExtra("showTimer")
        if (saved == null) app.selectedDate = null
        suggestAnytime = saved == null && intent.getBooleanExtra("anytime", false)
        folded = saved?.getBoolean("folded") ?: true
        collapsedFinishedDay = saved?.getString("collapsedFinishedDay")
        pending = saved?.getBundle("draft")
        saved?.getBundle("inline")?.let { plan.capture.drafts = it }
        incoming = if (saved == null) captureIntent(intent) else saved.getString("incoming")
        pendingJot = saved?.getBundle("jot")
        permissionBuild = saved?.getInt("permissionBuild") ?: 0
        pages.addView(plan.root)
        navigation.addView(pages)
        // A recreated activity may inherit the previous instance's Recents
        // policy. Reconcile it after the first clean, unlocked frame.
        if (saved != null && Build.VERSION.SDK_INT >= 33) protectRecents(true)
        setContentView(navigation)
        navigation.viewTreeObserver.addOnPreDrawListener {
            if (privateFrame()) {
                val entering = !recentsProtected
                protectRecents(true)
                // A newly visible note must wait for the legacy window
                // flag to reach WindowManager before drawing its first pixel.
                if (entering && Build.VERSION.SDK_INT < 33) return@addOnPreDrawListener false
            } else if (recentsProtected && resumed && unlocked) {
                navigation.postOnAnimation(restorePreview)
            }
            true
        }
        if (Build.VERSION.SDK_INT >= 30) {
            @Suppress("DEPRECATION")
            window.setDecorFitsSystemWindows(false)
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        }
        systemBars()
        pendingQuery = saved?.getBundle("query")
        pendingDuration = saved?.getBundle("quickDuration")
        restoreSuggestions = saved?.getBoolean("suggestions") == true
        restoreSettings = saved?.getBoolean("settings") == true
        if (restoreSettings) pendingPreferences = lastNonConfigurationInstance as? Bundle
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        exitImmersive()
        interruptedTimer = null
        restoreImmersive = null
        captureIntent(intent)?.let {
            incoming = it
            deliverCapture()
            return
        }
        if (intent.getBooleanExtra("showPlan", false) && currentPage == null) {
            plan.capture.blur()
            tab = PlanTab.Day
            expanded = false
            suggestAnytime = intent.getBooleanExtra("anytime", false)
            origin = null
            draw()
            plan.pendingScroll = null
            plan.scroll.scrollTo(0, 0)
            return
        }
        requestedTimer = intent.getStringExtra("showTimer")
        if (requestedTimer != null) draw()
    }

    override fun onDestroy() {
        if (expanded) focusSlide.reset()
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
            { currentPage?.slide ?: if (expanded && immersiveTimer == null) focusSlide else null },
            tabs = { if (top === pages && !expanded && backTab() != null) plan.pager else null },
            backTab = { backTab() ?: PlanTab.Day },
            preview = { if (currentPage == null) previewPlan() },
            openCalendar = { if (top === pages && !expanded && tab == PlanTab.Upcoming && monthOpen && !choosingDate) plan.scroll.strip else null },
            clearPreview = { if (currentPage == null) clearPreview() },
            commit = ::back,
        )

    // Render the destination once, behind the live page. Never switch the selected date,
    // dismiss a break, or issue a session command until the gesture commits.
    private fun previewPlan() {
        val state = app.view ?: return
        if (expanded && plan.root.visibility != View.VISIBLE) {
            renderPlan(plan, state, state.optJSONObject("session"), tab, selected)
            plan.root.visibility = View.VISIBLE
        }
    }

    private fun clearPreview() {
        startBounds = null
        if (expanded) plan.root.visibility = View.INVISIBLE
    }

    private fun updateBack() {
        if (Build.VERSION.SDK_INT < 33) return
        val intercept = top !== pages || expanded || tab != PlanTab.Day || origin != null
        if (intercept == registeredBack) return
        registeredBack = intercept
        if (intercept) onBackInvokedDispatcher.registerOnBackInvokedCallback(0, backHandler)
        else {
            if (Build.VERSION.SDK_INT >= 34 && !focusSlide.closing) (backHandler as BackMotion).reset()
            onBackInvokedDispatcher.unregisterOnBackInvokedCallback(backHandler)
        }
    }

    private fun systemBars() {
        // Keep the system navigation area transparent over the post-break
        // sheet as well as over the plan and the fullscreen timer.
        styleBars(app.view != null)
    }

    private val unlocked get() = getSystemService(PowerManager::class.java).isInteractive &&
        !getSystemService(KeyguardManager::class.java).isKeyguardLocked

    internal fun enterImmersive(id: String) {
        if (id == lastSession) enterImmersive(ImmersiveSession(id))
    }

    private fun enterImmersive(target: ImmersiveSession) {
        if (!resumed || !unlocked || top !== pages || lifting || focusSlide.closing) return
        val state = app.view ?: return
        val current = state.optJSONObject("session") ?: return
        // A rotation can straddle a transition to the next interval.
        if (!target.follows(current)) return
        val timer = ImmersiveTimer(this, target, ::exitImmersive)
        timer.bind(state, current)
        immersiveTimer = timer
        timer.addOnAttachStateChangeListener(privateContent)
        pages.visibility = View.INVISIBLE
        navigation.addView(timer)
        timer.requestFocus()
        updateBack()
    }

    private fun exitImmersive() {
        val timer = immersiveTimer ?: return
        immersiveTimer = null
        navigation.removeView(timer)
        pages.visibility = View.VISIBLE
        pages.requestApplyInsets()
        updateBack()
        if (!resumed || !unlocked || lastSession != app.view?.optJSONObject("session")?.optString("id")) return
        val opener = if (expanded) focusPanel.findViewWithTag<View>(TimerAction.Immersive)
            else plan.player.findViewWithTag<View>(TimerAction.Options)
        if (!pages.isInTouchMode) opener?.requestFocus()
    }

    // Keep unfinished pairing credentials in memory across rotation, never in saved instance state.
    override fun onRetainNonConfigurationInstance(): Any? =
        interruptedTimer ?: currentPage?.takeUnless { it.closing }?.retainInputs?.invoke() ?: pendingPreferences

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        out.putString("tab", tab.name)
        plan.panes.forEach { (item, pane) -> scrollPositions.putInt(item.name, pane.position) }
        out.putBundle("scrollPositions", Bundle(scrollPositions))
        if (plan.progress.isInitialized()) {
            out.putString("week", plan.progress.value.start?.toString())
            out.putString("progressDay", plan.progress.value.selectedDay?.toString())
        }
        out.putBoolean("inboxFolded", inboxFolded)
        out.putString("date", app.selectedDate?.toString())
        out.putBoolean("monthOpen", monthOpen)
        out.putString("calendarPage", calendarPage?.toString())
        out.putInt("overviewScroll", overviewScroll)
        out.putBoolean("choosingDate", choosingDate)
        out.putBoolean("returnToDateAction", overviewFocus == Design.chooseDate)
        origin?.let {
            out.putString("origin", it.tab.name)
            out.putInt("originScroll", it.scroll)
            out.putString("originDate", it.date?.toString())
            out.putString("originPage", it.page?.toString())
            out.putBoolean("originChoosing", it.choosingDate)
            out.putBoolean("originMonth", it.month)
        }
        out.putBoolean("immersive", expanded && !lifting && !focusSlide.closing)
        out.putBoolean("folded", folded)
        out.putString("collapsedFinishedDay", collapsedFinishedDay)
        out.putBundle("inline", plan.capture.drafts)
        out.putInt("permissionBuild", permissionBuild)
        out.putString("incoming", incoming)
        out.putBundle("jot", jotDraft?.invoke() ?: pendingJot)
        out.putBundle("draft", draft?.invoke() ?: pending)
        out.putBundle("query", search?.takeUnless { it.closing }?.saveQuery() ?: pendingQuery)
        out.putBoolean("settings", restoreSettings || settings?.closing == false)
        out.putBoolean("suggestions", restoreSuggestions || (currentPage as? Suggestions)?.closing == false)
        out.putBundle("quickDuration", currentPage?.takeIf { it.tag == Design.focusDuration && !it.closing }
            ?.retainInputs?.invoke() ?: pendingDuration)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> touching = true
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                touching = false
                scheduleUpdate()
            }
        }
        val page = currentPage
        if (page != null) {
            if (page.closing || (event.actionMasked == MotionEvent.ACTION_DOWN &&
                    (event.x < page.x || event.x >= page.x + page.width))) return true
        } else if (expanded && focusSlide.closing && !showingTimer) return true
        return super.dispatchTouchEvent(event)
    }

    private var touching = false
    internal var interaction = 0L
        private set
    private var permissionBuild = 0
    private var grantedBuild = 0
    private var readyUpdate: Updates.Status.Ready? = null
    private val updateChanged: (Updates.Status) -> Unit = {
        readyUpdate = it as? Updates.Status.Ready
        scheduleUpdate()
    }
    private val offerUpdate = Runnable {
        val ready = readyUpdate ?: return@Runnable
        val granted = grantedBuild == ready.build
        if (canInstallUpdate(ready.manual || granted)) Updates.install(this, ready, explicit = granted)
    }

    private fun scheduleUpdate() {
        val ready = readyUpdate ?: return
        app.main.removeCallbacks(offerUpdate)
        if (!resumed || touching) return
        val granted = ready.allowed && grantedBuild == ready.build
        if (granted || ready.automatic) {
            // Give restored Settings a frame to settle on permission return.
            app.main.postDelayed(offerUpdate, if (granted) Design.phaseMs.toLong() else 1800L)
        }
    }

    override fun onUserInteraction() {
        super.onUserInteraction()
        interaction++
        scheduleUpdate()
    }

    internal fun canInstallUpdate(fromSettings: Boolean): Boolean {
        val state = app.view ?: return false
        if (tab == PlanTab.Upcoming && (choosingDate || monthOpen) && top === pages) return false
        if (!resumed || leaving || isFinishing || isDestroyed || isChangingConfigurations ||
            !hasWindowFocus() || !unlocked || touching || app.pendingCommands != 0 ||
            !state.isNull("session") || !state.isNull("breakPrompt") || startingTask != null ||
            expanded || lifting || plan.pager.childCount != 1 || undo.visibility == View.VISIBLE ||
            !plan.capture.drafts.isEmpty || plan.capture.field.hasFocus() || incoming != null ||
            pending != null || pendingJot != null || currentFocus is EditText) return false
        @Suppress("DEPRECATION")
        navigation.rootWindowInsets?.let {
            val keyboard = if (Build.VERSION.SDK_INT >= 30) it.isVisible(WindowInsets.Type.ime())
                else it.systemWindowInsetBottom > dp(100)
            if (keyboard) return false
        }
        return top === pages || fromSettings && top === settings && settings?.slide?.inFlight == false &&
            settings?.closing == false && top.translationX == 0f
    }

    internal fun requestInstallPermission(build: Int) {
        val intent = Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            android.net.Uri.parse("package:$packageName"))
        startActivityForResult(intent, installPermissionRequest)
        permissionBuild = build
    }

    // Keep a granted request alive through verification if a gesture defers it.
    internal fun consumeInstallRequest() {
        grantedBuild = 0
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == installPermissionRequest) {
            grantedBuild = if (packageManager.canRequestPackageInstalls()) permissionBuild else 0
            permissionBuild = 0
            if (grantedBuild != 0 && readyUpdate?.allowed != true) Updates.check(this)
            scheduleUpdate()
        }
    }

    private fun backTab(): PlanTab? = when {
        tab == PlanTab.Upcoming && (choosingDate || monthOpen) -> null
        origin != null -> origin?.tab?.takeUnless { it == tab }
        tab == PlanTab.Upcoming && app.selectedDate != null -> null
        tab != PlanTab.Day -> PlanTab.Day
        else -> null
    }

    private fun back() {
        if (immersiveTimer != null) return exitImmersive()
        currentPage?.let { it.back(); return }
        if (lifting) {
            plan.player.resetTouch()
            lifting = false
        }
        if (expanded) {
            leavePage()
        } else if (tab == PlanTab.Upcoming && choosingDate) {
            allUpcoming()
        } else if (tab == PlanTab.Upcoming && monthOpen) {
            plan.scroll.strip?.settle(false)
            plan.scroll.scrollTo(0, 0)
        } else if (origin != null) {
            val previous = checkNotNull(origin)
            origin = null
            plan.capture.blur()
            app.selectedDate = previous.date
            calendarPage = previous.page
            choosingDate = previous.choosingDate
            monthOpen = previous.month
            tab = previous.tab
            restoreScroll(previous.scroll)
        } else if (tab == PlanTab.Upcoming && app.selectedDate != null) allUpcoming()
        else if (tab != PlanTab.Day) showTab(PlanTab.Day)
        else moveTaskToBack(true)
    }

    private fun leavePage() {
        if (focusSlide.closing) return
        val slide = focusSlide
        val session = lastSession
        val prompt = app.view?.takeUnless { it.isNull("breakPrompt") }?.getString("breakPrompt")
        fun finish() {
            clearPreview()
            slide.reset()
        }
        fun leave() {
            if (!prompt.isNullOrEmpty()) {
                // Keep the destination visible until the engine has removed the prompt.
                app.send(command("dismissBreak").put("target", prompt), { finish(); app.message(it) }, ::finish)
                return
            }
            if (expanded && session == lastSession) {
                expanded = false
                draw()
            }
            finish()
        }
        // Buttons and three-button navigation take the same path as a released swipe.
        if (plan.root.isLaidOut && ValueAnimator.areAnimatorsEnabled()) previewPlan()
        if (pages.childCount > 1) slide.exit(::leave) else leave()
    }

    // Android 13+ registers a callback only for in-app destinations.
    @SuppressLint("GestureBackNavigation")
    @Deprecated("Back navigation on Android 12 and earlier")
    override fun onBackPressed() = back()

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_ESCAPE && !event.isCanceled &&
            (top !== pages || expanded || tab != PlanTab.Day || origin != null)) {
            back()
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    override fun onKeyShortcut(keyCode: Int, event: KeyEvent): Boolean {
        if (top !== pages) return super.onKeyShortcut(keyCode, event)
        if (!expanded && app.view != null && event.isCtrlPressed && !event.isAltPressed) {
            when {
                keyCode == KeyEvent.KEYCODE_F -> findTask()
                keyCode == KeyEvent.KEYCODE_N -> addTask()
                keyCode == KeyEvent.KEYCODE_M && event.isShiftPressed -> {
                    if (tab != PlanTab.Upcoming) showTab(PlanTab.Upcoming)
                    if (app.selectedDate == null && !choosingDate) {
                        openDatePicker()
                        return true
                    }
                    plan.scroll.scrollTo(0, 0)
                    plan.scroll.strip?.settle(!monthOpen)
                }
                keyCode == KeyEvent.KEYCODE_P && event.isShiftPressed && app.view?.isNull("session") == true ->
                    startPomodoro()
                else -> return super.onKeyShortcut(keyCode, event)
            }
            return true
        }
        return super.onKeyShortcut(keyCode, event)
    }

    override fun onStart() {
        super.onStart()
        registerReceiver(
            dayChanged,
            IntentFilter(Intent.ACTION_DATE_CHANGED).apply {
                addAction(Intent.ACTION_TIMEZONE_CHANGED)
                addAction(Intent.ACTION_TIME_CHANGED)
                addAction(Intent.ACTION_TIME_TICK)
                addAction(Intent.ACTION_SCREEN_OFF)
            },
        )
        app.listener = observe
        getSystemService(DisplayManager::class.java).registerDisplayListener(displayChanges, app.main)
        app.cue = cueHaptic
        app.reconcile()
        draw()
        Updates.check(this)
    }

    private var resumed = false
    private var leaving = false
    private var covering = false
    // A short press can wake the phone again before the screen-off broadcast or
    // onPause is delivered. Watch the actual display hosting this window too.
    private val displayChanges = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) {}
        override fun onDisplayRemoved(id: Int) {}
        override fun onDisplayChanged(id: Int) {
            val screen = window.decorView.display ?: return
            if (resumed && screen.displayId == id &&
                (screen.state == Display.STATE_OFF || screen.state == Display.STATE_DOZE ||
                    screen.state == Display.STATE_DOZE_SUSPEND)) coverTimer()
        }
    }

    override fun onUserLeaveHint() {
        leaving = true
        super.onUserLeaveHint()
    }

    // Only hand off from the visible fullscreen timer as the display goes to sleep.
    // A background service, remote session or notification never launches a window.
    private fun coverTimer() {
        if (unlocked) return
        protectRecents(true)
        exitImmersive()
        val id = lastSession ?: return
        if (covering || leaving || isFinishing || isChangingConfigurations || isInMultiWindowMode ||
            !showingTimer || lifting || currentPage != null || focusSlide.closing) return
        covering = true
        startActivity(Intent(this, LockedTimer::class.java).putExtra("session", id)
            .addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION))
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        leaving = false
        interruptedTimer = null
        restoreImmersive?.let(::enterImmersive)
        restoreImmersive = null
        if (!unlocked) protectRecents(true)
        else if (recentsProtected) navigation.invalidate()
        // Hiding the lock-screen timer can briefly resume and pause this
        // activity behind the keyguard. Don't launch the timer again there.
        if (!getSystemService(KeyguardManager::class.java).isKeyguardLocked) covering = false
        // The first notification grant can resume the activity without another onStart.
        app.live?.refresh(force = true)
        settings?.returned()
        app.view?.let {
            app.reminders.update(it)
            if (immersiveTimer == null && settings == null && unlocked) requestReminderAlerts(it)
        }
        if (Updates.enabled(this)) Updates.observe(updateChanged)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!unlocked) protectRecents(true)
        else if (hasFocus && recentsProtected) navigation.invalidate()
        if (!hasFocus) interaction++
        if (hasFocus && !getSystemService(KeyguardManager::class.java).isKeyguardLocked) covering = false
        if (app.listener === observe) app.agendaFocused = hasFocus
        if (hasFocus) getSystemService(android.app.NotificationManager::class.java).cancel(2)
        if (hasFocus) settings?.refreshNotifications()
        scheduleUpdate()
    }

    override fun onPause() {
        resumed = false
        interaction++
        touching = false
        grantedBuild = 0
        Updates.remove(updateChanged)
        readyUpdate = null
        app.main.removeCallbacks(offerUpdate)
        interruptedTimer = immersiveTimer?.session?.takeIf { !leaving && unlocked }
        exitImmersive()
        coverTimer()
        app.agendaFocused = false
        super.onPause()
    }

    override fun onStop() {
        if (!isChangingConfigurations) interruptedTimer = null
        if (lifting) {
            plan.player.resetTouch()
            lifting = false
            expanded = false
            draw()
        }
        plan.pager.reset()
        getSystemService(DisplayManager::class.java).unregisterDisplayListener(displayChanges)
        unregisterReceiver(dayChanged)
        lastSession = null
        if (app.listener === observe) app.listener = null
        if (app.cue === cueHaptic) app.cue = null
        app.reconcile()
        super.onStop()
    }

    private fun planner(plan: Plan) =
        PlanFrame(this, plan.pager, plan.bar, plan.undo, plan.actions, plan.player, plan.dock).apply {
            plannerInsets({ plan.capture.field.hasFocus() }) { left, top, right, bottom ->
                applyInsets(left, top, right, bottom)
                // Adding the timer layer redispatches insets during the first drag.
                if (showingTimer) plan.dock.alpha = plan.bar.alpha
            }
        }

    private fun canSwipeTab(x: Float, y: Float): Boolean {
        if (expanded || top !== pages || plan.capture.field.hasFocus()) return false
        // A swipe on the dates pages the calendar. Everywhere else pages the tabs.
        val strip = plan.scroll.strip ?: return true
        val bounds = android.graphics.Rect()
        strip.getDrawingRect(bounds)
        plan.pager.offsetDescendantRectToMyCoords(strip, bounds)
        return !bounds.contains(x.toInt(), y.toInt())
    }

    private fun previewTab(destination: PlanTab): ViewGroup {
        val pane = plan.pane(destination)
        renderPane(pane, checkNotNull(app.view), dateFor(destination), false)
        return pane.scroll
    }

    private fun showTab(destination: PlanTab) {
        origin = null
        plan.capture.blur()
        if (tab == destination) {
            plan.pager.reset()
            plan.pendingScroll = null
            if (tab == PlanTab.Upcoming && (app.selectedDate != null || choosingDate)) allUpcoming()
            else plan.scroll.smoothScrollTo(0, 0)
            updateBack()
            return
        }
        tab = destination
        draw()
    }

    private fun openUpcoming(date: LocalDate, task: String?) {
        showDate(date)
        if (task != null) plan.current.day.list.findViewWithTag<View>(task)?.let(::highlight)
    }

    private fun restoreScroll(y: Int) {
        plan.pendingScroll = y
        draw()
        plan.scroll.requestLayout()
    }

    private fun openDatePicker() {
        plan.capture.blur()
        overviewScroll = plan.current.position
        overviewFocus = Design.chooseDate
        choosingDate = true
        calendarPage = null
        monthOpen = true
        restoreScroll(0)
        if (!plan.scroll.isInTouchMode) plan.scroll.strip?.focusSelection()
    }

    private fun allUpcoming() {
        origin = null
        plan.capture.blur()
        app.selectedDate = null
        choosingDate = false
        calendarPage = null
        monthOpen = false
        undo.visibility = View.GONE
        restoreScroll(overviewScroll)
        overviewFocus?.let { tag ->
            val target = plan.current.upcoming.body.findViewWithTag<View>(tag)
                ?: plan.current.toolbar.findViewWithTag<View>(Design.chooseDate)
            if (!plan.scroll.isInTouchMode) target?.requestFocus()
        }
        overviewFocus = null
    }

    private fun location() = Origin(tab, plan.current.position, app.selectedDate, calendarPage, choosingDate, monthOpen)

    internal fun select(value: LocalDate) {
        val source = if (tab == PlanTab.Progress) location() else null
        if (value == LocalDate.now()) showTab(PlanTab.Day) else showDate(value)
        if (source != null) {
            origin = source
            updateBack()
        }
    }

    private fun showDate(value: LocalDate) {
        val previous = app.selectedDate
        val sameTab = tab == PlanTab.Upcoming
        if (previous == value && anchor == value) {
            // The cached header survives reselection, so collapse its live grid too.
            plan.pane(PlanTab.Upcoming).scroll.strip?.settle(false)
        }
        if (previous == null && !choosingDate) {
            val pane = plan.pane(PlanTab.Upcoming)
            overviewScroll = pane.position
            overviewFocus = pane.upcoming.body.findFocus()?.tag
        }
        choosingDate = false
        plan.capture.blur()
        tab = PlanTab.Upcoming
        folded = true
        collapsedFinishedDay = null
        app.selectedDate = value
        calendarPage = value
        monthOpen = false
        undo.visibility = View.GONE
        restoreScroll(0)
        if (sameTab && value != previous) plan.current.day.list.apply {
            animate().cancel()
            val direction = if ((previous == null || value > previous) == (layoutDirection == View.LAYOUT_DIRECTION_LTR)) 1 else -1
            translationX = if (ValueAnimator.areAnimatorsEnabled()) direction * dp(12).toFloat() else 0f
            if (translationX != 0f) animate().translationX(0f).setDuration(Design.arrivalMs.toLong())
                .setInterpolator(android.view.animation.DecelerateInterpolator()).start()
        }
    }

    private fun edit(task: JSONObject? = null, restore: Bundle? = null, initialName: String = "", day: String = selectedDay()) {
        draft = taskEditor(task, restore?.getString("destination") ?: day, restore, initialName) { draft = null }
    }

    private fun addTask() = plan.capture.openEditor(selectedDay())

    internal fun editTimerTask(task: JSONObject?) = if (task == null) addTask() else edit(task)

    private fun restoreEditor() {
        val saved = pending ?: return
        pending = null
        edit(saved.getString("task")?.let(::JSONObject), saved)
    }

    private fun deliverCapture() {
        if (app.view == null || isDestroyed || currentPage != null) return
        pendingJot?.let {
            pendingJot = null
            restoreJot(it)
            return
        }
        val initial = incoming ?: return
        incoming = null
        if (expanded) captureThought(initial) else edit(initialName = initial)
    }

    private fun findTask(saved: Bundle? = null) {
        var destination: View? = null
        val page = TaskSearch(this, saved, addLabel(tab)) { task ->
            val source = location()
            val day = task.getString("day")
            if (day.isEmpty()) {
                if (!inbox) showTab(PlanTab.Inbox)
                plan.pendingScroll = null
            } else select(LocalDate.parse(day))
            origin = source
            updateBack()
            val row = plan.current.scroll.findViewWithTag<View>(task.getString("id")) ?: return@TaskSearch
            destination = row
            highlight(row)
        }
        search = page
        page.onClosed = {
            if (search === page) search = null
            page.newTaskName?.let { edit(initialName = it) }
            // The plan only accepts focus once its page is visible again.
            destination?.let { row ->
                if (!row.isInTouchMode) (row as? ViewGroup)?.getChildAt(1)?.requestFocus()
            }
        }
        page.show()
    }

    private fun highlight(row: View) {
        row.post {
            row.requestRectangleOnScreen(android.graphics.Rect(0, 0, row.width, row.height), true)
            val outline = focusOutline(accent, Design.cardRadius)
            row.foreground = outline
            row.postDelayed({ if (row.foreground === outline) row.foreground = null }, 2500)
        }
    }

    private fun searchButton() = iconButton(R.drawable.search, Design.searchTasks) {
        findTask()
    }

    private fun openSettings() {
        val page = SettingsPage(this, app.view ?: return)
        settings = page
        page.onClosed = {
            if (settings === page) settings = null
            draw()
        }
        page.show()
    }

    internal fun reviewSync() {
        if (currentPage != null) return
        openSettings()
        settings?.openSync()
    }

    private fun restorePreferences() {
        if (!restoreSettings) return
        restoreSettings = false
        openSettings()
        pendingPreferences?.let { settings?.restoreDetail(it) }
        pendingPreferences = null
    }

    private fun moreActions() {
        val header = plan.header ?: return
        if (top !== pages || expanded) return
        val day = header.tab == PlanTab.Day
        val today = header.date == LocalDate.now()
        val title = if (!day || today) header.tab.title else header.date.format(DateTimeFormatter.ofPattern("MMM d, uuuu"))
        val page = ActionSheet(this, title)
        if (day || inbox) page.items.apply {
            add(label(plan.current.totals, Design.metadata, muted))
            if (plan.current.goalText.isNotEmpty()) add(label(plan.current.goalText, Design.metadata, muted), gap = 6)
            add(View(this@Agenda).apply { minimumHeight = dp(16) })
            divider(.6f)
        }
        if (!plan.dock.isShown) {
            for (destination in PlanTab.entries) {
                if (destination == tab) continue
                val isInbox = destination == PlanTab.Inbox
                val count = header.inboxCount.takeIf { isInbox && it > 0 }?.toString().orEmpty()
                page.option(destination.icon, destination.title, count, gap = if (isInbox) 6 else 0) {
                    if (destination == PlanTab.Day) select(LocalDate.now()) else showTab(destination)
                }
            }
        }
        if (day && today) page.option(R.drawable.suggestions, "Suggestions") { Suggestions(this).show() }
        page.option(R.drawable.settings, "Settings", action = ::openSettings)
        page.show()
    }

    fun startPomodoro(minutes: Int = Design.defaultMinutes) = startTimer(command("free").put("minutes", minutes), "")

    // Use the compact phone treatment for the shared, stationary tab header.
    private val headingSize get() = minOf(Design.dayTitle, 32)
    private fun heading(title: String, minimumSize: Int = Design.metadata) = label(title, headingSize).apply {
        paint.isFakeBoldText = true
        letterSpacing = -.025f
        gravity = Gravity.START or Gravity.CENTER_VERTICAL
        maxLines = 1
        setAutoSizeTextTypeUniformWithConfiguration(minimumSize, headingSize, 1, TypedValue.COMPLEX_UNIT_SP)
        ellipsize = TextUtils.TruncateAt.END
        if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
    }

    private fun LinearLayout.headerActions() {
        square(searchButton(), Design.mobileTarget)
        square(iconButton(R.drawable.more, "More options", action = ::moreActions), Design.mobileTarget)
    }

    private fun header(
        surface: Pane,
        destination: PlanTab,
        state: JSONObject,
        value: LocalDate,
        all: List<JSONObject>,
    ) {
        val today = LocalDate.now()
        val dayTab = destination == PlanTab.Day
        val upcoming = destination == PlanTab.Upcoming
        val showCalendar = upcoming && (choosingDate || app.selectedDate != null)
        val busy = mutableSetOf<String>()
        var count = 0
        for (task in all) {
            if (task.getBoolean("done")) continue
            val day = task.getString("day")
            if (day.isEmpty()) count++ else if (showCalendar) busy.add(day)
        }
        if (showCalendar) {
            val series = all.filter { !it.getBoolean("done") && it.getString("repeat") != "none" }
            if (series.isNotEmpty()) {
                val dots = Engine.run(command("occurrences").put("day", anchor.toString())
                    .put("tasks", JSONArray(series))).optJSONArray("busy")
                if (dots != null) for (i in 0 until dots.length()) busy.add(dots.getString(i))
            }
        }
        // Only the active page can move the shared tab indicator.
        if (destination == tab) {
            plan.dock.bind(destination, count)
            val warning = state.syncWarning()
            if (plan.warning.text != warning) {
                plan.warning.visibility = if (warning.isEmpty()) View.GONE else View.VISIBLE
                plan.warning.text = warning
            }
        }
        val header = Header(destination, value, today, count, busy, if (showCalendar) anchor else null,
            upcoming && app.selectedDate != null)
        if (surface.header == header) return
        val previous = surface.header
        surface.header = header
        if (!dayTab && !upcoming && previous?.tab == destination &&
            (destination != PlanTab.Inbox || previous.inboxCount == count)) return
        val headingArea = surface.headingArea
        val restoreDayFocus = surface.scroll.strip?.hasFocus() == true
        val toolbar = surface.toolbar
        val titleHeight = maxOf(dp(38), sp(headingSize) * 6 / 5)
        val dateHeight = maxOf(dp(18), sp(Design.metadata) * 13 / 10)
        val headerHeight = titleHeight + dateHeight
        toolbar.removeAllViews()
        toolbar.setPaddingRelative(if (dayTab || !compactHeight) dp(Design.mobileGutter) else 0, 0, 0, 0)
        headingArea.removeAllViews()
        headingArea.setPaddingRelative(dp(Design.mobileGutter), 0, 0, 0)
        if (!dayTab) {
            surface.scroll.strip = null
            val dateAction = upcoming && app.selectedDate == null
            toolbar.add(row().apply {
                if (compactHeight) square(pageBack(::back), Design.mobileTarget)
                add(textRow().apply {
                    val counted = destination == PlanTab.Inbox && count > 0
                    // Leave all three toolbar targets intact at 320dp and 2× text.
                    val minimum = if (dateAction) 12 else Design.metadata
                    addView(heading(destination.title, minimum).apply {
                        if (counted) {
                            // Leave room for the count even with a large font or a Back button.
                            val reserved = Design.mobileTarget * (if (compactHeight) 3 else 2) +
                                (if (compactHeight) 0 else Design.mobileGutter) + Design.controlGap
                            maxWidth = dp((resources.configuration.screenWidthDp - reserved).coerceAtLeast(0) * 3 / 5)
                        }
                    }, LinearLayout.LayoutParams(-2, headerHeight))
                    if (counted) {
                        add(label("$count open", Design.metadata, muted).apply {
                            maxLines = 1
                            ellipsize = TextUtils.TruncateAt.END
                            setAutoSizeTextTypeUniformWithConfiguration(11, 14, 1, TypedValue.COMPLEX_UNIT_SP)
                        }, 1f, 10)
                    }
                }, 1f)
                if (dateAction) {
                    val button = if (choosingDate) iconButton(R.drawable.clear, "Cancel", action = ::allUpcoming)
                        else iconButton(R.drawable.calendar, Design.chooseDate, action = ::openDatePicker)
                    button.tag = Design.chooseDate
                    square(button, Design.mobileTarget)
                }
            })
            if (showCalendar) calendarHeader(surface, busy, restoreDayFocus)
            return
        }
        (surface.goal.parent as? ViewGroup)?.removeView(surface.goal)
        toolbar.add(row().apply {
            add(column().apply {
                addView(heading("Today"), LinearLayout.LayoutParams(-2, titleHeight))
                val pattern = when {
                    resources.configuration.fontScale > 1.5f -> "MMM d"
                    resources.configuration.run { screenWidthDp < 350 || fontScale > 1.15f } -> "EEE, MMM d"
                    else -> "EEEE, MMM d"
                }
                addView(label(today.format(DateTimeFormatter.ofPattern(pattern)), 14, if (dark) ink else muted).apply {
                    maxLines = 1
                    setAutoSizeTextTypeUniformWithConfiguration(11, 14, 1, TypedValue.COMPLEX_UNIT_SP)
                    ellipsize = TextUtils.TruncateAt.END
                }, LinearLayout.LayoutParams(-2, dateHeight))
            }, 1f)
            square(surface.goal, Design.mobileTarget)
        })
    }

    private fun calendarHeader(surface: Pane, busy: Set<String>, restoreDayFocus: Boolean) {
        val page = anchor
        val headingArea = surface.headingArea
        val arrow = RotateDrawable().apply {
            drawable = icon(R.drawable.chevron, muted)
            toDegrees = 180f
        }
        val caption = page.format(DateTimeFormatter.ofPattern("MMMM uuuu"))
        val mode = textButton(caption, ink) {
            surface.scroll.strip?.settle(!monthOpen)
        }.apply {
            setCompoundDrawablesRelativeWithIntrinsicBounds(null, null, arrow, null)
            compoundDrawablePadding = dp(4)
            gravity = Gravity.CENTER_VERTICAL or Gravity.START
            pad(0, 0)
        }
        val previous = navigationButton("", forward = false, tint = muted) { surface.scroll.strip?.page(false) }
        val next = navigationButton("", forward = true, tint = muted) { surface.scroll.strip?.page(true) }
        fun describe(open: Boolean) {
            arrow.level = if (open) 10000 else 0
            mode.contentDescription = "$caption, " + if (open) Design.showWeek else Design.showMonth
            val range = if (open) "month" else "week"
            previous.describe("Previous $range")
            next.describe("Next $range")
        }
        describe(monthOpen)
        headingArea.add(row().apply {
            add(mode, 1f)
            square(previous, Design.mobileTarget)
            square(next, Design.mobileTarget)
        }, endGap = Design.mobileGutter)
        val calendar = WeekStrip(this, page, busy, monthOpen, {
            monthOpen = it
            describe(it)
        }, app.selectedDate, { date ->
            val focus = headingArea.findFocus()
            calendarPage = date.takeUnless { it == dateFor(PlanTab.Upcoming) }
            draw()
            if (focus === previous || focus === next) {
                headingArea.findViewWithTag<View>(focus.tag)?.requestFocus()
            }
        }, ::showDate)
        previous.tag = "calendar-previous"
        next.tag = "calendar-next"
        surface.scroll.strip = calendar
        headingArea.add(calendar, endGap = Design.mobileGutter)
        app.selectedDate?.let { day ->
            headingArea.add(selectedDateRow(day, LocalDate.now().year, ::allUpcoming), gap = 8, endGap = Design.mobileGutter)
        }
        if (restoreDayFocus) calendar.focusSelection()
    }

    private fun draw() {
        val state = app.view ?: return
        val wasShowingTimer = showingTimer
        val s = state.optJSONObject("session")
        val presentation = immersiveTimer
        presentation?.let { timer ->
            if (s == null || !unlocked || !timer.session.follows(s)) exitImmersive()
            else timer.bind(state, s)
        }
        if (requestedTimer != null && requestedTimer == s?.getString("id") && draft == null)
            expanded = true
        requestedTimer = null
        val changed = lastSession != s?.getString("id")
        if (changed && focusLayer.parent != null) {
            if (lifting) expanded = false
            lifting = false
            plan.player.resetTouch()
            focusLayer.cancelPull()
            focusSlide.reset()
            clearPreview()
        }
        val phaseChanged = lastPhase != s?.phase()
        // Update both players with the new phase ID without opening an expanded
        // timer behind an immersive presentation launched from the compact player.
        if (
            presentation == null &&
            changed &&
                lastSession != null &&
                s?.getBoolean("resting") == true &&
                hasWindowFocus() &&
                draft == null &&
                s.isNull("pause")
        ) {
            expanded = true
        }
        lastPhase = s?.phase()
        lastSession = s?.getString("id")
        val prompt = if (state.isNull("breakPrompt")) null else state.getString("breakPrompt")
        if (prompt != lastPrompt) {
            lastPrompt = prompt
            nextChoices = false
        }
        if (s == null) expanded = prompt != null
        showingTimer = expanded && prompt == null
        focusSlide.timerMotion = showingTimer
        updateBack()
        val switching = expanded != (focusLayer.parent != null)
        if (switching && expanded) plan.capture.blur()
        if (switching || wasShowingTimer != showingTimer || !expanded && plan.header == null) {
            systemBars()
            if (expanded) focusLayer.requestApplyInsets()
        }
        // Restore hardware-keyboard focus by action, never by caption or
        // position. A replacement session must not inherit a focused action.
        val action = if (switching || changed) null else pages.findFocus()?.tag as? TimerAction
        if (changed && s != null) undo.visibility = View.GONE
        if (switching) {
            undo.visibility = View.GONE
            plan.root.importantForAccessibility = if (expanded) View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
            plan.root.descendantFocusability = if (expanded) ViewGroup.FOCUS_BLOCK_DESCENDANTS
                else ViewGroup.FOCUS_BEFORE_DESCENDANTS
            if (expanded) {
                plan.pager.reset()
                pages.addView(focusLayer)
                focusLayer.requestApplyInsets()
            } else {
                pages.removeView(focusLayer)
                startBounds = null
                focusSlide.reset()
                plan.root.visibility = View.VISIBLE
            }
        }
        val priorClock = focusPanel.findViewWithTag<View>("session-clock")
        val timeChanged = !switching && !changed && showingTimer && focusScroll != null &&
            (priorClock != null) == focusPrefs.getBoolean(hideFocusDigits, false)
        val recenter = if (timeChanged && ValueAnimator.areAnimatorsEnabled()) PhoneMotion(focusPanel).apply {
            remember("session-caption", focusPanel.findViewWithTag("session-caption"))
        } else null
        val oldScroll = if (!switching && !changed) focusScroll?.scrollY ?: 0 else 0
        focusPanel.removeAllViews()
        focusScroll = null
        if (expanded) {
            val title = when {
                prompt != null -> Design.whatsNext
                checkNotNull(s).getBoolean("resting") -> Design.breakTitle
                else -> s.getString("title")
            }
            val slide = focusSlide
            focusPanel.background = if (showingTimer) {
                ColorDrawable(paper)
            } else {
                val radius = dp(Design.bannerRadius).toFloat()
                shape(card, 0).apply { cornerRadii = floatArrayOf(radius, radius, radius, radius, 0f, 0f, 0f, 0f) }
            }
            if (prompt != null) {
                val back = sheetAction(Design.backToPlan, ::back).apply { tag = TimerAction.Back }
                focusPanel.add(sheetHeader(title, back).apply {
                    setPadding(dp(Design.mobileGutter), dp(if (compactHeight) 6 else 14), dp(Design.mobileGutter), 0)
                })
            }
            val content = if (prompt != null)
                nextTask(state, ::startFocus) {
                    app.send(command("dismissBreak").put("target", prompt)) {
                        select(LocalDate.now())
                        edit()
                    }
                }
            else focusScreen(state, checkNotNull(s), title, phaseChanged && !switching && !changed, ::back)
            focusScroll = content
            insetFocusContent()
            focusPanel.addView(content, LinearLayout.LayoutParams(-1, 0, 1f))
            if (oldScroll > 0) content.post { if (content === focusScroll) content.scrollTo(0, oldScroll) }
            if (recenter != null) {
                recenter.moveAfterLayout { content.findViewWithTag(it) }
                content.findViewWithTag<View>("session-clock")?.revealControl(dp(6))
                content.findViewWithTag<View>("session-rail")?.revealControl()
            }
            if (!switching && !changed && (phaseChanged || timeChanged)) {
                content.findViewWithTag<View>("session-phase")?.revealControl(dp(4))
            }
            if (action != null) focusPanel.findViewWithTag<View>(action)?.requestFocus()
            if (switching) {
                if (lifting) slide.drag(1f, false)
                else if (pages.isLaidOut) slide.enter(::clearPreview) else {
                    slide.reset()
                    clearPreview()
                }
            } else if (changed && immersiveTimer == null) content.arrive()
            else if (showingTimer && plan.root.visibility == View.VISIBLE && startBounds == null) {
                // Keep both measured endpoints on the same revision during a remote pause or edit.
                renderPlan(plan, state, s, tab, selected)
                focusPanel.place(focusPanel.opening)
            }
            restorePreferences()
            restoreEditor()
            deliverCapture()
            return
        }
        renderPlan(plan, state, s, tab, selected, changed, switching, phaseChanged)
        if (suggestAnytime) {
            suggestAnytime = false
            morningTask(state)?.let {
                plan.current.day.list.findViewWithTag<View>(it.getString("id"))?.let(::highlight)
            }
        }
        if (action != null) plan.root.findViewWithTag<View>(action)?.requestFocus()
        restorePreferences()
        pendingQuery?.let {
            pendingQuery = null
            findTask(it)
        }
        restoreEditor()
        pendingDuration?.let {
            pendingDuration = null
            if (s == null) quickDuration(it)
        }
        if (restoreSuggestions) {
            restoreSuggestions = false
            Suggestions(this).show()
        }
        deliverCapture()
        scheduleUpdate()
    }

    private fun renderPlan(
        surface: Plan,
        state: JSONObject,
        s: JSONObject?,
        destination: PlanTab,
        value: LocalDate,
        changed: Boolean = false,
        switching: Boolean = false,
        phaseChanged: Boolean = false,
    ) {
        val pane = surface.pane(destination)
        val switchedTab = pane.scroll !== surface.pager.getChildAt(0)
        val moved = switchedTab || destination == PlanTab.Day && pane.header?.date != value
        if (moved || changed) surface.undo.visibility = View.GONE
        if (!switchedTab && moved) {
            surface.pendingScroll = null
            surface.scroll.scrollTo(0, 0)
        }
        val returnToCapture = surface.actions.visibility == View.GONE && changed && !switching && s == null
        surface.root.captureAvailable = s == null || surface.capture.field.hasFocus()
        // A tab switch on the same published snapshot only changes where Add
        // goes. Leave the clock, ring and keyboard targets attached.
        if (s !== surface.playerSession ||
            surface.clock?.let { it.hideDigits != focusPrefs.getBoolean(hideFocusDigits, false) } == true) {
            surface.player.removeAllViews()
            surface.clock = null
            surface.playerSession = s
        }
        if (s != null && surface.clock == null) {
            val active = s.takeUnless { it.getBoolean("resting") }?.let { session ->
                state.tasks().find { it.getString("id") == session.optString("task") && !it.getBoolean("done") }
            }
            val clock = SessionClock(this, state, s, compact = active == null)
            surface.clock = clock
            val entering = switching || changed
            if (active != null) {
                surface.player.addView(currentTask(active, s, clock, ::expandTimer, { edit(active) }, ::addTask))
            } else {
                surface.player.addView(timer(state, s, clock, phaseChanged && !entering, ::addTask, ::expandTimer))
            }
            if (changed && !switching && immersiveTimer == null) surface.player.revealControl(dp(10))
            if (phaseChanged && !entering && active != null) {
                surface.player.findViewWithTag<View>("session-phase")?.revealControl(dp(3))
            }
        } else if (s != null) {
            surface.clock?.onGoal = null
            surface.clock?.onTick = null
        }
        renderPane(pane, state, value, !moved && !switching && !changed)
        if (!switchedTab) surface.bindCapture(destination, refresh = true)
        surface.pager.show(destination, pane.scroll, !expanded && !switching && currentPage == null)
        if (returnToCapture && surface.actions.visibility == View.VISIBLE && surface.pager.childCount == 1)
            surface.actions.revealControl(dp(10))
    }

    private fun renderPane(surface: Pane, state: JSONObject, value: LocalDate, animate: Boolean) {
        val destination = surface.destination
        if (destination == PlanTab.Upcoming) {
            val overview = app.selectedDate == null
            surface.day.list.visibility = if (overview) View.GONE else View.VISIBLE
            surface.upcoming.body.visibility = if (overview && !choosingDate) View.VISIBLE else View.GONE
        }
        if (destination == PlanTab.Day || destination == PlanTab.Inbox ||
            destination == PlanTab.Upcoming && app.selectedDate != null) {
            renderDay(surface, state, destination == PlanTab.Inbox, value, animate)
        } else {
            val all = state.tasks()
            header(surface, destination, state, value, all)
            if (destination == PlanTab.Upcoming) {
                if (choosingDate) return
                val active = state.optJSONObject("session")?.takeUnless { it.getBoolean("resting") }
                surface.upcoming.bind(all, active?.optString("task")?.takeIf { it.isNotEmpty() })
            } else plan.progress.value.bind()
        }
    }

    private fun renderDay(
        surface: Pane,
        state: JSONObject,
        inbox: Boolean,
        value: LocalDate,
        animate: Boolean = false,
    ) {
        val content = surface.day
        val s = state.optJSONObject("session")
        val day = if (inbox) "" else value.toString()
        val all = state.tasks()
        val planning = surface.destination == PlanTab.Upcoming
        val series = if (!planning) emptyList()
            else all.filter { !it.getBoolean("done") && it.getString("repeat") != "none" }
        val repeats =
            if (series.isEmpty()) null
            else Engine.run(command("occurrences").put("day", day).put("tasks", JSONArray(series)))
        fun projected(key: String): Set<String> {
            val values = repeats?.optJSONArray(key) ?: return emptySet()
            return (0 until values.length()).mapTo(hashSetOf()) { values.getString(it) }
        }
        val previews = if (value <= LocalDate.now()) emptySet() else projected("ids")
        val log = if (inbox) null else dayLog(value)
        val goal = state.optInt("goal")
        surface.clock?.onGoal = null
        surface.goal.visibility = View.GONE
        surface.goalText = ""
        if (!planning && log != null && value == LocalDate.now() && goal > 0) {
            surface.goal.visibility = View.VISIBLE
            fun progress(now: Long) {
                val delta = (minOf(now, log.getLong("until")) - log.getLong("asOf")).coerceAtLeast(0)
                val elapsed = log.getLong("total") + delta
                val minutes = elapsed / 60000
                surface.goalRing.progress = (elapsed / (goal * 60000f)).coerceIn(0f, 1f)
                val caption = "$minutes / $goal min focused"
                if (surface.goalText != caption) {
                    surface.goalText = caption
                    surface.goal.contentDescription = "Daily goal: $minutes of $goal minutes focused"
                    surface.goal.tooltipText = caption
                }
            }
            progress(0)
            if (s != null && s.isNull("pause") && !s.getBoolean("resting") && !s.optBoolean("preparing"))
                surface.clock?.onGoal = ::progress
        }
        val completed = log?.optJSONArray("completed")
        val tasks =
            all.filter {
                    val d = it.getString("day")
                    d == day ||
                        it.getString("id") in previews ||
                        (!inbox && !planning &&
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
        val scheduled = items.filter { it.getString("day") >= day || it.getString("id") in previews || it.getBoolean("done") }
        val open = scheduled.filterNot { it.getBoolean("done") }
        val count = when {
            open.size != scheduled.size -> "${scheduled.size - open.size} of ${scheduled.size} completed"
            scheduled.size == 1 -> "1 task"
            else -> "${scheduled.size} tasks"
        }
        val estimate = open.sumOf { it.getInt("minutes") }
        surface.totals = if (estimate > 0) "$count · ${plannedDuration(estimate)} estimated" else count
        header(surface, surface.destination, state, value, all)
        val empty = !inbox && items.isEmpty() && (s == null || planning)
        if (empty) {
            collapsedFinishedDay = null
            content.list.gravity = Gravity.CENTER_VERTICAL
            val key = value to (log?.optLong("total") ?: 0L)
            if (content.emptyState == key) {
                content.list.findViewWithTag<TextView>("day-start")?.text = startLabel()
                return
            }
            content.emptyState = key
            content.layout = null
            content.sections.clear()
            content.rowCache.clear()
            content.list.removeAllViews()
            if (planning) {
                val date = value.format(DateTimeFormatter.ofPattern("MMM d"))
                content.list.add(label("Nothing planned for $date", Design.taskTitle, muted).apply {
                    gravity = Gravity.CENTER
                }, gap = 16)
                if (key.second > 0) content.list.add(label(
                    "Focused ${android.text.format.DateUtils.formatElapsedTime(key.second / 1000)}",
                    Design.metadata, muted).apply { gravity = Gravity.CENTER }, gap = 6)
            } else content.list.add(dayState(saved = key.second), gap = if (compactHeight) 0 else 16)
        } else {
            content.emptyState = null
            showList(content, inbox, value, items, s, animate, previews, log, surface.clock, planning)
        }
    }

    private fun startLabel() = if (defaultCountUp) "Start stopwatch" else "Start ${focusDefault.minutes(null)} min"

    private fun dayState(finishedMinutes: Int? = null, saved: Long = 0) =
        column().apply {
            gravity = Gravity.CENTER
            pad(0, if (compactHeight) 0 else if (finishedMinutes == null) 22 else 10)
            if (!compactHeight) addView(Desk(this@Agenda, finishedMinutes != null), LinearLayout.LayoutParams(-2, -2))
            val title = if (finishedMinutes == null) Design.emptyDay else Design.allDone
            add(label(title, Design.emptyTitle).apply { gravity = Gravity.CENTER }, gap = if (compactHeight) 0 else 16)
            if (finishedMinutes == null) {
                if (saved > 0) add(label("Focused ${android.text.format.DateUtils.formatElapsedTime(saved / 1000)}",
                    15, muted).apply { gravity = Gravity.CENTER }, gap = 6)
                addView(button(startLabel(), card, accent) {
                    startTimer(preferredStart(null), "")
                }.apply {
                    tag = "day-start"
                    leading(R.drawable.play_solid, accent)
                    pad(18, 8)
                }, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(14) })
            } else if (finishedMinutes > 0) {
                add(label("${durationText(finishedMinutes)} focused", 15, muted).apply { gravity = Gravity.CENTER }, gap = 6)
            }
        }

    private fun expandTimer() {
        expanded = true
        draw()
    }

    private fun liftTimer(progress: Float) {
        if (currentPage != null || !ValueAnimator.areAnimatorsEnabled()) return
        if (!lifting) {
            if (expanded || lastSession == null) return
            lifting = true
            expandTimer()
        }
        focusSlide.drag(1f - progress, false)
    }

    private fun releaseTimer(open: Boolean, speed: Float) {
        if (!lifting) {
            if (open && !expanded && currentPage == null && lastSession != null) expandTimer()
            return
        }
        lifting = false
        focusSlide.releaseVelocity = -speed
        if (open) focusSlide.restore(::clearPreview) else leavePage()
    }

    internal fun startTimer(request: JSONObject, id: String) {
        if (startingTask != null) return
        startingTask = id
        app.send(request, failure = {
            startingTask = null
            if (app.listener === observe) {
                draw()
                // Keep a stale switch warning on the plan it describes.
                // A queued system toast can appear over the next successful start.
                if (!expanded) notice(it) else app.message(it)
            } else app.message(it)
        }) {
            startingTask = null
            if (isDestroyed || isFinishing || app.listener !== observe) return@send
            val session = app.view?.optJSONObject("session")
            if (session != null && !session.getBoolean("resting") && session.getString("task") == id) {
                if (id.isNotEmpty() && !expanded && plan.player.childCount == 0 && ValueAnimator.areAnimatorsEnabled()) {
                    val row = plan.current.day.list.findViewWithTag<View>(id)
                    if (row != null && row.isShown && row.width > 0) {
                        val rect = android.graphics.Rect(0, 0, row.width, row.height)
                        pages.offsetDescendantRectToMyCoords(row, rect)
                        if (rect.intersect(0, 0, pages.width, pages.height)) startBounds = rect
                    }
                }
                expandTimer()
                requestAlerts()
            } else draw()
        }
    }

    internal fun startFocus(task: JSONObject) {
        focusWith(task, preferredStart(task))
    }

    internal fun focusWith(task: JSONObject, request: JSONObject) {
        val previous = app.view?.optJSONObject("session")
        fun start() {
            if (previous != null) request.put("op","switch").put("previous", previous.getString("id"))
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

    private fun showList(
        surface: Day,
        inbox: Boolean,
        selected: LocalDate,
        tasks: List<JSONObject>,
        session: JSONObject?,
        animate: Boolean,
        previews: Set<String>,
        log: JSONObject?,
        clock: SessionClock?,
        planning: Boolean,
    ) {
        val list = surface.list
        val rowCache = surface.rowCache
        val keys = hashSetOf<String>()
        val day = if (inbox) "" else selected.toString()
        val open = tasks.filterNot { it.getBoolean("done") }
        val allDone = !inbox && tasks.isNotEmpty() && open.isEmpty()
        val previous = surface.layout
        if (!inbox && (!allDone || collapsedFinishedDay != day)) collapsedFinishedDay = null
        if (!planning && allDone && previous?.day == day && !previous.allDone) {
            val pane = plan.pane(PlanTab.Day)
            pane.pendingScroll = null
            pane.scroll.scrollTo(0, 0)
        }
        val collapsed = when {
            inbox -> inboxFolded
            allDone -> collapsedFinishedDay == day
            else -> folded
        }
        val finishedMinutes = if (!planning && allDone && session == null) {
            (((log?.optLong("total") ?: 0L) + 30_000L) / 60_000L).toInt()
        } else null
        list.gravity = if (inbox && tasks.isEmpty()) Gravity.CENTER_VERTICAL else Gravity.TOP
        // Task versions change with every edit. A timer-only update needs
        // neither new section headers nor a detach/attach of every other row.
        val done = tasks.size - open.size
        val active = session?.takeUnless { it.getBoolean("resting") }?.optString("task")?.takeIf { it.isNotEmpty() }
        val today = LocalDate.now()
        val next = if (session == null && !inbox && !planning) {
            val candidates = open.filter { it.getString("id") !in previews && it.getString("day") == day }
            val pick = if (selected == today && candidates.size > 1) suggestedFocus().optString("task") else null
            (candidates.find { it.getString("id") == pick } ?: candidates.firstOrNull())?.getString("id")
        } else null
        val layout = ListLayout(day, selected, today, collapsed, active, next, allDone, done, finishedMinutes, previews,
            tasks.map { it.getString("id") to it.getString("version") })
        val rebuild = layout != surface.layout
        val moves = if (rebuild && animate && previous?.day == day && list.isShown &&
            ValueAnimator.areAnimatorsEnabled()) PhoneMotion(list).apply {
            for (row in rowCache.values) remember(row.task.getString("id"), row.view)
        } else null
        if (rebuild) {
            // Keep Pip in place when the user folds or unfolds the rows.
            if (finishedMinutes != null && previous?.day == day && previous.finishedMinutes == finishedMinutes) {
                list.removeViews(1, list.childCount - 1)
            } else {
                list.removeAllViews()
                if (finishedMinutes != null) list.add(dayState(finishedMinutes), gap = 16)
            }
            surface.sections.clear()
            if (surface.layout?.today != layout.today) rowCache.clear()
            surface.layout = layout
        }
        val groups = tasks.filterNot { it.getString("id") == active && active !in previews }.groupBy {
            when {
                it.getString("id") == next -> Design.nextUp
                it.getBoolean("done") -> "Completed"
                it.getString("day") < day && it.getString("id") !in previews -> Design.overdue
                inbox -> Design.inbox
                it.isNull("minute") -> "Anytime"
                else -> "Schedule"
            }
        }
        if (rebuild && inbox && tasks.isEmpty()) {
            list.add(
                column().apply {
                    pad(0, 16)
                    square(symbol(R.drawable.inbox, muted).apply {
                        background = shape(card, 32)
                        pad(14)
                    }, 62)
                    add(label(Design.emptyInbox, Design.emptyTitle).apply { gravity = Gravity.CENTER }, gap = 16)
                    add(label(Design.inboxHint, 15, muted).apply { gravity = Gravity.CENTER }, gap = 8)
                },
                gap = 12,
            )
        }
        val times = mutableMapOf<String, JSONObject>()
        log?.optJSONArray("entries")?.let { entries ->
            for (i in 0 until entries.length()) {
                val entry = entries.getJSONObject(i)
                times[entry.getString("task")] = entry
            }
        }
        val dense = denseRows
        val mixedSchedule = "Anytime" in groups && "Schedule" in groups
        for (heading in listOf(Design.nextUp, Design.overdue, "Schedule", "Anytime", Design.inbox, "Completed")) {
            val items = groups[heading] ?: continue
            val completed = heading == "Completed"
            if (rebuild && heading == Design.overdue) {
                list.add(label("$heading · ${items.size}", Design.sectionTitle, danger).apply {
                    if (Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
                }, gap = if (dense) 8 else 18)
            } else if (rebuild && (completed || mixedSchedule && (heading == "Anytime" || heading == "Schedule")))
                list.add(
                    row().apply {
                        add(
                            textRow().apply {
                                add(
                                    label(
                                        heading,
                                        Design.sectionTitle,
                                        muted,
                                    )
                                )
                                add(label("${items.size}", 14, muted), gap = 8)
                            }
                        )
                        if (completed) {
                            addView(Space(this@Agenda), LinearLayout.LayoutParams(0, 1, 1f))
                            square(
                                symbol(R.drawable.chevron, muted).apply {
                                    rotation = if (collapsed) -90f else 0f
                                },
                                Design.mobileIcon,
                            )
                            contentDescription = if (collapsed) "Show completed tasks" else "Hide completed tasks"
                            actionTarget(radius = 12) {
                                when {
                                    inbox -> inboxFolded = !inboxFolded
                                    allDone -> collapsedFinishedDay = if (collapsed) null else day
                                    else -> folded = !folded
                                }
                                draw()
                            }
                        }
                    },
                    gap = if (dense) 2 else if (completed) 8 else 22,
                )
            if (completed && collapsed) continue
            val group = surface.sections.getOrPut(heading) { column().apply { clipChildren = false } }
            for ((index, task) in items.withIndex()) {
                val id = task.getString("id")
                val preview = id in previews
                val entry = times[id]
                val key =
                    "${entry != null}:$id:${task.getString("version")}:$inbox:$selected:$preview"
                keys.add(key)
                val item =
                    rowCache.getOrPut(key) {
                        taskRow(task, preview, inbox, selected, entry != null).also {
                            if (animate) it.view.arrive()
                        }
                    }
                item.bind(
                    switching = session != null, primary = id == next,
                    first = index == 0, last = index == items.lastIndex,
                )
                if (entry != null && log != null) item.work?.bindWork(entry, log, clock)
                if (group.getChildAt(index) === item.view) continue
                (item.view.parent as? ViewGroup)?.removeView(item.view)
                if (!rebuild) group.removeViewAt(index)
                group.addView(item.view, index, LinearLayout.LayoutParams(-1, -2).apply {
                    if (index > 0) topMargin = dp(Design.rowGap)
                })
            }
            if (rebuild) list.add(group, gap = when {
                completed -> 0
                heading == Design.overdue -> if (dense) 6 else 8
                active != null && list.childCount == 0 -> 8
                compactHeight -> 4
                dense -> 8
                list.childCount == 0 -> 18
                list.childCount == 1 && next != null -> 12
                else -> 10
            })
        }
        // Untitled work and work on tasks since removed or rescheduled still count.
        for (task in tasks) times.remove(task.getString("id"))
        if (active != null) times.remove(active)
        if (session != null && focusPrefs.getBoolean(hideFocusDigits, false)) times.remove(session.optString("task"))
        val extra = surface.summary
        if (rebuild) list.add(extra, gap = 12)
        extra.removeAllViews()
        val showExtra = times.isNotEmpty() && (!collapsed || tasks.size == open.size || session != null)
        extra.visibility = if (showExtra) View.VISIBLE else View.GONE
        if (showExtra && log != null) extra.addView(column().apply {
            for (entry in times.values) add(row().apply {
                add(label(entry.getString("title"), Design.taskTitle), 1f)
                add(label("", Design.metadata, muted).apply { bindWork(entry, log, clock) })
            }, gap = 8)
        })
        rowCache.keys.retainAll(keys)
        if (moves != null) {
            val rows = rowCache.values.associate { it.task.getString("id") to it.view }
            moves.moveAfterLayout(rows::get)
        }
    }

    private val denseRows get() = resources.configuration.run { screenWidthDp < 350 || fontScale > 1.15f }

    private inner class TaskRow(
        val view: View, val task: JSONObject, val title: TextView, val caption: PairedCaption,
        val play: ImageButton?, val work: TextView?, val metadata: TextView?,
        val completion: CompletionButton?, val resume: TextView?,
    ) {
        private var style: RowStyle? = null

        fun bind(switching: Boolean, primary: Boolean, first: Boolean, last: Boolean) {
            val mode = if (primary) focusDefault else null
            val next = RowStyle(mode, switching, first, last)
            if (style == next) return
            val previous = style
            style = next
            val feature = primary && !compactHeight
            view.background = if (primary) featuredSurface() else TaskSurface(this@Agenda, first, last)
            view.minimumHeight = if (feature) dp(if (denseRows) 92 else 108)
                else taskRowHeight(metadata != null || work != null || task.optString("resumeNote").isNotBlank())
            if (play == null) return
            val dense = denseRows
            val inset = if (dense) (if (feature) 5 else 1) else if (feature) 10 else 4
            view.setPaddingRelative(dp(4), dp(inset), dp(inset), dp(inset))
            // A cached row can gain or lose Up next when a timer starts or a
            // suggestion changes. Restore every foreground on the same views.
            if (primary != (previous?.mode != null)) {
                val detail = if (primary) Design.featuredDetail(dark) else Design.taskDetail(dark)
                val outline = if (primary) Design.featuredSignal(dark) else accent
                title.setTextColor(if (primary) Design.featuredInk(dark) else ink)
                metadata?.setTextColor(detail)
                work?.setTextColor(detail)
                resume?.setTextColor(if (primary) detail else muted)
                completion?.ring?.setTint(if (primary) detail else muted)
                completion?.buttonFocus(outline)
                (title.parent as View).buttonFocus(outline, 12)
                play.buttonFocus(outline)
            }
            val minutes = when (mode) {
                null, FocusDefault.CountUp -> 0
                else -> mode.minutes(task)
            }
            val timing = when {
                minutes == 0 -> FocusDefault.CountUp.label
                task.optInt("minutes") != minutes -> "${if (dense) plannedDuration(minutes) else durationText(minutes)} timer"
                else -> durationText(minutes)
            }
            caption.visibility = if (primary) View.VISIBLE else View.GONE
            if (primary) caption.bind(Design.nextUp, if (dense) " · " else "  ·  ",
                if (dense && minutes > 0) plannedDuration(minutes) else timing)
            title.paint.isFakeBoldText = feature
            title.textSize = if (feature && !dense) 21f else Design.mobileTaskTitle.toFloat()
            if (metadata != null && (primary || previous?.mode != null)) {
                metadata.showDetails(taskDetails(task, false), task, if (primary) minutes else null)
                metadata.visibility = if (metadata.text.isBlank()) View.GONE else View.VISIBLE
            }
            bindTaskPlay(play, title.text, switching, if (primary) timing else null, dense)
        }
    }

    private data class RowStyle(val mode: FocusDefault?, val switching: Boolean, val first: Boolean, val last: Boolean)

    private fun taskRow(t: JSONObject, preview: Boolean,
                        inbox: Boolean, selected: LocalDate, worked: Boolean): TaskRow {
        val title = t.getString("title")
        var play: ImageButton? = null
        var completion: CompletionButton? = null
        var resume: TextView? = null
        val titleLabel = label(title, Design.mobileTaskTitle, if (t.getBoolean("done")) muted else ink)
        val caption = PairedCaption(this, Design.featuredSignal(dark)).apply {
            paint.isFakeBoldText = true
            setPadding(0, 0, 0, dp(if (compactHeight) 2 else 4))
            visibility = View.GONE
        }
        var metadata: TextView? = null
        val work = if (worked) label("", Design.metadata, Design.taskDetail(dark)) else null
        val view = row().apply {
            tag = t.getString("id")
            val done = t.getBoolean("done")
            val archived = t.getString("id").startsWith("history:")
            fun viewSeries() = select(LocalDate.parse(t.getString("day")))
            pad(4, 4)
            val toggle = if (preview)
                iconButton(R.drawable.repeat, "View next open $title", fg = muted, action = ::viewSeries)
            else CompletionButton(this@Agenda, title, done) {
                if (done) confirmReopen(t) else complete(t)
            }.also { completion = it }
            square(toggle, Design.mobileTarget)
            val overdue = !inbox && !done && !preview && t.getString("day") < selected.toString()
            add(
                taskBody(title, preview, denseRows) {
                    if (preview) viewSeries()
                    else if (!archived) edit(t)
                    else series(t)?.let { edit(it) } ?: notice("This series is no longer available.")
                }.apply {
                    add(caption)
                    add(
                        titleLabel.apply {
                            setLineSpacing(dp(2).toFloat(), 1f)
                            maxLines = 3
                            ellipsize = TextUtils.TruncateAt.END
                            if (done)
                                paintFlags =
                                    paintFlags or android.graphics.Paint.STRIKE_THRU_TEXT_FLAG
                        }
                    )
                    if (!done) {
                        val note = t.optString("resumeNote")
                        if (note.isNotBlank() && !preview) add(label(note, Design.metadata, muted).apply {
                            addOnAttachStateChangeListener(privateContent)
                            resume = this
                            maxLines = 2
                            ellipsize = TextUtils.TruncateAt.END
                        }, gap = 4)
                        val info = label("", Design.metadata, Design.taskDetail(dark))
                        info.showDetails(taskDetails(t, overdue, preview), t, overdueOn = if (overdue) selected else null)
                        if (info.text.isNotBlank()) {
                            metadata = info
                            add(info, gap = 4)
                        }
                    }
                    if (work != null) add(work, gap = 4)
                },
                1f,
                gap = 4,
            )
            if (overdue) {
                square(iconButton(R.drawable.schedule, "${Design.moveToToday}: $title", fg = accent) {
                    app.scheduleToday(t) { restore ->
                        if (app.listener === observe) notice(Design.movedToToday, "Undo") {
                            app.send(restore)
                        }
                    }
                }, Design.mobileTarget)
            }
            if (preview)
                add(textButton(Design.viewTask, action = ::viewSeries).apply {
                    contentDescription = "${Design.viewTask}: $title"
                    pad(Design.controlGap, 6)
                })
            else if (!done) {
                val start = taskPlayButton({ startFocus(t) }) { quickDuration(taskId = t.getString("id"), opener = it) }
                play = start
                if (inbox) {
                    val target = if (selected == LocalDate.now()) "Today"
                        else selected.format(DateTimeFormatter.ofPattern("MMM d"))
                    add(inboxActions(title, target, start) { schedule(t, selected) }, gap = 4)
                } else square(start, Design.mobileTarget, 4)
            }
        }
        return TaskRow(view, t, titleLabel, caption, play, work, metadata, completion, resume)
    }

    private fun TextView.showDetails(summary: String, task: JSONObject, focusMinutes: Int? = null,
                                     overdueOn: LocalDate? = null) {
        val estimate = task.optInt("minutes")
        val brief = summary.split(" · ").mapNotNull {
            when {
                it == "Anytime" || it == "Notes" -> null
                focusMinutes == null || it != "$estimate min" -> it
                focusMinutes == estimate -> null
                else -> "$it planned"
            }
        }.joinToString(" · ").removeSuffix(" subtasks").removeSuffix(" subtask")
        contentDescription = if (overdueOn == null) summary else "${Design.overdue} · $summary"
        val hasNotes = task.optString("notes").isNotBlank()
        if (overdueOn == null && !hasNotes) {
            text = brief
            return
        }
        val line = SpannableStringBuilder(brief)
        if (overdueOn != null) {
            val due = LocalDate.parse(task.getString("day"))
            val date = when {
                due == overdueOn.minusDays(1) -> Design.yesterday
                due.year == overdueOn.year -> due.format(DateTimeFormatter.ofPattern("MMM d"))
                else -> brief.substringBefore(" · ")
            }
            line.replace(0, brief.substringBefore(" · ").length, date)
            line.setSpan(ForegroundColorSpan(danger), 0, date.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        if (hasNotes) {
            val note = icon(R.drawable.note, currentTextColor)
            val size = textSize.toInt() + dp(1)
            note.setBounds(0, 0, size, size)
            val align = if (Build.VERSION.SDK_INT >= 29) ImageSpan.ALIGN_CENTER else ImageSpan.ALIGN_BOTTOM
            if (line.isNotEmpty()) line.append("  ")
            line.append("\uFFFC")
            line.setSpan(ImageSpan(note, align), line.length - 1, line.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        text = line
    }

    private fun requestReminderAlerts(state: JSONObject) {
        if (Build.VERSION.SDK_INT < 33 || getPreferences(MODE_PRIVATE).getBoolean("asked", false)) return
        val minute = state.getInt("reminder")
        val today = LocalDate.now().toString()
        val now = java.time.LocalTime.now().toSecondOfDay() / 60
        if (minute >= 0 && state.getJSONObject("anytime").keys().asSequence().any {
            it > today || (it == today && minute > now)
        }) requestAlerts()
    }

    internal fun requestAlerts(): Boolean {
        if (
            Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                    PackageManager.PERMISSION_GRANTED &&
                !getPreferences(MODE_PRIVATE).getBoolean("asked", false)
        ) {
            getPreferences(MODE_PRIVATE).edit().putBoolean("asked", true).apply()
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
            return true
        }
        return false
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
            // Let people schedule several tasks without bouncing back to the day after each tap.
            if (inbox && app.view?.tasks()?.none { it.getString("day").isEmpty() && !it.getBoolean("done") } == true)
                showTab(PlanTab.Day)
            val label =
                if (target == LocalDate.now()) "Today"
                else target.format(DateTimeFormatter.ofPattern("MMM d"))
            val original = JSONObject(updated.toString()).put("day", "")
            notice("Added to $label", "Undo") {
                app.send(command("save").put("task", original)) { if (!inbox) showTab(PlanTab.Inbox) }
            }
        }
    }

    private fun series(task: JSONObject) =
        app.view?.tasks()?.firstOrNull { it.getString("id") == task.optString("series") }

    private fun confirmReopen(task: JSONObject) {
        undo.visibility = View.GONE
        prompt(Design.undoCompletion)
            .setMessage(task.getString("title"))
            .setNegativeButton("Cancel", null)
            .setPositiveButton("Undo") { _, _ ->
                val id = task.getString("id")
                val next = series(task)
                if (!id.startsWith("history:")) complete(task)
                else if (next != null && id == "history:" + next.getString("version") &&
                    app.view?.optJSONObject("repeatUndo")?.has(next.getString("id")) == true
                ) taskAction("undoRepeat", next)
                else notice(Design.repeatChanged)
            }.present()
    }

    fun complete(t: JSONObject, sessionId: String? = null) {
        val done = t.getBoolean("done")
        undo.visibility = View.GONE
        val op = if (sessionId == null) "done" else "finish"
        taskAction(op, t, target = sessionId ?: t.getString("id")) {
            if (done || app.listener !== observe) return@taskAction
            val updated =
                app.view?.tasks()?.find { it.getString("id") == t.getString("id") }
                    ?: return@taskAction
            if (t.getString("repeat") == "none" && !updated.getBoolean("done")) return@taskAction
            if (hasWindowFocus()) window.decorView.performHapticFeedback(
                if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY
            )
            if (expanded) return@taskAction
            if (t.getString("repeat") != "none") {
                val reversible = app.view?.optJSONObject("repeatUndo")?.optString(t.getString("id")) ==
                    t.getString("version")
                showDestination(updated.getString("day"), true, updated.takeIf { reversible })
            } else notice("Task completed", "Undo", completed = true) { complete(updated) }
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
        notice(if (recurring) "Next: $target" else "Saved to $target", "View", undoRepeat, completed = recurring) {
            if (day.isEmpty()) showTab(PlanTab.Inbox) else select(LocalDate.parse(day))
        }
    }

    internal fun notice(
        message: String,
        action: String? = null,
        undoRepeat: JSONObject? = null,
        completed: Boolean = false,
        click: () -> Unit = {},
    ) {
        undo.removeCallbacks(dismissUndo)
        undo.removeAllViews()
        undo.background = floatingSurface(secondary, Design.cardRadius, 222)
        val stacked = undoRepeat != null &&
            (resources.configuration.screenWidthDp < 360 || resources.configuration.fontScale > 1.15f)
        undo.orientation = if (stacked) LinearLayout.VERTICAL else LinearLayout.HORIZONTAL
        undo.setPadding(dp(16), dp(if (stacked) 12 else 4), dp(12), dp(4))
        undo.minimumHeight = dp(Design.mobileTarget)
        undo.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        val text = label(message, 15, ink)
        if (completed) {
            val mark = ImageView(this).apply {
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                background = shape(accent, Design.mobileIcon / 2)
                setImageDrawable(icon(R.drawable.check, paper))
                if (ValueAnimator.areAnimatorsEnabled()) {
                    scaleX = .55f
                    scaleY = .55f
                    animate().scaleX(1f).scaleY(1f).setDuration(Design.arrivalMs.toLong())
                        .setInterpolator(android.view.animation.OvershootInterpolator(1.2f)).start()
                }
            }
            undo.add(row().apply {
                square(mark, Design.mobileIcon)
                add(text, 1f, Design.controlGap)
            }, if (stacked) 0f else 1f)
        } else undo.add(text, if (stacked) 0f else 1f)
        val actions = if (stacked) row().apply { gravity = Gravity.END } else undo
        if (action != null) {
            actions.add(textButton(action) {
                undo.visibility = View.GONE
                click()
            })
        }
        if (undoRepeat != null) {
            actions.add(textButton("Undo") {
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
