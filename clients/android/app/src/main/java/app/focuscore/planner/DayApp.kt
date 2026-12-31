package app.focuscore.planner

import android.app.*
import android.appwidget.*
import android.content.*
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.*
import android.view.View
import android.widget.RemoteViews
import android.widget.Toast
import java.time.LocalDate
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import org.json.JSONObject

object Engine {
    init {
        System.loadLibrary("planner_engine")
    }

    external fun call(input: String): String

    fun run(cmd: JSONObject) = JSONObject(call(cmd.toString()))
}

fun command(op: String) = JSONObject().put("op", op).put("today", LocalDate.now().toString())

fun JSONObject.tasks() = getJSONArray("tasks").let { a -> List(a.length()) { a.getJSONObject(it) } }

internal val JSONObject.countUp get() = optBoolean("countUp")

// The engine shifts start on resume. Always use that synced anchor, including
// after process death; "since" only covers the most recent history span.
internal val JSONObject.clockAnchor get() = getLong(if (countUp || optBoolean("preparing")) "start" else "end")

internal fun clockMillis(anchor: Long, now: Long, countUp: Boolean) =
    (if (countUp) now - anchor else anchor - now).coerceAtLeast(0)

internal fun clockSeconds(ms: Long, countUp: Boolean) = if (countUp) ms / 1000 else (ms + 999) / 1000

fun JSONObject.remaining(s: JSONObject) =
    clockMillis(s.clockAnchor, s.optLong("pause", System.currentTimeMillis() + getLong("offset")), s.countUp)

internal fun JSONObject.pausedPreparationLabel() =
    if (getBoolean("resting")) "Paused before break" else "Paused before focus"

fun JSONObject.phase() =
    when {
        !isNull("pause") && optBoolean("preparing") -> pausedPreparationLabel()
        !isNull("pause") -> Design.paused
        optBoolean("preparing") -> if (getBoolean("resting")) Design.breakIn else Design.focusIn
        getBoolean("resting") -> Design.onBreak
        countUp -> "Counting up"
        else -> Design.focusing
    }

