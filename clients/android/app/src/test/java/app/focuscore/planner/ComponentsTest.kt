package app.focuscore.planner

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.time.LocalDate
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w320dp-h640dp-mdpi")
class ComponentsTest {
    private fun View.place(width: Int) {
        measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
        layout(0, 0, measuredWidth, measuredHeight)
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun editorTitleCentersBetweenUnequalActionsAndStacksOnNarrowScreens() {
        with(Robolectric.buildActivity(Agenda::class.java).get()) {
            val cancel = textButton("Cancel") {}.apply { pad(3, 5) }
            val save = primaryButton("Save") {}
            val bar = formHeader("Capture a thought", cancel, save)
            val heading = bar.getChildAt(0) as TextView
            val actions = cancel.parent as View
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                bar.layoutDirection = direction
                for (width in listOf(390, 280, 390)) {
                    bar.place(dp(width))
                    assertEquals(bar.width.toFloat(), (heading.left + heading.right).toFloat(), 1f)
                    assertTrue(cancel.width >= dp(48) && save.width >= dp(48))
                    if (width == 280) assertTrue(heading.bottom <= actions.top)
                    else {
                        assertTrue(heading.top in actions.top until actions.bottom)
                        assertTrue(heading.left >= bar.paddingLeft + maxOf(cancel.width, save.width) + dp(8))
                    }
                }
            }
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun enlargedCheckTracksTheFirstTitleLineBelowTheCaption() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            with(Robolectric.buildActivity(Agenda::class.java).get()) {
                val title = label("Team meeting", Design.mobileTaskTitle)
                val check = View(this)
                val body = taskBody("Team meeting", false, true) {}.apply {
                    add(label("Up next\n45 min", Design.metadata))
                    add(title)
                }
                val line = taskLine(title).apply {
                    square(check, Design.mobileTarget)
                    add(body, 1f)
                }
                line.place(dp(240))
                assertTrue(title.lineCount > 1)
                assertEquals(body.top + title.top + title.layout.getLineBottom(0) / 2, check.top + check.height / 2)
                val task = JSONObject().put("minutes", 60).put("repeat", "daily")
                assertEquals("1 hr · Daily", taskDetails(task, false))
                assertTrue(taskDetails(task.put("minute", 720), false).contains("–"))
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun wrappedInboxPromptGrowsBothCaptureSurfaces() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            val capture = CaptureBar(host) { _, _ -> }
            capture.bind("", Design.addToInbox, active = false, allowFocus = true)
            val entry = capture.field.parent as LinearLayout
            val timer = (entry.parent as LinearLayout).getChildAt(1) as LinearLayout
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                capture.root.layoutDirection = direction
                capture.root.place(host.dp(320))
                assertEquals(entry.height, timer.height)
                assertTrue(entry.height > host.dp(48))
                assertEquals(host.dp(48), timer.getChildAt(0).width)
                assertEquals(host.dp(48), timer.getChildAt(1).width)
                assertEquals(host.dp(8), maxOf(entry.left, timer.left) - minOf(entry.right, timer.right))
                assertEquals(Design.addToInbox, capture.field.hint)
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w375dp-h817dp-night-307dpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun fieldTaskAndCalendarShareTheFocusStrokeAndRespectIncreasedContrast() {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        val key = "high_text_contrast_enabled"
        val resolver = host.contentResolver
        val saved = android.provider.Settings.Secure.getString(resolver, key)
        try {
            for (high in listOf(false, true, false)) {
                android.provider.Settings.Secure.putInt(resolver, key, if (high) 1 else 0)
                val color = if (high) host.accent else host.focusBorder
                val stroke = host.dp(if (high) 2 else 1)
                fun check(drawable: android.graphics.drawable.Drawable, inset: Int, fill: Int = Color.TRANSPARENT) {
                    val size = host.dp(Design.mobileTarget)
                    val image = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                    drawable.setBounds(0, 0, size, size)
                    drawable.draw(Canvas(image))
                    val start = host.dp(inset)
                    for (x in 0..start + stroke) {
                        val expected = if (x in start until start + stroke) color else fill
                        assertEquals("high=$high x=$x", expected, image.getPixel(x, size / 2))
                    }
                }
                val field = host.field("Name")
                assertTrue(field.requestFocus())
                check(field.background, 0, host.paper)
                val body = host.taskBody("Read", preview = false, dense = false) {}
                // Detached controls have no window to switch out of touch mode.
                body.isFocusableInTouchMode = true
                assertTrue(body.requestFocus())
                check(body.foreground, 0)
                check(host.focusOutline(host.accent, Design.cardRadius), 3)
                val day = LocalDate.now()
                val calendar = WeekStrip(host, day, emptySet(), false, {}, day, {}) {}
                calendar.place(7 * host.dp(Design.mobileTarget))
                calendar.touchables.single { it.isSelected }.isFocusableInTouchMode = true
                assertTrue(calendar.focusSelection())
                check(calendar.findFocus().foreground, 3)
            }
        } finally {
            android.provider.Settings.Secure.putString(resolver, key, saved)
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w375dp-h817dp-night-307dpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun taskSurfaceKeepsItsFillToTheEdgeAndRoundsTheLastRowOnReuse() {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        with(host) {
            val title = label("Read", Design.mobileTaskTitle)
            val task = row().apply {
                pad(4)
                square(View(host), Design.mobileTarget)
                add(taskBody("Read", preview = false, dense = true) {}.apply { add(title) }, 1f)
                minimumHeight = taskRowHeight(false)
            }
            val width = dp(320 - 2 * Design.mobileGutter)
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                task.layoutDirection = direction
                task.background = taskSurface(first = true, last = false)
                task.place(width)
                assertEquals(taskRowHeight(false), task.height)
                val image = Bitmap.createBitmap(width, task.height, Bitmap.Config.ARGB_8888)
                task.draw(Canvas(image))
                val field = Design.taskField(dark)
                assertEquals(Color.TRANSPARENT, image.getPixel(0, 0))
                assertEquals(field, image.getPixel(0, task.height / 2))
                for (x in dp(Design.rowInner) until width - dp(Design.rowInner)) {
                    for (i in 1..task.paddingBottom) assertEquals(field, image.getPixel(x, task.height - i))
                }
                task.background = taskSurface(first = true, last = true)
                task.place(width)
                image.eraseColor(Color.TRANSPARENT)
                task.draw(Canvas(image))
                assertEquals(field, image.getPixel(width / 2, task.height - 1))
                assertEquals(Color.TRANSPARENT, image.getPixel(0, task.height - 1))
                assertEquals(taskRowHeight(false), task.height)
            }
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w320dp-h700dp-night-xhdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun regularMetadataWrapsBetweenPhrasesOnlyWhenTheRowIsNarrow() {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        val summary = "Yesterday · 1 hr · Daily"
        val spoken = "Overdue · Dec 30, 2026 · 1 hr · Daily"
        val metadata = TaskMetadata(host).apply { contentDescription = spoken; bind(summary) }
        val slot = host.column().apply { addView(metadata, LinearLayout.LayoutParams(-1, -2)) }
        // The overdue actions leave 116dp on a 320dp phone and 171dp at 375dp.
        for (width in listOf(171, 116, 171)) {
            slot.place(host.dp(width))
            val expected = if (width == 116) "Yesterday\n1 hr · Daily" else summary
            assertEquals(expected, metadata.text.toString())
            assertEquals(expected.lines().size, metadata.lineCount)
            assertEquals(spoken, metadata.contentDescription)
            assertTrue(metadata.layout.height <= metadata.height)
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w320dp-h700dp-night-xhdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun enlargedMetadataWrapsAtPhrasesAndPreservesTheSpokenDateAndColor() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            val spoken = "Overdue · Dec 30, 2026 · 1 hr · Daily"
            val summary = android.text.SpannableString("Yesterday · 1 hr · Daily").apply {
                setSpan(android.text.style.ForegroundColorSpan(host.danger), 0, "Yesterday".length,
                    android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            val metadata = TaskMetadata(host).apply { contentDescription = spoken }
            val slot = host.column().apply { addView(metadata, LinearLayout.LayoutParams(-1, -2)) }
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                slot.layoutDirection = direction
                metadata.bind(summary)
                for (width in listOf(164, 420, 164)) {
                    slot.place(host.dp(width))
                    val expected = if (width == 164) "Yesterday\n1 hr · Daily" else summary.toString()
                    assertEquals(expected, metadata.text.toString())
                    assertEquals(expected.lines().size, metadata.lineCount)
                    assertEquals(spoken, metadata.contentDescription)
                    val styled = metadata.text as android.text.Spanned
                    val span = styled.getSpans(0, styled.length, android.text.style.ForegroundColorSpan::class.java).single()
                    assertEquals(host.danger, span.foregroundColor)
                    assertEquals("Yesterday".length, styled.getSpanEnd(span))
                    assertTrue(metadata.layout.height <= metadata.height)
                }
                metadata.bind("1 hr 45 min planned · Daily")
                slot.place(host.dp(116))
                val layout = metadata.layout
                val lines = (0 until layout.lineCount).map { line ->
                    assertEquals(0, layout.getEllipsisCount(line))
                    assertTrue(layout.getLineMax(line) <= layout.width + 1)
                    metadata.text.substring(layout.getLineStart(line), layout.getLineEnd(line)).trim().replace('\u00a0', ' ')
                }
                assertTrue(lines.any { "1 hr" in it } && lines.any { "45 min" in it })
                assertTrue(lines.none { it.startsWith('·') || it.endsWith('·') })
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w375dp-h817dp-night-307dpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun featuredTaskHistoryWrapsAsAWholeAndKeepsBothAccessibleReadings() {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        val details = host.label("Daily", Design.metadata).apply { contentDescription = "25 min · Daily" }
        val work = host.label("", Design.metadata)
        work.bindWork(JSONObject().put("displayMs", 12000), JSONObject(), null)
        val history = TaskHistory(host, details, work)
        val dot = history.getChildAt(1)
        for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
            history.layoutDirection = direction
            history.featured = true
            for (width in listOf(210, 118, 210)) {
                history.place(host.dp(width))
                assertEquals("25 min · Daily", details.contentDescription)
                assertEquals("Focused 00:12", work.text.toString())
                assertEquals(1, work.lineCount)
                if (width == 118) {
                    assertTrue(work.top > details.bottom)
                    assertEquals(View.GONE, dot.visibility)
                } else {
                    assertEquals(details.top + details.baseline, work.top + work.baseline)
                    assertEquals(View.VISIBLE, dot.visibility)
                    assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO, dot.importantForAccessibility)
                    assertTrue(work.left >= details.right || work.right <= details.left)
                }
            }
            history.featured = false
            history.place(host.dp(210))
            assertEquals(host.dp(4), work.top - details.bottom)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun featuredAndWeekCaptionsWrapAtTheSeparatorAndRejoin() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            val upNext = PairedCaption(host, host.accent).apply {
                paint.isFakeBoldText = true
                bind(Design.nextUp, " · ", "25m")
            }
            val range = PairedCaption(host, host.muted).apply {
                bind("Dec 27, 2026", " – ", "Jan 2, 2027", "\n– ")
            }
            // TextView needs layout params when it changes text after its first
            // layout. Measure each caption in the same kind of column as the app.
            fun slot(caption: TextView) = with(host) { column().apply { add(caption) } }
            val taskSlot = slot(upNext)
            val rangeSlot = slot(range)
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                taskSlot.layoutDirection = direction
                rangeSlot.layoutDirection = direction
                taskSlot.place(host.dp(140))
                assertEquals("Up next\n25m", upNext.text.toString())
                assertEquals(2, upNext.lineCount)
                rangeSlot.place(host.dp(240))
                assertEquals("Dec 27, 2026\n– Jan 2, 2027", range.text.toString())
                assertEquals(2, range.lineCount)
                taskSlot.place(host.dp(360))
                rangeSlot.place(host.dp(600))
                assertEquals("Up next · 25m", upNext.text.toString())
                assertEquals("Dec 27, 2026 – Jan 2, 2027", range.text.toString())
                assertEquals(1, range.lineCount)
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun upcomingHeadingWrapsTheWholeNewYearDateAndKeepsOneTarget() {
        val original = RuntimeEnvironment.getFontScale()
        val tomorrow = LocalDate.of(2027, 1, 1)
        val task = JSONObject().put("id", "read").put("version", "1").put("title", "Read a chapter")
            .put("day", tomorrow.toString()).put("done", false).put("repeat", "none").put("minutes", 0)
        try {
            for (scale in listOf(1f, 2f)) {
                RuntimeEnvironment.setFontScale(scale)
                val host = Robolectric.buildActivity(Agenda::class.java).get()
                var opened: LocalDate? = null
                val list = UpcomingList(host) { date, id ->
                    assertEquals(null, id)
                    opened = date
                }
                list.bind(listOf(task), today = tomorrow.minusDays(1))
                val row = list.body.findViewWithTag<LinearLayout>("tomorrow")
                val label = row.getChildAt(0) as TextView
                val chevron = row.getChildAt(1) as ImageView
                for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                    list.body.layoutDirection = direction
                    for (width in listOf(320, 480, 320)) {
                        val slot = host.dp(width - 2 * Design.mobileGutter)
                        list.body.place(slot)
                        val dateLine = if (width == 320 && scale == 2f) 1 else 0
                        val layout = label.layout
                        assertEquals(dateLine + 1, label.lineCount)
                        assertEquals(dateLine, layout.getLineForOffset(label.text.indexOf("Jan")))
                        assertEquals(dateLine, layout.getLineForOffset(label.length() - 1))
                        assertEquals(0, layout.getEllipsisCount(dateLine))
                        assertTrue(layout.getLineMax(dateLine) <= layout.width + 1)
                        assertTrue(layout.height <= label.height && label.bottom <= row.height)
                        assertEquals(slot, row.width)
                        assertTrue(row.height >= host.dp(Design.mobileTarget))
                        assertTrue(row.isClickable && row.isFocusable && row.isAccessibilityHeading)
                        assertEquals(Button::class.java.name, row.createAccessibilityNodeInfo().className)
                        assertEquals("Open Tomorrow, Jan 1, 2027, 1 task", row.contentDescription)
                        assertEquals(host.dp(Design.mobileIcon), chevron.width)
                        assertTrue(chevron.drawable != null && !chevron.isClickable && !chevron.isFocusable)
                        assertTrue(chevron.left >= label.right || chevron.right <= label.left)
                        val center = row.paddingTop + row.height - row.paddingBottom
                        assertTrue(kotlin.math.abs(chevron.top + chevron.bottom - center) <= 1)
                        assertTrue(kotlin.math.abs(chevron.top + chevron.bottom - label.top - label.bottom) <= 1)
                        val taskRow = list.body.findViewWithTag<DetailRow>(tomorrow to "read")
                        val group = taskRow.parent as LinearLayout
                        assertEquals(row.bottom, group.top + taskRow.top)
                        assertTrue(taskRow.height >= host.dp(Design.mobileTarget))
                        if (scale == 1f) {
                            assertEquals(row.paddingTop, row.paddingBottom)
                            assertEquals(host.taskRowHeight(false), taskRow.height)
                            assertEquals(host.dp(20), taskRow.paddingTop + taskRow.paddingBottom)
                            assertEquals(taskRow.paddingTop, taskRow.paddingBottom)
                        }
                    }
                }
                row.performClick()
                assertEquals(tomorrow, opened)
                if (scale == 1f) {
                    val estimated = JSONObject(task.toString()).put("version", "2").put("minutes", 60)
                    list.bind(listOf(estimated), today = tomorrow.minusDays(1))
                    list.body.place(host.dp(360 - 2 * Design.mobileGutter))
                    val first = list.body.findViewWithTag<DetailRow>(tomorrow to "read")
                    assertEquals(host.dp(66), first.height)
                    assertEquals(host.taskRowHeight(true), first.minimumHeight)
                    assertEquals(host.dp(20), first.paddingTop + first.paddingBottom)
                }
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun dateListActionWrapsBelowTheGridUntilEachDayHasAFullTarget() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            for (scale in listOf(1f, 2f)) {
                RuntimeEnvironment.setFontScale(scale)
                val host = Robolectric.buildActivity(Agenda::class.java).get()
                for (open in listOf(false, true)) {
                    val strip = WeekStrip(host, LocalDate.of(2027, 1, 1), emptySet(), open, {}, null, {}) {}
                    val button = strip.getChildAt(strip.childCount - 1) as TextView
                    for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                        strip.layoutDirection = direction
                        strip.place(host.dp(320 - 2 * Design.mobileGutter))
                        assertEquals(View.VISIBLE, button.visibility)
                        assertEquals("Show dates as a list", button.text.toString())
                        assertEquals(Button::class.java.name, button.createAccessibilityNodeInfo().className)
                        assertTrue(button.isClickable && button.isFocusable)
                        assertTrue(button.width >= host.dp(48) && button.height >= host.dp(48))
                        assertTrue(button.top >= strip.getChildAt(1).bottom && button.bottom <= strip.height)
                        assertEquals(host.dp(Design.mobileIcon), button.compoundDrawablesRelative[0]!!.intrinsicWidth)
                        assertEquals(if (scale == 2f) 2 else 1, button.lineCount)
                        assertEquals(button.length(), button.layout.getLineEnd(button.lineCount - 1))
                        assertTrue(button.layout.height <= button.height - button.paddingTop - button.paddingBottom)
                        for (line in 0 until button.lineCount) {
                            assertEquals(0, button.layout.getEllipsisCount(line))
                            assertTrue(button.layout.getLineMax(line) <= button.layout.width + 1)
                        }
                        strip.place(7 * host.dp(Design.mobileTarget))
                        assertEquals(View.GONE, button.visibility)
                    }
                }
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w360dp-h780dp-xhdpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun tomorrowShowsTheNewYearOnOneLine() {
        val host = Robolectric.buildActivity(Agenda::class.java).get()
        val today = LocalDate.of(2026, 12, 31)
        val stamp = host.selectedDateRow(today.plusDays(1), today)
        val heading = host.column().apply { addView(stamp, LinearLayout.LayoutParams(-1, -2)) }
        heading.place(host.dp(360 - 2 * Design.mobileGutter))
        assertEquals("Tomorrow, Jan 1, 2027", stamp.text.toString())
        assertEquals(1, stamp.lineCount)
        assertEquals(stamp.text.toString(), stamp.contentDescription.toString())
        val styled = stamp.text as android.text.Spanned
        val weekday = styled.getSpans(0, styled.length, android.text.style.StyleSpan::class.java).single()
        val date = styled.getSpans(0, styled.length, android.text.style.ForegroundColorSpan::class.java).single()
        assertEquals(android.graphics.Typeface.BOLD, weekday.style)
        assertEquals(host.muted, date.foregroundColor)
        assertEquals(stamp.text.indexOf("Jan"), styled.getSpanStart(date))
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun selectedDateKeepsTheDayWithItsMonthAndYearAtLargeType() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            val dates = listOf(LocalDate.of(2026, 12, 27) to "Dec 27", LocalDate.of(2027, 1, 17) to "Jan 17, 2027")
            for ((date, detail) in dates) {
                val stamp = host.selectedDateRow(date, LocalDate.of(2026, 12, 1))
                val heading = host.column().apply { addView(stamp, LinearLayout.LayoutParams(-1, -2)) }
                for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                    heading.layoutDirection = direction
                    heading.place(host.dp(320 - 2 * Design.mobileGutter))
                    assertEquals("Sun, $detail", stamp.contentDescription.toString())
                    assertTrue(stamp.isAccessibilityHeading)
                    val first = stamp.text.indexOf(detail)
                    assertTrue(first >= 0)
                    assertEquals(stamp.layout.getLineForOffset(first), stamp.layout.getLineForOffset(stamp.length() - 1))
                    assertFalse(stamp.isClickable)
                    heading.place(stamp.paint.measureText(detail).toInt() + host.dp(3))
                    assertEquals("Sun,\n$detail", stamp.text.toString())
                    assertEquals(2, stamp.lineCount)
                    heading.place(host.dp(600))
                    assertEquals("Sun, $detail", stamp.text.toString())
                    assertEquals(1, stamp.lineCount)
                }
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun durationPreviewGroupsFocusAndBreaksAndRejoinsOnResize() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            val preview = PairedCaption(host, host.muted).apply {
                gravity = android.view.Gravity.CENTER
                if (android.os.Build.VERSION.SDK_INT >= 29)
                    breakStrategy = android.graphics.text.LineBreaker.BREAK_STRATEGY_BALANCED
                setPadding(0, host.dp(4), 0, host.dp(4))
            }
            val slot = with(host) { column().apply { add(preview) } }
            val narrow = host.dp(320 - 2 * Design.mobileGutter)
            // Toggle Skip breaks twice at the same width and height. Android
            // can update the existing text layout without measuring again.
            preview.bindFocusPreview(1440, 5, false)
            slot.place(narrow)
            for ((rest, detail) in listOf(0 to "No breaks", 5 to "5 min break after")) {
                preview.bindFocusPreview(1440, rest, false)
                assertEquals("1440 min focus\n$detail", preview.text.toString())
                slot.place(narrow)
                val layout = preview.layout
                assertEquals(2, layout.lineCount)
                assertEquals("1440 min focus", layout.text.substring(0, layout.getLineEnd(0)).trimEnd())
                assertEquals(detail, layout.text.substring(layout.getLineStart(1)))
            }
            fun check(minutes: Int, rest: Int, intervals: Boolean, expected: String) {
                preview.bindFocusPreview(minutes, rest, intervals)
                slot.place(narrow)
                assertEquals("$minutes min focus\n$expected", preview.text.toString())
                if (!expected.contains('\n')) assertEquals(2, preview.lineCount)
                slot.place(host.dp(900))
                assertEquals("$minutes min focus · $expected", preview.text.toString())
                assertEquals(if (expected.contains('\n')) 2 else 1, preview.lineCount)
            }
            check(1440, 5, false, "5 min break after")
            check(1440, 0, true, "No breaks")
            check(30, 5, true, "5 min break after")
            val instructions = "of 5 min along the way\nFocus resumes automatically. Final break: 5 min."
            check(45, 5, true, "1 break $instructions")
            check(67, 5, true, "2 breaks $instructions")
            preview.bind("No time limit")
            slot.place(host.dp(284))
            assertEquals("No time limit", preview.text.toString())
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class, qualifiers = "w375dp-h817dp-night-307dpi")
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun busyDotsShareOneBaselineBelowTodaysRingAtBothTextSizes() {
        val original = RuntimeEnvironment.getFontScale()
        val today = LocalDate.now()
        val busy = (-6L..6L).map { today.plusDays(it).toString() }.toSet()
        try {
            for (scale in listOf(1f, 2f)) {
                RuntimeEnvironment.setFontScale(scale)
                val host = Robolectric.buildActivity(Agenda::class.java).get()
                val strip = WeekStrip(host, today, busy, false, {}, null, {}) {}
                strip.place(host.dp(375 - 22))
                val grid = (strip.getChildAt(1) as android.view.ViewGroup).getChildAt(0) as android.view.ViewGroup
                val week = grid.getChildAt(0) as android.view.ViewGroup
                for (i in 0 until week.childCount) {
                    val cell = week.getChildAt(i)
                    val bitmap = Bitmap.createBitmap(cell.width, cell.height, Bitmap.Config.ARGB_8888)
                    cell.draw(Canvas(bitmap))
                    val top = cell.height - host.dp(2) - host.dp(Design.dayDot)
                    assertTrue(Color.alpha(bitmap.getPixel(cell.width / 2, top + host.dp(2))) == 255)
                    for (y in top - host.dp(3) until top) for (x in 0 until cell.width) {
                        assertEquals("Day $i at $scale×, ($x,$y)", Color.TRANSPARENT, bitmap.getPixel(x, y))
                    }
                }
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun enlargedCalendarReservesSpaceForTwoDigitsAndTheBusyDot() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            val date = LocalDate.of(2026, 12, 30)
            var chosen: LocalDate? = null
            val strip = WeekStrip(host, date, setOf(date.toString()), false, {}, null, {}) { chosen = it }
            val grid = (strip.getChildAt(1) as android.view.ViewGroup).getChildAt(0) as android.view.ViewGroup
            val week = grid.getChildAt(0) as android.view.ViewGroup
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                strip.layoutDirection = direction
                strip.place(host.dp(320 - 2 * Design.mobileGutter))
                val cells = (0..6).map { week.getChildAt(it) as TextView }
                val busy = cells.single { it.text.toString() == "30" }
                assertEquals("Has open tasks", busy.stateDescription)
                assertTrue(busy.textSize > host.dp(Design.dayNumber))
                assertTrue(busy.paddingBottom >= host.dp(Design.dayDot + 2))
                assertTrue(cells.all { it.height >= host.dp(48) && it.lineCount == 1 &&
                    it.paint.measureText(it.text.toString()) <= it.width - host.dp(12) })
                assertEquals(7, cells.map { it.left }.distinct().size)
                busy.performClick()
                assertEquals(date, chosen)
                val list = strip.getChildAt(2)
                assertTrue(list.visibility == View.VISIBLE && list.height >= host.dp(48))
                strip.place(host.dp(7 * Design.mobileTarget))
                assertEquals(View.GONE, list.visibility)
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun timerDetailWrapsBetweenClausesAndRejoinsAtFullWidth() {
        val original = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val host = Robolectric.buildActivity(Agenda::class.java).get()
            val now = System.currentTimeMillis()
            val session = JSONObject().put("task", "sketch").put("resting", false).put("rest", 15)
                .put("start", now).put("end", now + 90 * 60000).put("keepOpen", true)
            val state = JSONObject().put("offset", 0)
            val phase = host.phaseDetail(state, session)
            for (direction in listOf(View.LAYOUT_DIRECTION_LTR, View.LAYOUT_DIRECTION_RTL)) {
                val timer = host.focusLayout(state, session, Design.backToPlan, {}, title = "Sketch") {}
                timer.layoutDirection = direction
                val caption = timer.findViewWithTag<TextView>("session-detail")
                for (width in listOf(320, 680, 320)) {
                    timer.measure(View.MeasureSpec.makeMeasureSpec(host.dp(width), View.MeasureSpec.EXACTLY),
                        View.MeasureSpec.makeMeasureSpec(host.dp(640), View.MeasureSpec.EXACTLY))
                    timer.layout(0, 0, timer.measuredWidth, timer.measuredHeight)
                    if (width == 320) {
                        assertEquals("$phase\nTask stays open", caption.text.toString())
                        val last = caption.layout.getLineStart(caption.lineCount - 1)
                        assertEquals("Task stays open", caption.text.substring(last))
                    } else {
                        assertEquals("$phase · Task stays open", caption.text.toString())
                        assertEquals(1, caption.lineCount)
                    }
                }
            }
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    @Config(application = android.app.Application::class)
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun durationScalesWithoutShrinkingOrClippingFourDigits() {
        val original = RuntimeEnvironment.getFontScale()
        val previous = mutableMapOf<Int, Float>()
        try {
            for (scale in listOf(1f, 1.25f, 1.26f, 1.3f, 1.5f, 1.8f, 2f)) {
                RuntimeEnvironment.setFontScale(scale)
                val host = Robolectric.buildActivity(Agenda::class.java).get()
                with(host) {
                    val input = field("Min", "1440").apply { background = null; pad(0, 2) }
                    val less = iconButton(R.drawable.minus, "Subtract 5 minutes") {}
                    val more = iconButton(R.drawable.add, "Add 5 minutes") {}
                    val stepper = durationStepper(less, input, more)
                    val requested = input.textSize
                    for (screen in listOf(280, 320, 390, 600)) {
                        val width = dp(screen - 2 * Design.mobileGutter)
                        stepper.place(width)
                        assertTrue("$screen dp at $scale×", input.textSize >= previous.getOrDefault(screen, 0f))
                        previous[screen] = input.textSize
                        assertTrue(input.paint.measureText("1440") <= input.width - dp(8))
                        assertEquals(dp(Design.mobileTarget), less.width)
                        assertEquals(dp(Design.mobileTarget), more.width)
                        assertTrue(less.left >= 0 && more.right <= width)
                        if (screen == 600) assertEquals(requested, input.textSize, .01f)
                        val size = input.textSize
                        input.setText("1")
                        stepper.place(width)
                        assertEquals(size, input.textSize, .01f)
                        input.setText("1440")
                    }
                }
            }
            assertTrue(previous.getValue(320) > 38f)
        } finally {
            RuntimeEnvironment.setFontScale(original)
        }
    }

    @Test
    fun presetGroupsKeepTheirNamesSelectionAndTargets() {
        val scale = RuntimeEnvironment.getFontScale()
        try {
            RuntimeEnvironment.setFontScale(2f)
            val controller = Robolectric.buildActivity(Agenda::class.java).setup()
            val host = controller.get()
            for ((name, choices) in listOf("Time estimate" to (listOf(0) + Design.presets + -1),
                Design.focusDuration to Design.focusPresets, Design.breakAfter to Design.breakPresets)) {
                var requested = -1
                val group = PresetGroup(host, name, choices, compact = name == "Time estimate",
                    label = { if (it == 0) "Off" else "$it min" }) { requested = it }
                host.setContentView(group.view)
                group.view.place(host.dp(320 - 2 * Design.mobileGutter))
                val info = group.view.createAccessibilityNodeInfo()
                assertEquals(name, info.contentDescription)
                assertEquals(AccessibilityNodeInfo.CollectionInfo.SELECTION_MODE_SINGLE,
                    info.collectionInfo!!.selectionMode)
                assertEquals(if (name == Design.breakAfter) 1 else choices.size / 2, group.view.childCount)
                for (value in choices) {
                    val choice = group[value]
                    assertTrue(choice.requestFocusFromTouch())
                    choice.performClick()
                    assertEquals(value, requested)
                    group.select(requested)
                    assertSame(choice, group[value])
                    assertTrue(choice.isFocused && choice.foreground != null)
                    assertEquals(listOf(value), choices.filter { group[it].isSelected })
                    val node = choice.createAccessibilityNodeInfo()
                    assertEquals(Button::class.java.name, node.className)
                    assertTrue(node.isSelected && node.isClickable && choice.isFocusable)
                    assertTrue(choice.height >= host.dp(Design.mobileTarget))
                    assertTrue(choice.width >= host.dp(Design.mobileTarget))
                    val face = (choice.background as InsetDrawable).drawable as GradientDrawable
                    assertEquals(host.actionFill, face.color!!.defaultColor)
                    assertEquals(Color.WHITE, choice.currentTextColor)
                }
                group.select(87)
                assertFalse(choices.any { group[it].isSelected })
            }
            controller.pause().stop().destroy()
        } finally {
            RuntimeEnvironment.setFontScale(scale)
        }
    }

    @Test
    fun taskControlsKeepSeparateActionsWhenPlayChangesToSwitch() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val calls = mutableListOf<String>()
        val complete = CompletionButton(host, "Practice", false) { calls.add("complete") }
        val body = host.taskBody("Practice", preview = false, dense = false) { calls.add("edit") }
        val play = host.taskPlayButton({ calls.add("start") }, { calls.add("duration") })
        with(host) {
            val task = row().apply {
                square(complete, Design.mobileTarget)
                add(body, 1f)
                square(play, Design.mobileTarget)
            }
            setContentView(task)
            bindTaskPlay(play, "Practice", switching = false, timing = "25 min", dense = false)
            task.place(dp(320 - 2 * Design.mobileGutter))
            for (target in listOf(complete, body, play)) {
                assertTrue(target.width >= dp(Design.mobileTarget) && target.height >= dp(Design.mobileTarget))
                assertTrue(target.isFocusable && target.isClickable)
            }
            assertEquals("Complete Practice", complete.contentDescription)
            assertTrue(body.createAccessibilityNodeInfo().actionList.any { it.label == "${Design.editTask}: Practice" })
            assertEquals("Start Practice", play.contentDescription)
            assertTrue(play.createAccessibilityNodeInfo().actionList.any { it.label == Design.focusDuration })
            complete.performClick()
            body.performClick()
            play.performLongClick()
            play.performClick()
            assertEquals(listOf("complete", "edit", "duration", "start"), calls)
            bindTaskPlay(play, "Practice", switching = true, timing = null, dense = true)
            assertEquals("Switch focus to Practice", play.contentDescription)
            assertEquals(Design.taskPlayInk(dark), play.imageTintList!!.defaultColor)
            assertFalse(play.isLongClickable)
            assertFalse(play.createAccessibilityNodeInfo().actionList.any { it.label == Design.focusDuration })
        }
        controller.pause().stop().destroy()
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-night-mdpi")
    fun hiddenLabelAndSplitShortcutRetainIndependentAccessibleActions() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val host = controller.get()
        val calls = mutableListOf<String>()
        val clock = host.iconButton(R.drawable.clock, Design.pomodoro) { calls.add("start") }
        val options = host.iconButton(R.drawable.chevron, Design.focusDuration) { calls.add("choose") }
        val shortcut = host.floatingControls(clock, options)
        shortcut.place(2 * host.dp(Design.mobileTarget))
        assertEquals(host.dp(Design.mobileTarget), clock.width)
        assertEquals(clock.right, options.left)
        assertEquals(clock.width, options.width)
        for (control in listOf(clock, options)) {
            assertTrue(control.isFocusable && control.isClickable)
            assertEquals(control.contentDescription, control.tooltipText)
        }
        options.performClick()
        assertEquals(listOf("choose"), calls)
        clock.performClick()
        assertEquals(listOf("choose", "start"), calls)
        val action = host.barButton(Design.pauseTimer, R.drawable.pause_solid) {}
        host.setContentView(action)
        action.caption.visibility = View.GONE
        action.place(host.dp(Design.mobileTarget))
        assertEquals(Design.pauseTimer, action.createAccessibilityNodeInfo().contentDescription)
        assertEquals(host.dp(Design.mobileIcon), action.glyph.width)
        action.actionEnabled(false)
        assertFalse(action.createAccessibilityNodeInfo().isEnabled)
        controller.pause().stop().destroy()
    }
}
