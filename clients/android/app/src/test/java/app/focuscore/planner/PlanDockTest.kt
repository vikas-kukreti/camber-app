package app.focuscore.planner

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import java.time.Duration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowUiAutomation

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w320dp-h640dp-mdpi")
class PlanDockTest {
    private fun PlanDock.checkBackplate(host: Agenda) {
        val plate = background as GradientDrawable
        assertEquals((host.card and 0xffffff) or (153 shl 24), plate.color!!.defaultColor)
        assertEquals(host.dp(32).toFloat(), plate.cornerRadius, 0f)
    }

    // Capture what the dock actually draws, including extra or faded pills.
    private fun PlanDock.pill(): RectF {
        val bounds = mutableListOf<RectF>()
        draw(object : Canvas() {
            override fun drawRoundRect(left: Float, top: Float, right: Float, bottom: Float,
                rx: Float, ry: Float, paint: Paint) {
                // Native GradientDrawable draws the dock-wide fill and border first.
                if (left < paddingLeft && right > this@pill.width - paddingRight && top < paddingTop) return
                assertEquals(34, paint.alpha)
                bounds.add(RectF(left, top, right, bottom))
            }
        })
        return bounds.single()
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w375dp-h816dp-xhdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun directJumpsFadeTheWholeCaptionInsideTheCapsule() {
        val scale = RuntimeEnvironment.getFontScale()
        try {
            for ((width, font) in listOf(375 to 1f, 390 to 1f, 320 to 1f, 320 to 2f)) {
                RuntimeEnvironment.setFontScale(font)
                val host = Robolectric.buildActivity(Agenda::class.java).get()
                for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                    val dock = PlanDock(host) {}.apply {
                        layoutDirection = direction
                        measure(View.MeasureSpec.makeMeasureSpec(host.dp(width - 2 * Design.mobileGutter), View.MeasureSpec.EXACTLY),
                            View.MeasureSpec.makeMeasureSpec(host.dp(58), View.MeasureSpec.EXACTLY))
                        layout(0, 0, measuredWidth, measuredHeight)
                    }
                    val tabs = PlanTab.entries.map { dock.getChildAt(it.ordinal) as SymbolButton }
                    val targets = tabs.map { it.left to it.right }
                    val anchors = PlanTab.entries.map { destination ->
                        dock.transition(destination, destination, 1f)
                        val pill = dock.pill()
                        val tab = tabs[destination.ordinal]
                        val left = minOf(tab.glyph.x, tab.caption.x)
                        val right = maxOf(tab.glyph.x + tab.glyph.width, tab.caption.x + tab.caption.width)
                        assertEquals(pill.centerX(), tab.left + (left + right) * .5f, .01f)
                        assertTrue(left >= -.01f && right <= tab.width + .01f)
                        assertEquals(1f, tab.caption.alpha, .001f)
                        assertTrue(tab.caption.width - tab.caption.paddingStart >=
                            tab.caption.paint.measureText(destination.title))
                        assertTrue(tabs.all { it.width >= host.dp(48) && it.height >= host.dp(48) })
                        pill
                    }
                    val pitch = (anchors.last().centerX() - anchors.first().centerX()) / tabs.lastIndex
                    anchors.forEachIndexed { i, pill ->
                        assertEquals(anchors.first().centerX() + i * pitch, pill.centerX(), .01f)
                        assertEquals(anchors.first().width(), pill.width(), .01f)
                    }
                    if (width >= 375) {
                        for (from in PlanTab.entries) for (to in PlanTab.entries) {
                            for (step in 0..20) {
                                dock.transition(from, to, step / 20f, settling = true)
                                assertEquals(targets, tabs.map { it.left to it.right })
                                tabs.forEachIndexed { i, tab ->
                                    val departing = i == from.ordinal && step < 20
                                    val arriving = i == to.ordinal && step > 0
                                    if (!departing && !arriving) {
                                        assertEquals(anchors[i].centerX(),
                                            tab.left + tab.glyph.x + tab.glyph.width * .5f, .01f)
                                    }
                                }
                            }
                        }
                    }
                    for (from in listOf(PlanTab.Day, PlanTab.Progress)) {
                        val to = if (from == PlanTab.Day) PlanTab.Progress else PlanTab.Day
                        dock.transition(from, from, 1f)
                        val start = dock.pill()
                        val gestureTargets = tabs.map { it.left to it.right }
                        val opacities = mutableListOf<Float>()
                        for (step in 0..100) {
                            val t = step / 100f
                            dock.transition(from, to, t)
                            val frame = dock.pill()
                            assertEquals(start.width(), frame.width(), .01f)
                            assertEquals(gestureTargets, tabs.map { it.left to it.right })
                            val owner = if (step < 50) from else to
                            opacities.add(tabs[owner.ordinal].caption.alpha)
                            for ((i, tab) in tabs.withIndex()) {
                                val word = tab.caption
                                val message = "$width/$direction $from → $to at $step%: ${word.text}"
                                if (i != owner.ordinal || step == 50) assertEquals(message, 0f, word.alpha, 0f)
                                if (word.alpha > 0f) {
                                    val icon = tab.glyph
                                    assertEquals(View.VISIBLE, word.visibility)
                                    assertEquals(0, word.layout.getEllipsisCount(0))
                                    assertEquals(message, 1, word.lineCount)
                                    assertEquals(message, word.length(), word.layout.getLineEnd(0))
                                    val left = tab.left + minOf(icon.x, word.x)
                                    val right = tab.left + maxOf(icon.x + icon.width, word.x + word.width)
                                    assertTrue(message, left >= frame.left - .01f && right <= frame.right + .01f)
                                }
                                if (i == owner.ordinal && (step == 0 || step == 100))
                                    assertEquals(message, 1f, word.alpha, 0f)
                            }
                        }
                        for (fade in listOf(opacities.take(51), opacities.takeLast(51).reversed())) {
                            assertTrue(fade.any { it > 0f && it < 1f })
                            assertTrue(fade.zipWithNext().all { (a, b) -> a >= b })
                        }
                    }
                }
            }
        } finally {
            RuntimeEnvironment.setFontScale(scale)
        }
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    fun oneCapsuleFollowsEveryPairWithFullSizeIconsAndWholeWords() {
        val scale = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        try {
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                val dock = PlanDock(controller.get()) {}.apply {
                    checkBackplate(controller.get())
                    layoutDirection = direction
                    measure(View.MeasureSpec.makeMeasureSpec(284, View.MeasureSpec.EXACTLY),
                        View.MeasureSpec.makeMeasureSpec(58, View.MeasureSpec.EXACTLY))
                    layout(0, 0, measuredWidth, measuredHeight)
                }
                val tabs = PlanTab.entries.map { dock.getChildAt(it.ordinal) as ViewGroup }
                for (from in PlanTab.entries) for (to in PlanTab.entries) {
                    if (from == to) continue
                    dock.transition(to, to, 1f)
                    val end = dock.pill()
                    dock.transition(from, from, 1f)
                    dock.bind(from, 2)
                    val start = dock.pill()
                    assertEquals(direction == View.LAYOUT_DIRECTION_LTR, (start.centerX() < end.centerX()) == (from < to))
                    for (step in 0..20) {
                        val t = step / 20f
                        dock.transition(from, to, t, settling = true)
                        val frame = dock.pill()
                        assertEquals(start.centerX() + (end.centerX() - start.centerX()) * t, frame.centerX(), .01f)
                        assertEquals(start.width() + (end.width() - start.width()) * t, frame.width(), .01f)
                        assertEquals(tabs[from.ordinal], tabs.single { it.isSelected })
                        val bounds = tabs.flatMap { tab ->
                            assertTrue(tab.width >= 48 && tab.height >= 48)
                            val icon = tab.getChildAt(0)
                            assertEquals(1f, icon.scaleX * tab.scaleX, 0f)
                            assertEquals(1f, icon.scaleY * tab.scaleY, 0f)
                            assertTrue(icon.x >= 0f && icon.x + icon.width <= tab.width)
                            val word = tab.getChildAt(1) as TextView
                            assertEquals(0, word.layout.getEllipsisCount(0))
                            if (word.alpha > 0f) {
                                assertTrue(tab.left + minOf(icon.x, word.x) >= frame.left - .01f)
                                assertTrue(tab.left + maxOf(icon.x + icon.width, word.x + word.width) <= frame.right + .01f)
                            }
                            listOf(icon, word).filter { it.visibility == View.VISIBLE }.map {
                                val x = tab.left + it.x
                                x to x + it.width
                            }
                        }.sortedBy { it.first }
                        assertTrue(bounds.size <= 5 && bounds.first().first >= 0 && bounds.last().second <= dock.width)
                        assertTrue(bounds.zipWithNext().all { (a, b) -> a.second <= b.first + .01f })
                        val opacities = tabs.map { it.getChildAt(1).alpha }
                        dock.transition(to, from, 1f - t)
                        assertEquals(frame.centerX(), dock.pill().centerX(), .01f)
                        tabs.forEachIndexed { i, tab -> assertEquals(opacities[i], tab.getChildAt(1).alpha, .001f) }
                    }
                }
            }
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(scale)
        }
    }

