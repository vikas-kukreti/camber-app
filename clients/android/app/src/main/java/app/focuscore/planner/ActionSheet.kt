package app.focuscore.planner

import android.view.Gravity
import android.widget.LinearLayout
import android.widget.ScrollView

/** Defer navigation or a command until the sheet is gone. Back and Done never run a choice. */
@android.annotation.SuppressLint("ViewConstructor")
internal class ActionSheet(
    private val host: Agenda, title: String, stillValid: () -> Boolean = { true },
) : PlannerPage(host, Presentation.Sheet) {
    val items = host.column()
    private var pending: (() -> Unit)? = null

    init {
        with(host) {
            install(column().apply {
                pad(Design.mobileGutter, Design.groupVerticalInset)
                add(sheetHeader(title, sheetAction("Done", ::dismiss)))
                addView(ScrollView(host).apply { addView(items) }, LinearLayout.LayoutParams(-1, -2, 1f))
            })
        }
        onClosed = { if (stillValid()) pending?.invoke() }
    }

    private fun choose(action: () -> Unit) {
        if (closing) return
        pending = action
        dismiss()
    }

    fun option(name: String, tag: Any, action: () -> Unit) = with(host) {
        textButton(name, ink) { choose(action) }.apply {
            this.tag = tag
            contentDescription = name
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            pad(4, 10)
        }.also { items.add(it) }
    }

    fun option(icon: Int, name: String, detail: String = "", gap: Int = 0, action: () -> Unit) = with(host) {
        items.add(row().apply {
            actionTarget(radius = 12) { choose(action) }
            minimumHeight = dp(54)
            contentDescription = if (detail.isEmpty()) name else "$name · $detail"
            add(label(name, Design.taskTitle).apply { leading(icon, ink, 14) }, 1f)
            if (detail.isNotEmpty()) add(label(detail, Design.metadata, muted), gap = 10)
        }, gap = gap)
    }
}
