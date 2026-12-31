package app.focuscore.planner

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.database.MatrixCursor
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.OpenableColumns
import java.io.File
import java.net.URL
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.ssl.HttpsURLConnection
import org.json.JSONObject

private const val releases = "https://github.com/vikas-kukreti/camber-app/releases"
private const val apkType = "application/vnd.android.package-archive"
private const val apkLimit = 64000000

private fun Context.apk() = File(cacheDir, "update.apk")

private fun Context.apkUri() = Uri.parse("content://$packageName.updates/update.apk")

// Expose only the verified APK, and only to the system installer with a read grant.
class UpdatePackage : ContentProvider() {
    override fun onCreate() = true

    override fun getType(uri: Uri) = apkType

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val app = requireNotNull(context)
        require(uri == app.apkUri() && mode == "r")
        return ParcelFileDescriptor.open(app.apk(), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): MatrixCursor {
        val file = requireNotNull(context).apk()
        val fields =
            mapOf(OpenableColumns.DISPLAY_NAME to file.name, OpenableColumns.SIZE to file.length())
        val columns = projection?.filter { it in fields } ?: fields.keys.toList()
        return MatrixCursor(columns.toTypedArray()).apply { addRow(columns.map { fields[it] }) }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, args: Array<out String>?) = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        args: Array<out String>?,
    ) = 0
}

internal object Updates {
    private const val key =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEAa3v3qsS8Bk9asqKG4NGG9wjSaezfEn5L/+ISfvigCBlq8lm2Vbl4CVCsiIYV9U4/hufs8OUke5dv1m19Kr9ow=="
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val interval = TimeUnit.HOURS.toMillis(6)
    private val retry = TimeUnit.MINUTES.toMillis(5)
    private var busy = false
    private var nextCheck = 0L
    private var status: Status = Status.Idle
    private val listeners = mutableSetOf<(Status) -> Unit>()

    sealed interface Status {
        data object Idle : Status

        data object Checking : Status

        data class Downloading(val version: String, val percent: Int?) : Status

        data object Verifying : Status

        data class Ready(
            val version: String,
            val build: Int,
            val allowed: Boolean,
            val offered: Boolean,
            val manual: Boolean,
        ) : Status {
            val automatic get() = allowed && !offered
            val explainPermission get() = !allowed && !offered
        }

        data object Current : Status

        data object Failed : Status
    }

    fun observe(listener: (Status) -> Unit) {
        listeners.add(listener)
        listener(status)
    }

    fun remove(listener: (Status) -> Unit) {
        listeners.remove(listener)
    }

    private fun show(value: Status) {
        // A foreground cache recheck may finish after the idle deadline.
        if (status == value && value !is Status.Ready) return
        status = value
        listeners.toList().forEach { it(value) }
    }

    fun enabled(app: Context) = app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0

    fun check(context: Context, manual: Boolean = false, tick: Boolean = false) {
        if (busy || !enabled(context)) return
        val app = context.applicationContext
        // Use the same throttle for foreground and clock ticks. Keep a verified
        // result in memory, but read permission changes on every return.
        if (!manual && nextCheck - System.currentTimeMillis() in 1..interval) {
            val ready = status as? Status.Ready
            if (!tick && ready != null) {
                show(ready.copy(allowed = app.packageManager.canRequestPackageInstalls(), manual = false))
            }
            return
        }
        busy = true
        if (manual) show(Status.Checking)
        worker.execute {
            val result = runCatching { download(app, manual) }
            val checked = app.getSharedPreferences("updates", Context.MODE_PRIVATE).getLong("checked", 0)
            main.post {
                busy = false
                val now = System.currentTimeMillis()
                nextCheck = if (result.isFailure || due(now, checked)) now + retry else checked + interval
                show(result.getOrElse { Status.Failed })
            }
        }
    }

