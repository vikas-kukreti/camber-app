package app.focuscore.planner

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import org.json.JSONObject

internal fun AlarmManager.wakeAt(type: Int, at: Long, wake: PendingIntent) {
    if (Build.VERSION.SDK_INT < 31 || canScheduleExactAlarms()) {
        try {
            setExactAndAllowWhileIdle(type, at, wake)
            return
        } catch (_: SecurityException) {
            // Alarm access can change between the capability check and set.
        }
    }
    setAndAllowWhileIdle(type, at, wake)
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            REMIND, Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> Unit
            else -> return
        }
        val app = context.applicationContext as DayApp
        if (app.openError == null) app.reminders.restore(goAsync())
    }
}

private const val REMIND = "app.focuscore.planner.ANYTIME"

internal class AnytimeReminders(private val app: DayApp) {
    private val alarms = app.getSystemService(AlarmManager::class.java)
    private val notifications = app.getSystemService(NotificationManager::class.java)
    private val prefs = app.getSharedPreferences("prefs", Context.MODE_PRIVATE)
    private val wake = PendingIntent.getBroadcast(
        app, 0, Intent(app, ReminderReceiver::class.java).setAction(REMIND), PendingIntent.FLAG_IMMUTABLE
    )
    private var scheduled: ZonedDateTime? = null
    private val broadcasts = mutableListOf<BroadcastReceiver.PendingResult>()

    // A cold receiver has to keep the process alive until the plan opens.
    fun restore(result: BroadcastReceiver.PendingResult) {
        broadcasts.add(result)
        scheduled = null
        app.view?.let { update(it) }
    }

    fun finishBroadcasts() {
        broadcasts.forEach { it.finish() }
        broadcasts.clear()
    }

    fun update(state: JSONObject, now: ZonedDateTime = ZonedDateTime.now()) {
        val minute = state.getInt("reminder")
        val counts = state.getJSONObject("anytime")
        val today = now.toLocalDate().toString()
        val count = counts.optInt(today)
        val last = prefs.getString("reminded", null)
        val enabled = minute >= 0 && notifications.areNotificationsEnabled() &&
            notifications.getNotificationChannel("anytime")?.importance != NotificationManager.IMPORTANCE_NONE
        val time = LocalTime.ofSecondOfDay(minute.coerceAtLeast(0) * 60L)
        val due = now.toLocalDate().atTime(time).atZone(now.zone)
        // Recheck the current plan even on a late wake. Only a previously
        // armed date/time can fire; adding a task after the cutoff stays quiet.
        if (enabled && count > 0 && last != today && now >= due &&
            prefs.getString("armed", null) == "$today/$minute"
        ) {
            val target = app.open(showPlan = true, anytime = true)
            val alert = Notification.Builder(app, "anytime")
                .setSmallIcon(R.drawable.status_mark)
                .setCategory(Notification.CATEGORY_REMINDER)
                .setContentTitle(if (count == 1) "1 Anytime task today" else "$count Anytime tasks today")
                .setContentText("Open Today for a suggestion.")
                .setContentIntent(target)
                .addAction(Notification.Action.Builder(null, "View plan", target).build())
                .setAutoCancel(true)
                .setTimeoutAfter(now.toLocalDate().plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli() -
                    now.toInstant().toEpochMilli())
                .build()
            notifications.notify(3, alert)
            prefs.edit().putString("reminded", today).putInt("reminderCount", count).apply()
        } else if (last == today && (!enabled || prefs.getInt("reminderCount", 0) != count)) {
            notifications.cancel(3)
        }

        val next = if (!enabled) null else counts.keys().asSequence()
            .filter { it > today || (it == today && now < due && last != today) }
            .minOrNull()?.let { LocalDate.parse(it).atTime(time).atZone(now.zone) }
        if (next != scheduled || (next == null && prefs.contains("armed"))) {
            if (next == null) alarms.cancel(wake)
            else alarms.wakeAt(AlarmManager.RTC_WAKEUP, next.toInstant().toEpochMilli(), wake)
            scheduled = next
            prefs.edit().putString("armed", next?.let { "${it.toLocalDate()}/$minute" }).apply()
        }
        finishBroadcasts()
    }
}
