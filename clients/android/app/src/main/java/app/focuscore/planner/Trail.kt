package app.focuscore.planner

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.*
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.ScrollView
import org.json.JSONObject
import java.time.LocalTime
import kotlin.math.min

internal enum class Trail(
    val key: String, val title: String, val sky: Int, val ink: Int, val ground: Int,
    val accent: Int, val line: Int, val art: Int, val focus: Int, val rest: Int, val done: Int,
) {
    Blossom("blossom", Design.blossomSteps, 0xffffede5.toInt(), 0xff54273a.toInt(), 0xff48283d.toInt(),
        0xffffd4cc.toInt(), 0xffbb253f.toInt(), R.drawable.trail_blossom, R.drawable.trail_blossom_focus,
        R.drawable.trail_blossom_rest, R.drawable.trail_blossom_done),
    Summit("summit", Design.summitTrail, 0xfff4f1dc.toInt(), 0xff19382c.toInt(), 0xff19382c.toInt(),
        0xffe1f09e.toInt(), 0xffda612d.toInt(), R.drawable.trail_summit, R.drawable.trail_summit_focus,
        R.drawable.trail_summit_rest, R.drawable.trail_summit_done),
    Aurora("aurora", Design.auroraCamp, 0xff0b112b.toInt(), 0xfffff8e5.toInt(), 0xff09172c.toInt(),
        0xffffcf84.toInt(), 0xffffbf62.toInt(), R.drawable.trail_aurora, R.drawable.trail_aurora_focus,
        R.drawable.trail_aurora_rest, R.drawable.trail_aurora_done);

    companion object {
        val footerInk = 0xfffff5e5.toInt()
        fun resolve(choice: String, hour: Int): Trail? =
            if (choice != "auto") entries.find { it.key == choice }
            else when (hour) {
                in Design.blossomHour until Design.summitHour -> Blossom
                in Design.summitHour until Design.auroraHour -> Summit
                else -> Aurora
            }
    }
}

private const val timerKey = "timerView"
private val Agenda.timerChoice get() = getPreferences(Context.MODE_PRIVATE).getString(timerKey, "dial") ?: "dial"
internal fun Agenda.currentTrail() = Trail.resolve(timerChoice, LocalTime.now().hour)

internal fun Agenda.timerMenu(color: Int, redraw: () -> Unit) =
    iconButton(R.drawable.trails, Design.timerView, Color.TRANSPARENT, color) {}.apply {
        tag = TimerAction.Style
        setOnClickListener { anchor ->
            val choices = listOf("dial" to Design.timerDial, "auto" to Design.autoTrail) +
                Trail.entries.map { it.key to it.title }
            val selected = timerChoice
            PopupMenu(this@timerMenu, anchor).apply {
                choices.forEachIndexed { i, (key, title) ->
                    menu.add(1, i + 1, i, title).apply { isCheckable = true; isChecked = key == selected }
                }
                menu.setGroupCheckable(1, true, true)
                setOnMenuItemClickListener {
                    getPreferences(Context.MODE_PRIVATE).edit().putString(timerKey, choices[it.itemId - 1].first).apply()
                    redraw()
                    true
                }
                show()
            }
        }
    }

/** Routes are sampled at equal distances in the background's 390 × 460 coordinate space. */
internal class TrailView(context: Context, private val trail: Trail, private val resting: Boolean) : View(context) {
    private val route = resources.openRawResource(R.raw.trails).bufferedReader().use {
        val points = JSONObject(it.readText()).getJSONArray(trail.key)
        Array(points.length()) { i ->
            val p = points.getJSONArray(i)
            PointF(p.getDouble(0).toFloat(), p.getDouble(1).toFloat())
        }
    }
    private val scene = context.getDrawable(trail.art)!!.apply { setBounds(0, 0, 390, 460) }
    private val pip = context.getDrawable(if (resting) trail.rest else trail.focus)!!
    private val complete by lazy { context.getDrawable(trail.done)!! }
    private val line = Path()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private var progress = 0f
    private var animation: ValueAnimator? = null

