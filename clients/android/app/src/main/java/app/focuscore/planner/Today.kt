package app.focuscore.planner

import android.graphics.Canvas
import android.graphics.Paint
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import java.time.LocalDate
import java.time.ZonedDateTime
import org.json.JSONObject

internal fun suggestedFocus(now: ZonedDateTime = ZonedDateTime.now()): JSONObject {
    val day = now.toLocalDate()
    return Engine.run(command("suggestFocus")
        .put("today", day.toString())
        .put("from", day.atStartOfDay(now.zone).toInstant().toEpochMilli())
        .put("minute", now.toLocalTime().toSecondOfDay() / 60))
}

internal class GoalRing(private val host: Agenda, private val tint: Int = host.accent) : View(host) {
    private val pen = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeWidth = host.dp(3).toFloat()
    }
    var progress = 0f
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    override fun onDraw(canvas: Canvas) {
        val inset = pen.strokeWidth / 2
        pen.color = host.edge
        canvas.drawArc(inset, inset, width - inset, height - inset, 0f, 360f, false, pen)
        pen.color = tint
        canvas.drawArc(inset, inset, width - inset, height - inset, -90f, 360f * progress, false, pen)
    }
}

/** Keep suggestions separate from the schedule until a person explicitly chooses one. */
internal class Suggestions(private val host: Agenda) : PlannerPage(host, Presentation.Sheet) {
    private val rows = ListView(host)
    private val empty = host.label("No suggestions right now.", 16, host.muted)
    private val feedback = host.label("", Design.metadata, host.accent)
    private var choices = emptyList<JSONObject>()
    private var today = LocalDate.now().toString()
    private var selected: JSONObject? = null
    private var minutes = 0
    private val pick = host.column()
    private var pending = false
    private val adapter = object : BaseAdapter() {
        override fun getCount() = choices.size
        override fun getItem(position: Int) = choices[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, convertView: View?, parent: ViewGroup): View = with(host) {
            val task = getItem(position)
            val title = task.getString("title")
            val day = task.getString("day")
            val focus = day == today
            val action = when {
                focus -> Design.startFocus
                day.isEmpty() -> "Add to today"
                else -> "Move to today"
            }
            val context = when {
                focus -> "Focus today"
                day.isEmpty() -> Design.inbox
                else -> Design.overdue
            }
            val row = convertView as? LinearLayout ?: row().apply {
                pad(0, 9)
                add(column().apply {
                    add(label("", Design.taskTitle).apply {
                        maxLines = 2
                        ellipsize = android.text.TextUtils.TruncateAt.END
                    })
                    add(label("", Design.metadata, muted), gap = 4)
                }, 1f)
                square(android.widget.ImageView(host).apply {
                    scaleType = android.widget.ImageView.ScaleType.CENTER
                }, Design.mobileTarget)
            }
            val body = row.getChildAt(0) as LinearLayout
            (body.getChildAt(0) as TextView).text = title
            val details = "$context · ${taskDetails(task, day.isNotEmpty() && !focus)}"
            (body.getChildAt(1) as TextView).text = details
            (row.getChildAt(1) as android.widget.ImageView).setImageDrawable(
                icon(if (focus) R.drawable.play else R.drawable.add, accent))
            row.contentDescription = "$action: $title, $details"
            row.tag = task
            row
        }
    }

