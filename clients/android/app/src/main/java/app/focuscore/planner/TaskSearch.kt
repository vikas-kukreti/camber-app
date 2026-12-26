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
    private val compact = agenda.resources.configuration.screenHeightDp < 480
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
                pad(6, if (compact) 6 else 12)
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
        results.isSoundEffectsEnabled = false
        results.selector = agenda.shape(agenda.secondary, 12)
        results.setOnItemClickListener { _, _, index, _ -> choose(index) }
        // Fullscreen IME extraction hides the matches we're filtering.
        field.imeOptions = EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_FULLSCREEN
        field.restoreInput(saved, "")
        field.setOnEditorActionListener { _, action, event ->
            if (action == EditorInfo.IME_ACTION_SEARCH || event?.keyCode == KeyEvent.KEYCODE_ENTER) {
                if (event == null || event.action == KeyEvent.ACTION_DOWN) choose(0)
                true
            } else false
        }
        field.setOnKeyListener { _, key, event ->
            if (event.action != KeyEvent.ACTION_DOWN || key != KeyEvent.KEYCODE_DPAD_DOWN || matches.isEmpty()) false
            else {
                results.requestFocus()
                results.setSelection(0)
                true
            }
        }
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) { filter(); results.setSelection(0) }
        })
        status.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        with(agenda) {
            val cancel = button("Cancel", card, muted) { dismiss() }.apply { pad(6, 4) }
            val content = column().apply {
                background = sheetBackground()
                pad(Design.mobileGutter, if (compact) 6 else 14)
                if (!compact) add(row().apply {
                    add(label(Design.searchTasks, Design.summaryTitle, ink, true), 1f)
                    add(cancel)
                })
                add(row().apply {
                    field.leading(R.drawable.search, muted)
                    add(field, 1f)
                    square(clear, Design.mobileTarget, 6)
                    if (compact) {
                        status.maxWidth = dp(176)
                        add(status, gap = 8)
                        add(cancel, gap = 8)
                    }
                }, gap = if (compact) 0 else 8)
                if (!compact) add(status, gap = 12)
                addView(results, LinearLayout.LayoutParams(-1, 0, 1f).apply {
                    topMargin = dp(if (compact) 2 else 6)
                })
            }
            install(content, expand = true, focus = field.takeIf { saved?.getBoolean("focused") != false }, scroll = results)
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
