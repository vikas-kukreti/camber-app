package app.focuscore.planner

import android.content.Context
import org.json.JSONObject

internal enum class FocusDefault(val label: String, val summary: String) {
    Estimate("Use estimate or 25 min", "Estimate or 25 min"),
    Fixed("Always 25 min", "25 min"),
    CountUp("Count up", "Count up");

    fun minutes(task: JSONObject?) = if (this == Fixed) Design.defaultMinutes
        else task?.optInt("minutes")?.takeIf { it > 0 } ?: Design.defaultMinutes
}

// Personal to this device. Only the resulting session is shared.
internal var Agenda.focusDefault: FocusDefault
    get() {
        val key = getSharedPreferences("prefs", Context.MODE_PRIVATE).getString("defaultFocus", null)
        return FocusDefault.entries.firstOrNull { it.name == key } ?: FocusDefault.Estimate
    }
    set(value) {
        getSharedPreferences("prefs", Context.MODE_PRIVATE).edit().putString("defaultFocus", value.name).apply()
    }

internal val Agenda.defaultCountUp get() = focusDefault == FocusDefault.CountUp

internal fun focusRequest(task: JSONObject?, countUp: Boolean, minutes: Int, skipBreaks: Boolean = false): JSONObject {
    val request = if (task == null) command("free") else command("start")
        .put("target", task.getString("id")).put("version", task.getString("version"))
    return if (countUp) request.put("countUp", true)
        else request.put("minutes", minutes).put("skipBreaks", skipBreaks)
}

internal fun Agenda.preferredStart(task: JSONObject?): JSONObject {
    val mode = focusDefault
    return focusRequest(task, mode == FocusDefault.CountUp, mode.minutes(task))
}
