package app.focuscore.planner

import android.content.Context
import android.graphics.Color
import android.graphics.Outline
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.LayerDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.Space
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
    expand: () -> Unit, edit: () -> Unit, addLabel: String, capture: () -> Unit,
) = compactPlayer(session, clock, expand, addLabel, capture, task, edit,
    finishLabel = Design.endSession, finish = { stopSession(session) })

/** One player for a task, free focus, a stopwatch or a break. */
internal fun Agenda.compactPlayer(
    session: JSONObject, clock: SessionClock, expand: () -> Unit, addLabel: String, capture: () -> Unit,
    task: JSONObject? = null, edit: (() -> Unit)? = null, phaseChanged: Boolean = false,
    finishLabel: String, finish: () -> Unit,
) = column().apply {
    val paused = !session.isNull("pause")
    val tint = signal(session)
    val title = if (session.getBoolean("resting")) Design.breakTitle
        else task?.getString("title") ?: session.getString("title")
    val note = task?.optString("resumeNote").orEmpty()
    val contextLine = note.ifBlank { task?.nextStepTitle().orEmpty() }
    val target = Design.mobileTarget
    val config = resources.configuration
    // Four full touch targets flank the text. On a small phone give each
    // edge two controls, leaving the middle wide enough for hours and minutes.
    val textWidth = config.screenWidthDp - 2 * Design.mobileGutter - 4 * target - 12
    val stacked = textWidth < 110 * config.fontScale
    val noteButton = paused && task != null && textWidth - target >= 125 * config.fontScale
    val leading = FrameLayout(this@compactPlayer).apply {
        // Keep the unchecked circle aligned with the task rows above the player.
        addView(ImageView(this@compactPlayer).apply {
            if (task == null) {
                setImageDrawable(icon(R.drawable.chevron, ink))
                rotation = 180f
                scaleType = ImageView.ScaleType.FIT_CENTER
            } else background = shape(Color.TRANSPARENT, 12, tint)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, FrameLayout.LayoutParams(dp(Design.mobileIcon), dp(Design.mobileIcon), Gravity.CENTER))
        buttonFocus(tint)
        if (task == null) {
            // The adjacent title is the keyboard and screen reader target.
            setOnClickListener { expand() }
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            isFocusable = false
        } else {
            contentDescription = "Complete $title"
            tooltipText = contentDescription
            isFocusable = true
            accessibilityDelegate = buttonRole
            tag = TimerAction.Finish
            setOnClickListener { complete(task, session.getString("id")) }
        }
        focusPress()
    }
    val end = iconButton(R.drawable.stop, finishLabel, Color.TRANSPARENT, ink, finish).apply {
        tag = if (task != null) TimerAction.Stop else TimerAction.Finish
    }
    val toggle = FrameLayout(this@compactPlayer).apply {
        // Keep the arc with the transport as the countdown shrinks. A stopwatch
        // has no target; the daily total and goal keep their own clock callbacks.
        if (!session.countUp) {
            val ring = GoalRing(this@compactPlayer, tint)
            ring.progress = 1f - clock.progress
            clock.onProgress = { ring.progress = 1f - it }
            addView(ring)
        }
        addView(iconButton(if (paused) R.drawable.play_solid else R.drawable.pause_solid,
            if (paused) "Resume" else "Pause", ink, paper) {
            app.send(command(if (paused) "resume" else "pause").put("target", session.getString("id")))
        }.apply {
            tag = TimerAction.Toggle
            background = InsetDrawable(shape(ink, 22), dp(if (session.countUp) 2 else 5))
            focusPress()
        })
        if (phaseChanged) emphasizePhase()
    }
    val plus = iconButton(R.drawable.add, addLabel, Color.TRANSPARENT, ink, capture).apply {
        tag = TimerAction.Add
        background = InsetDrawable(shape(ink, 12).apply { alpha = if (dark) 28 else 16 }, dp(6))
        buttonFocus(ink, 14)
        focusPress()
    }
    setPadding(dp(Design.mobileGutter), 0, dp(Design.mobileGutter), dp(if (compactHeight) 3 else 8))
    add(row().apply {
        tag = task?.getString("id")
        val surface = shape(phaseField(session), Design.cardRadius)
        background = if (compactHeight || task == null) surface else
            LayerDrawable(arrayOf(surface, shape(tint, 2).apply { alpha = 78 })).apply {
                setLayerSize(1, dp(26), dp(3))
                setLayerGravity(1, Gravity.TOP or Gravity.CENTER_HORIZONTAL)
                setLayerInsetTop(1, dp(4))
            }
        pad(4, if (compactHeight) 3 else 8)
        if (stacked) add(column().apply {
            square(leading, target)
            square(end, target)
        }) else square(leading, target)
        add(column().apply {
            buttonFocus(tint, 12)
            accessibilityDelegate = buttonRole
            isFocusable = true
            minimumHeight = dp(target)
            gravity = Gravity.CENTER_VERTICAL
            contentDescription = Design.expandTimer
            tag = TimerAction.Expand
            setOnClickListener { expand() }
            if (edit != null) {
                tooltipText = "Expand timer · Hold to edit"
                setOnLongClickListener { edit(); true }
                val noteShortcut = paused && !noteButton
                setOnContextClickListener {
                    if (noteShortcut) resumeNote(session) else edit()
                    true
                }
                accessibilityDelegate = object : View.AccessibilityDelegate() {
                    override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                        buttonRole.onInitializeAccessibilityNodeInfo(host, info)
                        info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                            AccessibilityNodeInfo.AccessibilityAction.ACTION_LONG_CLICK.id, Design.editTask))
                        if (noteShortcut) info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                            AccessibilityNodeInfo.AccessibilityAction.ACTION_CONTEXT_CLICK.id, "Leave a note"))
                    }
                }
            }
            add(label(title, Design.taskTitle).apply {
                tag = "session-caption"
                contentDescription = "${session.phase()} · $title"
                maxLines = if (stacked && contextLine.isBlank() && !compactHeight) 2 else 1
                ellipsize = TextUtils.TruncateAt.END
                paint.isFakeBoldText = true
            })
            if (!compactHeight && contextLine.isNotBlank()) add(label(contextLine, Design.metadata, muted).apply {
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                if (note.isNotBlank()) contentDescription = "Resume note: $note"
            }, gap = 2)
            add(playerTiming(session, clock), gap = 2)
        }, 1f, 4)
        if (noteButton) {
            square(iconButton(R.drawable.note, "Leave a note", Color.TRANSPARENT, muted) {
                resumeNote(session)
            }.apply {
                tag = TimerAction.Note
                tooltipText = note.ifBlank { "Leave a note" }
            }, target)
        }
        if (stacked) add(column().apply {
            square(toggle, target)
            square(plus, target)
        }) else {
            square(end, target)
            square(toggle, target)
            square(plus, target)
        }
    })
}

/** Reflow the two labels together instead of shrinking or clipping a long clock. */
private fun Agenda.playerTiming(session: JSONObject, clock: SessionClock): LinearLayout {
    val tint = signal(session)
    val status = session.phase()
    val phase = label(if (status == Design.onBreak) "Remaining" else status, Design.metadata, tint)
    clock.apply {
        textSize = 15f
        paint.isFakeBoldText = true
        gravity = Gravity.START
        setTextColor(tint)
    }
    val gap = dp(8)
    return object : LinearLayout(this@playerTiming) {
        init {
            gravity = Gravity.TOP or Gravity.START
            add(phase)
            // The spacer takes no vertical space when the labels wrap.
            addView(Space(context), LayoutParams(gap, 0))
            add(clock)
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val available = MeasureSpec.getSize(widthMeasureSpec)
            val together = phase.paint.measureText(phase.text.toString()) + gap +
                clock.paint.measureText(clock.text.toString()) + dp(2) <= available
            orientation = if (together) HORIZONTAL else VERTICAL
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
}
