package app.focuscore.planner

import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.KeyEvent
import android.view.View
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import org.json.JSONObject

/** Keep a separate draft per destination as the plan changes under a live sync. */
internal class CaptureBar(
    private val host: Agenda,
    private val details: (day: String, text: String) -> Unit,
) {
    var drafts = Bundle()
    private var destination: String? = null
    private var addLabel = Design.addTask
    private var showTimer = false
    private var saving = false
    val field = host.field(Design.addTask).apply {
        background = null
        minimumHeight = host.dp(Design.mobileTarget)
        setPaddingRelative(0, 0, host.dp(6), 0)
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        typeface = host.regular
        imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        setOnEditorActionListener { _, action, event ->
            if (action == EditorInfo.IME_ACTION_SEND || action == EditorInfo.IME_ACTION_DONE ||
                event?.keyCode == KeyEvent.KEYCODE_ENTER) {
                if (event == null || event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) submit()
                true
            } else false
        }
    }
    fun openEditor(day: String) {
        if (saving) return
        val raw = drafts.getString(day).orEmpty()
        drafts.remove(day)
        if (day == destination) field.setText("")
        blur()
        details(day, raw)
    }
    private val plus = host.iconButton(R.drawable.add, Design.addTask, Color.TRANSPARENT, host.accent) {
        destination?.let(::openEditor)
    }
    private val send = host.iconButton(R.drawable.submit, "Save task", host.actionFill, Color.WHITE, ::submit)
    private val hint = host.button("", Color.TRANSPARENT, host.accent) { destination?.let(::openEditor) }.apply {
        textSize = Design.metadata.toFloat()
        maxLines = 2
        ellipsize = android.text.TextUtils.TruncateAt.END
    }
    private val clock = host.iconButton(R.drawable.clock, Design.pomodoro, Color.TRANSPARENT, host.ink) {
        host.startTimer(host.preferredStart(null), "")
    }
    private val timer = with(host) {
        row().apply {
            background = floatingSurface(card, 24)
            square(clock, Design.mobileTarget)
            square(iconButton(R.drawable.chevron, Design.focusDuration, Color.TRANSPARENT, muted) {
                quickDuration()
            }, Design.mobileTarget)
        }
    }
    private val entry = with(host) {
        row().apply {
            background = floatingSurface(card, 24)
            square(plus, Design.mobileTarget)
            add(field, 1f)
            square(send, Design.mobileTarget)
        }
    }
    val root = with(host) {
        column().apply {
            pad(Design.mobileGutter, if (compactHeight) 3 else 10)
            add(hint)
            add(row().apply {
                add(entry, 1f)
                add(timer, gap = 6)
            })
        }
    }
    private var running = false
    init {
        // A remote start can arrive mid-sentence. Let the focused field finish
        // that draft, then yield its place when Back dismisses the keyboard.
        var keyboardOpen = false
        root.setOnApplyWindowInsetsListener { _, insets ->
            @Suppress("DEPRECATION")
            val open = if (Build.VERSION.SDK_INT >= 30) insets.isVisible(WindowInsets.Type.ime())
                else insets.systemWindowInsetBottom > host.dp(100)
            // A field left focused after Back would also reappear on a later remote start.
            if (keyboardOpen && !open && (running || field.isInTouchMode)) field.clearFocus()
            keyboardOpen = open
            insets
        }
        field.onFocusChangeListener = View.OnFocusChangeListener { _, focused ->
            entry.foreground = if (focused) host.focusOutline(host.accent, 24) else null
            root.requestApplyInsets()
        }
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable) {
                destination?.let { if (s.isEmpty()) drafts.remove(it) else drafts.putString(it, s.toString()) }
                update()
            }
        })
    }

    fun bind(day: String, label: String, active: Boolean, dayTab: Boolean) {
        running = active
        showTimer = dayTab && !active
        addLabel = label
        if (field.hint != label) field.hint = label
        if (day != destination) {
            destination = day
            field.setText(drafts.getString(day).orEmpty())
            field.setSelection(field.length())
        }
        if (!active) {
            val watch = host.defaultCountUp
            clock.contentDescription = if (watch) "Start stopwatch" else Design.pomodoro
            clock.tooltipText = clock.contentDescription
        }
        update()
    }

    private fun update() {
        val day = destination ?: return
        val text = field.text.toString().trim()
        val empty = text.isEmpty()
        if (root.isShown && root.isLaidOut && (send.visibility == View.VISIBLE) == empty &&
            android.animation.ValueAnimator.areAnimatorsEnabled()) {
            // Keep the editor and its cursor attached when the action changes.
            android.transition.TransitionManager.beginDelayedTransition(root, android.transition.TransitionSet().apply {
                addTransition(android.transition.ChangeBounds().addTarget(entry).addTarget(field))
                addTransition(android.transition.Fade().addTarget(send).addTarget(timer))
                duration = Design.arrivalMs.toLong()
            })
        }
        timer.visibility = if (showTimer && empty) View.VISIBLE else View.GONE
        // Let an enlarged date hint wrap; keep a typed task on one scrolling line.
        val lines = if (field.length() == 0) 3 else 1
        if (field.maxLines != lines) {
            field.maxLines = lines
            field.setHorizontallyScrolling(lines == 1)
        }
        send.visibility = if (empty) View.GONE else View.VISIBLE
        plus.contentDescription = when {
            running || !empty -> "Edit task details"
            else -> addLabel
        }
        plus.tooltipText = plus.contentDescription
        plus.setImageDrawable(host.icon(if (empty && !running) R.drawable.add else R.drawable.calendar, host.accent))
        val parsed = if (empty) null else host.quickParse(text, day)
        hint.visibility = if (parsed?.optBoolean("parsed") == true) View.VISIBLE else View.GONE
        if (hint.visibility == View.VISIBLE && parsed != null) {
            val date = parsed.optString("day")
            val summary = buildList {
                add(when (date) {
                    "" -> Design.inbox
                    LocalDate.now().toString() -> "Today"
                    LocalDate.now().plusDays(1).toString() -> "Tomorrow"
                    else -> LocalDate.parse(date).format(DateTimeFormatter.ofPattern("EEE, MMM d"))
                })
                if (!parsed.isNull("minute")) add(host.clockText(LocalTime.ofSecondOfDay(parsed.getInt("minute") * 60L)))
                if (parsed.optInt("minutes") > 0) add(durationText(parsed.getInt("minutes")))
                if (parsed.optString("repeat") != "none") add(parsed.getString("repeat").replaceFirstChar { it.uppercase() })
            }.joinToString(" · ")
            hint.text = summary
            hint.contentDescription = "Edit schedule: $summary"
        }
    }

    fun blur() {
        if (!field.hasFocus()) return
        host.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(field.windowToken, 0)
        field.clearFocus()
    }

    private fun submit() {
        if (saving || field.text.isBlank()) return
        val day = destination ?: return
        val raw = field.text.toString()
        val task = host.quickParse(raw, day)
        val scheduled = task.getString("day")
        if (scheduled.isNotEmpty() && scheduled < LocalDate.now().toString()) {
            openEditor(day)
            return
        }
        saving = true
        host.app.send(command("save").put("task", task), failure = {
            saving = false
            host.app.message(it)
        }) {
            saving = false
            if (drafts.getString(day) == raw) {
                drafts.remove(day)
                if (day == destination) {
                    field.setText("")
                    blur()
                }
            }
            if (host.isDestroyed || host.isFinishing) return@send
            val target = task.getString("day")
            if (day != target) host.showDestination(target)
        }
    }
}