    init { importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO }

    fun update(elapsed: Float) {
        val next = if (resting) 1f else elapsed.coerceIn(0f, 1f)
        if (next == progress) return
        animation?.cancel()
        // Interpolate a visible step. Never replay time spent offscreen.
        if (!isShown || !isLaidOut || next - progress !in 0f..0.03f || !ValueAnimator.areAnimatorsEnabled()) {
            progress = next
            invalidate()
            return
        }
        animation = ValueAnimator.ofFloat(progress, next).apply {
            duration = 320
            addUpdateListener { progress = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    override fun onDetachedFromWindow() {
        animation?.cancel()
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
        val sprite = if (!resting && progress >= 1) complete else pip
        sprite.setBounds(-34, -63, 34, 7)
        sprite.draw(canvas)
        canvas.restore()
    }
}

internal fun Agenda.trailScreen(
    state: JSONObject, session: JSONObject, trail: Trail, title: String, back: () -> Unit, redraw: () -> Unit,
): ScrollView {
    val config = resources.configuration
    val wide = compactHeight && config.screenWidthDp >= 520
    val rest = session.getBoolean("resting")
    val scene = TrailView(this, trail, rest)
    val clock = SessionClock(this, state, session, expanded = true).apply {
        setTextColor(trail.ink)
        setAutoSizeTextTypeUniformWithConfiguration(dp(16), dp(if (wide) 50 else 76), 1, android.util.TypedValue.COMPLEX_UNIT_PX)
        fun advance() = scene.update(if (session.optBoolean("preparing")) 0f else 1f - ring.fraction)
        advance()
        onTick = { advance() }
    }
    val info = column().apply {
        setBackgroundColor(trail.sky)
        pad(12, if (wide) 0 else 6)
        add(row().apply {
            square(iconButton(R.drawable.chevron, Design.backToPlan, Color.TRANSPARENT, trail.ink, back)
                .apply { tag = TimerAction.Back }, Design.mobileTarget)
            add(label(session.phase(), 16, trail.ink).apply { gravity = Gravity.CENTER }, 1f)
            square(timerMenu(trail.ink, redraw), Design.mobileTarget)
        })
        add(label(title, if (wide) 21 else 28, trail.ink).apply {
            gravity = Gravity.CENTER
            maxLines = if (wide) 1 else 2
            ellipsize = android.text.TextUtils.TruncateAt.END
        }, gap = if (wide) 0 else 8)
        val step = if (rest) nextOpen(state).firstOrNull()?.let { "${Design.nextUp} · ${it.getString("title")}" }
            else nextStep(state, session)?.let { "${Design.nextStep} · $it" }
        if (step != null) add(label(step, Design.metadata, trail.ink).apply {
            gravity = Gravity.CENTER
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }, gap = 4)
        addView(clock, LinearLayout.LayoutParams(-1, dp(if (wide) 58 else 88)))
    }
    val footer = column().apply {
        setBackgroundColor(trail.ground)
        pad(Design.mobileGutter, if (wide) 2 else 10)
        add(label(phaseDetail(state, session), Design.metadata, Trail.footerInk).apply {
            gravity = Gravity.CENTER
        })
        add(controls(state, session, trail), gap = if (wide) 2 else 12)
        if (!rest && session.getString("task").isNotEmpty())
            add(button(Design.endSession, Color.TRANSPARENT, Trail.footerInk) { stopSession(session) }
                .apply { tag = TimerAction.Stop })
    }
    return ScrollView(this).apply {
        isFillViewport = true
        setBackgroundColor(trail.ground)
        if (wide) addView(row().apply {
            addView(scene, LinearLayout.LayoutParams(0, -1, .9f))
            add(column().apply { add(info); add(footer) }, 1f)
        }) else addView(column().apply {
            add(info)
            addView(scene, LinearLayout.LayoutParams(-1, dp(238), 1f))
            add(footer)
        })
    }
}