    private fun View.tree(): Sequence<View> = sequence {
        yield(this@tree)
        if (this@tree is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun lightBarsShareTheCanvasThroughBothInsets() = checkBarPixels()

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w320dp-h640dp-night-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun darkBarsShareTheCanvasThroughBothInsets() = checkBarPixels()

    private fun checkBarPixels() {
        // Draw the frames directly without opening the native plan store.
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        with(host) {
            val dock = PlanDock(host) {}
            val pager = TabPager(host, dock, { _, _ -> false }, { column() }, {})
            val plan = PlanFrame(host, pager, column(), column().apply { visibility = View.GONE },
                column().apply { minimumHeight = 68 }, TimerHandle(host, {}, { _, _ -> }), dock)
            fun render(frame: BarFrame): Bitmap {
                frame.measure(View.MeasureSpec.makeMeasureSpec(320, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(640, View.MeasureSpec.EXACTLY))
                frame.layout(0, 0, 320, 640)
                return Bitmap.createBitmap(320, 640, Bitmap.Config.ARGB_8888).also { frame.draw(Canvas(it)) }
            }
            fun Bitmap.checkLine(y: Int, fill: Int) {
                for (x in 0 until width) assertEquals(fill, getPixel(x, y))
            }
            plan.applyInsets(0, 32, 0, 24)
            for (underlay in listOf(host.paper, Color.MAGENTA)) {
                // The opaque fallback conceals a bright row inside the rounded
                // plate while leaving the surrounding gaps and corners clear.
                pager.setBackgroundColor(underlay)
                val image = render(plan)
                dock.checkBackplate(host)
                for (y in listOf(0, 31, 639)) image.checkLine(y, host.paper)
                for (y in listOf(dock.top - 1, dock.bottom, 615)) image.checkLine(y, underlay)
                for (y in listOf(dock.top + 2, dock.bottom - 3)) {
                    for (x in listOf(0, dock.left, dock.right - 1, image.width - 1))
                        assertEquals(underlay, image.getPixel(x, y))
                    val plate = image.getPixel(image.width / 2, y)
                    for (shift in listOf(0, 8, 16)) {
                        fun channel(color: Int) = (color shr shift) and 255
                        assertEquals(.6 * channel(host.card) + .4 * channel(host.paper), channel(plate).toDouble(), 1.0)
                    }
                }
                assertEquals(underlay, image.getPixel(0, 320))
            }
            for (surface in listOf(host.paper, host.card)) {
                val rows = android.widget.FrameLayout(host).apply { setBackgroundColor(Color.MAGENTA) }
                val header = host.column().apply { setPadding(0, 12, 0, 12); addView(rows) }
                val footer = host.row().apply { minimumHeight = 48 }
                val panel = PagePanel(host, header, rows, footer, surface)
                panel.insets(32, 24)
                val fallback = render(panel)
                val lines = listOf(0, 31, 43, panel.footerTop, 615, 616, 639)
                for (y in lines) fallback.checkLine(y, surface)
                assertEquals(Color.MAGENTA, fallback.getPixel(0, 320))
                // No seam when the blurred backdrop is empty, including Search's
                // neutral sheet. Both safe areas use the page's own canvas.
                // Avoid 8-bit software Canvas truncating the premultiplied tint.
                val image = Bitmap.createBitmap(320, 640, Bitmap.Config.RGBA_F16)
                image.eraseColor(surface)
                panel.drawBarOverlays(Canvas(image), blurred = true)
                for (y in lines + listOf(44, panel.footerTop - 1)) image.checkLine(y, surface)
                image.eraseColor(Color.TRANSPARENT)
                panel.drawBarOverlays(Canvas(image), blurred = true)
                val alpha = 128 // 50% opacity rounded to 8 bits
                val tint = (surface and 0xffffff) or (alpha shl 24)
                for (y in listOf(0, 31, 43)) image.checkLine(y, tint)
                for (y in listOf(44, 320, panel.footerTop - 1, panel.footerTop, 615))
                    image.checkLine(y, Color.TRANSPARENT)
                for (y in 616..639) {
                    val opacity = Color.alpha(image.getPixel(160, y))
                    assertEquals(255 * (y - 616 + .5) / 23.5, opacity.toDouble(), 1.0)
                }
                image.checkLine(639, surface)
                image.eraseColor(Color.MAGENTA)
                panel.drawBarOverlays(Canvas(image), blurred = true)
                // F16 blending can round a half-step either way on conversion to RGB8.
                for (y in listOf(0, 31, 43)) {
                    val blended = image.getPixel(0, y)
                    assertEquals(255 - alpha + Color.red(surface) * alpha / 255.0, Color.red(blended).toDouble(), 1.0)
                    assertEquals(Color.green(surface) * alpha / 255.0, Color.green(blended).toDouble(), 1.0)
                    assertEquals(255 - alpha + Color.blue(surface) * alpha / 255.0, Color.blue(blended).toDouble(), 1.0)
                    image.checkLine(y, blended)
                }
            }
        }
    }

    @Test
    fun tapUsesTheWholeGlideAndCanBeCaughtReversedOrSkipped() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val main = shadowOf(Looper.getMainLooper())
        val root = controller.get().window.decorView
        val dock = root.tree().filterIsInstance<PlanDock>().single()
        val pager = root.tree().filterIsInstance<TabPager>().single()
        fun frames(count: Int) = repeat(count) { main.idleFor(Duration.ofMillis(16)) }
        fun tap(tab: PlanTab) = dock.getChildAt(tab.ordinal).performClick()
        try {
            val timeout = System.nanoTime() + 5_000_000_000L
            while ((!dock.isLaidOut || pager.childCount == 0) && System.nanoTime() < timeout) {
                main.idle()
                Thread.yield()
            }
            dock.checkBackplate(controller.get())
            val backplate = dock.background
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            ShadowChoreographer.setPaused(true)
            val today = pager.getChildAt(0)
            val start = dock.pill().centerX()
            tap(PlanTab.Progress)
            assertEquals(2, pager.childCount)
            frames(11)
            assertSame(backplate, dock.background)
            val middle = dock.pill().centerX()
            assertEquals(.5f, -today.translationX / pager.width, .12f)
            assertEquals(.5f, middle / dock.width, .12f)
            tap(PlanTab.Progress)
            assertEquals(middle, dock.pill().centerX(), .01f)
            frames(8)
            assertEquals(2, pager.childCount)
            frames(6)
            assertEquals(1, pager.childCount)
            val end = dock.pill().centerX()
            assertTrue(middle in (start + 1)..(end - 1))

            pager.dragTo(PlanTab.Day, .35f)
            val held = dock.pill().centerX()
            assertEquals(end + (start - end) * .35f, held, .01f)
            pager.cancelDrag()
            tap(PlanTab.Day)
            assertEquals(held, dock.pill().centerX(), .01f)
            val down = SystemClock.uptimeMillis()
            fun touch(action: Int, x: Float, dt: Long) {
                val event = MotionEvent.obtain(down, down + dt, action, x, pager.height / 2f, 0)
                pager.dispatchTouchEvent(event)
                event.recycle()
            }
            touch(MotionEvent.ACTION_DOWN, 180f, 0)
            touch(MotionEvent.ACTION_MOVE, 100f, 50)
            assertTrue(dock.pill().centerX() > held)
            touch(MotionEvent.ACTION_MOVE, 180f, 100)
            assertEquals(held, dock.pill().centerX(), .01f)
            touch(MotionEvent.ACTION_CANCEL, 180f, 150)
            tap(PlanTab.Inbox)
            assertEquals(held, dock.pill().centerX(), .01f)
            // Catch the original pair before it reaches the new destination.
            touch(MotionEvent.ACTION_DOWN, 180f, 200)
            touch(MotionEvent.ACTION_MOVE, 200f, 260)
            touch(MotionEvent.ACTION_UP, 200f, 320)
            frames(25)
            assertTrue(dock.getChildAt(1).isSelected)
            assertEquals(1, pager.childCount)

            ShadowUiAutomation.setAnimationScaleCompat(0f)
            tap(PlanTab.Progress)
            assertEquals(end, dock.pill().centerX(), .01f)
            assertEquals(1, pager.childCount)
            assertTrue(dock.getChildAt(3).isSelected)
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            controller.pause().stop().destroy()
        }
    }
}
