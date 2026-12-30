package app.focuscore.planner

import android.annotation.SuppressLint
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView

/** ScrollView normally reveals focused fields against the physical edges of the window. */
@SuppressLint("ViewConstructor")
internal class PageScroll(host: Agenda) : ScrollView(host) {
    init {
        isVerticalScrollBarEnabled = false
    }

    override fun computeScrollDeltaToGetChildRectOnScreen(rect: Rect): Int {
        val top = scrollY + paddingTop
        val bottom = scrollY + height - paddingBottom
        return when {
            rect.bottom > bottom && rect.top > top -> minOf(rect.bottom - bottom, rect.top - top)
            rect.top < top && rect.bottom < bottom -> maxOf(rect.top - top, rect.bottom - bottom)
            else -> 0
        }
    }
}

/** The viewport fills the surface. Only its resting positions account for the fixed controls. */
@SuppressLint("ViewConstructor")
internal class PagePanel(
    host: Agenda,
    header: ViewGroup,
    private val viewport: ViewGroup,
    private val footer: View?,
    fill: Int,
) : FrameLayout(host) {
    // Shield blank space between controls as well. PullFrame can still claim a downward pull.
    private fun overlay() = object : FrameLayout(context) {
        init { importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO }
        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent) = true
    }

    private val head = overlay()
    private val foot = overlay()
    private val form = (viewport as? PageScroll)?.getChildAt(0) as? LinearLayout
    private val topGap = maxOf((viewport.layoutParams as? ViewGroup.MarginLayoutParams)?.topMargin ?: 0,
        host.dp(if (host.compactHeight) 4 else 10))
    private val bottomGap = host.dp(if (host.compactHeight) 4 else 12)
    private val bottomSpace = header.paddingBottom
    private val fieldHeight = host.dp(52)
    private val wash = Paint().apply { color = fill; alpha = 240 }
    private val colors = intArrayOf(wash.color, fill and 0x00ffffff)
    private val above = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, colors)
    private val below = GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, colors)
    private val fade = host.dp(if (host.compactHeight) 12 else 24)

    init {
        header.removeView(viewport)
        header.setPadding(header.paddingLeft, header.paddingTop, header.paddingRight, 0)
        head.addView(header, LayoutParams(-1, -2))
        if (footer != null) foot.addView(footer, LayoutParams(-1, -2))
        viewport.clipToPadding = false
        addView(viewport, LayoutParams(-1, -1).apply {
            leftMargin = header.paddingLeft
            rightMargin = header.paddingRight
        })
        addView(head, LayoutParams(-1, -2, Gravity.TOP))
        addView(foot, LayoutParams(-1, -2, Gravity.BOTTOM))
        foot.setPadding(header.paddingLeft, 0, header.paddingRight, bottomSpace)
    }

    fun insets(top: Int, bottom: Int) {
        head.setPadding(0, top, 0, 0)
        foot.setPadding(foot.paddingLeft, 0, foot.paddingRight, bottom + bottomSpace)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Measure live headers (validation, text scaling, search status) before the list so
        // even a wrap-content sheet gets the right height on the first IME animation frame.
        measureChild(head, widthMeasureSpec, heightMeasureSpec)
        measureChild(foot, widthMeasureSpec, heightMeasureSpec)
        // A landscape IME can leave less than one input row between Cancel and Start.
        // In that case keep Start reachable at the end of the duration form.
        if (footer != null && form != null) {
            val space = MeasureSpec.getSize(heightMeasureSpec) - head.measuredHeight - topGap -
                foot.paddingBottom - footer.measuredHeight - bottomGap
            val inline = space < fieldHeight
            if (inline != (footer.parent === form)) {
                (footer.parent as ViewGroup).removeView(footer)
                if (inline) form.addView(footer, LinearLayout.LayoutParams(-1, -2).apply { topMargin = bottomGap })
                else foot.addView(footer, LayoutParams(-1, -2))
                measureChild(foot, widthMeasureSpec, heightMeasureSpec)
            }
        }
        val gap = if (footer != null && footer.parent === foot && footer.visibility != GONE) bottomGap else 0
        // Keep the padding on the scroller so native accessibility paging advances by
        // the visible span, even though drawing continues beyond it.
        viewport.setPadding(viewport.paddingLeft, head.measuredHeight + topGap,
            viewport.paddingRight, foot.measuredHeight + gap)
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        val more = super.drawChild(canvas, child, drawingTime)
        if (child === viewport) {
            // Finish both fades inside the reserved space, clear of the resting rows.
            val start = viewport.paddingTop
            val end = height - viewport.paddingBottom
            canvas.drawRect(0f, 0f, width.toFloat(), (start - fade).toFloat(), wash)
            above.setBounds(0, start - fade, width, start)
            above.draw(canvas)
            canvas.drawRect(0f, (end + fade).toFloat(), width.toFloat(), height.toFloat(), wash)
            below.setBounds(0, end, width, end + fade)
            below.draw(canvas)
        }
        return more
    }
}
