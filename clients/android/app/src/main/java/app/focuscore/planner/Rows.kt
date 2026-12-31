package app.focuscore.planner

import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.text.Layout
import android.text.Spanned
import android.text.TextUtils
import android.view.Gravity
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView

/** A separator belongs between two pieces of text on the same line. Re-evaluate
 * against the actual text slot, including when a cached row changes width. */
@android.annotation.SuppressLint("ViewConstructor")
internal class PairedCaption(host: Surfaces, color: Int, size: Int = Design.metadata) : TextView(host) {
    private var inline: CharSequence = ""
    private var stacked: CharSequence = ""
    private var firstLine: CharSequence = ""

    init {
        typeface = host.regular
        textSize = size.toFloat()
        if (size == Design.metadata) fontFeatureSettings = "tnum"
        includeFontPadding = false
        setTextColor(color)
    }

    fun bind(first: CharSequence, separator: String = "", second: CharSequence = "", lineBreak: String = "\n") {
        val value = TextUtils.concat(first, separator, second)
        val split = if (second.isEmpty()) value else TextUtils.concat(first, lineBreak, second)
        if (inline == value && stacked == split) return
        inline = value
        stacked = split
        // Interval instructions start a new paragraph in both arrangements.
        firstLine = inline.subSequence(0, inline.indexOf('\n').takeIf { it >= 0 } ?: inline.length)
        // TextView can redraw a same-height replacement without another measure
        // pass (e.g. toggling Skip breaks). Use the current slot immediately.
        showForWidth(if (measuredWidth > 0) measuredWidth else Int.MAX_VALUE)
    }

    private fun showForWidth(slot: Int) {
        val available = slot - compoundPaddingLeft - compoundPaddingRight
        val width = when {
            inline == stacked -> 0f
            firstLine is Spanned -> Layout.getDesiredWidth(firstLine, paint)
            else -> paint.measureText(firstLine, 0, firstLine.length)
        }
        val value = if (width > available) stacked else inline
        if (value != text) text = value
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        showForWidth(if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) Int.MAX_VALUE
            else MeasureSpec.getSize(widthMeasureSpec))
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }
}

/** Search and Suggestions keep the native gap and selector. Each task draws its own inset line. */
internal fun Surfaces.resultList() = ListView(this).apply {
    divider = ColorDrawable(Color.TRANSPARENT)
    dividerHeight = dp(1)
    selector = shape(secondary, 12)
    isSoundEffectsEnabled = false
}

/** Stable title and detail slots for reusable rows. The parent owns any activation. */
@android.annotation.SuppressLint("ViewConstructor")
internal class DetailRow(
    host: Surfaces, titleSize: Int = Design.taskTitle, lines: Int = 3, gap: Int = 4,
    val detail: TextView = host.label("", Design.metadata, host.muted),
) : LinearLayout(host) {
    val titleLabel = host.label("", titleSize).apply {
        maxLines = lines
        ellipsize = TextUtils.TruncateAt.END
    }

    init {
        orientation = VERTICAL
        with(host) {
            add(titleLabel)
            add(detail, gap = gap)
        }
    }

    fun bind(name: String, description: String) {
        titleLabel.text = name
        if (detail is TaskMetadata) detail.bind(description) else detail.text = description
        detail.visibility = if (description.isEmpty()) GONE else VISIBLE
    }
}

/** The whole list item invokes the named action. The trailing symbol has no second hit area. */
@android.annotation.SuppressLint("ViewConstructor")
internal class ActionRow(private val host: Surfaces) : LinearLayout(host) {
    private val labels = DetailRow(host, lines = 2)
    private val glyph = ImageView(host).apply {
        scaleType = ImageView.ScaleType.CENTER
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    init {
        gravity = Gravity.CENTER_VERTICAL
        isBaselineAligned = false
        with(host) {
            pad(0, 9)
            add(labels, 1f)
            square(glyph, Design.mobileTarget)
        }
    }

    fun bind(title: String, details: String, action: String, icon: Int, last: Boolean) {
        labels.bind(title, details)
        bindTaskSeparator(host, labels.titleLabel, last)
        glyph.setImageDrawable(host.icon(icon, host.accent))
        contentDescription = "$action: $title, $details"
    }
}
