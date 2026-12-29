package app.focuscore.planner

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.view.View
import android.view.WindowManager
import org.json.JSONObject

/** A separate, non-exported window. The agenda always stays behind Android's keyguard. */
class LockedTimer : Surfaces() {
    private val keyguard by lazy { getSystemService(KeyguardManager::class.java) }
    private val power by lazy { getSystemService(PowerManager::class.java) }
    private val panel by lazy { column().apply { plannerInsets(::setPadding) } }
    private var phase: String? = null
    private var trail: Trail? = null
    private val observe: (JSONObject) -> Unit = { render(it) }
    private val cue: (String) -> Unit = { kind ->
        if (hasWindowFocus() && power.isInteractive) panel.phaseHaptic(kind)
    }
    private val changes = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_USER_PRESENT) finish()
            else if (intent.action != Intent.ACTION_TIME_TICK || trail != currentScenery()) refresh()
        }
    }

    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < 27) window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
        if (Build.VERSION.SDK_INT >= 30) window.setDecorFitsSystemWindows(false)
        setContentView(panel)
        registerReceiver(changes, IntentFilter(Intent.ACTION_USER_PRESENT).apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_TIME_TICK)
        })
        // Keep observing expiry even when the screen is asleep and onStop has run.
        app.lockListener = observe
        refresh()
    }

    override fun onResume() {
        super.onResume()
        app.cue = cue
        refresh()
    }

    override fun onPause() {
        if (app.cue === cue) app.cue = null
        super.onPause()
    }

    override fun onDestroy() {
        unregisterReceiver(changes)
        if (app.lockListener === observe) app.lockListener = null
        super.onDestroy()
    }

    private fun refresh() {
        if (power.isInteractive && !keyguard.isKeyguardLocked) return finish()
        render(app.view ?: return finish())
    }

    private fun currentScenery() = sceneryPreference() ?: Trail.at()

    private fun render(state: JSONObject) {
        if (isFinishing) return
        val expected = intent.getStringExtra("session") ?: return finish()
        val session = state.optJSONObject("session") ?: return finish()
        val id = session.getString("id")
        // Interval continuations share the original session key. A switch
        // gets a new key and must never take over this locked window.
        fun root(key: String) = key.substringBefore(':').removeSuffix("-rest")
        if (root(id) != root(expected)) return finish()
        val scene = currentScenery()
        val changed = phase != null && phase != session.phase() && trail == scene
        phase = session.phase()
        trail = scene
        styleBars(scene, true, scene != Trail.Aurora, false)
        panel.background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(scene.sky, scene.sky, scene.ground, scene.ground))
        val toggleFocused = panel.findFocus()?.tag == TimerAction.Toggle
        panel.removeAllViews()
        panel.addView(trailLayout(state, session, scene, changed, "Hide timer", ::finish) {
            add(pauseButton(session, scene))
            add(button("Unlock", android.graphics.Color.TRANSPARENT, Trail.footerInk) {
                keyguard.requestDismissKeyguard(this@LockedTimer, object : KeyguardManager.KeyguardDismissCallback() {
                    override fun onDismissSucceeded() { finish() }
                })
            })
        }, android.widget.LinearLayout.LayoutParams(-1, -1))
        if (toggleFocused) panel.findViewWithTag<View>(TimerAction.Toggle)?.requestFocus()
    }
}