    // The user can leave an update staged for days. Check the actual bytes again
    // before either handoff, including after returning from Android Settings.
    fun install(activity: Agenda, ready: Status.Ready, explicit: Boolean) {
        if (busy || ready != status || !explicit && !ready.automatic) return
        val app = activity.applicationContext
        val interaction = activity.interaction
        busy = true
        worker.execute {
            val result = runCatching {
                val prefs = app.getSharedPreferences("updates", Context.MODE_PRIVATE)
                val release = verify(JSONObject(requireNotNull(prefs.getString("release", null))))
                require(release.getInt("build") == ready.build && release.getString("version") == ready.version)
                verifyApk(app, app.apk(), release)
                // Durable before launching: the installer can stop or replace us.
                val previous = prefs.getInt("offered", 0)
                if (!ready.offered) check(prefs.edit().putInt("offered", ready.build).commit())
                previous
            }
            main.post {
                busy = false
                if (result.isFailure) {
                    nextCheck = 0
                    show(Status.Failed)
                    return@post
                }
                val allowed = app.packageManager.canRequestPackageInstalls()
                val requestPermission = explicit && !ready.allowed
                // A new gesture, edit or session during verification defers an
                // automatic offer. There has been no OS prompt to remember yet.
                if ((!allowed && !requestPermission) || interaction != activity.interaction ||
                    !activity.canInstallUpdate(ready.manual || explicit)) {
                    if (!ready.offered) app.getSharedPreferences("updates", Context.MODE_PRIVATE)
                        .edit().putInt("offered", result.getOrThrow()).apply()
                    show(ready.copy(allowed = allowed))
                    return@post
                }
                activity.consumeInstallRequest()
                show(ready.copy(allowed = allowed, offered = true))
                try {
                    if (allowed) {
                        activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(app.apkUri(), apkType)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        })
                    } else activity.requestInstallPermission(ready.build)
                } catch (_: Exception) {
                    activity.app.message("Couldn’t open the Android installer. Try again in Settings.")
                }
            }
        }
    }

    private fun fetch(path: String, limit: Int, write: (ByteArray, Int, Int) -> Unit) {
        val connection = URL("$releases/$path").openConnection() as HttpsURLConnection
        try {
            connection.connectTimeout = 10000
            connection.readTimeout = 20000
            require(connection.responseCode == 200)
            val size = connection.contentLength
            require(size <= limit)
            connection.inputStream.use { stream ->
                val buffer = ByteArray(32768)
                var total = 0
                while (true) {
                    val n = stream.read(buffer)
                    if (n < 0) break
                    total += n
                    require(total <= limit)
                    write(buffer, n, size)
                }
            }
        } finally {
            connection.disconnect()
        }
    }

    internal fun verify(envelope: JSONObject): JSONObject {
        val decoder = Base64.getDecoder()
        val payload = decoder.decode(envelope.getString("payload"))
        val verifier = Signature.getInstance("SHA256withECDSA")
        verifier.initVerify(
            KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(decoder.decode(key)))
        )
        verifier.update(payload)
        require(verifier.verify(decoder.decode(envelope.getString("signature"))))
        return JSONObject(String(payload, Charsets.UTF_8))
    }

    @Suppress("DEPRECATION")
    private val PackageInfo.buildNumber: Long
        get() = if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()

    @Suppress("DEPRECATION")
    internal fun verifyApk(app: Context, file: File, release: JSONObject) {
        require(file.length() in 1L..apkLimit.toLong())
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buffer = ByteArray(32768)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        require(digest.digest().joinToString("") { "%02x".format(it) } == release.getString("android"))
        val pm = app.packageManager
        val installed = pm.getPackageInfo(app.packageName, PackageManager.GET_SIGNATURES)
        val archive = requireNotNull(pm.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNATURES))
        require(archive.packageName == app.packageName && archive.buildNumber == release.getLong("build"))
        require(archive.buildNumber > installed.buildNumber)
        val signers = requireNotNull(installed.signatures).toSet()
        require(signers.isNotEmpty() && archive.signatures?.toSet() == signers)
    }

    internal fun due(now: Long, checked: Long) =
        checked == 0L || now - checked !in 0 until interval

    @Suppress("DEPRECATION")
    private fun download(app: Context, manual: Boolean): Status {
        val prefs = app.getSharedPreferences("updates", Context.MODE_PRIVATE)
        val apk = app.apk()
        val installed = app.packageManager.getPackageInfo(app.packageName, 0).buildNumber
        val now = System.currentTimeMillis()
        val checked = prefs.getLong("checked", 0)
        // Only successful checks advance the persisted deadline.
        val cached = prefs.getString("release", null)?.let { envelope ->
            runCatching { verify(JSONObject(envelope)) }.getOrNull()
        }
        val fresh =
            if (manual || due(now, checked) || cached == null && prefs.contains("release")) {
                main.post { show(Status.Checking) }
                runCatching {
                    val data = java.io.ByteArrayOutputStream()
                    fetch("latest/download/updates.json", 16384) { bytes, n, _ ->
                        data.write(bytes, 0, n)
                    }
                    data.toString("UTF-8")
                }
                    .getOrElse { if (cached == null) throw it else null }
            } else null
        val release = fresh?.let { verify(JSONObject(it)) } ?: cached
        val build = release?.getInt("build") ?: 0
        if (release == null || build <= installed) {
            apk.delete()
            val last = if (fresh == null) checked else now
            prefs.edit().remove("release").putLong("checked", last).apply()
            return if (fresh != null) Status.Current else Status.Idle
        }
        val version = release.getString("version")
        require(version.matches(Regex("[0-9]+\\.[0-9]+\\.[0-9]+")))
        if (!apk.exists() || runCatching { verifyApk(app, apk, release) }.isFailure) {
            apk.delete()
            val part = File(app.cacheDir, "pending.apk")
            try {
                main.post { show(Status.Downloading(version, null)) }
                var received = 0L
                var lastReport = 0L
                part.outputStream().use { stream ->
                    fetch("download/v$version/Camber-android.apk", apkLimit) { bytes, n, size ->
                        stream.write(bytes, 0, n)
                        received += n
                        val time = SystemClock.elapsedRealtime()
                        if (size > 0 && (time - lastReport >= 100 || received == size.toLong())) {
                            lastReport = time
                            val percent = (received * 100 / size).toInt().coerceAtMost(100)
                            main.post { show(Status.Downloading(version, percent)) }
                        }
                    }
                }
                main.post { show(Status.Verifying) }
                verifyApk(app, part, release)
                check(part.renameTo(apk))
            } finally {
                part.delete()
            }
        }
        if (fresh != null) {
            prefs.edit().putString("release", fresh).putLong("checked", now).apply()
        }
        return Status.Ready(version, build, app.packageManager.canRequestPackageInstalls(),
            prefs.getInt("offered", 0) >= build, manual)
    }
}
