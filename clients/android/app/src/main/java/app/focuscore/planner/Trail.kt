package app.focuscore.planner

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.*
import android.view.Gravity
import android.view.View
import android.view.animation.LinearInterpolator
import android.widget.LinearLayout
import android.widget.ScrollView
import org.json.JSONObject
import java.time.LocalTime
import kotlin.math.min
import kotlin.math.sin

internal enum class Trail(
    val key: String, val sky: Int, val ink: Int, val ground: Int,
    val accent: Int, val line: Int, val art: Int, val focus: Int, val rest: Int, val done: Int,
) {
    Blossom("blossom", 0xffffede5.toInt(), 0xff54273a.toInt(), 0xff48283d.toInt(),
        0xffffd4cc.toInt(), 0xffbb253f.toInt(), R.drawable.trail_blossom, R.drawable.trail_blossom_focus,
        R.drawable.trail_blossom_rest, R.drawable.trail_blossom_done),
    Summit("summit", 0xfff4f1dc.toInt(), 0xff19382c.toInt(), 0xff19382c.toInt(),
        0xffe1f09e.toInt(), 0xffda612d.toInt(), R.drawable.trail_summit, R.drawable.trail_summit_focus,
        R.drawable.trail_summit_rest, R.drawable.trail_summit_done),
    Aurora("aurora", 0xff0b112b.toInt(), 0xfffff8e5.toInt(), 0xff09172c.toInt(),
        0xffffcf84.toInt(), 0xffffbf62.toInt(), R.drawable.trail_aurora, R.drawable.trail_aurora_focus,
        R.drawable.trail_aurora_rest, R.drawable.trail_aurora_done);

    companion object {
        val footerInk = 0xfffff5e5.toInt()
        const val secondary = 0x20ffffff
        fun at(hour: Int = LocalTime.now().hour) = when (hour) {
            in Design.blossomHour until Design.summitHour -> Blossom
            in Design.summitHour until Design.auroraHour -> Summit
            else -> Aurora
        }
    }
}

// A normal foreground tick can cross one waypoint. Never celebrate a seek or a restored clock.
internal fun crossedWaypoint(from: Float, to: Float, durationMs: Long) =
    to < 1f && (to - from) * durationMs in 0f..1500f && (from * 4).toInt() < (to * 4).toInt()