internal fun Context.notificationsAllowed(manager: NotificationManager) =
    (Build.VERSION.SDK_INT < 33 ||
        checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
        manager.areNotificationsEnabled()

internal fun Context.timerImportance(): Int {
    val manager = getSystemService(NotificationManager::class.java)
    if (!notificationsAllowed(manager)) return NotificationManager.IMPORTANCE_NONE
    return manager.getNotificationChannel("timer")?.importance ?: NotificationManager.IMPORTANCE_NONE
}

class DayApp : Application() {
    val main = Handler(Looper.getMainLooper())
    internal val reminders by lazy { AnytimeReminders(this) }
    internal val quiet by lazy { QuietFocus(this) }
    internal val syncRecovery by lazy { SyncRecovery(this) }
    private val io = Executors.newSingleThreadExecutor()
    internal var pendingCommands = 0
        private set
    var view: JSONObject? = null
    var listener: ((JSONObject) -> Unit)? = null
    internal var lockListener: ((JSONObject) -> Unit)? = null
    var openingChanged: (() -> Unit)? = null
    var openError: String? = null
        private set
    var agendaFocused = false
    // System Back can finish the root activity even while the app stays alive.
    var selectedDate: LocalDate? = null
    // Natural starts, breaks and completions pair the chime with a haptic while a plan is visible.
    var cue: ((String) -> Unit)? = null
    var live: Live? = null
    private val prefs by lazy { getSharedPreferences("prefs", MODE_PRIVATE) }
    // Some OEMs substitute the title for Android's built-in chip chronometer.
    var textCountdown: Boolean
        get() = prefs.getBoolean("textCountdown", needsTextCountdown)
        set(value) {
            prefs.edit().putBoolean("textCountdown", value).apply()
            live?.refresh()
        }

    var companionEnabled: Boolean
        get() = prefs.getBoolean("listen", false)
        set(value) {
            prefs.edit().putBoolean("listen", value).apply()
            reconcile()
        }

    override fun onCreate() {
        super.onCreate()
        val notifications = getSystemService(NotificationManager::class.java)
        notifications.createNotificationChannel(
            NotificationChannel("anytime", "Anytime tasks", NotificationManager.IMPORTANCE_DEFAULT)
        )
        notifications.createNotificationChannel(
            NotificationChannel("timer", "Live timer", NotificationManager.IMPORTANCE_LOW)
        )
        notifications.createNotificationChannel(
            NotificationChannel("phase", "Session alerts", NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(null, null)
                // Leave sound to Timer sounds. Android controls background alert vibration.
                vibrationPattern = longArrayOf(0, 90)
            }
        )
        openPlan()
    }

    fun retryOpen() {
        if (openError == null) return
        openError = null
        openingChanged?.invoke()
        openPlan()
    }

    private fun openPlan() {
        thread(name = "Plan observer") {
            var next = command("open").put("path", filesDir.resolve("plan.json").path)
            while (true) {
                val state = Engine.run(next)
                if (state.has("error")) {
                    main.post {
                        if (view == null) {
                            openError = state.getString("error")
                            reminders.finishBroadcasts()
                            syncRecovery.openFailed()
                            openingChanged?.invoke()
                        } else message(state.getString("error"))
                    }
                    break
                }
                main.post { publish(state) }
                next = command("wait").put("serial", state.getLong("serial"))
            }
        }
    }

    fun message(text: String) = Toast.makeText(this, text, Toast.LENGTH_LONG).show()

    fun send(cmd: JSONObject, failure: (String) -> Unit = ::message, success: (() -> Unit)? = null) =
        sendResult(cmd, failure) { success?.invoke() }

    // The observer can publish a later edit before the command callback runs.
    // Only the version returned by our own write can authorize its Undo.
    internal fun sendResult(cmd: JSONObject, failure: (String) -> Unit = ::message, success: (JSONObject) -> Unit) {
        pendingCommands++
        io.execute {
            val result = Engine.run(cmd)
            main.post {
                pendingCommands--
                if (result.has("error")) {
                    failure(result.getString("error"))
                } else {
                    publish(result)
                    success(result)
                }
            }
        }
    }

    fun open(timerId: String? = null, showPlan: Boolean = false, anytime: Boolean = false) =
        PendingIntent.getActivity(
            this,
            when {
                anytime -> 3
                showPlan -> 2
                timerId != null -> 1
                else -> 0
            },
            Intent(this, Agenda::class.java).apply {
                if (timerId != null) putExtra("showTimer", timerId)
                if (showPlan) putExtra("showPlan", true)
                if (anytime) putExtra("anytime", true)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    private fun chime(sound: Int) {
        if (getSystemService(AudioManager::class.java).ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
        val player = MediaPlayer.create(this, sound, attributes, 0) ?: return
        player.setOnCompletionListener { it.release() }
        player.setOnErrorListener { p, _, _ -> p.release(); true }
        player.start()
    }

    private fun publish(state: JSONObject) {
        if ((view?.getLong("serial") ?: 0) >= state.getLong("serial")) return
        val before = view?.optJSONObject("session")
        val current = state.optJSONObject("session")
        val nextTask = !state.isNull("breakPrompt")
        val hadPrompt = view?.isNull("breakPrompt") == false
        val now = System.currentTimeMillis() + state.getLong("offset")
        val finished = before != null && !before.countUp && before.isNull("pause") && now - before.getLong("end") in 0..3000L
        val cueKind =
            if (before != null && current != null && before.optBoolean("preparing") &&
                !current.optBoolean("preparing") && current.isNull("pause") &&
                current.getString("id") == before.getString("id") &&
                now - current.getLong("start") in 0..3000L
            ) if (current.getBoolean("resting")) "break" else "focus"
            else if (before != null && current == null && finished) "complete"
            else null
        if (cueKind != null) {
            if (state.optBoolean("sounds"))
                chime(
                    when (cueKind) {
                        "break" -> R.raw.cue_break
                        "focus" -> R.raw.cue_focus
                        else -> R.raw.cue_complete
                    }
                )
            cue?.invoke(cueKind)
        }
        val issue = state.getString("issue")
        if (agendaFocused && issue.isNotEmpty() && issue != view?.optString("issue")) message(issue)
        view = state
        openingChanged?.invoke()
        if ((hadPrompt && !nextTask) || (current != null && before == null) ||
            (nextTask && !hadPrompt && agendaFocused))
            getSystemService(NotificationManager::class.java).cancel(2)
        // A heads-up notification covers Back to plan on the next-task picker.
        // Still alert when the picker is behind another screen or the phone is asleep.
        val alert =
            if (nextTask) !hadPrompt && !agendaFocused
            else !agendaFocused && finished && (current == null || current.optBoolean("resting")) &&
                current?.optString("id") != before?.getString("id")
        if (alert) getSystemService(NotificationManager::class.java).notify(2, phaseAlert(current, nextTask))
        // Start or update the foreground timer before rendering the agenda and widget.
        reconcile()
        reminders.update(state)
        lockListener?.invoke(state)
        listener?.invoke(state)
        TodayWidget.update(this, state)
    }

    // Alerts can outlive the live card and be seen on a later lock. Never include task text.
    internal fun phaseAlert(rest: JSONObject?, nextTask: Boolean): Notification {
        val (title, detail, action) = when {
            rest != null -> Triple(Design.breakTitle,
                if (focusPrefs.getBoolean(hideFocusDigits, false)) Design.breakHint else
                    "${durationText(((rest.getLong("end") - rest.getLong("start")) / 60000).toInt())} · ${Design.breakHint}",
                "View break")
            nextTask -> Triple(if (view?.isNull("continueTask") == false) "Focus time saved" else Design.breakComplete,
                "Ready for another focus session?", "Choose next")
            else -> Triple("Focus complete", "Your focus time was saved.", "View plan")
        }
        val target = open(rest?.getString("id"), showPlan = rest == null && !nextTask)
        return Notification.Builder(this, "phase")
            .setSmallIcon(R.drawable.status_mark)
            .setCategory(Notification.CATEGORY_REMINDER)
            .setColor(getColor(if (rest != null) R.color.break_signal else R.color.focus_signal))
            .setContentTitle(title)
            .setContentText(detail)
            .setContentIntent(target)
            .addAction(Notification.Action.Builder(null, action, target).build())
            .setTimeoutAfter(if (rest != null) 6000L else 0L)
            .setAutoCancel(true)
            .build()
    }

    fun reconcile() {
        val state = view ?: return
        quiet.update(if (live != null) state.optJSONObject("session") else null)
        // Keep an active timer running, but never listen silently between sessions.
        val needed = !state.isNull("session") ||
            (companionEnabled && state.getString("url").isNotEmpty() &&
                timerImportance() > NotificationManager.IMPORTANCE_NONE)
        if (needed && live == null && listener != null) {
            try {
                startForegroundService(Intent(this, Live::class.java))
            } catch (_: IllegalStateException) {
                message("Open the app to resume the live notification.")
            }
        } else if (needed) live?.refresh()
        // A retry job may open a plan with a remote session. Only an actual timer
        // service or the visible agenda may keep the connection open indefinitely.
        syncRecovery.update(state, live = needed && live != null)
        // Hand any last write to JobScheduler before releasing the foreground service.
        if (!needed) live?.stopSelf()
    }
}

class Live : Service() {
    private val app
        get() = application as DayApp

    override fun onBind(i: Intent?) = null

    private val manager by lazy { getSystemService(NotificationManager::class.java) }
    private val power by lazy { getSystemService(PowerManager::class.java) }
    private val keyguard by lazy { getSystemService(KeyguardManager::class.java) }
    private var card: TimerCard? = null
    private var displayed: TimerDisplay? = null
    private var idleDetail: String? = null
    private var foreground = false
    private val restore = Runnable {
        val timer = card?.timer ?: return@Runnable
        if (timer.enabled && timer.id == app.view?.optJSONObject("session")?.optString("id"))
            refresh(force = true)
    }
    private val tick = Runnable { updateCard() }
    private val deadline = Runnable { refresh(force = true) }
    private val screen =
        object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                app.main.removeCallbacks(tick)
                // Handler delays and the engine's timed wait can both sleep through
                // a deadline. Rebase the alarm and chip even if the session ID is unchanged.
                refresh(force = true)
            }
        }

    override fun onCreate() {
        super.onCreate()
        app.live = this
        registerReceiver(
            screen,
            IntentFilter(Intent.ACTION_SCREEN_ON).apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_USER_PRESENT)
                addAction(Intent.ACTION_TIME_CHANGED)
                addAction(Intent.ACTION_TIMEZONE_CHANGED)
            },
        )
    }

    override fun onDestroy() {
        app.quiet.update(null)
        app.main.removeCallbacks(restore)
        app.main.removeCallbacks(tick)
        app.main.removeCallbacks(deadline)
        unregisterReceiver(screen)
        getSystemService(AlarmManager::class.java).cancel(intent("wake", ""))
        stopForeground(STOP_FOREGROUND_REMOVE)
        app.live = null
        app.view?.let { app.syncRecovery.update(it, live = false) }
        super.onDestroy()
    }

    override fun onStartCommand(i: Intent?, flags: Int, startId: Int): Int {
        app.quiet.update(app.view?.optJSONObject("session"))
        if (i?.action == "dismiss") {
            val id = i.getStringExtra("target")
            if (id != null && card?.timer?.id == id) {
                // Let System UI finish removing the old card before reusing its ID.
                // A phase change or service shutdown cancels this one-shot restore.
                app.main.removeCallbacks(restore)
                app.main.postDelayed(restore, 600)
            }
            if (!foreground) stopSelf(startId)
            return START_STICKY
        }
        refresh(force = i?.action == "wake")
        // A tap can race the locked card replacing its unlocked actions.
        if (i?.action != null && i.action != "wake" &&
            (i.action == "pause" || i.action == "resume" || !keyguard.isKeyguardLocked))
            app.send(command(i.action!!).put("target", i.getStringExtra("target")))
        // A late alarm can recreate the service after the session already ended.
        // A sticky restart can also restore a real timer without a visible agenda.
        if (displayed == null) app.reconcile()
        else app.view?.let { app.syncRecovery.update(it, live = true) }
        return START_STICKY
    }

    private fun intent(action: String, id: String) =
        PendingIntent.getService(
            this,
            id.hashCode(),
            Intent(this, Live::class.java).setAction(action).putExtra("target", id),
            PendingIntent.FLAG_IMMUTABLE,
        )

    // Visual ticks stay local. Only the deadline needs an engine transition.
    private fun updateCard() {
        val current = card ?: return
        if (!current.animates || !power.isInteractive) return
        val ms = current.timer.milliseconds()
        if (!current.timer.countUp && ms == 0L) {
            refresh()
            return
        }
        manager.notify(1, current.render(ms))
        scheduleTick(current, ms)
    }

    private fun scheduleTick(current: TimerCard, ms: Long) {
        if (current.animates && power.isInteractive) {
            val delay = current.nextTick(ms)
            if (current.timer.countUp || delay < ms) app.main.postDelayed(tick, delay)
        }
    }

    private fun scheduleDeadline(remaining: Long, untilEnd: Long) {
        val alarm = getSystemService(AlarmManager::class.java)
        val wake = intent("wake", "")
        // Don't spend the idle alarm quota on a five-second visual countdown.
        val at = SystemClock.elapsedRealtime() + untilEnd
        // Keep an in-process deadline too: the idle alarm quota can defer a
        // short break immediately after the focus alarm. This never wakes the CPU.
        app.main.postDelayed(deadline, remaining)
        alarm.wakeAt(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, wake)
    }

    fun refresh(force: Boolean = false) {
        val state = app.view
        val session = state?.optJSONObject("session")
        val privateMode = !power.isInteractive || keyguard.isKeyguardLocked
        val timer = session?.let {
            val hidden = focusPrefs.getBoolean(hideFocusDigits, false)
            val importance = timerImportance()
            val enabled = importance > NotificationManager.IMPORTANCE_NONE
            val promote =
                enabled &&
                    importance > NotificationManager.IMPORTANCE_MIN &&
                    Build.VERSION.SDK_INT >= 36 &&
                    manager.canPostPromotedNotifications()
            TimerDisplay.from(
                it,
                state.getLong("offset"),
                enabled,
                promote,
                promote && app.textCountdown,
                if (!privateMode && it.getBoolean("resting"))
                    upNext(state, it, hidden) else null,
                privateMode,
                syncWarning = state.timerSyncWarning(),
                hideTime = hidden,
            )
        }
        val ms = timer?.milliseconds() ?: 0L
        val timed = timer != null && !timer.countUp && timer.pausedMs == null
        val expired = timed && ms == 0L
        val detail = if (timer != null) null else when (state?.optString("status")) {
            "Live" -> "Listening for sessions on your devices"
            "Offline" -> "Offline · Waiting to reconnect"
            "Check token" -> "Check the pairing token in Sync devices"
            "Sending" -> if (state.optBoolean("syncVerified")) "Syncing changes…" else "Checking the connection…"
            "On device" -> "Sync is off"
            else -> "Starting Camber…"
        }
        if (foreground && displayed == timer && idleDetail == detail && !force && (!expired || card == null)) return
        displayed = timer
        idleDetail = detail
        app.main.removeCallbacks(restore)
        app.main.removeCallbacks(tick)
        app.main.removeCallbacks(deadline)
        if (timed && !expired)
            scheduleDeadline(ms, ms + if (timer.preparing) timer.duration else 0L)
        else getSystemService(AlarmManager::class.java).cancel(intent("wake", ""))
        val n =
            Notification.Builder(this, "timer")
                .setSmallIcon(R.drawable.status_mark)
                .setContentIntent(app.open(timer?.id))
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .setShowWhen(false)
        if (Build.VERSION.SDK_INT >= 31)
            n.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        if (expired) {
            // Never leave a native Chronometer counting below zero while the
            // engine advances focus, a possible break and any recurrence.
            card = null
            n.setContentTitle(timer.title).setContentText("Updating timer…")
            startForeground(1, n.build())
            foreground = true
            app.send(command("read"))
            return
        }
        if (timer == null) {
            card = null
            n.setContentTitle(getString(R.string.app_name))
                .setContentText(detail)
            startForeground(1, n.build())
            foreground = true
            return
        }
        fun action(label: String, op: String) {
            n.addAction(Notification.Action.Builder(null, label, intent(op, timer.id)).build())
        }
        n.setDeleteIntent(intent("dismiss", timer.id))
        if (timer.pausedMs == null) action(Design.pauseTimer, "pause") else action(Design.resumeTimer, "resume")
        if (!privateMode && timer.resting) action(Design.skipBreak, "stop")
        else if (!privateMode) {
            if (session.getString("task").isNotEmpty()) action(Design.finishTask, "finish")
            action(Design.endSession, "stop")
        }
        val current = TimerCard(this, n, timer)
        card = current
        startForeground(1, current.render(ms))
        foreground = true
        scheduleTick(current, ms)
    }
}

class TodayWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val app = context.applicationContext as DayApp
        app.view?.let { update(app, it) }
    }

    companion object {
        fun update(app: DayApp, state: JSONObject) {
            val mgr = AppWidgetManager.getInstance(app)
            val ids = mgr.getAppWidgetIds(ComponentName(app, TodayWidget::class.java))
            if (ids.isEmpty()) return
            val s = state.optJSONObject("session")
            val next = if (s != null) null else {
                val open = state.tasks().filterNot { it.getBoolean("done") }
                val suggested = if (open.isEmpty()) "" else suggestedFocus().optString("task")
                val today = LocalDate.now().toString()
                open.firstOrNull { it.getString("id") == suggested } ?: open.firstOrNull {
                    it.getString("day").let { day -> day.isNotEmpty() && day <= today }
                }
            }
            val views = RemoteViews(app.packageName, R.layout.widget)
            val tint = when {
                s != null && !s.isNull("pause") -> R.color.pause_signal
                s?.getBoolean("resting") == true -> R.color.break_signal
                else -> R.color.focus_signal
            }
            for (id in listOf(R.id.phase, R.id.timer)) {
                if (Build.VERSION.SDK_INT >= 31) views.setColor(id, "setTextColor", tint)
                else views.setTextColor(id, app.getColor(tint))
            }
            val hidden = app.focusPrefs.getBoolean(hideFocusDigits, false)
            views.setTextViewText(R.id.phase, s?.phaseLabel(hidden) ?: "Today")
            views.setTextViewText(
                R.id.title,
                if (s?.getBoolean("resting") == true) Design.breakTitle
                else (s ?: next)?.getString("title") ?: Design.emptyDay,
            )
            views.setOnClickPendingIntent(R.id.widget, app.open())
            views.setOnClickPendingIntent(R.id.capture, captureButton(app))
            views.setViewVisibility(
                R.id.timer,
                if (s != null && !hidden) View.VISIBLE else View.GONE,
            )
            if (s != null && !hidden) {
                val ms = state.remaining(s)
                views.setChronometerCountDown(R.id.timer, !s.countUp)
                views.setChronometer(
                    R.id.timer,
                    // RemoteViews' countdown truncates; display partial seconds like the app.
                    SystemClock.elapsedRealtime() + if (s.countUp) -ms else ms + 999,
                    null,
                    s.isNull("pause"),
                )
                if (!s.isNull("pause"))
                    views.setTextViewText(R.id.timer, android.text.format.DateUtils.formatElapsedTime(
                        clockSeconds(ms, s.countUp)
                    ))
            }
            mgr.updateAppWidget(ids, views)
        }
    }
}
