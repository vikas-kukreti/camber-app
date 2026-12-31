package app.focuscore.planner

import android.content.res.ColorStateList
import android.view.Gravity
import android.view.View
import android.widget.ProgressBar

/** Only the initial permission explanation needs space on the plan. */
internal fun Agenda.updatePanel(settings: Boolean = false): View {
    val panel = column()
    val message =
        label("", 14, accent).apply {
            gravity = Gravity.CENTER
            pad(4, 8)
        }
    val bar =
        ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            progressTintList = ColorStateList.valueOf(accent)
            indeterminateTintList = progressTintList
            progressBackgroundTintList = ColorStateList.valueOf(stroke)
        }
    val action = button("Check for updates", card) { Updates.check(this, manual = true) }
    panel.add(message)
    if (settings) {
        @Suppress("DEPRECATION")
        val version = packageManager.getPackageInfo(packageName, 0).versionName
        panel.add(label("v$version", Design.metadata, muted).apply {
            gravity = Gravity.CENTER
            pad(4, 8)
        })
    }
    // Reserve the footer's height during progress. Otherwise Settings clamps its
    // scroll position and leaves Retry under the navigation bar after Cancel.
    val caption = label("", Design.metadata, accent).apply { gravity = Gravity.CENTER }
    val progress = column().apply {
        gravity = Gravity.CENTER
        add(caption)
        add(bar)
    }
    panel.add(android.widget.FrameLayout(this).apply {
        addView(action, android.widget.FrameLayout.LayoutParams(-1, -2, Gravity.CENTER))
        addView(progress, android.widget.FrameLayout.LayoutParams(-1, -2, Gravity.CENTER))
    })
    val render: (Updates.Status) -> Unit = render@{ status ->
        if (!settings && (status !is Updates.Status.Ready || !status.explainPermission)) {
            panel.visibility = View.GONE
            return@render
        }
        panel.visibility = View.VISIBLE
        val ready = status is Updates.Status.Ready
        val download = status as? Updates.Status.Downloading
        val busy =
            status == Updates.Status.Checking ||
                download != null ||
                status == Updates.Status.Verifying
        val permission = status is Updates.Status.Ready && !status.allowed
        val info =
            when (status) {
                Updates.Status.Checking -> "Checking for updates…"
                is Updates.Status.Downloading ->
                    "Downloading ${status.version}" + (status.percent?.let { " · $it%" } ?: "…")
                Updates.Status.Verifying -> "Verifying update…"
                Updates.Status.Current -> "You’re up to date"
                Updates.Status.Failed -> "Couldn’t get the update. Try again."
                is Updates.Status.Ready -> if (permission)
                    "Allow Camber to install updates. Android will ask you to confirm each update." else ""
                else -> ""
            }
        if (busy) caption.text = info else message.text = info
        message.setTextColor(if (status == Updates.Status.Failed) danger else accent)
        message.visibility = if (busy || info.isEmpty()) View.GONE else View.VISIBLE
        progress.visibility = if (busy) View.VISIBLE else View.GONE
        bar.isIndeterminate = download?.percent == null
        download?.percent?.let { bar.progress = it }
        action.visibility = if (busy) View.INVISIBLE else View.VISIBLE
        action.controlSurface(if (ready) secondary else card)
        action.pad(14, 8)
        if (status is Updates.Status.Ready) {
            action.text = if (permission) "Allow installs" else "Install update · ${status.version}"
            action.setOnClickListener {
                if (canInstallUpdate(fromSettings = true)) Updates.install(this, status, explicit = true)
                else app.message("Finish your session or save your draft before updating.")
            }
        } else {
            action.text =
                if (status == Updates.Status.Failed) "Retry update" else "Check for updates"
            action.setOnClickListener { Updates.check(this, manual = true) }
        }
    }
    panel.addOnAttachStateChangeListener(
        object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) = Updates.observe(render)

            override fun onViewDetachedFromWindow(view: View) = Updates.remove(render)
        }
    )
    return panel
}
