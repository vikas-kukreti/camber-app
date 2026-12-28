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
    val breakMinutes: Int = 0,
    val nextTask: String? = null,
    val privateMode: Boolean = false,
) {
    companion object {
        fun from(
            session: JSONObject,
            offset: Long,
            enabled: Boolean,
            promote: Boolean,
            text: Boolean,
            nextTask: String? = null,
            privateMode: Boolean = false,
        ): TimerDisplay {
            val end = session.clockEnd
            return TimerDisplay(
                session.getString("id"),
                if (privateMode) {
                    if (session.getBoolean("resting")) Design.onBreak else "Focus"
                } else session.getString("title"),
                session.getBoolean("resting"),
                (session.getLong("end") - session.getLong("start")).coerceAtLeast(1),
                end - offset,
                if (session.isNull("pause")) null else end - session.getLong("pause"),
                enabled,
                promote,
                text,
                session.optBoolean("preparing"),
                session.optInt("rest"),
                nextTask.takeUnless { privateMode },
                privateMode,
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
    private val accent = context.getColor(when {
        timer.pausedLeft != null -> R.color.pause_signal
        timer.resting -> R.color.break_signal
        else -> R.color.focus_signal
    })
    private val paper = context.getColor(R.color.canvas)
    private var lastDial = -1
    private lateinit var phaseDial: Icon

    init {
        val length = durationText((timer.duration / 60000).toInt()) +
            if (timer.resting) " break" else " focus"
        val finish = DateFormat.getTimeFormat(context).format(timer.deadline)
        val paused = timer.pausedLeft != null
        val title = when {
            !timer.resting -> timer.title
            paused || timer.preparing -> length
            else -> "$length · Ends $finish"
        }
        val detail = when {
            paused -> {
                val left = DateUtils.formatElapsedTime((timer.remaining() + 999) / 1000)
                if (timer.preparing) "Paused · Starts in $left" else "Paused · $left left"
            }
            timer.preparing -> "Starting soon"
            timer.resting && timer.privateMode -> Design.breakHint
            timer.resting -> timer.nextTask?.let { "${Design.nextUp} · $it" } ?: "Completed · ${timer.title}"
            timer.breakMinutes > 0 -> "${timer.breakMinutes} min break at $finish"
            else -> "Ends at $finish"
        }
        builder.setColor(accent).setContentTitle(title).setContentText(detail)
        if (!timer.resting) builder.setSubText(length)
        if (Build.VERSION.SDK_INT >= 31) builder.setCategory(Notification.CATEGORY_STOPWATCH)
        if (Build.VERSION.SDK_INT >= 36 && timer.promote) {
            if (Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1) {
                builder.setRequestPromotedOngoing(true)
            } else {
                builder.extras.putBoolean("android.requestPromotedOngoing", true)
            }
        }
        if (!paused) {
            builder
                .setShowWhen(true)
                .setWhen(timer.deadline)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
        }
    }

    // System UI owns the clock. Reposting the card also rebinds its buttons,
    // so only tick the text fallback at its boundaries, including the last ten seconds.
    fun nextTick(ms: Long): Long {
        val step =
            when {
                !timer.textCountdown -> (timer.duration / 40).coerceIn(10000, 60000)
                ms <= 10000 -> 1000L
                ms > 60000 -> 60000L
                else -> 5000L
            }
        return ((ms - 1) % step + 1).coerceAtLeast(200)
    }

    internal fun chipText(ms: Long): String {
        val seconds = (ms + 999) / 1000
        val minutes = (seconds + 59) / 60
        return when {
            timer.pausedLeft != null && seconds < 36000 -> DateUtils.formatElapsedTime(seconds)
            seconds <= 60 -> "${seconds}s"
            minutes < 60 -> "${minutes}m"
            minutes % 60 == 0L -> "${minutes / 60}h"
            else -> "${minutes / 60}h ${minutes % 60}m"
        }
    }

    fun render(ms: Long): Notification {
        val progress = if (timer.preparing) 0 else ((timer.duration - ms) * 1000 / timer.duration).toInt()
        val dial = progress / 25
        if (dial != lastDial) {
            builder.setSmallIcon(timerIcon(dial, mask = true))
            phaseDial = timerIcon(dial, mask = false)
            lastDial = dial
        }
        if (Build.VERSION.SDK_INT >= 36) {
            if (timer.promote && (timer.textCountdown || timer.pausedLeft != null)) {
                builder.setShortCriticalText(chipText(ms))
            }
            // One continuous track. System UI shades the unfilled portion for its surface.
            builder.setStyle(Notification.ProgressStyle()
                .addProgressSegment(Notification.ProgressStyle.Segment(1000).setColor(accent))
                .setProgressTrackerIcon(phaseDial)
                .setProgress(progress))
        } else {
            builder.setLargeIcon(phaseDial)
            builder.setProgress(1000, progress, false)
        }
        return builder.build().apply { flags = flags or Notification.FLAG_NO_CLEAR }
    }

    // The chip needs a transparent mask; the tracker needs its own backdrop over the progress line.
    private fun timerIcon(step: Int, mask: Boolean): Icon {
        val size = if (mask) 72 else 144
        val image = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(image)
        canvas.scale(size / 72f, size / 72f)
        val pen =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                if (!mask) {
                    color = paper
                    canvas.drawCircle(36f, 36f, 36f, this)
                }
                color = if (mask) Color.WHITE else accent
                style = Paint.Style.STROKE
                strokeCap = Paint.Cap.ROUND
                strokeWidth = if (mask) 8f else 6f
            }
        pen.alpha = 72
        val inset = if (mask) 5f else 7f
        canvas.drawCircle(36f, 36f, 36f - inset, pen)
        pen.alpha = 255
        canvas.drawArc(inset, inset, 72f - inset, 72f - inset, -90f, 360f - step * 9f, false, pen)
        if (timer.pausedLeft != null) {
            canvas.drawLine(29f, 26f, 29f, 46f, pen)
            canvas.drawLine(43f, 26f, 43f, 46f, pen)
        } else if (timer.resting) {
            pen.style = Paint.Style.FILL
            canvas.drawCircle(36f, 36f, 8f, pen)
            pen.strokeWidth = 4f
            repeat(8) {
                canvas.drawLine(36f, 17f, 36f, 21f, pen)
                canvas.rotate(45f, 36f, 36f)
            }
        } else {
            pen.style = Paint.Style.FILL
            canvas.drawCircle(36f, 36f, if (mask) 11f else 9f, pen)
        }
        return Icon.createWithBitmap(image)
    }
}
