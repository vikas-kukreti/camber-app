package app.focuscore.planner

import android.graphics.Color
import android.graphics.Typeface
import android.os.SystemClock
import android.text.TextUtils
import android.view.Gravity
import android.widget.*
import org.json.JSONObject

private fun Agenda.controls(s: JSONObject) =
    row().apply {
        val running = s.isNull("pause")
        fun act(op: String) = app.send(command(op).put("target", s.getString("id")))
        add(
            button(if (running) "Pause" else "Resume", lime, forest) {
                    act(if (running) "pause" else "resume")
                }
                .apply {
                    pad(10, 8)
                },
            1.2f,
        )
        add(
            button(if (s.getBoolean("resting")) "Skip break" else "Stop", 0x71000000, Color.WHITE) {
                    act("stop")
                }
                .apply { pad(8, 8) },
            1f,
            10,
        )
    }

private fun Agenda.clock(state: JSONObject, s: JSONObject, ring: ProgressRing) =
    Chronometer(this).apply {
        val remaining = state.remaining(s)
        val duration = (s.getLong("end") - s.getLong("start")).coerceAtLeast(1)
        isCountDown = true
        fontFeatureSettings = "tnum"
        includeFontPadding = false
        typeface = Typeface.DEFAULT_BOLD
        setTextColor(Color.WHITE)
        gravity = Gravity.CENTER
        setSingleLine()
        base = SystemClock.elapsedRealtime() + remaining
        fun update() {
            ring.fraction = 1f - state.remaining(s).toFloat() / duration
        }
        update()
        if (s.isNull("pause")) {
            setOnChronometerTickListener { update() }
            start()
        } else {
            val sec = (remaining + 999) / 1000
            text = "%02d:%02d".format(sec / 60, sec % 60)
        }
    }

fun Agenda.timer(state: JSONObject, s: JSONObject, expand: () -> Unit) =
    column().apply {
        pad(16)
        setBackgroundColor(0x26000000)
        val ring = ProgressRing(this@timer, lime, 4)
        val countdown = clock(state, s, ring)
        add(
            row().apply {
                ring.addView(
                    ImageView(this@timer).apply {
                        setImageDrawable(
                            icon(
                                if (s.isNull("pause")) R.drawable.clock else R.drawable.pause,
                                lime,
                            )
                        )
                    },
                    FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER),
                )
                square(ring, 42)
                add(
                    column().apply {
                        add(label(s.phase(), 13, lime, true))
                        add(
                            countdown.apply {
                                gravity = Gravity.START or Gravity.CENTER_VERTICAL
                                textSize = 32f
                                setAutoSizeTextTypeUniformWithConfiguration(
                                    18,
                                    32,
                                    1,
                                    android.util.TypedValue.COMPLEX_UNIT_SP,
                                )
                                minHeight = dp(40)
                            }
                        )
                    },
                    1f,
                    12,
                )
                square(
                    iconButton(
                        R.drawable.expand,
                        Design.expandTimer,
                        0x76000000,
                        Color.WHITE,
                        expand,
                    ),
                    48,
                )
            }
        )
        add(
            label(s.getString("title"), 18, Color.WHITE, true).apply {
                maxLines = 2
                ellipsize = TextUtils.TruncateAt.END
                setShadowLayer(6f, 0f, 1f, Color.BLACK)
            },
            gap = 8,
        )
        add(controls(s), gap = 16)
        val service = app.live
        if (service != null && service.hidden(s.getString("id"))) {
            add(
                button("Restore timer notification", 0x71000000, Color.WHITE) { service.restore() },
                gap = 8,
            )
        }
    }

fun Agenda.focusScreen(state: JSONObject, s: JSONObject, dismiss: () -> Unit) =
    ScrollView(this).apply {
        isFillViewport = true
        addView(
            column().apply {
                gravity = Gravity.CENTER
                pad(26, 22)
                add(
                    button(Design.backToPlan, Color.TRANSPARENT, Color.WHITE, dismiss).apply {
                        leading(R.drawable.chevron, Color.WHITE)
                        gravity = Gravity.CENTER_VERTICAL
                        pad(0, 8)
                    }
                )
                addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(20), 1f))
                add(
                    label(s.getString("title"), 26, Color.WHITE, true).apply {
                        gravity = Gravity.CENTER
                        maxLines = 3
                        ellipsize = TextUtils.TruncateAt.END
                    }
                )
                val ring = ProgressRing(this@focusScreen, lime, 7)
                ring.addView(
                    column().apply {
                        gravity = Gravity.CENTER
                        pad(20, 0)
                        add(label(s.phase(), 16, lime, true).apply { gravity = Gravity.CENTER })
                        addView(
                            clock(state, s, ring).apply {
                                setAutoSizeTextTypeUniformWithConfiguration(
                                    18,
                                    60,
                                    1,
                                    android.util.TypedValue.COMPLEX_UNIT_SP,
                                )
                            },
                            LinearLayout.LayoutParams(-1, dp(82)),
                        )
                        val duration = (s.getLong("end") - s.getLong("start")) / 60000
                        add(
                            label("$duration min", 15, Color.WHITE).apply {
                                gravity = Gravity.CENTER
                            }
                        )
                    },
                    FrameLayout.LayoutParams(-1, -1),
                )
                add(
                    row().apply {
                        gravity = Gravity.CENTER
                        square(
                            ring,
                            (resources.configuration.screenWidthDp - 68).coerceIn(156, 300),
                        )
                    },
                    gap = 36,
                )
                addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(32), 1f))
                add(controls(s))
                if (!s.getBoolean("resting")) {
                    val task = state.tasks().find { it.getString("id") == s.getString("task") }
                    if (task != null)
                        add(
                            button(Design.finishTask, Color.TRANSPARENT, Color.WHITE) {
                                complete(task)
                            },
                            gap = 10,
                        )
                }
                addView(Space(this@focusScreen), LinearLayout.LayoutParams(-1, dp(24)))
            }
        )
    }