    init {
        with(host) {
            // Let a long recommendation and its actions scroll with the other suggestions.
            rows.addHeaderView(pick, null, false)
            rows.setHeaderDividersEnabled(false)
            rows.setItemsCanFocus(true)
            rows.adapter = adapter
            rows.divider = android.graphics.drawable.ColorDrawable(stroke)
            rows.dividerHeight = dp(1)
            rows.selector = shape(secondary, 12)
            rows.isSoundEffectsEnabled = false
            rows.setOnItemClickListener { _, view, _, _ -> choose(view.tag as JSONObject) }
            val content = column().apply {
                pad(Design.mobileGutter, 12)
                add(sheetHeader("Suggestions", sheetAction("Done", ::dismiss)))
                add(rows, gap = 10)
            }
            feedback.apply {
                visibility = View.GONE
                gravity = android.view.Gravity.CENTER
                minimumHeight = dp(Design.mobileTarget)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
                accessibilityDelegate = buttonRole
                buttonFocus(accent)
            }
            install(content, scroll = rows, footer = feedback)
            onClosed = {
                selected?.let {
                    if (minutes > 0) focusWith(it, focusRequest(it, false, minutes, skipBreaks = minutes == 5))
                    else startFocus(it)
                }
            }
            app.view?.let(::refresh)
        }
    }

    fun refresh(state: JSONObject) {
        today = LocalDate.now().toString()
        val active = state.optJSONObject("session")?.getString("task")
        val open = state.tasks().filter { !it.getBoolean("done") && it.getString("id") != active }
        val recommendation = if (active == null) suggestedFocus() else null
        val task = open.find { it.getString("id") == recommendation?.optString("task") }
        pick.removeAllViews()
        if (task != null && recommendation != null) with(host) {
            val duration = recommendation.optInt("minutes", 25)
            fun start(value: Int) {
                if (closing || pending) return
                selected = task
                minutes = value
                dismiss()
            }
            pick.add(label(task.getString("title"), Design.summaryTitle).apply {
                maxLines = 2
                ellipsize = android.text.TextUtils.TruncateAt.END
            }, gap = 2)
            pick.add(label(recommendation.getString("reason"), Design.metadata, muted), gap = 4)
            task.optString("resumeNote").takeIf { it.isNotBlank() }?.let { note ->
                pick.add(label(note, Design.metadata, ink).apply {
                    leading(R.drawable.note, muted)
                    maxLines = 2
                    ellipsize = android.text.TextUtils.TruncateAt.END
                    contentDescription = "Resume note: $note"
                }, gap = 6)
            }
            pick.add(row().apply {
                add(button("Start $duration min", actionFill, android.graphics.Color.WHITE) { start(duration) }, 1f)
                if (duration != 5) add(button("Try 5 min", android.graphics.Color.TRANSPARENT, accent) { start(5) }, 1f)
            }, gap = 12)
        }
        val planned = if (active == null) open.filter { it.getString("day") == today && it !== task }.take(3) else emptyList()
        choices = open.filter { it.getString("day") < today }.sortedBy { it.getString("day").isEmpty() } + planned
        if (task == null && choices.isEmpty()) with(host) { pick.add(empty.apply { pad(0, 20) }) }
        if (task != null && choices.isNotEmpty()) with(host) {
            pick.add(label("Other tasks", Design.metadata, muted), gap = 20)
        }
        adapter.notifyDataSetChanged()
    }

    private fun choose(task: JSONObject) {
        if (closing || pending) return
        if (today != LocalDate.now().toString()) {
            dismiss()
            return
        }
        val id = task.getString("id")
        val day = task.getString("day")
        if (day == today) {
            selected = task
            dismiss()
            return
        }
        val request = if (day.isEmpty()) command("save").put("task", JSONObject(task.toString()).put("day", today))
            else command("moveToday").put("target", id).put("version", task.getString("version"))
        pending = true
        host.app.send(request, failure = { pending = false; host.app.message(it) }) {
            pending = false
            val updated = host.app.view?.tasks()?.find { it.getString("id") == id && it.getString("day") == today }
                ?: return@send
            if (!isShowing || closing) return@send
            feedback.text = "Added to Today · Undo"
            feedback.visibility = VISIBLE
            feedback.isFocusable = true
            feedback.setOnClickListener {
                feedback.visibility = GONE
                val original = JSONObject(updated.toString()).put("day", day)
                host.app.send(command("save").put("task", original))
            }
        }
    }
}
