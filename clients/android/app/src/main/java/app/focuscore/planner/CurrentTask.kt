package app.focuscore.planner

import android.content.Context
import android.graphics.Color
import android.graphics.Outline
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.LinearLayout
import org.json.JSONObject
import kotlin.math.abs

/** Clip the moving sheet to the player without scaling text or relaying out the clock. */
internal class TimerOutline(host: Agenda, private val player: TimerHandle) : ViewOutlineProvider() {
    private val gutter = host.dp(Design.mobileGutter)
    private val radius = host.dp(Design.cardRadius)
    var collapsed = 0f

    override fun getOutline(view: View, outline: Outline) {
        val bottom = player.getChildAt(0)?.let { player.height - it.paddingBottom } ?: player.height
        val left = ((player.left + gutter) * collapsed).toInt()
        val right = view.width - ((view.width - player.right + gutter) * collapsed).toInt()
        val height = view.height - ((view.height - bottom) * collapsed).toInt()
        outline.setRoundRect(left, 0, right, height, radius * (collapsed * 3).coerceAtMost(1f))
    }
}

/** An upward drag belongs to the timer. A tap still reaches the original control. */
@android.annotation.SuppressLint("ViewConstructor") // Only the agenda can supply the expand action.
internal class TimerHandle(context: Context, private val expand: () -> Unit) : FrameLayout(context) {
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private var downX = 0f
    private var downY = 0f
    private var tracking = false
    private var dragging = false

    override fun onViewRemoved(child: View) {
        super.onViewRemoved(child)
        // A remote session change must not inherit a drag on the previous timer.
        tracking = false
        dragging = false
        translationY = 0f
    }

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.rawX
                downY = event.rawY
                tracking = childCount > 0
                dragging = false
            }
            MotionEvent.ACTION_MOVE -> if (tracking) {
                val dx = abs(event.rawX - downX)
                val dy = downY - event.rawY
                if (maxOf(dx, abs(dy)) > slop) {
                    tracking = dy > dx
                    dragging = tracking
                    return dragging
                }
            }
            MotionEvent.ACTION_POINTER_DOWN -> tracking = false
        }
        return false
    }

    @android.annotation.SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        // A drag can start between buttons, where no child owns the touch.
        if (!dragging && tracking && event.actionMasked == MotionEvent.ACTION_MOVE) onInterceptTouchEvent(event)
        if (!tracking) return false
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> if (android.animation.ValueAnimator.areAnimatorsEnabled())
                translationY = -((downY - event.rawY).coerceIn(0f, height.toFloat()) * .12f)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                tracking = false
                translationY = 0f
                if (dragging && event.actionMasked == MotionEvent.ACTION_UP &&
                    downY - event.rawY > slop * 4 && childCount > 0)
                    expand()
            }
        }
        return true
    }
}

internal fun Surfaces.phaseField(session: JSONObject) = when {
    !session.isNull("pause") -> Design.pauseField(dark)
    session.getBoolean("resting") -> Design.breakField(dark)
    else -> Design.focusField(dark)
}

/** The active task appears only here, even when switching days or looking in Inbox. */
internal fun Agenda.currentTask(
    task: JSONObject, session: JSONObject, clock: SessionClock,
    expand: () -> Unit, edit: () -> Unit,
) = column().apply {
    val paused = !session.isNull("pause")
    val tint = signal(session)
    val title = task.getString("title")
    val id = session.getString("id")
    val narrow = resources.configuration.screenWidthDp < 360 || resources.configuration.fontScale > 1.25f
    val note = task.optString("resumeNote")
    val contextLine = note.ifBlank { task.nextStepTitle().orEmpty() }
    setPadding(dp(Design.mobileGutter), 0, dp(Design.mobileGutter), dp(if (compactHeight) 3 else 8))
    add(row().apply {
        tag = task.getString("id")
        pad(6, if (compactHeight) 4 else 8)
        background = shape(phaseField(session), Design.cardRadius)
        val ring = GoalRing(this@currentTask, tint)
        ring.progress = clock.progress
        clock.onProgress = { ring.progress = it }
        square(FrameLayout(this@currentTask).apply {
            contentDescription = "Complete $title"
            buttonFocus(tint)
            isFocusable = true
            accessibilityDelegate = buttonRole
            addView(ring, FrameLayout.LayoutParams(dp(28), dp(28), Gravity.CENTER))
            setOnClickListener { complete(task, id) }
        }, Design.mobileTarget)
        add(column().apply {
            buttonFocus(tint, 12)
            accessibilityDelegate = buttonRole
            isFocusable = true
            minimumHeight = dp(Design.mobileTarget)
            gravity = Gravity.CENTER_VERTICAL
            contentDescription = Design.expandTimer
            tooltipText = "Expand timer · Hold to edit"
            tag = TimerAction.Expand
            setOnClickListener { expand() }
            setOnLongClickListener { edit(); true }
            add(label(title, Design.taskTitle).apply {
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                paint.isFakeBoldText = true
            })
            if (!compactHeight && contextLine.isNotBlank()) add(label(contextLine, Design.metadata, muted).apply {
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }, gap = 2)
            add(row().apply {
                val phase = label(session.phase(), Design.metadata, tint).apply {
                    maxLines = 1
                    setAutoSizeTextTypeUniformWithConfiguration(10, Design.metadata, 1, TypedValue.COMPLEX_UNIT_DIP)
                    contentDescription = "${session.phase()} · $title"
                }
                val timeWidth = if (clock.text.length > 5 || session.countUp) 64 else 45
                addView(clock.apply {
                    gravity = Gravity.START or Gravity.CENTER_VERTICAL
                    setAutoSizeTextTypeUniformWithConfiguration(10, 15, 1, TypedValue.COMPLEX_UNIT_DIP)
                    setTextColor(tint)
                }, LinearLayout.LayoutParams(dp(timeWidth), dp(21)))
                addView(phase, LinearLayout.LayoutParams(0, dp(21), 1f).apply { marginStart = dp(3) })
            }, gap = 2)
        }, 1f, 3)
        if (paused && !narrow) square(iconButton(R.drawable.note, "Leave a note", Color.TRANSPARENT, muted) {
            resumeNote(session)
        }.apply {
            tag = TimerAction.Note
            tooltipText = note.ifBlank { "Leave a note" }
        }, Design.mobileTarget)
        square(iconButton(R.drawable.stop, Design.endSession, Color.TRANSPARENT, ink) {
            stopSession(session)
        }.apply { tag = TimerAction.Stop }, Design.mobileTarget)
        square(iconButton(if (paused) R.drawable.play else R.drawable.pause,
            if (paused) "Resume" else "Pause", ink, paper) {
            app.send(command(if (paused) "resume" else "pause").put("target", id))
        }.apply { tag = TimerAction.Toggle; focusPress() }, Design.mobileTarget)
    })
}
