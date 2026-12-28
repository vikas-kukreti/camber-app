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
import org.json.JSONObject

internal class GoalRing(private val host: Agenda) : View(host) {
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
        pen.color = host.accent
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
                else -> "Overdue"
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
            rows.adapter = adapter
            rows.divider = android.graphics.drawable.ColorDrawable(stroke)
            rows.dividerHeight = dp(1)
            rows.selector = shape(secondary, 12)
            rows.isSoundEffectsEnabled = false
            rows.emptyView = empty
            rows.setOnItemClickListener { _, view, _, _ -> choose(view.tag as JSONObject) }
            val content = column().apply {
                pad(Design.mobileGutter, 12)
                add(sheetHeader("Suggestions", sheetAction("Done", ::dismiss)))
                add(empty.apply { pad(0, 20) })
                addView(rows, LinearLayout.LayoutParams(-1, -2, 1f))
                add(feedback.apply {
                    visibility = View.GONE
                    gravity = android.view.Gravity.CENTER
                    minimumHeight = dp(Design.mobileTarget)
                    accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
                    accessibilityDelegate = buttonRole
                    buttonFocus(accent)
                })
            }
            install(content, scroll = rows)
            onClosed = { selected?.let(::startFocus) }
            app.view?.let(::refresh)
        }
    }

    fun refresh(state: JSONObject) {
        today = LocalDate.now().toString()
        val active = state.optJSONObject("session")?.getString("task")
        val open = state.tasks().filter { !it.getBoolean("done") && it.getString("id") != active }
        val planned = if (active == null) open.filter { it.getString("day") == today }.take(3) else emptyList()
        choices = open.filter { it.getString("day") < today }.sortedBy { it.getString("day").isEmpty() } + planned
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
