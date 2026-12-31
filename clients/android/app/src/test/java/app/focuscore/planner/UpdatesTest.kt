package app.focuscore.planner

import android.app.KeyguardManager
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class UpdatesTest {
    @Test
    fun permissionIsExplicitAndDismissalsLeaveOnlyManualRetry() {
        val ready = Updates.Status.Ready("1.0.0", 100, allowed = true, offered = false, manual = false)
        assertTrue(ready.automatic)
        assertFalse(ready.explainPermission)
        val restricted = ready.copy(allowed = false)
        assertFalse(restricted.automatic)
        assertTrue(restricted.explainPermission)
        for (status in listOf(ready, restricted)) {
            val dismissed = status.copy(offered = true)
            assertFalse(dismissed.automatic)
            assertFalse(dismissed.explainPermission)
        }
    }

    @Test
    fun onlyRecentSuccessfulChecksThrottleForegroundChecks() {
        val now = TimeUnit.DAYS.toMillis(5)
        assertTrue(Updates.due(now, 0))
        assertTrue(Updates.due(now, now + 1))
        assertFalse(Updates.due(now, now - TimeUnit.HOURS.toMillis(5)))
        assertTrue(Updates.due(now, now - TimeUnit.HOURS.toMillis(6)))
    }

    @Test
    fun signedManifestAndCachedBytesMustBothVerify() {
        // Public v0.10.42 feed; no private signing material in the test.
        val payload = "eyJ2ZXJzaW9uIjogIjAuMTAuNDIiLCAiYnVpbGQiOiA3NywgIndpbmRvd3MiOiAiMzc5NTFjYzI5OTg4OTBiM2E1MjI5YWI0MzE1MGQzNTI2MDQ1NWE0ZDdmZDNhMGI3NjkyMGZkNzhkZTQ4YmQwMSIsICJ3aW5kb3dzQnl0ZXMiOiA1NzY3MjI0NCwgImFuZHJvaWQiOiAiYTNiNzdjYjJmMGJhMmY3MTY4OTRhYTdjZmRiYzliMDYyOWUzNDA1ODVmZjQyZGVhMmU1MmUxZmI5Yjc0YTVlZiJ9"
        val signature = "MEUCIQCfAhKbW2y//aTps2ZhvfKHx7Ko7fOKffEIz4WErKSofgIgGkquL4q7KvA9kBYvHbGcdKuzLlD9+Z57FUHOMGbehlQ="
        val envelope = JSONObject().put("payload", payload).put("signature", signature)
        val release = Updates.verify(envelope)
        assertEquals(77, release.getInt("build"))
        envelope.put("payload", payload.replace("A3Ny", "A3OC"))
        assertThrows(IllegalArgumentException::class.java) { Updates.verify(envelope) }
        val app = RuntimeEnvironment.getApplication()
        val apk = app.cacheDir.resolve("update.apk")
        apk.writeText("truncated download")
        assertThrows(IllegalArgumentException::class.java) { Updates.verifyApk(app, apk, release) }
        apk.delete()
        assertThrows(IllegalArgumentException::class.java) { Updates.verifyApk(app, apk, release) }
    }

    private fun View.tree(): Sequence<View> = sequence {
        yield(this@tree)
        if (this@tree is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
    }

    @Test
    fun onlyAnIdleUnlockedPlanCanOpenTheInstaller() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while ((host.app.view == null || host.app.pendingCommands != 0) && System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.yield()
        }
        val state = checkNotNull(host.app.view)
        val guard = shadowOf(host.getSystemService(KeyguardManager::class.java))
        guard.setKeyguardLocked(false)
        shadowOf(host.getSystemService(android.os.PowerManager::class.java)).setIsInteractive(true)
        controller.windowFocusChanged(true)
        val more = root.tree().first { it.contentDescription == "More options" }
        more.requestFocusFromTouch()
        fun allowed() = host.canInstallUpdate(fromSettings = false)
        assertTrue("window=${host.hasWindowFocus()} focus=${host.currentFocus} pending=${host.app.pendingCommands} page=${host.currentPage}", allowed())
        host.app.view = null
        assertFalse(allowed())
        host.app.view = state
        guard.setKeyguardLocked(true)
        assertFalse(allowed())
        guard.setKeyguardLocked(false)
        controller.pause()
        assertFalse(allowed())
        controller.resume()
        controller.windowFocusChanged(false)
        assertFalse(allowed())
        controller.windowFocusChanged(true)
        for (session in listOf(JSONObject(), JSONObject().put("preparing", true),
            JSONObject().put("pause", 1), JSONObject().put("resting", true))) {
            state.put("session", session)
            assertFalse(allowed())
            assertFalse(host.canInstallUpdate(fromSettings = true))
        }
        state.put("session", JSONObject.NULL)
        state.put("breakPrompt", "next")
        assertFalse(allowed())
        state.put("breakPrompt", JSONObject.NULL)
        fun touch(action: Int) {
            val event = MotionEvent.obtain(0, 0, action, 5f, 5f, 0)
            host.dispatchTouchEvent(event)
            event.recycle()
        }
        touch(MotionEvent.ACTION_DOWN)
        assertFalse(allowed())
        touch(MotionEvent.ACTION_CANCEL)
        assertTrue(allowed())
        val capture = root.tree().filterIsInstance<EditText>().first()
        capture.setText("Unsubmitted draft")
        capture.clearFocus()
        assertFalse(allowed())
        capture.setText("")
        assertTrue(allowed())
        host.notice("Task completed", "Undo")
        assertFalse(allowed())
        shadowOf(Looper.getMainLooper()).idleFor(7, TimeUnit.SECONDS)
        assertTrue(allowed())
        more.performClick()
        assertFalse(allowed())
        assertFalse(host.canInstallUpdate(fromSettings = true))
        controller.pause().stop().destroy()
    }
}
