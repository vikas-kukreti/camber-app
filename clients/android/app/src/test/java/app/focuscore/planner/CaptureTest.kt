package app.focuscore.planner

import android.content.Intent
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.TextView
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.xmlpull.v1.XmlPullParser

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CaptureTest {
    private fun View.descendants(): Sequence<View> = sequence {
        yield(this@descendants)
        if (this@descendants is ViewGroup) for (i in 0 until childCount) yieldAll(getChildAt(i).descendants())
    }

    @Test
    fun sharedTitleCanBeReviewedAndItsEstimateCleared() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val agenda = controller.get()
        val today = LocalDate.now()
        val draft = agenda.taskEditor(null, today.toString(), null, "Practice tomorrow at 6pm 45m\nBring notes") {}
        fun views() = agenda.currentPage!!.descendants()
        assertEquals("Practice", draft()!!.getString("parsedTitle"))
        assertEquals(today.plusDays(1).toString(), draft()!!.getString("day"))
        assertEquals(1080, draft()!!.getInt("minute"))
        assertEquals(45, draft()!!.getInt("duration"))
        views().first { it.contentDescription?.startsWith(Design.taskOptions) == true }.performClick()
        views().first { it.contentDescription == "No estimate" }.performClick()
        val fields = views().filterIsInstance<EditText>().toList()
        assertEquals(listOf("Practice", "Bring notes"), fields.map { it.text.toString() })
        fields.first().setText("Practice piano")
        assertEquals(0, draft()!!.getInt("duration"))
        assertEquals(1080, draft()!!.getInt("minute"))
        assertFalse(views().filterIsInstance<TextView>().any { it.isShown && it.text == "0 min" })
        controller.pause().stop().destroy()
    }

    @Test
    fun shareForwardsPlainTextOnceWithoutNavigationExtras() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val agenda = controller.get()
        val share = Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, "Practice tomorrow 45m\r\nBring notes")
            .putExtra("showTimer", "ignore")
        val route = Robolectric.buildActivity(Capture::class.java, share).create().get()
        val forwarded = shadowOf(route).nextStartedActivity
        assertEquals(Agenda::class.java.name, forwarded.component!!.className)
        assertFalse(forwarded.hasExtra("showTimer"))
        assertEquals("Practice tomorrow 45m\nBring notes", agenda.captureIntent(forwarded))
        assertNull(agenda.captureIntent(forwarded))
        assertNull(agenda.captureIntent(share.setType("image/png")))
        controller.pause().stop().destroy()
    }

    @Test
    fun shortcutTargetsInstalledVariantAndWidgetOpensBlankCapture() {
        val controller = Robolectric.buildActivity(Agenda::class.java).setup()
        val agenda = controller.get()
        val shortcut = agenda.resources.getXml(R.xml.shortcuts).use { xml ->
            while (xml.next() != XmlPullParser.END_DOCUMENT) {
                if (xml.eventType == XmlPullParser.START_TAG && xml.name == "intent")
                    return@use Intent.parseIntent(agenda.resources, xml, xml)
            }
            error("Missing capture shortcut")
        }
        assertEquals(agenda.packageName, shortcut.component!!.packageName)
        assertEquals(Capture::class.java.name, shortcut.component!!.className)
        val route = Robolectric.buildActivity(Capture::class.java, shortcut).create().get()
        assertEquals("", agenda.captureIntent(shadowOf(route).nextStartedActivity))
        val widgets = shadowOf(android.appwidget.AppWidgetManager.getInstance(agenda.app))
        val id = widgets.createWidget(CaptureWidget::class.java, R.layout.capture)
        assertTrue(widgets.getViewFor(id).findViewById<View>(R.id.capture).performClick())
        assertEquals("", agenda.captureIntent(Intent(shadowOf(agenda.app).nextStartedActivity)))
        controller.pause().stop().destroy()
    }
}