/** Routes are sampled at equal distances in the background's 390 × 460 coordinate space. */
internal class TrailView(
    context: Context, private val trail: Trail, private val resting: Boolean,
    private val paused: Boolean, private val durationMs: Long,
) : View(context) {
    private val route = resources.openRawResource(R.raw.trails).bufferedReader().use {
        val points = JSONObject(it.readText()).getJSONArray(trail.key)
        Array(points.length()) { i ->
            val p = points.getJSONArray(i)
            PointF(p.getDouble(0).toFloat(), p.getDouble(1).toFloat())
        }
    }
    private val scene = context.getDrawable(trail.art)!!.apply { setBounds(0, 0, 390, 460) }
    private val pip = context.getDrawable(if (resting || paused) trail.rest else trail.focus)!!
    private val complete by lazy { context.getDrawable(trail.done)!! }
    private val line = Path()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private var progress = 0f
    private var animation: ValueAnimator? = null
    private var reaction: ValueAnimator? = null
    private var beat = 1f
    private var waypoint = false

    init { importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO }

    fun react(checkpoint: Boolean) {
        if (!isShown || windowVisibility != VISIBLE || !ValueAnimator.areAnimatorsEnabled()) return
        reaction?.cancel()
        waypoint = checkpoint
        reaction = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = if (checkpoint) 820 else 360
            interpolator = LinearInterpolator()
            addUpdateListener { beat = it.animatedFraction; invalidate() }
            start()
        }
    }

    fun update(elapsed: Float) {
        val next = if (resting) 1f else elapsed.coerceIn(0f, 1f)
        if (next == progress) return
        animation?.cancel()
        // Interpolate a visible step. Never replay time spent offscreen.
        if (!isShown || !isLaidOut || paused || resting || (next - progress) * durationMs !in 0f..1500f ||
            !ValueAnimator.areAnimatorsEnabled()) {
            progress = next
            invalidate()
            return
        }
        animation = ValueAnimator.ofFloat(progress, next).apply {
            duration = 320
            addUpdateListener {
                val value = it.animatedValue as Float
                if (crossedWaypoint(progress, value, durationMs)) react(true)
                progress = value
                invalidate()
            }
            start()
        }
    }

    override fun onVisibilityAggregated(isVisible: Boolean) {
        super.onVisibilityAggregated(isVisible)
        if (!isVisible) {
            animation?.cancel()
            reaction?.cancel()
            beat = 1f
        }
    }

    override fun onDetachedFromWindow() {
        animation?.cancel()
        reaction?.cancel()
        beat = 1f
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        val sx = width / 390f
        val sy = height / 460f
        val pos = route.lastIndex * progress
        val index = min(pos.toInt(), route.lastIndex - 1)
        val a = route[index]
        val b = route[index + 1]
        val x = a.x + (b.x - a.x) * (pos - index)
        val y = a.y + (b.y - a.y) * (pos - index)
        canvas.save()
        canvas.scale(sx, sy)
        scene.draw(canvas)
        line.rewind()
        line.moveTo(route.first().x, route.first().y)
        for (i in 1..index) line.lineTo(route[i].x, route[i].y)
        line.lineTo(x, y)
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 5.4f
        paint.color = trail.line
        canvas.drawPath(line, paint)
        canvas.restore()
        val unit = min(sx, sy * 1.35f)
        paint.style = Paint.Style.FILL
        for (quarter in 1..4) {
            val p = route[route.lastIndex * quarter / 4]
            val reached = progress * 4 >= quarter
            canvas.save()
            canvas.translate(p.x * sx, p.y * sy)
            canvas.scale(unit, unit)
            if (trail == Trail.Aurora) {
                if (reached) {
                    paint.color = 0x42ffbf62
                    canvas.drawCircle(0f, 0f, 17f, paint)
                }
                paint.color = trail.ground
                canvas.drawRoundRect(-4f, -11f, 4f, -5f, 4f, 4f, paint)
                paint.color = trail.accent
                canvas.drawRoundRect(-6f, -7f, 6f, 7f, 3f, 3f, paint)
                paint.color = if (reached) trail.line else trail.ground
                canvas.drawRoundRect(-4f, -5f, 4f, 5f, 2f, 2f, paint)
            } else {
                paint.color = trail.line
                canvas.drawCircle(0f, 0f, 7.5f, paint)
                paint.color = if (reached) trail.accent else trail.sky
                canvas.drawCircle(0f, 0f, 4.8f, paint)
            }
            canvas.restore()
        }
        canvas.save()
        canvas.translate(x * sx, y * sy)
        canvas.scale(unit, unit)
        if (beat < 1f) {
            if (waypoint) {
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = 2.4f
                paint.color = trail.accent
                paint.alpha = (215 * (1 - beat)).toInt()
                canvas.drawOval(-14f - 31 * beat, -5f - 9 * beat, 14f + 31 * beat, 5f + 9 * beat, paint)
            }
            // Pivot at the feet. The clock, route and tap targets stay still.
            val t = min(1f, beat * if (waypoint) 1.6f else 1f)
            val stretch = when {
                paused || resting -> -.085f * sin(t * Math.PI).toFloat()
                t < .25f -> -.06f * sin(t * 4 * Math.PI).toFloat()
                else -> .09f * sin((t - .25f) / .75f * Math.PI).toFloat()
            }
            canvas.scale(1 - .55f * stretch, 1 + stretch)
        }
        val sprite = if (!resting && !paused && (progress >= 1 || waypoint && beat in 0.12f..0.78f)) complete else pip
        sprite.setBounds(-34, -63, 34, 7)
        sprite.draw(canvas)
        canvas.restore()
    }
}

internal fun Agenda.trailScreen(
    state: JSONObject, session: JSONObject, trail: Trail, title: String, phaseChanged: Boolean = false, back: () -> Unit,
): ScrollView {
    val rest = session.getBoolean("resting")
    val step = if (rest) upNext(state, session)?.let { "${Design.nextUp} · $it" }
        else nextStep(state, session)?.let { "${Design.nextStep} · $it" }
    val task = if (rest || step == null) null else state.tasks().find { it.getString("id") == session.getString("task") }
    val check = task?.let {
        { taskAction("step", it, session.getString("id")) { window.decorView.phaseHaptic("complete") } }
    }
    return trailLayout(state, session, trail, phaseChanged, Design.backToPlan, back, title, step, check) {
        add(controls(state, session, trail))
        if (!rest && session.getString("task").isNotEmpty())
            add(button(Design.endSession, Color.TRANSPARENT, Trail.footerInk) { stopSession(session) }
                .apply { tag = TimerAction.Stop })
    }
}