/** A thought is saved as typed. Dates mentioned in a distraction never schedule it. */
internal fun Agenda.captureThought(initial: String = "") = jot(null, initial)
internal fun Agenda.resumeNote(session: JSONObject) {
    val task = app.view?.tasks()?.find { it.getString("id") == session.optString("task") } ?: return
    jot(task, task.optString("resumeNote"))
}

internal fun Agenda.restoreJot(saved: Bundle) {
    val task = saved.getString("task")?.let(::JSONObject)
    jot(task, saved.getString("initial").orEmpty(), saved.getBundle("input"))
}

private fun Agenda.jot(task: JSONObject?, initial: String, draft: Bundle? = null) {
    val thought = task == null
    val input = field(if (thought) "What's on your mind?" else Design.resumeNote).apply {
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        typeface = regular
        restoreInput(draft, initial)
        imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_EXTRACT_UI
    }
    val body = column().apply {
        add(input)
        add(label(if (thought) "Saved to Inbox without interrupting your focus." else task!!.getString("title"),
            Design.metadata, muted), gap = 8)
    }
    val page = formPage(if (thought) "Capture a thought" else resumeNoteLabel(initial.isNotBlank()), body,
        focus = input, modal = true, dismissed = { jotDraft = null },
        confirmDiscard = { input.text.toString() != initial }) { page ->
        val value = input.text.toString().trim()
        if (thought && value.isEmpty()) return@formPage
        val cmd = if (task == null) command("save").put("task", JSONObject().put("title", value)
            .put("day", "").put("minutes", 0).put("repeat", "none"))
        else command("resumeNote").put("target", task.getString("id"))
            .put("version", task.getString("version")).put("value", value)
        if (page.beginWrite()) app.send(cmd, failure = {
            page.restoreControls()
            app.message(it)
        }) {
            page.dismiss()
            if (thought) app.message("Saved to Inbox")
        }
    }
    jotDraft = {
        if (page.closing || page.fieldAction?.isEnabled == false) null else Bundle().apply {
            putString("task", task?.toString())
            putString("initial", initial)
            putBundle("input", input.inputState())
        }
    }
    input.setOnEditorActionListener { _, action, event ->
        if (action == EditorInfo.IME_ACTION_DONE || event?.keyCode == KeyEvent.KEYCODE_ENTER) {
            if (event == null || event.action == KeyEvent.ACTION_DOWN) page.fieldAction?.performClick()
            true
        } else false
    }
}
