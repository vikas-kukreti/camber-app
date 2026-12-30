package app.focuscore.planner

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.drawable.InsetDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.view.VelocityTracker
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Space
import android.widget.TextView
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
internal class TimerHandle(
    context: Context,
    private val drag: (Float) -> Unit,
    private val release: (Boolean, Float) -> Unit,
) : FrameLayout(context) {
    private val change = TimerChange(this)
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private val fling = resources.displayMetrics.density * 540
    private var downX = 0f
    private var downY = 0f
    private var tracking = false
    private var dragging = false
    private var velocity: VelocityTracker? = null

    fun resetTouch() {
        velocity?.recycle()
        velocity = null
        tracking = false
        dragging = false
    }

    override fun onViewRemoved(child: View) {
        change.removed(child)
        super.onViewRemoved(child)
        // A remote session change must not inherit a drag on the previous timer.
        if (!dragging) resetTouch()
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        change.layout(getChildAt(0))
    }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)
        change.draw(canvas)
    }

    override fun onDetachedFromWindow() {
        change.reset()
        super.onDetachedFromWindow()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                resetTouch()
                downX = event.rawX
                downY = event.rawY
                tracking = childCount > 0
                if (tracking) velocity = VelocityTracker.obtain()
                velocity?.addMovement(event)
                return super.dispatchTouchEvent(event) || tracking
            }
            MotionEvent.ACTION_MOVE -> if (tracking && !dragging) {
                val dx = abs(event.rawX - downX)
                val dy = downY - event.rawY
                if (maxOf(dx, abs(dy)) > slop) {
                    if (dy <= dx) resetTouch()
                    else {
                        dragging = true
                        val cancel = MotionEvent.obtain(event)
                        cancel.action = MotionEvent.ACTION_CANCEL
                        super.dispatchTouchEvent(cancel)
                        cancel.recycle()
                    }
                }
            }
        }
        val end = event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL ||
            event.actionMasked == MotionEvent.ACTION_POINTER_DOWN
        val tracker = velocity ?: return super.dispatchTouchEvent(event)
        tracker.addMovement(event)
        if (!dragging) {
            if (end) resetTouch()
            return super.dispatchTouchEvent(event)
        }
        val travel = top.coerceAtLeast(1)
        val distance = downY - event.rawY - slop
        val fraction = (distance / travel).coerceIn(0f, 1f)
        if (end) {
            tracker.computeCurrentVelocity(1000)
            val speed = -tracker.yVelocity
            val open = event.actionMasked == MotionEvent.ACTION_UP && speed > -fling &&
                (fraction >= .23f || (distance > slop && speed > fling))
            resetTouch()
            release(open, speed / travel)
        } else {
            drag(fraction)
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
    expand: () -> Unit, edit: () -> Unit, capture: () -> Unit,
): LinearLayout {
    val options = iconButton(R.drawable.more, "Timer options", Color.TRANSPARENT, ink) {
        timerOptions(session, task.optString("resumeNote").isNotBlank(), edit, capture)
    }.apply { tag = TimerAction.Options }
    return compactPlayer(session, clock, expand, options, task, edit,
        finishLabel = "Complete ${task.getString("title")}", finish = { complete(task, session.getString("id")) })
}

