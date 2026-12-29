package app.focuscore.planner

import android.text.Editable
import android.text.TextWatcher
import android.view.*
import android.view.inputmethod.EditorInfo
import android.widget.*
import org.json.JSONObject

/** Filter only while the page is open. Reuse native rows for long lists. */
internal class TaskSearch(
    private val agenda: Agenda,
    saved: android.os.Bundle?,
    addLabel: String,
    private val open: (JSONObject) -> Unit,
) : PlannerPage(agenda, Presentation.ExpandedSheet) {
    private val compact = agenda.compactHeight
    private val field = agenda.field(agenda.resources.configuration.run {
        if (screenWidthDp < 340 || fontScale > 1.3f) "Search" else Design.searchHint
    })
    private val query get() = this.field.text.toString()
    private val clear = agenda.iconButton(R.drawable.clear, Design.clearSearch, android.graphics.Color.TRANSPARENT, agenda.muted) {
        field.text.clear()
        field.beginEditing()
    }
    private val results = ListView(agenda)
    var newTaskName: String? = null
        private set
    private val create = agenda.button(addLabel) {
        newTaskName = query.trim()
        // The editor takes focus on the same frame Search detaches. Hiding the IME here
        // can deliver a late hide to the new field after it has already begun editing.
        dismiss(keepKeyboard = true)
    }
    private val status = agenda.label("", Design.metadata, agenda.muted)
    private var tasks = emptyList<JSONObject>()
    private var matches = emptyList<JSONObject>()

    private val rows = object : BaseAdapter() {
        override fun getCount() = matches.size
        override fun getItem(position: Int) = matches[position]
        override fun getItemId(position: Int) = position.toLong()

        override fun getView(position: Int, reused: View?, parent: ViewGroup): View = with(agenda) {
            val row = reused as? LinearLayout ?: column().apply {
                minimumHeight = dp(Design.mobileTarget)
                pad(6, if (compact) 6 else 12)
                add(label("", Design.taskTitle).apply {
                    maxLines = 3
                    ellipsize = android.text.TextUtils.TruncateAt.END
                })
                add(label("", Design.metadata, muted), gap = 4)
            }
            val item = getItem(position)
            (row.getChildAt(0) as TextView).text = item.getString("title")
            (row.getChildAt(1) as TextView).text = taskDetails(item, showDay = true)
            row
        }
    }

    init {
        fieldAction = clear
        inputTransfer = create
        results.adapter = rows
        results.divider = android.graphics.drawable.ColorDrawable(agenda.stroke)
        results.dividerHeight = agenda.dp(1)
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
            val cancel = sheetAction("Cancel", ::dismiss)
            val content = column().apply {
                pad(Design.mobileGutter, if (compact) 6 else 14)
                if (!compact) add(sheetHeader(Design.searchTasks, cancel))
                add(row().apply {
                    // Keep the field and cursor in place when Clear appears.
                    val target = dp(Design.mobileTarget)
                    field.leading(R.drawable.search, muted)
                    field.setPaddingRelative(dp(12), dp(8), target, dp(8))
                    add(FrameLayout(agenda).apply {
                        addView(field, FrameLayout.LayoutParams(-1, -2))
                        addView(clear, FrameLayout.LayoutParams(target, target, Gravity.END or Gravity.CENTER_VERTICAL))
                    }, 1f)
                    if (compact) {
                        status.maxWidth = dp(minOf(176, resources.configuration.screenWidthDp / 3))
                        add(status, gap = 8)
                        add(cancel, gap = 8)
                    }
                }, gap = if (compact) 0 else 8)
                if (!compact) add(status, gap = 12)
                addView(create, LinearLayout.LayoutParams(-2, -2).apply {
                    topMargin = dp(if (compact) 2 else 12)
                })
                addView(results, LinearLayout.LayoutParams(-1, 0, 1f).apply {
                    topMargin = dp(if (compact) 2 else 6)
                })
            }
            install(content, focus = field.takeIf { saved?.getBoolean("focused") != false }, scroll = results)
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
        create.visibility = if (tasks.isEmpty()) View.VISIBLE else View.GONE
        val term = query.trim()
        matches = if (term.isEmpty()) tasks else tasks.filter { task ->
            task.getString("title").contains(term, ignoreCase = true) ||
                task.optString("resumeNote").contains(term, ignoreCase = true) ||
                task.optString("notes").contains(term, ignoreCase = true) ||
                task.optJSONArray("subtasks")?.let { steps ->
                    (0 until steps.length()).any {
                        steps.getJSONObject(it).getString("title").contains(term, ignoreCase = true)
                    }
                } == true
        }
        status.text = when {
            tasks.isEmpty() -> Design.noOpenTasks
            matches.isEmpty() -> Design.noMatches
            else -> "${Design.searchScope} · ${matches.size}"
        }
        rows.notifyDataSetChanged()
    }

    private fun choose(index: Int) {
        if (closing) return
        val item = matches.getOrNull(index) ?: return
        dismiss()
        open(item)
    }
}
