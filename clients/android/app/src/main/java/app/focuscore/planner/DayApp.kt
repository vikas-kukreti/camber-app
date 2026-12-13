package app.focuscore.planner

import android.app.*
import android.appwidget.*
import android.content.*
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

fun JSONObject.remaining(s: JSONObject) =
    (s.getLong("end") - s.optLong("pause", System.currentTimeMillis() + getLong("offset")))
        .coerceAtLeast(0)

fun JSONObject.phase() =
    when {
        !isNull("pause") -> "Paused"
        getBoolean("resting") -> "Break"
        else -> "Focusing"
    }

class DayApp : Application() {
    val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    var view: JSONObject? = null
    var listener: ((JSONObject) -> Unit)? = null
    var live: Live? = null
    private var syncing = true
    private val prefs by lazy { getSharedPreferences("prefs", MODE_PRIVATE) }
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
            NotificationChannel("timer", "Live timer", NotificationManager.IMPORTANCE_LOW)
        )
        notifications.createNotificationChannel(
            NotificationChannel("phase", "Session alerts", NotificationManager.IMPORTANCE_HIGH)
        )
        thread(name = "Plan observer") {
            var next = command("open").put("path", filesDir.resolve("plan.json").path)
            while (true) {
                val state = Engine.run(next)
                if (state.has("error")) {
                    main.post { message(state.getString("error")) }
                    break
                }
                main.post { publish(state) }
                next = command("wait").put("serial", state.getLong("serial"))
            }
        }
    }

    fun message(text: String) = Toast.makeText(this, text, Toast.LENGTH_LONG).show()

    fun send(cmd: JSONObject, failure: (() -> Unit)? = null, success: (() -> Unit)? = null) {
        io.execute {
            val result = Engine.run(cmd)
            main.post {
                if (result.has("error")) {
                    failure?.invoke()
                    message(result.getString("error"))
                } else {
                    publish(result)
                    success?.invoke()
                }
            }
        }
    }

    fun open() =
        PendingIntent.getActivity(
            this,
            0,
            Intent(this, Agenda::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    private fun publish(state: JSONObject) {
        if ((view?.getLong("serial") ?: 0) >= state.getLong("serial")) return
        val before = view?.optJSONObject("session")
        val current = state.optJSONObject("session")
        val issue = state.getString("issue")
        if (issue.isNotEmpty() && issue != view?.optString("issue")) message(issue)
        view = state
        if (
            before != null &&
                current?.optString("id") != before.getString("id") &&
                before.isNull("pause") &&
                state.remaining(before) < 1500
        ) {
            val title =
                if (current != null) "Time for a break"
                else if (before.getBoolean("resting")) "Break complete" else "Focus complete"
            getSystemService(NotificationManager::class.java)
                .notify(
                    2,
                    Notification.Builder(this, "phase")
                        .setSmallIcon(R.drawable.status_mark)
                        .setContentTitle(title)
                        .setContentText(before.getString("title"))
                        .setContentIntent(open())
                        .setAutoCancel(true)
                        .build(),
                )
        }
        listener?.invoke(state)
        TodayWidget.update(this, state)
        reconcile()
    }

    fun reconcile() {
        val state = view ?: return
        val needed =
            !state.isNull("session") || (companionEnabled && state.getString("url").isNotEmpty())
        if (needed && live == null && listener != null) {
            try {
                startForegroundService(Intent(this, Live::class.java))
            } catch (_: IllegalStateException) {
                message("Open the app to resume the live notification.")
            }
        } else if (!needed) live?.stopSelf() else live?.refresh()
        val visible = needed || listener != null || state.optString("status") == "Sending"
        if (syncing != visible) {
            syncing = visible
            send(command("visible").put("value", visible))
        }
    }
}

class Live : Service() {
    private val app
        get() = application as DayApp

    override fun onBind(i: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        app.live = this
    }

    override fun onDestroy() {
        getSystemService(AlarmManager::class.java).cancel(intent("wake", ""))
        app.live = null
        super.onDestroy()
    }

    override fun onStartCommand(i: Intent?, flags: Int, startId: Int): Int {
        refresh()
        if (i?.action == "wake") app.send(command("read"))
        else if (i?.action != null)
            app.send(command(i.action!!).put("target", i.getStringExtra("target")))
        return START_STICKY
    }

    private fun intent(action: String, id: String) =
        PendingIntent.getService(
            this,
            id.hashCode(),
            Intent(this, Live::class.java).setAction(action).putExtra("target", id),
            PendingIntent.FLAG_IMMUTABLE,
        )

    fun refresh() {
        val state = app.view
        val session = state?.optJSONObject("session")
        val n =
            Notification.Builder(this, "timer")
                .setSmallIcon(R.drawable.status_mark)
                .setContentIntent(app.open())
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .setShowWhen(false)
        if (Build.VERSION.SDK_INT >= 31)
            n.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        val alarm = getSystemService(AlarmManager::class.java)
        val wake = intent("wake", "")
        alarm.cancel(wake)
        if (session == null) {
            n.setContentTitle(getString(R.string.app_name))
                .setContentText("Listening for sessions on your devices")
        } else {
            val running = session.isNull("pause")
            val id = session.getString("id")
            val ms = state.remaining(session)
            n.setContentTitle(session.getString("title")).setContentText(session.phase())
            if (running) {
                n.setShowWhen(true)
                    .setWhen(System.currentTimeMillis() + ms)
                    .setUsesChronometer(true)
                    .setChronometerCountDown(true)
                alarm.setAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    SystemClock.elapsedRealtime() + ms,
                    wake,
                )
            }
            fun action(label: String, op: String) {
                n.addAction(Notification.Action.Builder(null, label, intent(op, id)).build())
            }
            if (running) action("Pause", "pause") else action("Resume", "resume")
            action(if (session.getBoolean("resting")) "Skip" else "Stop", "stop")
        }
        startForeground(1, n.build())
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
            val next =
                state.tasks().firstOrNull {
                    !it.getBoolean("done") &&
                        it.getString("day").let { d ->
                            d.isNotEmpty() && d <= LocalDate.now().toString()
                        }
                }
            val views = RemoteViews(app.packageName, R.layout.widget)
            views.setTextViewText(R.id.phase, s?.phase() ?: "Today")
            views.setTextViewText(
                R.id.title,
                (s ?: next)?.getString("title") ?: "Your day is clear",
            )
            views.setOnClickPendingIntent(R.id.widget, app.open())
            views.setViewVisibility(
                R.id.timer,
                if (s != null && s.isNull("pause")) View.VISIBLE else View.GONE,
            )
            if (s != null)
                views.setChronometer(
                    R.id.timer,
                    SystemClock.elapsedRealtime() + state.remaining(s),
                    null,
                    s.isNull("pause"),
                )
            mgr.updateAppWidget(ids, views)
        }
    }
}
