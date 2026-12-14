package app.focuscore.planner

import android.app.Activity
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.database.MatrixCursor
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.OpenableColumns
import android.provider.Settings
import android.widget.Toast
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
    private var checking = false
    private var status: Status = Status.Idle
    private val listeners = mutableSetOf<(Status) -> Unit>()

    sealed interface Status {
        data object Idle : Status

        data object Checking : Status

        data class Downloading(val version: String, val percent: Int?) : Status

        data object Verifying : Status

        data class Ready(val version: String) : Status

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
        if (status == value) return
        status = value
        listeners.toList().forEach { it(value) }
    }

    fun enabled(app: Context) = app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0

    fun check(context: Context, manual: Boolean = false) {
        if (!enabled(context) || checking) return
        val app = context.applicationContext
        checking = true
        if (manual) show(Status.Checking)
        worker.execute {
            val result = runCatching { download(app, manual) }
            main.post {
                checking = false
                val version = result.getOrNull()
                when {
                    result.isFailure -> show(Status.Failed)
                    version != null -> show(Status.Ready(version))
                    manual || status == Status.Checking -> show(Status.Current)
                    status is Status.Ready || status == Status.Verifying -> show(Status.Idle)
                }
            }
        }
    }

    fun install(activity: Activity) {
        try {
            if (!activity.packageManager.canRequestPackageInstalls()) {
                activity.startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:${activity.packageName}"),
                    )
                )
                Toast.makeText(
                        activity,
                        "Allow installs, then tap Install update again.",
                        Toast.LENGTH_LONG,
                    )
                    .show()
                return
            }
            activity.startActivity(
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(activity.apkUri(), apkType)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            )
        } catch (_: Exception) {
            Toast.makeText(activity, "Couldn’t open the Android installer.", Toast.LENGTH_SHORT)
                .show()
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
    private fun download(app: Context, manual: Boolean): String? {
        val prefs = app.getSharedPreferences("updates", Context.MODE_PRIVATE)
        val apk = app.apk()
        val installed = app.packageManager.getPackageInfo(app.packageName, 0).versionCode
        val now = System.currentTimeMillis()
        val cached = prefs.getString("release", null)
        val due = now - prefs.getLong("checked", 0) !in 0 until TimeUnit.DAYS.toMillis(1)
        val fresh =
            if (manual || due) {
                main.post { show(Status.Checking) }
                prefs.edit().putLong("checked", now).apply()
                runCatching {
                    val data = java.io.ByteArrayOutputStream()
                    fetch("latest/download/updates.json", 16384) { bytes, n, _ ->
                        data.write(bytes, 0, n)
                    }
                    data.toString("UTF-8")
                }
                    .getOrElse { if (manual || cached == null) throw it else null }
            } else null
        val release = verify(JSONObject(fresh ?: cached ?: return null))
        if (release.getInt("build") <= installed) {
            apk.delete()
            prefs.edit().remove("release").apply()
            return null
        }
        val version = release.getString("version")
        require(version.matches(Regex("[0-9]+\\.[0-9]+\\.[0-9]+")))
        if (fresh != null && (fresh != cached || !apk.exists())) {
            val part = File(app.cacheDir, "pending.apk")
            try {
                val digest = MessageDigest.getInstance("SHA-256")
                main.post { show(Status.Downloading(version, null)) }
                var received = 0L
                var lastReport = 0L
                part.outputStream().use { stream ->
                    fetch("download/v$version/Camber-android.apk", 64000000) { bytes, n, size ->
                        stream.write(bytes, 0, n)
                        digest.update(bytes, 0, n)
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
                require(
                    digest.digest().joinToString("") { "%02x".format(it) } ==
                        release.getString("android")
                )
                val info = app.packageManager.getPackageArchiveInfo(part.absolutePath, 0)
                require(
                    info?.packageName == app.packageName &&
                        info.versionCode == release.getInt("build")
                )
                check(part.renameTo(apk))
                prefs.edit().putString("release", fresh).apply()
            } finally {
                part.delete()
            }
        }
        if (!apk.exists()) {
            prefs.edit().remove("release").remove("checked").apply()
            return null
        }
        return version
    }
}
