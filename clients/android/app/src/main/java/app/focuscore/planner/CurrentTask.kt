package app.focuscore.planner

import android.graphics.Color
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import org.json.JSONObject

/** The active task is its own player. It stays reachable while browsing another day. */
internal fun Agenda.currentTask(
    task: JSONObject, session: JSONObject, clock: SessionClock,
    expand: () -> Unit, edit: () -> Unit,
) = column().apply {
    val paused = !session.isNull("pause")
    val singleRow = compactHeight && resources.configuration.screenWidthDp >= 480
    val tint = signal(session)
    val title = task.getString("title")
    val id = session.getString("id")
    val note = task.optString("resumeNote")
    val steps = task.optJSONArray("subtasks")
    val next = steps?.let { (0 until it.length()).map(it::getJSONObject).firstOrNull { step -> !step.getBoolean("done") } }
    val context = note.ifBlank { next?.optString("title").orEmpty() }
    setPaddingRelative(dp(Design.mobileGutter), dp(if (compactHeight) 2 else 14), dp(Design.mobileGutter), 0)
    fun LinearLayout.play() {
        square(iconButton(if (paused) R.drawable.play else R.drawable.pause,
            if (paused) "Resume" else "Pause", tint, paper) {
            app.send(command(if (paused) "resume" else "pause").put("target", id))
        }.apply { tag = TimerAction.Toggle }, Design.mobileTarget, 6)
    }
    add(column().apply {
        tag = task.getString("id")
        pad(6, if (compactHeight) 3 else 8)
        background = shape(card, Design.cardRadius)
        add(row().apply {
            square(FrameLayout(this@currentTask).apply {
                contentDescription = "Complete $title"
                buttonFocus(tint)
                isFocusable = true
                accessibilityDelegate = buttonRole
                addView(View(this@currentTask).apply { background = shape(Color.TRANSPARENT, 14, tint) },
                    FrameLayout.LayoutParams(dp(Design.mobileIcon), dp(Design.mobileIcon), Gravity.CENTER))
                setOnClickListener { complete(task, id) }
            }, Design.mobileTarget)
            add(column().apply {
                buttonFocus(accent, 12)
                accessibilityDelegate = buttonRole
                isFocusable = true
                minimumHeight = dp(Design.mobileTarget)
                gravity = Gravity.CENTER_VERTICAL
                contentDescription = "Edit $title" + if (context.isBlank()) "" else ". $context"
                setOnClickListener { edit() }
                add(label(title, Design.mobileTaskTitle).apply {
                    maxLines = if (singleRow) 1 else 2
                    ellipsize = TextUtils.TruncateAt.END
                })
                if (!singleRow && context.isNotEmpty()) add(label(context, Design.metadata, muted).apply {
                    maxLines = 2
                    ellipsize = TextUtils.TruncateAt.END
                }, gap = 3)
            }, 1f, 4)
            if (!singleRow) square(iconButton(R.drawable.chevron, Design.expandTimer, Color.TRANSPARENT, muted, expand).apply {
                rotation = 180f
                tag = TimerAction.Expand
            }, Design.mobileTarget)
            if (singleRow) {
                clock.setTextColor(tint)
                addView(FrameLayout(this@currentTask).apply {
                    contentDescription = Design.expandTimer
                    tag = TimerAction.Expand
                    setOnClickListener { expand() }
                    addView(clock)
                }, LinearLayout.LayoutParams(dp(85), dp(48)))
                play()
            }
        })
        if (!singleRow) {
            add(row().apply {
                setPaddingRelative(dp(14), dp(5), dp(6), dp(3))
                add(column().apply {
                    isFocusable = true
                    buttonFocus(tint, 10)
                    accessibilityDelegate = buttonRole
                    setOnClickListener { expand() }
                    addView(clock.apply {
                        gravity = Gravity.START or Gravity.CENTER_VERTICAL
                        setAutoSizeTextTypeUniformWithConfiguration(14, 23, 1, TypedValue.COMPLEX_UNIT_DIP)
                        setTextColor(tint)
                    }, LinearLayout.LayoutParams(-1, dp(28)))
                    add(label(session.phase(), Design.metadata, muted).apply {
                        contentDescription = "${session.phase()} · $title"
                    })
                }, 1f)
                if (paused) square(iconButton(R.drawable.note, "Leave a note", Color.TRANSPARENT, muted) {
                    resumeNote(session)
                }.apply { tag = TimerAction.Note }, Design.mobileTarget)
                square(iconButton(R.drawable.stop, Design.endSession, Color.TRANSPARENT, ink) {
                    stopSession(session)
                }.apply { tag = TimerAction.Stop }, Design.mobileTarget)
                play()
            })
        }
    })
}
