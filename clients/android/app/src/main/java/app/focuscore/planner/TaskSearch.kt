package app.focuscore.planner

import android.text.Editable
import android.text.TextWatcher
import android.view.*
import android.view.inputmethod.EditorInfo
import android.widget.*
import org.json.JSONObject

/** Filter only while the window is open. Reuse native rows for long lists. */
class TaskSearch(private val agenda: Agenda, saved: android.os.Bundle?, val open: (JSONObject) -> Unit) :
    PlannerDialog(agenda) {
    private val field = agenda.field(Design.searchHint)
    private val query get() = this.field.text.toString()
    private val clear = agenda.iconButton(R.drawable.clear, Design.clearSearch, agenda.paper, agenda.muted) {
        field.text.clear()
        field.beginEditing()
    }
    private val results = ListView(agenda)
    private val status = agenda.label("", Design.metadata, agenda.muted)
    private var tasks = emptyList<JSONObject>()
    private var matches = emptyList<JSONObject>()

    private val rows = object : BaseAdapter() {
        override fun getCount() = matches.size
        override fun getItem(position: Int) = matches[position]
        override fun getItemId(position: Int) = position.toLong()

        override fun getView(position: Int, reused: View?, parent: ViewGroup): View = with(agenda) {
            val row = reused as? LinearLayout ?: column().apply {
                pad(6, 12)
                add(label("", Design.taskTitle, ink, true))
                add(label("", Design.metadata, muted), gap = 4)
            }
            val item = getItem(position)
            (row.getChildAt(0) as TextView).text = item.getString("title")
            (row.getChildAt(1) as TextView).text = taskDetails(item, showDay = true)
            row
        }
    }

    init {
        setTitle(Design.searchTasks)
        fieldAction = clear
        results.adapter = rows
        results.setOnItemClickListener { _, _, index, _ -> choose(index) }
        field.imeOptions = EditorInfo.IME_ACTION_SEARCH
        field.restoreInput(saved, "")
        field.setOnEditorActionListener { _, action, _ ->
            if (action == EditorInfo.IME_ACTION_SEARCH) { choose(0); true } else false
        }
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) { filter(); results.setSelection(0) }
        })
        status.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        with(agenda) {
            val content = column().apply {
                background = sheetBackground()
                pad(Design.mobileGutter, 14)
                add(row().apply {
                    add(label(Design.searchTasks, Design.summaryTitle, ink, true), 1f)
                    add(button("Cancel", card, muted) { dismiss() }.apply { pad(6, 4) })
                })
                add(row().apply {
                    field.leading(R.drawable.search, muted)
                    add(field, 1f)
                    square(clear, Design.mobileTarget, 6)
                }, gap = 8)
                add(status, gap = 12)
                addView(results, LinearLayout.LayoutParams(-1, 0, 1f).apply { topMargin = dp(6) })
            }
            install(content, expand = true, focus = field.takeIf { saved?.getBoolean("focused") != false })
        }
        refresh()
    }

    fun saveQuery() = field.inputState()

    fun refresh() {
        tasks = agenda.app.view?.tasks().orEmpty().filterNot { it.getBoolean("done") }
        filter()
    }

    private fun filter() {
        clear.visibility = if (field.text.isEmpty()) View.GONE else View.VISIBLE
        val term = query.trim()
        matches = if (term.isEmpty()) tasks else tasks.filter { it.getString("title").contains(term, ignoreCase = true) }
        status.text = when {
            tasks.isEmpty() -> Design.noOpenTasks
            matches.isEmpty() -> Design.noMatches
            else -> "${Design.searchScope} · ${matches.size}"
        }
        rows.notifyDataSetChanged()
    }

    private fun choose(index: Int) {
        val item = matches.getOrNull(index) ?: return
        dismiss()
        open(item)
    }
}
