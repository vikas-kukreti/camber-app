package app.focuscore.planner

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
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
import android.widget.ScrollView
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
        // Let the sides open early, then ease back into the card on the return trip.
        val inset = collapsed * collapsed
        val left = ((player.left + gutter) * inset).toInt()
        val right = view.width - ((view.width - player.right + gutter) * inset).toInt()
        val height = view.height - ((view.height - bottom) * collapsed).toInt()
        outline.setRoundRect(left, 0, right, height, radius * collapsed * (2f - collapsed))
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
    private var settle: ObjectAnimator? = null

    override fun onViewRemoved(child: View) {
        super.onViewRemoved(child)
        // A remote session change must not inherit a drag on the previous timer.
        tracking = false
        dragging = false
        settle?.cancel()
        translationY = 0f
    }

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                settle?.cancel()
                translationY = 0f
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
            MotionEvent.ACTION_MOVE -> if (dragging && ValueAnimator.areAnimatorsEnabled())
                translationY = -((downY - event.rawY).coerceIn(0f, height.toFloat()) * .12f)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                tracking = false
                val released = dragging && event.actionMasked == MotionEvent.ACTION_UP
                // Settle the lifted card underneath the expanding sheet without snapping it back first.
                if (released && translationY != 0f && ValueAnimator.areAnimatorsEnabled()) {
                    settle = ObjectAnimator.ofFloat(this, View.TRANSLATION_Y, 0f).apply {
                        duration = Design.pressMs.toLong()
                        start()
                    }
                } else translationY = 0f
                if (released && downY - event.rawY > slop * 4 && childCount > 0) expand()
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
    finishLabel = endKeepingTask, finish = { stopSession(session) })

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
    val status = session.phaseLabel(clock.hideDigits)
    val caption = label(title, Design.taskTitle).apply {
        tag = "session-caption"
        contentDescription = "$status · $title"
        maxLines = if (compactHeight) 1 else 2
        ellipsize = TextUtils.TruncateAt.END
        paint.isFakeBoldText = true
    }
    val summary = column().apply {
        buttonFocus(tint, 12)
        isFocusable = true
        minimumHeight = dp(target)
        gravity = Gravity.CENTER_VERTICAL
        pad(8, 2)
        contentDescription = Design.expandTimer
        tag = TimerAction.Expand
        setOnClickListener { expand() }
        if (edit != null) {
            tooltipText = "Expand timer · Hold to edit"
            setOnLongClickListener { edit(); true }
            setOnContextClickListener {
                if (paused) resumeNote(session) else edit()
                true
            }
        }
        accessibilityDelegate = object : View.AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                buttonRole.onInitializeAccessibilityNodeInfo(host, info)
                if (edit == null) return
                info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                    AccessibilityNodeInfo.AccessibilityAction.ACTION_LONG_CLICK.id, Design.editTask))
                if (paused) info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                    AccessibilityNodeInfo.AccessibilityAction.ACTION_CONTEXT_CLICK.id, resumeNoteLabel(note.isNotBlank())))
            }
        }
        add(caption)
        add(playerTiming(status, tint, clock), gap = 2)
        if (!compactHeight && contextLine.isNotBlank()) add(label(contextLine, Design.metadata, muted).apply {
            maxLines = if (note.isNotBlank()) 2 else 1
            ellipsize = TextUtils.TruncateAt.END
            if (note.isNotBlank()) contentDescription = "Resume note: $note"
        }, gap = 2)
        if (!clock.hideDigits && !session.countUp && !session.optBoolean("preparing"))
            addView(timerProgress(clock, tint), LinearLayout.LayoutParams(-1, dp(2)).apply { topMargin = dp(4) })
    }
    val toggleLabel = label(if (paused) "Resume" else "Pause", 15, paper).apply {
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    val toggleIcon = ImageView(this@compactPlayer).apply {
        setImageDrawable(icon(if (paused) R.drawable.play_solid else R.drawable.pause_solid, paper))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    val actions = row().apply {
        add(row().apply {
            tag = TimerAction.Toggle
            minimumHeight = dp(target)
            gravity = Gravity.CENTER
            background = InsetDrawable(shape(ink, 24), dp(3))
            isFocusable = true
            accessibilityDelegate = buttonRole
            contentDescription = toggleLabel.text
            tooltipText = contentDescription
            buttonFocus(paper)
            focusPress()
            setOnClickListener { toggleSession(session) }
            square(toggleIcon, Design.mobileIcon)
            add(toggleLabel, gap = 5)
        }, 1f)
        val end = if (task == null) iconButton(
            if (finishLabel == Design.finishTask) R.drawable.check else R.drawable.stop,
            finishLabel, Color.TRANSPARENT, ink, finish)
            else iconButton(R.drawable.check, "Complete $title", Color.TRANSPARENT, tint) {
                complete(task, session.getString("id"))
            }
        square(end.apply {
            tag = TimerAction.Finish
            background = InsetDrawable(shape(tint, 22).apply { alpha = if (dark) 42 else 24 }, dp(5))
            focusPress()
        }, target)
        if (task != null) square(iconButton(R.drawable.more, "Timer options", Color.TRANSPARENT, ink) {
            timerOptions(session, note.isNotBlank(), edit, finishLabel, finish)
        }.apply { tag = TimerAction.Options; focusPress() }, target)
        square(iconButton(R.drawable.add, addLabel, Color.TRANSPARENT, ink, capture).apply {
            tag = TimerAction.Add
            focusPress()
        }, target)
        if (phaseChanged) emphasizePhase()
    }
    setPadding(dp(Design.mobileGutter), 0, dp(Design.mobileGutter), dp(if (compactHeight) 3 else 8))
    add(object : LinearLayout(this@compactPlayer) {
        // Reserve the same space for both states so pausing never moves a control.
        private val controlsWidth = dp(target) * actions.childCount
        private val labelWidth = toggleLabel.paint.measureText("Resume").toInt() + dp(24)
        private val pillWidth = labelWidth + dp(Design.mobileIcon + 5)
        private val summaryWidth = dp(16) + (caption.textSize * if (session.countUp) 9f else 7.5f).toInt()

        init {
            tag = task?.getString("id")
            isBaselineAligned = false
            gravity = Gravity.CENTER_VERTICAL
            pad(6, if (compactHeight) 3 else 8)
            val surface = shape(phaseField(session), Design.cardRadius)
            background = if (compactHeight) surface else
                LayerDrawable(arrayOf(surface, shape(tint, 2).apply { alpha = 78 })).apply {
                    setLayerSize(1, dp(26), dp(3))
                    setLayerGravity(1, Gravity.TOP or Gravity.CENTER_HORIZONTAL)
                    setLayerInsetTop(1, dp(4))
                }
            add(summary)
            add(actions)
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val available = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
            val stacked = available < controlsWidth + summaryWidth
            val otherButtons = controlsWidth - dp(target)
            val strip = when {
                stacked -> available
                available >= summaryWidth + otherButtons + pillWidth -> otherButtons + pillWidth
                else -> controlsWidth
            }
            orientation = if (stacked) VERTICAL else HORIZONTAL
            val space = strip - otherButtons
            toggleLabel.visibility = if (space >= labelWidth) VISIBLE else GONE
            toggleIcon.visibility = if (space in labelWidth until pillWidth) GONE else VISIBLE
            summary.layoutParams.width = if (stacked) available else available - strip
            actions.layoutParams.width = strip
            (actions.layoutParams as LayoutParams).topMargin = if (stacked) dp(4) else 0
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    })
}

private fun Agenda.timerOptions(
    session: JSONObject, hasNote: Boolean, edit: (() -> Unit)?, finishLabel: String, finish: () -> Unit,
) {
    if (currentPage != null) return
    val page = PlannerPage(this, Presentation.Sheet)
    var pending: (() -> Unit)? = null
    fun option(label: String, action: TimerAction, run: () -> Unit) =
        button(label, Color.TRANSPARENT, ink) {
            if (!page.closing) {
                pending = run
                page.dismiss()
            }
        }.apply {
            tag = action
            contentDescription = label
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            pad(4, 10)
        }
    page.install(column().apply {
        pad(Design.mobileGutter, 12)
        add(sheetHeader("Timer options", sheetAction("Done", page::dismiss)))
        val options = column().apply {
            add(option(resumeNoteLabel(hasNote), TimerAction.Note) { resumeNote(session) })
            if (edit != null) add(option(Design.editTask, TimerAction.Edit, edit))
            divider(.6f)
            add(option(finishLabel, TimerAction.Stop, finish))
        }
        addView(ScrollView(this@timerOptions).apply { addView(options) }, LinearLayout.LayoutParams(-1, -2, 1f))
    })
    page.onClosed = {
        // Do not open an editor or stop another timer if a sync replaced this session.
        if (app.view?.optJSONObject("session")?.optString("id") == session.optString("id")) pending?.invoke()
    }
    page.show()
}

/** Reflow the two labels together instead of shrinking or clipping a long clock. */
private fun Agenda.playerTiming(status: String, tint: Int, clock: SessionClock): LinearLayout {
    if (clock.hideDigits) return row().apply {
        add(label(status, Design.metadata, tint))
        // Keep the clock attached and visible to Android so Progress and the goal still tick.
        addView(clock, LinearLayout.LayoutParams(0, 0))
    }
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
