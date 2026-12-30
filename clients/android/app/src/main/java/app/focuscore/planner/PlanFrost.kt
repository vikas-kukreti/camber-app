package app.focuscore.planner

import android.annotation.TargetApi
import android.app.ActivityManager
import android.app.UiModeManager
import android.graphics.BlendMode
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.RenderEffect
import android.graphics.RenderNode
import android.graphics.Shader
import android.os.Build
import android.provider.Settings
import android.view.accessibility.AccessibilityManager

/** PlanFrame supplies either a filtered backdrop or solid paper beneath these tints. */
internal fun Agenda.floatingSurface(fill: Int, radius: Int, opacity: Int = 198) =
    if (Build.VERSION.SDK_INT < 31) shape(fill, radius)
    else shape((fill and 0xffffff) or (opacity shl 24), radius, (ink and 0xffffff) or 0x0d000000)

internal fun Agenda.allowPlanFrost(): Boolean {
    if (Build.VERSION.SDK_INT < 31 || getSystemService(ActivityManager::class.java).isLowRamDevice) return false
    if (Build.VERSION.SDK_INT >= 34 && getSystemService(UiModeManager::class.java).contrast > 0f) return false
    if (Build.VERSION.SDK_INT >= 36) return !getSystemService(AccessibilityManager::class.java).isHighContrastTextEnabled
    // Until API 36 there was no public AccessibilityManager getter.
    return try {
        Settings.Secure.getInt(contentResolver, "high_text_contrast_enabled", 0) == 0
    } catch (_: SecurityException) {
        false
    }
}

/**
 * Record the normal child draw once. The unfiltered display list stays live as its
 * descendants scroll or animate. Only two small strips get GPU layers, each at
 * quarter resolution. Controls are drawn afterwards and never feed back into them.
 */
@TargetApi(31)
internal class PlanFrost(host: Agenda, headerFade: Int, footerFade: Int) {
    private val paper = host.paper
    private val scale = 4
    private val radius = host.dp(20).toFloat() / scale
    private val blur = RenderEffect.createBlurEffect(radius, radius, Shader.TileMode.CLAMP)
    private val content = RenderNode("Plan content")
    private val top = Band("Plan header", headerFade, true)
    private val bottom = Band("Plan controls", footerFade, false)

    fun begin(width: Int, height: Int): Canvas {
        content.setPosition(0, 0, width, height)
        return content.beginRecording()
    }

    fun end() = content.endRecording()

    fun draw(canvas: Canvas, left: Int, right: Int, header: Int, footer: Int, visibleBottom: Int) {
        canvas.drawRenderNode(content)
        top.draw(canvas, left, right, 0, header + top.fade)
        if (footer < visibleBottom) bottom.draw(canvas, left, right, footer - bottom.fade, visibleBottom)
    }

    private inner class Band(name: String, val fade: Int, private val header: Boolean) {
        val node = RenderNode(name)

        fun draw(canvas: Canvas, left: Int, right: Int, start: Int, end: Int) {
            val w = (right - left + scale - 1) / scale
            val h = (end - start + scale - 1) / scale
            if (w <= 0 || h <= 0) return
            // Fade into the sharp list within the space reserved for the controls.
            // The mask is local to the strip; translating with the IME reuses it.
            if (node.height != h) {
                val edge = if (header) h.toFloat() else 0f
                val inner = edge + (if (header) -fade else fade).toFloat() / scale
                val mask = LinearGradient(0f, inner, 0f, edge, Color.BLACK, Color.TRANSPARENT, Shader.TileMode.CLAMP)
                node.setRenderEffect(RenderEffect.createBlendModeEffect(
                    blur, RenderEffect.createShaderEffect(mask), BlendMode.DST_IN))
            }
            node.setPosition(0, 0, w, h)
            val layer = node.beginRecording()
            try {
                layer.drawColor(paper)
                layer.scale(1f / scale, 1f / scale)
                layer.translate(-left.toFloat(), -start.toFloat())
                layer.drawRenderNode(content)
            } finally {
                node.endRecording()
            }
            val save = canvas.save()
            canvas.clipRect(left, start, right, end)
            canvas.translate(left.toFloat(), start.toFloat())
            canvas.scale(scale.toFloat(), scale.toFloat())
            canvas.drawRenderNode(node)
            canvas.restoreToCount(save)
        }
    }

    fun release() {
        top.node.discardDisplayList()
        bottom.node.discardDisplayList()
        content.discardDisplayList()
    }
}
