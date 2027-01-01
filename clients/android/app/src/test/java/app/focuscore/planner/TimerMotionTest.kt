package app.focuscore.planner

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Rect
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.time.Duration
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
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
@Config(sdk = [34], qualifiers = "w390dp-h774dp-mdpi")
class TimerMotionTest {
    private val now = System.currentTimeMillis()
    private val session = JSONObject().put("task", "").put("title", "Review").put("id", "s")
        .put("resting", false).put("start", now - 30_000).put("end", now + 30_000)
    private val state = JSONObject().put("offset", 0).put("tasks", JSONArray()).put("session", session)

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun immersiveGroupHasNineSafeDestinationsEvenPausedWithLargeText() {
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val title = "Polish the chapter on the history of the development of public libraries"
        session.put("task", "item").put("title", title).put("pause", now).put("end", now + 36000000)
        val insets = android.view.WindowInsets.Builder()
            .setInsetsIgnoringVisibility(android.view.WindowInsets.Type.systemBars(), android.graphics.Insets.of(28, 24, 0, 32))
            .build()
        fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
        try {
            for ((width, height) in listOf(320 to 640, 640 to 320)) {
                val locations = mutableSetOf<Pair<Float, Float>>()
                repeat(10) { index ->
                    val start = android.os.SystemClock.uptimeMillis() - index * 60000L
                    val screen = ImmersiveTimer(host, ImmersiveSession("s", start)) {}
                    screen.bind(state, session)
                    screen.dispatchApplyWindowInsets(insets)
                    screen.measure(exact(width), exact(height))
                    screen.layout(0, 0, width, height)
                    val group = screen.getChildAt(0) as ViewGroup
                    val caption = group.getChildAt(0) as TextView
                    val clock = group.getChildAt(1) as SessionClock
                    assertEquals(title, caption.text.toString())
                    assertTrue(caption.lineCount in 2..3)
                    assertTrue(caption.bottom < clock.top)
                    assertEquals("10:00:00", clock.text.toString())
                    assertEquals("tnum", clock.fontFeatureSettings)
                    assertTrue(clock.layout.getLineWidth(0) <= clock.width + 1)
                    assertTrue(group.x >= 28 + Design.immersiveInset && group.y >= 24 + Design.immersiveInset)
                    assertTrue(group.x + group.width <= width - Design.immersiveInset)
                    assertTrue(group.y + group.height <= height - 32 - Design.immersiveInset)
                    val position = group.translationX to group.translationY
                    if (index % 9 == 0) assertEquals(0f to 0f, position)
                    locations.add(position)
                }
                assertEquals(9, locations.size)
            }
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(1f)
        }
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun narrowTaskActionsKeepTheirSymbols() = checkTaskActions(1f)

    @Test @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun narrowTaskActionsStackBeforeDroppingSymbols() = checkTaskActions(1.2f)

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun largeTaskActionsKeepTheirSymbols() = checkTaskActions(2f)

    @Test @Config(qualifiers = "w329dp-h658dp-night-420dpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun pausedHourKeepsItsTitleRoute() = checkTitleRoute("Review design notes", 90, 864, 1728, 1.2f)

    @Test @Config(qualifiers = "w412dp-h914dp-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun pausedTaskKeepsItsTitleRoute() = checkTitleRoute("Write project brief", 45, 412, 914, 1f)

    private fun checkTitleRoute(title: String, minutes: Int, width: Int, height: Int, scale: Float) {
        RuntimeEnvironment.setFontScale(scale)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val main = shadowOf(Looper.getMainLooper())
        try {
            val task = JSONObject().put("id", "a").put("title", title)
            state.getJSONArray("tasks").put(task)
            session.put("task", "a").put("title", title)
                .put("start", now - 4000).put("end", now + minutes * 60000 - 4000).put("pause", now)
            val epoch = now - android.os.SystemClock.elapsedRealtime()
            val player = TimerHandle(host, {}, { _, _ -> })
            val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
            val root = host.findViewById<ViewGroup>(android.R.id.content)
            root.addView(player, FrameLayout.LayoutParams(-1, -2))
            root.addView(panel)
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val pixels = IntArray(width * height)
            val base = IntArray(pixels.size)
            fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
            fun update(paused: Boolean) {
                val time = epoch + android.os.SystemClock.elapsedRealtime()
                state.put("offset", time - System.currentTimeMillis())
                if (paused) session.put("pause", time) else {
                    val idle = time - session.getLong("pause")
                    session.remove("pause")
                    for (key in listOf("start", "end")) session.put(key, session.getLong(key) + idle)
                }
                player.removeAllViews()
                panel.removeAllViews()
                player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
                panel.addView(host.focusScreen(state, session, title) {}.apply {
                    setPadding(0, host.dp(24), 0, host.dp(48))
                }, LinearLayout.LayoutParams(-1, 0, 1f))
            }
            fun titleInk(): Rect {
                player.measure(exact(width), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
                player.layout(0, 0, width, player.measuredHeight)
                panel.measure(exact(width), exact(height))
                panel.layout(0, 0, width, height)
                val caption = panel.findViewWithTag<View>("session-caption")
                panel.draw(canvas)
                bitmap.getPixels(pixels, 0, width, 0, 0, width, height)
                caption.alpha = 0f
                panel.draw(canvas)
                bitmap.getPixels(base, 0, width, 0, 0, width, height)
                caption.alpha = 1f
                return changedPixels(pixels, base, width).also { assertFalse(it.isEmpty) }
            }
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            ShadowChoreographer.setPaused(true)
            update(true)
            for (p in listOf(.4f, .55f, .7f, .72f)) {
                panel.place(p)
                val expected = titleInk()
                for (paused in listOf(false, true, false, true)) {
                    update(paused)
                    assertEquals("phase change at $p", expected, titleInk())
                    main.idleFor(Duration.ofMillis(96))
                    assertEquals("before interruption at $p", expected, titleInk())
                }
            }
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(1f)
        }
    }

    @Test @Config(qualifiers = "w329dp-h658dp-night-420dpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun pausedHourKeepsPhaseClockAndMoreClearDuringTheLift() {
        RuntimeEnvironment.setFontScale(1.2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        try {
            val title = "Review design notes"
            val task = JSONObject().put("id", "a").put("title", title)
            state.getJSONArray("tasks").put(task)
            session.put("task", "a").put("title", title).put("start", now - 4_000)
                .put("end", now + 90 * 60_000 - 4_000).put("pause", now).put("keepOpen", true)
            val player = TimerHandle(host, {}, { _, _ -> })
            val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
            val width = 864
            val height = 1728
            fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
            player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
            player.measure(exact(width), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
            player.layout(0, 0, width, player.measuredHeight)
            panel.addView(host.focusScreen(state, session, title) {}.apply {
                setPadding(0, host.dp(24), 0, host.dp(48))
            }, LinearLayout.LayoutParams(-1, 0, 1f))
            panel.measure(exact(width), exact(height))
            panel.layout(0, 0, width, height)
            assertEquals("1:29:56", panel.findViewWithTag<SessionClock>("session-clock").text.toString())
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val shape = TimerOutline(host, player)
            val pixels = IntArray(width * height)
            val base = IntArray(pixels.size)
            fun draw(output: IntArray) {
                bitmap.eraseColor(Color.TRANSPARENT)
                panel.draw(canvas)
                bitmap.getPixels(output, 0, width, 0, 0, width, height)
            }
            fun ink(key: Any): Rect {
                val views = listOf(player, panel).map { it.findViewWithTag<View>(key) }
                views.forEach { it.alpha = 0f }
                draw(base)
                views.forEach { it.alpha = 1f }
                return changedPixels(pixels, base, width).also { assertFalse("missing $key", it.isEmpty) }
            }
            panel.place(0f)
            draw(pixels)
            assertEquals("resting card keeps its backdrop", 0, Color.alpha(pixels[0]))
            for (percent in (10..30) + listOf(35, 40, 50, 80, 50, 30, 20, 15, 10)) {
                panel.place(percent / 100f)
                draw(pixels)
                assertEquals("opaque at $percent%", 255, Color.alpha(pixels[0]))
                val phase = ink("session-phase")
                val digits = ink("session-clock")
                val caption = ink("session-caption")
                val rail = ink("session-rail")
                assertTrue("phase $phase, title $caption, clock $digits, rail $rail at $percent%",
                    phase.bottom < caption.top && caption.bottom < digits.top && digits.bottom < rail.top)
                for ((key, part) in listOf("session-phase" to phase, "session-caption" to caption, "session-clock" to digits)) {
                    assertLineTravel(player, panel, key, part, host.dp(4).toFloat())
                }
                assertTrue("title lost full ink at $percent%", (caption.top until caption.bottom).any { y ->
                    (caption.left until caption.right).any { x -> pixels[y * width + x] == host.ink }
                })
                assertTrue("rail narrowed at $percent%", rail.width() >= host.dp(235))
                val more = ink(TimerAction.Options)
                val card = Rect()
                shape.collapsed = 1f - panel.opening
                val outline = Outline()
                shape.getOutline(panel, outline)
                assertTrue(outline.getRect(card))
                assertTrue("More $more in $card at $percent%", card.bottom - more.bottom >= host.dp(14))
            }
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(1f)
        }
    }

    private fun changedPixels(pixels: IntArray, base: IntArray, width: Int, area: Rect? = null): Rect {
        val rect = Rect()
        for (i in pixels.indices) if (base[i] != pixels[i]) {
            val x = i % width
            val y = i / width
            if (area == null || area.contains(x, y)) rect.union(x, y, x + 1, y + 1)
        }
        return rect
    }

    private fun assertLineTravel(player: TimerHandle, panel: TimerPanel, key: String, ink: Rect, tolerance: Float) {
        val line = player.findViewWithTag<TextView>(key)
        val compact = Rect(0, 0, line.width, line.height)
        player.offsetDescendantRectToMyCoords(line, compact)
        val half = line.layout.getLineWidth(0) * .5f
        val start = if (line.layoutDirection == View.LAYOUT_DIRECTION_RTL) compact.right - half else compact.left + half
        val end = panel.width * .5f
        assertEquals("$key at ${panel.opening}: $ink", start + (end - start) * panel.opening,
            ink.exactCenterX(), tolerance)
    }

    @Test @Config(qualifiers = "w360dp-h780dp-night-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun shortTaskTravelsFromStartToCenterEvenWithHiddenTime() = checkReadout(View.LAYOUT_DIRECTION_LTR)

    @Test @Config(qualifiers = "ldrtl-w360dp-h780dp-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun rtlReadoutMirrorsThePathAndKeepsDigitsInOrder() = checkReadout(View.LAYOUT_DIRECTION_RTL)

    private fun checkReadout(direction: Int) {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val task = JSONObject().put("id", "a").put("title", "DSA")
        state.getJSONArray("tasks").put(task)
        session.put("task", "a").put("title", "DSA").put("start", now - 1000).put("end", now + 3_599_000)
        val bitmap = Bitmap.createBitmap(360, 780, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val pixels = IntArray(360 * 780)
        val base = IntArray(pixels.size)
        fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
        try {
            for (hidden in listOf(false, true)) {
                host.focusPrefs.edit().putBoolean(hideFocusDigits, hidden).apply()
                val player = TimerHandle(host, {}, { _, _ -> })
                val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
                player.layoutDirection = direction
                panel.layoutDirection = direction
                player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
                player.measure(exact(360), View.MeasureSpec.makeMeasureSpec(780, View.MeasureSpec.AT_MOST))
                player.layout(0, 0, 360, player.measuredHeight)
                panel.addView(host.focusScreen(state, session, "DSA") {}.apply {
                    setPadding(0, host.dp(24), 0, host.dp(24))
                }, LinearLayout.LayoutParams(-1, 0, 1f))
                panel.measure(exact(360), exact(780))
                panel.layout(0, 0, 360, 780)
                val parts = mutableListOf("session-phase", "session-caption")
                if (hidden) {
                    assertNull(panel.findViewWithTag<View>("session-clock"))
                    assertNull(panel.findViewWithTag<View>("session-rail"))
                } else {
                    assertEquals(View.TEXT_DIRECTION_LTR, player.findViewWithTag<SessionClock>("session-clock").textDirection)
                    parts.addAll(listOf("session-clock", "session-rail"))
                }
                fun draw(output: IntArray) {
                    bitmap.eraseColor(Color.TRANSPARENT)
                    panel.draw(canvas)
                    bitmap.getPixels(output, 0, 360, 0, 0, 360, 780)
                }
                val path = mutableMapOf<Float, List<Rect>>()
                val toggle = panel.findViewWithTag<SymbolButton>(TimerAction.Toggle)
                val finish = panel.findViewWithTag<SymbolButton>(TimerAction.Finish)
                fun verb(button: SymbolButton): Rect {
                    button.caption.alpha = 0f
                    draw(base)
                    button.caption.alpha = 1f
                    return changedPixels(pixels, base, 360)
                }
                panel.place(1f)
                draw(pixels)
                assertEquals(host.paper, pixels[0])
                val verbs = listOf(toggle, finish).associateWith(::verb)
                val required = toggle.glyph.width + toggle.caption.width +
                    (toggle.caption.layoutParams as LinearLayout.LayoutParams).marginStart +
                    toggle.paddingLeft + toggle.paddingRight
                val samples = listOf(0f, .001f, .03f, .06f, .12f, .25f, .36f, .4f, .5f, .62f, .7f, .75f, .88f, .96f, .99f, 1f)
                for (p in samples + samples.dropLast(1).reversed()) {
                    panel.place(p)
                    draw(pixels)
                    if (host.dark && p > 0f && p < 1f)
                        assertTrue("phase tint at $p", Color.green(pixels[0]) > Color.red(pixels[0]))
                    for ((button, full) in verbs) {
                        if (p == 0f || p == 1f) continue
                        val ink = verb(button)
                        val name = "${button.caption.text} at $p: $ink vs $full"
                        if (p >= if (button === toggle) .62f else .75f) assertFalse(name, ink.isEmpty)
                        if (ink.isEmpty) continue
                        assertEquals(name, full.width().toFloat(), ink.width().toFloat(), 2f)
                        assertEquals(name, full.height().toFloat(), ink.height().toFloat(), 2f)
                    }
                    val frames = parts.map { part ->
                        val root = if (p == 0f) player else panel
                        val view = root.findViewWithTag<View>(part)
                        // At rest native sibling display lists can refresh too.
                        // Only measure this line's ink inside its own slot.
                        val slot = if (p == 0f || p == 1f) Rect(0, 0, view.width, view.height).also {
                            root.offsetDescendantRectToMyCoords(view, it)
                        } else null
                        view.alpha = 0f
                        draw(base)
                        view.alpha = 1f
                        changedPixels(pixels, base, 360, slot).also {
                            assertFalse("$part at $p", it.isEmpty)
                            if (part != "session-rail") assertLineTravel(player, panel, part, it, 3f)
                        }
                    }
                    val info = "hidden=$hidden at $p: $frames"
                    for ((a, b) in frames.zipWithNext()) {
                        assertTrue(info, a.bottom < b.top)
                    }
                    assertEquals(info, path.getOrPut(p) { frames }, frames)
                    if (p == 0f || p == 1f) continue
                    toggle.glyph.imageAlpha = 0
                    toggle.caption.alpha = 0f
                    draw(base)
                    toggle.glyph.imageAlpha = 255
                    toggle.caption.alpha = 1f
                    val contents = changedPixels(pixels, base, 360)
                    assertFalse(info, contents.isEmpty)
                    // The elapsed cap can share the button's scanline and color during lift.
                    val face = (0 until 360).filter { x ->
                        base[contents.centerY() * 360 + x] == host.accent &&
                            frames.none { it.contains(x, contents.centerY()) }
                    }
                    assertTrue(info, face.isNotEmpty())
                    if (face.size < required - 2) {
                        assertEquals("centered glyph: $info", (face.first() + face.last() + 1) * .5f,
                            contents.exactCenterX(), 2f)
                    }
                }
            }
        } finally {
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            controller.pause().stop().destroy()
        }
    }

    @Test @Config(qualifiers = "w360dp-h780dp-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun rewrappedTitleKeepsBothLinesInsideTheMovingCard() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val image = Bitmap.createBitmap(360, 780, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(image)
        val pixels = IntArray(360 * 780)
        val base = IntArray(pixels.size)
        fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
        try {
            // The short suffix wraps on the card. In fullscreen the second
            // line instead contains a wide phrase from the next paragraph.
            val title = "Review the draft now\nWrite the conclusion"
            val task = JSONObject().put("id", "a").put("title", title)
            session.put("task", "a").put("title", title).put("pause", now)
            state.getJSONArray("tasks").put(task)
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                val player = TimerHandle(host, {}, { _, _ -> }).apply { layoutDirection = direction }
                val panel = TimerPanel(host, player).apply {
                    layoutDirection = direction
                    setBackgroundColor(host.paper)
                }
                player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
                player.measure(exact(360), View.MeasureSpec.makeMeasureSpec(780, View.MeasureSpec.AT_MOST))
                player.layout(0, 0, 360, player.measuredHeight)
                panel.addView(host.focusScreen(state, session, title) {})
                panel.measure(exact(360), exact(780))
                panel.layout(0, 0, 360, 780)
                val compact = player.findViewWithTag<TextView>("session-caption")
                val expanded = panel.findViewWithTag<TextView>("session-caption")
                assertEquals(2, compact.lineCount)
                assertEquals(2, expanded.lineCount)
                assertTrue(compact.layout.getLineWidth(1) < expanded.layout.getLineWidth(1) * .4f)
                fun draw(output: IntArray) {
                    image.eraseColor(Color.TRANSPARENT)
                    panel.draw(canvas)
                    image.getPixels(output, 0, 360, 0, 0, 360, 780)
                }
                val path = mutableMapOf<Float, Rect>()
                val samples = listOf(0f, .001f, .03f, .12f, .20f, .25f, .35f, .5f, .99f, 1f)
                for (p in samples + samples.reversed()) {
                    panel.place(p)
                    draw(pixels)
                    compact.alpha = 0f
                    expanded.alpha = 0f
                    draw(base)
                    compact.alpha = 1f
                    expanded.alpha = 1f
                    val ink = changedPixels(pixels, base, 360)
                    val info = "direction=$direction p=$p: $ink"
                    assertTrue(info, ink.left >= 17 && ink.right <= 343 && ink.height() > compact.lineHeight)
                    if (p == .001f) {
                        val start = path.getValue(0f)
                        assertEquals(info, start.left.toFloat(), ink.left.toFloat(), 1f)
                        assertEquals(info, start.right.toFloat(), ink.right.toFloat(), 1f)
                    }
                    assertEquals(info, path.getOrPut(p) { ink }, ink)
                }
                // A text update can invalidate the layout between gesture frames.
                panel.place(.5f)
                expanded.text = ""
                draw(pixels)
                expanded.text = title
                expanded.textSize += 1f
                assertNull(expanded.layout)
                draw(pixels)
            }
        } finally {
            controller.pause().stop().destroy()
        }
    }

    @Test @Config(qualifiers = "w329dp-h658dp-420dpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun inboxCountdownKeepsItsTimingRowAndTrackThroughCollapse() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val width = 864
        val height = 1728
        val title = "Plan summer trip"
        val task = JSONObject().put("id", "trip").put("day", "").put("title", title)
        state.getJSONArray("tasks").put(task)
        session.put("title", title).put("task", "trip").put("keepOpen", true)
        val player = TimerHandle(host, {}, { _, _ -> })
        val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
        val root = host.findViewById<ViewGroup>(android.R.id.content)
        root.addView(player, FrameLayout.LayoutParams(width, -2))
        root.addView(panel, FrameLayout.LayoutParams(width, height))
        val main = shadowOf(Looper.getMainLooper())
        fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
        fun update(preparing: Boolean) {
            val start = System.currentTimeMillis() + if (preparing) 4000 else -100
            session.put("preparing", preparing).put("start", start).put("end", start + 25 * 60000)
            player.removeAllViews()
            panel.removeAllViews()
            player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
            player.measure(exact(width), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
            player.layout(0, 0, width, player.measuredHeight)
            panel.addView(host.focusScreen(state, session, title) {}.apply {
                setPadding(0, host.dp(24), 0, host.dp(48))
            }, LinearLayout.LayoutParams(-1, 0, 1f))
            panel.measure(exact(width), exact(height))
            panel.layout(0, 0, width, height)
        }
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val pixels = IntArray(width * height)
        val base = IntArray(pixels.size)
        fun draw(output: IntArray) {
            bitmap.eraseColor(Color.TRANSPARENT)
            panel.draw(canvas)
            bitmap.getPixels(output, 0, width, 0, 0, width, height)
        }
        fun frame(opening: Float) {
            val phase = player.findViewWithTag<TextView>("session-phase")
            val clock = player.findViewWithTag<SessionClock>("session-clock")
            val rail = player.findViewWithTag<TimerRail>("session-rail")
            val row = phase.parent as ViewGroup
            fun bounds(root: ViewGroup, view: View) = Rect(0, 0, view.width, view.height).also {
                root.offsetDescendantRectToMyCoords(view, it)
                it.offset(view.translationX.toInt(), view.translationY.toInt())
            }
            val phaseSlot = bounds(player, phase)
            val clockSlot = bounds(player, clock)
            val start = bounds(player, rail)
            val end = bounds(panel, panel.findViewWithTag("session-rail"))
            val slots = "opening=$opening compact '${phase.text}' $phaseSlot '${clock.text}' $clockSlot rail $start"
            for (label in listOf(phase, clock)) {
                assertEquals(slots, 1, label.lineCount)
                assertTrue("$slots row height=${row.height}",
                    label.y >= 0 && label.y + label.height <= row.height)
            }
            assertTrue(slots, phaseSlot.bottom < clockSlot.top)
            assertTrue(slots, clockSlot.bottom < start.top && rail.alpha == 1f)
            panel.place(opening)
            // Keep the live alpha, clipping and composition of all three parts.
            // Hiding and restoring adjacent TextViews between probes can include
            // a sibling's redraw in the measured ink. Instead give each part
            // one independent color channel in the same pair of native draws.
            val phases = listOf(phase, panel.findViewWithTag<TextView>("session-phase"))
            val clocks = listOf(clock, panel.findViewWithTag<SessionClock>("session-clock"))
            val rails = listOf(rail, panel.findViewWithTag<TimerRail>("session-rail"))
            val colors = (phases + clocks).associateWith { it.textColors }
            val tints = rails.associateWith { it.tint }
            try {
                colors.keys.forEach { it.setTextColor(Color.BLACK) }
                rails.forEach { it.tint = Color.BLACK }
                draw(base)
                phases.forEach { it.setTextColor(Color.RED) }
                clocks.forEach { it.setTextColor(Color.GREEN) }
                rails.forEach { it.tint = Color.BLUE }
                draw(pixels)
            } finally {
                colors.forEach { (view, color) -> view.setTextColor(color) }
                tints.forEach { (view, color) -> view.tint = color }
            }
            val label = Rect()
            val reading = Rect()
            val track = Rect()
            for (i in pixels.indices) {
                if (pixels[i] == base[i]) continue
                // A change in glyph coverage can affect all three channels at
                // an antialiased edge. Attribute only the dominant color gain.
                val r = Color.red(pixels[i]) - Color.red(base[i])
                val g = Color.green(pixels[i]) - Color.green(base[i])
                val b = Color.blue(pixels[i]) - Color.blue(base[i])
                val part = when {
                    r > maxOf(0, g, b) -> label
                    g > maxOf(0, r, b) -> reading
                    b > maxOf(0, r, g) -> track
                    else -> continue
                }
                val x = i % width
                val y = i / width
                part.union(x, y, x + 1, y + 1)
            }
            val ink = "$slots; painted '${phase.text}' $label '${clock.text}' $reading rail $track"
            assertTrue(ink, label.height() >= host.dp(8))
            assertTrue(ink, reading.height() >= host.dp(9))
            assertTrue(ink, track.width() >= host.dp(230))
            // At this width the controls sit below the rail throughout the drag.
            // Allow one pixel per edge for the moving round rect's fractional bounds.
            fun edge(from: Int, to: Int, actual: Int) {
                assertEquals("$ink; expanded rail $end",
                    from + opening * (to - from), actual.toFloat(), 1f)
            }
            edge(start.left, end.left, track.left)
            edge(start.top, end.top, track.top)
            edge(start.right, end.right, track.right)
            edge(start.bottom, end.bottom, track.bottom)
            assertFalse("phase and digits overlap: $ink", Rect.intersects(label, reading))
            assertTrue("vertical gap: $ink", label.bottom + host.dp(4) <= reading.top)
            assertLineTravel(player, panel, "session-phase", label, host.dp(4).toFloat())
            assertLineTravel(player, panel, "session-clock", reading, host.dp(4).toFloat())
            assertTrue("text hits progress: $ink", maxOf(label.bottom, reading.bottom) < track.top)
        }
        try {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            ShadowChoreographer.setPaused(true)
            update(true)
            val initialHeight = player.height
            assertEquals(0f, player.findViewWithTag<SessionClock>("session-clock").progress, 0f)
            frame(0f)
            frame(1f)
            frame(.8f)
            update(false)
            assertEquals(initialHeight, player.height)
            assertEquals(Design.focusing, player.findViewWithTag<TextView>("session-phase").text.toString())
            for (opening in listOf(.8f, .52f, .35f, .24f, .12f, .03f, 0f, .18f, 0f)) {
                frame(opening)
                main.idleFor(Duration.ofMillis(32))
            }
            frame(0f)
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            controller.pause().stop().destroy()
        }
    }

    @Test @Config(qualifiers = "ldrtl-w320dp-h780dp-night-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun pausedPreparationNamesTheUpcomingIntervalEvenWithTimeHidden() {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val start = now + 4000
        session.put("preparing", true).put("pause", now).put("start", start)
        fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
        try {
            for (resting in listOf(false, true)) for (hidden in listOf(false, true)) {
                val minutes = if (resting) 5 else 25
                val expected = if (resting) "Paused before break" else "Paused before focus"
                session.put("resting", resting).put("end", start + minutes * 60000)
                host.focusPrefs.edit().putBoolean(hideFocusDigits, hidden).apply()
                val clock = SessionClock(host, state, session, compact = true)
                val card = host.compactPlayer(session, clock, {}, host.timerMenu(null, session),
                    finishLabel = "End session", finish = {})
                val expanded = host.focusScreen(state, session, if (resting) Design.breakTitle else "Review") {}
                for (view in listOf<ViewGroup>(card, expanded)) {
                    view.layoutDirection = View.LAYOUT_DIRECTION_RTL
                    view.measure(exact(320), if (view === expanded) exact(780)
                        else View.MeasureSpec.makeMeasureSpec(780, View.MeasureSpec.AT_MOST))
                    view.layout(0, 0, 320, view.measuredHeight)
                    val phase = view.findViewWithTag<TextView>("session-phase")
                    assertEquals(expected, phase.text.toString())
                    assertTrue(phase.layout.height <= phase.height)
                    val digits = view.findViewWithTag<SessionClock>("session-clock")
                    if (hidden) {
                        assertTrue(digits == null || digits.text.isEmpty() && digits.contentDescription.isNullOrEmpty())
                        assertNull(view.findViewWithTag<View>("session-rail"))
                        assertNull(view.findViewWithTag<View>("session-detail"))
                    } else {
                        assertEquals("00:04", digits.text.toString())
                        assertEquals(0f, digits.progress, 0f)
                        if (view === card) assertTrue(phase.bottom <= digits.top || digits.right <= phase.left)
                    }
                }
                assertTrue(card.findViewWithTag<View>("session-caption").contentDescription.startsWith("$expected · "))
            }
        } finally {
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test @Config(qualifiers = "w412dp-h914dp-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun progressClearsPauseWhileTheActionsMoveBelowIt() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val title = "Write project brief"
        val task = JSONObject().put("id", "a").put("title", title)
        state.getJSONArray("tasks").put(task)
        session.put("task", "a").put("title", title).put("rest", 5).put("keepOpen", true)
        fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
        try {
            for ((width, height) in listOf(412 to 914, 360 to 720, 320 to 640)) {
                val duration = 45 * 60_000
                val elapsed = if (width == 360) duration / 2 else 16_000
                session.put("start", now - elapsed).put("end", now + duration - elapsed)
                if (width == 360) session.put("pause", now) else session.remove("pause")
                val player = TimerHandle(host, {}, { _, _ -> })
                val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
                player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
                player.measure(exact(width), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
                player.layout(0, 0, width, player.measuredHeight)
                panel.addView(host.focusScreen(state, session, title) {}.apply { setPadding(0, 24, 0, 48) },
                    LinearLayout.LayoutParams(-1, 0, 1f))
                panel.measure(exact(width), exact(height))
                panel.layout(0, 0, width, height)
                val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bitmap)
                val rails = listOf(player, panel).map { it.findViewWithTag<TimerRail>("session-rail") }
                val pixels = IntArray(width * height)
                val base = IntArray(pixels.size)
                fun draw(output: IntArray) {
                    bitmap.eraseColor(Color.TRANSPARENT)
                    panel.draw(canvas)
                    bitmap.getPixels(output, 0, width, 0, 0, width, height)
                }
                for (percent in (1..35) + listOf(24, 16, 11, 8, 3, 11)) {
                    panel.place(percent / 100f)
                    draw(pixels)
                    rails.forEach { it.alpha = 0f }
                    draw(base)
                    rails.forEach { it.alpha = 1f }
                    val rail = changedPixels(pixels, base, width)
                    assertFalse("missing rail at $percent%", rail.isEmpty)
                    if (width == 360) {
                        val middle = rail.centerY() * width + rail.centerX()
                        assertEquals("elapsed at $percent%", host.signal(session), pixels[middle - 3])
                        assertNotEquals("remaining at $percent%", host.signal(session), pixels[middle + 3])
                    }
                    rail.inset(-6, -6)
                    for (y in rail.top until rail.bottom) for (x in rail.left until rail.right) {
                        if (base[y * width + x] == host.accent || base[y * width + x] == host.ink)
                            fail("$width dp at $percent%: action at ($x, $y) within 6dp of the rail")
                    }
                }
            }
        } finally {
            controller.pause().stop().destroy()
        }
    }

    @Test @Config(qualifiers = "w320dp-h710dp-night-xhdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun twoLineDetailClearsResumeThroughoutLiftAndReversal() {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        try {
            val title = "Lunch with Sam"
            val task = JSONObject().put("id", "a").put("title", title)
            state.getJSONArray("tasks").put(task)
            session.put("task", "a").put("title", title).put("keepOpen", true)
                .put("start", now).put("end", now + 25 * 60_000).put("pause", now)
            val player = TimerHandle(host, {}, { _, _ -> })
            val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
            val width = host.dp(320)
            fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
            player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
            player.measure(exact(width), View.MeasureSpec.makeMeasureSpec(host.dp(710), View.MeasureSpec.AT_MOST))
            player.layout(0, 0, width, player.measuredHeight)
            val screen = host.focusScreen(state, session, title) {}
            screen.setPadding(0, host.dp(32), 0, host.dp(24))
            panel.addView(screen, LinearLayout.LayoutParams(-1, 0, 1f))
            val detail = screen.findViewWithTag<TextView>("session-detail")
            for (height in listOf(host.dp(710), host.dp(540))) {
                panel.measure(exact(width), exact(height))
                panel.layout(0, 0, width, height)
                if (height == host.dp(540)) {
                    screen.scrollTo(0, height)
                    assertTrue(screen.scrollY > 0)
                }
                assertEquals("25 min focus\nTask stays open", detail.text.toString())
                assertEquals(2, detail.lineCount)
                val image = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(image)
                val pixels = IntArray(width * height)
                val base = IntArray(pixels.size)
                fun draw(out: IntArray) {
                    panel.draw(canvas)
                    image.getPixels(out, 0, width, 0, 0, width, height)
                }
                val path = mutableMapOf<Int, Pair<Rect, Int>>()
                val samples = listOf(50, 60) + (65..100)
                for (percent in samples + samples.reversed()) {
                    panel.place(percent / 100f)
                    draw(pixels)
                    detail.alpha = 0f
                    draw(base)
                    detail.alpha = 1f
                    val ink = changedPixels(pixels, base, width)
                    val top = base.indexOf(host.accent) / width
                    val info = "height=$height scroll=${screen.scrollY} at $percent% detail=$ink Resume=$top"
                    var contrast = 0
                    if (!ink.isEmpty) {
                        assertTrue(info, ink.bottom + host.dp(8) <= top)
                        assertTrue(info, ink.height() > detail.lineHeight)
                        for (y in ink.top until ink.bottom) for (x in ink.left until ink.right) {
                            val i = y * width + x
                            contrast = maxOf(contrast, Color.red(pixels[i]) - Color.red(base[i]))
                        }
                    }
                    assertEquals(info, path.getOrPut(percent) { ink to contrast }, ink to contrast)
                }
                val full = path.getValue(100).second
                assertTrue(path.getValue(96).second > full * .5f)
                assertTrue(path.getValue(99).second > full * .9f)
                assertTrue(path.values.any { it.second in 1 until full / 2 })
            }
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(original)
        }
    }

    private fun checkTaskActions(fontScale: Float) {
        RuntimeEnvironment.setFontScale(fontScale)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val task = JSONObject().put("id", "a").put("title", "Review")
        state.getJSONArray("tasks").put(task)
        session.put("task", "a")
        fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
        val bitmap = Bitmap.createBitmap(320, 640, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val pixels = IntArray(bitmap.width * bitmap.height)
        val base = IntArray(pixels.size)
        try {
            for (paused in listOf(false, true)) {
                if (paused) session.put("pause", now)
                val player = TimerHandle(host, {}, { _, _ -> })
                val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
                player.addView(host.currentTask(task, session, SessionClock(host, state, session), {}, {}, {}))
                player.measure(exact(320), View.MeasureSpec.makeMeasureSpec(640, View.MeasureSpec.AT_MOST))
                player.layout(0, 0, 320, player.measuredHeight)
                panel.addView(host.focusScreen(state, session, "Review") {})
                panel.measure(exact(320), exact(640))
                panel.layout(0, 0, 320, 640)
                fun frame(p: Float, output: IntArray) {
                    panel.place(p)
                    bitmap.eraseColor(Color.TRANSPARENT)
                    panel.draw(canvas)
                    bitmap.getPixels(output, 0, 320, 0, 0, 320, 640)
                }
                val controls = panel.findViewWithTag<View>(TimerAction.Toggle).parent as LinearLayout
                if (fontScale > 1f) assertEquals(LinearLayout.VERTICAL, controls.orientation)
                for (action in listOf(TimerAction.Toggle, TimerAction.Finish)) {
                    fun icon(button: View) = if (button is ImageView) button else (button as ViewGroup).getChildAt(0) as ImageView
                    val compact = icon(player.findViewWithTag(action))
                    val button = panel.findViewWithTag<LinearLayout>(action)
                    val expanded = icon(button)
                    assertEquals(View.VISIBLE, compact.visibility)
                    assertEquals(View.VISIBLE, expanded.visibility)
                    assertEquals(Design.mobileIcon, expanded.width)
                    assertEquals(1, (button.getChildAt(1) as TextView).lineCount)
                    assertTrue(button.height >= Design.mobileTarget)
                    // Isolate the actual ink, including any occlusion by another moving button.
                    fun ink(p: Float): Int {
                        frame(p, pixels)
                        compact.imageAlpha = 0
                        expanded.imageAlpha = 0
                        frame(p, base)
                        compact.imageAlpha = 255
                        expanded.imageAlpha = 255
                        if (action == TimerAction.Toggle) {
                            val glyph = changedPixels(pixels, base, 320)
                            assertEquals("primary face at $p", Design.focusSignal(host.dark),
                                base[glyph.centerY() * 320 + glyph.centerX()])
                            assertTrue("canvas glyph at $p", pixels.indices.any {
                                pixels[it] != base[it] && pixels[it] == host.paper
                            })
                        }
                        return pixels.indices.sumOf { kotlin.math.abs(Color.green(pixels[it]) - Color.green(base[it])) }
                    }
                    val reference = ink(0f)
                    assertTrue("$action compact glyph", reference > 2_000)
                    for (p in listOf(.05f, .25f, .52f, .72f, 1f, .85f, .52f, .35f, .7f, .1f)) {
                        val actual = ink(p)
                        assertEquals("$action paused=$paused at $p", reference.toDouble(), actual.toDouble(), reference * .12)
                    }
                }
            }
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(1f)
        }
    }

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun measuredPartsSurviveLiftAndBackAtTheSamePixels() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        try {
            val player = TimerHandle(host, {}, { _, _ -> })
            val panel = TimerPanel(host, player).apply { setBackgroundColor(host.paper) }
            val slide = Slide(panel, vertical = true, anchor = { player.top }, shade = panel::place)
            val width = 390
            val height = 774
            fun exact(n: Int) = View.MeasureSpec.makeMeasureSpec(n, View.MeasureSpec.EXACTLY)
            fun layout() {
                player.addView(host.timer(state, session, SessionClock(host, state, session), false, {}, {}))
                player.measure(exact(width), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
                player.layout(0, height - 76 - player.measuredHeight, width, height - 76)
                panel.addView(host.focusScreen(state, session, "Review") {})
                panel.measure(exact(width), exact(height))
                panel.layout(0, 0, width, height)
            }
            fun frame(opening: Float): Bitmap {
                slide.drag(1f - opening, false)
                return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { panel.draw(Canvas(it)) }
            }
            fun checkPainted(key: Any, p: Float) {
                val views = listOfNotNull(player.findViewWithTag<View>(key), panel.findViewWithTag<View>(key))
                val original = frame(p)
                views.forEach { it.alpha = 0f }
                val without = frame(p)
                views.forEach { it.alpha = 1f }
                assertFalse("$key absent at $p", original.sameAs(without))
            }
            fun rail(parent: ViewGroup): Rect {
                val view = parent.findViewWithTag<TimerRail>("session-rail")
                return Rect(0, 0, view.width, view.height).also { parent.offsetDescendantRectToMyCoords(view, it) }
            }
            layout()
            for (p in listOf(.01f, .12f, .35f, .5f, .85f, .99f)) {
                checkPainted("session-phase", p)
                checkPainted("session-rail", p)
            }
            checkPainted("session-grip", .12f)
            checkPainted(TimerAction.Options, .12f)
            checkPainted("session-header", .8f)
            val halfway = frame(.5f)
            frame(.9f)
            assertTrue(halfway.sameAs(frame(.5f)))
            player.removeAllViews()
            panel.removeAllViews()
            session.put("pause", now)
            layout()
            val a = rail(player)
            val b = rail(panel)
            for (p in listOf(.04f, .35f, .7f, .96f)) {
                val bitmap = frame(p)
                val y = (a.exactCenterY() + p * (b.exactCenterY() - a.exactCenterY())).toInt()
                val x = a.left + p * (b.left - a.left)
                val w = a.width() + p * (b.width() - a.width())
                val fill = bitmap.getPixel((x + w * .25f).toInt(), y)
                val track = bitmap.getPixel((x + w * .94f).toInt(), y)
                val paper = bitmap.getPixel((x - 5).toInt(), y)
                assertEquals("elapsed at $p", host.signal(session), fill)
                assertNotEquals("remaining at $p", paper, track)
                assertNotEquals(fill, track)
            }
        } finally {
            controller.pause().stop().destroy()
        }
    }

    @Test @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun pauseReversesFromDisplayedTintAndReplacementAndHiddenTimeClearImmediately() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val player = TimerHandle(host, {}, { _, _ -> })
        val main = shadowOf(Looper.getMainLooper())
        val root = host.findViewById<ViewGroup>(android.R.id.content)
        root.addView(player, FrameLayout.LayoutParams(-1, -2))
        fun update() {
            player.removeAllViews()
            player.addView(host.timer(state, session, SessionClock(host, state, session), false, {}, {}))
            player.measure(View.MeasureSpec.makeMeasureSpec(320, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(640, View.MeasureSpec.AT_MOST))
            player.layout(0, 0, 320, player.measuredHeight)
        }
        fun phase() = player.findViewWithTag<TextView>("session-phase")
        fun frames(count: Int) = repeat(count) { main.idleFor(Duration.ofMillis(16)) }
        fun fill(): Int {
            val toggle = player.findViewWithTag<LinearLayout>(TimerAction.Toggle)
            val icon = toggle.getChildAt(0)
            val caption = toggle.getChildAt(1) as TextView
            val paused = !session.isNull("pause")
            assertEquals(if (paused) Design.resumeTimer else Design.pauseTimer, caption.text.toString())
            assertEquals(session.phase(), phase().text.toString())
            val clock = player.findViewWithTag<SessionClock>("session-clock")
            assertTrue("live phase touches clock", phase().y + phase().height + host.dp(8) <= clock.y)
            assertEquals(1f, icon.alpha, 0f)
            assertEquals(1f, caption.alpha, 0f)
            assertEquals(icon.translationX, caption.translationX, .001f)
            assertTrue(caption.x >= icon.x + icon.width)
            val button = Bitmap.createBitmap(toggle.width, toggle.height, Bitmap.Config.ARGB_8888)
            toggle.draw(Canvas(button))
            // A filled triangle covers the center; the gap between pause bars does not.
            assertEquals(if (paused) host.paper else host.accent,
                button.getPixel((icon.x + icon.width * .5f).toInt(), toggle.height / 2))
            val bar = player.findViewWithTag<TimerRail>("session-rail")
            val bounds = Rect(0, 0, bar.width, bar.height)
            player.offsetDescendantRectToMyCoords(bar, bounds)
            val bitmap = Bitmap.createBitmap(player.width, player.height, Bitmap.Config.ARGB_8888)
            player.draw(Canvas(bitmap))
            val painted = bitmap.getPixel(bounds.left + bar.width / 4, bounds.centerY())
            assertEquals(bar.tint, painted)
            assertEquals(painted, phase().currentTextColor)
            return painted
        }
        try {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            // Keep Robolectric from advancing all the way to the animator's end
            // while processing the first frame.
            ShadowChoreographer.setPaused(true)
            update()
            val running = fill()
            session.put("pause", now)
            update()
            assertEquals("first pause frame", running, fill())
            frames(6)
            val paused = host.signal(session)
            val intermediate = fill()
            assertNotEquals(running, intermediate)
            assertNotEquals(paused, intermediate)
            assertEquals(.5f, player.findViewWithTag<SessionClock>("session-clock").progress, 0f)
            assertEquals("Resume", player.findViewWithTag<View>(TimerAction.Toggle).contentDescription)
            session.remove("pause")
            update()
            assertEquals("first reverse frame", intermediate, fill())
            val returning = phase().alpha
            assertTrue(returning > 0f && returning < 1f)
            frames(7)
            val reversing = fill()
            assertTrue(Color.red(reversing) in (Color.red(running) + 1) until Color.red(intermediate))
            assertTrue(phase().alpha > returning && phase().alpha < 1f)
            frames(14)
            assertEquals(running, fill())
            assertEquals(1f, phase().alpha, 0f)
            session.put("pause", now)
            update()
            repeat(18) { frames(1); fill() }
            assertEquals(paused, fill())
            session.remove("pause")
            update()
            repeat(18) { frames(1); fill() }
            assertEquals(running, fill())
            session.put("pause", now)
            update()
            frames(5)
            host.focusPrefs.edit().putBoolean(hideFocusDigits, true).apply()
            update()
            assertNull(player.findViewWithTag<TimerRail>("session-rail"))
            assertTrue(player.findViewWithTag<SessionClock>("session-clock").text.isEmpty())
            session.put("id", "new").remove("pause")
            update()
            assertEquals(1f, phase().alpha, 0f)
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            session.put("pause", now)
            update()
            assertEquals(paused, phase().currentTextColor)
            assertEquals(1f, phase().alpha, 0f)
        } finally {
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            controller.pause().stop().destroy()
        }
    }
}
