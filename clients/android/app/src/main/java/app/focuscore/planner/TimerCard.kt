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

// No plan details, relay addresses or raw error text in system notifications.
internal fun JSONObject.timerSyncWarning(): String? = when {
    optString("status") == "Check token" -> "Check sync token"
    optString("status") == "Offline" -> "Sync offline"
    optString("issue").isNotBlank() -> "Check sync"
    else -> null
}

internal data class TimerDisplay(
    val id: String,
    val title: String,
    val resting: Boolean,
    val duration: Long,
    val anchor: Long,
    val pausedMs: Long?,
    val enabled: Boolean,
    val promote: Boolean,
    val textCountdown: Boolean,
    val preparing: Boolean = false,
    val breakMinutes: Int = 0,
    val nextTask: String? = null,
    val privateMode: Boolean = false,
    val countUp: Boolean = false,
    val syncWarning: String? = null,
    val hideTime: Boolean = false,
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
            syncWarning: String? = null,
            hideTime: Boolean = false,
        ): TimerDisplay {
            val anchor = session.clockAnchor
            val countUp = session.countUp
            return TimerDisplay(
                session.getString("id"),
                if (privateMode) {
                    if (session.getBoolean("resting")) Design.onBreak else "Focus"
                } else session.getString("title"),
                session.getBoolean("resting"),
                if (countUp) 0 else (session.getLong("end") - session.getLong("start")).coerceAtLeast(1),
                anchor - offset,
                if (session.isNull("pause")) null else clockMillis(anchor, session.getLong("pause"), countUp),
                enabled,
                promote,
                text,
                session.optBoolean("preparing"),
                session.optInt("rest"),
                nextTask.takeUnless { privateMode },
                privateMode,
                countUp,
                syncWarning.takeUnless { privateMode },
                hideTime,
            )
        }
    }

    fun milliseconds(now: Long = System.currentTimeMillis()): Long {
        val ms = pausedMs ?: clockMillis(anchor, now, countUp)
        return if (countUp) ms else ms.coerceIn(0, duration)
    }
}

/** The compact Live Update has one icon and one short text field. Keep the task in the card. */
internal class TimerCard(
    context: Context,
    private val builder: Notification.Builder,
    val timer: TimerDisplay,
) {
    // System UI can run a stopwatch indefinitely without waking the service.
    val animates = !timer.hideTime && timer.enabled && timer.pausedMs == null && (!timer.countUp || timer.textCountdown)
    private val accent = context.getColor(when {
        timer.pausedMs != null -> R.color.pause_signal
        timer.resting -> R.color.break_signal
        else -> R.color.focus_signal
    })
    private val paper = context.getColor(R.color.canvas)
    private var lastDial = -1
    private lateinit var phaseDial: Icon

    init {
        val length = if (timer.countUp) "Stopwatch" else durationText((timer.duration / 60000).toInt()) +
            if (timer.resting) " break" else " focus"
        val finish = if (timer.countUp) null else DateFormat.getTimeFormat(context).format(timer.anchor)
        val paused = timer.pausedMs != null
        val title = when {
            !timer.resting -> timer.title
            timer.hideTime -> Design.onBreak
            paused || timer.preparing -> length
            else -> "$length · Ends $finish"
        }
        val detail = when {
            timer.hideTime && paused -> Design.paused
            timer.hideTime && timer.preparing -> "Starting soon"
            timer.hideTime && timer.resting -> Design.breakHint
            timer.hideTime && !timer.countUp -> Design.focusing
            timer.countUp && paused -> "Paused · ${DateUtils.formatElapsedTime(timer.milliseconds() / 1000)} elapsed"
            timer.countUp -> "Counting up"
            paused -> {
                val left = DateUtils.formatElapsedTime(clockSeconds(timer.milliseconds(), false))
                if (timer.preparing) "Paused · Starts in $left" else "Paused · $left left"
            }
            timer.preparing -> "Starting soon"
            timer.resting && timer.privateMode -> Design.breakHint
            timer.resting -> timer.nextTask?.let { "${Design.nextUp} · $it" } ?: "Completed · ${timer.title}"
            timer.breakMinutes > 0 -> "${timer.breakMinutes} min break at $finish"
            else -> "Ends at $finish"
        }
        builder.setColor(accent).setContentTitle(title).setContentText(detail)
        if (timer.syncWarning != null && !timer.privateMode) builder.setSubText(timer.syncWarning)
        else if (!timer.hideTime && !timer.resting && !timer.countUp) builder.setSubText(length)
        if (Build.VERSION.SDK_INT >= 31) builder.setCategory(Notification.CATEGORY_STOPWATCH)
        if (Build.VERSION.SDK_INT >= 36 && timer.promote) {
            if (Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1) {
                builder.setRequestPromotedOngoing(true)
            } else {
                builder.extras.putBoolean("android.requestPromotedOngoing", true)
            }
        }
        if (!paused && !timer.hideTime) {
            builder
                .setShowWhen(true)
                .setWhen(timer.anchor)
                .setUsesChronometer(true)
                .setChronometerCountDown(!timer.countUp)
        }
    }

    // System UI owns the clock. Reposting the card also rebinds its buttons,
    // so only tick the text fallback at its boundaries, including the last ten seconds.
    fun nextTick(ms: Long): Long {
        if (timer.countUp) {
            val step = if (ms < 60000) 1000L else 60000L
            return (step - ms % step).coerceAtLeast(200)
        }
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
        val seconds = clockSeconds(ms, timer.countUp)
        val minutes = if (timer.countUp) seconds / 60 else (seconds + 59) / 60
        return when {
            timer.pausedMs != null && seconds < 36000 -> DateUtils.formatElapsedTime(seconds)
            seconds < 60 || !timer.countUp && seconds == 60L -> "${seconds}s"
            minutes < 60 -> "${minutes}m"
            minutes % 60 == 0L -> "${minutes / 60}h"
            else -> "${minutes / 60}h ${minutes % 60}m"
        }
    }

    fun render(ms: Long): Notification {
        if (timer.hideTime) return builder.setSmallIcon(R.drawable.status_mark)
            .setShowWhen(false).build().apply { flags = flags or Notification.FLAG_NO_CLEAR }
        val progress = if (timer.preparing || timer.countUp) 0 else ((timer.duration - ms) * 1000 / timer.duration).toInt()
        val dial = progress / 25
        if (dial != lastDial) {
            builder.setSmallIcon(timerIcon(dial, mask = true))
            phaseDial = timerIcon(dial, mask = false)
            lastDial = dial
        }
        if (Build.VERSION.SDK_INT >= 36 && timer.promote && (timer.textCountdown || timer.pausedMs != null))
            builder.setShortCriticalText(chipText(ms))
        if (timer.countUp) {
            builder.setLargeIcon(phaseDial)
        } else if (Build.VERSION.SDK_INT >= 36) {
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
        if (timer.pausedMs != null) {
            canvas.drawLine(29f, 26f, 29f, 46f, pen)
            canvas.drawLine(43f, 26f, 43f, 46f, pen)
        } else if (timer.countUp) {
            canvas.drawLine(36f, 20f, 36f, 36f, pen)
            canvas.drawLine(36f, 36f, 47f, 43f, pen)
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
