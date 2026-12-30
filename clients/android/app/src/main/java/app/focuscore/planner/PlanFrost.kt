package app.focuscore.planner

import android.annotation.TargetApi
import android.app.ActivityManager
import android.app.UiModeManager
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RenderEffect
import android.graphics.RenderNode
import android.graphics.Shader
import android.os.Build
import android.provider.Settings
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.widget.FrameLayout

/** PlanFrame supplies either a filtered backdrop or solid paper beneath these tints. */
internal fun Agenda.floatingSurface(fill: Int, radius: Int, opacity: Int = 153) =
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

/** Filter only the scrolling child, then draw the controls at full resolution. */
internal abstract class BarFrame(
    private val host: Agenda,
    private val scroller: View,
    private val fill: Int,
) : FrameLayout(host) {
    protected abstract val headerBottom: Int
    internal abstract val footerTop: Int
    internal open val backdropBottom get() = height
    private var frost: PlanFrost? = null
    private val opaqueCanvas = Paint().apply { color = fill }
    private val barCanvas = Paint(opaqueCanvas).apply {
        alpha = (255 * Design.barCanvasPercent + 50) / 100
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        refreshFrost()
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        if (hasWindowFocus) refreshFrost()
    }

    private fun refreshFrost() {
        if (Build.VERSION.SDK_INT < 31) return
        val enabled = isHardwareAccelerated && host.allowPlanFrost()
        if (enabled == (frost != null)) return
        frost?.release()
        frost = if (enabled) PlanFrost(host, fill) else null
        invalidate()
    }

    override fun onDetachedFromWindow() {
        if (Build.VERSION.SDK_INT >= 31) frost?.release()
        frost = null
        super.onDetachedFromWindow()
    }

    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        if (child !== scroller) return super.drawChild(canvas, child, drawingTime)
        val backdrop = frost?.takeIf {
            canvas.isHardwareAccelerated && child.width > 0 && footerTop > headerBottom
        }
        val result: Boolean
        if (Build.VERSION.SDK_INT >= 31 && backdrop != null) {
            val recording = backdrop.begin(width, height)
            try {
                result = super.drawChild(recording, child, drawingTime)
            } finally {
                backdrop.end()
            }
            backdrop.draw(canvas, headerBottom, footerTop, backdropBottom)
        } else {
            result = super.drawChild(canvas, child, drawingTime)
        }
        drawBarOverlays(canvas, blurred = backdrop != null)
        return result
    }

    var reference = false
    internal fun drawBarOverlays(canvas: Canvas, blurred: Boolean) {
        if (reference && blurred) return
        // Use the active page's fill so empty bars blend into the page, including
        // neutral sheets. Keep the keyboard and unfiltered fallback opaque.
        val paint = if (blurred) barCanvas else opaqueCanvas
        val visibleBottom = if (blurred) backdropBottom else height
        canvas.drawRect(0f, 0f, width.toFloat(), headerBottom.toFloat(), paint)
        if (footerTop < visibleBottom)
            canvas.drawRect(0f, footerTop.toFloat(), width.toFloat(), visibleBottom.toFloat(), paint)
        if (visibleBottom < height)
            canvas.drawRect(0f, visibleBottom.toFloat(), width.toFloat(), height.toFloat(), opaqueCanvas)
    }
}

/**
 * Record the normal child draw once. The unfiltered display list stays live as its
 * descendants scroll or animate. Only two small strips get GPU layers, each at
 * quarter resolution. Controls are drawn afterwards and never feed back into them.
 */
@TargetApi(31)
private class PlanFrost(host: Agenda, private val paper: Int) {
    private val scale = 4
    private val overscan = host.dp(20)
    private val radius = overscan.toFloat() / scale
    private val blur = RenderEffect.createBlurEffect(radius, radius, Shader.TileMode.CLAMP)
    private val content = RenderNode("Plan content")
    private val top = Band("Plan header")
    private val bottom = Band("Plan controls")

    fun begin(width: Int, height: Int): Canvas {
        content.setPosition(0, 0, width, height)
        return content.beginRecording()
    }

    fun end() = content.endRecording()

    fun draw(canvas: Canvas, header: Int, footer: Int, visibleBottom: Int) {
        canvas.drawRenderNode(content)
        // Sample beyond the join so CLAMP cannot stretch a single line of
        // type across the blur. Clip the result exactly to the fixed bars.
        top.draw(canvas, 0, header, 0, minOf(header + overscan, visibleBottom))
        bottom.draw(canvas, footer, visibleBottom, maxOf(footer - overscan, 0), visibleBottom)
    }

    private inner class Band(name: String) {
        val node = RenderNode(name).apply { setRenderEffect(blur) }

        fun draw(canvas: Canvas, start: Int, end: Int, sampleTop: Int, sampleBottom: Int) {
            if (end <= start) return
            val w = (content.width + scale - 1) / scale
            val h = (sampleBottom - sampleTop + scale - 1) / scale
            if (w <= 0 || h <= 0) return
            node.setPosition(0, 0, w, h)
            val layer = node.beginRecording()
            try {
                layer.drawColor(paper)
                layer.scale(1f / scale, 1f / scale)
                layer.translate(0f, -sampleTop.toFloat())
                layer.drawRenderNode(content)
            } finally {
                node.endRecording()
            }
            val save = canvas.save()
            canvas.clipRect(0, start, content.width, end)
            canvas.translate(0f, sampleTop.toFloat())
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