// Only the unlocked caller supplies private text and task actions.
internal fun Surfaces.trailLayout(
    state: JSONObject, session: JSONObject, trail: Trail, phaseChanged: Boolean,
    backLabel: String, back: () -> Unit, title: String? = null, step: String? = null,
    check: (() -> Unit)? = null,
    actions: LinearLayout.() -> Unit,
): ScrollView {
    val config = resources.configuration
    val wide = compactHeight && config.screenWidthDp >= 520
    val inlineTitle = wide && check != null && title != null
    val rest = session.getBoolean("resting")
    val scene = TrailView(this, trail, rest, !session.isNull("pause"), session.getLong("end") - session.getLong("start"))
    if (phaseChanged) scene.post { scene.react(false) }
    val clock = SessionClock(this, state, session).apply {
        setTextColor(trail.ink)
        setAutoSizeTextTypeUniformWithConfiguration(dp(16), dp(if (wide) 42 else 76), 1, android.util.TypedValue.COMPLEX_UNIT_PX)
        scene.update(progress)
        onProgress = scene::update
    }
    val info = column().apply {
        setBackgroundColor(trail.sky)
        pad(12, if (wide) 0 else 6)
        add(row().apply {
            square(iconButton(R.drawable.chevron, backLabel, Color.TRANSPARENT, trail.ink, back)
                .apply { tag = TimerAction.Back }, Design.mobileTarget)
            if (inlineTitle) add(label(title!!, 19, trail.ink).apply {
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
            }, 1f, endGap = 4)
            add(row().apply {
                gravity = Gravity.CENTER
                add(label(session.phase(), Design.phaseLabel, trail.ink).apply {
                    leading(when {
                        !session.isNull("pause") -> R.drawable.pause
                        rest -> R.drawable.sun
                        else -> R.drawable.clock
                    }, trail.ink, 6)
                    background = shape((trail.ink and 0xffffff) or 0x16000000, 22)
                    pad(14, 6)
                })
            }, if (inlineTitle) 0f else 1f)
            if (!inlineTitle) square(android.widget.Space(this@trailLayout), Design.mobileTarget)
        })
        if (title != null && !inlineTitle) add(label(title, if (wide) 21 else 28, trail.ink).apply {
            gravity = Gravity.CENTER
            maxLines = if (wide) 1 else 2
            ellipsize = android.text.TextUtils.TruncateAt.END
        }, gap = if (wide) 0 else 8)
        if (step != null) add(row().apply {
            gravity = Gravity.CENTER
            if (check != null) {
                minimumHeight = dp(Design.mobileTarget)
                buttonFocus(trail.ink)
                accessibilityDelegate = buttonRole
                isFocusable = true
                contentDescription = "Complete step: ${step.substringAfter(" · ")}"
                setOnClickListener { check() }
                square(android.view.View(this@trailLayout).apply {
                    background = shape(Color.TRANSPARENT, 5, trail.ink)
                }, 18)
            }
            add(label(step, Design.metadata, trail.ink).apply {
                gravity = Gravity.CENTER
                maxLines = if (wide) 1 else 2
                ellipsize = android.text.TextUtils.TruncateAt.END
            }, gap = if (check != null) 8 else 0)
        }, gap = if (wide || check != null) 0 else 4)
        addView(clock, LinearLayout.LayoutParams(-1, dp(if (wide) 46 else 88)))
    }
    val footer = column().apply {
        setBackgroundColor(trail.ground)
        pad(Design.mobileGutter, if (wide) 2 else 10)
        add(label(phaseDetail(state, session), Design.metadata, Trail.footerInk).apply {
            gravity = Gravity.CENTER
        })
        add(column().apply(actions), gap = if (wide) 2 else 12)
    }
    return ScrollView(this).apply {
        isFillViewport = true
        setBackgroundColor(trail.ground)
        if (wide) addView(row().apply {
            addView(scene, LinearLayout.LayoutParams(0, -1, .9f))
            addView(column().apply {
                info.gravity = Gravity.CENTER_VERTICAL
                addView(info, LinearLayout.LayoutParams(-1, -2, 1f))
                add(footer)
            }, LinearLayout.LayoutParams(0, -1, 1f))
        }) else addView(column().apply {
            add(info)
            addView(scene, LinearLayout.LayoutParams(-1, dp(238), 1f))
            add(footer)
        })
    }
}
