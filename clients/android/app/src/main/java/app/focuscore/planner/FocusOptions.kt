package app.focuscore.planner

import android.content.Context
import android.view.View
import android.widget.CheckBox
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.ScrollView

private val Context.focusPrefs get() = getSharedPreferences("prefs", Context.MODE_PRIVATE)

internal fun Context.sceneryPreference(): Trail? {
    val key = focusPrefs.getString("focusScenery", null)
    return Trail.entries.firstOrNull { it.key == key }
}

internal fun Agenda.focusScenery(): Trail = sceneryPreference() ?: Trail.at()

internal val Agenda.hideFocusTime get() = focusPrefs.getBoolean("hideFocusDigits", false)

/** Local display preferences. Picking a scene never sends a session command. */
internal fun Agenda.focusOptions() {
    val chosen = sceneryPreference()
    val choices = listOf(null) + Trail.entries
    val hide = CheckBox(this).apply {
        text = "Hide time"
        typeface = regular
        textSize = 16f
        setTextColor(ink)
        minHeight = dp(Design.mobileTarget)
        isChecked = hideFocusTime
    }
    val scenes = RadioGroup(this).apply {
        choices.forEach { trail ->
            val item = RadioButton(this@focusOptions).apply {
                id = View.generateViewId()
                text = trail?.name ?: "Automatic · ${Trail.at().name}"
                typeface = regular
                textSize = 16f
                setTextColor(ink)
                minHeight = dp(Design.mobileTarget)
            }
            addView(item, RadioGroup.LayoutParams(-1, -2))
            if (chosen == trail) check(item.id)
        }
    }
    val content = column().apply {
        pad(20, 0)
        add(hide)
        divider()
        add(label("Scenery", Design.metadata, muted), gap = 12)
        add(scenes, gap = 4)
    }
    prompt("Focus options")
        .setView(ScrollView(this).apply { addView(content) })
        .setNegativeButton("Cancel", null)
        .setPositiveButton("Done") { _, _ ->
            val selected = choices[scenes.indexOfChild(scenes.findViewById(scenes.checkedRadioButtonId))]
            focusPrefs.edit().putString("focusScenery", selected?.key)
                .putBoolean("hideFocusDigits", hide.isChecked).apply()
            // The session may have paused, switched, or ended while the dialog was open.
            app.view?.let { app.listener?.invoke(it) }
        }
        .present()
}
