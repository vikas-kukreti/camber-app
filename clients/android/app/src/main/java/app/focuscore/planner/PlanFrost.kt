package app.focuscore.planner

import android.annotation.TargetApi
import android.app.ActivityManager
import android.app.UiModeManager
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RenderEffect
import android.graphics.RenderNode
import android.graphics.Shader
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.provider.Settings
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.widget.FrameLayout

/** Draw the shared filtered list inside each control's own display list. The
 * same clipping, translation and opacity then apply to the whole surface. */
internal class FloatingSurface : GradientDrawable() {
    private val clip = Path()
    private var frame: BarFrame? = null
    private var left = 0f
    private var top = 0f

    fun align(parent: BarFrame?, x: Float, y: Float) {
        if (parent === frame && left == x && top == y) return
        frame = parent
        left = x
        top = y
        invalidateSelf()
    }

    override fun draw(canvas: Canvas) {
        val parent = frame
        if (parent != null && canvas.isHardwareAccelerated) {
            val save = canvas.save()
            clip.rewind()
            clip.addRoundRect(0f, 0f, bounds.width().toFloat(), bounds.height().toFloat(),
                cornerRadius, cornerRadius, Path.Direction.CW)
            canvas.clipPath(clip)
            canvas.translate(-left, -top)
            parent.drawControlBackdrop(canvas)
            canvas.restoreToCount(save)
        }
        super.draw(canvas)
    }
}

internal fun Agenda.floatingSurface(fill: Int, radius: Int, opacity: Int = 153) =
    if (Build.VERSION.SDK_INT < 31) shape(fill, radius)
    else FloatingSurface().apply {
        setColor((fill and 0xffffff) or (opacity shl 24))
        cornerRadius = dp(radius).toFloat()
        setStroke(dp(1), (ink and 0xffffff) or 0x0d000000)
    }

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
    protected open val bottomInset get() = 0
    protected open val headerFeather get() = 0
    protected open val hasFloatingControls = false
    private var frost: PlanFrost? = null
    protected val filtering get() = frost != null
    private val opaqueCanvas = Paint().apply { color = fill }
    private val headerCanvas = Paint(opaqueCanvas).apply {
        alpha = (255 * Design.headerCanvasPercent + 50) / 100
    }
    private val barCanvas = Paint(opaqueCanvas).apply {
        alpha = (255 * Design.barCanvasPercent + 50) / 100
    }
    private val fade = Paint()
    private var fadeHeight = 0
    private val feather = Paint().apply {
        // Ease both ends and keep the same canvas RGB through transparent stops.
        val rgb = fill and 0xffffff
        shader = LinearGradient(0f, 0f, 0f, 1f, intArrayOf(rgb, rgb or 0x28000000,
            rgb or (128 shl 24), rgb or (215 shl 24), fill), null, Shader.TileMode.CLAMP)
    }

    private fun fadeToCanvas(canvas: Canvas, from: Int, to: Int) {
        if (from == to) return
        val save = canvas.save()
        canvas.translate(0f, from.toFloat())
        canvas.scale(1f, (to - from).toFloat())
        canvas.drawRect(0f, 0f, width.toFloat(), 1f, feather)
        canvas.restoreToCount(save)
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
        frost = if (enabled) PlanFrost(host, fill, hasFloatingControls) else null
        invalidate()
    }

    override fun onDetachedFromWindow() {
        if (Build.VERSION.SDK_INT >= 31) frost?.release()
        frost = null
        super.onDetachedFromWindow()
    }

    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        if (child !== scroller) return super.drawChild(canvas, child, drawingTime)
        val backdrop = frost?.takeIf { canvas.isHardwareAccelerated && child.width > 0 }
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

    internal fun drawControlBackdrop(canvas: Canvas) {
        if (Build.VERSION.SDK_INT >= 31) frost?.drawControl(canvas)
        canvas.drawPaint(barCanvas)
    }

    internal fun drawBarOverlays(canvas: Canvas, blurred: Boolean) {
        // Use the active page's fill so empty bars blend into the page, including
        // neutral sheets. Keep the keyboard and unfiltered fallback opaque.
        canvas.drawRect(0f, 0f, width.toFloat(), headerBottom.toFloat(), if (blurred) headerCanvas else opaqueCanvas)
        val cover = if (blurred && !hasFloatingControls) backdropBottom else minOf(footerTop, backdropBottom)
        if (cover < height)
            canvas.drawRect(0f, cover.toFloat(), width.toFloat(), height.toFloat(), opaqueCanvas)
        if (blurred && hasFloatingControls) {
            // Join the tinted blur and sharp content at the same canvas color.
            // Keep the fade within the last row's measured resting clearance.
            val extent = headerFeather
            fadeToCanvas(canvas, headerBottom - extent / 2, headerBottom)
            fadeToCanvas(canvas, headerBottom + extent, headerBottom)
            fadeToCanvas(canvas, cover - host.dp(Design.mobileGutter), cover)
            // Only the sharp copy is covered through the physical edge. Each
            // capsule still samples the original, unmasked scrolling display list.
            return
        }
        if (!blurred || bottomInset <= 0 || backdropBottom < height) return
        if (fadeHeight != bottomInset) {
            fadeHeight = bottomInset
            // Pin the final pixel center to solid canvas.
            fade.shader = LinearGradient(0f, 0f, 0f, fadeHeight - .5f, fill and 0xffffff, fill, Shader.TileMode.CLAMP)
        }
        val save = canvas.save()
        canvas.translate(0f, (height - fadeHeight).toFloat())
        canvas.drawRect(0f, 0f, width.toFloat(), fadeHeight.toFloat(), fade)
        canvas.restoreToCount(save)
    }
}

