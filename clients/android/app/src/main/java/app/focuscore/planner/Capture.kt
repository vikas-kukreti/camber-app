package app.focuscore.planner

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.RemoteViews

private const val CAPTURE = "app.focuscore.planner.action.CAPTURE"

private fun Context.newTaskIntent() = Intent(this, Agenda::class.java)
    .setAction(CAPTURE)
    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

internal fun captureButton(context: Context): PendingIntent =
    PendingIntent.getActivity(context, 0, context.newTaskIntent(), PendingIntent.FLAG_IMMUTABLE)

class CaptureWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        manager.updateAppWidget(ids, RemoteViews(context.packageName, R.layout.capture).apply {
            setOnClickPendingIntent(R.id.capture, captureButton(context))
        })
    }
}

// Never forward another app's URI permissions, styles, or navigation extras.
private fun Intent.captureText(): String? = when {
    action == CAPTURE -> ""
    action == Intent.ACTION_SEND && type == "text/plain" ->
        (getCharSequenceExtra(Intent.EXTRA_TEXT) ?: clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text)
            ?.toString()?.trim()?.takeIf { it.isNotEmpty() }
    else -> null
}

/** Route shares and launcher shortcuts to the existing agenda, including its draft. */
class Capture : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        intent.captureText()?.let { text ->
            val target = newTaskIntent()
            if (text.isNotEmpty()) target.setAction(Intent.ACTION_SEND).setType("text/plain")
                .putExtra(Intent.EXTRA_TEXT, text)
            startActivity(target)
        }
        finish()
    }
}

internal fun Agenda.captureIntent(intent: Intent): String? {
    if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
    val text = intent.captureText() ?: return null
    intent.action = null
    intent.removeExtra(Intent.EXTRA_TEXT)
    intent.clipData = null
    if (text.toByteArray().size > 16_384) {
        app.message("Share up to 16 KB of text at a time.")
        return null
    }
    return text.replace("\r\n", "\n").replace('\r', '\n')
}
