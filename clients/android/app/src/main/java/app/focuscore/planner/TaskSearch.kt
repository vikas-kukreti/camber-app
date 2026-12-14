package app.focuscore.planner

import android.app.Dialog
import android.text.Editable
import android.text.TextWatcher
import android.view.*
import android.view.inputmethod.EditorInfo
import android.widget.*
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import org.json.JSONObject

/** Filter only while the window is open. Reuse native rows for long lists. */
class TaskSearch(private val agenda: Agenda, initial: String, val open: (JSONObject) -> Unit) :
    Dialog(agenda) {
    private val field = agenda.field(Design.searchHint, initial)
    val query get() = this.field.text.toString()
    private val results = ListView(agenda)
    private val status = agenda.label("", Design.metadata, agenda.muted)
    private var tasks = emptyList<JSONObject>()
    private var matches = emptyList<JSONObject>()
    private val date = DateTimeFormatter.ofPattern("MMM d, uuuu")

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
            val day = item.getString("day")
            val where = when (day) {
                "" -> Design.inbox
                LocalDate.now().toString() -> "Today"
                else -> LocalDate.parse(day).format(date)
            }
            val details = mutableListOf(where)
            if (!item.isNull("minute")) details += clockText(LocalTime.ofSecondOfDay(item.getLong("minute") * 60))
            details += "${item.getInt("minutes")} min"
            if (item.getString("repeat") != "none") details += item.getString("repeat").replaceFirstChar(Char::uppercase)
            (row.getChildAt(0) as TextView).text = item.getString("title")
            (row.getChildAt(1) as TextView).text = details.joinToString(" · ")
            row
        }
    }

    init {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        setTitle(Design.searchTasks)
        results.adapter = rows
        results.setOnItemClickListener { _, _, index, _ -> choose(index) }
        field.imeOptions = EditorInfo.IME_ACTION_SEARCH
        field.setSelection(initial.length)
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
            this@TaskSearch.setContentView(column().apply {
                pad(18, 12)
                add(row().apply {
                    add(label(Design.searchTasks, Design.summaryTitle, ink, true), 1f)
                    add(button("Cancel", card, accent) { dismiss() }.apply { pad(6, 4) })
                })
                add(field, gap = 8)
                add(status, gap = 12)
                addView(results, LinearLayout.LayoutParams(-1, 0, 1f).apply { topMargin = dp(6) })
            })
            this@TaskSearch.window?.apply {
                setBackgroundDrawable(shape(card, 22))
                setLayout(minOf(resources.displayMetrics.widthPixels, dp(580)), -1)
                setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
                    WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
            }
        }
        field.requestFocus()
        refresh()
    }

    fun refresh() {
        tasks = agenda.app.view?.tasks().orEmpty().filterNot { it.getBoolean("done") }
        filter()
    }

    private fun filter() {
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
