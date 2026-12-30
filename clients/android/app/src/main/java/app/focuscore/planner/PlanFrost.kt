package app.focuscore.planner

import android.annotation.TargetApi
import android.app.ActivityManager
import android.app.UiModeManager
import android.graphics.BlendMode
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RenderEffect
import android.graphics.RenderNode
import android.graphics.Shader
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.provider.Settings
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.widget.FrameLayout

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

/** The plan, secondary pages and sheets all filter the scrolling child before
 * drawing the controls. The tint matches the canvas of the containing surface. */
internal abstract class BarFrame(
    private val host: Agenda,
    private val scroller: View,
    private val fill: Int,
    protected val fade: Int = host.dp(8),
    private val tintBlurredFooter: Boolean = true,
) : FrameLayout(host) {
    protected abstract val headerBottom: Int
    internal abstract val footerTop: Int
    internal open val backdropBottom get() = height
    private var frost: PlanFrost? = null
    private val wash = Paint().apply { color = fill }
    private val colors = intArrayOf(fill, fill and 0xffffff)
    private val above = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, colors)
    private val below = GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, colors)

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
        frost = if (enabled) PlanFrost(host, fill, fade) else null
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
            canvas.isHardwareAccelerated && child.width > 0 && footerTop > headerBottom + 2 * fade
        }
        val result: Boolean
        if (Build.VERSION.SDK_INT >= 31 && backdrop != null) {
            val recording = backdrop.begin(width, height)
            try {
                result = super.drawChild(recording, child, drawingTime)
            } finally {
                backdrop.end()
            }
            backdrop.draw(canvas, child.left, child.right, headerBottom, footerTop, backdropBottom)
        } else {
            result = super.drawChild(canvas, child, drawingTime)
        }
        drawBarOverlays(canvas, blurred = backdrop != null)
        return result
    }

    internal fun drawBarOverlays(canvas: Canvas, blurred: Boolean) {
        val visibleBottom = backdropBottom
        wash.alpha = if (blurred) 198 else 255
        canvas.drawRect(0f, 0f, width.toFloat(), headerBottom.toFloat(), wash)
        above.alpha = wash.alpha
        above.setBounds(0, headerBottom, width, headerBottom + fade)
        above.draw(canvas)
        // The plan's live blur continues untinted through the gesture inset.
        // Without blur, opaque canvas keeps the controls legible.
        if (!blurred || tintBlurredFooter) {
            below.alpha = wash.alpha
            below.setBounds(0, footerTop - fade, width, footerTop)
            below.draw(canvas)
            canvas.drawRect(0f, footerTop.toFloat(), width.toFloat(), visibleBottom.toFloat(), wash)
        }
        if (visibleBottom < height) {
            wash.alpha = 255
            canvas.drawRect(0f, visibleBottom.toFloat(), width.toFloat(), height.toFloat(), wash)
        }
    }
}

/**
 * Record the normal child draw once. The unfiltered display list stays live as its
 * descendants scroll or animate. Only two small strips get GPU layers, each at
 * quarter resolution. Controls are drawn afterwards and never feed back into them.
 */
@TargetApi(31)
private class PlanFrost(host: Agenda, private val paper: Int, private val fade: Int) {
    private val scale = 4
    private val radius = host.dp(20).toFloat() / scale
    private val blur = RenderEffect.createBlurEffect(radius, radius, Shader.TileMode.CLAMP)
    private val content = RenderNode("Plan content")
    private val top = Band("Plan header", true)
    private val bottom = Band("Plan controls", false)

    fun begin(width: Int, height: Int): Canvas {
        content.setPosition(0, 0, width, height)
        return content.beginRecording()
    }

    fun end() = content.endRecording()

    fun draw(canvas: Canvas, left: Int, right: Int, header: Int, footer: Int, visibleBottom: Int) {
        canvas.drawRenderNode(content)
        top.draw(canvas, left, right, 0, header + fade)
        if (footer < visibleBottom) bottom.draw(canvas, left, right, footer - fade, visibleBottom)
    }

    private inner class Band(name: String, private val header: Boolean) {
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
