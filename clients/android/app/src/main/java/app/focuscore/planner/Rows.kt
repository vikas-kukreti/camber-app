package app.focuscore.planner

import android.graphics.drawable.ColorDrawable
import android.text.TextUtils
import android.view.Gravity
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ListView

/** A native list keeps keyboard selection and row recycling for search and action sheets. */
internal fun Surfaces.resultList() = ListView(this).apply {
    divider = ColorDrawable(stroke)
    dividerHeight = dp(1)
    selector = shape(secondary, 12)
    isSoundEffectsEnabled = false
}

/** Stable title and detail slots for reusable rows. The parent owns any activation. */
@android.annotation.SuppressLint("ViewConstructor")
internal class DetailRow(
    host: Surfaces, titleSize: Int = Design.taskTitle, lines: Int = 3, gap: Int = 4,
) : LinearLayout(host) {
    val titleLabel = host.label("", titleSize).apply {
        maxLines = lines
        ellipsize = TextUtils.TruncateAt.END
    }
    val detail = host.label("", Design.metadata, host.muted)

    init {
        orientation = VERTICAL
        with(host) {
            add(titleLabel)
            add(detail, gap = gap)
        }
    }

    fun bind(name: String, description: String) {
        titleLabel.text = name
        detail.text = description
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

    fun bind(title: String, details: String, action: String, icon: Int) {
        labels.bind(title, details)
        glyph.setImageDrawable(host.icon(icon, host.accent))
        contentDescription = "$action: $title, $details"
    }
}
