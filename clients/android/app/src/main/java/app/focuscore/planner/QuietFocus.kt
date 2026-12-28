package app.focuscore.planner

import android.app.AutomaticZenRule
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.service.notification.Condition
import org.json.JSONObject

/** Own one automatic rule. Never toggle the user's manual Do Not Disturb or other modes. */
internal class QuietFocus(private val app: DayApp) {
    private val manager = app.getSystemService(NotificationManager::class.java)
    private val prefs = app.getSharedPreferences("prefs", Context.MODE_PRIVATE)
    private val condition = Condition.newId(app).appendPath("focus").build()
    private val rule get() = prefs.getString("focusRule", null)
    val allowed get() = manager.isNotificationPolicyAccessGranted
    val enabled get() = rule != null && allowed
    private var active: Boolean? = null

    fun enable(value: Boolean) {
        if (Build.VERSION.SDK_INT < 29 || !allowed) return
        try {
            if (value) {
                val mode = AutomaticZenRule(
                    "Camber focus", null, ComponentName(app, Agenda::class.java), condition,
                    null, NotificationManager.INTERRUPTION_FILTER_PRIORITY, true
                )
                val id = manager.addAutomaticZenRule(mode)
                    ?: return app.message("Couldn’t create the focus rule.")
                prefs.edit().putString("focusRule", id).apply()
                active = null
                app.reconcile()
            } else {
                update(null)
                rule?.let { manager.removeAutomaticZenRule(it) }
                prefs.edit().remove("focusRule").apply()
            }
        } catch (_: RuntimeException) {
            app.message("Check Do Not Disturb access in Android settings.")
        }
    }

    fun update(session: JSONObject?) {
        if (Build.VERSION.SDK_INT < 29) return
        val id = rule ?: return
        val focus = session != null && !session.optBoolean("resting") && session.isNull("pause")
        if (focus == active) return
        try {
            if (!allowed || manager.getAutomaticZenRule(id) == null) {
                prefs.edit().remove("focusRule").apply()
                active = null
                return
            }
            manager.setAutomaticZenRuleState(id, Condition(condition, "Focus session",
                if (focus) Condition.STATE_TRUE else Condition.STATE_FALSE))
            active = focus
        } catch (_: RuntimeException) {
            active = null
        }
    }
}
