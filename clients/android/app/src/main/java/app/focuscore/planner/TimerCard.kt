package app.focuscore.planner

import android.app.Notification
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.Icon
import android.os.Build
import android.text.format.DateFormat
import android.text.format.DateUtils
import org.json.JSONObject

private val textOnlyIslands =
    setOf("xiaomi", "redmi", "poco", "vivo", "iqoo", "oppo", "oneplus", "realme", "honor")

internal val needsTextCountdown by lazy {
    Build.MANUFACTURER.lowercase() in textOnlyIslands || Build.BRAND.lowercase() in textOnlyIslands
}

internal data class TimerDisplay(
    val id: String,
    val title: String,
    val resting: Boolean,
    val duration: Long,
    val deadline: Long,
    val pausedLeft: Long?,
    val enabled: Boolean,
    val promote: Boolean,
    val textCountdown: Boolean,
    val preparing: Boolean = false,
) {
    companion object {
        fun from(
            session: JSONObject,
            offset: Long,
            enabled: Boolean,
            promote: Boolean,
            text: Boolean,
        ): TimerDisplay {
            val end = session.clockEnd
            return TimerDisplay(
                session.getString("id"),
                session.getString("title"),
                session.getBoolean("resting"),
                (session.getLong("end") - session.getLong("start")).coerceAtLeast(1),
                end - offset,
                if (session.isNull("pause")) null else end - session.getLong("pause"),
                enabled,
                promote,
                text,
                session.optBoolean("preparing"),
            )
        }
    }

    fun remaining(now: Long = System.currentTimeMillis()) =
        (pausedLeft ?: (deadline - now)).coerceIn(0, duration)
}

/** The compact Live Update has one icon and one short text field. Keep the task in the card. */
internal class TimerCard(
    context: Context,
    private val builder: Notification.Builder,
    val timer: TimerDisplay,
) {
    val animates = timer.enabled && timer.pausedLeft == null
    private val accent =
        when {
            timer.pausedLeft != null -> Design.pauseSignal(false)
            timer.resting -> Design.breakSignal(false)
            else -> Design.focusSignal(false)
        }
    private var lastDial = -1

    init {
        val phase = if (timer.resting) "break" else "focus"
        val length = "${timer.duration / 60000} min $phase"
        builder.setColor(accent).setContentTitle(timer.title)
        if (Build.VERSION.SDK_INT >= 31) builder.setCategory(Notification.CATEGORY_STOPWATCH)
        if (Build.VERSION.SDK_INT >= 36 && timer.promote) {
            if (Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1) {
                builder.setRequestPromotedOngoing(true)
            } else {
                builder.extras.putBoolean("android.requestPromotedOngoing", true)
            }
        }
        if (timer.pausedLeft == null) {
            val finish = DateFormat.getTimeFormat(context).format(timer.deadline)
            builder
                .setContentText(if (timer.preparing) "$length · Starting soon" else "$length · Ends $finish")
                .setShowWhen(true)
                .setWhen(timer.deadline)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
        } else {
            val left = DateUtils.formatElapsedTime((timer.remaining() + 999) / 1000)
            builder.setContentText("Paused · $left left").setSubText(length)
        }
    }

    // System UI owns the clock. Reposting the card also rebinds its buttons,
    // so refresh the graphic at dial steps (5%) or once a minute for long runs.
    fun nextTick(ms: Long): Long {
        val step =
            when {
                !timer.textCountdown -> (timer.duration / 20).coerceIn(10000, 60000)
                timer.preparing -> 1000L
                ms > 60000 -> 60000L
                else -> 10000L
            }
        return ((ms - 1) % step + 1).coerceAtLeast(200)
    }

    internal fun chipText(ms: Long): String {
        val seconds = (ms + 999) / 1000
        val minutes = (seconds + 59) / 60
        return when {
            timer.pausedLeft != null && seconds < 36000 -> DateUtils.formatElapsedTime(seconds)
            seconds <= 60 -> "${seconds}s"
            minutes < 60 -> "$minutes min"
            else -> "${minutes / 60}h ${minutes % 60}m"
        }
    }

    fun render(ms: Long): Notification {
        val progress = if (timer.preparing) 0 else ((timer.duration - ms) * 100 / timer.duration).toInt()
        if (Build.VERSION.SDK_INT >= 36) {
            if (timer.promote && (timer.textCountdown || timer.pausedLeft != null)) {
                builder.setShortCriticalText(chipText(ms))
            }
            val style = Notification.ProgressStyle().setStyledByProgress(false)
            if (progress > 0)
                style.addProgressSegment(
                    Notification.ProgressStyle.Segment(progress).setColor(accent)
                )
            if (progress < 100)
                style.addProgressSegment(
                    Notification.ProgressStyle.Segment(100 - progress)
                        .setColor(Design.divider(false))
                )
            builder.setStyle(style.setProgress(progress))
        } else {
            builder.setProgress(100, progress, false)
        }
        val dial = progress / 5
        if (dial != lastDial) {
            builder.setSmallIcon(timerIcon(dial, timer.pausedLeft != null))
            lastDial = dial
        }
        return builder.build().apply { flags = flags or Notification.FLAG_NO_CLEAR }
    }

    // System UI tints the alpha mask. Redraw only when the remaining arc changes by 5%.
    private fun timerIcon(step: Int, paused: Boolean): Icon {
        val image = Bitmap.createBitmap(72, 72, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(image)
        val pen =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                style = Paint.Style.STROKE
                strokeCap = Paint.Cap.ROUND
                strokeWidth = 7f
            }
        pen.alpha = 72
        canvas.drawCircle(36f, 36f, 30f, pen)
        pen.alpha = 255
        canvas.drawArc(6f, 6f, 66f, 66f, -90f, 360f - step * 18f, false, pen)
        if (paused) {
            canvas.drawLine(29f, 26f, 29f, 46f, pen)
            canvas.drawLine(43f, 26f, 43f, 46f, pen)
        } else {
            canvas.drawLine(36f, 19f, 36f, 36f, pen)
            canvas.drawLine(36f, 36f, 47f, 43f, pen)
        }
        return Icon.createWithBitmap(image)
    }
}