/** One player for a task, free focus, a stopwatch or a break. */
internal fun Agenda.compactPlayer(
    session: JSONObject, clock: SessionClock, expand: () -> Unit, trailing: View,
    task: JSONObject? = null, edit: (() -> Unit)? = null, phaseChanged: Boolean = false,
    finishLabel: String, finish: () -> Unit,
) = column().apply {
    tag = TimerIdentity(session.optString("id"), clock.hideDigits)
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
        add(playerTiming(session, status, tint, clock), gap = 2)
        if (!compactHeight && contextLine.isNotBlank()) add(label(contextLine, Design.metadata, muted).apply {
            tag = "session-context"
            maxLines = if (note.isNotBlank()) 2 else 1
            ellipsize = TextUtils.TruncateAt.END
            if (note.isNotBlank()) {
                leading(R.drawable.note, muted)
                contentDescription = "${Design.resumeNote}: $note"
            }
        }, gap = 2)
        if (!clock.hideDigits && !session.countUp && !session.optBoolean("preparing"))
            addView(timerProgress(clock, tint), LinearLayout.LayoutParams(-1, dp(2)).apply { topMargin = dp(4) })
    }
    // Keep the same face as the expanded timer, including during a drag.
    val toggle = pauseButton(session).apply {
        background = InsetDrawable(controlFace(ink), dp(3))
        tooltipText = contentDescription
    }
    val toggleIcon = toggle.getChildAt(0)
    val toggleLabel = toggle.getChildAt(1) as TextView
    val actions = row().apply {
        add(toggle, 1f)
        square(iconButton(session.finishIcon(), finishLabel, Color.TRANSPARENT, ink, finish).apply {
            tag = TimerAction.Finish
            background = InsetDrawable(controlFace(secondary), dp(3))
            scaleType = ImageView.ScaleType.FIT_CENTER
            pad((target - Design.mobileIcon) / 2)
            focusPress()
        }, target)
        square(trailing.apply { focusPress() }, target)
        if (phaseChanged) summary.findViewWithTag<View>("session-phase").accessibilityLiveRegion =
            View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    setPadding(dp(Design.mobileGutter), 0, dp(Design.mobileGutter), dp(if (compactHeight) 3 else 8))
    val card = object : LinearLayout(this@compactPlayer) {
        // Reserve the same space for both states so pausing never moves a control.
        private val controlsWidth = dp(target) * actions.childCount
        private val labelWidth = toggleLabel.paint.measureText(Design.resumeTimer).toInt() + dp(24)
        private val pillWidth = labelWidth + dp(Design.mobileIcon + 5)
        private val summaryWidth = dp(16) + (caption.textSize * if (session.countUp) 9f else 7.5f).toInt()
        // Give the task title and note room before adding text to the pause button.
        private val preferredWidth = if (task == null) summaryWidth else dp(16) + (caption.textSize * 11).toInt()

        init {
            tag = task?.getString("id")
            isBaselineAligned = false
            gravity = Gravity.CENTER_VERTICAL
            pad(6, if (compactHeight) 3 else 8)
            background = floatingSurface(phaseField(session), Design.cardRadius, 222)
            add(summary)
            add(actions)
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val available = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
            val stacked = available < controlsWidth + summaryWidth
            val otherButtons = controlsWidth - dp(target)
            val strip = when {
                stacked -> available
                available >= preferredWidth + otherButtons + pillWidth -> otherButtons + pillWidth
                else -> controlsWidth
            }
            orientation = if (stacked) VERTICAL else HORIZONTAL
            val space = strip - otherButtons
            toggleLabel.visibility = if (space >= labelWidth) VISIBLE else GONE
            toggleIcon.visibility = if (space in labelWidth until pillWidth) GONE else VISIBLE
            (toggleLabel.layoutParams as LayoutParams).marginStart = if (toggleIcon.visibility == VISIBLE) dp(5) else 0
            summary.layoutParams.width = if (stacked) available else available - strip
            actions.layoutParams.width = strip
            (actions.layoutParams as LayoutParams).topMargin = if (stacked) dp(4) else 0
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
    add(FrameLayout(this@compactPlayer).apply {
        addView(card, FrameLayout.LayoutParams(-1, -2))
        if (!compactHeight) addView(View(context).apply {
            tag = "session-grip"
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            background = shape(tint, 2).apply { alpha = 78 }
        }, FrameLayout.LayoutParams(dp(26), dp(3), Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = dp(4)
        })
    })
}

internal fun Agenda.timerMenu(task: JSONObject?, session: JSONObject): View =
    iconButton(R.drawable.more, "Timer options", Color.TRANSPARENT, ink) {
        timerOptions(session, task?.optString("resumeNote").orEmpty().isNotBlank(),
            task?.let { { editTimerTask(it) } }, { editTimerTask(null) })
    }.apply { tag = TimerAction.Options; focusPress() }

private fun Agenda.timerOptions(
    session: JSONObject, hasNote: Boolean, edit: (() -> Unit)?, capture: () -> Unit,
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
            // The same player stays attached while the user switches tabs.
            add(option(timerAddLabel, TimerAction.Add, capture))
            if (edit != null) {
                add(option(resumeNoteLabel(hasNote), TimerAction.Note) { resumeNote(session) })
                add(option(Design.editTask, TimerAction.Edit, edit))
            }
            divider(.6f)
            add(option(endKeepingTask, TimerAction.Stop) { stopSession(session) })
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
private fun Agenda.playerTiming(session: JSONObject, status: String, tint: Int, clock: SessionClock): LinearLayout {
    if (clock.hideDigits) return row().apply {
        add(label(status, Design.metadata, tint).apply { tag = "session-phase" })
        // Keep the clock attached and visible to Android so Progress and the goal still tick.
        addView(clock, LinearLayout.LayoutParams(0, 0))
    }
    val phase = label(if (status == Design.onBreak) "Remaining" else status, Design.metadata, tint).apply {
        tag = "session-phase"
    }
    clock.apply {
        textSize = 15f
        paint.isFakeBoldText = true
        gravity = Gravity.START
        setTextColor(tint)
    }
    val gap = dp(8)
    return object : LinearLayout(this@playerTiming) {
        // Reserve the longer state so a pause can't move the clock to a
        // different line or change the card's height on a narrow phone.
        private val phaseWidth = phase.paint.run {
            val running = when {
                session.getBoolean("resting") -> "Remaining"
                session.countUp -> "Counting up"
                else -> Design.focusing
            }
            maxOf(measureText(Design.paused), measureText(running), measureText(phase.text.toString()))
        }

        init {
            gravity = Gravity.TOP or Gravity.START
            clipChildren = false
            add(phase)
            // The spacer takes no vertical space when the labels wrap.
            addView(Space(context), LayoutParams(gap, 0))
            add(clock)
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val available = MeasureSpec.getSize(widthMeasureSpec)
            val time = if (session.optBoolean("preparing")) "00:05" else clock.text.toString()
            val together = phaseWidth + gap + clock.paint.measureText(time) + dp(2) <= available
            orientation = if (together) HORIZONTAL else VERTICAL
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
}
