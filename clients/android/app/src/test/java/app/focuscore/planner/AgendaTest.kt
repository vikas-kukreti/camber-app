package app.focuscore.planner

import android.app.Notification
import android.app.NotificationManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Insets
import android.graphics.Rect
import android.graphics.drawable.AdaptiveIconDrawable
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.VectorDrawable
import android.os.Looper
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.EditText
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.TextView
import java.time.Duration
import java.time.LocalDate
import java.time.ZonedDateTime
import javax.imageio.ImageIO
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowAlertDialog
import org.robolectric.shadows.ShadowApplication
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowDialog
import org.robolectric.shadows.ShadowUiAutomation
import org.robolectric.shadows.ShadowViewRootImpl

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AgendaTest {
    @Test
    @Config(qualifiers = "notnight")
    fun lightModeLauncherKeepsForestGreenBackground() = checkLauncher()

    @Test
    @Config(qualifiers = "night")
    fun darkModeLauncherKeepsForestGreenBackground() = checkLauncher()

    @Test
    fun upNextUsesPaleGreenInLightModeAndForestGreenInDarkMode() {
        assertEquals(0xffF1F8F3.toInt(), Design.featuredField(false))
        assertEquals(0xff03180C.toInt(), Design.featuredField(true))
    }

    private fun checkLauncher() {
        val app = RuntimeEnvironment.getApplication()
        val icon = app.getDrawable(app.applicationInfo.icon) as AdaptiveIconDrawable
        assertTrue(icon.monochrome is VectorDrawable)
        val background = (icon.background as BitmapDrawable).bitmap
        val foreground = (icon.foreground as BitmapDrawable).bitmap
        assertEquals(background.width, foreground.width)
        assertEquals(foreground.width, foreground.height)
        val field = app.resources.openRawResource(R.drawable.launcher_background).use { ImageIO.read(it) }
        val primary = app.getColor(R.color.primary)
        assertEquals(0xff03180C.toInt(), primary)
        for (y in 0 until field.height) for (x in 0 until field.width)
            assertEquals(primary, field.getRGB(x, y))
        // Robolectric's legacy Bitmap shadow doesn't preserve hasAlpha.
        val art = app.resources.openRawResource(R.drawable.launcher_mark).use { ImageIO.read(it) }
        val center = art.width / 2.0
        val radius = art.width * 33.0 / 108
        assertTrue(art.colorModel.hasAlpha())
        assertTrue(art.getRGB(art.width / 4, art.height / 2) ushr 24 > 200)
        val bounds = android.graphics.Rect()
        for (y in 0 until art.height) for (x in 0 until art.width) {
            val alpha = art.getRGB(x, y) ushr 24
            if (alpha >= 128) bounds.union(x, y, x + 1, y + 1)
            if (alpha > 0) {
                val dx = x + .5 - center
                val dy = y + .5 - center
                assertTrue("Icon outside adaptive safe zone at $x,$y", dx * dx + dy * dy <= radius * radius)
            }
        }
        assertEquals(art.width, bounds.left + bounds.right)
        assertEquals(art.height, bounds.top + bounds.bottom)
    }

    @Test
    fun headingsActionsAndFieldsShareRegularTypeAndKeepTouchTargets() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val action = activity.button("Save") {}
        val field = activity.field("Name")
        for (view in listOf(activity.label("Today", Design.pageTitle), activity.label("Completed", Design.sectionTitle), action, field)) {
            assertEquals(activity.regular, view.typeface)
            assertEquals(0f, view.letterSpacing, .001f)
        }
        assertTrue(action.minHeight >= activity.dp(Design.mobileTarget))
        assertTrue(field.minimumHeight >= activity.dp(Design.mobileTarget))
        controller.pause().stop().destroy()
    }

    @Test
    fun contrastPreferenceDisablesPlanBlur() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val key = "high_text_contrast_enabled"
        val resolver = host.contentResolver
        val saved = android.provider.Settings.Secure.getString(resolver, key)
        try {
            android.provider.Settings.Secure.putInt(resolver, key, 1)
            assertFalse(host.allowPlanFrost())
            android.provider.Settings.Secure.putInt(resolver, key, 0)
            assertTrue(host.allowPlanFrost())
        } finally {
            android.provider.Settings.Secure.putString(resolver, key, saved)
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w390dp-h780dp-night-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun planFeathersScrollingRowsAndClearsEveryGapThroughTheBottomEdge() {
        // Keep the native graphics sandbox independent of the plan engine.
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        val dock = PlanDock(host) {}
        val pager = TabPager(host, dock, { _, _ -> false }, { host.column() }) {}
        val player = TimerHandle(host, {}) { _, _ -> }
        val header = host.row().apply { minimumHeight = 64 }
        val capture = host.row().apply { minimumHeight = 64 }
        val page = PlanFrame(host, pager, header, host.row().apply { visibility = View.GONE }, capture, player, dock)
        val rows = host.column().apply { repeat(20) { addView(View(host), -1, 60) } }
        val scroll = CalendarScroll(host).apply { addView(rows) }
        pager.show(PlanTab.Day, scroll, animate = false)

        // Start with a known backdrop color to isolate any paint above the GPU blur.
        val pixels = android.graphics.Bitmap.createBitmap(390, 780, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(pixels)
        val sample = 0xff607080.toInt()
        pixels.eraseColor(sample)
        page.drawControlBackdrop(canvas)
        assertEquals(0xff485460.toInt(), pixels.getPixel(0, 0)) // 25% black
        for (keyboard in listOf(0, 260, 0)) {
            page.dispatchApplyWindowInsets(WindowInsets.Builder()
                .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, keyboard)).build())
            page.applyInsets(0, 40, 0, maxOf(24, keyboard))
            page.measure(View.MeasureSpec.makeMeasureSpec(pixels.width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(pixels.height, View.MeasureSpec.EXACTLY))
            page.layout(0, 0, pixels.width, pixels.height)
            assertEquals(104, header.bottom)
            assertEquals(page.height - keyboard, page.backdropBottom)
            assertEquals(page.height, scroll.height)
            assertEquals(header.bottom, rows.getChildAt(0).top)
            scroll.scrollTo(0, 0)
            pixels.eraseColor(sample)
            page.drawBarOverlays(canvas, blurred = true)
            assertEquals(sample, pixels.getPixel(0, header.bottom))
            scroll.scrollTo(0, rows.height)
            assertEquals(page.footerTop - Design.mobileGutter, rows.getChildAt(19).bottom - scroll.scrollY)
            for (blurred in listOf(true, false, true)) {
                pixels.eraseColor(sample)
                page.drawBarOverlays(canvas, blurred)
                for (x in listOf(0, page.width / 2, page.width - 1)) {
                    fun solid(range: IntRange, color: Int) {
                        for (y in range) assertEquals("Bar at $x,$y", color, pixels.getPixel(x, y))
                    }
                    fun feather(towardsCanvas: IntProgression, initial: Int) {
                        val levels = towardsCanvas.map { Color.blue(pixels.getPixel(x, it)) }
                        assertTrue(levels.first() >= initial - 5 && levels.last() <= 5)
                        assertTrue(levels[levels.size / 2] in initial / 3..2 * initial / 3)
                        for ((a, b) in levels.zipWithNext()) {
                            assertTrue("Abrupt fade at $x: $levels", a - b in 0..14)
                        }
                    }
                    val top = header.bottom
                    val bottom = page.footerTop
                    if (blurred) {
                        solid(0 until top - 8, 0xff303840.toInt()) // 50% black
                        feather(top - 8 until top, 64)
                        feather(top + 15 downTo top, 128)
                        solid(top + 16 until bottom - Design.mobileGutter, sample)
                        feather(bottom - Design.mobileGutter until bottom, 128)
                    } else {
                        solid(0 until top, host.paper)
                        solid(top until bottom, sample)
                    }
                    solid(bottom until page.height, host.paper)
                }
            }
        }
    }

    @Test
    @Config(qualifiers = "w375dp-h812dp-night-307dpi")
    fun dailyTasksAndCaptureShareColumnsAt720By1560() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        val root = host.window.decorView
        until { app.view != null && root.tree().any { it.contentDescription == Design.addTask } }
        val before = app.view!!
        try {
            val names = listOf("DSA", "System Design")
            val tasks = names.map { name ->
                JSONObject().put("id", name).put("title", name).put("day", LocalDate.now().toString())
                    .put("version", "1").put("minutes", 60).put("repeat", "daily").put("done", false)
            }
            val state = JSONObject(before.toString()).put("tasks", JSONArray(tasks))
                .put("session", JSONObject.NULL).put("breakPrompt", JSONObject.NULL)
            app.view = state
            app.listener!!.invoke(state)
            val frame = root.tree().filterIsInstance<PlanFrame>().single()
            fun rect(view: View) = android.graphics.Rect(0, 0, view.width, view.height).also {
                frame.offsetDescendantRectToMyCoords(view, it)
            }
            fun button(label: String) = rect(frame.tree().single { it.contentDescription == label })
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                frame.layoutDirection = direction
                frame.measure(View.MeasureSpec.makeMeasureSpec(720, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(1560, View.MeasureSpec.EXACTLY))
                frame.layout(0, 0, 720, 1560)
                val rtl = direction == View.LAYOUT_DIRECTION_RTL
                val plus = button(Design.addTask)
                val field = frame.tree().filterIsInstance<EditText>().single()
                val prompt = if (rtl) rect(field).right - field.paddingStart else rect(field).left + field.paddingStart
                val end = if (rtl) host.dp(50) else frame.width - host.dp(50)
                for (name in names) {
                    val row = frame.findViewWithTag<View>(name)
                    val label = row.tree().filterIsInstance<TextView>().single { it.text.toString() == name }
                    val title = rect(label)
                    val play = button("Start $name")
                    assertEquals(plus.centerX(), button("Complete $name").centerX())
                    assertEquals(prompt, if (rtl) title.right else title.left)
                    assertEquals(end.toFloat(), play.exactCenterX(), 1f)
                    assertTrue(play.width() >= host.dp(48) && play.height() >= host.dp(48))
                    // Ordinary and Up next bodies both keep the 2dp stroke outside the text.
                    val body = label.parent as View
                    assertTrue(body.requestFocusFromTouch())
                    assertNull(row.foreground)
                    val ring = body.foreground as InsetDrawable
                    ring.setBounds(0, 0, body.width, body.height)
                    val stroke = ring.drawable as GradientDrawable
                    assertEquals(host.dp(8).toFloat(), stroke.cornerRadius, 0f)
                    assertEquals(host.dp(4), label.left - stroke.bounds.left)
                    assertEquals(host.dp(4), stroke.bounds.right - label.right)
                    assertEquals(title, rect(label))
                }
                assertTrue(frame.tree().filterIsInstance<TextView>().any { it.text.toString() == "1 hr · Daily" })
            }
        } finally {
            app.view = before
            controller.pause().stop().destroy()
        }
    }

    @Test
    fun captureBarKeepsTouchTargetsAndParsesScheduleWithoutOpeningEditor() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val root = activity.window.decorView
        fun action(name: String) = root.tree().firstOrNull { it.contentDescription == name }
        until { action(Design.addTask) != null }
        fun checkBar(vararg buttons: View) {
            val bar = buttons.last().parent.parent.parent as ViewGroup
            val page = bar.parent as ViewGroup
            page.dispatchApplyWindowInsets(WindowInsets.Builder()
                .setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 40, 0, 0))
                .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, 24)).build())
            assertEquals(40, page.paddingTop)
            assertEquals(24, page.paddingBottom)
            assertEquals(activity.paper, (page.background as android.graphics.drawable.ColorDrawable).color)
            page.measure(View.MeasureSpec.makeMeasureSpec(390, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(780, View.MeasureSpec.EXACTLY))
            page.layout(0, 0, 390, 780)
            val scroll = page.tree().filterIsInstance<CalendarScroll>().first()
            assertEquals(0, scroll.top)
            assertEquals(page.height, scroll.height)
            assertEquals(page.height, (page as PlanFrame).backdropBottom)
            assertTrue(scroll.getChildAt(0).paddingTop > page.paddingTop)
            assertTrue(scroll.getChildAt(0).paddingBottom >= page.height - bar.top)
            assertTrue(page.getChildAt(0).background == null && bar.background == null)
            for (button in buttons) {
                val plate = (button.parent as View).background as GradientDrawable
                assertEquals((activity.card and 0xffffff) or (153 shl 24), plate.color!!.defaultColor)
                assertEquals(activity.dp(24).toFloat(), plate.cornerRadius, 0f)
            }
            for (width in listOf(320, 412, 680)) {
                bar.measure(View.MeasureSpec.makeMeasureSpec(activity.dp(width), View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(activity.dp(720), View.MeasureSpec.AT_MOST))
                bar.layout(0, 0, bar.measuredWidth, bar.measuredHeight)
                for (button in buttons) {
                    assertTrue(button.isClickable && button.isFocusable)
                    assertTrue(button.height >= activity.dp(Design.mobileTarget))
                    assertEquals(buttons.first().height, button.height)
                    assertTrue(button.width >= activity.dp(Design.mobileTarget))
                }
                val field = bar.tree().filterIsInstance<EditText>().single()
                val entry = field.parent as View
                val shortcuts = buttons.first().parent as View
                val plus = buttons.last()
                assertTrue(field.width > activity.dp(90))
                assertEquals(activity.dp(28), plus.left + plus.width / 2)
                assertEquals(activity.dp(56), field.left + field.paddingStart)
                assertEquals(activity.dp(Design.controlGap), shortcuts.left - entry.right)
                assertEquals(entry.height, shortcuts.height)
            }
        }
        checkBar(action(Design.pomodoro)!!, action(Design.addTask)!!)
        val choose = root.tree().single { it.contentDescription == Design.focusDuration }
        assertTrue(choose.width >= activity.dp(Design.mobileTarget))
        val input = root.tree().filterIsInstance<EditText>().single()
        input.setText("Practice tomorrow at 6pm 45m")
        assertTrue(action("Save task")!!.isShown && !choose.isShown)
        assertTrue(root.tree().any { it.contentDescription?.startsWith("Edit schedule: Tomorrow") == true })
        assertEquals(null, activity.currentPage)
        input.setText("")
        root.menu(Design.inbox)
        checkBar(action(Design.pomodoro)!!, choose, action(Design.addToInbox)!!)
        assertTrue(choose.isShown && action(Design.pomodoro)!!.isShown)
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun dockKeepsDraftsSeparateAndYieldsToTheKeyboard() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        until { root.tree().any { it.contentDescription == Design.addTask } }
        val dock = root.tree().filterIsInstance<PlanDock>().single()
        val page = dock.parent as PlanFrame
        val input = root.tree().filterIsInstance<EditText>().single()
        fun tab(name: String) = dock.tree().single { it.contentDescription?.toString()?.startsWith("Open $name") == true }
        for (name in listOf("Today", "Inbox", "Upcoming", "Progress")) {
            val item = tab(name)
            assertTrue(item.isShown && item.isFocusable && item.isClickable)
            assertTrue(item.width >= 48 && item.height >= 48)
        }
        for (destination in PlanTab.entries) {
            dock.transition(destination, destination, 1f)
            val item = dock.getChildAt(destination.ordinal) as ViewGroup
            val icon = item.getChildAt(0)
            val label = item.getChildAt(1) as TextView
            assertTrue(label.isShown && label.x >= icon.x + icon.width)
            assertEquals(icon.y + icon.height / 2f, label.y + label.height / 2f, 1f)
            assertTrue(label.width - label.paddingStart >= label.paint.measureText(label.text.toString()))
            assertTrue(label.right <= item.width)
            for (i in 0 until dock.childCount) assertTrue(dock.getChildAt(i).width >= 48)
        }
        dock.transition(PlanTab.Day, PlanTab.Day, 1f)
        val upcoming = dock.getChildAt(PlanTab.Upcoming.ordinal) as ViewGroup
        val idleWidth = upcoming.width
        dock.transition(PlanTab.Day, PlanTab.Upcoming, .5f)
        assertEquals(idleWidth, upcoming.width)
        assertTrue(dock.tree().filterIsInstance<TextView>().none { it.isShown })
        dock.transition(PlanTab.Day, PlanTab.Upcoming, .85f)
        assertTrue(upcoming.getChildAt(1).isShown)
        assertFalse(upcoming.clipToPadding || dock.clipChildren)
        dock.transition(PlanTab.Day, PlanTab.Day, 1f)
        input.setText("Only today")
        input.requestFocusFromTouch()
        fun keyboard(height: Int) {
            page.dispatchApplyWindowInsets(WindowInsets.Builder()
                .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, 24))
                .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, height))
                .setVisible(WindowInsets.Type.ime(), height > 0).build())
            assertEquals(maxOf(24, height), page.paddingBottom)
            assertEquals(page.height - height, page.backdropBottom)
        }
        keyboard(230)
        assertFalse(dock.isShown)
        keyboard(0)
        assertTrue(dock.isShown)
        tab("Inbox").performClick()
        assertTrue(tab("Inbox").isSelected && input.text.isEmpty())
        input.setText("Keep in Inbox")
        tab("Today").performClick()
        assertTrue(tab("Today").isSelected)
        assertEquals("Only today", input.text.toString())
        tab("Inbox").performClick()
        assertEquals("Keep in Inbox", input.text.toString())
        tab("Upcoming").performClick()
        assertTrue(host.currentPage == null && tab("Upcoming").isSelected)
        assertTrue(input.isShown && input.text.isEmpty())
        assertEquals(Design.addToTomorrow, input.hint)
        input.setText("Shared tomorrow")
        // Capture stays mounted through the glide. Check visibility and
        // draft ownership at the settled endpoints in both directions.
        tab("Progress").selectTab()
        assertTrue(host.currentPage == null && tab("Progress").isSelected)
        assertFalse(input.isShown)
        assertTrue(root.tree().filterIsInstance<TextView>().any { it.isShown && it.text == "This week" })
        tab("Upcoming").selectTab()
        assertTrue(input.isShown)
        assertEquals("Shared tomorrow", input.text.toString())
        val tomorrow = LocalDate.now().plusDays(1)
        assertTrue(root.tree().none { it.contentDescription == "Plan tomorrow" })
        root.expandMonth()
        root.tree().filterIsInstance<WeekStrip>().single().page(true)
        assertEquals(Design.addToTomorrow, input.hint)
        assertEquals("Shared tomorrow", input.text.toString())
        tab("Upcoming").selectTab()
        assertEquals("Shared tomorrow", input.text.toString())
        assertEquals(Design.addToTomorrow, input.hint)
        root.expandMonth()
        root.tree().single { it.contentDescription == tomorrow.format(java.time.format.DateTimeFormatter.ofPattern("EEEE, MMMM d, uuuu")) }.performClick()
        assertFalse(root.tree().filterIsInstance<WeekStrip>().single().expanded)
        assertEquals("Shared tomorrow", input.text.toString())
        input.setText("")
        val dated = addOn(LocalDate.now().plusDays(1))
        assertTrue(root.tree().any { it.contentDescription == dated })
        assertEquals(dated, input.hint)
        assertTrue(tab("Upcoming").isSelected)
        tab("Upcoming").selectTab()
        assertEquals(Design.addToTomorrow, input.hint)
        assertFalse(root.tree().filterIsInstance<WeekStrip>().single().expanded)
        tab("Today").performClick()
        assertEquals("Only today", input.text.toString())
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w375dp-h817dp-night-307dpi")
    fun activeTimerSeparatesTodayFromOverdueAndKeepsSwitchAvailable() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        until { host.app.view != null && root.tree().any { it.contentDescription == Design.addTask } }
        val original = host.app.view!!
        val today = LocalDate.now()
        fun task(name: String, day: LocalDate) = JSONObject().put("id", name).put("title", name)
            .put("day", day.toString()).put("minutes", 30).put("version", "1").put("done", false).put("repeat", "none")
        val active = task("Read", today)
        val overdue = task("System Design", today.minusDays(1))
        val anytime = task("Walk", today)
        val scheduled = task("Call", today).put("minute", 720)
        val now = System.currentTimeMillis()
        val session = JSONObject().put("id", "paused").put("task", "Read").put("title", "Read")
            .put("resting", false).put("start", now - 1000).put("end", now + 1499000).put("pause", now)
        fun render(vararg others: JSONObject): List<TextView> {
            val state = JSONObject(original.toString()).put("tasks", JSONArray(listOf(active) + others))
                .put("session", session).put("breakPrompt", JSONObject.NULL)
            host.app.view = state
            host.app.listener!!.invoke(state)
            return root.tree().filterIsInstance<CalendarScroll>().single().tree().filterIsInstance<TextView>()
                .filter { it.isAccessibilityHeading }.toList()
        }
        try {
            for (current in listOf(anytime, scheduled)) {
                val headings = render(overdue, current)
                assertEquals(listOf("Overdue · 1", "Today"), headings.map { it.text.toString() })
                val heading = headings.last()
                assertFalse(heading.isClickable)
                // Legacy Robolectric Paint does not implement setFakeBoldText.
                assertEquals(host.ink, heading.currentTextColor)
                assertEquals(host.sp(Design.sectionTitle), heading.textSize.toInt())
                assertEquals(host.dp(18), (heading.layoutParams as ViewGroup.MarginLayoutParams).topMargin)
                val list = heading.parent as ViewGroup
                val index = list.indexOfChild(heading)
                assertTrue(list.getChildAt(index - 1).tree().any { it.tag == "System Design" })
                val group = list.getChildAt(index + 1)
                assertTrue(group.tree().any { it.tag == current.getString("id") })
                val switch = group.tree().filterIsInstance<ImageButton>().single { it.contentDescription.startsWith("Switch focus") }
                assertTrue(switch.isEnabled && switch.isClickable && !switch.isLongClickable)
                assertEquals(Design.taskPlayInk(host.dark), switch.imageTintList!!.defaultColor)
            }
            assertEquals(listOf("Overdue · 1", "Schedule", "Anytime"),
                render(overdue, scheduled, anytime).map { it.text.toString() })
            assertEquals(listOf("Overdue · 1"), render(overdue).map { it.text.toString() })
            assertTrue(render(anytime).isEmpty())
        } finally {
            host.app.view = original
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(qualifiers = "w375dp-h817dp-night-307dpi")
    fun upcomingExplainsMatchingPreviewsOnceAndRestoresIndividualLabelsInMixedGroups() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        until { host.app.view != null && root.tree().any { it.contentDescription == "Open Upcoming" } }
        val original = host.app.view!!
        val today = LocalDate.now()
        fun task(name: String, day: LocalDate, repeat: String) = JSONObject().put("id", name).put("title", name)
            .put("day", day.toString()).put("minutes", 25).put("version", "1").put("done", false).put("repeat", repeat)
        val walk = task("Walk", today, "daily")
        val read = task("Read", today, "daily")
        fun render(vararg tasks: JSONObject) {
            val state = JSONObject(original.toString()).put("tasks", JSONArray(tasks.toList()))
                .put("session", JSONObject.NULL).put("breakPrompt", JSONObject.NULL)
            host.app.view = state
            host.app.listener!!.invoke(state)
        }
        fun preview(): ViewGroup {
            val row = root.findViewWithTag<ViewGroup>("Walk")
            val info = row.createAccessibilityNodeInfo()
            assertEquals(android.widget.Button::class.java.name, info.className)
            assertEquals("View next open task: Walk, 25 min · Daily preview", info.contentDescription)
            assertTrue(info.isEnabled && info.isClickable && info.isFocusable)
            assertEquals(listOf(row), row.tree().filter { it.isClickable || it.isFocusable }.toList())
            assertTrue(row.tree().drop(1).none { it.contentDescription != null || it.isImportantForAccessibility })
            assertEquals(2, row.tree().filterIsInstance<ImageView>().count { it.drawable != null })
            return row
        }
        fun labels() = root.tree().filterIsInstance<TextView>().map { it.text.toString() }.toList()
        fun checkOpened() {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(400))
            assertTrue(root.tree().any { it.isShown && it.contentDescription == "Complete Walk" })
            assertTrue(root.tree().any { it.isShown && it.contentDescription == "Start Walk" })
            val actual = root.findViewWithTag<ViewGroup>("Walk")
            val body = actual.getChildAt(1)
            assertEquals(!actual.isInTouchMode, body.isFocused)
            assertEquals(actual.isInTouchMode, actual.foreground is InsetDrawable)
            assertEquals(!actual.isInTouchMode, body.foreground is InsetDrawable)
        }
        try {
            render(walk, read)
            root.menu("Upcoming")
            assertEquals(1, labels().count { it == "Daily previews" })
            assertTrue(Design.viewTask !in labels())
            assertTrue(preview().tree().filterIsInstance<TextView>().any { it.text == "25 min" })
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                val row = preview()
                row.layoutDirection = direction
                row.measure(View.MeasureSpec.makeMeasureSpec(720 - 2 * host.dp(Design.mobileGutter), View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
                row.layout(0, 0, row.measuredWidth, row.measuredHeight)
                assertEquals(direction == View.LAYOUT_DIRECTION_RTL, row.getChildAt(0).left > row.getChildAt(2).left)
                assertTrue(row.height >= host.taskRowHeight(true))
                val x = if (direction == View.LAYOUT_DIRECTION_LTR) .5f else row.width - .5f
                val now = android.os.SystemClock.uptimeMillis()
                for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                    val event = MotionEvent.obtain(now, now, action, x, row.height / 2f, 0)
                    assertTrue(row.dispatchTouchEvent(event))
                    event.recycle()
                }
                checkOpened()
                root.menu("Upcoming")
            }
            render(walk, read, task("Call", today.plusDays(1), "none"))
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(400))
            assertFalse("Daily previews" in labels())
            val mixed = preview()
            assertTrue(mixed.tree().filterIsInstance<TextView>().any { it.text == "25 min · Daily preview" })
            assertTrue(mixed.requestFocusFromTouch())
            assertEquals(listOf(mixed), mixed.getFocusables(View.FOCUS_FORWARD))
            host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
            host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
            checkOpened()
        } finally {
            host.app.view = original
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(qualifiers = "w375dp-h817dp-night-307dpi")
    fun previewRevealsTheMatchingOpenTaskBelowTheFoldAndBackRestoresUpcoming() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        until { host.app.view != null && root.tree().any { it.contentDescription == "Open Upcoming" } }
        val original = host.app.view!!
        val previousDate = host.app.selectedDate
        val today = LocalDate.now()
        val due = today.plusDays(1)
        val previewDate = due.plusDays(1)
        fun task(id: String, title: String, day: LocalDate = due, repeat: String = "daily") =
            JSONObject().put("id", id).put("title", title).put("day", day.toString()).put("minutes", 25)
                .put("version", "1").put("done", false).put("repeat", repeat)
        val tasks = JSONArray().put(task("a", "Breakfast"))
        for (i in 1..18) tasks.put(task("between-$i", "Meeting $i", repeat = "none"))
        tasks.put(task("z", "Walk")).put(task("past", "Read", today.minusDays(1)))
        val frame = root.tree().filterIsInstance<PlanFrame>().single()
        fun scroll() = frame.tree().filterIsInstance<CalendarScroll>().single()
        fun row(id: String) = scroll().findViewWithTag<ViewGroup>(id)
        fun bounds(view: View) = Rect().also {
            view.getDrawingRect(it)
            frame.offsetDescendantRectToMyCoords(view, it)
        }
        fun settle() = main.idleFor(Duration.ofMillis(450))
        try {
            val state = JSONObject(original.toString()).put("tasks", tasks)
                .put("session", JSONObject.NULL).put("breakPrompt", JSONObject.NULL)
            host.app.view = state
            host.app.listener!!(state)
            host.select(previewDate)
            settle()
            for (id in listOf("a", "z", "past")) {
                ShadowUiAutomation.setAnimationScaleCompat(if (id == "z") 0f else 1f)
                val preview = row(id)
                assertTrue(preview.contentDescription.startsWith("View next open task:"))
                assertTrue(preview.requestFocusFromTouch())
                scroll().scrollTo(0, host.dp(48))
                val sourceY = scroll().scrollY
                assertTrue(sourceY > 0)
                host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
                host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
                settle()
                val actual = row(id)
                assertNull(actual.foreground)
                assertTrue(actual.getChildAt(0) is CompletionButton)
                assertEquals(actual.getChildAt(1), root.findFocus())
                assertTrue(actual.getChildAt(1).foreground is InsetDrawable)
                val rect = bounds(actual)
                assertTrue(rect.top >= scroll().getChildAt(0).paddingTop && rect.bottom <= frame.footerTop)
                if (id == "past") {
                    assertNull(scroll().strip)
                    assertTrue(actual.tree().any { it.contentDescription == "Move to today: Read" })
                } else {
                    assertEquals(due, host.app.selectedDate)
                    assertNull(row(if (id == "a") "z" else "a").foreground)
                    if (id == "a") assertTrue(bounds(row("z")).top > frame.footerTop)
                    else assertTrue(scroll().scrollY > 0)
                }
                main.idleFor(Duration.ofMillis(2600))
                assertNull(actual.foreground)
                assertEquals(actual.getChildAt(1), root.findFocus())
                @Suppress("DEPRECATION")
                host.onBackPressed()
                settle()
                assertEquals(previewDate, host.app.selectedDate)
                assertEquals(sourceY, scroll().scrollY)
                assertEquals(preview.contentDescription, row(id).contentDescription)
            }
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            host.app.selectedDate = previousDate
            host.app.view = original
            controller.pause().stop().destroy()
        }
    }

    @Test
    fun upcomingGroupsTimedWorkAndKeepsRepeatPreviewsWhenThePlayerOwnsATask() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val tomorrow = LocalDate.now().plusDays(1)
        var opened: Pair<LocalDate, String?>? = null
        val schedule = UpcomingList(host) { day, id -> opened = day to id }
        fun task(id: String, day: LocalDate, minute: Int? = null, estimate: Int = 0, repeat: String = "none") =
            JSONObject().put("id", id).put("title", id).put("version", "1").put("done", false)
                .put("day", day.toString()).put("minute", minute ?: JSONObject.NULL)
                .put("minutes", estimate).put("repeat", repeat)
        val later = task("Book tickets", tomorrow.plusDays(14))
        schedule.bind(listOf(later))
        val list = schedule.body
        assertEquals(null, list.findViewWithTag<View>("tomorrow"))
        val tasks = listOf(later, task("Unscheduled", tomorrow), task("Studio", tomorrow, 720, 45),
            task("Warm up", tomorrow, 540, 15, "daily"), task("Done", tomorrow).put("done", true))
        schedule.bind(tasks)
        val heading = list.findViewWithTag<View>("tomorrow")
        heading.performClick()
        assertEquals(tomorrow to null, opened)
        assertTrue(heading.isAccessibilityHeading)
        assertTrue(heading.contentDescription.endsWith("3 tasks, 1 hr planned"))
        val tags = list.tree().mapNotNull { it.tag as? Pair<*, *> }.toList()
        assertEquals(listOf("Warm up", "Studio", "Unscheduled"), tags.filter { it.first == tomorrow }.map { it.second })
        assertEquals(7, tags.count { it.second == "Warm up" })
        assertEquals(tomorrow.plusDays(14) to "Book tickets", tags.last())
        checkTaskSurface(host, list.findViewWithTag(tomorrow to "Warm up"), first = true, last = false)
        checkTaskSurface(host, list.findViewWithTag(tomorrow to "Studio"), first = false, last = false)
        checkTaskSurface(host, list.findViewWithTag(tomorrow to "Unscheduled"), first = false, last = true)
        checkTaskSurface(host, list.findViewWithTag(tomorrow.plusDays(1) to "Warm up"), first = true, last = true)
        assertTrue(list.findViewWithTag<View>(tomorrow to "Warm up").stateDescription?.endsWith("Daily") == true)
        assertEquals("Weekly preview", task("Standup", tomorrow, repeat = "weekly").repeatLabel(true))
        schedule.bind(tasks, "Warm up")
        assertTrue(list.findViewWithTag<View>(tomorrow to "Warm up") == null)
        val preview = tomorrow.plusDays(1) to "Warm up"
        val laterPreview = list.findViewWithTag<View>(preview)
        assertTrue(laterPreview.stateDescription?.endsWith("Daily preview") == true)
        assertTrue(laterPreview.tree().filterIsInstance<ImageView>().single().drawable != null)
        assertTrue(laterPreview.tree().filterIsInstance<TextView>().any { it.text.endsWith("15 min · Daily") })
        laterPreview.performClick()
        assertEquals(preview, opened)
        schedule.bind(tasks + task("Meeting", tomorrow.plusDays(1)))
        assertTrue(list.findViewWithTag<View>(preview).tree().filterIsInstance<TextView>()
            .any { it.text.endsWith("15 min · Daily preview") })
        schedule.bind(tasks)
        assertTrue(list.findViewWithTag<View>(tomorrow to "Warm up") != null)
        schedule.bind(tasks, after = tomorrow)
        assertNull(list.findViewWithTag<View>("tomorrow"))
        assertNull(list.findViewWithTag<View>(tomorrow to "Studio"))
        assertTrue(list.findViewWithTag<View>(preview).stateDescription?.endsWith("Daily preview") == true)
        assertTrue(list.findViewWithTag<View>(tomorrow.plusDays(14) to "Book tickets") != null)
        schedule.bind(listOf(later), after = tomorrow.plusDays(14))
        assertEquals(0, list.childCount)
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun largeTypeScalesTheToolbarAndStacksScheduleControls() {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(1.8f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        try {
            until { root.tree().any { it.contentDescription == Design.addTask } }
            val heading = root.tree().filterIsInstance<TabHeadings>().single().tree().filterIsInstance<TextView>()
                .first { it.text == "Today" }
            assertTrue(heading.autoSizeMaxTextSize > host.dp(32))
            root.menu("Upcoming")
            root.tree().single { it.contentDescription == Design.addToTomorrow }.performClick()
            val page = host.currentPage!!
            val summary = page.tree().filterIsInstance<TextView>().single { it.text == "Tomorrow · No estimate" }
            summary.performClick()
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(350))
            val date = page.tree().single { it.contentDescription == "Date: Tomorrow" }
            val time = page.tree().single { it.contentDescription == "Time: Anytime" }
            assertTrue(date.isShown && time.isShown && date.width >= host.dp(240))
            assertTrue(date.bottom <= time.top && time.height >= host.dp(Design.mobileTarget))
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun previousWeekAndFilterSurviveRotationUntilShowWeek() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        fun root() = controller.get().window.decorView
        fun button(name: String) = root().tree().single { it.contentDescription == name }
        fun bars() = root().tree().filter { it.isShown && it.tag is LocalDate && it.isClickable }
        until { root().tree().any { it.contentDescription == "Open Progress" } }
        button("Open Progress").selectTab()
        for (name in listOf("Previous week", "Next week")) {
            val target = button(name)
            assertTrue("$name must retain a full target next to the date range",
                target.isShown && target.width >= 48 && target.height >= 48)
        }
        button("Previous week").performClick()
        val bar = bars().last()
        val target = bar.tag
        bar.performClick()
        controller.recreate()
        until { bars().any { it.isSelected } }
        assertEquals(target, bars().single { it.isSelected }.tag)
        assertTrue(button("Next week").isEnabled)
        root().tree().filterIsInstance<TextView>().single { it.text == Design.openDay && it.isShown }.selectTab()
        assertEquals(target, controller.get().app.selectedDate)
        assertTrue(button("Open Upcoming").isSelected)
        val draft = root().tree().filterIsInstance<EditText>().single()
        val title = "Review project costs"
        draft.setText(title)
        button("Save task").performClick()
        until { controller.get().currentPage != null }
        val form = checkNotNull(controller.get().currentPage)
        assertTrue(form.tree().filterIsInstance<TextView>().any { it.isShown && it.text.startsWith("This date is in the past") })
        assertTrue(form.tree().filterIsInstance<EditText>().any { it.text.toString() == title })
        assertTrue(controller.get().app.view!!.tasks().none { it.getString("title") == title })
        form.dismiss()
        until { controller.get().currentPage == null }
        controller.recreate()
        until { root().tree().any { it.isShown && it.contentDescription == "Open Upcoming" && it.isSelected } }
        controller.get().onKeyUp(KeyEvent.KEYCODE_ESCAPE, KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ESCAPE))
        until { bars().any { it.isSelected } }
        assertEquals(target, bars().single { it.isSelected }.tag)
        assertEquals(null, controller.get().app.selectedDate)
        root().tree().filterIsInstance<TextView>().single { it.text == Design.showWeek && it.isShown }.performClick()
        assertTrue(bars().none { it.isSelected })
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun dockCaptionsFollowReversalsWithoutCrossingAdjacentIcons() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val dock = host.window.decorView.tree().filterIsInstance<PlanDock>().single()
        until { dock.isLaidOut }
        for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
            dock.layoutDirection = direction
            dock.measure(View.MeasureSpec.makeMeasureSpec(284, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(58, View.MeasureSpec.EXACTLY))
            dock.layout(0, 0, 284, 58)
            for (from in PlanTab.entries) for (to in PlanTab.entries) {
                if (from == to) continue
                dock.transition(from, from, 1f)
                val tabs = PlanTab.entries.map { dock.getChildAt(it.ordinal) as ViewGroup }
                for (step in 0..100) {
                    val fraction = step / 100f
                    dock.transition(from, to, fraction)
                    val labels = tabs.map { it.getChildAt(1) }.filter { it.isShown }
                    assertTrue(labels.size <= 1)
                    if (step < 40 || step > 60) assertEquals(1, labels.size)
                    val bounds = tabs.flatMap { tab ->
                        (0..1).map { tab.getChildAt(it) }.filter { it.isShown }.map {
                            val left = tab.left + it.x
                            left to left + it.width
                        }
                    }.sortedBy { it.first }
                    assertTrue("$direction: $from → $to at $fraction: $bounds",
                        bounds.first().first >= 0 && bounds.last().second <= dock.width &&
                            bounds.zipWithNext().all { (a, b) -> a.second <= b.first + .01f })
                    val positions = tabs.map { it.getChildAt(0).x }
                    dock.transition(to, from, 1f - fraction)
                    tabs.forEachIndexed { i, tab -> assertEquals(positions[i], tab.getChildAt(0).x, .01f) }
                }
            }
        }
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun horizontalPanesShareOneDockAndBackReturnsToToday() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val root = activity.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        until { root.tree().any { it.contentDescription == Design.addTask } }
        val pager = root.tree().filterIsInstance<TabPager>().single()
        val dock = root.tree().filterIsInstance<PlanDock>().single()
        val input = root.tree().filterIsInstance<EditText>().single()
        input.setText("Keep this draft")
        val today = pager.getChildAt(0)
        val titles = root.tree().filterIsInstance<TabHeadings>().single()
        val search = root.tree().single { it.contentDescription == Design.searchTasks }
        val fixed = IntArray(2).also { search.getLocationOnScreen(it) }
        fun check(tab: PlanTab) {
            main.idleFor(Duration.ofMillis(450))
            assertTrue("Selected $tab", dock.getChildAt(tab.ordinal).isSelected)
            assertEquals(1, pager.childCount)
            assertEquals(0f, pager.getChildAt(0).translationX, .01f)
            assertTrue(root.tree().none { it.contentDescription == "Back" })
            assertTrue(root.tree().filterIsInstance<PlanDock>().single() === dock)
            assertEquals(1, titles.childCount)
            assertTrue(root.tree().single { it.contentDescription == Design.searchTasks } === search)
            assertTrue(activity.currentPage == null)
        }
        fun swipe(distance: Int, dy: Int = 0, cancel: Boolean = false) {
            val start = android.os.SystemClock.uptimeMillis()
            for (index in 0..6) {
                val action = when (index) {
                    0 -> MotionEvent.ACTION_DOWN
                    6 -> if (cancel) MotionEvent.ACTION_CANCEL else MotionEvent.ACTION_UP
                    else -> MotionEvent.ACTION_MOVE
                }
                val x = (if (distance > 0) .2f else .8f) * pager.width + distance * index / 6f
                val y = pager.height * .45f + dy * index / 6f
                val event = MotionEvent.obtain(start, start + index * 50L, action, x, y, 0)
                pager.dispatchTouchEvent(event)
                event.recycle()
                if (index == 4 && cancel) {
                    main.idleFor(Duration.ofMillis(32))
                    assertTrue(pager.getChildAt(0).translationX < 0)
                    val preview = pager.getChildAt(1)
                    assertEquals(pager.width, preview.width)
                    assertEquals(pager.height, preview.height)
                    assertEquals(pager.getChildAt(0).x + pager.width, preview.x, .01f)
                    assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS, preview.importantForAccessibility)
                    assertEquals(0f, dock.translationX, .01f)
                    assertEquals(0f, (dock.parent as View).translationX, .01f)
                    assertEquals(2, titles.childCount)
                    assertTrue(titles.getChildAt(0).alpha in .01f.. .99f)
                    assertTrue(fixed.contentEquals(IntArray(2).also { search.getLocationOnScreen(it) }))
                }
            }
        }
        ShadowUiAutomation.setAnimationScaleCompat(1f)
        check(PlanTab.Day)
        swipe(166)
        check(PlanTab.Day)
        swipe(-40)
        check(PlanTab.Day)
        swipe(-175, 215)
        check(PlanTab.Day)
        swipe(-240, cancel = true)
        check(PlanTab.Day)
        swipe(-240)
        check(PlanTab.Inbox)
        assertTrue(input.text.isEmpty())
        input.setText("Inbox draft")
        swipe(-220)
        check(PlanTab.Upcoming)
        swipe(-220)
        check(PlanTab.Progress)
        swipe(-200)
        check(PlanTab.Progress)
        swipe(245)
        check(PlanTab.Upcoming)
        dock.getChildAt(3).performClick()
        assertTrue(pager.getChildAt(0).translationX > 0)
        check(PlanTab.Progress)
        // Interrupt a return animation at an exact offset, independent of frame timing.
        pager.dragTo(PlanTab.Upcoming, .42f)
        pager.cancelDrag()
        val progressPage = pager.getChildAt(0)
        val interruptedX = progressPage.translationX
        assertEquals(pager.width * .42f, interruptedX, .01f)
        dock.getChildAt(2).performClick()
        assertEquals(interruptedX, progressPage.translationX, .01f)
        dock.getChildAt(3).performClick()
        assertEquals(interruptedX, progressPage.translationX, .01f)
        check(PlanTab.Progress)
        for (fraction in listOf(.38f, .48f, .50f, .52f, .75f, .48f, .38f)) {
            pager.dragTo(PlanTab.Day, fraction)
            assertEquals(2, titles.childCount)
            val outgoing = titles.getChildAt(0).alpha
            val incoming = titles.getChildAt(1).alpha
            assertTrue(outgoing == 0f || incoming == 0f)
            assertEquals(fraction < .5f, outgoing > 0f)
            assertEquals(fraction > .5f, incoming > 0f)
        }
        assertTrue(pager.getChildAt(0).translationX > 0)
        pager.cancelDrag()
        check(PlanTab.Progress)
        @Suppress("DEPRECATION")
        activity.onBackPressed()
        assertTrue(pager.getChildAt(0).translationX < 0)
        check(PlanTab.Day)
        assertTrue(today === pager.getChildAt(0))
        assertEquals("Keep this draft", input.text.toString())
        ShadowUiAutomation.setAnimationScaleCompat(0f)
        swipe(-240)
        check(PlanTab.Inbox)
        assertEquals("Inbox draft", input.text.toString())
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun inboxFocusKeepsItsSourceAndExposesSeparateActionsAtLargeType() {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        fun action(label: String) = root.tree().firstOrNull { it.isShown && it.contentDescription?.toString() == label }
        fun requireAction(label: String) = action(label) ?: throw AssertionError(
            "Missing '$label'; visible actions: ${root.tree().filter { it.isShown }.mapNotNull { it.contentDescription }.toList()}")
        fun View.requireLabel(expected: String): TextView {
            // TextView can expose styled CharSequences. Check the displayed characters
            // within the relevant header or task, independently of the buffer type.
            val labels = tree().filterIsInstance<TextView>().filter { it.isShown }.toList()
            return labels.singleOrNull { it.text.toString() == expected } ?: throw AssertionError(
                "Expected one '$expected' in ${javaClass.simpleName}; visible labels: ${labels.map { it.text.toString() }}")
        }
        var fixture: JSONObject? = null
        try {
            until { host.app.view != null && action(Design.addTask) != null }
            // The native store outlives this activity. Another test may already
            // have one Inbox item before our asynchronous save even starts.
            val before = host.app.view!!.tasks()
            val ids = before.mapTo(mutableSetOf()) { it.getString("id") }
            val countText = "${before.count { it.getString("day").isEmpty() && !it.getBoolean("done") } + 1} open"
            val inboxTab = "Open Inbox, $countText"
            var saved: JSONObject? = null
            host.app.sendResult(command("save").put("task", JSONObject().put("title", "Inbox sketch")
                .put("day", "").put("minutes", 45).put("repeat", "none")),
                failure = { throw AssertionError("Saving Inbox sketch failed: $it") }) { saved = it }
            until { saved != null }
            val added = checkNotNull(saved).tasks().filter { it.getString("id") !in ids }
            val created = added.singleOrNull() ?: throw AssertionError(
                "Expected one new task after saving Inbox sketch; previous IDs=$ids, added=$added")
            fixture = created
            assertEquals("Inbox sketch", created.getString("title"))
            assertEquals("", created.getString("day"))
            val id = created.getString("id")
            fun task() = host.app.view!!.tasks().singleOrNull { it.getString("id") == id }
                ?: throw AssertionError("Inbox sketch disappeared or was duplicated (id=$id)")
            requireAction(inboxTab).performClick()
            // Allow the outgoing Today heading to detach on the frame after the glide.
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(Design.tabMs.toLong() + 100))
            val toolbar = root.tree().filterIsInstance<TabHeadings>().single()
            assertEquals("Only the selected Inbox toolbar should remain", 1, toolbar.childCount)
            val heading = toolbar.requireLabel(Design.inbox)
            val count = toolbar.requireLabel(countText)
            val row = root.findViewWithTag<View>(id) ?: throw AssertionError("Missing Inbox task row $id")
            val body = row.requireLabel("Inbox sketch").parent as View
            val complete = requireAction("Complete Inbox sketch")
            val schedule = requireAction("Schedule Inbox sketch for Today")
            val play = requireAction("Start Inbox sketch")
            val frame = root.tree().filterIsInstance<PlanFrame>().single()
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                frame.layoutDirection = direction
                row.requestLayout()
                frame.measure(View.MeasureSpec.makeMeasureSpec(host.dp(320), View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(host.dp(640), View.MeasureSpec.EXACTLY))
                frame.layout(0, 0, frame.measuredWidth, frame.measuredHeight)
                val layout = if (direction == View.LAYOUT_DIRECTION_RTL) "RTL" else "LTR"
                assertEquals("$layout Inbox count baseline", heading.top + heading.baseline, count.top + count.baseline)
                assertTrue("$layout count ${count.width}px wide, bottom ${count.bottom} in ${toolbar.height}px toolbar",
                    count.width > 0 && count.bottom <= toolbar.height)
                assertTrue("$layout edit target width ${body.width}px", body.width >= host.dp(144))
                val targets = listOf(complete, body, schedule, play).map { target ->
                    val name = "$layout ${target.contentDescription ?: "Edit Inbox sketch"}"
                    assertTrue("$name must be focusable and clickable", target.isFocusable && target.isClickable)
                    assertTrue("$name is ${target.width}×${target.height}px",
                        target.width >= host.dp(48) && target.height >= host.dp(48))
                    android.graphics.Rect(0, 0, target.width, target.height).also {
                        frame.offsetDescendantRectToMyCoords(target, it)
                    }
                }
                for ((index, rect) in targets.withIndex()) {
                    assertTrue("$layout $rect outside ${frame.width}px frame", rect.left >= 0 && rect.right <= frame.width)
                    assertTrue("$layout overlapping targets: $targets",
                        targets.drop(index + 1).none { android.graphics.Rect.intersects(rect, it) })
                }
                assertEquals("$layout task action order: $targets", direction == View.LAYOUT_DIRECTION_RTL,
                    targets.first().left > targets.last().left)
                val axis = host.dp(Design.mobileGutter + 32)
                assertEquals("$layout play center", if (direction == View.LAYOUT_DIRECTION_RTL) axis else frame.width - axis,
                    targets.last().centerX())
            }
            play.performLongClick()
            val picker = host.currentPage!!
            assertTrue(picker.tree().any { it.contentDescription == "Focus on: Inbox sketch" })
            picker.dismiss()
            until { host.currentPage == null }
            assertTrue(host.app.view!!.isNull("session"))
            play.performClick()
            until { action(Design.backToPlan) != null }
            assertEquals(id, host.app.view!!.getJSONObject("session").getString("task"))
            assertEquals("", task().getString("day"))
            requireAction(Design.backToPlan).navigateBack()
            assertTrue("Collapsing focus should return to Inbox", requireAction(inboxTab).isSelected)
            assertTrue(action(Design.expandTimer) != null && action(Design.pomodoro) == null)
            // Exercise the sole-active-task empty state even with other fixtures
            // in the shared store. Limit just this render, leaving the store intact.
            val live = host.app.view!!
            try {
                val single = JSONObject(live.toString()).put("tasks", JSONArray().put(task()))
                host.app.view = single
                host.app.listener!!.invoke(single)
                assertTrue(requireAction("Open Inbox, 1 open").isSelected)
                assertTrue(root.tree().none { it.isShown && it is TextView && it.text.toString() == Design.emptyInbox })
            } finally {
                host.app.view = live
                host.app.listener!!.invoke(live)
            }
            requireAction("Timer options").performClick()
            requireAction(endKeepingTask).performClick()
            until { action("Start Inbox sketch") != null }
            assertEquals("", task().getString("day"))
            assertEquals(45, task().getInt("minutes"))
            assertTrue(action("Schedule Inbox sketch for Today") != null && action(Design.pomodoro) != null)
        } finally {
            try {
                fixture?.let { item ->
                    host.taskAction("delete", item, failure = { throw AssertionError("Removing Inbox sketch failed: $it") })
                    until { host.app.view!!.tasks().none { it.getString("id") == item.getString("id") } }
                }
            } finally {
                controller.pause().stop().destroy()
                RuntimeEnvironment.setFontScale(original)
            }
        }
    }

    private fun checkDurationTabs(page: PlannerPage) {
        val stack = page.parent as ViewGroup
        val controls = page.tree().toList()
        fun text(name: String) = controls.single { it is TextView && it.text.toString() == name }
        fun action(name: String) = controls.single { it.contentDescription == name }
        val expected = buildList<View> {
            add(text("Cancel"))
            add(controls.single { it.contentDescription?.toString()?.startsWith("Focus on: ") == true })
            add(text("Countdown"))
            add(text("Count up"))
            add(action("Subtract 5 minutes"))
            add(action("Focus minutes"))
            add(action("Add 5 minutes"))
            for (minutes in Design.focusPresets) add(text("$minutes min"))
            add(text("Skip breaks this session"))
            add(checkNotNull(page.fieldAction))
        }.filter { it.isShown && it.isEnabled }
        val finder = android.view.FocusFinder.getInstance()
        for (direction in listOf(View.FOCUS_FORWARD, View.FOCUS_BACKWARD)) {
            assertEquals(expected, stack.getFocusables(direction))
            val route = if (direction == View.FOCUS_FORWARD) expected else expected.reversed()
            for ((index, control) in route.withIndex()) {
                assertEquals("direction $direction from $control", route[(index + 1) % route.size],
                    finder.findNextFocus(stack, control, direction))
            }
        }
    }

    @Test
    @Config(qualifiers = "w320dp-h780dp-mdpi")
    fun enlargedFocusFormRevealsErrorsAndScrollsPastSkipBreaksWithTheKeyboard() {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        try {
            until { host.app.view != null && host.window.decorView.tree().any { it.isShown && it.contentDescription == Design.focusDuration } }
            val opener = host.window.decorView.tree().first { it.isShown && it.contentDescription == Design.focusDuration }
            assertTrue(opener.requestFocusFromTouch())
            opener.performClick()
            val page = checkNotNull(host.currentPage)
            val stack = page.parent as ViewGroup
            val plan = stack.getChildAt(0) as ViewGroup
            val input = page.tree().filterIsInstance<EditText>().single()
            val error = page.tree().filterIsInstance<TextView>().single { it.text.toString() == Design.durationRange }
            val skip = page.tree().filterIsInstance<android.widget.CheckBox>().single()
            val start = checkNotNull(page.fieldAction)
            val scroll = page.tree().filterIsInstance<PageScroll>().single()
            fun place(ime: Int) {
                page.dispatchApplyWindowInsets(WindowInsets.Builder()
                    .setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 38, 0, 0))
                    .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, 24))
                    .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, ime))
                    .setVisible(WindowInsets.Type.ime(), ime > 0).build())
                page.measure(View.MeasureSpec.makeMeasureSpec(320, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(780, View.MeasureSpec.EXACTLY))
                page.layout(0, 0, 320, 780)
            }
            fun bounds(view: View) = android.graphics.Rect().also {
                view.getDrawingRect(it)
                page.offsetDescendantRectToMyCoords(view, it)
            }
            fun checkSheetFocus() {
                // Robolectric's Activity.currentFocus is a separate shadow field.
                // Read the actual focus chain from the window down to the input.
                assertTrue(input.isFocused)
                assertEquals(input, host.window.decorView.findFocus())
                assertEquals(input, page.findFocus())
                assertEquals(ViewGroup.FOCUS_BLOCK_DESCENDANTS, plan.descendantFocusability)
                assertFalse(opener.requestFocus())
                assertFalse(opener.isImportantForAccessibility)
                assertTrue(input.isImportantForAccessibility)
                val sheet = page.tree().toSet()
                checkDurationTabs(page)
                val accessible = arrayListOf<View>()
                stack.addChildrenForAccessibility(accessible)
                assertTrue(accessible.isNotEmpty() && accessible.all { it in sheet })
            }
            place(0)
            assertTrue(input.requestFocusFromTouch())
            for (ime in listOf(300, 380, 0)) {
                input.setText("1441")
                place(ime)
                val visibleTop = bounds(scroll).top + scroll.paddingTop
                val visibleBottom = bounds(scroll).bottom - scroll.paddingBottom
                assertTrue("IME $ime: ${bounds(input)}, ${bounds(error)} outside $visibleTop..$visibleBottom",
                    bounds(input).top >= visibleTop && bounds(error).bottom <= visibleBottom)
                assertTrue(error.isShown && !start.isEnabled && input.createAccessibilityNodeInfo().isContentInvalid)
                checkSheetFocus()
                input.setText("1440")
                place(ime)
                assertTrue(start.isEnabled && !error.isShown && !input.createAccessibilityNodeInfo().isContentInvalid)
                checkSheetFocus()
                scroll.scrollTo(0, scroll.getChildAt(0).height)
                assertTrue("IME $ime: checkbox ${bounds(skip)} and action ${bounds(start)}",
                    skip.isShown && skip.height >= 48 && bounds(skip).top >= visibleTop &&
                        bounds(skip).bottom + 12 <= bounds(start).top && bounds(start).bottom <= 780 - ime)
                assertEquals("1440", input.text.toString())
            }
            page.endEditing()
            assertTrue(page.isFocused && !input.isFocused)
            assertFalse(page in stack.getFocusables(View.FOCUS_FORWARD))
            page.cancel()
            until { host.currentPage == null }
            assertTrue(opener.isImportantForAccessibility && opener.isFocused)
            assertEquals(opener, host.window.decorView.findFocus())
            assertTrue(opener in stack.getFocusables(View.FOCUS_FORWARD))
            assertFalse(page.isAttachedToWindow)
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(original)
        }
    }

    private fun durationTask() = JSONObject().put("id", "trip").put("title", "Plan summer trip").put("done", false)
        .put("day", LocalDate.now().toString()).put("minutes", 25).put("repeat", "none")

    private fun openDurationWithTask(host: Agenda): View {
        val root = host.window.decorView
        until { host.app.view != null && root.tree().any { it.isShown && it.contentDescription == Design.focusDuration } }
        val opener = root.tree().first { it.isShown && it.contentDescription == Design.focusDuration }
        assertTrue(opener.requestFocusFromTouch())
        val live = checkNotNull(host.app.view)
        try {
            host.app.view = JSONObject(live.toString()).put("tasks", JSONArray().put(durationTask())).put("rest", 5)
            opener.performClick()
        } finally {
            host.app.view = live
        }
        return opener
    }

    // The native graphics sandbox cannot load the plan engine already owned by
    // the regular test classloader. Keep DayApp's state, but skip its observer.
    @Implements(DayApp::class, isInAndroidSdk = false)
    class DurationGraphicsApp : ShadowApplication() {
        @Implementation fun onCreate() = Unit
    }

    @Test @Config(qualifiers = "w320dp-h780dp-notnight-xhdpi", shadows = [DurationGraphicsApp::class])
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun lightDurationFocusOutlinesClearLargeType() = checkDurationOutlines(false)

    @Test @Config(qualifiers = "w320dp-h780dp-night-xhdpi", shadows = [DurationGraphicsApp::class])
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun darkDurationFocusOutlinesClearLargeType() = checkDurationOutlines(true)

    private fun checkDurationOutlines(night: Boolean) {
        val scale = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val main = shadowOf(Looper.getMainLooper())
        try {
            assertEquals(night, host.dark)
            val metrics = host.resources.displayMetrics
            assertEquals(2f, metrics.density, .001f)
            assertEquals(2f, host.resources.configuration.fontScale, .001f)
            host.app.view = JSONObject().put("tasks", JSONArray().put(durationTask())).put("rest", 5)
            try {
                host.app.openingChanged?.invoke()
                host.quickDuration(android.os.Bundle().apply { putString("text", "1440") })
            } finally {
                host.app.view = null
            }
            val page = checkNotNull(host.currentPage)
            fun layoutSheet() {
                fun exact(dp: Int) = View.MeasureSpec.makeMeasureSpec(host.dp(dp), View.MeasureSpec.EXACTLY)
                page.measure(exact(320), exact(780))
                page.layout(0, 0, page.measuredWidth, page.measuredHeight)
            }
            main.idleFor(Duration.ofMillis(400))
            layoutSheet()
            assertEquals("1440", page.tree().filterIsInstance<EditText>().single().text.toString())
            val cancel = page.tree().single { it is TextView && it.text.toString() == "Cancel" }
            val start = checkNotNull(page.fieldAction)
            val skip = page.tree().filterIsInstance<android.widget.CheckBox>().single()
            for (view in listOf(cancel, start, skip)) {
                assertTrue(view.width >= host.dp(48) && view.height >= host.dp(48))
            }
            for (surface in listOf(host.card, host.secondary, host.paper)) {
                val a = Color.luminance(host.accent) + .05f
                val b = Color.luminance(surface) + .05f
                assertTrue(maxOf(a, b) / minOf(a, b) >= 3f)
            }
            fun View.render(foregroundOnly: Boolean = false): Bitmap {
                refreshDrawableState()
                jumpDrawablesToCurrentState()
                val image = Bitmap.createBitmap(metrics, width, height, Bitmap.Config.ARGB_8888)
                if (foregroundOnly) onDrawForeground(Canvas(image)) else {
                    image.eraseColor(host.card)
                    draw(Canvas(image))
                }
                return image
            }
            assertTrue(skip.requestFocusFromTouch())
            for (checked in listOf(false, true)) {
                if (skip.isChecked != checked) skip.performClick()
                val image = skip.render()
                val square = checkNotNull(skip.buttonDrawable).bounds
                assertEquals(square, checkNotNull(skip.foreground).bounds)
                assertEquals(host.accent, image.getPixel(square.left + host.dp(3), square.centerY()))
                assertEquals(checked, skip.createAccessibilityNodeInfo().isChecked)
            }
            for ((button, glyph) in listOf(cancel to host.muted, start to host.paper)) {
                // Find the actual ink before focus, including the last letter and play icon.
                val before = button.render()
                val ink = Rect()
                for (y in 0 until before.height) for (x in 0 until before.width) {
                    if (before.getPixel(x, y) == glyph) ink.union(x, y, x + 1, y + 1)
                }
                assertFalse(ink.isEmpty)
                assertTrue(button.requestFocusFromTouch())
                val ring = button.render(foregroundOnly = true)
                ink.inset(-host.dp(2), -host.dp(2))
                val inside = IntArray(ink.width() * ink.height())
                ring.getPixels(inside, 0, ink.width(), ink.left, ink.top, ink.width(), ink.height())
                assertTrue("Ring touches $ink", inside.all { Color.alpha(it) == 0 })
                val center = button.height / 2
                val inset = host.dp(if (button === start) 4 else 1)
                val color = if (button === start) host.paper else host.accent
                assertEquals(color, ring.getPixel(inset, center))
                assertEquals(color, ring.getPixel(button.width - 1 - inset, center))
            }
            val square = checkNotNull(skip.buttonDrawable).bounds
            assertEquals(0, Color.alpha(skip.render(foregroundOnly = true)
                .getPixel(square.left + host.dp(3), square.centerY())))
            val primary = start.render()
            for (x in host.dp(24) until primary.width - host.dp(24)) {
                for (y in listOf(host.dp(7), primary.height - 1 - host.dp(7))) {
                    assertEquals(host.paper, primary.getPixel(x, y))
                    assertEquals(host.accent, primary.getPixel(x, y - host.dp(2)))
                    assertEquals(host.accent, primary.getPixel(x, y + host.dp(2)))
                }
            }
            // Activate each mode without leaving its focus stop. Both faces
            // must clear the actual rounded stroke, including the tail of "up".
            for (name in listOf("Count up", "Countdown")) {
                val mode = page.tree().filterIsInstance<TextView>().single { it.text.toString() == name }
                assertTrue(mode.requestFocusFromTouch())
                for (selected in listOf(false, true)) {
                    if (selected) mode.performClick()
                    layoutSheet()
                    assertTrue(mode.isFocused && mode.isSelected == selected)
                    assertTrue(mode.width >= host.dp(48) && mode.height >= host.dp(48))
                    assertEquals(1, mode.lineCount)
                    assertEquals(mode.length(), mode.layout.getLineEnd(0))
                    assertEquals(0, mode.layout.getEllipsisCount(0))
                    assertEquals(if (selected) host.accent else host.muted, mode.currentTextColor)
                    val ring = mode.render(foregroundOnly = true)
                    assertEquals(host.ink, ring.getPixel(host.dp(if (selected) 2 else 3), mode.height / 2))
                    val text = mode.render()
                    val colors = mode.textColors
                    mode.setTextColor(Color.TRANSPARENT)
                    val face = mode.render()
                    mode.setTextColor(colors)
                    checkModeClearance("$name selected=$selected", text, face, ring, host.dp(4))
                }
            }
            val task = page.tree().single { it.contentDescription == "Focus on: Without a task" }
            assertTrue(task.requestFocusFromTouch())
            task.performClick()
            main.idleFor(Duration.ofMillis(400))
            val dialog = ShadowAlertDialog.getLatestAlertDialog()
            val list = checkNotNull(dialog.listView)
            assertTrue(list.requestFocusFromTouch())
            list.setSelection(1)
            main.idleFor(Duration.ofMillis(100))
            assertEquals(0, list.checkedItemPosition)
            assertEquals(1, list.selectedItemPosition)
            // Use ListView's installed selector at its actual density and state.
            // Cloning a programmatically sized drawable can rescale its stroke.
            val selector = checkNotNull(list.selector)
            val row = list.render()
            val box = selector.copyBounds()
            assertFalse("Missing picker highlight", box.isEmpty)
            val y = box.centerY()
            assertEquals(host.accent, row.getPixel(box.left + host.dp(1), y))
            assertEquals(host.secondary, row.getPixel(box.left + host.dp(8), y))
            assertTrue(dialog.getButton(android.app.AlertDialog.BUTTON_NEGATIVE).requestFocusFromTouch())
            assertFalse(host.accent == list.render().getPixel(box.left + host.dp(1), y))
            dialog.cancel()
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(scale)
        }
    }

    private fun checkModeClearance(name: String, text: Bitmap, face: Bitmap, ring: Bitmap, gap: Int) {
        val w = text.width
        val h = text.height
        fun Bitmap.pixels() = IntArray(w * h).also { getPixels(it, 0, w, 0, 0, w, h) }
        val drawn = text.pixels()
        val empty = face.pixels()
        val outline = ring.pixels()
        var visible = false
        for (i in drawn.indices) {
            if (drawn[i] == empty[i]) continue
            visible = true
            val x = i % w
            val y = i / w
            for (v in maxOf(0, y - gap)..minOf(h - 1, y + gap)) {
                for (u in maxOf(0, x - gap)..minOf(w - 1, x + gap)) {
                    if (Color.alpha(outline[v * w + u]) == 0) continue
                    // Distance between the edges of the two painted pixels.
                    val dx = (kotlin.math.abs(u - x) - 1).coerceAtLeast(0)
                    val dy = (kotlin.math.abs(v - y) - 1).coerceAtLeast(0)
                    assertTrue("$name glyph ($x,$y) within ${gap}px of outline ($u,$v)",
                        dx * dx + dy * dy >= gap * gap)
                }
            }
        }
        assertTrue("Missing $name", visible)
    }

    @Test
    fun durationTabsReturnToTaskChoiceAfterNestedCancelAndSelection() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        try {
            val opener = openDurationWithTask(host)
            val page = checkNotNull(host.currentPage)
            fun mode(name: String) {
                page.tree().single { it is TextView && it.text.toString() == name }.performClick()
                main.idleFor(Duration.ofMillis(400))
                checkDurationTabs(page)
            }
            mode("Count up")
            mode("Countdown")
            val input = page.tree().filterIsInstance<EditText>().single()
            input.setText("1")
            checkDurationTabs(page)
            val choice = page.tree().single { it.contentDescription == "Focus on: Without a task" }
            assertTrue(choice.requestFocusFromTouch())
            for (select in listOf(false, true)) {
                choice.performClick()
                main.idleFor(Duration.ofMillis(400))
                val dialog = ShadowAlertDialog.getLatestAlertDialog()
                val window = checkNotNull(dialog.window).decorView as ViewGroup
                val cancel = dialog.getButton(android.app.AlertDialog.BUTTON_NEGATIVE)
                val list = checkNotNull(dialog.listView)
                assertTrue(dialog.isShowing && list.requestFocusFromTouch())
                for (direction in listOf(View.FOCUS_FORWARD, View.FOCUS_BACKWARD)) {
                    val finder = android.view.FocusFinder.getInstance()
                    assertEquals(cancel, finder.findNextFocus(window, list, direction))
                    assertEquals(list, finder.findNextFocus(window, cancel, direction))
                }
                if (select) shadowOf(dialog).clickOnItem(1) else cancel.performClick()
                main.idle()
                assertFalse(dialog.isShowing)
                assertEquals(choice, root.findFocus())
                assertEquals(if (select) "Focus on: Plan summer trip" else "Focus on: Without a task",
                    choice.contentDescription)
                if (!select) assertEquals("1", input.text.toString())
                checkDurationTabs(page)
            }
            page.cancel()
            until { host.currentPage == null }
            assertEquals(opener, root.findFocus())
        } finally {
            controller.pause().stop().destroy()
        }
    }

    @Test
    fun durationSheetRestoresAccessibilityFocusThroughValidationAndNestedDismissal() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val manager = host.getSystemService(AccessibilityManager::class.java)
        val enabled = manager.isEnabled
        val exploration = manager.isTouchExplorationEnabled
        fun View.focusForReading() {
            performAccessibilityAction(AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, null)
            assertTrue(isAccessibilityFocused)
        }
        try {
            shadowOf(manager).setEnabled(true)
            shadowOf(manager).setTouchExplorationEnabled(true)
            fun opener() = host.window.decorView.tree().firstOrNull { it.isShown && it.contentDescription == Design.focusDuration }
            until { opener() != null }
            val button = checkNotNull(opener())
            button.focusForReading()
            button.performClick()
            val page = checkNotNull(host.currentPage)
            val input = page.tree().filterIsInstance<EditText>().single()
            assertFalse(button.isAccessibilityFocused || button.isImportantForAccessibility)
            input.focusForReading()
            input.setText("1441")
            assertTrue(input.isAccessibilityFocused && input.createAccessibilityNodeInfo().isContentInvalid)
            input.setText("1440")
            assertTrue(input.isAccessibilityFocused && !input.createAccessibilityNodeInfo().isContentInvalid)
            val nested = host.formPage("Details", host.column(), modal = true)
            assertFalse(input.isAccessibilityFocused || input.isImportantForAccessibility)
            assertFalse(page.requestFocus())
            nested.cancel()
            until { host.currentPage === page }
            assertTrue(input.isAccessibilityFocused && input.isImportantForAccessibility)
            assertFalse(button.isImportantForAccessibility)
            page.cancel()
            until { host.currentPage == null }
            assertTrue(button.isAccessibilityFocused && button.isImportantForAccessibility)
        } finally {
            shadowOf(manager).setTouchExplorationEnabled(exploration)
            shadowOf(manager).setEnabled(enabled)
            controller.pause().stop().destroy()
        }
    }

    @Test
    fun durationChooserValidatesAndSurvivesRotation() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        fun root() = controller.get().window.decorView
        fun page() = controller.get().currentPage!!
        fun field() = page().tree().filterIsInstance<EditText>().single()
        until { root().tree().any { it.contentDescription == Design.focusDuration } }
        root().tree().first { it.contentDescription == Design.focusDuration }.performClick()
        checkPrimary(controller.get(), page().fieldAction!!)
        val preset = page().tree().filterIsInstance<TextView>().first { it.text == "45 min" }
        preset.performClick()
        assertTrue(preset.isSelected)
        assertEquals("45", field().text.toString())
        fun adjust(name: String) = page().tree().first { it.contentDescription == name }.performClick()
        adjust("Add 5 minutes")
        assertFalse(preset.isSelected)
        assertEquals("50", field().text.toString())
        adjust("Subtract 5 minutes")
        assertTrue(preset.isSelected)
        assertEquals("45", field().text.toString())
        field().setText("1439")
        adjust("Add 5 minutes")
        assertEquals("1440", field().text.toString())
        field().setText("3")
        adjust("Subtract 5 minutes")
        assertEquals("1", field().text.toString())
        field().setText("1441")
        assertFalse(page().fieldAction!!.isEnabled)
        val invalid = field().createAccessibilityNodeInfo()
        assertTrue(invalid.isContentInvalid)
        assertEquals(Design.durationRange, invalid.error.toString())
        page().fieldAction!!.performClick()
        assertTrue(page().tree().filterIsInstance<TextView>().any { it.isShown && it.text == Design.durationRange })
        field().setText("67")
        assertFalse(field().createAccessibilityNodeInfo().isContentInvalid)
        assertTrue(page().fieldAction!!.isEnabled)
        page().tree().filterIsInstance<android.widget.CheckBox>().single().performClick()
        controller.recreate()
        until { controller.get().currentPage != null }
        assertEquals("67", field().text.toString())
        assertTrue(page().tree().filterIsInstance<android.widget.CheckBox>().single().isChecked)
        val preview = page().tree().filterIsInstance<PairedCaption>().single()
        assertEquals("67 min focus · No breaks", preview.text.toString().replace("\n", " · "))
        controller.pause().stop().destroy()
    }

    @Test
    fun suggestionFavorsAnUnfinishedChecklistAndSkipsActiveAndTimedTasks() {
        val today = LocalDate.now().toString()
        fun task(id: String, minutes: Int) = JSONObject().put("id", id).put("day", today)
            .put("minutes", minutes).put("done", false)
        val short = task("quick", 15)
        val partial = task("partial", 45).put("subtasks", JSONArray()
            .put(JSONObject().put("done", true)).put(JSONObject().put("done", false)))
        val state = JSONObject().put("tasks", JSONArray().put(task("timed", 1).put("minute", 0))
            .put(task("late", 5).put("day", "2020-01-01")).put(short).put(partial))
        assertEquals(partial, morningTask(state))
        state.put("session", JSONObject().put("task", "partial"))
        assertEquals(short, morningTask(state))
        short.put("done", true)
        assertEquals(null, morningTask(state))
    }

    @Test
    @Config(qualifiers = "w320dp-h780dp-mdpi")
    fun narrowUpcomingOffersTheSameDatesAsFullSizeActions() {
        val original = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        try {
            until { root.tree().any { it.contentDescription == "Open Upcoming" } }
            root.menu("Upcoming")
            val title = root.tree().filterIsInstance<TabHeadings>().single().tree().filterIsInstance<TextView>()
                .single { it.isShown && it.text == "Upcoming" }
            assertEquals(0, title.layout.getEllipsisCount(0))
            assertTrue(root.tree().single { it.contentDescription?.endsWith(", Show month") == true }.width >= host.dp(Design.mobileTarget))
            root.expandMonth()
            fun calendar() = root.tree().filterIsInstance<WeekStrip>().single()
            fun list(expected: Int): ActionSheet {
                val strip = calendar()
                val button = strip.tree().filterIsInstance<TextView>().single { it.text.toString() == "Show dates as a list" }
                assertTrue(button.isShown && button.isFocusable && button.width >= 48 && button.height >= 48)
                button.performClick()
                val sheet = host.currentPage as ActionSheet
                shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(400))
                val rows = sheet.items.tree().filter { it.tag is LocalDate }.toList()
                assertEquals(expected, rows.size)
                val format = java.time.format.DateTimeFormatter.ofPattern("EEEE, MMMM d, uuuu")
                val days = strip.tree().filterIsInstance<TextView>().filter { it.isShown && it.contentDescription != null }
                    .map { LocalDate.parse(it.contentDescription, format) }.toList()
                assertEquals(days, rows.map { it.tag })
                assertTrue(rows.all { it.isClickable && it.isFocusable && it.height >= 48 && it.width >= 48 })
                return sheet
            }
            val picker = list(42)
            assertEquals(LocalDate.now().plusDays(1), picker.items.tree().single { it.tag is LocalDate && it.isSelected }.tag)
            val choice = picker.items.getChildAt(3)
            val date = choice.tag as LocalDate
            choice.performClick()
            until { host.currentPage == null && host.app.selectedDate == date }
            assertFalse(calendar().expanded)
            val week = list(7)
            assertEquals(date, week.items.tree().single { it.tag is LocalDate && it.isSelected }.tag)
            val done = week.tree().filterIsInstance<TextView>().single { it.text.toString() == "Done" }
            assertTrue(done.requestFocusFromTouch())
            done.performClick()
            until { host.currentPage == null }
            assertEquals("Show dates as a list", (root.findFocus() as TextView).text.toString())
            calendar().settle(true)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(400))
            val month = list(42)
            val rows = month.items.tree().filterIsInstance<TextView>().filter { it.tag is LocalDate }.toList()
            val selected = rows.single { it.isSelected }
            assertEquals(date, selected.tag)
            assertEquals(host.accent, selected.currentTextColor)
            assertEquals(Design.focusField(host.dark), (selected.background as GradientDrawable).color!!.defaultColor)
            assertTrue(selected.compoundDrawablesRelative[0] != null)
            assertTrue(rows.filterNot { it.isSelected }.all {
                it.currentTextColor == host.ink && it.compoundDrawablesRelative[0] == null
            })
            month.dismiss()
            until { host.currentPage == null }
            assertEquals(date, host.app.selectedDate)
        } finally {
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(qualifiers = "w320dp-h568dp-night-mdpi")
    fun enlargedDateListClearsPausedPlayerAndRegainsKeyboardFocus() {
        val scale = RuntimeEnvironment.getFontScale()
        RuntimeEnvironment.setFontScale(2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        until { host.app.view != null && root.tree().any { it.contentDescription == "Open Upcoming" } }
        val original = host.app.view!!
        try {
            root.menu("Upcoming")
            val now = System.currentTimeMillis()
            val task = durationTask().put("version", "1")
            val session = JSONObject().put("id", "paused").put("task", task.getString("id"))
                .put("title", task.getString("title")).put("resting", false)
                .put("start", now - 1000).put("end", now + 1499000).put("pause", now)
            val state = JSONObject(original.toString()).put("tasks", JSONArray().put(task)).put("session", session)
            host.app.view = state
            host.app.listener!!(state)
            main.idleFor(Duration.ofMillis(400))
            root.expandMonth()
            val plan = root.tree().filterIsInstance<PlanFrame>().single()
            val player = plan.tree().filterIsInstance<TimerHandle>().single()
            val scroll = plan.tree().filterIsInstance<CalendarScroll>().single()
            val strip = checkNotNull(scroll.strip)
            val button = strip.tree().filterIsInstance<TextView>().single { it.text.toString() == "Show dates as a list" }
            val last = strip.tree().filterIsInstance<TextView>().last { it.contentDescription != null }
            fun bounds(view: View) = Rect().also {
                view.getDrawingRect(it)
                plan.offsetDescendantRectToMyCoords(view, it)
            }
            scroll.scrollBy(0, bounds(button).bottom + host.dp(Design.mobileGutter) - player.top)
            assertTrue(scroll.scrollY > 0)
            fun checkClearance() {
                assertTrue(player.tree().any { it.isShown && it.contentDescription == Design.resumeTimer })
                assertTrue(strip.expanded && bounds(last).bottom <= bounds(button).top)
                assertTrue(bounds(button).top >= scroll.getChildAt(0).paddingTop)
                assertTrue(bounds(button).bottom + host.dp(Design.mobileGutter) <= player.top)
                assertTrue(button.height >= host.dp(Design.mobileTarget))
            }
            checkClearance()
            assertTrue(button.requestFocusFromTouch())
            assertEquals(button, root.findFocus())
            host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
            host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
            main.idleFor(Duration.ofMillis(400))
            val sheet = host.currentPage as ActionSheet
            assertTrue(sheet.items.getChildAt(0).requestFocusFromTouch())
            assertFalse(button.requestFocus())
            assertFalse(button.isImportantForAccessibility)
            val escape = KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ESCAPE)
            assertTrue(host.onKeyUp(escape.keyCode, escape))
            main.idleFor(Duration.ofMillis(400))
            assertNull(host.currentPage)
            assertNull(host.app.selectedDate)
            assertEquals(button, root.findFocus())
            assertTrue(button.foreground != null && button.isImportantForAccessibility)
            checkClearance()
        } finally {
            host.app.view = original
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(scale)
        }
    }

    @Test
    fun returningFromFebruaryRestoresTheSelectedWeek() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val end = LocalDate.of(2027, 1, 31)
        var page = end
        fun strip() = WeekStrip(controller.get(), page, emptySet(), true, {}, end, { page = it }) {}
        strip().page(true)
        assertEquals(LocalDate.of(2027, 2, 28), page)
        strip().page(false)
        assertEquals(end, page)
        controller.pause().stop().destroy()
    }

    @Test
    fun calendarSoftensOnlyWeekdaysAndAdjacentMonths() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val date = LocalDate.now().plusYears(2).withMonth(1).withDayOfMonth(15)
        val strip = WeekStrip(activity, date, emptySet(), true, {}, date, {}) {}
        val labels = strip.tree().filterIsInstance<TextView>().filter { it.visibility == View.VISIBLE }.toList()
        val muted = Design.calendarMuted(activity.dark)
        assertEquals(49, labels.size)
        assertTrue(labels.take(7).all { it.currentTextColor == muted })
        val full = java.time.format.DateTimeFormatter.ofPattern("EEEE, MMMM d, uuuu")
        for (cell in labels.drop(7)) {
            val value = LocalDate.parse(cell.contentDescription, full)
            val expected = when {
                value == date -> activity.paper
                value.month == date.month -> activity.ink
                else -> muted
            }
            assertEquals(expected, cell.currentTextColor)
        }
        controller.pause().stop().destroy()
    }

    @Test
    fun windowAndWidgetFollowSystemAppearance() {
        val app = RuntimeEnvironment.getApplication()
        for (night in listOf(false, true)) {
            val config = Configuration(app.resources.configuration)
            val mode = if (night) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
            config.uiMode = (config.uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or mode
            val context = app.createConfigurationContext(config)
            assertEquals(Design.canvas(night), context.getColor(R.color.canvas))
            assertEquals(Design.ink(night), context.getColor(R.color.ink))
            assertEquals(Design.focusSignal(night), context.getColor(R.color.focus_signal))
            assertEquals(Design.pauseSignal(night), context.getColor(R.color.pause_signal))
            assertEquals(Design.breakSignal(night), context.getColor(R.color.break_signal))
        }
    }

    private fun View.tree(): Sequence<View> = sequence {
        yield(this@tree)
        if (this@tree is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
    }

    private fun addOn(date: LocalDate): String {
        val pattern = if (date.year == LocalDate.now().year) "MMM d" else "MMM d, uuuu"
        return "Add to ${date.format(java.time.format.DateTimeFormatter.ofPattern(pattern))}"
    }

    private fun playFill(button: View): Int {
        val face = (button.background as InsetDrawable).drawable as GradientDrawable
        assertEquals(GradientDrawable.OVAL, face.shape)
        return face.color!!.defaultColor
    }

    private fun checkTaskSurface(host: Agenda, row: View, first: Boolean, last: Boolean) {
        val fill = if (last) row.background as GradientDrawable else {
            val layers = row.background as LayerDrawable
            assertEquals(2, layers.numberOfLayers)
            assertTrue(layers.getDrawable(1) is TaskSeparator)
            layers.getDrawable(0) as GradientDrawable
        }
        assertEquals(Design.taskField(host.dark), fill.color!!.defaultColor)
        val radii = checkNotNull(fill.cornerRadii)
        for (i in radii.indices) {
            val outer = if (i < 4) first else last
            assertEquals(host.dp(if (outer) Design.rowOuter else Design.rowInner).toFloat(), radii[i], 0f)
        }
    }

    private fun checkPrimary(host: Surfaces, button: View) {
        val face = (button.background as InsetDrawable).drawable as GradientDrawable
        assertEquals(Design.focusSignal(host.dark), face.color!!.defaultColor)
        assertEquals(host.paper, ((button as ViewGroup).getChildAt(1) as TextView).currentTextColor)
    }

    private fun until(check: () -> Boolean) {
        val limit = System.nanoTime() + 5_000_000_000L
        while (!check() && System.nanoTime() < limit) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.yield()
        }
        assertTrue(check())
    }

    private fun View.navigateBack() {
        performClick()
        // Wait for the live page, so subsequent clicks never target its preview.
        until { !isAttachedToWindow }
    }

    private fun View.selectTab() {
        performClick()
        // The outgoing page remains attached beside the selection during a glide.
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(350))
    }

    private fun View.menu(item: String) {
        val tab = tree().firstOrNull { it.isShown && it.contentDescription?.toString()?.substringBefore(",") == "Open $item" }
        if (tab != null) {
            tab.selectTab()
            return
        }
        tree().first { it.contentDescription == "More options" }.performClick()
        tree().first { it.contentDescription?.toString()?.substringBefore(" · ") == item }.navigateBack()
    }

    private fun View.expandMonth() {
        assertTrue(tree().none { it.contentDescription == Design.chooseDate || it is TextView && it.text == "All upcoming" })
        val action = tree().single { it.contentDescription?.endsWith(", Show month") == true }
        assertTrue(action.isShown && action.isFocusable && action.isClickable)
        val week = tree().filterIsInstance<WeekStrip>().single()
        assertEquals(7, week.tree().filterIsInstance<TextView>().count { it.isShown && it.contentDescription != null })
        action.performClick()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(350))
        val strip = tree().filterIsInstance<WeekStrip>().single()
        assertTrue(strip.isShown && strip.expanded)
        val days = strip.tree().filterIsInstance<TextView>().filter { it.contentDescription != null }.toList()
        assertEquals(42, days.size)
        assertEquals(1, days.count { it.isSelected })
        assertTrue(tree().any { it.contentDescription == "Next month" })
        assertTrue(tree().filterIsInstance<TextView>().none { it.isShown && it.text == "No upcoming tasks" })
    }

    @Test
    @Config(qualifiers = "w320dp-h480dp-mdpi")
    fun monthShortcutExpandsTheWeekAndEscapeCollapsesBeforeLeavingUpcoming() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        try {
            until { root.tree().any { it.contentDescription == "Open Upcoming" } }
            // Establish the foreground, unlocked state required by the installer
            // independently of Robolectric's default keyguard and window focus.
            shadowOf(host.getSystemService(android.app.KeyguardManager::class.java)).setKeyguardLocked(false)
            shadowOf(host.getSystemService(android.os.PowerManager::class.java)).setIsInteractive(true)
            controller.windowFocusChanged(true)
            root.menu("Upcoming")
            root.tree().single { it.contentDescription?.endsWith(", Show month") == true }.requestFocusFromTouch()
            assertTrue(host.canInstallUpdate(fromSettings = false))
            fun calendar() = root.tree().filterIsInstance<WeekStrip>().single()
            fun monthShortcut() {
                val binding = KeyEvent(0L, 0L, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_M, 0,
                    KeyEvent.META_CTRL_ON or KeyEvent.META_SHIFT_ON)
                assertTrue(host.onKeyShortcut(binding.keyCode, binding))
                main.idleFor(Duration.ofMillis(400))
            }
            fun escape() {
                val key = KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ESCAPE)
                assertTrue(host.onKeyUp(key.keyCode, key))
                main.idleFor(Duration.ofMillis(400))
            }
            monthShortcut()
            val strip = calendar()
            assertTrue(strip.expanded)
            assertFalse(host.canInstallUpdate(fromSettings = false))
            val scroll = root.tree().filterIsInstance<CalendarScroll>().single()
            scroll.scrollTo(0, scroll.getChildAt(0).height)
            val last = strip.tree().filterIsInstance<TextView>().last { it.contentDescription != null }
            val end = IntArray(2).also { last.getLocationOnScreen(it) }[1] + last.height
            val top = IntArray(2).also { scroll.getLocationOnScreen(it) }[1]
            assertTrue(end <= top + scroll.height - scroll.getChildAt(0).paddingBottom)
            escape()
            assertFalse(calendar().expanded)
            assertTrue(root.tree().any { it.contentDescription?.endsWith(", Show month") == true })
            assertTrue(host.canInstallUpdate(fromSettings = false))

            // Closing the month preserves the rolling tomorrow default.
            root.expandMonth()
            monthShortcut()
            assertFalse(calendar().expanded)
            assertNull(host.app.selectedDate)
            assertTrue(host.canInstallUpdate(fromSettings = false))
            val day = LocalDate.now().plusDays(1)
            val label = day.format(java.time.format.DateTimeFormatter.ofPattern("EEEE, MMMM d, uuuu"))
            calendar().tree().single { it.isShown && it.contentDescription == label }.performClick()
            main.idleFor(Duration.ofMillis(400))
            assertEquals(day, host.app.selectedDate)
            assertFalse(calendar().expanded)
            assertTrue(host.canInstallUpdate(fromSettings = false))

            // Reopening the month keeps the selected agenda, even after browsing past the idle delay.
            monthShortcut()
            assertTrue(calendar().expanded)
            assertFalse(host.canInstallUpdate(fromSettings = false))
            root.tree().single { it.contentDescription == "Next month" }.performClick()
            main.idleFor(Duration.ofSeconds(2))
            val next = day.plusMonths(1).format(java.time.format.DateTimeFormatter.ofPattern("MMMM uuuu"))
            assertTrue(root.tree().any { it.isShown && it.contentDescription == "$next, ${Design.showWeek}" })
            assertTrue(calendar().expanded)
            assertEquals(day, host.app.selectedDate)
            assertFalse(host.canInstallUpdate(fromSettings = false))
            escape()
            assertFalse(calendar().expanded)
            assertEquals(day, host.app.selectedDate)
            assertTrue(host.canInstallUpdate(fromSettings = false))
            escape()
            assertEquals(day, host.app.selectedDate)
            assertTrue(root.tree().none { it is WeekStrip })
            assertTrue(host.canInstallUpdate(fromSettings = false))
        } finally {
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun pairingRecoveryAndNotificationPermissionAreVisibleOnlyWhenNeeded() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        val root = host.window.decorView
        fun label(text: String) = root.tree().filterIsInstance<TextView>().firstOrNull { it.isShown && it.text == text }
        until { app.view != null && root.tree().any { it.contentDescription == Design.addTask } }
        val saved = app.view!!
        fun sync(status: String, issue: String = "") {
            val state = JSONObject(saved.toString()).put("status", status).put("issue", issue)
                .put("syncDetail", issue).put("url", "https://sync.example.org")
            app.view = state
            app.listener!!.invoke(state)
        }
        val manager = app.getSystemService(NotificationManager::class.java)
        val enabled = manager.areNotificationsEnabled()
        try {
            sync("Sending")
            assertTrue(label("Still sending · Check sync") == null)
            sync("Sending", "Changes are still queued.")
            assertTrue(label("Still sending · Check sync") != null)
            sync("Offline")
            assertTrue(label("Offline · Check sync") != null)
            sync("Live")
            assertTrue(label("Offline · Check sync") == null && label("Live") == null)
            sync("Check token", "The server rejected the pairing token.")
            label("Sync paused · Check token")!!.performClick()
            until { label("Pairing token") != null }
            val form = host.currentPage!!
            val fields = form.tree().filterIsInstance<EditText>().toList()
            assertTrue(host.recentsProtected)
            assertEquals("https://sync.example.org", fields[0].text.toString())
            assertTrue(fields[1].text.isEmpty())
            assertTrue(fields.none { it.isSaveEnabled })
            shadowOf(manager).setNotificationsEnabled(false)
            val listen = form.tree().filterIsInstance<android.widget.Switch>().single()
            assertFalse(listen.isChecked)
            listen.performClick()
            assertTrue(label("Open notification settings") != null)
            assertFalse(app.companionEnabled)
            listen.performClick()
            assertTrue(label("Open notification settings") == null)
            fields[1].setText("too short")
            form.fieldAction!!.performClick()
            assertTrue(label("The pairing token must be at least 24 characters.") != null)
            assertEquals("Check token", app.view!!.getString("status"))
            assertTrue(host.recentsProtected)
            form.dismiss()
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
            assertFalse(host.recentsProtected)
        } finally {
            shadowOf(manager).setNotificationsEnabled(enabled)
            app.view = saved
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun captureAndResumeKeepOneLiveStopwatchAndAnOpenTask() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val app = controller.get().app
        fun view() = controller.get().window.decorView
        fun control(label: String) = view().tree().firstOrNull { it.contentDescription == label && it.isShown }
        fun task(name: String) = app.view?.tasks()?.find { it.getString("title") == name }
        fun session() = app.view?.optJSONObject("session")
        fun input() = controller.get().currentPage!!.tree().filterIsInstance<EditText>().single()
        fun save() = controller.get().currentPage!!.fieldAction!!.navigateBack()
        until { control(Design.addTask) != null }
        controller.get().focusDefault = FocusDefault.CountUp
        view().menu("Upcoming")
        view().tree().filterIsInstance<EditText>().single().setText("Check reading list")
        view().menu("Today")
        view().tree().filterIsInstance<EditText>().single().setText("Study trees")
        control("Save task")!!.performClick()
        until { control("Start Study trees") != null }
        assertEquals(0, task("Study trees")!!.getInt("minutes"))
        assertTrue(view().tree().filterIsInstance<TextView>().any { it.isShown && it.text == "Up next  ·  Count up" })
        control("Start Study trees")!!.performClick()
        until { control("Capture thought") != null }
        val watch = session()!!
        assertTrue(watch.countUp)
        control("Capture thought")!!.performClick()
        input().setText("Send mail tomorrow")
        save()
        until { task("Send mail tomorrow") != null }
        assertEquals("", task("Send mail tomorrow")!!.getString("day"))
        assertEquals(watch.getString("id"), session()!!.getString("id"))
        control("Pause")!!.performClick()
        until { control("Resume") != null && control("Timer options") != null }
        assertEquals(null, control("Add resume note"))
        control("Timer options")!!.performClick()
        control("Add resume note")!!.navigateBack()
        input().setText("Start at AVL rotations")
        controller.recreate()
        until { controller.get().currentPage != null }
        assertEquals("Start at AVL rotations", input().text.toString())
        save()
        until { control("Resume note: Start at AVL rotations") != null }
        control("Timer options")!!.performClick()
        control("Hide time")!!.navigateBack()
        control(Design.immersiveMode)!!.performClick()
        assertTrue(view().tree().none { it.isShown && it is SessionClock })
        assertTrue(view().tree().none { it.isShown && it.contentDescription == Design.backToPlan })
        control(Design.exitImmersive)!!.performClick()
        control(Design.backToPlan)!!.navigateBack()
        fun checkHidden() {
            val clock = view().tree().filterIsInstance<SessionClock>().single()
            assertTrue(clock.hideDigits && clock.text.isEmpty())
        }
        checkHidden()
        assertEquals(1, view().tree().filterIsInstance<TextView>().count { it.isShown && it.text == "Study trees" })
        val player = view().tree().filterIsInstance<TimerHandle>().single()
        for ((destination, add) in listOf(
            "Inbox" to Design.addToInbox, "Upcoming" to Design.addToTomorrow,
            "Progress" to "Add task for today", "Today" to Design.addTask,
        )) {
            view().menu(destination)
            assertTrue(player.isShown && player.findViewWithTag<View>(TimerAction.Add) == null)
            assertTrue(control("Resume") != null && control("Complete Study trees") != null)
            control("Timer options")!!.performClick()
            val options = controller.get().currentPage!!
            val capture = options.findViewWithTag<View>(TimerAction.Add)
            assertEquals(add, capture.contentDescription)
            if (destination == "Inbox" || destination == "Upcoming") {
                capture.performClick()
                val target = if (destination == "Upcoming") "Tomorrow" else "Inbox"
                until { controller.get().currentPage?.tree()?.any { it is TextView && it.text == "$target · No estimate" } == true }
                assertEquals(if (destination == "Upcoming") "Check reading list" else "", input().text.toString())
                controller.get().currentPage!!.dismiss()
            } else options.dismiss()
            until { controller.get().currentPage == null }
            assertEquals(watch.getString("id"), session()!!.getString("id"))
            checkHidden()
        }
        ShadowUiAutomation.setAnimationScaleCompat(1f)
        val main = shadowOf(Looper.getMainLooper())
        fun drag(end: Int) {
            fun touch(action: Int, y: Float) {
                val event = MotionEvent.obtain(0, 0, action, player.width * .4f, y, 0)
                player.dispatchTouchEvent(event)
                event.recycle()
            }
            touch(MotionEvent.ACTION_DOWN, player.height / 2f)
            touch(MotionEvent.ACTION_MOVE, -100f)
            main.idleFor(Duration.ofMillis(32))
            val panel = view().tree().filterIsInstance<TimerPanel>().single()
            val first = panel.opening
            assertTrue(first in .01f.. .99f)
            assertEquals(0f, player.alpha, 0f)
            touch(MotionEvent.ACTION_MOVE, -290f)
            assertTrue(panel.opening > first)
            touch(MotionEvent.ACTION_MOVE, -100f)
            assertEquals(first, panel.opening, .01f)
            assertTrue(panel.tree().none { it is SessionClock })
            touch(MotionEvent.ACTION_MOVE, -230f)
            touch(end, -230f)
            main.idleFor(Duration.ofMillis(500))
        }
        drag(MotionEvent.ACTION_CANCEL)
        assertEquals(0f, player.translationY, 0f)
        assertTrue(control(Design.expandTimer) != null)
        drag(MotionEvent.ACTION_UP)
        ShadowUiAutomation.setAnimationScaleCompat(0f)
        until { control(Design.backToPlan) != null }
        assertTrue(control(Design.immersiveMode) != null)
        assertEquals(watch.getString("id"), session()!!.getString("id"))
        control(Design.backToPlan)!!.navigateBack()
        control("Resume")!!.performClick()
        until { session()?.isNull("pause") == true }
        checkHidden()
        control(Design.expandTimer)!!.performClick()
        control("Timer options")!!.performClick()
        control("Show time")!!.navigateBack()
        control(Design.backToPlan)!!.navigateBack()
        assertTrue(view().tree().filterIsInstance<SessionClock>().single().text.isNotEmpty())
        assertEquals(watch.getString("id"), session()!!.getString("id"))
        assertTrue(control(Design.endSession) == null)
        control("Timer options")!!.performClick()
        until { control(endKeepingTask) != null }
        control(endKeepingTask)!!.performClick()
        until { session() == null && control("Start Study trees") != null }
        assertEquals("Start at AVL rotations", task("Study trees")!!.getString("resumeNote"))
        assertFalse(task("Study trees")!!.getBoolean("done"))
        // This task sorts first and fits a short gap. The shared recommendation
        // still prefers the recent, unfinished task with a saved note.
        val alternative = JSONObject().put("title", "Arrange files").put("day", LocalDate.now().toString())
            .put("minutes", 5).put("repeat", "none")
        app.send(command("save").put("task", alternative))
        until { control("Start Arrange files") != null }
        assertEquals(Design.featuredSignal(controller.get().dark), playFill(control("Start Study trees")!!))
        assertEquals(Design.taskPlay(controller.get().dark), playFill(control("Start Arrange files")!!))
        view().menu("Suggestions")
        val suggestions = controller.get().currentPage!!
        val list = suggestions.tree().filterIsInstance<android.widget.ListView>().single()
        until { list.childCount > 0 && list.height > 0 }
        assertTrue(suggestions.tree().filterIsInstance<TextView>().any { it.text == "Study trees" })
        assertTrue(suggestions.tree().filterIsInstance<TextView>().any { it.text == "Continue where you left off" })
        assertTrue(list.tree().any { it.contentDescription?.startsWith("Add to today: Send mail tomorrow") == true })
        suggestions.dismiss()
        until { controller.get().currentPage == null }
        view().menu("Progress")
        assertEquals(null, controller.get().currentPage)
        assertTrue(view().tree().filterIsInstance<TextView>().any { it.isShown && it.text == "Study trees" })
        control("Open Today")!!.selectTab()
        controller.get().focusDefault = FocusDefault.Estimate
        for (item in listOf(task("Study trees")!!, task("Send mail tomorrow")!!, task("Arrange files")!!)) {
            controller.get().taskAction("delete", item)
            until { task(item.getString("title")) == null }
        }
        controller.pause().stop().destroy()
    }

    @Test
    fun anytimeAlarmFollowsLocalDatesAndOnlyNotifiesOnceForTheLivePlan() {
        val app = RuntimeEnvironment.getApplication() as DayApp
        until { app.view != null }
        val alarms = shadowOf(app.getSystemService(android.app.AlarmManager::class.java))
        val notifications = shadowOf(app.getSystemService(NotificationManager::class.java))
        notifications.setNotificationsEnabled(true)
        val before = ZonedDateTime.parse("2030-03-09T08:30:00-05:00[America/New_York]")
        val today = before.toLocalDate().toString()
        val tomorrow = before.plusDays(1).toLocalDate().toString()
        val counts = JSONObject().put("2030-03-08", 9).put(today, 2).put(tomorrow, 1)
        val state = JSONObject(app.view.toString()).put("anytime", counts)
            .put("tasks", JSONArray().put(JSONObject().put("title", "Private checklist")))
        fun next() = alarms.scheduledAlarms.single().triggerAtMs
        fun update(now: ZonedDateTime = before) = app.reminders.update(state, now)
        update()
        assertEquals(before.plusMinutes(30).toInstant().toEpochMilli(), next())
        state.put("reminder", 600)
        update()
        val due = before.plusMinutes(90)
        assertEquals(due.toInstant().toEpochMilli(), next())
        state.put("reminder", -1)
        update()
        assertTrue(alarms.scheduledAlarms.isEmpty())
        state.put("reminder", 600)
        counts.remove(today)
        update()
        assertEquals(due.plusDays(1).toInstant().toEpochMilli(), next())
        counts.put(today, 2)
        update()
        assertTrue(notifications.getNotification(3) == null)
        // A fresh process must recognize an armed alarm and recheck the count.
        val cold = AnytimeReminders(app)
        cold.update(state, due)
        val alert = notifications.getNotification(3)
        assertEquals("2 Anytime tasks today", alert.extras.getString(Notification.EXTRA_TITLE))
        assertTrue(!alert.extras.toString().contains("Private"))
        assertTrue(shadowOf(alert.contentIntent).savedIntent.getBooleanExtra("showPlan", false))
        assertEquals(due.plusDays(1).toInstant().toEpochMilli(), next())
        counts.remove(today)
        cold.update(state, due)
        assertTrue(notifications.getNotification(3) == null)
        counts.put(today, 1)
        state.put("reminder", 630)
        cold.update(state, due)
        cold.update(state, due.plusMinutes(30))
        assertTrue(notifications.getNotification(3) == null)
        assertEquals(due.plusDays(1).plusMinutes(30).toInstant().toEpochMilli(), next())
        notifications.setNotificationsEnabled(false)
        cold.update(state, due)
        assertTrue(alarms.scheduledAlarms.isEmpty())
        notifications.setNotificationsEnabled(true)
        cold.update(state, due.plusDays(1).plusHours(1))
        assertTrue(notifications.getNotification(3) == null && alarms.scheduledAlarms.isEmpty())
    }

    @Test
    @Config(qualifiers = "w329dp-h658dp-night-420dpi")
    fun liftingTimerDimsPlannerInPlaceInDarkMode() = checkTimerScrim(.50f)

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun liftingTimerDimsPlannerInPlaceInLightMode() = checkTimerScrim(.34f)

    private fun checkTimerScrim(strength: Float) {
        RuntimeEnvironment.setFontScale(1.2f)
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        val root = host.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        until { app.view != null && root.tree().any { it.contentDescription == Design.addTask } }
        val original = app.view!!
        try {
            val tasks = JSONArray()
            for (i in 0..14) tasks.put(JSONObject().put("id", "$i").put("version", "1")
                .put("title", if (i == 0) "Review design notes" else "Task $i")
                .put("day", LocalDate.now().toString()).put("done", false).put("repeat", "none").put("minutes", 90))
            val now = System.currentTimeMillis()
            val session = JSONObject().put("task", "0").put("title", "Review design notes").put("id", "s")
                .put("resting", false).put("start", now - 4000).put("end", now + 90 * 60000 - 4000).put("pause", now)
            val state = JSONObject(original.toString()).put("session", session).put("tasks", tasks)
            app.view = state
            app.listener!!(state)
            main.idleFor(Duration.ofMillis(350))
            val plan = root.tree().filterIsInstance<PlanFrame>().single()
            val player = plan.tree().filterIsInstance<TimerHandle>().single()
            val dock = plan.tree().filterIsInstance<PlanDock>().single()
            val bar = plan.tree().single { it.contentDescription == Design.searchTasks }.parent.parent as View
            val scroll = plan.tree().filterIsInstance<CalendarScroll>().single()
            scroll.scrollTo(0, host.dp(100))
            val y = scroll.scrollY
            assertTrue(y > 0)
            val slop = android.view.ViewConfiguration.get(host).scaledTouchSlop
            fun touch(action: Int, p: Float) {
                val dy = if (action == MotionEvent.ACTION_DOWN) 0f else p * player.top + slop
                val event = MotionEvent.obtain(0, 0, action, player.width * .35f, player.height * .5f - dy, 0)
                player.dispatchTouchEvent(event)
                event.recycle()
                main.idleFor(Duration.ofMillis(32))
            }
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            touch(MotionEvent.ACTION_DOWN, 0f)
            for (p in listOf(.1f, .15f, .4f, .55f, .65f, .82f, 1f, .82f, .4f, .15f, .1f)) {
                touch(MotionEvent.ACTION_MOVE, p)
                val panel = root.tree().filterIsInstance<TimerPanel>().single()
                assertEquals(p, panel.opening, .001f)
                assertEquals(1f, panel.alpha, 0f)
                assertEquals(1f, bar.alpha, 0f)
                assertEquals(1f, dock.alpha, 0f)
                assertEquals(1f, scroll.alpha, 0f)
                val fade = (panel.parent as View).background as android.graphics.drawable.ColorDrawable
                assertEquals(0, fade.color and 0xffffff)
                assertEquals(strength * p, fade.alpha / 255f, .004f)
                assertEquals(ViewGroup.FOCUS_BLOCK_DESCENDANTS, plan.descendantFocusability)
                assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS, plan.importantForAccessibility)
                assertEquals(y, scroll.scrollY)
            }
            touch(MotionEvent.ACTION_CANCEL, .1f)
            main.idleFor(Duration.ofMillis(400))
            assertEquals(1f, bar.alpha, 0f)
            assertEquals(1f, dock.alpha, 0f)
            assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_AUTO, plan.importantForAccessibility)
            assertEquals(y, scroll.scrollY)
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            app.view = original
            controller.pause().stop().destroy()
            RuntimeEnvironment.setFontScale(1f)
        }
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun recentsProtectsNotesUnderTheBarsButNotOutsideThePager() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        val root = host.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        until { app.view != null && root.tree().any { it.contentDescription == Design.addTask } }
        val original = app.view!!
        try {
            val tasks = JSONArray()
            for (i in 0..24) tasks.put(JSONObject().put("id", "$i").put("version", "1")
                .put("title", "Task $i").put("day", LocalDate.now().toString())
                .put("done", false).put("repeat", "none").put("minutes", 25))
            val task = tasks.getJSONObject(0).put("resumeNote", "Private note")
            fun drawFrame() {
                root.viewTreeObserver.dispatchOnPreDraw()
                main.idleFor(Duration.ofMillis(100))
            }
            fun publish() {
                val state = JSONObject(original.toString()).put("tasks", JSONArray(tasks.toString()))
                app.view = state
                app.listener!!(state)
                main.idleFor(Duration.ofMillis(500))
            }
            publish()
            val note = root.tree().filterIsInstance<TextView>().single { it.text == "Private note" }
            val scroll = root.tree().filterIsInstance<CalendarScroll>().single()
            assertTrue(host.recentsProtected)
            val position = IntArray(2)
            note.getLocationInWindow(position)
            scroll.scrollTo(0, position[1] + note.height / 2)
            drawFrame()
            assertTrue(note.getGlobalVisibleRect(Rect()))
            assertTrue(host.recentsProtected)
            scroll.scrollTo(0, position[1] + note.height + 100)
            drawFrame()
            assertTrue(note.isShown)
            assertFalse(note.getGlobalVisibleRect(Rect()))
            assertFalse(host.recentsProtected)
            scroll.scrollTo(0, 0)
            drawFrame()
            assertTrue(host.recentsProtected)
            scroll.translationX = scroll.width.toFloat()
            drawFrame()
            assertFalse(host.recentsProtected)
            scroll.translationX = scroll.width * .5f
            drawFrame()
            assertTrue(host.recentsProtected)
            scroll.translationX = 0f
            task.put("version", "2").remove("resumeNote")
            publish()
            assertFalse(host.recentsProtected)
        } finally {
            app.view = original
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun recentsProtectionFollowsTheVisibleTimerAndSurvivesInterruption() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        val main = shadowOf(Looper.getMainLooper())
        val guard = shadowOf(app.getSystemService(android.app.KeyguardManager::class.java))
        fun checkProtection(expected: Boolean) {
            // Robolectric doesn't schedule the post-resume draw for an unchanged layout.
            host.window.decorView.viewTreeObserver.dispatchOnPreDraw()
            main.idleFor(Duration.ofMillis(500))
            assertEquals(expected, host.recentsProtected)
            val secure = android.view.WindowManager.LayoutParams.FLAG_SECURE
            assertEquals(0, host.window.attributes.flags and secure)
        }
        until { app.view != null && host.window.decorView.tree().any { it.contentDescription == Design.addTask } }
        val original = app.view!!
        val now = System.currentTimeMillis()
        val task = JSONObject().put("id", "focus").put("title", "Read").put("version", "1")
            .put("day", LocalDate.now().toString()).put("done", false).put("repeat", "none").put("minutes", 25)
        val session = JSONObject().put("task", "focus").put("title", "Read").put("id", "first")
            .put("resting", false).put("start", now).put("end", now + 1500000).put("rest", 5)
        fun publish() {
            val state = JSONObject(original.toString()).put("session", JSONObject(session.toString()))
                .put("tasks", JSONArray().put(JSONObject(task.toString())))
            app.view = state
            app.listener!!(state)
        }
        try {
            checkProtection(false)
            publish()
            checkProtection(false)
            session.put("pause", now)
            publish()
            checkProtection(false)
            task.put("version", "2").put("resumeNote", "My private note")
            publish()
            checkProtection(true)
            task.put("version", "3").remove("resumeNote")
            task.put("subtasks", JSONArray().put(JSONObject().put("title", "First step").put("done", false)))
            publish()
            checkProtection(true)
            task.put("version", "4").remove("subtasks")
            publish()
            checkProtection(false)
            host.focusPrefs.edit().putBoolean(hideFocusDigits, true).apply()
            app.listener!!(app.view!!)
            checkProtection(true)
            host.focusPrefs.edit().putBoolean(hideFocusDigits, false).apply()
            app.listener!!(app.view!!)
            checkProtection(false)
            host.enterImmersive("first")
            checkProtection(true)
            controller.pause()
            checkProtection(true)
            controller.resume()
            checkProtection(false)
            guard.setKeyguardLocked(true)
            host.onWindowFocusChanged(false)
            checkProtection(true)
            guard.setKeyguardLocked(false)
            host.onWindowFocusChanged(true)
            checkProtection(false)
        } finally {
            guard.setKeyguardLocked(false)
            host.focusPrefs.edit().remove(hideFocusDigits).apply()
            app.view = original
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun immersiveUsesTheLiveSessionAndReturnsToTheRightPlayer() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val app = controller.get().app
        val main = shadowOf(Looper.getMainLooper())
        fun root() = controller.get().window.decorView
        fun visible() = root().tree().filter { it.isShown }
        fun button(label: String) = visible().first { it.contentDescription == label }
        fun overlay() = visible().filterIsInstance<ImmersiveTimer>().single()
        fun clock() = visible().filterIsInstance<SessionClock>().single()
        until { app.view != null && visible().any { it.contentDescription == Design.addTask } }
        val original = app.view!!
        val now = System.currentTimeMillis()
        val session = JSONObject().put("task", "").put("title", "Pomodoro").put("id", "first")
            .put("resting", false).put("start", now).put("end", now + 1500000).put("rest", 5)
        fun publish(current: JSONObject?) {
            val state = JSONObject(original.toString()).put("session", current ?: JSONObject.NULL)
            app.view = state
            app.listener!!(state)
            main.idleFor(Duration.ofMillis(500))
        }
        val guard = shadowOf(app.getSystemService(android.app.KeyguardManager::class.java))
        try {
            publish(session)
            val before = app.view
            button("Timer options").performClick()
            button(Design.immersiveMode).navigateBack()
            assertEquals(Design.exitImmersive, overlay().contentDescription)
            assertEquals(listOf("Focus", "25:00"), visible().filterIsInstance<TextView>().map { it.text.toString() }.toList())
            assertTrue(overlay().isFocused)
            val first = overlay()
            first.onWindowFocusChanged(true)
            assertTrue(first.keepScreenOn)
            first.onWindowFocusChanged(false)
            assertFalse(first.keepScreenOn)
            // Robolectric does not dispatch aggregated visibility to a newly attached child.
            clock().onVisibilityAggregated(true)
            main.idleFor(Duration.ofMillis(1200))
            assertEquals("24:59", clock().text.toString())
            val ticking = clock()
            assertEquals("24 minutes, 59 seconds remaining", ticking.createAccessibilityNodeInfo().contentDescription)
            assertEquals(View.ACCESSIBILITY_LIVE_REGION_NONE, ticking.accessibilityLiveRegion)
            assertNull(ticking.contentDescription)
            // Hiding time must not wait for another tick or engine snapshot.
            val prefs = controller.get().focusPrefs
            try {
                prefs.edit().putBoolean(hideFocusDigits, true).apply()
                assertFalse(ticking.isAttachedToWindow)
                assertTrue(visible().none { it is SessionClock })
                val stale = ticking.createAccessibilityNodeInfo()
                assertNull(stale.text)
                assertNull(stale.contentDescription)
                assertEquals(listOf(Design.exitImmersive, Design.focusing),
                    overlay().tree().mapNotNull { it.createAccessibilityNodeInfo().contentDescription?.toString() }.toList())
            } finally {
                prefs.edit().putBoolean(hideFocusDigits, false).apply()
            }
            assertTrue(clock().createAccessibilityNodeInfo().contentDescription.toString().endsWith(" remaining"))
            assertTrue(overlay() === first)
            val escape = KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ESCAPE)
            assertTrue(controller.get().onKeyUp(escape.keyCode, escape))
            assertFalse(first.isAttachedToWindow)
            assertTrue(before === app.view)
            // The automatic break must not expand the hidden compact player.
            button("Timer options").performClick()
            button(Design.immersiveMode).navigateBack()
            val compact = overlay()
            val rest = JSONObject(session.toString()).put("id", "first-rest").put("resting", true)
                .put("remainingFocus", 5).put("end", now + 300000)
            publish(rest)
            assertTrue(overlay() === compact)
            assertTrue(visible().filterIsInstance<TextView>().any { it.text == Design.onBreak })
            assertTrue(visible().none { it.contentDescription == Design.skipBreak })
            compact.performClick()
            assertTrue(button(Design.expandTimer).isShown)
            assertTrue(button(Design.skipBreak).isShown)
            assertTrue(visible().none { it.contentDescription == Design.backToPlan })
            publish(session.put("id", "first:1"))
            button(Design.expandTimer).performClick()
            main.idleFor(Duration.ofMillis(500))
            button(Design.immersiveMode).performClick()
            publish(session.put("pause", now + 10000))
            val paused = overlay()
            assertEquals("24:50", clock().text.toString())
            main.idleFor(Duration.ofSeconds(2))
            assertEquals("24:50", clock().text.toString())
            assertTrue(overlay() === paused)
            @Suppress("DEPRECATION")
            controller.get().onBackPressed()
            assertTrue(button(Design.resumeTimer).isShown)
            button(Design.immersiveMode).performClick()
            controller.recreate()
            main.idleFor(Duration.ofMillis(500))
            assertEquals(paused.session.id, overlay().session.id)
            controller.pause().resume()
            assertTrue(visible().none { it is ImmersiveTimer })
            button(Design.immersiveMode).performClick()
            publish(session.put("id", "second"))
            assertTrue(visible().none { it is ImmersiveTimer })
            guard.setKeyguardLocked(true)
            button(Design.immersiveMode).performClick()
            assertTrue(visible().none { it is ImmersiveTimer })
            guard.setKeyguardLocked(false)
            button(Design.immersiveMode).performClick()
            val running = overlay()
            val group = running.getChildAt(0)
            val interval = JSONObject(session.toString()).put("task", "task").put("title", "Private project")
            val intervalBreak = JSONObject(interval.toString()).put("id", "second-rest").put("resting", true)
                .put("remainingFocus", 5).put("end", now + 300000)
            main.idleFor(Duration.ofSeconds(30))
            publish(intervalBreak)
            assertTrue(overlay() === running)
            assertEquals(listOf("Break", "04:50"), visible().filterIsInstance<TextView>().map { it.text.toString() }.toList())
            assertEquals("Paused · Break", visible().filterIsInstance<TextView>().first().contentDescription)
            main.idleFor(Duration.ofSeconds(28))
            assertEquals(0f, group.translationX, 0f)
            assertEquals(0f, group.translationY, 0f)
            main.idleFor(Duration.ofSeconds(2))
            assertTrue(group.translationX < 0f && group.translationY < 0f)
            assertEquals("04:50", clock().text.toString())
            publish(interval.put("id", "second:1"))
            assertTrue(overlay() === running)
            assertEquals(listOf("Private project", "24:50"),
                visible().filterIsInstance<TextView>().map { it.text.toString() }.toList())
            assertEquals("Paused · Private project", visible().filterIsInstance<TextView>().first().contentDescription)
            assertTrue(group.translationX < 0f && group.translationY < 0f)
            controller.recreate()
            main.idleFor(Duration.ofMillis(500))
            assertEquals(running.session.entered, overlay().session.entered)
            assertTrue(overlay().getChildAt(0).translationX < 0f)
            overlay().performClick()
            assertTrue(button(Design.finishTask).isShown)
            assertTrue(visible().none { it.contentDescription == Design.skipBreak })
            button(Design.immersiveMode).performClick()
            publish(intervalBreak.put("id", "second:1-rest"))
            assertEquals("04:50", clock().text.toString())
            guard.setKeyguardLocked(true)
            publish(interval)
            assertTrue(visible().none { it is ImmersiveTimer })
            guard.setKeyguardLocked(false)
            button(Design.immersiveMode).performClick()
            publish(null)
            assertFalse(visible().any { it is ImmersiveTimer || it is SessionClock })
        } finally {
            guard.setKeyguardLocked(false)
            app.view = original
            controller.pause().stop().destroy()
        }
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun remotePauseAndReplacementDuringTimerLift() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        val root = host.window.decorView
        val main = shadowOf(Looper.getMainLooper())
        until { app.view != null && root.tree().any { it.contentDescription == Design.addTask } }
        val original = app.view!!
        val now = System.currentTimeMillis()
        val player = root.tree().filterIsInstance<TimerHandle>().single()
        fun update(id: String, paused: Boolean, delay: Long = 350) {
            val session = JSONObject().put("task", "").put("title", id).put("id", id)
                .put("resting", false).put("start", now).put("end", now + 1500000).put("rest", 5)
            if (paused) session.put("pause", now)
            val state = JSONObject(original.toString()).put("session", session)
            app.view = state
            app.listener!!(state)
            fun checkScale() {
                val buttons = root.tree().filter { it.tag == TimerAction.Toggle && it.isShown }.toList()
                assertTrue(buttons.isNotEmpty())
                for (button in buttons) {
                    assertEquals(1f, button.scaleX, 0f)
                    assertEquals(1f, button.scaleY, 0f)
                }
            }
            checkScale()
            main.idleFor(Duration.ofMillis(delay))
            checkScale()
        }
        fun touch(action: Int, progress: Float) {
            val event = MotionEvent.obtain(0, 0, action, player.width * .35f, player.height * .5f - player.top * progress, 0)
            player.dispatchTouchEvent(event)
            event.recycle()
            main.idleFor(Duration.ofMillis(35))
        }
        try {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            update("First", false)
            update("First", true, 96)
            update("First", false, 96)
            touch(MotionEvent.ACTION_DOWN, 0f)
            touch(MotionEvent.ACTION_MOVE, .5f)
            val panel = root.tree().filterIsInstance<TimerPanel>().single()
            assertTrue(panel.opening in .4f.. .55f)
            update("First", true, 96)
            update("First", false, 96)
            update("First", true)
            assertTrue(panel.tree().any { it.contentDescription == "Resume" })
            touch(MotionEvent.ACTION_MOVE, .7f)
            assertTrue(panel.opening in .6f.. .75f)
            update("Second", false)
            touch(MotionEvent.ACTION_UP, .8f)
            assertFalse(panel.isAttachedToWindow)
            assertEquals(1f, player.alpha, 0f)
            assertEquals("Second", player.findViewWithTag<TextView>("session-caption").text.toString())
            assertEquals(1, root.tree().filterIsInstance<SessionClock>().count())
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            app.view = original
            controller.pause().stop().destroy()
        }
    }

    @Test
    fun lockWindowFollowsOnlyTheOriginalSessionAndItsBreak() {
        val app = RuntimeEnvironment.getApplication() as DayApp
        until { app.view != null }
        val original = app.view
        val guard = shadowOf(app.getSystemService(android.app.KeyguardManager::class.java))
        guard.setKeyguardLocked(true)
        val now = System.currentTimeMillis()
        val session = JSONObject().put("id", "test").put("title", "Private task").put("task", "id")
            .put("start", now - 30000).put("end", now + 30000).put("resting", false).put("pause", now)
        val task = JSONObject().put("id", "id").put("title", "Private next").put("done", false)
            .put("day", LocalDate.now().toString())
            .put("subtasks", JSONArray().put(JSONObject().put("title", "Private checklist")))
        val state = JSONObject(original.toString()).put("serial", Long.MAX_VALUE)
            .put("session", session).put("offset", 0).put("tasks", JSONArray().put(task))
        app.view = state
        val intent = android.content.Intent(app, LockedTimer::class.java).putExtra("session", "test")
        val controller = Robolectric.buildActivity(LockedTimer::class.java, intent).setup()
        try {
            val host = controller.get()
            val root = host.window.decorView
            fun checkWindow(toggle: String) {
                assertTrue(!host.isFinishing)
                checkPrimary(host, root.findViewWithTag(TimerAction.Toggle))
                assertEquals(1, root.tree().count { it is SessionClock })
                val labels = root.tree().flatMap { sequenceOf(it.contentDescription, (it as? TextView)?.text) }
                    .filterNotNull().joinToString()
                assertTrue(labels, toggle in labels && "Unlock" in labels && "Hide timer" in labels)
                for (hidden in listOf("Private", Design.backToPlan, Design.finishTask, Design.endSession, Design.skipBreak))
                    assertTrue(labels, hidden !in labels)
            }
            checkWindow("Resume")
            val safe = android.view.WindowInsets.Builder()
                .setInsets(android.view.WindowInsets.Type.systemBars(), android.graphics.Insets.of(0, 96, 0, 48))
                .build()
            val content = host.findViewById<ViewGroup>(android.R.id.content).getChildAt(0)
            content.dispatchApplyWindowInsets(safe)
            assertEquals(.5f, root.tree().filterIsInstance<SessionClock>().single().progress, 0f)
            session.remove("pause")
            app.lockListener!!(state)
            val resumed = root.tree().filterIsInstance<android.widget.ScrollView>().single()
            assertEquals(96, resumed.paddingTop)
            assertEquals(48, resumed.paddingBottom)
            assertFalse(resumed.clipToPadding)
            session.put("id", "test-rest").put("resting", true)
            app.lockListener!!(state)
            checkWindow("Pause")
            session.put("id", "test:1").put("resting", false)
            app.lockListener!!(state)
            checkWindow("Pause")
            controller.pause().stop()
            session.put("id", "remote")
            app.lockListener!!(state)
            assertTrue(host.isFinishing)
        } finally {
            controller.destroy()
            guard.setKeyguardLocked(false)
            app.view = original
        }
        assertTrue(app.lockListener == null)
    }

    @Test
    fun taskSheetsLeaveThePlanVisibleAndBlockTapsThroughTheScrim() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        until { root.tree().any { it.contentDescription == Design.addTask } }
        val add = root.tree().first { it.contentDescription == Design.addTask }
        add.performClick()
        val sheet = host.currentPage!!
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        val panel = sheet.getChildAt(0)
        assertTrue(add.isShown && panel.top > 0)
        assertTrue(sheet.background.alpha in 1..254)
        sheet.slide.drag(.25f, false)
        assertTrue(panel.translationY > 0 && panel.translationX == 0f)
        sheet.slide.restore()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        val search = root.tree().first { it.contentDescription == "Search open tasks" }
        val xy = IntArray(2).also(search::getLocationOnScreen)
        val x = xy[0] + search.width / 2f
        val y = xy[1] + search.height / 2f
        assertTrue(y < panel.top)
        for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
            val tap = MotionEvent.obtain(0, 0, action, x, y, 0)
            host.dispatchTouchEvent(tap)
            tap.recycle()
        }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        assertTrue(host.currentPage == null && add.isShown)
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w360dp-h780dp-mdpi")
    fun searchKeepsItsBackdropFixedAcrossTheStatusBarAndKeyboard() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        @Suppress("DEPRECATION")
        assertEquals(android.graphics.Color.TRANSPARENT, host.window.statusBarColor)
        val search = TaskSearch(host, null, Design.addTask) {}
        search.show()
        val main = shadowOf(Looper.getMainLooper())
        main.idleFor(Duration.ofMillis(500))
        val panel = search.getChildAt(0)
        val shade = search.background.alpha
        assertTrue(shade in 1..254)
        val header = search.tree().filterIsInstance<TextView>().first { it.text == Design.searchTasks }
        val cancel = search.tree().filterIsInstance<TextView>().first { it.text == "Cancel" }
        assertTrue(header.parent === cancel.parent && header.right <= cancel.left)
        for (ime in listOf(320, 0)) {
            search.dispatchApplyWindowInsets(WindowInsets.Builder()
                .setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 40, 0, 0))
                .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, 24))
                .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, ime))
                .setVisible(WindowInsets.Type.ime(), ime > 0).build())
            search.measure(View.MeasureSpec.makeMeasureSpec(360, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(780, View.MeasureSpec.EXACTLY))
            search.layout(0, 0, 360, 780)
            assertEquals(0, panel.top)
            assertEquals(780 - ime, panel.bottom)
            val results = panel.tree().filterIsInstance<android.widget.ListView>().single()
            assertEquals(panel.height, results.height)
            assertFalse(results.clipToPadding)
            assertTrue(results.paddingTop > 40 + header.height)
            assertTrue(results.paddingBottom >= if (ime == 0) 24 else 0)
        }
        // The title is not a button. A short pull here must still move the sheet and spring back.
        fun touch(action: Int, y: Float) {
            val event = MotionEvent.obtain(0, 0, action, 52f, y, 0)
            search.dispatchTouchEvent(event)
            event.recycle()
        }
        touch(MotionEvent.ACTION_DOWN, 74f)
        touch(MotionEvent.ACTION_MOVE, 120f)
        touch(MotionEvent.ACTION_MOVE, 140f)
        assertTrue(panel.translationY > 0f && panel.translationX == 0f && search.translationY == 0f)
        assertTrue(search.background.alpha in 1 until shade)
        touch(MotionEvent.ACTION_CANCEL, 140f)
        main.idleFor(Duration.ofMillis(500))
        assertEquals(shade, search.background.alpha)
        assertEquals(0f, panel.translationY, 0f)
        cancel.navigateBack()
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun timerSymbolsKeepTheirInkAndSizeWhenExpanded() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val now = System.currentTimeMillis()
        val task = JSONObject().put("id", "a").put("title", "Review")
        val state = JSONObject().put("offset", 0).put("tasks", JSONArray().put(task))
        val session = JSONObject().put("title", "Focus").put("start", now).put("end", now + 60_000)
        fun pixels(button: View): android.graphics.Bitmap {
            val image = if (button is ImageView) button else (button as ViewGroup).getChildAt(0) as ImageView
            assertEquals(View.VISIBLE, image.visibility)
            val size = Design.mobileIcon
            val bitmap = android.graphics.Bitmap.createBitmap(size, size, android.graphics.Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(bitmap)
            canvas.translate((size - image.width) / 2f, (size - image.height) / 2f)
            image.background = null
            image.draw(canvas)
            assertTrue((0 until size).any { bitmap.getPixel(it, size / 2) != 0 })
            return bitmap
        }
        fun layout(view: View) {
            view.measure(View.MeasureSpec.makeMeasureSpec(390, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
            view.layout(0, 0, 390, view.measuredHeight)
        }
        val finishes = mutableListOf<android.graphics.Bitmap>()
        for (mode in listOf("task", "free", "break")) {
            session.put("resting", mode == "break").put("task", if (mode == "task") "a" else "")
            for (paused in listOf(false, true)) {
                if (paused) session.put("pause", now) else session.remove("pause")
                val small = host.compactPlayer(session, SessionClock(host, state, session, compact = true),
                    {}, View(host), task.takeIf { mode == "task" }, finishLabel = "Finish", finish = {})
                val large = host.controls(state, session)
                layout(small)
                layout(large)
                for (action in listOf(TimerAction.Toggle, TimerAction.Finish)) {
                    val compact = small.findViewWithTag<View>(action)
                    val full = large.findViewWithTag<View>(action)
                    assertTrue(compact.height >= Design.mobileTarget && full.height >= Design.mobileTarget)
                    val glyph = pixels(full)
                    assertTrue("$action in $mode, paused=$paused", glyph.sameAs(pixels(compact)))
                    if (action == TimerAction.Finish && !paused) {
                        assertTrue(finishes.none { it.sameAs(glyph) })
                        finishes.add(glyph)
                    } else if (action == TimerAction.Toggle) {
                        checkPrimary(host, compact)
                        checkPrimary(host, full)
                        assertEquals(if (paused) "Resume" else "Pause", compact.contentDescription)
                        assertEquals(compact.contentDescription, full.contentDescription)
                        // Count antialiased coverage across the middle: two slim bars or solid play.
                        val ink = (0 until glyph.width).sumOf { glyph.getPixel(it, glyph.height / 2) ushr 24 } / 255f
                        assertTrue("Toggle center: $ink dp", if (paused) ink > 10f else ink in 3f..4.5f)
                        val locked = host.pauseButton(session)
                        layout(locked)
                        assertTrue(glyph.sameAs(pixels(locked)))
                    }
                }
            }
        }
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w832dp-h384dp-land-notnight-300dpi")
    fun landscapeResumeNoteClearsKeyboardAfterRotation() = checkLandscapeResumeNote()

    @Test
    @Config(qualifiers = "w832dp-h384dp-land-night-300dpi")
    fun landscapeResumeNoteClearsKeyboardInDarkMode() = checkLandscapeResumeNote()

    private fun checkLandscapeResumeNote() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        until { host.window.decorView.tree().any { it.contentDescription == Design.addTask } }
        val draft = "Resume with section seven. Check the next four examples."
        host.restoreJot(android.os.Bundle().apply {
            putString("task", JSONObject().put("title", "DSA").toString())
            putBundle("input", android.os.Bundle().apply {
                putString("text", draft)
                putInt("start", draft.length)
                putInt("end", draft.length)
            })
        })
        val sheet = host.currentPage!!
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        // The 1560 × 720 landscape capture leaves 199px for the sheet.
        sheet.dispatchApplyWindowInsets(WindowInsets.Builder()
            .setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 45, 0, 0))
            .setInsets(WindowInsets.Type.displayCutout(), Insets.of(83, 0, 0, 0))
            .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, 465))
            .setVisible(WindowInsets.Type.ime(), true).build())
        sheet.measure(View.MeasureSpec.makeMeasureSpec(1560, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(720, View.MeasureSpec.EXACTLY))
        sheet.layout(0, 0, 1560, 720)
        val panel = sheet.getChildAt(0) as PagePanel
        val input = sheet.tree().filterIsInstance<EditText>().single()
        val bounds = Rect(0, 0, input.width, input.height)
        panel.offsetDescendantRectToMyCoords(input, bounds)
        assertEquals(255, panel.bottom)
        assertEquals(draft, input.text.toString())
        assertEquals(draft.length, input.selectionStart)
        val cancel = sheet.tree().filterIsInstance<TextView>().single { it.text == "Cancel" }
        for (target in listOf(input, sheet.fieldAction!!, cancel)) {
            assertTrue(minOf(target.width, target.height) >= host.dp(Design.mobileTarget))
        }
        assertTrue(bounds.top >= panel.tree().filterIsInstance<PageScroll>().single().paddingTop)
        // The opaque fallback covers the bottom inset even with no footer buttons.
        assertTrue("Field $bounds under footer at ${panel.footerTop}", bounds.bottom <= panel.footerTop)
        assertTrue(panel.height - bounds.bottom >= host.dp(2))
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w640dp-h320dp-land-mdpi")
    fun landscapeKeyboardLeavesRoomForTheTaskNameAndSave() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val root = host.window.decorView
        until { root.tree().any { it.contentDescription == Design.addTask } }
        root.tree().first { it.contentDescription == Design.addTask }.performClick()
        val sheet = host.currentPage!!
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        sheet.dispatchApplyWindowInsets(WindowInsets.Builder()
            .setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 24, 0, 0))
            .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, 170))
            .setVisible(WindowInsets.Type.ime(), true).build())
        sheet.measure(View.MeasureSpec.makeMeasureSpec(640, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(320, View.MeasureSpec.EXACTLY))
        sheet.layout(0, 0, 640, 320)
        val input = sheet.tree().filterIsInstance<EditText>().single()
        val viewport = sheet.tree().filterIsInstance<android.widget.ScrollView>().single()
        assertTrue(viewport.height >= input.height && input.height >= Design.mobileTarget)
        assertTrue(sheet.fieldAction!!.height >= Design.mobileTarget)
        assertEquals(150, sheet.getChildAt(0).bottom)
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun narrowFocusKeepsTimingLabels() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val now = System.currentTimeMillis()
        val session = JSONObject().put("task", "").put("resting", false).put("rest", 15)
            .put("start", now).put("end", now + 90 * 60000)
        val state = JSONObject().put("offset", 0)
        for (paused in listOf(false, true)) {
            if (paused) session.put("pause", now)
            val timer = controller.get().focusScreen(state, session, "Sample") {}
            assertTrue(timer.tree().filterIsInstance<SessionClock>().single().text.isNotBlank())
            val labels = timer.tree().filterIsInstance<TextView>().map { it.text.toString() }.toList()
            assertTrue(session.phase() in labels)
            assertTrue(if (paused) "90 min focus" in labels else labels.any { it.startsWith("15 min break at ") })
        }
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w640dp-h320dp-land-mdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun landscapeClockFitsBesideItsControls() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val now = System.currentTimeMillis()
        val session = JSONObject().put("task", "sample").put("resting", false)
            .put("start", now).put("end", now + 90 * 60000)
        val steps = JSONArray().put(JSONObject().put("title", "Review notes"))
        val tasks = JSONArray().put(JSONObject().put("id", "sample").put("subtasks", steps))
        val state = JSONObject().put("offset", 0).put("tasks", tasks)
        val timer = controller.get().focusScreen(state, session, "Sample") {}
        assertTrue(timer.tree().filterIsInstance<TextView>().any { it.text == "Next step · Review notes" })
        // Allow for a cutout and both system bars.
        timer.measure(View.MeasureSpec.makeMeasureSpec(598, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(270, View.MeasureSpec.EXACTLY))
        timer.layout(0, 0, 598, 270)
        fun bounds(view: View) = android.graphics.Rect(0, 0, view.width, view.height).also {
            timer.offsetDescendantRectToMyCoords(view, it)
        }
        val clock = bounds(timer.tree().filterIsInstance<SessionClock>().single())
        assertTrue("Clock bounds: $clock", clock.width() > 0 && clock.top >= 0 && clock.bottom <= timer.height)
        for (action in listOf(TimerAction.Toggle, TimerAction.Finish, TimerAction.Options)) {
            val button = bounds(timer.findViewWithTag(action))
            assertTrue(button.left > clock.right && button.right <= timer.width)
            assertTrue(button.height() >= Design.mobileTarget && button.top >= 0 && button.bottom <= timer.height)
        }
        controller.pause().stop().destroy()
    }

    @Test
    fun taskNotesAndChecklistSurviveRotationSaveAndClear() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        fun root() = controller.get().window.decorView
        fun page() = controller.get().currentPage!!
        fun editorFields() = page().tree().filterIsInstance<EditText>().toList()
        fun tap(text: String) {
            page().tree().first {
                it.contentDescription == text || (it is TextView && it.text.toString() == text)
            }.performClick()
        }
        val title = "Travel checklist"
        fun trip() = controller.get().app.view?.tasks()?.firstOrNull { it.getString("title") == title }
        until { root().tree().any { it.contentDescription == Design.addTask } }
        root().tree().first { it.contentDescription == Design.addTask }.performClick()
        editorFields().single().setText(title)
        tap("Add notes")
        editorFields().last().setText("é".repeat(8193))
        tap("Save")
        val warning = page().tree().filterIsInstance<TextView>().first { it.text.startsWith("Shorten the notes") }
        assertTrue(warning.isShown)
        editorFields().last().setText("Room 12\nAsk for a receipt")
        assertEquals(View.GONE, warning.visibility)
        tap("Add subtask")
        editorFields().last().setText("é".repeat(513))
        tap("Save")
        assertTrue(warning.isShown && warning.text.startsWith("Shorten this subtask"))
        val first = editorFields().last()
        first.setText("Pack charger")
        val main = shadowOf(Looper.getMainLooper())
        main.idleFor(Duration.ofMillis(350))
        controller.get().dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
        main.idleFor(Duration.ofMillis(32))
        controller.get().dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
        main.idleFor(Duration.ofMillis(350))
        assertEquals(4, editorFields().size)
        val second = editorFields().last()
        assertTrue(second.isFocused)
        first.requestFocus()
        first.onEditorAction(android.view.inputmethod.EditorInfo.IME_ACTION_NEXT)
        assertTrue(second.isFocused)
        tap("Subtask: Pack charger")
        editorFields().last().apply {
            setText("Find passport")
            requestFocus()
            setSelection(5, 9)
        }
        controller.recreate()
        until { controller.get().currentPage != null }
        val fields = editorFields()
        assertEquals(listOf(title, "Room 12\nAsk for a receipt", "Pack charger", "Find passport"),
            fields.map { it.text.toString() })
        assertTrue(fields.last().isFocused)
        assertEquals(5, fields.last().selectionStart)
        assertEquals(9, fields.last().selectionEnd)
        assertEquals(listOf(true, false), page().tree().filterIsInstance<android.widget.CheckBox>().map { it.isChecked }.toList())
        tap("Save")
        until { controller.get().currentPage == null && trip() != null }
        assertTrue(trip()!!.getJSONArray("subtasks").getJSONObject(0).getBoolean("done"))
        assertEquals("Room 12\nAsk for a receipt", trip()!!.getString("notes"))
        root().tree().first { it.contentDescription == Design.searchTasks }.performClick()
        val results = page().tree().filterIsInstance<android.widget.ListView>().single()
        for (query in listOf("RECEIPT", " passport ")) {
            editorFields().single().setText(query)
            assertEquals(1, results.count)
            assertEquals(title, (results.adapter.getItem(0) as JSONObject).getString("title"))
        }
        page().dismiss()
        until { controller.get().currentPage == null }
        (root().tree().filterIsInstance<TextView>().first { it.text.toString() == title }.parent as View).performClick()
        tap("Remove Pack charger")
        tap("Remove Find passport")
        editorFields()[1].text.clear()
        tap("Cancel")
        ShadowAlertDialog.getLatestAlertDialog().getButton(android.app.AlertDialog.BUTTON_NEGATIVE).performClick()
        tap("Save")
        until { controller.get().currentPage == null && trip()?.optString("notes") == "" }
        val updated = trip()!!
        assertEquals(0, updated.optJSONArray("subtasks")?.length() ?: 0)
        controller.get().app.send(command("delete").put("target", updated.getString("id"))
            .put("version", updated.getString("version")))
        until { trip() == null }
        controller.pause().stop().destroy()
    }

    @Test
    fun rotationPreservesNestedInputsAndBackReturnsOneLevel() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        fun root() = controller.get().window.decorView
        fun page() = controller.get().currentPage!!
        fun field() = page().tree().filterIsInstance<EditText>().single()
        fun option(text: String) = page().tree().filterIsInstance<TextView>().first { it.text.toString() == text }
        until { root().tree().any { it.contentDescription == Design.addTask } }
        root().tree().first { it.contentDescription == Design.addTask }.performClick()
        field().setText("Sketch")
        option("Today · No estimate").performClick()
        option("More").performClick()
        assertTrue(option("Time estimate").isShown)
        field().setText("82")
        controller.recreate()
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals("82", field().text.toString())
        option("Set").navigateBack()
        assertEquals("Sketch", field().text.toString())
        assertTrue(option("82m").isSelected)
        page().dismiss()
        until { controller.get().currentPage == null }
        root().menu("Settings")
        (option(Design.syncDevices).parent.parent as View).performClick()
        fun inputs() = page().tree().filterIsInstance<EditText>().toList()
        inputs()[0].setText("https://sync.example.org")
        inputs()[1].setText("unsaved")
        inputs()[1].requestFocus()
        inputs()[1].setSelection(2)
        controller.recreate()
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(listOf("https://sync.example.org", "unsaved"), inputs().map { it.text.toString() })
        assertEquals(2, inputs()[1].selectionStart)
        assertTrue(inputs().none { it.isSaveEnabled })
        val sync = page()
        sync.cancel()
        ShadowAlertDialog.getLatestAlertDialog().getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
        until { controller.get().currentPage is SettingsPage }
        assertTrue(option(Design.syncDevices).isShown)
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w360dp-h780dp-xhdpi")
    fun monthCollapseFollowsBackAndCanBeReversed() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val root = controller.get().window.decorView
        val main = shadowOf(Looper.getMainLooper())
        until { root.tree().any { it.contentDescription == "Open Upcoming" } }
        root.menu("Upcoming")
        root.expandMonth()
        val tomorrow = LocalDate.now().plusDays(1).format(java.time.format.DateTimeFormatter.ofPattern("EEEE, MMMM d, uuuu"))
        root.tree().single { it.contentDescription == tomorrow }.performClick()
        main.idleFor(Duration.ofMillis(400))
        val strip = root.tree().filterIsInstance<WeekStrip>().single()
        assertFalse(strip.expanded)
        assertTrue(strip.width >= controller.get().dp(7 * Design.mobileTarget))
        assertFalse(strip.tree().filterIsInstance<TextView>().any { it.isShown && it.text == "Show dates as a list" })
        val week = strip.height
        strip.settle(true)
        main.idleFor(Duration.ofMillis(400))
        val height = strip.height
        val search = root.tree().single { it.contentDescription == Design.searchTasks }
        val location = IntArray(2).also { search.getLocationOnScreen(it) }
        val motion = BackMotion({ null }, { null }, openCalendar = { strip }, commit = {})
        try {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            fun drag(p: Float) = android.window.BackEvent(1f, 66f, p, android.window.BackEvent.EDGE_LEFT)
            motion.onBackStarted(drag(0f))
            motion.onBackProgressed(drag(.5f))
            main.idleFor(Duration.ofMillis(32))
            assertEquals((height + week) / 2f, strip.height.toFloat(), 1f)
            assertEquals(.5f, strip.progress, .01f)
            assertTrue(location.contentEquals(IntArray(2).also { search.getLocationOnScreen(it) }))
            motion.onBackCancelled()
            main.idleFor(Duration.ofMillis(400))
            assertEquals(height, strip.height)
            assertEquals(1f, strip.alpha, .01f)
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(0f)
            controller.pause().stop().destroy()
        }
    }

    @Test
    fun pagesSlideHorizontallyAndRestoreTheirParent() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val main = shadowOf(Looper.getMainLooper())
        ShadowUiAutomation.setAnimationScaleCompat(1f)
        ShadowChoreographer.setPaused(true)
        fun frames(count: Int) = repeat(count) { main.idleFor(Duration.ofMillis(16)) }
        val body = host.column()
        var dismissals = 0
        val panel = host.formPage("Options", body, dismissed = { dismissals++ })
        frames(5)
        assertTrue("Entry ${panel.translationX} / ${panel.width}", panel.translationX > 0 && panel.translationX < panel.width)
        frames(16)
        assertEquals(0f, panel.translationX, 0f)
        assertTrue(panel.rootView === host.window.decorView)
        val child = host.formPage("Details", host.column())
        frames(21)
        assertTrue(host.currentPage === child)
        assertTrue(!panel.isShown)
        assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS, panel.importantForAccessibility)
        child.slide.drag(.25f, false)
        assertTrue(panel.isShown)
        child.slide.restore()
        frames(21)
        assertTrue(!panel.isShown)
        child.cancel()
        frames(21)
        assertTrue(host.currentPage === panel && panel.isShown)
        assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO, panel.importantForAccessibility)
        panel.cancel()
        frames(5)
        assertTrue(panel.isShowing && panel.translationX > 0 && panel.translationX < panel.width)
        frames(16)
        assertTrue(!panel.isShowing && host.currentPage == null)
        assertEquals(1, dismissals)
        controller.pause().stop().destroy()
    }

    @Test
    fun countdownKeepsPartialSecondsAndStopsWhenHiddenOrPaused() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val host = activity.findViewById<ViewGroup>(android.R.id.content)
        val state = JSONObject().put("offset", 2000)
        val now = System.currentTimeMillis() + 2000
        val session = JSONObject().put("start", now - 58500).put("end", now + 1500).put("resting", false)
        val clock = SessionClock(activity, state, session)
        var ticks = 0
        clock.onTick = { ticks++ }
        host.addView(clock)
        // Drive window visibility explicitly; Robolectric has no real foreground window.
        clock.onVisibilityAggregated(true)
        val main = shadowOf(Looper.getMainLooper())
        main.idle()
        assertEquals("00:02", clock.text.toString())
        val first = ticks
        assertTrue("Countdown should be active when shown", first > 0)
        main.idleFor(Duration.ofMillis(750))
        assertEquals("00:01", clock.text.toString())
        assertEquals(first + 1, ticks)
        clock.onVisibilityAggregated(false)
        val hidden = ticks
        main.idleFor(Duration.ofSeconds(2))
        assertEquals(hidden, ticks)
        clock.onVisibilityAggregated(true)
        main.idle()
        assertEquals("00:00", clock.text.toString())
        host.removeView(clock)
        val paused = SessionClock(activity, state, session.put("pause", now + 750))
        paused.onTick = { ticks++ }
        host.addView(paused)
        paused.onVisibilityAggregated(true)
        main.idle()
        val frozen = ticks
        main.idleFor(Duration.ofSeconds(2))
        assertEquals(frozen, ticks)
        assertEquals("00:01", paused.text.toString())
        session.put("start", now).put("end", now + 3600000)
        val hour = SessionClock(activity, state, session)
        assertEquals("1:00:00", hour.text.toString())
        val belowHour = SessionClock(activity, state, session.put("pause", now + 1000))
        assertEquals("59:59", belowHour.text.toString())
        controller.pause().stop().destroy()
    }

    private fun verifyPauseAndSwitch(activity: Agenda) {
        val root = activity.window.decorView
        fun action(name: String) = root.tree().firstOrNull { it.contentDescription == name }
        until { activity.currentPage == null && action(addOn(LocalDate.now().plusDays(8))) != null }
        // The recurring draft scenario ends on the next occurrence, eight days away.
        action("Open Today")!!.selectTab()
        until { action("Start Review") != null }
        for (name in listOf("Outline", "Draft", "Research")) {
            action("Add task")!!.performClick()
            val form = activity.currentPage!!
            form.tree().filterIsInstance<EditText>().first().setText(name)
            form.tree().filterIsInstance<TextView>().first { it.text == "Save" }.performClick()
            until { activity.currentPage == null && action("Start $name") != null }
        }
        val start = action("Start Outline")!!
        val search = action(Design.searchTasks)!!
        val idle = listOf("Draft", "Research").associateWith { action("Start $it")!! }
        val tasks = activity.app.view!!.tasks().filter {
            it.getString("day") == LocalDate.now().toString() && !it.getBoolean("done")
        }.associateBy { it.getString("id") }
        val plays = root.tree().filterIsInstance<ImageButton>().filter {
            it.contentDescription?.startsWith("Start ") == true && (it.parent as? View)?.tag?.toString().orEmpty() in tasks.keys
        }.toList()
        val suggested = tasks.getValue(suggestedFocus().getString("task"))
        assertEquals(suggested.getString("id"), (plays.first().parent as View).tag)
        assertEquals(Design.featuredPlayInk(activity.dark), plays.first().imageTintList!!.defaultColor)
        assertTrue(plays.drop(1).all { it.imageTintList!!.defaultColor == Design.taskPlayInk(activity.dark) })
        for (play in plays) {
            val row = play.parent as ViewGroup
            assertEquals(activity.dp(32), row.paddingEnd + play.layoutParams.width / 2)
            assertEquals(activity.dp(28), row.paddingStart + row.getChildAt(0).layoutParams.width / 2)
            if (play === plays.first()) {
                assertEquals(Design.featuredSignal(activity.dark), playFill(play))
                assertEquals(Design.featuredField(activity.dark), (row.background as GradientDrawable).color!!.defaultColor)
                val title = row.tree().filterIsInstance<TextView>().single { it.text == suggested.getString("title") }
                assertEquals(Design.featuredInk(activity.dark), title.currentTextColor)
                val time = if (suggested.optInt("minutes") == 0) "25 min timer" else durationText(suggested.getInt("minutes"))
                assertTrue(row.tree().filterIsInstance<TextView>().any { it.text == "Up next  ·  $time" })
                assertTrue(play.layoutParams.width >= activity.dp(60))
            } else {
                assertEquals(Design.taskPlay(activity.dark), playFill(play))
                val group = row.parent as ViewGroup
                checkTaskSurface(activity, row, group.indexOfChild(row) == 0, group.indexOfChild(row) == group.childCount - 1)
                assertEquals(activity.dp(Design.mobileTarget), play.layoutParams.width)
            }
        }
        start.performClick()
        until { action(Design.backToPlan) != null }
        // Entering focus shouldn't replace all controls in the hidden agenda.
        assertTrue(start === action("Start Outline"))
        action(Design.backToPlan)!!.navigateBack()
        assertTrue(search === action(Design.searchTasks))
        // Other starts keep their active tint and change accessible name in place.
        for ((title, view) in idle) {
            assertTrue("Reused $title play control, now ${view.contentDescription}", action("Switch focus to $title") === view)
        }
        val switch = action("Switch focus to Draft")!!
        val section = (switch.parent as View).parent
        val secondRow = (section as ViewGroup).getChildAt(1)
        val params = secondRow.layoutParams as ViewGroup.MarginLayoutParams
        assertEquals(ViewGroup.LayoutParams.MATCH_PARENT, params.width)
        assertEquals(0, params.marginStart)
        assertEquals(0, params.marginEnd)
        assertEquals(activity.dp(Design.rowGap), params.topMargin)
        checkTaskSurface(activity, section.getChildAt(0), first = true, last = false)
        checkTaskSurface(activity, section.getChildAt(section.childCount - 1), first = false, last = true)
        assertTrue(root.tree().filterIsInstance<TextView>().none { it.text.endsWith(" planned") })
        assertTrue(action("Finish task") == null && action("Complete Outline") != null)
        assertEquals(Design.taskPlayInk(activity.dark), (switch as ImageButton).imageTintList!!.defaultColor)
        assertTrue(action("Pause")!!.requestFocusFromTouch())
        action("Pause")!!.performClick()
        until { action("Paused before focus · Outline") != null }
        assertTrue(action("Resume")!!.isFocused)
        assertTrue(switch === action("Switch focus to Draft"))
        assertTrue(section === (switch.parent as View).parent)
        assertTrue(secondRow.isAttachedToWindow)
        action("Resume")!!.performClick()
        until { action("Focus in · Outline") != null }
        assertTrue(action("Pause")!!.isFocused)
        assertTrue(search === action(Design.searchTasks))
        assertTrue(switch === action("Switch focus to Draft"))
        switch.performClick()
        ShadowAlertDialog.getLatestAlertDialog().getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
        until { activity.app.view?.optJSONObject("session")?.optString("title") == "Draft" }
        val id = activity.app.view!!.getJSONObject("session").getString("id")
        activity.app.send(command("stop").put("target", id))
        until { activity.app.view?.optJSONObject("session") == null }
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun startFromTodayAndLeaveFullscreenWithoutCancelling() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val root = activity.window.decorView
        fun text(value: String) =
            root.tree().filterIsInstance<TextView>().firstOrNull { it.text.toString() == value }
        fun control(name: String) = root.tree().firstOrNull { it.contentDescription == name }
        until { control("Add task") != null }
        fun quiet(view: View) {
            assertTrue(view.background !is android.graphics.drawable.RippleDrawable)
            assertTrue(!view.isSoundEffectsEnabled)
        }
        quiet(control("Add task")!!)
        control("Add task")!!.performClick()
        val form = activity.currentPage!!
        verifyKeyboardMotion(form)
        form.tree().filterIsInstance<EditText>().first().setText("Review")
        val preset = form.tree().filterIsInstance<TextView>().first { it.text == "45m" }
        assertTrue(!preset.isShown)
        form.tree().filterIsInstance<TextView>().first { it.text == "Today · No estimate" }.performClick()
        assertTrue(preset.isShown)
        quiet(preset)
        form
            .tree()
            .filterIsInstance<TextView>()
            .first { it.text.toString() == "45m" }
            .performClick()
        form
            .tree()
            .filterIsInstance<TextView>()
            .first { it.text.toString() == "Save" }
            .performClick()
        until { activity.currentPage == null && text("Up next  ·  45 min") != null }
        assertTrue(text("0 of 1 done") == null)
        quiet(control("Start Review")!!)
        control("Start Review")!!.performLongClick()
        val options = activity.currentPage!!
        assertTrue(options.tree().any { it.contentDescription == "Focus on: Review" })
        assertTrue(options.tree().filterIsInstance<EditText>().single().text.toString() == "45")
        options.dismiss()
        until { activity.currentPage == null }
        assertTrue(activity.app.view!!.isNull("session"))
        // A personal timer default must not replace the saved estimate.
        activity.focusDefault = FocusDefault.Fixed
        activity.app.listener!!.invoke(activity.app.view!!)
        assertTrue(text("Up next  ·  25 min timer")!!.isShown && text("45 min planned")!!.isShown)
        activity.focusDefault = FocusDefault.Estimate
        activity.app.listener!!.invoke(activity.app.view!!)
        assertTrue(text("Up next  ·  45 min")!!.isShown && text("45 min planned")?.isShown != true)
        control("Start Review")!!.performClick()
        until { control(Design.backToPlan) != null }
        assertTrue(text("Focus in") != null)
        control(Design.backToPlan)!!.navigateBack()
        quiet(control("Pause")!!)
        control("Pause")!!.performClick()
        until { control("Resume") != null }
        assertTrue(control(Design.backToPlan) == null)
        assertTrue(root.tree().filterIsInstance<TextView>().any {
            it.contentDescription == "Paused before focus · Review" && it.text == "Review"
        })
        control("Expand timer")!!.performClick()
        assertTrue(text("Paused before focus") != null)
        val keyguard = shadowOf(activity.getSystemService(android.app.KeyguardManager::class.java))
        shadowOf(activity).clearNextStartedActivities()
        keyguard.setKeyguardLocked(true)
        controller.pause()
        assertEquals(LockedTimer::class.java.name, shadowOf(activity).nextStartedActivity.component?.className)
        controller.resume().pause()
        assertEquals(null, shadowOf(activity).nextStartedActivity)
        keyguard.setKeyguardLocked(false)
        controller.resume()
        val timer = root.tree().filterIsInstance<PullFrame>().single { it.findViewWithTag<View>(TimerAction.Immersive) != null }
        timer.dispatchApplyWindowInsets(WindowInsets.Builder()
            .setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 40, 0, 0))
            .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, 24)).build())
        val panel = timer.getChildAt(0).tree().filterIsInstance<android.widget.ScrollView>().single()
        assertFalse(panel.clipToPadding)
        assertEquals(0, timer.paddingTop + timer.paddingBottom)
        assertEquals(40, panel.paddingTop)
        assertEquals(24, panel.paddingBottom)
        assertTrue(control("Timer view") == null)
        assertTrue(!activity.window.isNavigationBarContrastEnforced)
        control(Design.backToPlan)!!.navigateBack()
        assertTrue(!activity.window.isNavigationBarContrastEnforced)
        control("Resume")!!.performClick()
        until { control("Pause") != null }
        verifyNotificationRestore()
        control("Expand timer")!!.performClick()
        control("Timer options")!!.performClick()
        control(endKeepingTask)!!.performClick()
        until { control(Design.backToPlan) == null && control("Start Review") != null }
        assertTrue(text("Review") != null)
        root.menu("Inbox")
        control("Add to Inbox")!!.performClick()
        val inbox = activity.currentPage!!
        assertTrue(inbox.tree().any { it is TextView && it.text == "Inbox · No estimate" && it.isShown })
        val draft = inbox.tree().filterIsInstance<EditText>().first()
        draft.setText("Inbox idea")
        draft.onEditorAction(android.view.inputmethod.EditorInfo.IME_ACTION_DONE)
        until { activity.currentPage == null && control("Complete Inbox idea") != null }
        assertTrue(control("Start Inbox idea")!!.isLongClickable)
        assertTrue(control("Schedule Inbox idea for Today")!!.isClickable)
        assertTrue(root.tree().none { it.contentDescription?.startsWith("Choose date") == true })
        control("Open Today")!!.selectTab()
        val tomorrow = LocalDate.now().plusDays(1)
        val target = "Today"
        assertTrue(root.tree().none { it is WeekStrip })
        root.menu("Upcoming")
        root.expandMonth()
        fun toggleCalendar(action: String) = root.tree().single { it.contentDescription?.endsWith(", $action") == true }.performClick()
        val strip = root.tree().filterIsInstance<WeekStrip>().first()
        assertTrue(strip.isShown && strip.expanded)
        assertTrue(text(Design.showMonth) == null && text(Design.showWeek) == null)
        toggleCalendar("Show week")
        assertTrue(strip.isShown && !strip.expanded)
        toggleCalendar("Show month")
        assertTrue(strip.expanded && text(Design.showWeek) == null)
        strip.reveal(1f)
        val longDate = java.time.format.DateTimeFormatter.ofPattern("EEEE, MMMM d, uuuu")
        if (control(tomorrow.format(longDate)) == null) strip.page(true)
        control(tomorrow.format(longDate))!!.performClick()
        assertTrue(control(addOn(tomorrow)) != null)
        assertNull(text("All upcoming"))
        root.menu("Inbox")
        until { control("Schedule Inbox idea for $target") != null }
        control("Schedule Inbox idea for $target")!!.performClick()
        until { text("Added to $target") != null }
        assertTrue(text("Inbox idea") != null && text("Review") != null)
        text("Undo")!!.performClick()
        until { control("Schedule Inbox idea for $target") != null }
        root.tree().filterIsInstance<PlanDock>().single().getChildAt(0).selectTab()
        assertTrue(root.tree().none { it is WeekStrip })
        assertTrue(text("Inbox idea") == null)
        control("Complete Review")!!.performClick()
        until { text(Design.allDone) != null }
        assertTrue(control("Reopen Review") != null && control("Hide completed tasks") != null)
        assertTrue(text("All caught up") == null)
        text("Undo")!!.performClick()
        until { control("Start Review") != null }
        control("Complete Review")!!.performClick()
        until { text(Design.allDone) != null }
        until { control("Reopen Review") != null }
        control("Hide completed tasks")!!.performClick()
        assertTrue(control("Reopen Review") == null)
        control("Show completed tasks")!!.performClick()
        control("Reopen Review")!!.performClick()
        val confirm = ShadowDialog.getLatestDialog() as android.app.AlertDialog
        assertTrue(control("Start Review") == null)
        confirm.getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
        until { control("Start Review") != null }
        control("Start Review")!!.performClick()
        until { control(Design.backToPlan) != null }
        control(Design.finishTask)!!.performClick()
        until { text(Design.allDone) != null && text("Pause") == null }
        text("Undo")!!.performClick()
        until { control("Start Review") != null }
        verifyRecurringDraft(controller)
        // The Rust client owns one store for the lifetime of the test process.
        verifyPauseAndSwitch(controller.get())
        controller.pause().stop().destroy()
    }

    private fun verifyKeyboardMotion(form: PlannerPage) {
        val main = shadowOf(Looper.getMainLooper())
        main.idle()
        Shadow.extract<ShadowViewRootImpl>(form.rootView.parent).callWindowFocusChanged(true)
        main.idle()
        assertTrue(form.hasWindowFocus())
        val content = form
        val field = content.tree().filterIsInstance<EditText>().single()
        val save = content.fieldAction!!
        fun saveY(): Int {
            content.measure(
                View.MeasureSpec.makeMeasureSpec(800, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(2000, View.MeasureSpec.EXACTLY),
            )
            content.layout(0, 0, 800, 2000)
            val panel = content.getChildAt(0)
            assertTrue(panel.top > 0 && panel.height < content.height)
            return IntArray(2).also(save::getLocationInWindow)[1]
        }
        val ime = WindowInsets.Type.ime()
        fun keyboard(height: Int) = WindowInsets.Builder()
            .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, 48))
            .setVisible(WindowInsets.Type.navigationBars(), true)
            .setInsets(ime, Insets.of(0, 0, 0, height))
            .setVisible(ime, height > 0)
            .build()
        val motion = WindowInsetsAnimation(ime, null, 250)
        assertTrue(field.requestFocus())
        field.setText("Review draft")
        field.setSelection(3)
        content.dispatchApplyWindowInsets(keyboard(0))
        val lowered = saveY()
        content.dispatchApplyWindowInsets(keyboard(400))
        val raised = saveY()
        assertEquals(400 - 48, lowered - raised)
        assertTrue(field.isFocused)
        // Transient hidden insets during IME restart must not move focus to
        // the neutral frame while the keyboard is still on screen.
        content.dispatchApplyWindowInsets(keyboard(0))
        assertTrue(field.isFocused)
        content.dispatchApplyWindowInsets(keyboard(400))
        assertTrue(field.isFocused)
        assertEquals(3, field.selectionStart)
        // Android sends target insets before the first animation frame. Resize
        // with the actual keyboard position, even when Back is reversed.
        content.dispatchWindowInsetsAnimationPrepare(motion)
        content.dispatchApplyWindowInsets(keyboard(0))
        // Drive progress directly. Advancing Robolectric's looper here would
        // also replace our synthetic 800x2000 window with its real root layout.
        assertEquals(raised, saveY())
        content.dispatchWindowInsetsAnimationProgress(keyboard(240), listOf(motion))
        assertEquals(raised + 160, saveY())
        content.dispatchWindowInsetsAnimationProgress(keyboard(400), listOf(motion))
        assertEquals(raised, saveY())
        assertTrue(field.isFocused)
        assertEquals(3, field.selectionStart)
        content.dispatchWindowInsetsAnimationEnd(motion)
        // Once the simulated keyboard agrees with the hidden system IME,
        // allow a real window traversal and the deferred blur to run.
        content.dispatchApplyWindowInsets(keyboard(400))
        content.dispatchApplyWindowInsets(keyboard(0))
        assertTrue(field.isFocused)
        main.idleFor(Duration.ofMillis(Design.pressMs.toLong() + 120))
        assertTrue(!field.isFocused)
        assertEquals("Review draft", field.text.toString())
        // A slow restart can finish the old keyboard's hide before the new
        // keyboard starts animating. Keep the cursor in the transferred draft.
        content.dispatchApplyWindowInsets(keyboard(400))
        assertTrue(field.isFocused)
        assertEquals(3, field.selectionStart)
        content.endEditing()
        content.dispatchApplyWindowInsets(keyboard(0))
        content.dispatchApplyWindowInsets(keyboard(400))
        assertTrue(!field.isFocused)
    }

    private fun verifyNotificationRestore() {
        val app = RuntimeEnvironment.getApplication() as DayApp
        val manager = app.getSystemService(NotificationManager::class.java)
        shadowOf(app).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(manager).setNotificationsEnabled(true)
        val widgets = shadowOf(android.appwidget.AppWidgetManager.getInstance(app))
        val widget = widgets.createWidget(TodayWidget::class.java, R.layout.widget)
        fun timer() = widgets.getViewFor(widget).findViewById<TextView>(R.id.timer)
        val service = Robolectric.buildService(Live::class.java).create()
        val live = service.get()
        live.refresh()
        fun notification() = shadowOf(manager).getNotification(1)
        fun swipe() {
            val dismiss = shadowOf(notification().deleteIntent).savedIntent
            manager.cancel(1)
            assertTrue(notification() == null)
            live.onStartCommand(dismiss, 0, 1)
        }
        fun settle() = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
        val deadline = notification().`when`
        assertEquals(app.view!!.getJSONObject("session").getString("id"),
            shadowOf(notification().contentIntent).savedIntent.getStringExtra("showTimer"))
        swipe()
        settle()
        assertEquals(deadline, notification().`when`)
        val pause = shadowOf(notification().actions.first { it.title == "Pause" }.actionIntent)
        live.onStartCommand(pause.savedIntent, 0, 2)
        until { !app.view!!.getJSONObject("session").isNull("pause") }
        val frozen = notification().extras.getString(Notification.EXTRA_TEXT)
        val paused = timer().text.toString()
        assertEquals(View.VISIBLE, timer().visibility)
        assertTrue(frozen!!.contains(paused))
        assertEquals(app.getColor(R.color.pause_signal), timer().currentTextColor)
        swipe()
        settle()
        assertEquals(paused, timer().text.toString())
        assertEquals(frozen, notification().extras.getString(Notification.EXTRA_TEXT))
        val resume = shadowOf(notification().actions.first { it.title == "Resume" }.actionIntent)
        live.onStartCommand(resume.savedIntent, 0, 3)
        until { app.view!!.getJSONObject("session").isNull("pause") }
        assertEquals(app.getColor(R.color.focus_signal), timer().currentTextColor)
        swipe()
        service.destroy()
        settle()
        assertTrue(notification() == null)
    }

    private fun verifyRecurringDraft(
        controller: org.robolectric.android.controller.ActivityController<Agenda>
    ) {
        fun root() = controller.get().window.decorView
        fun form() = controller.get().currentPage!!
        fun View.button(name: String) =
            tree().first {
                it.contentDescription == name || (it is TextView && it.text.toString() == name)
            }
        fun choose(index: Int) {
            shadowOf(ShadowAlertDialog.getLatestAlertDialog()).clickOnItem(index)
            shadowOf(Looper.getMainLooper()).idle()
        }
        val today = LocalDate.now()
        val app = controller.get().application as DayApp
        fun review() = app.view!!.tasks().find { it.getString("title") == "Weekly review" }
        root().button("Add task").performClick()
        form().tree().filterIsInstance<EditText>().first().setText("Weekly review")
        form().button("Today · No estimate").performClick()
        form().button("45m").performClick()
        controller.recreate()
        shadowOf(Looper.getMainLooper()).idle()
        val sheet = form()
        assertTrue(sheet.button("45m").isSelected && sheet.button("45m").isShown)
        assertEquals(
            "Weekly review",
            sheet.tree().filterIsInstance<EditText>().first().text.toString(),
        )
        sheet.button("Date: Today").performClick()
        choose(1) // Tomorrow
        sheet.button("Repeat: Doesn’t repeat").performClick()
        choose(3) // Weekly
        sheet.button("Save").performClick()
        assertTrue(!sheet.button("Save").isEnabled && !sheet.button("Cancel").isEnabled)
        assertTrue(!sheet.tree().filterIsInstance<EditText>().single().isEnabled)
        until { controller.get().currentPage == null && review() != null }
        assertEquals(45, review()!!.getInt("minutes"))
        assertEquals(today.plusDays(1).toString(), review()!!.getString("day"))
        root().menu("Upcoming")
        assertEquals(null, controller.get().currentPage)
        val capture = root().tree().filterIsInstance<EditText>().single()
        // A detour through Inbox and Today preserves the chosen day.
        assertEquals(addOn(today.plusDays(1)), capture.hint)
        root().button("Open Upcoming").selectTab()
        assertTrue(capture.isShown && capture.hint == Design.addToTomorrow)
        assertTrue(root().tree().filterIsInstance<WeekStrip>().single().isShown)
        assertTrue(root().tree().none { it.contentDescription?.startsWith("Open Tomorrow,") == true })
        root().button("Complete Weekly review")
        capture.setText("Tickets")
        root().button("Save task").performClick()
        until { root().tree().any { it.contentDescription == "Complete Tickets" } && capture.text.isEmpty() }
        val tickets = app.view!!.tasks().single { it.getString("title") == "Tickets" }
        assertEquals(today.plusDays(1).toString(), tickets.getString("day"))
        controller.get().taskAction("delete", tickets)
        until { root().tree().none { it.contentDescription == "Complete Tickets" } }
        root().button("Complete Weekly review").performClick()
        until { review()?.getString("day") == today.plusDays(8).toString() }
        root().button("Undo").performClick()
        until { review()?.getString("day") == today.plusDays(1).toString() }
        root().button("Complete Weekly review").performClick()
        until { review()?.getString("day") == today.plusDays(8).toString() }
        // The selected day stays put while consulting the Inbox during a session.
        root().button("Open Today").selectTab()
        root().button("Start Review").performClick()
        until { root().tree().any { it.contentDescription == Design.backToPlan } }
        root().button("Back to plan").navigateBack()
        val session = app.view!!.getJSONObject("session").getString("id")
        root().menu("Inbox")
        root().button("Schedule Inbox idea for Today")
        root().button("Open Today").selectTab()
        assertTrue(root().button("Open Today").isSelected)
        assertEquals(session, app.view!!.getJSONObject("session").getString("id"))
        root().button("Expand timer").performClick()
        root().button("Timer options").performClick()
        root().button(endKeepingTask).performClick()
        until { app.view!!.isNull("session") }
        val overdue =
            JSONObject()
                .put("title", "Overdue task")
                .put("day", today.minusDays(1).toString())
                .put("minutes", 15)
                .put("repeat", "none")
        app.send(command("save").put("task", overdue))
        until { root().tree().any { it.contentDescription == "Start Overdue task" } }
        val heading = root().tree().filterIsInstance<TextView>().single { it.text == "Overdue · 1" }
        assertTrue(heading.isAccessibilityHeading && !heading.isClickable)
        assertEquals(controller.get().danger, heading.currentTextColor)
        val date = root().tree().filterIsInstance<TextView>().single { it.text.startsWith("Yesterday · 15 min") }
        val line = date.text as android.text.Spanned
        val span = line.getSpans(0, line.length, android.text.style.ForegroundColorSpan::class.java).single()
        assertEquals(controller.get().danger, span.foregroundColor)
        assertEquals(0, line.getSpanStart(span))
        assertEquals(Design.yesterday.length, line.getSpanEnd(span))
        root().button("Move to today: Overdue task").performClick()
        until { root().tree().none { it.contentDescription == "Move to today: Overdue task" } }
        root().button("Undo").performClick()
        until { root().tree().any { it.contentDescription == "Move to today: Overdue task" } }
        root().menu("Inbox")
        root().button("Open Today").selectTab()
        root().button("Start Overdue task")
        root().button("More options").performClick()
        assertTrue(form().tree().filterIsInstance<TextView>().any { it.text.endsWith("45m estimated") })
        form().button("Done").navigateBack()
        root().button("Complete Overdue task").performClick()
        until { root().tree().none { it.contentDescription == "Complete Overdue task" } }
        assertTrue(root().tree().filterIsInstance<TextView>().none { it.text.startsWith("Overdue ·") })
        root().button("45 min")
        // Search the open series, not its completed occurrence. A sync arriving
        // while typing must not force the user to retype or overwrite it.
        root().button(Design.searchTasks).performClick()
        val search = form()
        val query = search.tree().filterIsInstance<EditText>().single()
        query.setText("Overdue task")
        search.button(Design.noMatches)
        query.setText("  WEEKly ")
        val matches = search.tree().filterIsInstance<android.widget.ListView>().single()
        assertEquals(1, matches.count)
        query.setSelection(3, 6)
        query.clearFocus()
        controller.recreate()
        shadowOf(Looper.getMainLooper()).idle()
        val restored = form().tree().filterIsInstance<EditText>().single()
        assertEquals("  WEEKly ", restored.text.toString())
        assertEquals(3, restored.selectionStart)
        assertEquals(6, restored.selectionEnd)
        assertTrue(!restored.isFocused)
        restored.requestFocus()
        restored.onEditorAction(android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH)
        until { controller.get().currentPage == null && root().tree().any { it.contentDescription == "Complete Weekly review" } }
        (root().button("Weekly review").parent as View).performClick()
        val editor = form()
        val name = editor.tree().filterIsInstance<EditText>().single()
        name.setText("Draft review")
        editor.button("Cancel").performClick()
        ShadowAlertDialog.getLatestAlertDialog().getButton(android.app.AlertDialog.BUTTON_NEGATIVE).performClick()
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals("Draft review", name.text.toString())
        val remote = JSONObject(review()!!.toString()).put("minutes", 30)
        app.send(command("save").put("task", remote))
        until { review()?.getInt("minutes") == 30 }
        // A rejected delete belongs in the open editor and must allow recovery.
        editor.button("Delete task").performClick()
        ShadowAlertDialog.getLatestAlertDialog().getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
        until {
            editor.tree().filterIsInstance<TextView>().any {
                it.visibility == View.VISIBLE && it.text.contains("plan changed")
            }
        }
        assertTrue(name.isEnabled && editor.button("Save").isEnabled)
        assertEquals("Draft review", name.text.toString())
        editor.button("Save").performClick()
        val conflict = ShadowAlertDialog.getLatestAlertDialog()
        val copy = conflict.getButton(android.app.AlertDialog.BUTTON_POSITIVE)
        assertEquals(Design.saveCopy, copy.text.toString())
        copy.performClick()
        until { app.view!!.tasks().any { it.getString("title") == "Draft review" && it.getInt("minutes") == 45 } }
        assertEquals(30, review()!!.getInt("minutes"))
    }

    @Test
    fun nextTaskSuggestsOneTaskAndRevealsTheRestOnRequest() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val today = LocalDate.now()
        val tasks = JSONArray()
            .put(JSONObject().put("id", "overdue").put("title", "Overdue task")
                .put("day", today.minusDays(1).toString()).put("minutes", 15)
                .put("repeat", "none").put("done", false))
            .put(JSONObject().put("id", "timed").put("title", "Timed task")
                .put("day", today.toString()).put("minute", 600).put("minutes", 25)
                .put("repeat", "none").put("done", false))
            .put(JSONObject().put("id", "later").put("title", "Later task")
                .put("day", today.toString()).put("minutes", 10)
                .put("repeat", "none").put("done", false))
            .put(JSONObject().put("id", "inbox").put("title", "Inbox idea")
                .put("day", "").put("minutes", 25)
                .put("repeat", "none").put("done", false))
        val state = JSONObject().put("tasks", tasks)
        var started = ""
        val view = activity.nextTask(state, { started = it.getString("title") }, {})
        fun View.tree(): Sequence<View> = sequence {
            yield(this@tree)
            if (this@tree is android.view.ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).tree())
        }
        val nodes = view.tree().toList()
        val suggested = nodes.first { it.contentDescription?.startsWith("${Design.suggested}. Start Overdue task") == true }
        assertEquals(activity.accent, (suggested.background as GradientDrawable).color!!.defaultColor)
        assertTrue(suggested.tree().filterIsInstance<TextView>().all { it.currentTextColor == activity.paper })
        assertTrue(suggested.tree().filterIsInstance<TextView>().any { it.text == Design.startFocus })
        assertTrue(nodes.indexOf(suggested) < nodes.indexOfFirst { it is TextView && it.text == Design.continueFocus })
        val timed = nodes.filterIsInstance<TextView>().first { it.text == "Timed task" }
        fun visibleInTree(node: View): Boolean {
            var current: View? = node
            while (current != null) {
                if (current.visibility != View.VISIBLE) return false
                current = current.parent as? View
            }
            return true
        }
        assertTrue(!visibleInTree(timed))
        val toggle = nodes.filterIsInstance<TextView>().first { it.text == Design.chooseAnother }
        toggle.performClick()
        assertTrue(visibleInTree(timed))
        assertTrue(nodes.single { it.contentDescription?.startsWith("Start Timed task,") == true }.background is TaskSeparator)
        assertNull(nodes.single { it.contentDescription?.startsWith("Start Later task,") == true }.background)
        assertEquals(Design.hideOtherTasks, toggle.text.toString())
        toggle.performClick()
        assertTrue(!visibleInTree(timed))
        assertEquals(Design.chooseAnother, toggle.text.toString())
        suggested.performClick()
        assertEquals("Overdue task", started)
        controller.pause().stop().destroy()
    }

    @Test
    fun deskFitsNarrowScreensAndSettlesWithOrWithoutMotion() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val main = shadowOf(Looper.getMainLooper())
        ShadowChoreographer.setPaused(true)
        try {
            for (enabled in listOf(true, false)) {
                ShadowUiAutomation.setAnimationScaleCompat(if (enabled) 1f else 0f)
                for (finished in listOf(false, true)) {
                    val desk = Desk(activity, finished)
                    val width = activity.dp(280)
                    desk.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.AT_MOST), 0)
                    assertEquals(width, desk.measuredWidth)
                    assertEquals(width * 3 / 10, desk.measuredHeight)
                    desk.layout(0, 0, width, desk.measuredHeight)
                    assertEquals(4, desk.childCount)
                    val head = desk.getChildAt(1)
                    val accent = desk.getChildAt(3)
                    if (enabled) {
                        assertTrue(head.rotation != 0f)
                        assertEquals(0f, accent.scaleX, 0f)
                        repeat(180) { main.idleFor(Duration.ofMillis(16)) }
                    }
                    assertEquals("finished=$finished, enabled=$enabled", 0f, head.rotation, .01f)
                    assertEquals(1f, accent.scaleX, .01f)
                    assertEquals(1f, desk.getChildAt(2).scaleY, .01f)
                }
            }
        } finally {
            ShadowUiAutomation.setAnimationScaleCompat(1f)
            controller.pause().stop().destroy()
        }
    }

    @Test
    fun moveToTodayUndoRestoresMonthlyAnchorAndRejectsNewerVersions() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val app = controller.get().app
        val today = LocalDate.now()
        val february = today.minusYears(1).withDayOfMonth(1).withMonth(3).minusDays(1)
        val name = "Close monthly accounts"
        fun current() = app.view?.tasks()?.find { it.getString("title") == name }
        until { app.view != null }
        val item = JSONObject().put("title", name).put("day", february.toString())
            .put("minutes", 15).put("repeat", "monthly").put("anchor", 31)
        app.send(command("save").put("task", item))
        until { current() != null }
        fun move(): JSONObject {
            var restore: JSONObject? = null
            app.scheduleToday(current()!!) { restore = it }
            until { restore != null }
            assertEquals(today.toString(), current()!!.getString("day"))
            val undo = checkNotNull(restore)
            assertTrue(undo.getBoolean("restoreAnchor"))
            assertEquals(31, undo.getJSONObject("task").getInt("anchor"))
            assertEquals(current()!!.getString("version"), undo.getJSONObject("task").getString("version"))
            return undo
        }
        app.send(move())
        until { current()!!.getString("day") == february.toString() }
        assertEquals(31, current()!!.getInt("anchor"))
        val stale = move()
        app.send(command("save").put("task", JSONObject(current().toString()).put("minutes", 45)))
        until { current()!!.getInt("minutes") == 45 }
        var rejected = false
        app.send(stale, failure = { rejected = true })
        until { rejected }
        assertEquals(45, current()!!.getInt("minutes"))
        assertEquals(today.toString(), current()!!.getString("day"))
        controller.get().taskAction("delete", current()!!)
        until { current() == null }
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w390dp-h774dp-mdpi")
    fun completedDayKeepsArtworkAboveExpandedHistory() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val activity = controller.get()
        val app = activity.application as DayApp
        val root = activity.window.decorView
        val today = LocalDate.now().toString()
        fun text(value: String) =
            root.tree().filterIsInstance<TextView>().firstOrNull { it.text.toString() == value }
        fun openToday() = app.view!!.tasks().filter {
            !it.getBoolean("done") && it.getString("day").let { day -> day.isNotEmpty() && day <= today }
        }
        until { app.view != null && root.tree().any { it.contentDescription == "Add task" } }
        // Other cases share the native store in this process. Finish their open
        // work first so this day can reach its all-done state deterministically.
        app.view?.optJSONObject("session")?.let {
            app.send(command("stop").put("target", it.getString("id")))
            until { app.view?.optJSONObject("session") == null }
        }
        for (task in openToday()) {
            app.send(
                command("done").put("target", task.getString("id"))
                    .put("version", task.getString("version"))
            )
        }
        until { openToday().isEmpty() }
        app.send(
            command("save").put(
                "task",
                JSONObject().put("title", "Only task").put("day", today)
                    .put("minutes", 25).put("repeat", "none"),
            )
        )
        until { root.tree().any { it.contentDescription == "Complete Only task" } }
        root.tree().first { it.contentDescription == "Complete Only task" }.performClick()
        until { text(Design.allDone) != null }
        val desk = root.tree().filterIsInstance<Desk>().single()
        val views = root.tree().toList()
        val order = listOf(desk, text(Design.allDone)!!, text("Completed")!!, text("Only task")!!).map(views::indexOf)
        assertTrue(order.zipWithNext().all { (a, b) -> a < b })
        assertTrue(root.tree().any { it.contentDescription == "Reopen Only task" })
        root.tree().first { it.contentDescription == "Hide completed tasks" }.performClick()
        app.listener!!.invoke(app.view!!)
        root.menu("Inbox")
        root.menu("Today")
        assertTrue(text(Design.allDone) != null && text("Only task") == null)
        root.tree().first { it.contentDescription == "Show completed tasks" }.performClick()
        assertTrue(text("Only task") != null && root.tree().filterIsInstance<Desk>().single() === desk)
        root.tree().first { it.contentDescription == "Hide completed tasks" }.performClick()
        controller.recreate()
        fun current() = controller.get().window.decorView.tree()
        until { current().any { it.contentDescription == "Show completed tasks" } }
        assertTrue(current().none { it.contentDescription == "Reopen Only task" })
        controller.pause().stop().destroy()
        val fresh = Robolectric.buildActivity(Agenda::class.java).setup()
        until { fresh.get().window.decorView.tree().any { it.contentDescription == "Reopen Only task" } }
        fresh.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w640dp-h320dp-land-mdpi")
    fun onlyRemainingMixedWorkNeedsSectionHeadingsAndUpNextComesFirst() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val app = host.app
        val root = host.window.decorView
        until { app.view != null }
        val before = app.view!!
        val today = LocalDate.now().toString()
        fun task(name: String, timed: Boolean) = JSONObject()
            .put("id", name).put("title", name).put("day", today).put("version", "1")
            .put("minute", if (timed) 600 else JSONObject.NULL).put("minutes", 30)
            .put("done", false).put("repeat", "none")
        fun render(vararg tasks: JSONObject): List<String> {
            val state = JSONObject(before.toString()).put("tasks", JSONArray(tasks.toList()))
                .put("session", JSONObject.NULL).put("breakPrompt", JSONObject.NULL)
            app.view = state
            app.listener!!.invoke(state)
            return root.tree().filterIsInstance<TextView>().filter { it.isShown }.map { it.text.toString() }.toList()
        }
        try {
            val first = task("First", true)
            val scheduled = task("Scheduled", true)
            val loose = task("Flexible", false)
            val oneGroup = render(first, loose)
            assertTrue(oneGroup.none { it == "Schedule" || it == "Anytime" })
            val mixed = render(first, scheduled, loose)
            assertTrue("Schedule" in mixed && "Anytime" in mixed)
            assertTrue(mixed.indexOfFirst { it.startsWith("Up next") } in 0 until mixed.indexOf("First"))
            assertTrue(render(first, scheduled).none { it == "Schedule" || it == "Anytime" })
        } finally {
            app.view = before
            controller.pause().stop().destroy()
        }
    }
}