/**
 * Record the normal child draw once. The unfiltered display list stays live as its
 * descendants scroll or animate. Only two small strips get GPU layers, each at
 * quarter resolution. Controls are drawn afterwards and never feed back into them.
 */
@TargetApi(31)
private class PlanFrost(host: Agenda, private val paper: Int, controls: Boolean) {
    private val scale = 4
    private val overscan = host.dp(20)
    private val radius = overscan.toFloat() / scale
    private val blur = RenderEffect.createBlurEffect(radius, radius, Shader.TileMode.CLAMP)
    private val content = RenderNode("Plan content")
    private val top = Band("Plan header")
    private val bottom = if (controls) Band("Plan controls") else null

    fun begin(width: Int, height: Int): Canvas {
        content.setPosition(0, 0, width, height)
        return content.beginRecording()
    }

    fun end() = content.endRecording()

    fun draw(canvas: Canvas, header: Int, footer: Int, visibleBottom: Int) {
        canvas.drawRenderNode(content)
        // Sample beyond the join so CLAMP cannot stretch a single line of
        // type across the blur. Clip the result exactly to the fixed bars.
        top.prepare(0, minOf(header + overscan, visibleBottom))
        val save = canvas.save()
        canvas.clipRect(0, 0, content.width, header)
        canvas.drawRenderNode(top.node)
        canvas.restoreToCount(save)
        bottom?.prepare(maxOf(footer - overscan, 0), visibleBottom)
    }

    fun drawControl(canvas: Canvas) {
        bottom?.let { canvas.drawRenderNode(it.node) }
    }

    private inner class Band(name: String) {
        val node = RenderNode(name).apply {
            setRenderEffect(blur)
            pivotX = 0f
            pivotY = 0f
            scaleX = scale.toFloat()
            scaleY = scale.toFloat()
        }

        fun prepare(sampleTop: Int, sampleBottom: Int) {
            val w = (content.width + scale - 1) / scale
            val h = (sampleBottom - sampleTop + scale - 1) / scale
            if (w <= 0 || h <= 0) {
                node.discardDisplayList()
                return
            }
            node.setPosition(0, sampleTop, w, sampleTop + h)
            val layer = node.beginRecording()
            try {
                layer.drawColor(paper)
                layer.scale(1f / scale, 1f / scale)
                layer.translate(0f, -sampleTop.toFloat())
                layer.drawRenderNode(content)
            } finally {
                node.endRecording()
            }
        }
    }

    fun release() {
        top.node.discardDisplayList()
        bottom?.node?.discardDisplayList()
        content.discardDisplayList()
    }
}
