package app.focuscore.planner

import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.InsetDrawable
import android.os.Bundle
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.CheckBox
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject

/** A task and its checklist share one draft, one version check and one Save. */
internal class TaskContent(private val host: Agenda, private val task: JSONObject?, saved: Bundle?) {
    private class Step(val check: CheckBox, val input: EditText)

    val view = host.column()
    private val steps = mutableListOf<Step>()
    private val list = host.column()
    private val progress = host.label("", Design.metadata, host.muted)
    private val section = host.column()
    private var notes: EditText? = null
    private var invalidField: EditText? = null
    private var warning: TextView? = null
    private val resetWarning = object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
        override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
        override fun afterTextChanged(s: Editable?) = clearWarning()
    }
    private val addNotes = action("Add notes", R.drawable.note) { showNotes().beginEditing() }
    private val addStep = action("Add subtask", R.drawable.subtask, ::append)
    val actions = host.row()
    var restoredFocus: EditText? = null
        private set

    private fun action(name: String, symbol: Int, click: () -> Unit) = with(host) {
        button(name, Color.TRANSPARENT, accent, click).apply {
            leading(symbol, accent, 6)
            textSize = Design.metadata.toFloat()
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            pad(6, 4)
        }
    }

    init {
        with(host) {
            section.add(row().apply {
                add(label("Subtasks", Design.sectionTitle), 1f)
                add(progress)
            }, gap = 14)
            list.background = shape(paper, Design.fieldRadius, edge)
            section.add(list, gap = 6)
            view.add(section)
            val stacked = resources.configuration.run { screenWidthDp < 480 && fontScale > 1.3f }
            if (stacked) actions.orientation = LinearLayout.VERTICAL
            actions.add(addNotes)
            actions.add(addStep, gap = if (stacked) 0 else 12)
            view.add(actions, gap = 4)
        }
        val original = task?.optString("notes").orEmpty()
        val noteState = saved?.getBundle("notes")
        if (noteState != null || original.isNotEmpty()) {
            val field = showNotes()
            field.restoreInput(noteState, original)
            if (noteState?.getBoolean("focused") == true) restoredFocus = field
        }
        val items = task?.optJSONArray("subtasks")
        repeat(saved?.getInt("count") ?: items?.length() ?: 0) { index ->
            val state = saved?.getBundle("step$index")
            val originalStep = items?.optJSONObject(index)
            val input = newStep(state?.getBoolean("done") ?: originalStep?.optBoolean("done") ?: false)
            input.restoreInput(state, originalStep?.optString("title").orEmpty())
            if (state?.getBoolean("focused") == true) restoredFocus = input
        }
        refresh()
    }

    private fun showNotes(): EditText = with(host) {
        val input = field("Notes").apply {
            setSingleLine(false)
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or
                InputType.TYPE_TEXT_FLAG_MULTI_LINE
            imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN
            typeface = regular
            gravity = Gravity.TOP or Gravity.START
            minLines = 2
            pad(12, 12)
        }
        notes = input
        addNotes.visibility = View.GONE
        view.addView(input, 0, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(10) })
        refresh()
        input
    }

    private fun append() {
        val blank = steps.firstOrNull { it.input.text.isBlank() }
        if (blank == null && steps.size >= MAX_STEPS) return
        val input = blank?.input ?: newStep(false)
        refresh()
        input.beginEditing()
    }

    private fun newStep(done: Boolean): EditText = with(host) {
        val check = CheckBox(host).apply {
            isChecked = done
            isSoundEffectsEnabled = false
            buttonDrawable = null
        }
        val input = field("Subtask").apply {
            background = null
            minimumHeight = dp(Design.mobileTarget)
            pad(0, 8)
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            typeface = regular
            setHorizontallyScrolling(false)
            maxLines = 4
            imeOptions = EditorInfo.IME_ACTION_NEXT or EditorInfo.IME_FLAG_NO_FULLSCREEN
        }
        val line = row()
        val step = Step(check, input)
        val remove = iconButton(R.drawable.clear, "", Color.TRANSPARENT, muted) {
            val index = steps.indexOf(step)
            if (index >= 0) {
                val editing = input.hasFocus()
                if (input === invalidField) clearWarning()
                steps.removeAt(index)
                list.removeView(line)
                refresh()
                if (editing) {
                    val next = steps.getOrNull(index) ?: steps.lastOrNull()
                    if (next != null) next.input.beginEditing() else currentPage?.endEditing()
                }
            }
        }
        fun describe() {
            val title = input.text.toString().trim().ifEmpty { "subtask ${steps.indexOf(step) + 1}" }
            check.contentDescription = "Subtask: $title"
            remove.contentDescription = "Remove $title"
            remove.tooltipText = remove.contentDescription
        }
        fun style() {
            val box = if (check.isChecked) shape(accent, 5) else shape(Color.TRANSPARENT, 5, muted)
            check.background = InsetDrawable(box, dp(14))
            check.foreground = if (check.isChecked) InsetDrawable(icon(R.drawable.check, paper), dp(15)) else null
            input.paintFlags = if (check.isChecked) input.paintFlags or Paint.STRIKE_THRU_TEXT_FLAG
                else input.paintFlags and Paint.STRIKE_THRU_TEXT_FLAG.inv()
            input.setTextColor(if (check.isChecked) muted else ink)
        }
        check.setOnCheckedChangeListener { _, _ -> style(); refresh() }
        input.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) { describe(); refresh() }
        })
        fun advance() {
            val next = steps.getOrNull(steps.indexOf(step) + 1)
            if (next != null) next.input.beginEditing()
            else if (input.text.isNotBlank() && steps.size < MAX_STEPS) append()
            else currentPage?.endEditing()
        }
        // Keep both halves of Enter on the same field. Otherwise the new field can
        // receive a stray key-up and move focus again to the Add subtask button.
        input.setOnKeyListener { _, key, event ->
            if (key != KeyEvent.KEYCODE_ENTER && key != KeyEvent.KEYCODE_NUMPAD_ENTER) return@setOnKeyListener false
            if (event.action == KeyEvent.ACTION_UP && !event.isCanceled) advance()
            true
        }
        input.setOnEditorActionListener { _, action, _ ->
            if (action != EditorInfo.IME_ACTION_NEXT) return@setOnEditorActionListener false
            advance()
            true
        }
        steps.add(step)
        line.square(check, Design.mobileTarget)
        line.add(input, 1f)
        line.square(remove, Design.mobileTarget)
        list.add(line)
        style()
        describe()
        input
    }

    private fun refresh() {
        section.visibility = if (steps.isEmpty()) View.GONE else View.VISIBLE
        val count = steps.count { it.input.text.isNotBlank() }
        val done = steps.count { it.check.isChecked && it.input.text.isNotBlank() }
        progress.visibility = if (count == 0) View.GONE else View.VISIBLE
        val summary = "$done of $count done"
        if (progress.text != summary) progress.text = summary
        addStep.visibility = if (count >= MAX_STEPS) View.GONE else View.VISIBLE
        actions.visibility = if (notes != null && count >= MAX_STEPS) View.GONE else View.VISIBLE
    }

    private fun clearWarning() {
        invalidField?.removeTextChangedListener(resetWarning)
        invalidField = null
        warning?.visibility = View.GONE
        warning = null
    }

    fun validate(error: TextView): Boolean {
        clearWarning()
        val note = notes
        val field = if (note != null && note.text.toString().trim().toByteArray().size > 16_384) note
            else steps.firstOrNull { it.input.text.toString().trim().toByteArray().size > 1024 }?.input
                ?: return true
        val message = if (field === note) "Shorten the notes to 16 KB or less."
            else "Shorten this subtask to 1 KB or less."
        error.text = message
        error.visibility = View.VISIBLE
        invalidField = field
        warning = error
        field.addTextChangedListener(resetWarning)
        field.beginEditing()
        return false
    }

    fun dirty(): Boolean {
        if (notes?.text?.toString().orEmpty() != task?.optString("notes").orEmpty()) return true
        val items = task?.optJSONArray("subtasks")
        val populated = steps.filter { it.input.text.isNotBlank() }
        return populated.size != (items?.length() ?: 0) || populated.withIndex().any { (i, step) ->
            val item = items!!.getJSONObject(i)
            step.input.text.toString() != item.getString("title") || step.check.isChecked != item.getBoolean("done")
        }
    }

    fun writeTo(item: JSONObject) {
        item.put("notes", notes?.text?.toString().orEmpty().trim())
        val items = JSONArray()
        for (step in steps) {
            val title = step.input.text.toString().trim()
            if (title.isNotEmpty()) items.put(JSONObject().put("title", title).put("done", step.check.isChecked))
        }
        item.put("subtasks", items)
    }

    fun draft() = Bundle().apply {
        notes?.let { putBundle("notes", it.inputState()) }
        putInt("count", steps.size)
        steps.forEachIndexed { index, step ->
            putBundle("step$index", step.input.inputState().apply { putBoolean("done", step.check.isChecked) })
        }
    }

    private companion object {
        const val MAX_STEPS = 64
    }
}
